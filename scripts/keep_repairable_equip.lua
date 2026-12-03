-- ============================================================================
-- 模块 17：可修复消耗类装备耐久归 0 不消失（0% 自动卸下防白嫖，修复后恢复穿戴）
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特（API Version 6，支持独立背包槽/护符槽与船槽）。
--
-- 设计原则：
--   1. 精准范围覆盖（提供 "all" 与 "refuel_only" 两档）：
--      • 直接充能 / 材料修复型：魔光护符 (yellowamulet)、懒人护符 (orangeamulet)、
--        鼹鼠帽 (molehat)、海难螺旋桨 (ironwind)、焦油套装 (tarsuit)、焦油灯 (tarlamp)，
--        以及任意具备 fueled.accepting (非 USAGE) 或 finiteuses+repairable 的第三方装备。
--      • 针线包 / 胶带缝补型（mode == "all"）：全部 fueltype == "USAGE" 且无 no_sewing 标签
--        的衣物/帽子/雨伞/船帆/拐杖，并同步处理哈姆雷特蚂蚁甲 (antsuit) 与蚂蚁面具 (antmaskhat)
--        的双耐久（armor + fueled）。
--      • 原版已保留 0% 的照明/斗篷类（提灯、矿工帽、瓶灯、船灯、蜡烛帽、旋涡斗篷）与不可修复
--        的一次性装备均严格保持原版行为不动。
--   2. 零白嫖漏洞的统一交互：
--      • 耐久降至 0% 时屏蔽原版 inst:Remove()，若处于穿戴态（角色装备槽或船只装备槽），立即调用
--        原生 Unequip 彻底触发物品自身清理（灭光、关夜视、清移速/理智/保暖/防雨/标签/音效与
--        EquipSlotCore 躯干贴图恢复），随后精准放入背包空槽；若主栏/背包/船舱均满，则轻放脚下
--        且绝不塞入鼠标 activeitem 干扰操作。
--      • 0% 状态下在 Equippable:CollectInventoryActions、Inventory:Equip 与 Container:Equip
--        全链路阻止重新穿戴（拖拽至装备槽原地留存不丢物并给出提示，读档孤儿项自动安全收回背包）；
--        一旦充能/修复/缝补恢复至 >0% 立即恢复正常装备。
--   3. 零每帧开销（0.000ms）与存档安全：纯原型 Hook + 少量定点 PrefabPostInit，不写任何自定义
--      存档键，停用 Mod 零坏档风险。
-- ============================================================================

local KeepRepairableEquip = {}

-- 原版在 0% 时本就不会消失的装备，保持其原生留在装备槽/地面熄灭的体验不动
local VANILLA_KEEP_ON_EMPTY = {
    lantern = true,
    bottlelantern = true,
    boatlantern = true,
    minerhat = true,
    candlehat = true,
    armorvortexcloak = true,
}

-- 兼具护甲与针线包时间耐久的哈姆雷特双耐久装备
local DUAL_ARMOR_FUELED_PREFABS = {
    antsuit = true,
    antmaskhat = true,
}

local function IsProtectedRefuelFueled(inst)
    if inst == nil or not inst:IsValid() then
        return false
    end
    if VANILLA_KEEP_ON_EMPTY[inst.prefab] or inst.RemoveOnUnequip then
        return false
    end
    local cmp = inst.components
    if cmp == nil or cmp.equippable == nil or cmp.fueled == nil then
        return false
    end
    local fueled = cmp.fueled
    if not fueled.accepting then
        return false
    end
    -- 排除 bathat / gogglesheathat / hayfeverhat 等将 fueltype 标为 "USAGE" 的非燃料型条目
    if fueled.fueltype ~= nil and fueled.fueltype ~= "USAGE" then
        return true
    end
    if fueled.secondaryfueltype ~= nil and fueled.secondaryfueltype ~= "USAGE" then
        return true
    end
    return false
end

local function IsProtectedSewingFueled(inst)
    if inst == nil or not inst:IsValid() then
        return false
    end
    if VANILLA_KEEP_ON_EMPTY[inst.prefab] or inst.RemoveOnUnequip then
        return false
    end
    local cmp = inst.components
    if cmp == nil or cmp.equippable == nil or cmp.fueled == nil then
        return false
    end
    if cmp.fueled.fueltype ~= "USAGE" then
        return false
    end
    if inst:HasTag("no_sewing") then
        return false
    end
    return true
end

