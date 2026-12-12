name = "海难相关优化"
description = "专为《饥荒：单机版》海难（及哈姆雷特兼容海难）打造的模块化航海体验优化包：\n\n• 船只装备栏拓展：将船只原有 2 个装备槽拓展为 4 个独立槽位（风帆 / 拖网 / 船灯 / 船炮含海妖撞角），支持扬帆+拖网+开灯+船炮/撞角同时生效，配备原版画风空槽底图与无拉伸驾驶栏/岸上 2×2 检视面板，兼容旧档与主流 HUD 模组。\n\n全 DLC 兼容（纯本体/巨人国自动零开销跳过），详尽说明见 README.md。"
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
}
