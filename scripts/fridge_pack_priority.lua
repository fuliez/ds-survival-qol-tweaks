-- ============================================================================
-- 模块 21：保鲜背包优先收纳易腐物品与食物
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特，日常 0.000ms 开销（纯原型级按需 Hook，不写存档）。
--
-- 核心机制：
--   1. 当玩家穿戴任意带 "fridge" 标签的保鲜类背包（巨人国保鲜背包 icepack、
--      海难海上麻袋 seasack、沃利厨师袋 spicepack 及第三方保鲜背包，天然兼容独立背包槽）时，
--      凡通过自动入包流程（地面拾取/V键一键拾取、箱子/冰箱/切斯特/船舱 Shift+点击转移、
--      采摘/烹饪锅/晒肉架/蜂箱收获、新制作道具等）进入身上的目标物品，优先收入保鲜背包：
--      先尝试合并到保鲜背包内同类未满堆叠，其次放入保鲜背包空槽；背包满时无缝回退主栏。
--   2. 三档可配置判定模式：
--      - "all_perishable"（默认）：全部带 perishable 组件的物品（所有会腐烂的食物与食材、
--        火腿棒/冰帽/西瓜帽/花环/花衬衫/花伞/棕榈叶伞/蛇骨法杖/南瓜灯等易腐装备、
--        冰块/荧光果/花瓣/树种，以及带饥饿倒计时的活体小动物）。
--      - "no_critters"：同上，但排除活体小动物（兔子/鸟/蝴蝶/蜜蜂/鼹鼠/螃蟹/龙虾/水母等）。
--      - "perishable_and_food"：全部带 perishable 物品 + 不腐烂的人类常规食物
--        （巨鹿眼球/犀牛角/曼德拉草/格罗姆黏液/荨麻叶等；严格排除腐烂食物/臭鸡蛋/
--        修剪杂草及木头/树枝/草/矿石/齿轮/金币等非人类 edible）。
--   3. 严格尊重玩家手动操作与边界安全：
--      - 显式指定主栏槽位（鼠标拖拽点击主栏格子、读档 Inventory:OnLoad）绝不拦截；
--      - 在保鲜背包内 Shift+点击 主动移出到主栏绝不弹回；
--      - 主栏原有装备穿戴后再卸下仍回主栏原位，而保鲜包取出或新拾取/制作装备卸下回保鲜包；
--      - 精准规避原版 InvSlot:TradeItem 遗留外部容器 prevslot 导致落回主栏的底层陷阱；
--      - 全程保留 OnPickup 单次触发、飞入动画 src_pos、新鲜度稀释与跨 DLC 兼容。
-- ============================================================================

local FridgePackPriority = {}

local HUMAN_FOOD_TYPES = {
    MEAT = true,
    VEGGIE = true,
    INSECT = true,
    SEEDS = true,
    GENERIC = true,
    RAW = true,
    TASTY = true,
}

-- 不腐烂但带默认 GENERIC/VEGGIE edible 的非日常人类食物（避免占保鲜包格位）
local EXCLUDED_NON_PERISHABLE_PREFABS = {
    spoiled_food = true,
    rottenegg = true,
    clippings = true,
}

local function IsFridgePack(pack)
    if pack == nil or not pack:IsValid() then
        return false
    end
    local cmp = pack.components
    if cmp == nil or cmp.container == nil then
        return false
    end
    return pack:HasTag("fridge")
end

-- 全 DLC 12 类活体可入包动物（兔子/鸟/蝴蝶/蜜蜂/蚊子/鼹鼠/螃蟹/龙虾/渡渡鸟/皮弗/活水母等）
-- 均具备 eater 或 health 组件，而常规食材/装备/鱼肉均不具备
local function IsLiveCritter(item)
    local cmp = item.components
    if cmp == nil then
        return false
    end
    return cmp.eater ~= nil or cmp.health ~= nil
end

local function ShouldPreferFridgePack(item, mode)
    if item == nil or not item:IsValid() then
        return false
    end
    local cmp = item.components
    if cmp == nil or cmp.inventoryitem == nil then
        return false
    end
    if cmp.inventoryitem.cangoincontainer == false then
        return false
    end

    -- 1. 核心判定：凡具备 perishable 组件，在 "fridge" 背包内均真实享受 50% 减速保鲜
    if cmp.perishable ~= nil then
        if mode == "no_critters" and IsLiveCritter(item) then
            return false
        end
        return true
    end

    -- 2. 可选扩展：不腐烂的人类常规食物（严格排除腐烂物、装备与木石金矿/齿轮等非人类食谱）
    if mode == "perishable_and_food" and cmp.edible ~= nil and cmp.equippable == nil then
        if item.prefab ~= nil and EXCLUDED_NON_PERISHABLE_PREFABS[item.prefab] then
            return false
        end
        local foodtype = cmp.edible.foodtype or "GENERIC"
        return HUMAN_FOOD_TYPES[foodtype] == true
    end

    return false
