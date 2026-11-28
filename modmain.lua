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

-- 向各子模块暴露统一上下文
local ENV = {
    GLOBAL = GLOBAL,
    AddPrefabPostInit = AddPrefabPostInit,
    AddPrefabPostInitAny = AddPrefabPostInitAny,
    AddComponentPostInit = AddComponentPostInit,
    AddClassPostConstruct = AddClassPostConstruct,
    AddPlayerPostInit = AddPlayerPostInit,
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

-- 模块 4：大地图右键小旗子标点（8 色旗帜 + 命名 + 编辑/删除）
if ENABLE_MAP_PINS then
    local MapPins = GLOBAL.require("map_pins")
    MapPins.Init(ENV, MAP_PIN_LABELS)
end
