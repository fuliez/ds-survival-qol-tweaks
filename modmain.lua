-- ============================================================================
-- 生存体验优化 (Survival QoL Tweaks)
-- 适用于《饥荒：单机版》（本体 / 巨人国 / 海难 / 哈姆雷特，API Version 6）
-- ============================================================================

Assets =
{
    Asset("ATLAS", "images/equip_slot_back.xml"),
    Asset("IMAGE", "images/equip_slot_back.tex"),
    Asset("ATLAS", "images/equip_slot_neck.xml"),
    Asset("IMAGE", "images/equip_slot_neck.tex"),
    Asset("ATLAS", "images/map_pins.xml"),
    Asset("IMAGE", "images/map_pins.tex"),
    Asset("ATLAS", "images/boss_map_icons.xml"),
    Asset("IMAGE", "images/boss_map_icons.tex"),
    Asset("ATLAS", "images/eyebone_map_icons.xml"),
    Asset("IMAGE", "images/eyebone_map_icons.tex"),
}

-- 注册大地图 8 色小旗子图集
AddMinimapAtlas("images/map_pins.xml")

-- 读取配置项
local REFINE_STACKS_MODE = GetModConfigData("refine_stacks")
if REFINE_STACKS_MODE == nil then
    REFINE_STACKS_MODE = "all"
end

local ENABLE_TALLBIRDEGG_STACK = GetModConfigData("tallbirdegg_stack")
if ENABLE_TALLBIRDEGG_STACK == nil then
    ENABLE_TALLBIRDEGG_STACK = true
end

local ENABLE_BACKPACK_SLOT = GetModConfigData("backpack_slot")
if ENABLE_BACKPACK_SLOT == nil then
    ENABLE_BACKPACK_SLOT = true
end

local ENABLE_AMULET_SLOT = GetModConfigData("amulet_slot")
if ENABLE_AMULET_SLOT == nil then
    ENABLE_AMULET_SLOT = true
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

local EYEBONE_MAP_MODE = GetModConfigData("eyebone_map_mode")
if EYEBONE_MAP_MODE == nil then
    EYEBONE_MAP_MODE = "always"
end

-- 仅已探索区域模式需要把宠物箱召唤物徽章图集注册给引擎原生 MiniMap
if EYEBONE_MAP_MODE == "explored" then
    AddMinimapAtlas("images/eyebone_map_icons.xml")
end

local BOSS_MAP_MODE = GetModConfigData("boss_map_mode")
if BOSS_MAP_MODE == nil then
    BOSS_MAP_MODE = "always"
end

local BOSS_MAP_SCOPE = GetModConfigData("boss_map_scope") or "all"
local BOSS_MAP_LABELS = GetModConfigData("boss_map_labels") or "name_hover_hp"

local BOSS_HEALTH_BAR_MODE = GetModConfigData("boss_health_bar")
if BOSS_HEALTH_BAR_MODE == nil then
    BOSS_HEALTH_BAR_MODE = "smart"
end

local BOSS_HEALTH_BAR_SCOPE_CFG = GetModConfigData("boss_health_bar_scope") or "sync_map"
local BOSS_HEALTH_BAR_SCOPE = (BOSS_HEALTH_BAR_SCOPE_CFG == "sync_map") and BOSS_MAP_SCOPE or BOSS_HEALTH_BAR_SCOPE_CFG

-- 仅已探索区域模式需要把 Boss 专属徽章图集注册给引擎原生 MiniMap
if BOSS_MAP_MODE == "explored" then
    AddMinimapAtlas("images/boss_map_icons.xml")
end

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

local ENABLE_HAMMER_FULL_REFUND = GetModConfigData("hammer_full_refund")
if ENABLE_HAMMER_FULL_REFUND == nil then
    ENABLE_HAMMER_FULL_REFUND = true
end

local ENABLE_FLINGOMATIC_RANGE = GetModConfigData("flingomatic_range")
if ENABLE_FLINGOMATIC_RANGE == nil then
    ENABLE_FLINGOMATIC_RANGE = true
