-- ============================================================================
-- 模块 2：独立背包装备槽（服装/防具与背包分离）
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特，零每帧开销。
--
-- 核心设计：
--   1. 新增 EQUIPSLOTS.BACK = "back"，全部 9 种原版纯背包（及第三方标准纯背包）
--      自动归入 BACK 槽；护甲、衣服、护符及哈姆雷特旋涡斗篷留在 BODY 槽。
--   2. 单通道躯干贴图协调器：在 Equippable:Equip / Unequip 瞬间轻量拦截
--      swap_body 覆盖与清理，按用户配置的优先级（默认优先服装/护甲）精准渲染，
--      脱掉任一件时自动恢复另一件外观，彻底避免变裸体或重复触发 onequip 副作用。
--   3. 旋涡斗篷（armorvortexcloak）冲突保护：因其兼具护甲与背包容器，
--      若与 BACK 槽普通背包互斥切换时自动安全卸下旧背包到脚下，防止 overflow 错乱。
--   4. 全版本 HUD 底板自适应缩放、海难船槽右移防遮挡、哈姆雷特 special_slots
--      锚点零冲突（BACK 排在 BODY 与 HEAD 之间）、读档自动展开独立背包界面。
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

-- HUD 布局常量（与原版 widgets/inventorybar.lua 严格一致）
local W = 68
local SEP = 12
local INTERSEP = 28
local BASE_TOTAL_W = 1480
local BASE_BG_SCALE = 1.15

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

local function IsPlayerEntity(ent)
    return ent ~= nil and ent:IsValid() and ent:HasTag("player")
end

-- 按配置优先级将 BODY / BACK 两个槽位的躯干外观应用到唯一通道 swap_body
local function ApplyBodyVisual(owner, EQUIPSLOTS, priority, just_equipped_slot)
    if not IsPlayerEntity(owner) then
        return
    end
    local inv = owner.components and owner.components.inventory or nil
    if inv == nil then
        return
    end
    local anim = owner.AnimState
    if anim == nil then
        return
    end
    -- 若处于嵌套 proxy 中，取底层真实 AnimState
    if type(anim) == "table" and anim._qol_real_anim ~= nil then
        anim = anim._qol_real_anim
    end

    local visuals = inv._qol_body_visuals
    if visuals == nil then
        return
    end

    if just_equipped_slot ~= nil then
        inv._qol_last_body_slot = just_equipped_slot
    end

    local rec_body = visuals[EQUIPSLOTS.BODY]
    local rec_back = visuals[EQUIPSLOTS.BACK]
    local chosen = nil

    if priority == "back" then
        chosen = rec_back or rec_body
    elseif priority == "latest" then
        local last = inv._qol_last_body_slot
        if last == EQUIPSLOTS.BACK then
            chosen = rec_back or rec_body
        else
            chosen = rec_body or rec_back
        end
    else
        -- 默认 "body"：优先显示衣服/护甲，脱下后自动显示背包
        chosen = rec_body or rec_back
    end

    if chosen ~= nil then
        anim:OverrideSymbol("swap_body", chosen.build, chosen.sym)
    else
        anim:ClearOverrideSymbol("swap_body")
    end
end

