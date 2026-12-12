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

-- 仅在启用海难/哈姆雷特（存在 BOATEQUIPSLOTS）且功能开启时按需声明资产，避免纯本体/巨人国无谓预载
local HAS_BOAT_SLOTS_API = type(GLOBAL.rawget(GLOBAL, "BOATEQUIPSLOTS")) == "table"

Assets = {}
if ENABLE_BOAT_EQUIP_SLOTS and HAS_BOAT_SLOTS_API then
    Assets =
    {
        Asset("ATLAS", "images/equip_slot_boat_trawl.xml"),
        Asset("IMAGE", "images/equip_slot_boat_trawl.tex"),
        Asset("ATLAS", "images/equip_slot_boat_cannon.xml"),
        Asset("IMAGE", "images/equip_slot_boat_cannon.tex"),
        Asset("ANIM", "anim/sw_boat_hud_row_4.zip"),
        Asset("ANIM", "anim/sw_boat_hud_encrusted_4.zip"),
        Asset("ANIM", "anim/sw_boat_hud_cargo_4.zip"),
        Asset("ANIM", "anim/sw_boat_inspect_row_4.zip"),
        Asset("ANIM", "anim/sw_boat_inspect_encrusted_4.zip"),
        Asset("ANIM", "anim/sw_boat_inspect_cargo_4.zip"),
    }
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