end

local ENABLE_FLINGOMATIC_IGNORE_FIREPIT = GetModConfigData("flingomatic_ignore_firepit")
if ENABLE_FLINGOMATIC_IGNORE_FIREPIT == nil then
    ENABLE_FLINGOMATIC_IGNORE_FIREPIT = true
end

local BATCH_CRAFT_SPEEDUP = GetModConfigData("batch_craft_speedup")
if type(BATCH_CRAFT_SPEEDUP) ~= "number" then
    BATCH_CRAFT_SPEEDUP = 4
end

local CRAFT_TAB_SOUND = GetModConfigData("craft_tab_sound")
if CRAFT_TAB_SOUND == nil then
    CRAFT_TAB_SOUND = "off"
end

local CRAFT_TAB_BOUNCE = GetModConfigData("craft_tab_bounce")
if CRAFT_TAB_BOUNCE == nil then
    CRAFT_TAB_BOUNCE = "off"
end

local ANCIENT_PROTOTYPE_UNLOCK = GetModConfigData("ancient_prototype_unlock")
if ANCIENT_PROTOTYPE_UNLOCK == nil then
    ANCIENT_PROTOTYPE_UNLOCK = "ancient_only"
end

local KEEP_REPAIRABLE_EQUIP = GetModConfigData("keep_repairable_equip")
if KEEP_REPAIRABLE_EQUIP == nil then
    KEEP_REPAIRABLE_EQUIP = "all"
end

local ROCKY_LEASH_MODE = GetModConfigData("rocky_leash_mode")
if ROCKY_LEASH_MODE == nil then
    ROCKY_LEASH_MODE = "smart"
end

local FRIDGE_PACK_PRIORITY = GetModConfigData("fridge_pack_priority")
if FRIDGE_PACK_PRIORITY == nil then
    FRIDGE_PACK_PRIORITY = "all_perishable"
end

local ADVENTURE_KEEP_CHARACTER = GetModConfigData("adventure_keep_character")
if ADVENTURE_KEEP_CHARACTER == nil then
    ADVENTURE_KEEP_CHARACTER = "ask"
end

local QUICK_PICKUP_KEY = GetModConfigData("quick_pickup_key")
if type(QUICK_PICKUP_KEY) ~= "string" then
    QUICK_PICKUP_KEY = "V"
end

local QUICK_PICKUP_RANGE = GetModConfigData("quick_pickup_range")
if type(QUICK_PICKUP_RANGE) ~= "number" or QUICK_PICKUP_RANGE <= 0 then
    QUICK_PICKUP_RANGE = 8
end

local QUICK_PICKUP_BAIT_GUARD = GetModConfigData("quick_pickup_bait_guard")
if QUICK_PICKUP_BAIT_GUARD ~= "smart" and QUICK_PICKUP_BAIT_GUARD ~= "basic" and QUICK_PICKUP_BAIT_GUARD ~= "off" then
    QUICK_PICKUP_BAIT_GUARD = "smart"
end

local CAMERA_RESET_KEY = GetModConfigData("camera_reset_key")
if type(CAMERA_RESET_KEY) ~= "string" then
    CAMERA_RESET_KEY = "MOUSE_MIDDLE"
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
    AddStategraphPostInit = AddStategraphPostInit,
    AddPlayerPostInit = AddPlayerPostInit,
    AddGamePostInit = AddGamePostInit,
    AddSimPostInit = AddSimPostInit,
}

-- 模块 1：精炼类物品堆叠上限对齐原材料
if REFINE_STACKS_MODE ~= "off" then
    local RefineStacks = GLOBAL.require("refine_stacks")
    RefineStacks.Init(ENV, REFINE_STACKS_MODE)
end

-- 模块 22：高脚鸟蛋叠放（生/煎高脚鸟蛋上限对齐普通鸡蛋 40，叠放态暂停孵化防误孵吞蛋）
if ENABLE_TALLBIRDEGG_STACK then
    local TallbirdEggStack = GLOBAL.require("tallbirdegg_stack")
    TallbirdEggStack.Init(ENV)
