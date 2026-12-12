name = "海难相关优化"
description = "专为《饥荒：单机版》海难（及哈姆雷特兼容海难）打造的模块化航海体验优化包：\n\n• 船只装备栏拓展：将船只原有 2 个装备槽拓展为 4 个独立槽位（风帆 / 拖网 / 船灯 / 船炮含海妖撞角），支持扬帆+拖网+开灯+船炮/撞角同时生效，配备原版画风空槽底图与无拉伸驾驶栏/岸上 2×2 检视面板。\n• 世界边界地图绘制：以饥荒手绘炭笔白线在大地图标出海难世界失控/警告边界，支持无视迷雾直接显示或仅已探索区域显示。\n\n全 DLC 兼容（纯本体/巨人国自动零开销跳过），详尽说明见 README.md。"
author = "fuliez"
version = "1.1.0"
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
        name = "boat_equip_slots",
        label = "船只装备栏拓展",
        options =
        {
            { description = "开启(4槽推荐)", data = true },
            { description = "关闭(原版2槽)", data = false },
        },
        default = true,
    },
    {
        name = "boat_bow_visual",
        label = "船首外观优先级",
        options =
        {
            { description = "智能(亮显灯)", data = "smart" },
            { description = "优先船炮撞角", data = "cannon" },
            { description = "优先船灯", data = "lamp" },
            { description = "后装备优先", data = "latest" },
        },
        default = "smart",
    },
    {
        name = "world_border_map",
        label = "世界边界显示",
        options =
        {
            { description = "无视迷雾显示", data = "always" },
            { description = "仅已探索显示", data = "explored" },
            { description = "关闭", data = "off" },
        },
        default = "always",
    },
    {
        name = "world_border_style",
        label = "边界线范围",
        options =
        {
            { description = "失控线(8格)", data = "losecontrol" },
            { description = "双线(8+14)", data = "both" },
            { description = "警告线(14格)", data = "warn" },
        },
        default = "losecontrol",
    },
}
