name = "生存体验优化"
description = "针对《饥荒：单机版》二十二项高频痛点的轻量零损耗优化（各项均可在配置页独立开关）：\n\n• 精炼堆叠对齐 / 高脚鸟蛋叠放 / 独立背包护符槽\n• 保鲜背包优先收纳食物与易腐物\n• 迷雾揭开倍率 / 大地图标点与切斯特眼骨定位\n• Boss 地图穿雾定位与顶部战斗血条\n• 储物与切斯特远程开箱 / ESC 先关容器\n• 锤拆建筑全额返材 / 雪球机显范围且不灭火坑\n• 批量制作烤食加速 / 制作栏提示音跳动开关\n• 远古科技蓝图解锁 / 可修复装备归零保留\n• 雇佣石虾防围墙闪现越狱 / 冒险通关保留原人物\n• 快捷键优先级一键拾取 / 一键视角回正\n\n全 DLC 兼容（本体/巨人国/海难/哈姆雷特），详尽说明见 README.md。"
author = "fuliez"
version = "1.19.0"
forumthread = ""

-- 饥荒单机版（含 WeGame / Steam 全 DLC）固定为 API Version 6
api_version = 6

dont_starve_compatible = true
reign_of_giants_compatible = true
shipwrecked_compatible = true
hamlet_compatible = true

icon_atlas = "modicon.xml"
icon = "modicon.tex"

-- 全 DLC 高频中文地标词库（供 12 个预设标签槽位在 Mod 管理界面自由搭配）
local PRESET_LABEL_OPTIONS =
{
    { description = "基地", data = "基地" },
    { description = "分基地", data = "分基地" },
    { description = "猪王", data = "猪王" },
    { description = "猪村", data = "猪村" },
    { description = "牛群", data = "牛群" },
    { description = "矿区", data = "矿区" },
    { description = "金矿", data = "金矿" },
    { description = "石矿", data = "石矿" },
    { description = "Boss", data = "Boss" },
    { description = "虫洞", data = "虫洞" },
    { description = "洞口", data = "洞口" },
    { description = "齿轮", data = "齿轮" },
    { description = "沼泽", data = "沼泽" },
    { description = "资源", data = "资源" },
    { description = "危险", data = "危险" },
    { description = "传送", data = "传送" },
    { description = "农场", data = "农场" },
    { description = "蜘蛛", data = "蜘蛛" },
    { description = "蜂巢", data = "蜂巢" },
    { description = "高鸟", data = "高鸟" },
    { description = "狗窝", data = "狗窝" },
    { description = "海象", data = "海象" },
    { description = "企鹅", data = "企鹅" },
    { description = "格罗姆", data = "格罗姆" },
    { description = "切斯特", data = "切斯特" },
    { description = "桦树林", data = "桦树林" },
    { description = "芦苇", data = "芦苇" },
    { description = "陷阱", data = "陷阱" },
    { description = "避暑点", data = "避暑点" },
    { description = "探索", data = "探索" },
    { description = "龙蝇", data = "龙蝇" },
    { description = "鹿鹅", data = "鹿鹅" },
    { description = "熊獾", data = "熊獾" },
    { description = "巨鹿", data = "巨鹿" },
    { description = "兔村", data = "兔村" },
    { description = "远古", data = "远古" },
    { description = "遗迹", data = "遗迹" },
    { description = "祭坛", data = "祭坛" },
    { description = "码头", data = "码头" },
    { description = "火山", data = "火山" },
    { description = "章鱼王", data = "章鱼王" },
    { description = "剑鱼", data = "剑鱼" },
    { description = "虎鲨", data = "虎鲨" },
    { description = "海妖", data = "海妖" },
    { description = "猴岛", data = "猴岛" },
    { description = "珊瑚", data = "珊瑚" },
    { description = "猪镇", data = "猪镇" },
    { description = "商店", data = "商店" },
    { description = "宫殿", data = "宫殿" },
    { description = "蚂蚁洞", data = "蚂蚁洞" },
    { description = "大蛇", data = "大蛇" },
    { description = "鸟岛", data = "鸟岛" },
    { description = "不显示(留空)", data = "" },
}