end

-- 模块 2：独立背包装备槽（服装/防具与背包分离）
if ENABLE_BACKPACK_SLOT then
    local BackpackSlot = GLOBAL.require("backpack_slot")
    BackpackSlot.Init(ENV, BODY_VISUAL_PRIORITY)
end

-- 模块 12：独立护符装备槽（位于装备栏最右侧 EQUIPSLOTS.NECK）
if ENABLE_AMULET_SLOT then
    local AmuletSlot = GLOBAL.require("amulet_slot")
    AmuletSlot.Init(ENV, BODY_VISUAL_PRIORITY)
end

-- 海难船耐久度防遮挡兼容（即使关闭额外装备槽，仍修复工坊「状态显示」在哈姆雷特兼容海难下船耐久被装备栏顶边截断的问题）
GLOBAL.require("equip_slot_core").EnsureBoatBadgeVisibility(ENV)

-- 模块 3：地图迷雾开启范围匹配最远视距
if MAP_REVEAL_MULT and MAP_REVEAL_MULT ~= 1.0 then
    local MapReveal = GLOBAL.require("map_reveal")
    MapReveal.Init(ENV, MAP_REVEAL_MULT)
end

-- 模块 23：切斯特眼骨与全 DLC 宠物箱召唤物地图位置显示（先于 map_pins 挂载，严格位于标点命名弹窗之下）
if EYEBONE_MAP_MODE == "always" or EYEBONE_MAP_MODE == "explored" then
    local EyeboneMapIcons = GLOBAL.require("eyebone_map_icons")
    EyeboneMapIcons.Init(ENV, EYEBONE_MAP_MODE)
end

-- 模块 14：Boss 地图位置显示（先于 map_pins 挂载，确保浮层严格位于标点命名弹窗之下）
if BOSS_MAP_MODE == "always" or BOSS_MAP_MODE == "explored" then
    local BossMapIcons = GLOBAL.require("boss_map_icons")
    BossMapIcons.Init(ENV, {
        mode = BOSS_MAP_MODE,
        scope = BOSS_MAP_SCOPE,
        label_mode = BOSS_MAP_LABELS,
    })
end

-- 模块 15：Boss 战斗血条（屏幕顶部居中主/副双血条，共享 BossTrackerCore 与 18 枚专属徽章）
if BOSS_HEALTH_BAR_MODE == "smart" or BOSS_HEALTH_BAR_MODE == "combat_only" then
    local BossHealthBar = GLOBAL.require("boss_health_bar")
    BossHealthBar.Init(ENV, {
        mode = BOSS_HEALTH_BAR_MODE,
        scope = BOSS_HEALTH_BAR_SCOPE,
    })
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

-- 模块 8：用锤子锤拆建筑/家具不亏损材料（玩家锤拆 100% 返还配方材料）
if ENABLE_HAMMER_FULL_REFUND then
    local HammerFullRefund = GLOBAL.require("hammer_full_refund")
    HammerFullRefund.Init(ENV)
end

-- 模块 9：雪球发射器优化（左键切换常驻范围圈 + 不主动瞄准且免疫溅射熄灭营地火坑）
if ENABLE_FLINGOMATIC_RANGE or ENABLE_FLINGOMATIC_IGNORE_FIREPIT then
    local FlingomaticTweaks = GLOBAL.require("flingomatic_tweaks")
    FlingomaticTweaks.Init(ENV, {
        enable_range = ENABLE_FLINGOMATIC_RANGE,
        ignore_firepit = ENABLE_FLINGOMATIC_IGNORE_FIREPIT,
    })
end

-- 模块 10：批量制作同种物品 & 火上连烤同种食物渐进加速 + 长按连做优化
if BATCH_CRAFT_SPEEDUP and BATCH_CRAFT_SPEEDUP >= 2 then
    local BatchCraftSpeedup = GLOBAL.require("batch_craft_speedup")
    BatchCraftSpeedup.Init(ENV, BATCH_CRAFT_SPEEDUP)
