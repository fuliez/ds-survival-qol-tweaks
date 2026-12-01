-- ============================================================================
-- 模块 11：自定义快捷键一键拾取周围地面物品（严格同步「背包右键整理」五维优先级）
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特，零每帧开销（仅按键瞬间执行单次范围检索）。
--
-- 设计原则：
--   1. 严格复刻 inventory_organizer/scripts/organizer_sort.lua 的五维分类与排序规则：
--      ① 工具 / 照明 / 武器 → ② 穿戴装备 → ③ 人类常规食物 → ④ 可燃材料 → ⑤ 矿石宝石与杂物；
--      自动跨 Mod 读取「背包右键整理」的 tool_scope 与 perishable_order 配置（未安装时回落默认）。
--   2. 全 DLC 安全过滤边界：
--      - 仅拾取无归属且可入包（canbepickedup & cangoincontainer）的地面掉落物；
--      - 排除活体动物（含海难渡渡鸟 longpickup）、燃烧物、哈姆雷特商店/货架商品及未解除归属的猪镇公物、
--        已布置/已触发陷阱与地雷、点亮放置在地面的提灯等开启态机器、装有物品的地上容器、跨房间实体；
--      - 陆地状态下不跨水吸取漂浮物（跨水木桥桥面物品因返回 WOODFLOOR 可正常拾取）。
--   3. 零溢出安全入包（绝不污染鼠标光标 activeitem，绝不强行顶替身上背包）：
--      - 逐件计算主物品栏 + 穿戴背包 + 当前驾驶船舱的精确可容纳数量（含现有未满堆叠余量）；
--      - 若仅剩部分堆叠空间，使用 stackable:Get(can_take) 精准拆分拾取，多余部分留在原位；
--      - 满格时自动跳过无法放入的高优散件，仍继续把能叠加进已有半组堆叠的同类物品收齐。
-- ============================================================================

local QuickPickup = {}

local SEARCH_EXCLUDE_TAGS = { "INLIMBO", "INTERIOR_LIMBO", "FX", "NOCLICK", "DECOR", "player" }

-- ----------------------------------------------------------------------------
-- 以下分类常量与逻辑与 mods/inventory_organizer/scripts/organizer_sort.lua 保持 100% 一致
-- ----------------------------------------------------------------------------
local HUMAN_FOOD_TYPES = {
    MEAT = true,
    VEGGIE = true,
    INSECT = true,
    SEEDS = true,
    GENERIC = true,
    RAW = true,
    TASTY = true,
}

local BURNABLE_FUEL_TYPES = {
    BURNABLE = true,
    CORK = true,
    TAR = true,
    PIGTORCH = true,
}

local EXTRA_TOOL_PREFABS = {
    compass = true,
    sewing_kit = true,
    boatrepairkit = true,
    telescope = true,
    supertelescope = true,
    magnifying_glass = true,
    razor = true,
    pitchfork = true,
    fishingrod = true,
    bugnet = true,
    shears = true,
    saddlehorn = true,
    brush = true,
    featherpencil = true,
    diviningrod = true,
    cane = true,
    walkingstick = true,
    sail_stick = true,
    wind_conch = true,
    panflute = true,
    onemanband = true,
}

local LIGHT_TOOL_PREFABS = {
    torch = true,
    lighter = true,
    lantern = true,
    bottlelantern = true,
    minerhat = true,
    molehat = true,
    candlehat = true,
    pumpkin_lantern = true,
    tarlamp = true,
    cork_bat = false,
}

local FOOD_SUBORDER = {
    MEAT = 1,
    VEGGIE = 2,
    GENERIC = 3,
    TASTY = 3,
    RAW = 4,
    INSECT = 5,
    SEEDS = 6,
}

local function IsWorkTool(item)
    local cmp = item.components
    if cmp == nil then
        return false
    end
    if cmp.tool ~= nil
        or cmp.terraformer ~= nil
        or cmp.shaver ~= nil
        or cmp.fishingrod ~= nil
        or cmp.sewing ~= nil
        or cmp.drawingtool ~= nil
        or cmp.brush ~= nil
        or cmp.boatrepairer ~= nil
    then
        return true
    end
    if item.prefab and EXTRA_TOOL_PREFABS[item.prefab] then
        return true
    end
    return false
