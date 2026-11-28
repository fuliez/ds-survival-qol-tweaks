name = "生存体验优化"
description = "针对《饥荒：单机版》三处与直觉不符的体验进行克制、零性能损耗的系统性优化，全部功能均提供独立开关：\n\n1. 精炼材料堆叠对齐：精炼产物的堆叠上限若低于原材料，自动提升至与原材料一致（绳子 20→40、木板 10→20、石砖 10→40、布 20→40、石灰岩 10→40、空瓶子 20→40、毒腺 20→40，以及可选的金块 20→40、哈姆雷特合金 20→40）。\n2. 独立背包装备槽：新增专属背包槽位，使背包与服装/护甲彻底分离（防具与服装仍保持互斥，且自动保护旋涡斗篷避免双身体护甲叠加），内置单通道躯干贴图协调器防止脱衣变裸体。\n3. 地图迷雾匹配最远视距：直接调用引擎原生 MiniMap 揭雾倍率接口（零帧率开销），使探索迷雾范围贴合最远视距（默认 1.75x，支持多档调节），并完整兼容海难/哈姆雷特的船只、海盗帽与飓风视野机制。\n\n兼容本体 / 巨人国 / 海难 / 哈姆雷特，兼容「背包右键整理」「附近取材制作」「箱子与冰箱扩容」。"
author = "fuliez"
version = "1.0.0"
forumthread = ""

-- 饥荒单机版（含 WeGame / Steam 全 DLC）固定为 API Version 6
api_version = 6

dont_starve_compatible = true
reign_of_giants_compatible = true
shipwrecked_compatible = true
hamlet_compatible = true

icon_atlas = "modicon.xml"
icon = "modicon.tex"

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
        name = "body_visual_priority",
        label = "服装与背包外观优先",
        options =
        {
            { description = "优先服装/护甲(推荐)", data = "body" },
            { description = "优先显示背包", data = "back" },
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
}