end

-- 模块 19：左侧制作栏可制作提示音与图标跳动自定义开关（保留静态绿底与灯泡）
if CRAFT_TAB_SOUND ~= "on" or CRAFT_TAB_BOUNCE ~= "on" then
    local CraftTabFeedback = GLOBAL.require("craft_tab_feedback")
    CraftTabFeedback.Init(ENV, {
        sound_mode = CRAFT_TAB_SOUND,
        bounce_mode = CRAFT_TAB_BOUNCE,
    })
end

-- 模块 16：远古科技（及可选海难黑曜石科技）原型蓝图解锁
if ANCIENT_PROTOTYPE_UNLOCK == "ancient_only" or ANCIENT_PROTOTYPE_UNLOCK == "ancient_and_obsidian" then
    local AncientPrototypeUnlock = GLOBAL.require("ancient_prototype_unlock")
    AncientPrototypeUnlock.Init(ENV, ANCIENT_PROTOTYPE_UNLOCK)
end

-- 模块 17：可修复消耗类装备耐久归 0 不消失（0% 自动卸下进背包并禁止穿戴，修复后恢复）
if KEEP_REPAIRABLE_EQUIP == "all" or KEEP_REPAIRABLE_EQUIP == "refuel_only" then
    local KeepRepairableEquip = GLOBAL.require("keep_repairable_equip")
    KeepRepairableEquip.Init(ENV, KEEP_REPAIRABLE_EQUIP)
end

-- 模块 18：雇佣石虾瞬移行为优化（智能围闭防越狱 / 仅地表禁用 / 完全禁用 + 虫洞/洞穴/室内门联动）
if ROCKY_LEASH_MODE == "smart" or ROCKY_LEASH_MODE == "surface_disable" or ROCKY_LEASH_MODE == "disable" then
    local RockyLeashTweaks = GLOBAL.require("rocky_leash_tweaks")
    RockyLeashTweaks.Init(ENV, ROCKY_LEASH_MODE)
end

-- 模块 21：保鲜背包优先收纳易腐物品与食物（兼容全 DLC 保鲜类背包、独立背包槽与一键拾取）
if FRIDGE_PACK_PRIORITY == "all_perishable"
    or FRIDGE_PACK_PRIORITY == "no_critters"
    or FRIDGE_PACK_PRIORITY == "perishable_and_food"
then
    local FridgePackPriority = GLOBAL.require("fridge_pack_priority")
    FridgePackPriority.Init(ENV, FRIDGE_PACK_PRIORITY)
end

-- 模块 24：冒险模式通关保留原人物（允许在通关结算时自由选择保留原人物或换为麦斯威尔/王座角色）
if ADVENTURE_KEEP_CHARACTER == "ask" or ADVENTURE_KEEP_CHARACTER == "keep" then
    local AdventureKeepCharacter = GLOBAL.require("adventure_keep_character")
    AdventureKeepCharacter.Init(ENV, ADVENTURE_KEEP_CHARACTER)
end

-- 模块 11：自定义快捷键一键拾取周围物品（优先级完全同步「背包右键整理」，含护饵与自定义黑名单）
if QUICK_PICKUP_KEY ~= "OFF" and QUICK_PICKUP_KEY ~= "" then
    local QuickPickup = GLOBAL.require("quick_pickup")
    QuickPickup.Init(ENV, {
        key_name = QUICK_PICKUP_KEY,
        radius = QUICK_PICKUP_RANGE,
        bait_guard = QUICK_PICKUP_BAIT_GUARD,
    })
end

-- 模块 13：自定义快捷键一键恢复初始视角朝向（45° 最短路径平滑回正，兼容大地图）
if CAMERA_RESET_KEY ~= "OFF" and CAMERA_RESET_KEY ~= "" then
    local CameraReset = GLOBAL.require("camera_reset")
    CameraReset.Init(ENV, {
        key_name = CAMERA_RESET_KEY,
    })
end
