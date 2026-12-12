-- ============================================================================
-- 模块 1：船只装备栏拓展（风帆 / 拖网 / 船灯 / 船炮[含海妖撞角] 四槽独立）
-- 兼容海难（DLC0002）与哈姆雷特兼容海难（DLC0003），纯本体/巨人国自动零开销跳过。
--
-- 核心设计：
--   1. 新增 BOATEQUIPSLOTS.BOAT_TRAWL = "trawl" 与 BOATEQUIPSLOTS.BOAT_CANNON = "cannon"：
--      - BOAT_SAIL   ：风帆 / 布帆 / 蛇皮帆 / 羽毛帆 / 螺旋桨 / 海盗帆
--      - BOAT_TRAWL  ：拖网（trawlnet）
--      - BOAT_LAMP   ：船灯 / 船炬 / 焦油灯（纯照明槽）
--      - BOAT_CANNON ：船炮 / 木腿船炮 / 海妖撞角（船首武器槽）
--   2. 全链路原版硬编码修补：
--      - trawlnet & quackeringram：拦截并包裹 mounted/dismounted 回调中的槽位读取，
--        消除与风帆/船灯共存或独立装船时的上下船报错与状态残留；
--      - SGwilsonboating：修复划船态 8 帧处拖网音效读取 BOAT_TRAWL；
--      - PlayerActionPicker：左/右键动作判定兼容 BOAT_CANNON（开灯+装炮右键照常开炮，
--        并保留手持物品与焦油灯原版优先级）；
--      - PlayerController：兼容 BOAT_CANNON 上下船及换装时的瞄准准星（reticule）
--        与手柄地面使用动作，且更换船灯不误删船炮准星。
--   3. 船首单通道 swap_lantern 外观协调器：
--      - 船灯与船炮/撞角共用船首贴图通道（照明由独立 Light 组件驱动不受影响）；
--      - 支持 smart（亮显灯、灭显炮）/ cannon / lamp / latest 四档优先级，
--        脱下或耗尽任一件自动同帧无闪恢复另一件贴图。
--   4. 无拉伸 9-slice 双态 UI 排版：
--      - 驾驶底部栏：4 槽横向排布（[船舱...] [船炮] [船灯] [拖网] [风帆] [耐久]）；
--      - 岸上检视面板：4 槽对称 2×2 网格（上排 [船灯][风帆]，下排 [船炮][拖网]，
--        下方续接原有 2 列货舱），均使用 1:1 无拉伸自定义木框动画，与「箱子与冰箱扩容」
--        及工坊「状态显示」零冲突。
-- ============================================================================

local BoatEquipSlots = {}

local TRAWL_ATLAS = "images/equip_slot_boat_trawl.xml"
local TRAWL_IMAGE = "equip_slot_boat_trawl.tex"
local CANNON_ATLAS = "images/equip_slot_boat_cannon.xml"
local CANNON_IMAGE = "equip_slot_boat_cannon.tex"

-- 船首装备的贴图描述解析（支持原版全船灯/船炮/撞角，并兼容第三方自定义 build/symbol）
local function ResolveBowItemVisual(item)
    if item == nil or not item:IsValid() then
        return nil
    end
    local eq = item.components ~= nil and item.components.equippable or nil
    local prefab = item.prefab

    if prefab == "boat_lantern" then
        local is_on = eq ~= nil and eq.IsToggledOn ~= nil and eq:IsToggledOn() == true
        return {
            build = "swap_lantern_boat",
            symbol = is_on and "swap_lantern" or "swap_lantern_off",
            is_lit = is_on,
        }
    elseif prefab == "boat_torch" then
        local is_on = eq ~= nil and eq.IsToggledOn ~= nil and eq:IsToggledOn() == true
        return {
            build = "swap_torch_boat",
            symbol = is_on and "swap_lantern" or "swap_lantern_off",
            is_lit = is_on,
        }
    elseif prefab == "tarlamp" then
        local machine = item.components ~= nil and item.components.machine or nil
        local is_on = (machine ~= nil and machine.ison == true)
            or (eq ~= nil and eq.IsToggledOn ~= nil and eq:IsToggledOn() == true)
        return {
            build = "swap_tarlamp_boat",
            symbol = is_on and "swap_lantern" or "swap_lantern_off",
            is_lit = is_on,
        }
    elseif prefab == "boatcannon" then
        return {
            build = "swap_cannon",
            symbol = "swap_cannon",
            is_lit = false,
        }
    elseif prefab == "woodlegs_boatcannon" then
        return {
            build = "swap_cannon_pirate",
            symbol = "swap_cannon",
            is_lit = false,
        }
    elseif prefab == "quackeringram" then
        return {
            build = "swap_quackeringram",
            symbol = "swap_quackeringram",
            is_lit = false,
        }
    end

    if type(item.build) == "string" and type(item.symbol) == "string" then
        local is_on = eq ~= nil and eq.IsToggledOn ~= nil and eq:IsToggledOn() == true
        return {
            build = item.build,
            symbol = item.symbol,
            is_lit = is_on,
        }
    end
    return nil