end

local function IsLightTool(item)
    if item.prefab and LIGHT_TOOL_PREFABS[item.prefab] then
        return true
    end
    local cmp = item.components
    if cmp == nil then
        return false
    end
    if cmp.lighter ~= nil then
        return true
    end
    if item:HasTag("light") and cmp.equippable ~= nil then
        return true
    end
    return false
end

local function IsWeaponTool(item)
    local cmp = item.components
    if cmp == nil then
        return false
    end
    if cmp.weapon ~= nil and cmp.equippable ~= nil then
        return true
    end
    if cmp.spellcaster ~= nil and cmp.equippable ~= nil then
        return true
    end
    return false
end

local function IsFoodItem(item)
    local cmp = item.components
    if cmp == nil or cmp.edible == nil then
        return false
    end
    if cmp.equippable ~= nil then
        return false
    end
    local foodtype = cmp.edible.foodtype or "GENERIC"
    return HUMAN_FOOD_TYPES[foodtype] == true
end

local function IsBurnableMaterial(item)
    local cmp = item.components
    if cmp == nil then
        return false
    end
    if cmp.armor ~= nil or cmp.container ~= nil or cmp.insulator ~= nil or cmp.waterproofer ~= nil then
        return false
    end
    if cmp.fuel ~= nil then
        local fueltype = cmp.fuel.fueltype or "BURNABLE"
        if BURNABLE_FUEL_TYPES[fueltype] then
            return true
        end
    end
    return false
end

local function IsWearableItem(item)
    local cmp = item.components
    if cmp == nil or cmp.equippable == nil then
        return false
    end
    if cmp.stackable ~= nil then
        return false
    end
    return true
end

local function ClassifyItem(item, tool_scope)
    tool_scope = tool_scope or "all"

    -- 1. 工具类（作业工具 > 照明 > 武器）
    if IsWorkTool(item) then
        return 1, 1
    end
    if (tool_scope == "all" or tool_scope == "tools_and_light") and IsLightTool(item) then
        return 1, 2
    end
    if tool_scope == "all" and IsWeaponTool(item) then
        return 1, 3
    end

    -- 2. 穿戴装备（护甲 > 头部 > 身体/护符/背包 > 手持非工具 > 船只装备）
    if IsWearableItem(item) then
        local cmp = item.components
        local eslot = cmp.equippable.equipslot
        if cmp.armor ~= nil then
            return 2, 1
        elseif eslot == "head" then
            return 2, 2
        elseif eslot == "body" or eslot == "back" or eslot == "neck" then
            return 2, 3
        elseif eslot == "hands" then
            return 2, 4
        else
            return 2, 5
        end
    end

    -- 3. 人类常规食物
    if IsFoodItem(item) then
        local foodtype = item.components.edible.foodtype or "GENERIC"
        local sub = FOOD_SUBORDER[foodtype] or 4
        if item:HasTag("preparedfood") then
            sub = 0
        elseif item.prefab == "petals" or item.prefab == "petals_evil" then
            sub = 7
        end
        return 3, sub
    end

    -- 4. 可燃烧材料
    if IsBurnableMaterial(item) then
        local fuelval = item.components.fuel and item.components.fuel.fuelvalue or 0
        if fuelval >= 45 then
            return 4, 1
        elseif fuelval >= 15 then
            return 4, 2
        else
            return 4, 3
        end
    end

    -- 5. 矿石 / 宝石 / 其他杂物
    local cmp = item.components
    if cmp ~= nil then
        if cmp.edible ~= nil and cmp.edible.foodtype == "ELEMENTAL" then
            return 5, 1
        elseif item:HasTag("gem") then
            return 5, 2
        end
    end
    return 5, 3
end