end

-- 检查保鲜背包当前是否能接纳该物品：
--   返回 "stack", slot_index （保鲜包内有同类未满堆叠）
--   或   "empty", slot_index （保鲜包内有可容纳空槽）
--   或   nil, nil            （保鲜包已满或拒收，应回退原版主栏流程）
local function FindFridgePackSlot(pack_cont, item)
    if pack_cont == nil or pack_cont.slots == nil then
        return nil, nil
    end

    local numslots = (pack_cont.GetNumSlots ~= nil and pack_cont:GetNumSlots()) or pack_cont.numslots or 0
    if numslots <= 0 then
        return nil, nil
    end

    -- 先校验 Container:GiveItem(item, nil, ...) 入口处不带槽位号的 CanTakeItemInSlot(item, nil)
    if pack_cont.CanTakeItemInSlot ~= nil and not pack_cont:CanTakeItemInSlot(item, nil) then
        return nil, nil
    end

    local stackable = item.components and item.components.stackable or nil

    -- 防止多件堆叠误入不支持堆叠的特殊第三方容器
    if pack_cont.acceptsstacks == false and stackable ~= nil and stackable:StackSize() > 1 then
        return nil, nil
    end

    -- 1. 优先寻找保鲜背包内同类未满堆叠
    if stackable ~= nil and pack_cont.acceptsstacks ~= false then
        local prefab = item.prefab
        for k = 1, numslots do
            local existing = pack_cont.slots[k]
            if existing ~= nil
                and existing:IsValid()
                and existing.prefab == prefab
                and existing.components ~= nil
                and existing.components.stackable ~= nil
                and not existing.components.stackable:IsFull()
            then
                if pack_cont.CanTakeItemInSlot == nil or pack_cont:CanTakeItemInSlot(item, k) then
                    return "stack", k
                end
            end
        end
    end

    -- 2. 其次寻找保鲜背包内第一个可接收该物品的空槽
    for k = 1, numslots do
        if pack_cont.slots[k] == nil then
            if pack_cont.CanTakeItemInSlot == nil or pack_cont:CanTakeItemInSlot(item, k) then
                return "empty", k
            end
        end
    end

    return nil, nil
end