end

local function IsValidItem(item, exclude_item)
    return item ~= nil and item ~= exclude_item and item:IsValid()
end

-- 判断船炮槽内装备是否具备主动点选/抛射/瞄准能力（区分船炮与被动撞角）
local function HasActiveBoatWeapon(item)
    if item == nil or not item:IsValid() then
        return false
    end
    local cmp = item.components
    if cmp == nil then
        return false
    end
    return cmp.thrower ~= nil
        or cmp.reticule ~= nil
        or cmp.spellcaster ~= nil
        or item:HasTag("cannon")
end

-- 包裹单个装备实例上监听船只 mounted/dismounted 的原版硬编码回调：
-- 在回调执行期间通过 pcall 临时将 legacy_slot 映射至该物品自身，结束后无条件还原。
local function WrapLegacyBoatMountCallbacks(GLOBAL, inst, legacy_slot)
    if inst == nil or inst._sw_legacy_mount_wrapped then
        return
    end
    inst._sw_legacy_mount_wrapped = true

    local pcall = GLOBAL.pcall
    local type = GLOBAL.type
    local cb_map = {}

    local old_listen = inst.ListenForEvent
    inst.ListenForEvent = function(self, event, fn, source)
        if (event == "mounted" or event == "dismounted") and type(fn) == "function" then
            local wrapped = cb_map[fn]
            if wrapped == nil then
                wrapped = function(boat, data)
                    local cont = boat ~= nil and boat.components ~= nil and boat.components.container or nil
                    if cont ~= nil and cont.boatequipslots ~= nil then
                        local prev = cont.boatequipslots[legacy_slot]
                        cont.boatequipslots[legacy_slot] = self
                        local ok, err = pcall(fn, boat, data)
                        cont.boatequipslots[legacy_slot] = prev
                        if not ok then
                            GLOBAL.error(err, 0)
                        end
                        return
                    end
                    return fn(boat, data)
                end
                cb_map[fn] = wrapped
            end
            return old_listen(self, event, wrapped, source)
        end
        return old_listen(self, event, fn, source)
    end

    local old_remove = inst.RemoveEventCallback
    inst.RemoveEventCallback = function(self, event, fn, source)
        if (event == "mounted" or event == "dismounted") and cb_map[fn] ~= nil then
            return old_remove(self, event, cb_map[fn], source)
        end
        return old_remove(self, event, fn, source)
    end
end