local function ReadOrganizerConfig(GLOBAL)
    local tool_scope = "all"
    local perishable_order = "low_first"
    local get_cfg = GLOBAL.rawget(GLOBAL, "GetModConfigData")
    if type(get_cfg) == "function" then
        local ok1, ts = GLOBAL.pcall(get_cfg, "tool_scope", "inventory_organizer")
        if ok1 and (ts == "all" or ts == "tools_and_light" or ts == "tools_only") then
            tool_scope = ts
        end
        local ok2, po = GLOBAL.pcall(get_cfg, "perishable_order", "inventory_organizer")
        if ok2 and (po == "low_first" or po == "high_first") then
            perishable_order = po
        end
    end
    return tool_scope, perishable_order
end

local function IsEligiblePickupItem(ent, player, world, is_boating)
    if ent == nil or ent == player or not ent:IsValid() then
        return false
    end
    local cmp = ent.components
    if cmp == nil or cmp.inventoryitem == nil then
        return false
    end
    local invitem = cmp.inventoryitem

    if invitem.owner ~= nil then
        return false
    end
    if not invitem.canbepickedup then
        return false
    end
    -- 排除不可入包物品（如地上背包本体与特殊重物，绝不顶替玩家身上背包）
    if invitem.cangoincontainer == false then
        return false
    end
    -- 排除海难/哈姆雷特活体渡渡鸟等长动作拾取实体
    if invitem.longpickup then
        return false
    end

    if ent:HasTag("INLIMBO")
        or ent:HasTag("INTERIOR_LIMBO")
        or ent:HasTag("sunken")
        or ent:HasTag("FX")
        or ent:HasTag("NOCLICK")
        or ent:HasTag("bookshelfed")
        or ent:HasTag("cost_one_oinc")
        or ent:HasTag("trinket_pedestal")
    then
        return false
    end

    -- 仅排除高空坠落物（如椰子树高空坠落的椰子 y > 2），允许刚掉落弹跳中或低空卡住 falling 标签的普通掉落物直接拾取
    if ent:HasTag("falling") and ent.Transform ~= nil then
        local _, iy, _ = ent.Transform:GetWorldPosition()
        if iy ~= nil and iy > 2.0 then
            return false
        end
    end

    -- 排除燃烧中且不可燃拾的物品
    if cmp.burnable ~= nil and cmp.burnable:IsBurning() and not invitem.canbepickedupwhileburning then
        return false
    end

    -- 严格保护哈姆雷特商店、货架展品与未解除归属的猪镇公共物品（防误偷招来猪卫）
    if ent.onshelf ~= nil
        or ent.bookshelf ~= nil
        or ent.prefab == "shelf_slot"
        or cmp.shelfer ~= nil
        or cmp.shopped ~= nil
        or cmp.shopdispenser ~= nil
    then
        return false
    end
    if cmp.citypossession ~= nil and cmp.citypossession.enabled and cmp.citypossession.cityID ~= nil then
        return false
    end

    -- 排除已布置或已触发的陷阱与地雷
    if cmp.trap ~= nil and (cmp.trap.isset or cmp.trap.issprung) then
        return false
    end
    if cmp.mine ~= nil and not cmp.mine.inactive then
        return false
    end

    -- 排除地面处于开启状态的照明/机器（例如故意扔地上照亮营地的提灯）
    if cmp.machine ~= nil and cmp.machine.IsOn ~= nil and cmp.machine:IsOn() then
        return false
    end

    -- 排除装有物品的地面容器本体
    if cmp.container ~= nil and cmp.container.IsEmpty ~= nil and not cmp.container:IsEmpty() then
        return false
    end

    -- 海难/哈姆雷特下，陆地行走时不跨水吸取水面漂浮物（木桥桥面实体返回 WOODFLOOR，可正常拾取）
    if not is_boating and world ~= nil and world.Map ~= nil and world.Map.IsWater ~= nil then
        local tile = nil
        if ent.GetCurrentTileType ~= nil then
            tile = ent:GetCurrentTileType()
        elseif ent.Transform ~= nil then
            local ix, iy, iz = ent.Transform:GetWorldPosition()
            tile = world.Map:GetTileAtPoint(ix, iy, iz)
        end
        if tile ~= nil and world.Map:IsWater(tile) then
            return false
        end
    end

    return true
end