function FridgePackPriority.Init(env, mode)
    if mode ~= "all_perishable" and mode ~= "no_critters" and mode ~= "perishable_and_food" then
        return
    end

    local GLOBAL = env.GLOBAL
    local type = GLOBAL.type

    -- 作用域状态（均受 pcall 无条件清理保护）
    local trade_from_overflow_depth = 0
    local trade_from_external_depth = 0
    local active_prefer_item = nil

    -- 1. 原型级 Hook InvSlot:TradeItem：区分「从保鲜背包取出」与「从外部箱子/容器移入」
    local invslot_hooked = false
    env.AddClassPostConstruct("widgets/invslot", function(self)
        if invslot_hooked then
            return
        end
        local mt = GLOBAL.getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) ~= "table" or type(cls.TradeItem) ~= "function" then
            return
        end
        invslot_hooked = true

        local old_trade = cls.TradeItem
        cls.TradeItem = function(slot_widget, stack_mod, ...)
            local get_player = GLOBAL.rawget(GLOBAL, "GetPlayer")
            local player = (type(get_player) == "function") and get_player() or nil
            local inv = player and player.components and player.components.inventory or nil
            local overflow = inv and inv.overflow or nil
            local overflow_cont = overflow and overflow.components and overflow.components.container or nil
            local src_cont = slot_widget ~= nil and slot_widget.container or nil

            local from_overflow = (overflow_cont ~= nil and src_cont == overflow_cont)
            local from_external = (inv ~= nil and src_cont ~= nil and src_cont ~= inv and not from_overflow)

            if from_overflow then
                trade_from_overflow_depth = trade_from_overflow_depth + 1
            elseif from_external then
                trade_from_external_depth = trade_from_external_depth + 1
            end

            local ok, r1, r2, r3 = GLOBAL.pcall(old_trade, slot_widget, stack_mod, ...)

            if from_overflow then
                trade_from_overflow_depth = trade_from_overflow_depth - 1
            elseif from_external then
                trade_from_external_depth = trade_from_external_depth - 1
            end

            if not ok then
                GLOBAL.error(r1, 0)
            end
            return r1, r2, r3
        end
    end)

    -- 2. 原型级 Hook Inventory:GiveItem 与 Inventory:GetNextAvailableSlot
    local inventory_hooked = false
    env.AddComponentPostInit("inventory", function(self)
        if inventory_hooked then
            return
        end
        local mt = GLOBAL.getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) ~= "table"
            or type(cls.GiveItem) ~= "function"
            or type(cls.GetNextAvailableSlot) ~= "function"
        then
            return
        end
        inventory_hooked = true

        local old_getnext = cls.GetNextAvailableSlot
        local old_giveitem = cls.GiveItem

        cls.GetNextAvailableSlot = function(inv, item, ...)
            if active_prefer_item ~= nil
                and item == active_prefer_item
                and inv ~= nil
                and IsFridgePack(inv.overflow)
                and ShouldPreferFridgePack(item, mode)
            then
                local pack_cont = inv.overflow.components.container
                local kind, pack_slot = FindFridgePackSlot(pack_cont, item)
                if kind == "stack" then
                    -- 直接指向保鲜背包内已有未满堆叠，由原版 GiveItem 执行 Put 合并与 leftovers 递归
                    return pack_slot, inv.overflow
                elseif kind == "empty" then
                    -- 返回 nil 令原版 GiveItem 跳过主栏空位，直接进入 elseif self.overflow 分支落入保鲜包空槽
                    return nil, inv.itemslots
                end
            end
            return old_getnext(inv, item, ...)
        end

        cls.GiveItem = function(inv, inst, slot, screen_src_pos, skipsound, dontDropOnFail, ...)
            local should_activate = false

            if slot == nil
                and trade_from_overflow_depth == 0
                and not GLOBAL.rawget(GLOBAL, "POPULATING")
                and inv ~= nil
                and IsFridgePack(inv.overflow)
                and ShouldPreferFridgePack(inst, mode)
            then
                local get_player = GLOBAL.rawget(GLOBAL, "GetPlayer")
                local player = (type(get_player) == "function") and get_player() or nil
                if player ~= nil and inv.inst == player then
                    local pack_cont = inv.overflow.components.container
                    local kind = FindFridgePackSlot(pack_cont, inst)
                    if kind ~= nil then
                        should_activate = true
                        -- 原版 InvSlot:TradeItem 从外部箱子移除物品时仅清了 prevcontainer 未清 prevslot，
                        -- 导致 GiveItem 误将箱子原槽位号当作主栏推荐槽位，此处仅在外部转入且确认进保鲜包时清空
                        if trade_from_external_depth > 0 and inst.prevcontainer == nil then
                            inst.prevslot = nil
                        end
                    end
                end
            end

            if not should_activate then
                if active_prefer_item ~= nil and active_prefer_item == inst then
                    local prev_item = active_prefer_item
                    active_prefer_item = nil
                    local ok, r1, r2, r3 = GLOBAL.pcall(old_giveitem, inv, inst, slot, screen_src_pos, skipsound, dontDropOnFail, ...)
                    active_prefer_item = prev_item
                    if not ok then
                        GLOBAL.error(r1, 0)
                    end
                    return r1, r2, r3
                end
                return old_giveitem(inv, inst, slot, screen_src_pos, skipsound, dontDropOnFail, ...)
            end

            local prev_item = active_prefer_item
            active_prefer_item = inst
            local ok, r1, r2, r3 = GLOBAL.pcall(old_giveitem, inv, inst, slot, screen_src_pos, skipsound, dontDropOnFail, ...)
            active_prefer_item = prev_item

            if not ok then
                GLOBAL.error(r1, 0)
            end

            -- 若易腐可穿戴物品经由 overflow:GiveItem 进入背包（原版该分支未调用 ToPocket），补齐安全收袋回调
            if r1
                and inst ~= nil
                and inst:IsValid()
                and inst.components ~= nil
                and inst.components.equippable ~= nil
                and not inst.components.equippable:IsEquipped()
                and inst.components.inventoryitem ~= nil
                and inst.components.inventoryitem.owner == inv.overflow
            then
                inst.components.equippable:ToPocket(inv.inst)
            end

            return r1, r2, r3
        end
    end)
end

return FridgePackPriority
