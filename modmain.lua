-- ============================================================================
-- 生存体验优化 (Survival QoL Tweaks)
-- 适用于《饥荒：单机版》（本体 / 巨人国 / 海难 / 哈姆雷特，API Version 6）
-- ============================================================================

Assets =
{
    Asset("ATLAS", "images/equip_slot_back.xml"),
    Asset("IMAGE", "images/equip_slot_back.tex"),
    Asset("ATLAS", "images/map_pins.xml"),
    Asset("IMAGE", "images/map_pins.tex"),
}

-- 注册大地图 8 色小旗子图集
AddMinimapAtlas("images/map_pins.xml")

-- 读取配置项
local REFINE_STACKS_MODE = GetModConfigData("refine_stacks")
if REFINE_STACKS_MODE == nil then
    REFINE_STACKS_MODE = "all"
end

local ENABLE_BACKPACK_SLOT = GetModConfigData("backpack_slot")
if ENABLE_BACKPACK_SLOT == nil then
    ENABLE_BACKPACK_SLOT = true
end

local BODY_VISUAL_PRIORITY = GetModConfigData("body_visual_priority") or "body"

local MAP_REVEAL_MULT = GetModConfigData("map_reveal_mult")
if type(MAP_REVEAL_MULT) ~= "number" then
    MAP_REVEAL_MULT = 1.75
end

local ENABLE_MAP_PINS = GetModConfigData("map_pins")
if ENABLE_MAP_PINS == nil then
    ENABLE_MAP_PINS = true
end

local MAP_PIN_LABELS = GetModConfigData("map_pin_labels") or "always"

local CHESTER_OPEN_RANGE_CFG = GetModConfigData("chester_open_range")
if CHESTER_OPEN_RANGE_CFG == nil then
    CHESTER_OPEN_RANGE_CFG = "sync_nearby"
end

local REMOTE_CONTAINER_SCOPE = GetModConfigData("remote_container_scope")
if REMOTE_CONTAINER_SCOPE == nil then
    REMOTE_CONTAINER_SCOPE = "chest_and_pet"
end

local ENABLE_ESC_CLOSE_CONTAINERS = GetModConfigData("esc_close_containers")
if ENABLE_ESC_CLOSE_CONTAINERS == nil then
    ENABLE_ESC_CLOSE_CONTAINERS = true
end

local SNOW_VISIBLE_ROADS = GetModConfigData("snow_visible_roads")
if SNOW_VISIBLE_ROADS == nil then
    SNOW_VISIBLE_ROADS = "frost"
end

local SnowVisibleRoads = nil
if SNOW_VISIBLE_ROADS ~= "off" then
    SnowVisibleRoads = GLOBAL.require("snow_visible_roads")
    for _, asset in ipairs(SnowVisibleRoads.GetRequiredAssets(Asset, SNOW_VISIBLE_ROADS)) do
        table.insert(Assets, asset)
    end
end

-- 解析远程容器交互距离：默认自动与「附近取材制作 (nearby_crafting)」的 search_radius 保持一致
local function ResolveChesterOpenRange(cfg)
    if type(cfg) == "number" then
        return cfg
    end
    if cfg == "sync_nearby" then
        local ok, nearby_radius = GLOBAL.pcall(function()
            if GLOBAL.GetModConfigData ~= nil then
                return GLOBAL.GetModConfigData("search_radius", "nearby_crafting")
            end
            return nil
        end)
        if ok and type(nearby_radius) == "number" and nearby_radius > 0 then
            return nearby_radius
        end
        return 12 -- 兜底与附近取材制作默认值一致（3 格地皮 = 12 单位）
    end
    return 0
end

local CHESTER_OPEN_RANGE = ResolveChesterOpenRange(CHESTER_OPEN_RANGE_CFG)

-- 汇总 12 个标点预设标签（优先读取 scripts/custom_pin_labels.lua 中的自定义项，其余使用 Mod 管理界面配置）
local DEFAULT_PIN_PRESETS = {
    "基地", "猪王", "牛群", "矿区",
    "Boss", "虫洞", "洞口", "齿轮",
    "沼泽", "资源", "危险", "传送",
}