-- 精确计算当前玩家物品栏 + 穿戴背包 + 当前驾驶船舱还能装下多少个该物品（绝不计入 activeitem）
local function GetAvailableCapacity(inv, item)
    if inv == nil or item == nil or not item:IsValid() then
        return 0
    end
    local stackable = item.components and item.components.stackable or nil
    local is_stackable = stackable ~= nil
    local maxsize = is_stackable and (stackable.maxsize or 1) or 1
    local prefab = item.prefab
    local capacity = 0

    -- 1. 装备槽已装备的可堆叠物（如投掷物 equipstack）
    if is_stackable and inv.equipslots ~= nil then
        for _, v in pairs(inv.equipslots) do
            if v ~= nil and v:IsValid()
                and v.prefab == prefab
                and v.components ~= nil
                and v.components.equippable ~= nil
                and v.components.equippable.equipstack
                and v.components.stackable ~= nil
                and not v.components.stackable:IsFull()
            then
                local room = (v.components.stackable.maxsize or maxsize) - (v.components.stackable:StackSize() or 0)
                if room > 0 then
                    capacity = capacity + room
                end
            end
        end
    end

    -- 2. 主物品栏（现有未满堆叠 + 空槽位）
    local num_main = (inv.GetNumSlots and inv:GetNumSlots()) or inv.maxslots or 0
    for k = 1, num_main do
        local v = inv.itemslots ~= nil and inv.itemslots[k] or nil
        if v == nil then
            if inv.CanTakeItemInSlot == nil or inv:CanTakeItemInSlot(item, k) then
                capacity = capacity + maxsize
                if not is_stackable then
                    return 1
                end
            end
        elseif is_stackable
            and v:IsValid()
            and v.prefab == prefab
            and v.components ~= nil
            and v.components.stackable ~= nil
            and not v.components.stackable:IsFull()
        then
            local room = (v.components.stackable.maxsize or maxsize) - (v.components.stackable:StackSize() or 0)
            if room > 0 then
                capacity = capacity + room
            end
        end
    end

    -- 辅助：检查附加容器（穿戴背包 / 驾驶中的船舱）
    local function AddContainerCapacity(cont)
        if cont == nil or cont.slots == nil then
            return
        end
        local num = (cont.GetNumSlots and cont:GetNumSlots()) or cont.numslots or 0
        for k = 1, num do
            local v = cont.slots[k]
            if v == nil then
                if cont.CanTakeItemInSlot == nil or cont:CanTakeItemInSlot(item, k) then
                    capacity = capacity + maxsize
                    if not is_stackable then
                        return
                    end
                end
            elseif is_stackable
                and cont.acceptsstacks ~= false
                and v:IsValid()
                and v.prefab == prefab
                and v.components ~= nil
                and v.components.stackable ~= nil
                and not v.components.stackable:IsFull()
            then
                local room = (v.components.stackable.maxsize or maxsize) - (v.components.stackable:StackSize() or 0)
                if room > 0 then
                    capacity = capacity + room
                end
            end
        end
    end

    -- 3. 穿戴背包（overflow）
    if inv.overflow ~= nil and inv.overflow:IsValid() and inv.overflow.components ~= nil and inv.overflow.components.container ~= nil then
        AddContainerCapacity(inv.overflow.components.container)
        if not is_stackable and capacity > 0 then
            return 1
        end
    end

    -- 4. 海难/哈姆雷特当前驾驶中的船舱
    local owner = inv.inst
    local driver = owner ~= nil and owner.components and owner.components.driver or nil
    if driver ~= nil and driver.GetIsDriving ~= nil and driver:GetIsDriving() then
        local vehicle = driver.vehicle
        if vehicle ~= nil and vehicle:IsValid() and vehicle.components ~= nil and vehicle.components.container ~= nil then
            AddContainerCapacity(vehicle.components.container)
        end
    end

    return capacity
end

