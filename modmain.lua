-- ============================================================================
-- 海难相关优化 (Shipwrecked Tweaks)
-- 适用于《饥荒：单机版》（海难 / 哈姆雷特兼容海难；纯本体与巨人国自动零开销跳过）
-- ============================================================================

local ENABLE_BOAT_EQUIP_SLOTS = GetModConfigData("boat_equip_slots")
if ENABLE_BOAT_EQUIP_SLOTS == nil then
    ENABLE_BOAT_EQUIP_SLOTS = true
end

local BOAT_BOW_VISUAL = GetModConfigData("boat_bow_visual")
if type(BOAT_BOW_VISUAL) ~= "string" or BOAT_BOW_VISUAL == "" then
    BOAT_BOW_VISUAL = "smart"
end

local WORLD_BORDER_MODE = GetModConfigData("world_border_map")
if WORLD_BORDER_MODE ~= "always" and WORLD_BORDER_MODE ~= "explored" and WORLD_BORDER_MODE ~= "off" then
    WORLD_BORDER_MODE = "always"
end

local WORLD_BORDER_STYLE = GetModConfigData("world_border_style")
if WORLD_BORDER_STYLE ~= "losecontrol" and WORLD_BORDER_STYLE ~= "both" and WORLD_BORDER_STYLE ~= "warn" then
    WORLD_BORDER_STYLE = "losecontrol"
end

local TELESCOPE_USES = GetModConfigData("telescope_uses")
if type(TELESCOPE_USES) ~= "number" or TELESCOPE_USES < 1 then
    TELESCOPE_USES = 20
end

local SUPERTELESCOPE_USES = GetModConfigData("supertelescope_uses")
if type(SUPERTELESCOPE_USES) ~= "number" or SUPERTELESCOPE_USES < 1 then
    SUPERTELESCOPE_USES = 30
end

local PALMLEAF_HUT_SPACING = GetModConfigData("palmleaf_hut_spacing")
if PALMLEAF_HUT_SPACING ~= "chest" and PALMLEAF_HUT_SPACING ~= "vanilla" then
    PALMLEAF_HUT_SPACING = "chest"
end

-- 仅在启用海难/哈姆雷特（存在 BOATEQUIPSLOTS）且功能开启时按需声明资产，避免纯本体/巨人国无谓预载
local HAS_BOAT_SLOTS_API = type(GLOBAL.rawget(GLOBAL, "BOATEQUIPSLOTS")) == "table"

Assets = {}
if HAS_BOAT_SLOTS_API then
    if ENABLE_BOAT_EQUIP_SLOTS then
        Assets[#Assets + 1] = Asset("ATLAS", "images/equip_slot_boat_trawl.xml")
        Assets[#Assets + 1] = Asset("IMAGE", "images/equip_slot_boat_trawl.tex")
        Assets[#Assets + 1] = Asset("ATLAS", "images/equip_slot_boat_cannon.xml")
        Assets[#Assets + 1] = Asset("IMAGE", "images/equip_slot_boat_cannon.tex")
        Assets[#Assets + 1] = Asset("ANIM", "anim/sw_boat_hud_row_4.zip")
        Assets[#Assets + 1] = Asset("ANIM", "anim/sw_boat_hud_encrusted_4.zip")
        Assets[#Assets + 1] = Asset("ANIM", "anim/sw_boat_hud_cargo_4.zip")
        Assets[#Assets + 1] = Asset("ANIM", "anim/sw_boat_inspect_row_4.zip")
        Assets[#Assets + 1] = Asset("ANIM", "anim/sw_boat_inspect_encrusted_4.zip")
        Assets[#Assets + 1] = Asset("ANIM", "anim/sw_boat_inspect_cargo_4.zip")
    end

    if WORLD_BORDER_MODE == "always" then
        Assets[#Assets + 1] = Asset("ATLAS", "images/sw_world_border.xml")
        Assets[#Assets + 1] = Asset("IMAGE", "images/sw_world_border.tex")
    elseif WORLD_BORDER_MODE == "explored" then
        Assets[#Assets + 1] = Asset("ATLAS", "images/sw_world_border_minimap.xml")
        Assets[#Assets + 1] = Asset("IMAGE", "images/sw_world_border_minimap.tex")
        AddMinimapAtlas("images/sw_world_border_minimap.xml")
    end
end

-- 向各子模块暴露统一上下文，便于后续平滑扩展更多海难优化模块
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

-- 模块 1：船只装备栏拓展（风帆 / 拖网 / 船灯 / 船炮含海妖撞角 四独立槽位）
if ENABLE_BOAT_EQUIP_SLOTS and HAS_BOAT_SLOTS_API then
    local BoatEquipSlots = GLOBAL.require("boat_equip_slots")
    BoatEquipSlots.Init(ENV, {
        bow_visual_priority = BOAT_BOW_VISUAL,
    })
end

-- 模块 2：海难世界边界地图绘制（手绘炭笔白线，支持无视迷雾 / 仅已探索双模式）
if (WORLD_BORDER_MODE == "always" or WORLD_BORDER_MODE == "explored") and HAS_BOAT_SLOTS_API then
    local WorldBorderMap = GLOBAL.require("world_border_map")
    WorldBorderMap.Init(ENV, {
        mode = WORLD_BORDER_MODE,
        style = WORLD_BORDER_STYLE,
    })
end

-- 模块 3：望远镜与超级望远镜使用次数拓展（普通默认 20 次 / 超级默认 30 次）
if (TELESCOPE_USES ~= 5 or SUPERTELESCOPE_USES ~= 5) and HAS_BOAT_SLOTS_API then
    local TelescopeUses = GLOBAL.require("telescope_uses")
    TelescopeUses.Init(ENV, {
        normal_uses = TELESCOPE_USES,
        super_uses = SUPERTELESCOPE_USES,
    })
end

-- 模块 4：椰树叶棚箱子级双向紧凑摆放（对齐木箱间距，原生兼容几何布局网格）
if PALMLEAF_HUT_SPACING == "chest" and HAS_BOAT_SLOTS_API then
    local PalmleafHutSpacing = GLOBAL.require("palmleaf_hut_spacing")
    PalmleafHutSpacing.Init(ENV, {
        mode = PALMLEAF_HUT_SPACING,
    })
end