-- 创建轻量级 AnimState 代理：仅在 onequipfn / onunequipfn 执行瞬间拦截 swap_body 操作
local function CreateAnimStateProxy(real_anim, visuals, eslot, is_unequip)
    local proxy = {
        _qol_real_anim = real_anim,
    }

    function proxy:OverrideSymbol(symbol, build, new_symbol)
        if symbol == "swap_body" then
            if not is_unequip then
                visuals[eslot] = { build = build, sym = new_symbol }
            end
            return
        end
        return real_anim:OverrideSymbol(symbol, build, new_symbol)
    end

    function proxy:ClearOverrideSymbol(symbol)
        if symbol == "swap_body" then
            visuals[eslot] = nil
            return
        end
        if symbol == "backpack" then
            return
        end
        return real_anim:ClearOverrideSymbol(symbol)
    end

    setmetatable(proxy, {
        __index = function(_, key)
            local val = real_anim[key]
            if type(val) == "function" then
                return function(_, ...)
                    return val(real_anim, ...)
                end
            end
            return val
        end,
    })

    return proxy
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

    -- 3. 原型级 Hook Equippable：协调 BODY 与 BACK 的 swap_body 外观通道
    local equippable_hooked = false
    env.AddComponentPostInit("equippable", function(self)
        if equippable_hooked then
            return
        end
        local mt = GLOBAL.getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) ~= "table" or type(cls.Equip) ~= "function" or type(cls.Unequip) ~= "function" then
            return
        end
        equippable_hooked = true

        local old_equip = cls.Equip
        cls.Equip = function(eq, owner, ...)
            local eslot = eq.equipslot
            if (eslot == EQUIPSLOTS.BODY or eslot == EQUIPSLOTS.BACK) and IsPlayerEntity(owner) and owner.AnimState ~= nil then
                local inv = owner.components and owner.components.inventory or nil
                if inv ~= nil then
                    inv._qol_body_visuals = inv._qol_body_visuals or {}
                    inv._qol_body_visuals[eslot] = nil

                    local prev_anim = owner.AnimState
                    local real_anim = (type(prev_anim) == "table" and prev_anim._qol_real_anim) or prev_anim
                    owner.AnimState = CreateAnimStateProxy(real_anim, inv._qol_body_visuals, eslot, false)

                    local results = { GLOBAL.pcall(old_equip, eq, owner, ...) }
                    owner.AnimState = prev_anim

                    if not results[1] then
                        GLOBAL.error(results[2], 0)
                    end

                    ApplyBodyVisual(owner, EQUIPSLOTS, priority, eslot)
                    return GLOBAL.unpack(results, 2)
                end
            end
            return old_equip(eq, owner, ...)
        end

        local old_unequip = cls.Unequip
        cls.Unequip = function(eq, owner, ...)
            local eslot = eq.equipslot
            if (eslot == EQUIPSLOTS.BODY or eslot == EQUIPSLOTS.BACK) and IsPlayerEntity(owner) and owner.AnimState ~= nil then
                local inv = owner.components and owner.components.inventory or nil
                if inv ~= nil then
                    inv._qol_body_visuals = inv._qol_body_visuals or {}
                    inv._qol_body_visuals[eslot] = nil

                    local prev_anim = owner.AnimState
                    local real_anim = (type(prev_anim) == "table" and prev_anim._qol_real_anim) or prev_anim
                    owner.AnimState = CreateAnimStateProxy(real_anim, inv._qol_body_visuals, eslot, true)

                    local results = { GLOBAL.pcall(old_unequip, eq, owner, ...) }
                    owner.AnimState = prev_anim

                    if not results[1] then
                        GLOBAL.error(results[2], 0)
                    end

                    ApplyBodyVisual(owner, EQUIPSLOTS, priority, nil)
                    return GLOBAL.unpack(results, 2)
                end
            end
            return old_unequip(eq, owner, ...)
        end
    end)

    -- 4. 原型级 Hook Inventory：
    --    a) 保护旋涡斗篷（BODY 槽带容器）与 BACK 槽背包不冲突争夺 overflow
    --    b) UnequipAll 后清空外观缓存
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
                    -- 正在穿戴 BODY 槽容器护甲（如旋涡斗篷），先安全卸下 BACK 槽背包避免双 overflow 冲突
                    local back_item = inv:GetEquippedItem(EQUIPSLOTS.BACK)
                    if back_item ~= nil and back_item ~= item then
                        SafeDropConflictingPack(inv, EQUIPSLOTS.BACK)
                    end
                elseif eslot == EQUIPSLOTS.BACK then
                    -- 正在背上 BACK 槽背包，若 BODY 槽穿着旋涡斗篷则先安全卸下
                    local body_item = inv:GetEquippedItem(EQUIPSLOTS.BODY)
                    if body_item ~= nil and body_item ~= item and body_item.components ~= nil and body_item.components.container ~= nil and body_item.components.container.type == "pack" then
                        SafeDropConflictingPack(inv, EQUIPSLOTS.BODY)
                    end
                end
            end
            return old_equip(inv, item, old_to_active, ...)
        end

        if type(cls.UnequipAll) == "function" then
            local old_unequip_all = cls.UnequipAll
            cls.UnequipAll = function(inv, ...)
                local ret = old_unequip_all(inv, ...)
                inv._qol_body_visuals = {}
                inv._qol_last_body_slot = nil
                if IsPlayerEntity(inv.inst) and inv.inst.AnimState ~= nil then
                    inv.inst.AnimState:ClearOverrideSymbol("swap_body")
                end
                return ret
            end
        end
    end)

    -- 5. HUD 物品栏：插入背包槽（HANDS -> BODY -> BACK -> HEAD）并统一动态适配底板宽度与海难船槽
    env.AddClassPostConstruct("widgets/inventorybar", function(self)
        -- 避免重复添加
        local already_added = false
        for _, info in ipairs(self.equipslotinfo) do
            if info.slot == EQUIPSLOTS.BACK then
                already_added = true
                break
            end
        end
        if not already_added then
            -- sortkey = 1.5 插入 BODY(1) 与 HEAD(2) 之间，确保 HEAD 始终在最右，兼容哈姆雷特 special_slots
            self:AddEquipSlot(EQUIPSLOTS.BACK, SLOT_ATLAS, SLOT_IMAGE, 1.5)
        end

        local old_rebuild = self.Rebuild
        self.Rebuild = function(inv, ...)
            local ret = old_rebuild(inv, ...)

            if inv.owner ~= nil and inv.owner.components ~= nil and inv.owner.components.inventory ~= nil then
                local num_slots = inv.owner.components.inventory:GetNumSlots()
                local num_equip = #inv.equipslotinfo
                local num_intersep = math.floor(num_slots / 5) + 1
                local total_w = (num_slots + num_equip) * W
                    + (num_slots + num_equip - 2 - num_intersep) * SEP
                    + INTERSEP * num_intersep

                local bg_scale = (BASE_BG_SCALE * total_w) / BASE_TOTAL_W
                if inv.bg ~= nil then
                    inv.bg:SetScale(bg_scale, 1, 1)
                end
                if inv.bgcover ~= nil then
                    inv.bgcover:SetScale(bg_scale, 1, 1)
                end

                -- 兼容海难（SW）硬编码的 boatwidget X=700 位置（哈姆雷特有 boat_offset 且已原生动态缩放）
                if inv.boatwidget ~= nil and inv.boatwidget.inst ~= nil and inv.boatwidget.inst:IsValid() and inv.boat_offset == nil then
                    local pos = inv.boatwidget:GetPosition()
                    inv.boatwidget:SetPosition(GLOBAL.Vector3((700 * total_w) / BASE_TOTAL_W, pos.y, pos.z))
                end

                -- 手柄提示文字微调防遮挡
                if inv.openhint ~= nil and total_w > BASE_TOTAL_W then
                    local pos = inv.openhint:GetPosition()
                    inv.openhint:SetPosition((940 * total_w) / BASE_TOTAL_W, pos.y, pos.z)
                end
            end

            return ret
        end
    end)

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