local function BuildItemEntry(item, px, pz, tool_scope)
    local stacksize = 1
    if item.components ~= nil and item.components.stackable ~= nil then
        stacksize = item.components.stackable:StackSize() or 1
    end

    local percent = 1
    local is_perishable = false
    local cmp = item.components
    if cmp ~= nil then
        if cmp.perishable ~= nil and cmp.perishable.GetPercent ~= nil then
            percent = cmp.perishable:GetPercent() or 1
            is_perishable = true
        elseif cmp.finiteuses ~= nil and cmp.finiteuses.GetPercent ~= nil then
            percent = cmp.finiteuses:GetPercent() or 1
        elseif cmp.fueled ~= nil and cmp.fueled.GetPercent ~= nil then
            percent = cmp.fueled:GetPercent() or 1
        elseif cmp.armor ~= nil and cmp.armor.GetPercent ~= nil then
            percent = cmp.armor:GetPercent() or 1
        end
    end

    local cat, subcat = ClassifyItem(item, tool_scope)
    local ix, _, iz = item.Transform:GetWorldPosition()
    local dx = ix - px
    local dz = iz - pz

    return {
        item = item,
        prefab = item.prefab or "",
        category = cat,
        subcategory = subcat,
        stacksize = stacksize,
        percent = percent,
        is_perishable = is_perishable,
        dist_sq = dx * dx + dz * dz,
    }
end

local function MakePickupComparator(perishable_order)
    return function(a, b)
        if a.category ~= b.category then
            return a.category < b.category
        end
        if a.subcategory ~= b.subcategory then
            return a.subcategory < b.subcategory
        end
        if a.prefab ~= b.prefab then
            return a.prefab < b.prefab
        end
        if a.stacksize ~= b.stacksize then
            return a.stacksize > b.stacksize
        end
        if a.percent ~= b.percent then
            if a.is_perishable and perishable_order == "low_first" then
                return a.percent < b.percent
            else
                return a.percent > b.percent
            end
        end
        return a.dist_sq < b.dist_sq
    end
end

local function CanPlayerQuickPickup(GLOBAL, player)
    if player == nil or not player:IsValid() or player.Transform == nil then
        return false
    end
    if player:HasTag("playerghost") then
        return false
    end
    local cmp = player.components
    if cmp == nil or cmp.inventory == nil then
        return false
    end
    if cmp.health ~= nil and cmp.health.IsDead ~= nil and cmp.health:IsDead() then
        return false
    end
    if player.sg ~= nil then
        if player.sg:HasStateTag("dead")
            or player.sg:HasStateTag("sleeping")
            or player.sg:HasStateTag("frozen")
            or player.sg:HasStateTag("nopredict")
        then
            return false
        end
    end
    return true
end