local function IsProtectedFueled(inst, allow_sewing)
    return IsProtectedRefuelFueled(inst) or (allow_sewing and IsProtectedSewingFueled(inst))
end

local function IsProtectedFiniteUses(inst)
    if inst == nil or not inst:IsValid() then
        return false
    end
    if VANILLA_KEEP_ON_EMPTY[inst.prefab] or inst.RemoveOnUnequip then
        return false
    end
    local cmp = inst.components
    if cmp == nil or cmp.equippable == nil or cmp.finiteuses == nil or cmp.repairable == nil then
        return false
    end
    return true
end

local function IsDepletedProtectedEquip(inst, allow_sewing)
    if inst == nil or not inst:IsValid() then
        return false
    end
    local cmp = inst.components
    if cmp == nil or cmp.equippable == nil then
        return false
    end

    if IsProtectedFueled(inst, allow_sewing) then
        if cmp.fueled ~= nil and cmp.fueled:IsEmpty() then
            return true
        end
        if allow_sewing
            and DUAL_ARMOR_FUELED_PREFABS[inst.prefab]
            and cmp.armor ~= nil
            and (cmp.armor.condition or 0) <= 0
        then
            return true
        end
    end

    if IsProtectedFiniteUses(inst) then
        if cmp.finiteuses ~= nil and (cmp.finiteuses.current or 0) <= 0 then
            return true
        end
    end

    return false
end

local function CanContainerAcceptItem(container, item)
    if container == nil or container.slots == nil then
        return false
    end
    local numslots = (container.GetNumSlots and container:GetNumSlots()) or container.numslots or 0
    if numslots <= 0 then
        return false
    end
    for slot = 1, numslots do
        if container.slots[slot] == nil then
            if container.CanTakeItemInSlot == nil or container:CanTakeItemInSlot(item, slot) then
                return true
            end
        end
    end
    return false
end

local function HasRealInventorySlot(inv, item)
    if inv == nil then
        return false
    end
    local maxslots = inv.maxslots or 0
    if maxslots > 0 and inv.itemslots ~= nil then
        for slot = 1, maxslots do
            if inv.itemslots[slot] == nil then
                if inv.CanTakeItemInSlot == nil or inv:CanTakeItemInSlot(item, slot) then
                    return true
                end
            end
        end
    end
    if inv.overflow ~= nil
        and inv.overflow:IsValid()
        and inv.overflow.components ~= nil
        and CanContainerAcceptItem(inv.overflow.components.container, item)
    then
        return true
    end
    local owner = inv.inst
    if owner ~= nil
        and owner.components ~= nil
        and owner.components.driver ~= nil
        and owner.components.driver.GetIsDriving ~= nil
        and owner.components.driver:GetIsDriving()
    then
        local vehicle = owner.components.driver.vehicle
        if vehicle ~= nil
            and vehicle:IsValid()
            and vehicle.components ~= nil
            and CanContainerAcceptItem(vehicle.components.container, item)
        then
            return true
        end
    end
    return false
end

-- 将已脱离槽位的物品安全掉落在指定实体脚下/船边（避免 Container:DropItem 在 Unequip 后 RemoveItem 返回 nil 滞留 limbo）
local function DropItemAtEntity(anchor, item)
    if item == nil or not item:IsValid() then
        return
    end
    local invitem = item.components ~= nil and item.components.inventoryitem or nil
    if invitem ~= nil then
        invitem:RemoveFromOwner(true)
    end
    if anchor ~= nil and anchor:IsValid() and anchor.Transform ~= nil and item.Transform ~= nil then
        local x, y, z = anchor.Transform:GetWorldPosition()
        item.Transform:SetPosition(x, y, z)
    end
    if invitem ~= nil then
        invitem:OnDropped(true)
    end
    if anchor ~= nil and anchor:IsValid() then
        anchor:PushEvent("dropitem", { item = item })
    end
end

-- 安全归还至角色背包（严格避免满包时被 Inventory:GiveItem 塞入鼠标 activeitem 劫持操作）
local function SafeGiveOrDropToInventory(inv, item)
    if inv == nil or item == nil or not item:IsValid() then
        return "none"
    end
    if HasRealInventorySlot(inv, item) then
        inv:GiveItem(item)
        return "bag"
    end
    local dropped = inv:DropItem(item, true, true)
    if dropped == nil and item:IsValid() then
        -- 兜底防极少数 cantdrop 装备滞留 limbo
        inv:GiveItem(item)
        return "bag"
    end
    return "dropped"
end

