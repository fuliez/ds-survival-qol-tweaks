-- ============================================================================
-- 模块 2：独立背包装备槽（服装/防具与背包分离）
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特，零每帧开销。
--
-- 核心设计：
--   1. 新增 EQUIPSLOTS.BACK = "back"，全部 9 种原版纯背包（及第三方标准纯背包）
--      自动归入 BACK 槽；护甲、衣服及哈姆雷特旋涡斗篷留在 BODY 槽。
--   2. 复用 equip_slot_core 共享三槽单通道躯干贴图协调器，完美兼容同时开启护符槽。
--   3. 旋涡斗篷（armorvortexcloak）冲突保护：因其兼具护甲与背包容器，
--      若与 BACK 槽普通背包互斥切换时自动安全卸下旧背包，防止 overflow 错乱。
--   4. 全版本 HUD 底板自适应缩放、海难船槽右移防遮挡、读档自动展开独立背包界面。
-- ============================================================================

local BackpackSlot = {}

local SLOT_ATLAS = "images/equip_slot_back.xml"
local SLOT_IMAGE = "equip_slot_back.tex"

-- 全 DLC 原版纯背包 Prefab 白名单（共 9 种）
local BACKPACK_PREFABS = {
    backpack = true,
    piggyback = true,
    krampus_sack = true,
    icepack = true,
    thatchpack = true,
    seasack = true,
    piratepack = true,
    spicepack = true,
    mailpack = true,
}

local function IsPureBackpack(inst, EQUIPSLOTS)
    if inst == nil or not inst:IsValid() then
        return false
    end
    -- 哈姆雷特旋涡斗篷既是 100% 护甲又是背包，保留在 BODY 槽防止双身体护甲叠加
    if inst.prefab == "armorvortexcloak" then
        return false
    end
    local cmp = inst.components
    if cmp == nil or cmp.equippable == nil or cmp.container == nil then
        return false
    end
    if cmp.armor ~= nil then
        return false
    end
    if BACKPACK_PREFABS[inst.prefab] then
        return true
    end
    -- 兼容第三方 Mod 新增的标准纯背包
    if cmp.container.type == "pack" and cmp.equippable.equipslot == EQUIPSLOTS.BODY then
        return true
    end
    return false
end

-- 安全卸下指定槽位的容器型装备（用于旋涡斗篷与普通背包互斥保护）
local function SafeDropConflictingPack(inv, slot_to_clear)
    local old = inv:GetEquippedItem(slot_to_clear)
    if old == nil then
        return
    end
    inv:Unequip(slot_to_clear)
    if old.components and old.components.equippable then
        old.components.equippable:ToPocket()
    end
    if old.components and old.components.inventoryitem and not old.components.inventoryitem.cangoincontainer and not inv.ignorescangoincontainer then
        old.components.inventoryitem:OnRemoved()
        inv:DropItem(old)
    else
        inv:GiveItem(old)
    end
end

function BackpackSlot.Init(env, priority)
    local GLOBAL = env.GLOBAL
    local EQUIPSLOTS = GLOBAL.EQUIPSLOTS
    if EQUIPSLOTS == nil then
        return
    end

    local EquipSlotCore = GLOBAL.require("equip_slot_core")

    -- 1. 注册全局背包槽常量
    if EQUIPSLOTS.BACK == nil then
        EQUIPSLOTS.BACK = "back"
    end

    -- 2. 将所有纯背包迁移至 EQUIPSLOTS.BACK
    env.AddPrefabPostInitAny(function(inst)
        if IsPureBackpack(inst, EQUIPSLOTS) then
            inst.components.equippable.equipslot = EQUIPSLOTS.BACK
        end
    end)

    -- 3. 注册至共享单通道 swap_body 躯干贴图协调器（兼容 BODY + BACK + NECK 三槽同穿）
    EquipSlotCore.RegisterBodyChannelSlot(env, EQUIPSLOTS.BACK, priority)

    -- 4. 原型级 Hook Inventory:Equip 保护旋涡斗篷（BODY 槽带容器）与 BACK 槽背包不争夺 overflow
    local inventory_hooked = false
    env.AddComponentPostInit("inventory", function(self)
        if inventory_hooked then
            return
        end
        local mt = GLOBAL.getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) ~= "table" or type(cls.Equip) ~= "function" then
            return
        end
        inventory_hooked = true

        local old_equip = cls.Equip
        cls.Equip = function(inv, item, old_to_active, ...)
            if item ~= nil and item:IsValid() and item.components ~= nil and item.components.equippable ~= nil then
                local eslot = item.components.equippable.equipslot
                if eslot == EQUIPSLOTS.BODY and item.components.container ~= nil and item.components.container.type == "pack" then
                    local back_item = inv:GetEquippedItem(EQUIPSLOTS.BACK)
                    if back_item ~= nil and back_item ~= item then
                        SafeDropConflictingPack(inv, EQUIPSLOTS.BACK)
                    end
                elseif eslot == EQUIPSLOTS.BACK then
                    local body_item = inv:GetEquippedItem(EQUIPSLOTS.BODY)
                    if body_item ~= nil and body_item ~= item and body_item.components ~= nil and body_item.components.container ~= nil and body_item.components.container.type == "pack" then
                        SafeDropConflictingPack(inv, EQUIPSLOTS.BODY)
                    end
                end
            end
            return old_equip(inv, item, old_to_active, ...)
        end
    end)

    -- 5. HUD 物品栏：插入背包槽（HANDS -> BODY -> BACK -> HEAD [-> NECK]）并启用共享布局适配
    env.AddClassPostConstruct("widgets/inventorybar", function(self)
        local already_added = false
        for _, info in ipairs(self.equipslotinfo) do
            if info.slot == EQUIPSLOTS.BACK then
                already_added = true
                break
            end
        end
        if not already_added then
            self:AddEquipSlot(EQUIPSLOTS.BACK, SLOT_ATLAS, SLOT_IMAGE, 1.5)
        end
    end)
    EquipSlotCore.EnsureInventoryBarLayout(env)

    -- 6. 修复读档/切换世界后独立背包不自动展开（原版 PlayerHud 硬编码只查 EQUIPSLOTS.BODY）
    env.AddClassPostConstruct("screens/playerhud", function(self)
        local old_set_main = self.SetMainCharacter
        self.SetMainCharacter = function(hud, maincharacter, ...)
            local ret = old_set_main(hud, maincharacter, ...)
            if maincharacter ~= nil and maincharacter.components ~= nil and maincharacter.components.inventory ~= nil then
                local bp = maincharacter.components.inventory:GetEquippedItem(EQUIPSLOTS.BACK)
                if bp ~= nil and bp.components ~= nil and bp.components.container ~= nil then
                    bp.components.container:Close()
                    bp.components.container:Open(maincharacter)
                end
            end
            return ret
        end
    end)
end

return BackpackSlot