function BoatEquipSlots.Init(env, opts)
    local GLOBAL = env.GLOBAL
    local BOATEQUIPSLOTS = GLOBAL.rawget(GLOBAL, "BOATEQUIPSLOTS")
    if type(BOATEQUIPSLOTS) ~= "table" then
        return
    end

    local Vector3 = GLOBAL.Vector3
    local getmetatable = GLOBAL.getmetatable
    local pairs = GLOBAL.pairs
    local ipairs = GLOBAL.ipairs
    local pcall = GLOBAL.pcall
    local type = GLOBAL.type
    local unpack = GLOBAL.unpack

    local bow_priority = (type(opts) == "table" and opts.bow_visual_priority) or "smart"

    -- 1. 注册全局新增船只装备槽常量
    if BOATEQUIPSLOTS.BOAT_TRAWL == nil then
        BOATEQUIPSLOTS.BOAT_TRAWL = "trawl"
    end
    if BOATEQUIPSLOTS.BOAT_CANNON == nil then
        BOATEQUIPSLOTS.BOAT_CANNON = "cannon"
    end

    local SLOT_SAIL = BOATEQUIPSLOTS.BOAT_SAIL
    local SLOT_TRAWL = BOATEQUIPSLOTS.BOAT_TRAWL
    local SLOT_LAMP = BOATEQUIPSLOTS.BOAT_LAMP
    local SLOT_CANNON = BOATEQUIPSLOTS.BOAT_CANNON

    -- ========================================================================
    -- 2. 船首单通道 swap_lantern 外观协调器
    -- ========================================================================
    local function RefreshBoatBowVisual(boat, exclude_item, skip_driver)
        if boat == nil or not boat:IsValid() then
            return
        end
        local cont = boat.components ~= nil and boat.components.container or nil
        if cont == nil or not cont.hasboatequipslots then
            return
        end

        local lamp_item = cont:GetItemInBoatSlot(SLOT_LAMP)
        local cannon_item = cont:GetItemInBoatSlot(SLOT_CANNON)

        local lamp_vis = IsValidItem(lamp_item, exclude_item) and ResolveBowItemVisual(lamp_item) or nil
        local cannon_vis = IsValidItem(cannon_item, exclude_item) and ResolveBowItemVisual(cannon_item) or nil

        local chosen = nil
        if lamp_vis ~= nil and cannon_vis ~= nil then
            if bow_priority == "cannon" then
                chosen = cannon_vis
            elseif bow_priority == "lamp" then
                chosen = lamp_vis
            elseif bow_priority == "latest" then
                if boat._sw_bow_last_slot == SLOT_LAMP then
                    chosen = lamp_vis
                else
                    chosen = cannon_vis
                end
            else
                -- 默认 "smart"：船灯点亮时显示发光船灯，熄灭时显示船炮/撞角
                chosen = lamp_vis.is_lit and lamp_vis or cannon_vis
            end
        else
            chosen = lamp_vis or cannon_vis
        end

        local driver = nil
        if not skip_driver and boat.components.drivable ~= nil then
            driver = boat.components.drivable.driver
        end

        if chosen ~= nil then
            if boat.AnimState ~= nil then
                boat.AnimState:OverrideSymbol("swap_lantern", chosen.build, chosen.symbol)
            end
            if driver ~= nil and driver:IsValid() and driver.AnimState ~= nil then
                driver.AnimState:OverrideSymbol("swap_lantern", chosen.build, chosen.symbol)
            end
        else
            if boat.AnimState ~= nil then
                boat.AnimState:ClearOverrideSymbol("swap_lantern")
            end
            if driver ~= nil and driver:IsValid() and driver.AnimState ~= nil then
                driver.AnimState:ClearOverrideSymbol("swap_lantern")
            end
        end
    end

    -- 监听船灯开关状态切换（点亮/熄灭或燃料耗尽自动熄灭时即时刷新船首外观）
    local function HookBoatLightToggle(inst)
        local function OnToggleStateChanged(light_inst)
            local boat = light_inst.equippedby
            if boat ~= nil and boat:IsValid() and boat.components ~= nil and boat.components.drivable ~= nil then
                RefreshBoatBowVisual(boat, nil, false)
            end
        end
        inst:ListenForEvent("turnedon", OnToggleStateChanged)
        inst:ListenForEvent("turnedoff", OnToggleStateChanged)
    end

    env.AddPrefabPostInit("boat_lantern", HookBoatLightToggle)
    env.AddPrefabPostInit("boat_torch", HookBoatLightToggle)
    env.AddPrefabPostInit("tarlamp", HookBoatLightToggle)

    -- ========================================================================
    -- 3. 迁移拖网、船炮、木腿船炮与海妖撞角至独立装备槽，并修复上下船硬编码
    -- ========================================================================
    env.AddPrefabPostInit("trawlnet", function(inst)
        if inst.components ~= nil and inst.components.equippable ~= nil then
            inst.components.equippable.boatequipslot = SLOT_TRAWL
        end
        WrapLegacyBoatMountCallbacks(GLOBAL, inst, SLOT_SAIL)
    end)

    env.AddPrefabPostInit("boatcannon", function(inst)
        if inst.components ~= nil and inst.components.equippable ~= nil then
            inst.components.equippable.boatequipslot = SLOT_CANNON
        end
    end)

    env.AddPrefabPostInit("woodlegs_boatcannon", function(inst)
        if inst.components ~= nil and inst.components.equippable ~= nil then
            inst.components.equippable.boatequipslot = SLOT_CANNON
        end
    end)

    env.AddPrefabPostInit("quackeringram", function(inst)
        if inst.components ~= nil and inst.components.equippable ~= nil then
            inst.components.equippable.boatequipslot = SLOT_CANNON
        end
        WrapLegacyBoatMountCallbacks(GLOBAL, inst, SLOT_LAMP)
    end)

    -- 原型级 Hook Container:Equip / Unequip：实时追踪船首后装备次序并统一刷新 swap_lantern
    env.AddComponentPostInit("container", function(self)
        local mt = getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) ~= "table" or cls._sw_boat_bow_visual_hooked then
            return
        end
        if type(cls.Equip) ~= "function" or type(cls.Unequip) ~= "function" then
            return
        end
        cls._sw_boat_bow_visual_hooked = true

        local old_equip = cls.Equip
        cls.Equip = function(cont, item, old_to_active, ...)
            local ret = old_equip(cont, item, old_to_active, ...)
            if ret and cont ~= nil and cont.hasboatequipslots and item ~= nil and item:IsValid() then
                local eq = item.components ~= nil and item.components.equippable or nil
                local eslot = eq ~= nil and eq.boatequipslot or nil
                if eslot == SLOT_LAMP or eslot == SLOT_CANNON then
                    cont.inst._sw_bow_last_slot = eslot
                    RefreshBoatBowVisual(cont.inst, nil, false)
                end
            end
            return ret
        end

        local old_unequip = cls.Unequip
        cls.Unequip = function(cont, equipslot, ...)
            local ret = old_unequip(cont, equipslot, ...)
            if cont ~= nil and cont.hasboatequipslots and (equipslot == SLOT_LAMP or equipslot == SLOT_CANNON) then
                RefreshBoatBowVisual(cont.inst, ret, false)
            end
            return ret
        end
    end)

    -- 原型级 Hook Drivable:OnMounted / OnDismounted：在全部物品回调执行完毕后同帧收口船首贴图
    env.AddComponentPostInit("drivable", function(self)
        local mt = getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) ~= "table" or cls._sw_boat_bow_visual_hooked then
            return
        end
        if type(cls.OnMounted) ~= "function" or type(cls.OnDismounted) ~= "function" then
            return
        end
        cls._sw_boat_bow_visual_hooked = true

        local old_onmounted = cls.OnMounted
        cls.OnMounted = function(drv, mounter, ...)
            local ret = old_onmounted(drv, mounter, ...)
            if drv ~= nil and drv.inst ~= nil then
                RefreshBoatBowVisual(drv.inst, nil, false)
            end
            return ret
        end

        local old_ondismounted = cls.OnDismounted
        cls.OnDismounted = function(drv, dismounter, ...)
            local ret = old_ondismounted(drv, dismounter, ...)
            if dismounter ~= nil and dismounter:IsValid() and dismounter.AnimState ~= nil then
                dismounter.AnimState:ClearOverrideSymbol("swap_lantern")
            end
            if drv ~= nil and drv.inst ~= nil then
                RefreshBoatBowVisual(drv.inst, nil, true)
            end
            return ret
        end
    end)

    -- ========================================================================
    -- 4. 补齐全部原版写死读取 BOAT_SAIL / BOAT_LAMP 的底层交互与状态机
    -- ========================================================================

    -- 4A. SGwilsonboating：划船态 8*FRAMES 处读取 BOAT_TRAWL 播放拖网划水声
    if env.AddStategraphPostInit ~= nil then
        env.AddStategraphPostInit("wilsonboating", function(sg)
            if sg == nil or sg.states == nil then
                return
            end
            local row_state = sg.states["row"]
            if row_state == nil or row_state._sw_trawl_sound_hooked then
                return
            end
            row_state._sw_trawl_sound_hooked = true

            if type(row_state.timeline) == "table" then
                for _, te in ipairs(row_state.timeline) do
                    if te ~= nil and type(te.fn) == "function" then
                        local old_fn = te.fn
                        te.fn = function(inst)
                            old_fn(inst)
                            local drv = inst ~= nil and inst.components ~= nil and inst.components.driver or nil
                            local boat = drv ~= nil and drv.vehicle or nil
                            local cont = boat ~= nil and boat.components ~= nil and boat.components.container or nil
                            if cont ~= nil then
                                local trawlnet = cont:GetItemInBoatSlot(SLOT_TRAWL)
                                if trawlnet ~= nil and trawlnet.rowsound ~= nil and inst.SoundEmitter ~= nil then
                                    inst.SoundEmitter:PlaySound(trawlnet.rowsound)
                                end
                            end
                        end
                    end
                end
            end
        end)
    end

    -- 辅助：在只读动作/准星查询期间，将 BOAT_CANNON 临时映射至 BOAT_LAMP（pcall 无条件还原）
    local function CallWithBoatCannonAsLamp(player, prefer_cannon, fn, ...)
        local drv = player ~= nil and player.components ~= nil and player.components.driver or nil
        local boat = drv ~= nil and drv.vehicle or nil
        local cont = boat ~= nil and boat.components ~= nil and boat.components.container or nil
        if cont == nil or cont.boatequipslots == nil then
            return fn(...)
        end

        local cannon_item = cont.boatequipslots[SLOT_CANNON]
        if cannon_item == nil or not cannon_item:IsValid() then
            return fn(...)
        end

        local lamp_item = cont.boatequipslots[SLOT_LAMP]
        local should_shadow = false
        if prefer_cannon then
            -- 右键开炮 / 准星 / 手柄地面使用：船炮槽有主动武器（或船灯槽为空）时优先暴露船炮槽
            should_shadow = HasActiveBoatWeapon(cannon_item) or lamp_item == nil
        else
            -- 左键动作：仅在船灯槽为空，或船炮槽有武器而船灯槽无武器时暴露船炮槽，不干扰焦油灯
            local lamp_has_weapon = lamp_item ~= nil and lamp_item:IsValid()
                and lamp_item.components ~= nil and lamp_item.components.weapon ~= nil
            local cannon_has_weapon = cannon_item.components ~= nil and cannon_item.components.weapon ~= nil
            should_shadow = (lamp_item == nil) or (cannon_has_weapon and not lamp_has_weapon)
        end

        if not should_shadow then
            return fn(...)
        end

        cont.boatequipslots[SLOT_LAMP] = cannon_item
        local results = { pcall(fn, ...) }
        cont.boatequipslots[SLOT_LAMP] = lamp_item

        if not results[1] then
            GLOBAL.error(results[2], 0)
        end
        return unpack(results, 2)
    end

    -- 4B. PlayerActionPicker：兼容同时佩戴船灯与船炮时的左/右键交互判定
    env.AddComponentPostInit("playeractionpicker", function(self)
        local mt = getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) ~= "table" or cls._sw_boat_cannon_picker_hooked then
            return
        end
        cls._sw_boat_cannon_picker_hooked = true

        if type(cls.GetRightClickActions) == "function" then
            local old_right = cls.GetRightClickActions
            cls.GetRightClickActions = function(picker, ...)
                return CallWithBoatCannonAsLamp(picker.inst, true, old_right, picker, ...)
            end
        end

        if type(cls.GetClickActions) == "function" then
            local old_left = cls.GetClickActions
            cls.GetClickActions = function(picker, ...)
                return CallWithBoatCannonAsLamp(picker.inst, false, old_left, picker, ...)
            end
        end
    end)

    -- 4C. PlayerController：兼容 BOAT_CANNON 瞄准准星（reticule）与手柄操作
    env.AddComponentPostInit("playercontroller", function(self)
        -- 原型级 Hook（全局仅安装一次）
        local mt = getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) == "table" and not cls._sw_boat_cannon_ctrl_hooked then
            cls._sw_boat_cannon_ctrl_hooked = true

            if type(cls.OnEquip) == "function" then
                local old_onequip = cls.OnEquip
                cls.OnEquip = function(pc, data, ...)
                    if type(data) == "table" then
                        if data.eslot == SLOT_CANNON then
                            return old_onequip(pc, { item = data.item, eslot = SLOT_LAMP }, ...)
                        elseif data.eslot == SLOT_LAMP then
                            -- 装备无 reticule 的船灯时，不得销毁 BOAT_CANNON 船炮的当前瞄准准星
                            local item_has_ret = data.item ~= nil and data.item.components ~= nil and data.item.components.reticule ~= nil
                            if not item_has_ret then
                                local drv = pc.inst ~= nil and pc.inst.components ~= nil and pc.inst.components.driver or nil
                                local boat = drv ~= nil and drv.vehicle or nil
                                local cont = boat ~= nil and boat.components ~= nil and boat.components.container or nil
                                local cannon = cont ~= nil and cont:GetItemInBoatSlot(SLOT_CANNON) or nil
                                if cannon ~= nil and cannon:IsValid() and cannon.components ~= nil and cannon.components.reticule ~= nil then
                                    return
                                end
                            end
                        end
                    end
                    return old_onequip(pc, data, ...)
                end
            end

            if type(cls.OnUnequip) == "function" then
                local old_onunequip = cls.OnUnequip
                cls.OnUnequip = function(pc, data, ...)
                    if type(data) == "table" then
                        if data.eslot == SLOT_CANNON then
                            return old_onunequip(pc, { item = data.item, eslot = SLOT_LAMP }, ...)
                        elseif data.eslot == SLOT_LAMP then
                            -- 卸下无 reticule 的船灯时，不得销毁 BOAT_CANNON 船炮的当前瞄准准星
                            local item_has_ret = data.item ~= nil and data.item.components ~= nil and data.item.components.reticule ~= nil
                            if not item_has_ret then
                                local drv = pc.inst ~= nil and pc.inst.components ~= nil and pc.inst.components.driver or nil
                                local boat = drv ~= nil and drv.vehicle or nil
                                local cont = boat ~= nil and boat.components ~= nil and boat.components.container or nil
                                local cannon = cont ~= nil and cont:GetItemInBoatSlot(SLOT_CANNON) or nil
                                if cannon ~= nil and cannon:IsValid() and cannon.components ~= nil and cannon.components.reticule ~= nil then
                                    return
                                end
                            end
                        end
                    end
                    return old_onunequip(pc, data, ...)
                end
            end

            if type(cls.UpdateControllerReticule) == "function" then
                local old_update_ret = cls.UpdateControllerReticule
                cls.UpdateControllerReticule = function(pc, ...)
                    return CallWithBoatCannonAsLamp(pc.inst, true, old_update_ret, pc, ...)
                end
            end

            if type(cls.GetGroundUseAction) == "function" then
                local old_ground_use = cls.GetGroundUseAction
                cls.GetGroundUseAction = function(pc, ...)
                    return CallWithBoatCannonAsLamp(pc.inst, true, old_ground_use, pc, ...)
                end
            end
        end

        -- 实例级补齐 mountboat / dismountboat 对 BOAT_CANNON 的准星启停监听
        if self.inst ~= nil and not self._sw_boat_cannon_mount_hooked then
            self._sw_boat_cannon_mount_hooked = true
            self.inst:ListenForEvent("mountboat", function(_, boatdata)
                local boat = boatdata ~= nil and boatdata.boat or nil
                local cont = boat ~= nil and boat.components ~= nil and boat.components.container or nil
                local cannon = cont ~= nil and cont:GetItemInBoatSlot(SLOT_CANNON) or nil
                if cannon ~= nil and cannon:IsValid() then
                    self:OnEquip({ item = cannon, eslot = SLOT_CANNON })
                end
            end)
            self.inst:ListenForEvent("dismountboat", function(_, boatdata)
                local boat = boatdata ~= nil and boatdata.boat or nil
                local cont = boat ~= nil and boat.components ~= nil and boat.components.container or nil
                local cannon = cont ~= nil and cont:GetItemInBoatSlot(SLOT_CANNON) or nil
                if cannon ~= nil and cannon:IsValid() then
                    self:OnUnequip({ item = cannon, eslot = SLOT_CANNON })
                end
            end)
        end
    end)

    -- ========================================================================
    -- 5. 船只 UI 布局与无拉伸 9-slice 面板适配（全 5 种可装备船只）
    -- ========================================================================
    local function PatchRowStyleBoat(inst)
        local cont = inst.components ~= nil and inst.components.container or nil
        if cont == nil or not cont.hasboatequipslots or not cont.enableboatequipslots then
            return
        end
        cont.widgetanimbank = "sw_boat_hud_row_4"
        cont.widgetanimbuild = "sw_boat_hud_row_4"
        cont.widgetboatbadgepos = Vector3(0, 40, 0)
        cont.widgetequipslotroot = Vector3(-80, 40, 0)

        if type(cont.boatwidgetinfo) == "table" then
            cont.boatwidgetinfo.widgetanimbank = "sw_boat_inspect_row_4"
            cont.boatwidgetinfo.widgetanimbuild = "sw_boat_inspect_row_4"
            cont.boatwidgetinfo.widgetboatbadgepos = { x = 0, y = 81 }
            cont.boatwidgetinfo.widgetequipslotroot = { x = 40, y = -4 }
        end
    end

    env.AddPrefabPostInit("rowboat", PatchRowStyleBoat)
    env.AddPrefabPostInit("armouredboat", PatchRowStyleBoat)
    env.AddPrefabPostInit("corkboat", PatchRowStyleBoat)

    env.AddPrefabPostInit("encrustedboat", function(inst)
        local cont = inst.components ~= nil and inst.components.container or nil
        if cont == nil or not cont.hasboatequipslots or not cont.enableboatequipslots then
            return
        end
        local slotpos = {}
        for i = 2, 1, -1 do
            table.insert(slotpos, Vector3(-13 - (80 * (i + 4)), 40, 0))
        end
        cont.widgetslotpos = slotpos
        cont.widgetanimbank = "sw_boat_hud_encrusted_4"
        cont.widgetanimbuild = "sw_boat_hud_encrusted_4"
        cont.widgetboatbadgepos = Vector3(0, 40, 0)
        cont.widgetequipslotroot = Vector3(-80, 40, 0)

        if type(cont.boatwidgetinfo) == "table" then
            local inspectslotpos = {}
            for x = 0, 1 do
                table.insert(inspectslotpos, Vector3(-40 + (x * 80), 33.5 - 150, 0))
            end
            cont.boatwidgetinfo.widgetslotpos = inspectslotpos
            cont.boatwidgetinfo.widgetanimbank = "sw_boat_inspect_encrusted_4"
            cont.boatwidgetinfo.widgetanimbuild = "sw_boat_inspect_encrusted_4"
            cont.boatwidgetinfo.widgetboatbadgepos = { x = 0, y = 118.5 }
            cont.boatwidgetinfo.widgetequipslotroot = { x = 40, y = 33.5 }
        end
    end)

    env.AddPrefabPostInit("cargoboat", function(inst)
        local cont = inst.components ~= nil and inst.components.container or nil
        if cont == nil or not cont.hasboatequipslots or not cont.enableboatequipslots then
            return
        end
        local slotpos = {}
        for i = 6, 1, -1 do
            table.insert(slotpos, Vector3(-13 - (80 * (i + 4)), 40, 0))
        end
        cont.widgetslotpos = slotpos
        cont.widgetanimbank = "sw_boat_hud_cargo_4"
        cont.widgetanimbuild = "sw_boat_hud_cargo_4"
        cont.widgetboatbadgepos = Vector3(0, 40, 0)
        cont.widgetequipslotroot = Vector3(-80, 40, 0)

        if type(cont.boatwidgetinfo) == "table" then
            local inspectslotpos = {}
            for y = 1, 3 do
                for x = 0, 1 do
                    table.insert(inspectslotpos, Vector3(-40 + (x * 80), 33.5 + (y * -75), 0))
                end
            end
            cont.boatwidgetinfo.widgetslotpos = inspectslotpos
            cont.boatwidgetinfo.widgetanimbank = "sw_boat_inspect_cargo_4"
            cont.boatwidgetinfo.widgetanimbuild = "sw_boat_inspect_cargo_4"
            cont.boatwidgetinfo.widgetboatbadgepos = { x = 0, y = 193.5 }
            cont.boatwidgetinfo.widgetequipslotroot = { x = 40, y = 108.5 }
        end
    end)

    -- ========================================================================
    -- 6. ContainerWidget：渲染 4 个独立船只装备槽（驾驶横向 4 槽 / 岸上 2×2 网格）
    -- ========================================================================
    local ok_slot, BoatEquipSlot = pcall(GLOBAL.require, "widgets/boatequipslot")
    local ok_tile, ItemTile = pcall(GLOBAL.require, "widgets/itemtile")
    if not ok_slot or BoatEquipSlot == nil or not ok_tile or ItemTile == nil then
        return
    end

    env.AddClassPostConstruct("widgets/containerwidget", function(self)
        if self._sw_boat_equip_slots_hooked then
            return
        end
        self._sw_boat_equip_slots_hooked = true

        local old_open = self.Open
        if type(old_open) ~= "function" then
            return
        end

        self.Open = function(cw, container, doer, boatwidget)
            -- 防止复用 ContainerWidget 时残留旧槽位配置
            cw.boatEquipInfo = {}
            cw.boatEquip = {}

            old_open(cw, container, doer, boatwidget)

            local cont = container ~= nil and container.components ~= nil and container.components.container or nil
            if cont == nil or cont.type ~= "boat" or not cont.hasboatequipslots then
                return
            end

            -- 补充新增的两个独立船只装备槽（拖网槽 & 船炮/撞角槽）
            local extra_slots = {
                { slot = SLOT_TRAWL, atlas = TRAWL_ATLAS, image = TRAWL_IMAGE, sortkey = 0.5 },
                { slot = SLOT_CANNON, atlas = CANNON_ATLAS, image = CANNON_IMAGE, sortkey = 2 },
            }

            for _, info in ipairs(extra_slots) do
                if cw.boatEquip[info.slot] == nil then
                    cw:AddEquipSlot(info.slot, info.atlas, info.image, info.sortkey)
                    local slot_widget = BoatEquipSlot(info.slot, info.atlas, info.image, cw.owner)
                    cw.boatEquip[info.slot] = cw:AddChild(slot_widget)
                    local obj = cont:GetItemInBoatSlot(info.slot)
                    if obj ~= nil then
                        slot_widget:SetTile(ItemTile(obj))
                    end
                    if not cont.enableboatequipslots then
                        slot_widget:Hide()
                    end
                end
            end

            if not cont.enableboatequipslots then
                return
            end

            local root = cw.widgetinfo ~= nil and cw.widgetinfo.widgetequipslotroot or nil
            local root_x = (root ~= nil and root.x) or (boatwidget and 40 or -80)
            local root_y = (root ~= nil and root.y) or (boatwidget and -4 or 40)

            if boatwidget then
                -- 岸上检视模式：对称 2×2 网格
                -- 上排：[船灯 (-40)] [风帆 (+40)]
                -- 下排：[船炮 (-40)] [拖网 (+40)]
                local col_right = root_x
                local col_left = root_x - 80
                local row_top = root_y
                local row_bot = root_y - 75

                if cw.boatEquip[SLOT_SAIL] ~= nil then
                    cw.boatEquip[SLOT_SAIL]:SetPosition(col_right, row_top, 0)
                end
                if cw.boatEquip[SLOT_LAMP] ~= nil then
                    cw.boatEquip[SLOT_LAMP]:SetPosition(col_left, row_top, 0)
                end
                if cw.boatEquip[SLOT_TRAWL] ~= nil then
                    cw.boatEquip[SLOT_TRAWL]:SetPosition(col_right, row_bot, 0)
                end
                if cw.boatEquip[SLOT_CANNON] ~= nil then
                    cw.boatEquip[SLOT_CANNON]:SetPosition(col_left, row_bot, 0)
                end
            else
                -- 驾驶模式：紧贴最右侧船耐久图标向左排开 4 个槽位
                -- 顺序（左→右）：[船舱...] [船炮] [船灯] [拖网] [风帆] [耐久]
                local order = { SLOT_SAIL, SLOT_TRAWL, SLOT_LAMP, SLOT_CANNON }
                local spacing = 80
                for idx, eslot in ipairs(order) do
                    local w = cw.boatEquip[eslot]
                    if w ~= nil then
                        w:SetPosition(root_x - (idx - 1) * spacing, root_y, 0)
                    end
                end
            end

            if cw.boatbadge ~= nil and type(cw.boatbadge.MoveToFront) == "function" then
                cw.boatbadge:MoveToFront()
            end
        end
    end)
end

return BoatEquipSlots