local function MakePresetOption(idx, default_val)
    return {
        name = "pin_preset_" .. idx,
        label = "预设标签 " .. idx,
        options = PRESET_LABEL_OPTIONS,
        default = default_val,
    }
end

configuration_options =
{
    {
        name = "refine_stacks",
        label = "精炼材料堆叠对齐",
        options =
        {
            { description = "全部(含金块/合金)", data = "all" },
            { description = "仅精炼栏核心材料", data = "standard" },
            { description = "关闭(原版上限)", data = "off" },
        },
        default = "all",
    },
    {
        name = "tallbirdegg_stack",
        label = "高脚鸟蛋叠放",
        options =
        {
            { description = "开启(上限40)", data = true },
            { description = "关闭(原版)", data = false },
        },
        default = true,
    },
    {
        name = "backpack_slot",
        label = "独立背包装备槽",
        options =
        {
            { description = "开启(推荐)", data = true },
            { description = "关闭(原版3槽)", data = false },
        },
        default = true,
    },
    {
        name = "amulet_slot",
        label = "独立护符装备槽",
        options =
        {
            { description = "开启(最右侧 推荐)", data = true },
            { description = "关闭(原版身体槽)", data = false },
        },
        default = true,
    },
    {
        name = "body_visual_priority",
        label = "躯干装备外观优先",
        options =
        {
            { description = "优先服装/护甲(推荐)", data = "body" },
            { description = "优先显示背包", data = "back" },
            { description = "优先显示护符", data = "neck" },
            { description = "后穿戴者覆盖", data = "latest" },
        },
        default = "body",
    },
    {
        name = "map_reveal_mult",
        label = "地图迷雾揭开范围",
        options =
        {
            { description = "1.5x (略微扩大)", data = 1.5 },
            { description = "1.75x (最远视距推荐)", data = 1.75 },
            { description = "2.0x (覆盖屏幕四角)", data = 2.0 },
            { description = "2.5x (超广视野)", data = 2.5 },
            { description = "关闭(原版 1.0x)", data = 1.0 },
        },
        default = 1.75,
    },
    {
        name = "map_pins",
        label = "大地图小旗子标点",
        options =
        {
            { description = "开启(推荐)", data = true },
            { description = "关闭", data = false },
        },
        default = true,
    },
    {
        name = "map_pin_labels",
        label = "标点名称显示方式",
        options =
        {
            { description = "始终显示(推荐)", data = "always" },
            { description = "仅悬停时显示", data = "hover" },
        },
        default = "always",
    },
    {
        name = "eyebone_map_mode",
        label = "切斯特眼骨位置",
        options =
        {
            { description = "全图穿雾(推荐)", data = "always" },
            { description = "仅已探索区", data = "explored" },
            { description = "关闭", data = "off" },
        },
        default = "always",
    },
    {
        name = "boss_map_mode",
        label = "Boss地图位置显示",
        options =
        {
            { description = "全图穿雾显示(推荐)", data = "always" },
            { description = "仅已探索区域显示", data = "explored" },
            { description = "关闭", data = "off" },
        },
        default = "always",
    },
    {
        name = "boss_map_scope",
        label = "Boss地图追踪范围",
        options =
        {
            { description = "大Boss+精英小Boss(推荐)", data = "all" },
            { description = "仅核心大Boss", data = "major_only" },
        },
        default = "all",
    },
    {
        name = "boss_map_labels",
        label = "Boss名称与血量显示",
        options =
        {
            { description = "常驻名称/悬停血量(推荐)", data = "name_hover_hp" },
            { description = "常驻名称与血量", data = "always_hp" },
            { description = "仅悬停显示名称血量", data = "hover" },
            { description = "仅显示图标", data = "icon_only" },
        },
        default = "name_hover_hp",
    },
    {
        name = "boss_health_bar",
        label = "Boss战斗血条",
        options =
        {
            { description = "智能作战显示(推荐)", data = "smart" },
            { description = "仅交火/仇恨时显示", data = "combat_only" },
            { description = "关闭", data = "off" },
        },
        default = "smart",
    },
    {
        name = "boss_health_bar_scope",
        label = "Boss血条显示范围",
        options =
        {
            { description = "同步Boss地图范围(推荐)", data = "sync_map" },
            { description = "大Boss+精英小Boss", data = "all" },
            { description = "仅核心大Boss", data = "major_only" },
        },
        default = "sync_map",
    },
    {
        name = "chester_open_range",
        label = "远程容器交互距离",
        options =
        {
            { description = "同步附近取材(默认12)", data = "sync_nearby" },
            { description = "1.5格 (6)", data = 6 },
            { description = "2格 (8)", data = 8 },
            { description = "3格 (12 推荐)", data = 12 },
            { description = "4格 (16)", data = 16 },
            { description = "5格 (20)", data = 20 },
            { description = "关闭(原版贴身)", data = 0 },
        },
        default = "sync_nearby",
    },
    {
        name = "remote_container_scope",
        label = "远程交互容器类型",
        options =
        {
            { description = "箱子/冰箱+切斯特(推荐)", data = "chest_and_pet" },
            { description = "含停泊货船/船舱", data = "with_boat" },
            { description = "仅切斯特等跟随宠物", data = "pet_only" },
        },
        default = "chest_and_pet",
    },
    {
        name = "esc_close_containers",
        label = "按 ESC 先关闭容器",
        options =
        {
            { description = "开启(推荐)", data = true },
            { description = "关闭(直接弹暂停)", data = false },
        },
        default = true,
    },
    {
        name = "hammer_full_refund",
        label = "锤拆建筑不损材料",
        options =
        {
            { description = "开启(100%返还)", data = true },
            { description = "关闭(原版返半)", data = false },
        },
        default = true,
    },
    {
        name = "flingomatic_range",
        label = "雪球机点击显示范围",
        options =
        {
            { description = "开启(左键切换)", data = true },
            { description = "关闭", data = false },
        },
        default = true,
    },
    {
        name = "flingomatic_ignore_firepit",
        label = "雪球机不灭营地火坑",
        options =
        {
            { description = "开启(免疫溅射)", data = true },
            { description = "关闭(原版行为)", data = false },
        },
        default = true,
    },
    {
        name = "batch_craft_speedup",
        label = "批量制作与烤食加速",
        options =
        {
            { description = "渐进最高4x(推荐)", data = 4 },
            { description = "渐进最高3x(适中)", data = 3 },
            { description = "渐进最高5x(极速)", data = 5 },
            { description = "渐进最高2x(轻度)", data = 2 },
            { description = "关闭(原版速度)", data = 0 },
        },
        default = 4,
    },
    {
        name = "craft_tab_sound",
        label = "制作栏提示音效",
        options =
        {
            { description = "全部关闭(推荐)", data = "off" },
            { description = "仅保留新配方解锁音", data = "research_only" },
            { description = "原版全部开启", data = "on" },
        },
        default = "off",
    },
    {
        name = "craft_tab_bounce",
        label = "制作栏图标跳动",
        options =
        {
            { description = "全部关闭(推荐)", data = "off" },
            { description = "仅保留新配方跳动", data = "research_only" },
            { description = "原版全部开启", data = "on" },
        },
        default = "off",
    },
    {
        name = "ancient_prototype_unlock",
        label = "远古科技蓝图解锁",
        options =
        {
            { description = "仅远古科技(推荐)", data = "ancient_only" },
            { description = "远古+海难黑曜石科技", data = "ancient_and_obsidian" },
            { description = "关闭(原版需在祭坛旁)", data = "off" },
        },
        default = "ancient_only",
    },
    {
        name = "keep_repairable_equip",
        label = "可修复装备归零保留",
        options =
        {
            { description = "全部可修复装备(推荐)", data = "all" },
            { description = "仅充能与材料修复型", data = "refuel_only" },
            { description = "关闭(原版0%消失)", data = "off" },
        },
        default = "all",
    },
    {
        name = "rocky_leash_mode",
        label = "雇佣石虾瞬移优化",
        options =
        {
            { description = "智能围闭防越狱(推荐)", data = "smart" },
            { description = "仅地表禁用瞬移", data = "surface_disable" },
            { description = "完全禁用瞬移", data = "disable" },
            { description = "关闭(原版行为)", data = "off" },
        },
        default = "smart",
    },
    {
        name = "fridge_pack_priority",
        label = "保鲜包优先收易腐物",
        options =
        {
            { description = "全部易腐物含活体(推荐)", data = "all_perishable" },
            { description = "易腐物(不含活体小动物)", data = "no_critters" },
            { description = "易腐物+不腐烂人类食物", data = "perishable_and_food" },
            { description = "关闭(原版行为)", data = "off" },
        },
        default = "all_perishable",
    },
    {
        name = "adventure_keep_character",
        label = "冒险通关人物",
        options =
        {
            { description = "通关时选择", data = "ask" },
            { description = "始终保留人物", data = "keep" },
            { description = "关闭(原版)", data = "off" },
        },
        default = "ask",
    },
    {
        name = "quick_pickup_key",
        label = "一键拾取快捷键",
        options =
        {
            { description = "V 键(推荐)", data = "V" },
            { description = "Z 键", data = "Z" },
            { description = "X 键", data = "X" },
            { description = "C 键", data = "C" },
            { description = "G 键", data = "G" },
            { description = "H 键", data = "H" },
            { description = "R 键", data = "R" },
            { description = "T 键", data = "T" },
            { description = "J 键", data = "J" },
            { description = "K 键", data = "K" },
            { description = "F1 键", data = "F1" },
            { description = "F2 键", data = "F2" },
            { description = "F3 键", data = "F3" },
            { description = "F4 键", data = "F4" },
            { description = "关闭", data = "OFF" },
        },
        default = "V",
    },
    {
        name = "quick_pickup_range",
        label = "一键拾取范围",
        options =
        {
            { description = "1.5格 (6)", data = 6 },
            { description = "2格 (8 推荐)", data = 8 },
            { description = "2.5格 (10)", data = 10 },
            { description = "3格 (12)", data = 12 },
            { description = "4格 (16)", data = 16 },
        },
        default = 8,
    },
    {
        name = "quick_pickup_bait_guard",
        label = "一键拾取护饵",
        options =
        {
            { description = "智能含小围格", data = "smart" },
            { description = "仅专职陷阱饵", data = "basic" },
            { description = "关闭", data = "off" },
        },
        default = "smart",
    },
    {
        name = "camera_reset_key",
        label = "视角朝向回正按键",
        options =
        {
            { description = "鼠标中键(推荐)", data = "MOUSE_MIDDLE" },
            { description = "R 键", data = "R" },
            { description = "Home 键", data = "HOME" },
            { description = "Backspace 键", data = "BACKSPACE" },
            { description = "C 键", data = "C" },
            { description = "V 键", data = "V" },
            { description = "Z 键", data = "Z" },
            { description = "X 键", data = "X" },
            { description = "G 键", data = "G" },
            { description = "H 键", data = "H" },
            { description = "T 键", data = "T" },
            { description = "B 键", data = "B" },
            { description = "N 键", data = "N" },
            { description = "J 键", data = "J" },
            { description = "K 键", data = "K" },
            { description = "F1 键", data = "F1" },
            { description = "F2 键", data = "F2" },
            { description = "F3 键", data = "F3" },
            { description = "F4 键", data = "F4" },
            { description = "F5 键", data = "F5" },
            { description = "关闭", data = "OFF" },
        },
        default = "MOUSE_MIDDLE",
    },
    MakePresetOption(1, "基地"),
    MakePresetOption(2, "猪王"),
    MakePresetOption(3, "牛群"),
    MakePresetOption(4, "矿区"),
    MakePresetOption(5, "Boss"),
    MakePresetOption(6, "虫洞"),
    MakePresetOption(7, "洞口"),
    MakePresetOption(8, "齿轮"),
    MakePresetOption(9, "沼泽"),
    MakePresetOption(10, "资源"),
    MakePresetOption(11, "危险"),
    MakePresetOption(12, "传送"),
}