local function LoadPinPresetLabels()
    local labels = {}
    local ok, custom = GLOBAL.pcall(GLOBAL.require, "custom_pin_labels")
    if ok and type(custom) == "table" then
        for _, item in ipairs(custom) do
            if type(item) == "string" and item ~= "" then
                table.insert(labels, item)
                if #labels >= 12 then
                    break
                end
            end
        end
    end

    if #labels < 12 then
        for idx = 1, 12 do
            if #labels >= 12 then
                break
            end
            local val = GetModConfigData("pin_preset_" .. tostring(idx))
            if val == nil then
                val = DEFAULT_PIN_PRESETS[idx]
            end
            if type(val) == "string" and val ~= "" then
                -- 若 custom_pin_labels 已指定部分槽位，仅补齐未重复项
                local dup = false
                for _, existing in ipairs(labels) do
                    if existing == val then
                        dup = true
                        break
                    end
                end
                if not dup then
                    table.insert(labels, val)
                end
            end
        end
    end

    return labels
end

-- 向各子模块暴露统一上下文
local ENV = {
    GLOBAL = GLOBAL,
    AddPrefabPostInit = AddPrefabPostInit,
    AddPrefabPostInitAny = AddPrefabPostInitAny,
    AddComponentPostInit = AddComponentPostInit,
    AddClassPostConstruct = AddClassPostConstruct,
    AddPlayerPostInit = AddPlayerPostInit,
    AddGamePostInit = AddGamePostInit,
    AddSimPostInit = AddSimPostInit,
}

-- 模块 1：精炼类物品堆叠上限对齐原材料
if REFINE_STACKS_MODE ~= "off" then
    local RefineStacks = GLOBAL.require("refine_stacks")
    RefineStacks.Init(ENV, REFINE_STACKS_MODE)
end

-- 模块 2：独立背包装备槽（服装/防具与背包分离）
if ENABLE_BACKPACK_SLOT then
    local BackpackSlot = GLOBAL.require("backpack_slot")
    BackpackSlot.Init(ENV, BODY_VISUAL_PRIORITY)
end

-- 模块 3：地图迷雾开启范围匹配最远视距
if MAP_REVEAL_MULT and MAP_REVEAL_MULT ~= 1.0 then
    local MapReveal = GLOBAL.require("map_reveal")
    MapReveal.Init(ENV, MAP_REVEAL_MULT)
end

-- 模块 4：大地图右键小旗子标点（8 色旗帜 + 命名 + 编辑/删除 + 可定制预设标签）
if ENABLE_MAP_PINS then
    local MapPins = GLOBAL.require("map_pins")
    MapPins.Init(ENV, {
        label_mode = MAP_PIN_LABELS,
        preset_labels = LoadPinPresetLabels(),
    })
end

-- 模块 5：储物容器与切斯特远程交互（木箱 / 冰箱 / 各 DLC 储物箱 / 切斯特 / 鹈鹕 / 鸟箱）
if CHESTER_OPEN_RANGE and CHESTER_OPEN_RANGE > 0 then
    local RemoteChester = GLOBAL.require("remote_chester")
    RemoteChester.Init(ENV, CHESTER_OPEN_RANGE, REMOTE_CONTAINER_SCOPE)
end

-- 模块 6：按 ESC 优先关闭打开的外部容器（不误关穿戴背包与驾驶船只）
if ENABLE_ESC_CLOSE_CONTAINERS then
    local EscCloseContainers = GLOBAL.require("esc_close_containers")
    EscCloseContainers.Init(ENV)
end

-- 模块 7：冬季积雪显露道路（自然生成小径/卵石路 + 卵石路/石板路地皮）
if SnowVisibleRoads ~= nil then
    SnowVisibleRoads.Init(ENV, SNOW_VISIBLE_ROADS)
end
