name = "生存体验优化"
description = "针对《饥荒：单机版》十五处常用体验进行克制、零性能损耗的系统性优化，全部功能均提供独立开关：\n\n1. 精炼材料堆叠对齐：精炼产物的堆叠上限若低于原材料，自动提升至与原材料一致（绳子/石砖/布/石灰岩/空瓶子/毒腺/金块/合金 → 40，木板 → 20）。\n2. 独立背包装备槽：新增专属背包槽位，使背包与服装/护甲彻底分离（防具与服装仍保持互斥，并保护旋涡斗篷），内置三槽单通道躯干贴图协调器防止脱衣变裸体。\n3. 独立护符装备槽：在装备栏最右侧新增专属护符槽（支持 6 种全 DLC 护符与薇尔芭银项链），与护甲/服装、背包三槽共存，完整修复生命护符复活与消耗、建造护符图标及哈姆雷特特殊槽位避让。\n4. 地图迷雾匹配最远视距：直接调用引擎原生 MiniMap 揭雾倍率接口（默认 1.75x），完整兼容海难/哈姆雷特的船只、海盗帽与飓风视野机制。\n5. 大地图小旗子标点：在大地图空白处右键插上 8 色手绘小旗子并命名（支持自由输入英数、UTF-8 逐字退格删除、替换/追加拼接以及 12 个可在 Mod 配置界面自由定制的中文预设标签），右键已有标点可随时改色、重命名或删除，各世界独立保存且停用不坏档。\n6. 储物与切斯特远程交互：无需贴脸即可打开木箱、冰箱等全 DLC 储物容器与切斯特（含海难鹈鹕与哈姆雷特鸟箱），默认自动同步「附近取材制作」范围（3 格地皮 / 12 单位），范围内原地直开并同步放宽走远关闭距离。\n7. 按 ESC 先关闭打开的容器：箱子、冰箱、切斯特或烹饪锅打开时按 ESC 优先关闭容器界面而非直接弹暂停菜单（不误关身上背包与驾驶船只）。\n8. 冬季积雪显露道路：同时覆盖地图自然生成的泥土小径/卵石大道与玩家铺设的加速道路地皮（人工卵石路与哈姆雷特石板路），大雪覆盖时清晰可见且随雪深平滑过渡（可选清晰薄霜或完全无雪，非雪季零开销、草叉挖铺实时生效）。\n9. 锤拆建筑/家具全额返材：玩家用锤子拆除未烧毁的建筑或室内家具时 100% 返还配方材料（保留耐久比例与 Boss 破坏原版规则，兼容跨水木桥）。\n10. 雪球机显示范围与不灭火坑：左键查看雪球发射器或哈姆雷特风扇切换常驻范围圈（不干扰右键开关机）；同时屏蔽对营地火坑/吸热火坑/篝火/壁炉/暗影灯的主动瞄准与雪球溅射。\n11. 批量制作与火上烤食加速：连续制作同种物品或在火源上连续烹饪同种食物时，第 1 个原速、后续渐进加速（2x→3x→最高 4x），并优化首次直接按住制作与长按连烤流畅度。\n12. 一键按优先级拾取周围物品：按自定义快捷键（默认 V）原地一键拾取周围地面掉落物，拾取顺序严格同步「背包右键整理」五维优先级，自动规避商店/猪镇公物/陷阱/亮着提灯与满包溢出。\n13. 一键恢复初始视角朝向：按自定义按键（默认鼠标中键，可换 R/Home/Backspace 等键盘按键）沿最短弧线平滑回正镜头至初始朝向 45°，保留当前缩放视距，同时支持大地图内回正并自动避让标点弹窗与哈姆雷特室内固定视角。\n14. Boss 地图位置显示：零轮询事件追踪全 DLC 18 种大 Boss 与精英小 Boss（四季王/远古守护者/海难三王/哈姆雷特诸王及树精/蜘蛛女王/座狼/钢羊/毒桦栗树），配备专属红金/橙铜徽章图标，支持「全图穿雾显示（含中文名、实时血量条与左上角存活摘要）」与「仅已探索区域显示（尊重战争迷雾）」双模式切换。\n15. Boss 战斗血条：与全 DLC Boss 作战时在屏幕顶部居中平滑显示专属徽章血条（支持主/副双血条防混战漏看、掉血残影缓降、受击高光、25%/50%/75% 阶段刻度线、毒桦栗树砍伐进度条、大蛇身体伤害自动映射与击败缓隐），支持「智能作战显示」与「仅交火/仇恨显示」，无 Boss 时零每帧开销。\n\n兼容本体 / 巨人国 / 海难 / 哈姆雷特，兼容「背包右键整理」「附近取材制作」「箱子与冰箱扩容」「跨水木桥」「死亡回档与停尸间恢复」。"
author = "fuliez"
version = "1.9.0"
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
        name = "snow_visible_roads",
        label = "冬季积雪显露道路",
        options =
        {
            { description = "清晰薄霜(推荐)", data = "frost" },
            { description = "完全无雪(最高对比)", data = "clear" },
            { description = "关闭(原版覆盖)", data = "off" },
        },
        default = "frost",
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