function KeepRepairableEquip.Init(env, mode)
    if mode ~= "all" and mode ~= "refuel_only" then
        return
    end

    local GLOBAL = env.GLOBAL
    local ACTIONS = GLOBAL.ACTIONS
    local getmetatable = GLOBAL.getmetatable
    local rawget = GLOBAL.rawget
    local pairs = GLOBAL.pairs
    local pcall = GLOBAL.pcall
    local type = GLOBAL.type
    local table = GLOBAL.table
    local unpack = GLOBAL.unpack

    local allow_sewing = (mode == "all")
    local last_block_hint_time = -10

    local function GetPlayerSafe()
        local fn = rawget(GLOBAL, "GetPlayer")
        return type(fn) == "function" and fn() or nil
    end

    local function GetTimeSafe()
        local fn = rawget(GLOBAL, "GetTime")
        return type(fn) == "function" and fn() or 0
    end

    local function NotifyPlayerDepletedUnequip(owner, item, dest)
        if owner == nil or owner ~= GetPlayerSafe() then
            return
        end
        if owner.components == nil or owner.components.talker == nil then
            return
        end
        local name = (item.GetDisplayName ~= nil and item:GetDisplayName()) or item.prefab or "装备"
        if dest == "dropped" then
            owner.components.talker:Say(name .. " 耐久耗尽，背包已满已掉落在脚下。")
        else
            owner.components.talker:Say(name .. " 耐久耗尽，已收进背包待修复。")
        end
    end

    local function NotifyPlayerEquipBlocked(owner)
        if owner == nil or owner ~= GetPlayerSafe() then
            return
        end
        local now = GetTimeSafe()
        if now - last_block_hint_time < 0.8 then
            return
        end
        last_block_hint_time = now
        if owner.SoundEmitter ~= nil then
            owner.SoundEmitter:PlaySound("dontstarve/HUD/click_negative")
        end
        if owner.components ~= nil and owner.components.talker ~= nil then
            owner.components.talker:Say("耐久已耗尽，请先修复后再装备。")
        end
    end

    local function HandleDepletedProtectedEquip(inst, silent)
        if inst == nil or not inst:IsValid() then
            return
        end
        local cmp = inst.components
        if cmp == nil then
            return
        end
        if cmp.fueled ~= nil then
            cmp.fueled:StopConsuming()
        end

        local eq = cmp.equippable
        if eq == nil or not eq:IsEquipped() then
            return
        end

        -- 查找当前穿戴者（兼容角色装备槽、独立背包/护符槽与海难/哈姆雷特船槽）
        local owner = eq.equipper
            or eq.owner
            or (cmp.inventoryitem ~= nil and cmp.inventoryitem.owner)
            or nil
        if owner == nil or not owner:IsValid() or owner.components == nil then
            return
        end

        -- 情况 1：穿戴在角色装备槽（HANDS / BODY / HEAD / BACK / NECK 等）
        local inv = owner.components.inventory
        if inv ~= nil and inv.equipslots ~= nil then
            local found_slot = nil
            for eslot, equipped_item in pairs(inv.equipslots) do
                if equipped_item == inst then
                    found_slot = eslot
                    break
                end
            end
            if found_slot ~= nil then
                local unequipped = inv:Unequip(found_slot) or inst
                local dest = SafeGiveOrDropToInventory(inv, unequipped)
                if not silent then
                    NotifyPlayerDepletedUnequip(owner, unequipped, dest)
                end
                return
            end
        end

        -- 情况 2：装备在船只装备槽（BOATEQUIPSLOTS.BOAT_SAIL / BOAT_LAMP 等）
        local boat_container = owner.components.container
        if boat_container ~= nil and boat_container.boatequipslots ~= nil then
            local found_bslot = nil
            for bslot, equipped_item in pairs(boat_container.boatequipslots) do
                if equipped_item == inst then
                    found_bslot = bslot
                    break
                end
            end
            if found_bslot ~= nil then
                local unequipped = boat_container:Unequip(found_bslot) or inst
                local driver = owner.components.drivable ~= nil and owner.components.drivable.driver or nil
                local dest = "dropped"
                if CanContainerAcceptItem(boat_container, unequipped) then
                    boat_container:GiveItem(unequipped)
                    dest = "bag"
                elseif driver ~= nil
                    and driver:IsValid()
                    and driver.components ~= nil
                    and driver.components.inventory ~= nil
                then
                    dest = SafeGiveOrDropToInventory(driver.components.inventory, unequipped)
                else
                    DropItemAtEntity(owner, unequipped)
                    dest = "dropped"
                end
                if not silent then
                    NotifyPlayerDepletedUnequip(driver, unequipped, dest)
                end
            end
        end
    end

    -- 1. 原型 Hook Fueled:DoDelta —— 拦截燃料型可修复装备归 0 时的 Remove 回调
    env.AddComponentPostInit("fueled", function(self)
        local mt = getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) ~= "table" or cls._qol_keep_repairable_hooked or type(cls.DoDelta) ~= "function" then
            return
        end
        cls._qol_keep_repairable_hooked = true

        local old_dodelta = cls.DoDelta
        cls.DoDelta = function(cmp, amount, ...)
            local inst = cmp ~= nil and cmp.inst or nil
            if inst == nil or not IsProtectedFueled(inst, allow_sewing) then
                return old_dodelta(cmp, amount, ...)
            end

            local was_empty = cmp:IsEmpty()
            local saved_depleted = cmp.depleted
            cmp.depleted = nil
            local results = { pcall(old_dodelta, cmp, amount, ...) }
            cmp.depleted = saved_depleted

            if not results[1] then
                GLOBAL.error(results[2], 0)
            end

            if inst:IsValid() then
                -- 蚂蚁甲 / 蚂蚁面具双耐久：针线包缝补回复时即时同步护甲百分比
                if allow_sewing
                    and type(amount) == "number"
                    and amount > 0
                    and DUAL_ARMOR_FUELED_PREFABS[inst.prefab]
                    and inst.components ~= nil
                    and inst.components.armor ~= nil
                then
                    inst.components.armor:SetPercent(cmp:GetPercent())
                end

                if not was_empty and cmp:IsEmpty() then
                    HandleDepletedProtectedEquip(inst, false)
                end
            end

            return unpack(results, 2)
        end
    end)

    -- 2. 原型 Hook FiniteUses:SetUses —— 拦截材料修复型次数装备（如懒人护符）归 0 时的 Remove 回调
    env.AddComponentPostInit("finiteuses", function(self)
        local mt = getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) ~= "table" or cls._qol_keep_repairable_hooked or type(cls.SetUses) ~= "function" then
            return
        end
        cls._qol_keep_repairable_hooked = true

        local old_setuses = cls.SetUses
        cls.SetUses = function(cmp, val, ...)
            local inst = cmp ~= nil and cmp.inst or nil
            if inst == nil or not IsProtectedFiniteUses(inst) then
                return old_setuses(cmp, val, ...)
            end

            local was_positive = (cmp.current or 0) > 0
            local saved_onfinished = cmp.onfinished
            cmp.onfinished = nil
            local results = { pcall(old_setuses, cmp, val, ...) }
            cmp.onfinished = saved_onfinished

            if not results[1] then
                GLOBAL.error(results[2], 0)
            end

            if inst:IsValid() and was_positive and (cmp.current or 0) <= 0 then
                HandleDepletedProtectedEquip(inst, false)
            end

            return unpack(results, 2)
        end
    end)

    -- 3. 原型 Hook Equippable:CollectInventoryActions —— 0% 时不提供右键「装备」动作
    env.AddComponentPostInit("equippable", function(self)
        local mt = getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) ~= "table" or cls._qol_keep_repairable_actions_hooked or type(cls.CollectInventoryActions) ~= "function" then
            return
        end
        cls._qol_keep_repairable_actions_hooked = true

        local old_collect = cls.CollectInventoryActions
        cls.CollectInventoryActions = function(eq, doer, actions, ...)
            old_collect(eq, doer, actions, ...)
            if eq ~= nil
                and not eq:IsEquipped()
                and type(actions) == "table"
                and IsDepletedProtectedEquip(eq.inst, allow_sewing)
            then
                for i = #actions, 1, -1 do
                    if actions[i] == ACTIONS.EQUIP then
                        table.remove(actions, i)
                    end
                end
            end
        end
    end)

    -- 4. 原型 Hook Inventory:Equip —— 阻止 0% 装备被拖入或强制穿戴（读档孤儿项安全收入背包）
    env.AddComponentPostInit("inventory", function(self)
        local mt = getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) ~= "table" or cls._qol_keep_repairable_equip_hooked or type(cls.Equip) ~= "function" then
            return
        end
        cls._qol_keep_repairable_equip_hooked = true

        local old_equip = cls.Equip
        cls.Equip = function(inv, item, ...)
            if item ~= nil and IsDepletedProtectedEquip(item, allow_sewing) then
                local invitem = item.components ~= nil and item.components.inventoryitem or nil
                -- 兼容异常旧档 Inventory:OnLoad 直接对刚生成无主 0% 物品调用 Equip 的情形，防止遗失在 (0,0,0)
                if invitem ~= nil and invitem.owner == nil and inv.activeitem ~= item then
                    SafeGiveOrDropToInventory(inv, item)
                else
                    NotifyPlayerEquipBlocked(inv.inst)
                end
                return false
            end
            return old_equip(inv, item, ...)
        end
    end)

    -- 5. 原型 Hook Container:Equip —— 阻止 0% 船用装备（螺旋桨/焦油灯/船帆）装入船槽
    env.AddComponentPostInit("container", function(self)
        local mt = getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) ~= "table" or cls._qol_keep_repairable_equip_hooked or type(cls.Equip) ~= "function" then
            return
        end
        cls._qol_keep_repairable_equip_hooked = true

        local old_equip = cls.Equip
        cls.Equip = function(container, item, ...)
            if item ~= nil and IsDepletedProtectedEquip(item, allow_sewing) then
                local invitem = item.components ~= nil and item.components.inventoryitem or nil
                local player = GetPlayerSafe()
                local player_inv = player ~= nil and player.components ~= nil and player.components.inventory or nil
                local is_active = player_inv ~= nil and player_inv.activeitem == item
                if invitem ~= nil and invitem.owner == nil and not is_active then
                    if CanContainerAcceptItem(container, item) then
                        container:GiveItem(item)
                    elseif player_inv ~= nil then
                        SafeGiveOrDropToInventory(player_inv, item)
                    else
                        DropItemAtEntity(container.inst, item)
                    end
                else
                    local driver = container.inst ~= nil
                        and container.inst.components ~= nil
                        and container.inst.components.drivable ~= nil
                        and container.inst.components.drivable.driver
                        or player
                    NotifyPlayerEquipBlocked(driver)
                end
                return false
            end
            return old_equip(container, item, ...)
        end
    end)

    -- 6. 特殊 Prefab 适配：海难焦油灯 (tarlamp) 原版在 sectionfn(0) 中生灰并 inst:Remove()
    env.AddPrefabPostInit("tarlamp", function(inst)
        if inst == nil or inst.components == nil or inst.components.fueled == nil then
            return
        end
        local fueled = inst.components.fueled
        local old_sectionfn = fueled.sectionfn
        fueled:SetSectionCallback(function(newsection, oldsection, target_inst, isload)
            if newsection == 0 then
                if inst.components.equippable ~= nil and inst.components.equippable:IsEquipped() then
                    HandleDepletedProtectedEquip(inst, isload == true)
                else
                    if inst.components.machine ~= nil and inst.components.machine:IsOn() then
                        inst.components.machine:TurnOff()
                    elseif inst.Light ~= nil then
                        inst.Light:Enable(false)
                    end
                    if inst.components.fueled ~= nil then
                        inst.components.fueled:StopConsuming()
                    end
                end
                return
            end
            if type(old_sectionfn) == "function" then
                return old_sectionfn(newsection, oldsection, target_inst, isload)
            end
        end)
    end)

    -- 7. 特殊 Prefab 适配：哈姆雷特蚂蚁甲 (antsuit) 与蚂蚁面具 (antmaskhat) 双耐久（armor + fueled）
    if allow_sewing then
        local function PatchDualArmorFueled(inst)
            if inst == nil or inst.components == nil or inst.components.armor == nil then
                return
            end
            local armor = inst.components.armor
            armor.dontremove = true

            local old_ontakedamage = armor.ontakedamage
            armor.ontakedamage = function(target, damage_amount, absorbed, leftover)
                if type(old_ontakedamage) == "function" then
                    old_ontakedamage(target, damage_amount, absorbed, leftover)
                end
                if target:IsValid()
                    and target.components ~= nil
                    and target.components.armor ~= nil
                    and (target.components.armor.condition or 0) <= 0
                then
                    if target.components.fueled ~= nil and not target.components.fueled:IsEmpty() then
                        target.components.fueled:MakeEmpty()
                    else
                        HandleDepletedProtectedEquip(target, false)
                    end
                end
            end
        end

        env.AddPrefabPostInit("antsuit", PatchDualArmorFueled)
        env.AddPrefabPostInit("antmaskhat", PatchDualArmorFueled)
    end
end

return KeepRepairableEquip