local function ExecuteQuickPickup(GLOBAL, player, radius)
    if not CanPlayerQuickPickup(GLOBAL, player) then
        return false
    end

    local TheSim = GLOBAL.TheSim
    local Vector3 = GLOBAL.Vector3
    local world = GLOBAL.GetWorld and GLOBAL.GetWorld() or nil
    local inv = player.components.inventory
    local driver = player.components.driver
    local is_boating = (driver ~= nil and driver.GetIsDriving ~= nil and driver:GetIsDriving()) and true or false

    local px, py, pz = player.Transform:GetWorldPosition()
    local ents = TheSim:FindEntities(px, py, pz, radius, nil, SEARCH_EXCLUDE_TAGS)
    if ents == nil or #ents == 0 then
        return false
    end

    local tool_scope, perishable_order = ReadOrganizerConfig(GLOBAL)
    local candidates = {}
    for i = 1, #ents do
        local ent = ents[i]
        if IsEligiblePickupItem(ent, player, world, is_boating) then
            table.insert(candidates, BuildItemEntry(ent, px, pz, tool_scope))
        end
    end

    if #candidates == 0 then
        return false
    end

    table.sort(candidates, MakePickupComparator(perishable_order))

    local picked_count = 0
    local skipped_full = 0

    for i = 1, #candidates do
        local item = candidates[i].item
        if item ~= nil and item:IsValid() and item.components ~= nil and item.components.inventoryitem ~= nil and item.components.inventoryitem.owner == nil then
            local capacity = GetAvailableCapacity(inv, item)
            if capacity > 0 then
                local ix, iy, iz = item.Transform:GetWorldPosition()
                local screen_pos = nil
                if TheSim.GetScreenPos ~= nil and Vector3 ~= nil then
                    screen_pos = Vector3(TheSim:GetScreenPos(ix, iy, iz))
                end

                local target_item = item
                local stackable = item.components.stackable
                if stackable ~= nil then
                    local cur_size = stackable:StackSize() or 1
                    if capacity < cur_size then
                        -- 仅取能装下的数量，剩余堆叠原位保留在地面
                        target_item = stackable:Get(capacity)
                    end
                end

                if target_item ~= nil and target_item:IsValid() then
                    -- 清除过期的 prevslot/prevcontainer，避免塞入已关闭或无关旧容器
                    target_item.prevslot = nil
                    target_item.prevcontainer = nil
                    if target_item:HasTag("falling") then
                        target_item:RemoveTag("falling")
                    end

                    player:PushEvent("onpickup", { item = target_item })
                    if target_item:IsValid() then
                        local ok = inv:GiveItem(target_item, nil, screen_pos, true, true)
                        if ok or not target_item:IsValid() then
                            picked_count = picked_count + 1
                        end
                    else
                        picked_count = picked_count + 1
                    end
                end
            else
                skipped_full = skipped_full + 1
            end
        end
    end

    if picked_count > 0 then
        if player.SoundEmitter ~= nil then
            player.SoundEmitter:PlaySound("dontstarve/HUD/collect_resource")
        end
        return true
    elseif skipped_full > 0 then
        local TheFrontEnd = GLOBAL.rawget(GLOBAL, "TheFrontEnd")
        if TheFrontEnd ~= nil and TheFrontEnd.GetSound ~= nil then
            TheFrontEnd:GetSound():PlaySound("dontstarve/HUD/click_negative")
        end
    end

    return false
end

function QuickPickup.Init(env, opts)
    local GLOBAL = env.GLOBAL
    local type = GLOBAL.type

    opts = opts or {}
    local key_name = opts.key_name
    local radius = tonumber(opts.radius) or 8
    if radius <= 0 then
        radius = 8
    end

    if type(key_name) ~= "string" or key_name == "" or key_name == "OFF" then
        return
    end

    local keycode = GLOBAL.rawget(GLOBAL, "KEY_" .. key_name)
    if type(keycode) ~= "number" then
        return
    end

    -- 兼容极少数虚拟键盘/远程桌面发送大写 ASCII (65..90，constants.lua 中无冲突键码)
    local upper_keycode = nil
    if keycode >= 97 and keycode <= 122 then
        upper_keycode = keycode - 32
    end

    env.AddClassPostConstruct("screens/playerhud", function(self)
        local old_onrawkey = self.OnRawKey
        if type(old_onrawkey) ~= "function" then
            return
        end

        self.OnRawKey = function(hud, key, down, ...)
            if old_onrawkey(hud, key, down, ...) then
                return true
            end

            if down and (key == keycode or (upper_keycode ~= nil and key == upper_keycode)) and hud.shown then
                local is_paused_fn = GLOBAL.rawget(GLOBAL, "IsPaused")
                if type(is_paused_fn) == "function" and is_paused_fn() then
                    return false
                end

                -- 注意：绝不在此处检查 TheInput:IsKeyDown(KEY_ALT / KEY_CTRL)。
                -- 单机版窗口失焦（如 Alt+Tab 切窗、Ctrl+Shift/Ctrl+Space 切输入法、截图热键或远程桌面）
                -- 会丢失修饰键抬起事件导致 IsKeyDown 长期卡死为 true，从而让一键拾取反复失效；
                -- PlayerHud:OnRawKey 仅在主游戏界面为顶层时触发（天然隔离暂停/地图/控制台/弹窗），
                -- 且主画面无文本剪贴板组合键，无需依赖容易卡死的修饰键轮询。
                local owner = hud.owner or (GLOBAL.GetPlayer and GLOBAL.GetPlayer() or nil)
                if owner ~= nil then
                    ExecuteQuickPickup(GLOBAL, owner, radius)
                    return true
                end
            end

            return false
        end
    end)
end

return QuickPickup
