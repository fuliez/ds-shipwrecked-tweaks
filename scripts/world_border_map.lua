-- ============================================================================
-- 模块 2：海难世界边界地图绘制（WorldBorderMap）
-- 在《饥荒：单机版》海难主世界（shipwrecked）的大地图上以手绘白色炭笔线绘制世界边界：
--   - 精准校准 MapWrapper 的真实触发边界（兼容任意地图尺寸与奇偶网格非对称偏移）；
--   - 支持「失控线（8 格）」「双线（8 + 14 格）」「警告线（14 格）」三种范围；
--   - 双显示模式：
--       1. "always"（无视迷雾直接显示）：在 MapScreen 挂载手绘线段浮层
--          WorldBorderOverlay，严格置于地图层之上、按钮与标点/Boss 浮层之下，
--          支持缩放、拖拽、WASD 平移、Q/E 旋转与视角回正，日常游玩 0 开销。
--       2. "explored"（仅已探索区域显示）：在海难主世界生成轻量化无存档
--          MiniMapEntity 沿边路标，天然遵守战争迷雾，随视角朝向与缩放档位自动
--          切换匹配朝向/长度的手绘笔触图标，不写存档、无残留。
-- ============================================================================

local WorldBorderMap = {}

WorldBorderMap.OVERLAY_ATLAS = "images/sw_world_border.xml"
WorldBorderMap.MINIMAP_ATLAS = "images/sw_world_border_minimap.xml"
WorldBorderMap.MAP_PIXEL_SCALE = 4.5

-- 默认与 data/DLC0002/scripts/tuning.lua 保持一致，运行时优先读取 TUNING
local DEFAULT_LOSECONTROL_RANGE = 8
local DEFAULT_WARN_RANGE = 14

-- 已探索模式路标密度与缩放切换档位（单位：世界坐标单位；1 地皮 = 4 单位）
local MM_SPACING_SOLID = 5.5
local MM_SPACING_WARN = 14.0
local MM_CORNER_GUARD_DIST = 7.0
local MM_ZOOM_CLOSE_MAX = 1.9
local MM_ZOOM_MID_MAX = 4.6
local MM_WARN_DASH_MAX = 5.5

local _widget_hook_installed = false
local _mode = "always"
local _style = "losecontrol"

-- 边界校准缓存（按当前 world 引用与地图宽高自动失效，跨世界/进出火山/读档零串味）
local _cached_world = nil
local _cached_w = nil
local _cached_h = nil
local _cached_style = nil
local _cached_rings = nil

-- 已探索模式 MiniMapEntity 路标状态
local _mm_markers = {}
local _mm_last_h_z = nil
local _mm_last_h_x = nil
local _mm_last_solid_tier = nil
local _mm_last_warn_tier = nil

-- 判断当前是否处于海难主世界（排除火山、森林、洞穴、猪镇以及哈姆雷特室内）
function WorldBorderMap.IsShipwreckedWorld()
    local get_world = rawget(_G, "GetWorld")
    local world = type(get_world) == "function" and get_world() or nil
    if world == nil or world.Map == nil then
        return false
    end
    if world.components ~= nil and world.components.interiorspawner ~= nil then
        local spawner = world.components.interiorspawner
        if spawner.IsInInterior ~= nil and spawner:IsInInterior() then
            return false
        end
    end
    if world.HasTag ~= nil and world:HasTag("volcano") then
        return false
    end
    return world.prefab == "shipwrecked" or (world.HasTag ~= nil and world:HasTag("shipwrecked"))
end

-- 二分校准与 mapwrapper.lua:239-241 完全一致的矩形边界：
--   is_inrange(range) = (tx < range) or (w - tx < range) or (ty < range) or (h - ty < range)
-- 返回 { min_x, max_x, min_z, max_z }，精度 < 0.005 世界单位，全生命周期仅算一次
local function CalibrateBoundaryRect(map, range_tiles)
    if map == nil or map.GetSize == nil or map.GetTileCoordsAtPoint == nil then
        return nil
    end
    local w, h = map:GetSize()
    if type(w) ~= "number" or type(h) ~= "number" or w <= range_tiles * 2 or h <= range_tiles * 2 then
        return nil
    end

    local function is_safe_x(x)
        local tx = map:GetTileCoordsAtPoint(x, 0, 0)
        return tx ~= nil and tx >= range_tiles and (w - tx) >= range_tiles
    end

    local function is_safe_z(z)
        local tx_unused, ty = map:GetTileCoordsAtPoint(0, 0, z)
        return ty ~= nil and ty >= range_tiles and (h - ty) >= range_tiles
    end

    if not is_safe_x(0) or not is_safe_z(0) then
        local half_w = (w * 0.5 - range_tiles) * 4
        local half_h = (h * 0.5 - range_tiles) * 4
        if half_w <= 0 or half_h <= 0 then
            return nil
        end
        return {
            min_x = -half_w,
            max_x = half_w,
            min_z = -half_h,
            max_z = half_h,
        }
    end

    local function search_edge(is_safe_fn, init_hi)
        local lo = 0
        local hi = init_hi
        local guard = 0
        while is_safe_fn(hi) and guard < 6 do
            hi = hi * 2
            guard = guard + 1
        end
        for _ = 1, 18 do
            local mid = (lo + hi) * 0.5
            if is_safe_fn(mid) then
                lo = mid
            else
                hi = mid
            end
        end
        return (lo + hi) * 0.5
    end

    local span_x = w * 2 + 64
    local span_z = h * 2 + 64
    local min_x = search_edge(is_safe_x, -span_x)
    local max_x = search_edge(is_safe_x, span_x)
    local min_z = search_edge(is_safe_z, -span_z)
    local max_z = search_edge(is_safe_z, span_z)

    if min_x >= max_x or min_z >= max_z then
        return nil
    end
    return {
        min_x = min_x,
        max_x = max_x,
        min_z = min_z,
        max_z = max_z,
    }
end

-- 获取当前海难世界需要绘制的边界环列表（先绘内环警告线，后绘外环失控线）
function WorldBorderMap.GetActiveRings()
    if not WorldBorderMap.IsShipwreckedWorld() then
        return nil
    end

    local get_world = rawget(_G, "GetWorld")
    local world = type(get_world) == "function" and get_world() or nil
    if world == nil or world.Map == nil then
        return nil
    end
    local w, h = world.Map:GetSize()

    if _cached_world == world and _cached_w == w and _cached_h == h and _cached_style == _style then
        return _cached_rings
    end

    local tuning = rawget(_G, "TUNING")
    local lose_range = (type(tuning) == "table" and type(tuning.MAPWRAPPER_LOSECONTROL_RANGE) == "number")
        and tuning.MAPWRAPPER_LOSECONTROL_RANGE or DEFAULT_LOSECONTROL_RANGE
    local warn_range = (type(tuning) == "table" and type(tuning.MAPWRAPPER_WARN_RANGE) == "number")
        and tuning.MAPWRAPPER_WARN_RANGE or DEFAULT_WARN_RANGE

    local rings = {}
    if _style == "warn" or _style == "both" then
        local warn_rect = CalibrateBoundaryRect(world.Map, warn_range)
        if warn_rect ~= nil then
            rings[#rings + 1] = {
                kind = "dashed",
                rect = warn_rect,
            }
        end
    end
    if _style == "losecontrol" or _style == "both" then
        local lose_rect = CalibrateBoundaryRect(world.Map, lose_range)
        if lose_rect ~= nil then
            rings[#rings + 1] = {
                kind = "solid",
                rect = lose_rect,
            }
        end
    end

    _cached_world = world
    _cached_w = w
    _cached_h = h
    _cached_style = _style
    _cached_rings = (#rings > 0) and rings or nil
    return _cached_rings
end

-- ============================================================================
-- 大地图平移追踪与世界坐标 -> 屏幕像素坐标投影（独立于且 100% 兼容 survival_qol_tweaks）
-- ============================================================================

function WorldBorderMap.ResetPan(mw)
    if mw == nil then
        return
    end
    mw._sw_pan_wx = 0
    mw._sw_pan_wz = 0
end

local function AccumulatePan(mw, dx, dy)
    if mw == nil or mw.minimap == nil then
        return
    end
    if dx == 0 and dy == 0 then
        return
    end

    local zoom = mw.minimap:GetZoom() or 1
    local heading = 45
    local cam = rawget(_G, "TheCamera")
    if cam ~= nil and cam.GetHeading ~= nil then
        heading = cam:GetHeading()
    end
    local rad = heading * math.pi / 180
    local cos_h = math.cos(rad)
    local sin_h = math.sin(rad)

    mw._sw_pan_wx = (mw._sw_pan_wx or 0) + zoom * (dx * sin_h + dy * cos_h)
    mw._sw_pan_wz = (mw._sw_pan_wz or 0) + zoom * (-dx * cos_h + dy * sin_h)
end

function WorldBorderMap.GetProjectionParams(mw)
    local get_player = rawget(_G, "GetPlayer")
    local player = type(get_player) == "function" and get_player() or nil
    if player == nil or not player:IsValid() or mw == nil or mw.minimap == nil then
        return nil
    end

    local px, py_unused, pz = player.Transform:GetWorldPosition()
    local pan_wx = mw._sw_pan_wx or mw._qol_pan_wx or 0
    local pan_wz = mw._sw_pan_wz or mw._qol_pan_wz or 0

    local zoom = mw.minimap:GetZoom() or 1
    if zoom <= 0.01 then
        zoom = 0.01
    end

    local heading = 45
    local cam = rawget(_G, "TheCamera")
    if cam ~= nil and cam.GetHeading ~= nil then
        heading = cam:GetHeading()
    end
    local rad = heading * math.pi / 180
    local cos_h = math.cos(rad)
    local sin_h = math.sin(rad)

    local sim = rawget(_G, "TheSim")
    if sim == nil or sim.GetScreenSize == nil then
        return nil
    end
    local sw, sh = sim:GetScreenSize()
    return {
        cx_world = px + pan_wx,
        cz_world = pz + pan_wz,
        zoom = zoom,
        heading = heading,
        cos_h = cos_h,
        sin_h = sin_h,
        sw = sw,
        sh = sh,
    }
end

function WorldBorderMap.WorldToScreen(mw, wx, wz, p)
    p = p or WorldBorderMap.GetProjectionParams(mw)
    if p == nil then
        return nil, nil
    end
    local dwx = wx - p.cx_world
    local dwz = wz - p.cz_world

    -- 屏幕正右 u_right = (-sin_h, +cos_h), 屏幕正上 u_up = (-cos_h, -sin_h)
    local right_world = dwx * (-p.sin_h) + dwz * p.cos_h
    local up_world = dwx * (-p.cos_h) + dwz * (-p.sin_h)

    local scale = WorldBorderMap.MAP_PIXEL_SCALE / p.zoom
    local sx = p.sw * 0.5 + right_world * scale
    local sy = p.sh * 0.5 + up_world * scale
    return sx, sy
end

-- 安装负载顺序无关的 widgets/mapwidget 平移追踪 Hook：
--   - 若 survival_qol_tweaks 的 MapCoordCore 先/后加载，均保证拖拽统一经 mw:Offset 转发，
--     且绝不干扰标点弹窗期间的防误拖逻辑；
--   - 若单独启用本模组，同样精准追踪鼠标拖拽与 WASD 平移。
local function EnsureMapWidgetHook(env)
    if _widget_hook_installed then
        return
    end
    _widget_hook_installed = true

    local GLOBAL = env.GLOBAL
    local TheInput = GLOBAL.TheInput
    local CONTROL_PRIMARY = GLOBAL.CONTROL_PRIMARY

    env.AddClassPostConstruct("widgets/mapwidget", function(self)
        WorldBorderMap.ResetPan(self)

        local old_offset = self.Offset
        self.Offset = function(mw, dx, dy, ...)
            AccumulatePan(mw, dx or 0, dy or 0)
            return old_offset(mw, dx, dy, ...)
        end

        local old_onshow = self.OnShow
        self.OnShow = function(mw, ...)
            WorldBorderMap.ResetPan(mw)
            return old_onshow(mw, ...)
        end

        local old_onhide = self.OnHide
        self.OnHide = function(mw, ...)
            mw.lastpos = nil
            return old_onhide(mw, ...)
        end

        local old_onupdate = self.OnUpdate
        self.OnUpdate = function(mw, dt, ...)
            -- 若 survival_qol_tweaks 的 MapCoordCore 已先接管 OnUpdate，直接沿用其调用链
            -- （其内部会调用 mw:Offset(dx, dy)，依然会触发上方的 AccumulatePan）
            if mw._qol_pan_wx ~= nil then
                return old_onupdate(mw, dt, ...)
            end

            if not mw.shown then
                return
            end
            if mw._qol_pin_overlay ~= nil and mw._qol_pin_overlay.IsDialogOpen ~= nil and mw._qol_pin_overlay:IsDialogOpen() then
                mw.lastpos = nil
                return
            end
            if TheInput:IsControlPressed(CONTROL_PRIMARY) then
                local pos = TheInput:GetScreenPosition()
                if mw.lastpos ~= nil then
                    local scale = 0.25
                    local dx = scale * (pos.x - mw.lastpos.x)
                    local dy = scale * (pos.y - mw.lastpos.y)
                    mw:Offset(dx, dy)
                end
                mw.lastpos = pos
            else
                mw.lastpos = nil
            end
        end
    end)
end

-- ============================================================================
-- 模式 2（"explored"）：原生 MiniMapEntity 沿边路标（天然遵守战争迷雾）
-- ============================================================================

local function GetScreenOrientKey(dwx, dwz, cos_h, sin_h)
    local dx = dwx * (-sin_h) + dwz * cos_h
    local dy = dwx * (-cos_h) + dwz * (-sin_h)
    local ang = (math.atan2(dy, dx) * 180 / math.pi) % 180
    if ang < 22.5 or ang >= 157.5 then
        return "h"
    elseif ang < 67.5 then
        return "d1"
    elseif ang < 112.5 then
        return "v"
    else
        return "d2"
    end
end

local function ResolveMarkerIcon(marker, h_z, h_x, solid_tier, warn_tier)
    if marker.is_corner then
        return (marker.kind == "solid") and "sw_mm_solid_corner.tex" or "sw_mm_warn_corner.tex"
    end
    local orient = (marker.axis == "z_const") and h_z or h_x
    if marker.kind == "solid" then
        if solid_tier == "dot" then
            return "sw_mm_solid_dot.tex"
        elseif solid_tier == "l" and not marker.near_corner then
            return "sw_mm_solid_l_" .. orient .. ".tex"
        else
            return "sw_mm_solid_m_" .. orient .. ".tex"
        end
    else
        if warn_tier == "dot" then
            return "sw_mm_warn_dot.tex"
        else
            return "sw_mm_warn_" .. orient .. ".tex"
        end
    end
end

local function ComputeMinimapState(zoom)
    local heading = 45
    local cam = rawget(_G, "TheCamera")
    if cam ~= nil and cam.GetHeading ~= nil then
        heading = cam:GetHeading()
    end
    local rad = heading * math.pi / 180
    local cos_h = math.cos(rad)
    local sin_h = math.sin(rad)

    local h_z = GetScreenOrientKey(1, 0, cos_h, sin_h)
    local h_x = GetScreenOrientKey(0, 1, cos_h, sin_h)

    local z = (type(zoom) == "number" and zoom > 0) and zoom or 2.0
    local solid_tier
    if z <= MM_ZOOM_CLOSE_MAX then
        solid_tier = "l"
    elseif z <= MM_ZOOM_MID_MAX then
        solid_tier = "m"
    else
        solid_tier = "dot"
    end
    local warn_tier = (z <= MM_WARN_DASH_MAX) and "dash" or "dot"

    return h_z, h_x, solid_tier, warn_tier
end

local function CreateBorderMarker(wx, wz, kind, axis, is_corner, near_corner, init_icon)
    local create_entity = rawget(_G, "CreateEntity")
    if type(create_entity) ~= "function" then
        return nil
    end
    local inst = create_entity()
    inst.entity:AddTransform()
    inst.Transform:SetPosition(wx, 0, wz)

    local mm = inst.entity:AddMiniMapEntity()
    mm:SetIcon(init_icon)
    if mm.SetPriority ~= nil then
        mm:SetPriority(is_corner and 4 or 3)
    end
    if mm.SetEnabled ~= nil then
        mm:SetEnabled(true)
    end

    inst:AddTag("FX")
    inst:AddTag("NOCLICK")
    inst.persists = false

    return {
        inst = inst,
        mm = mm,
        kind = kind,
        axis = axis,
        is_corner = is_corner,
        near_corner = near_corner,
        icon = init_icon,
    }
end

local function SpawnMinimapMarkers()
    _mm_markers = {}
    _mm_last_h_z = nil
    _mm_last_h_x = nil
    _mm_last_solid_tier = nil
    _mm_last_warn_tier = nil

    local rings = WorldBorderMap.GetActiveRings()
    if rings == nil then
        return
    end

    local h_z, h_x, solid_tier, warn_tier = ComputeMinimapState(2.0)
    _mm_last_h_z = h_z
    _mm_last_h_x = h_x
    _mm_last_solid_tier = solid_tier
    _mm_last_warn_tier = warn_tier

    local function add_marker(wx, wz, kind, axis, is_corner, near_corner)
        local desc = {
            kind = kind,
            axis = axis,
            is_corner = is_corner,
            near_corner = near_corner,
        }
        local icon = ResolveMarkerIcon(desc, h_z, h_x, solid_tier, warn_tier)
        local m = CreateBorderMarker(wx, wz, kind, axis, is_corner, near_corner, icon)
        if m ~= nil then
            _mm_markers[#_mm_markers + 1] = m
        end
    end

    for _, ring in ipairs(rings) do
        local r = ring.rect
        local kind = ring.kind
        local spacing = (kind == "solid") and MM_SPACING_SOLID or MM_SPACING_WARN

        -- 4 个直角转角节点
        add_marker(r.min_x, r.min_z, kind, nil, true, false)
        add_marker(r.max_x, r.min_z, kind, nil, true, false)
        add_marker(r.max_x, r.max_z, kind, nil, true, false)
        add_marker(r.min_x, r.max_z, kind, nil, true, false)

        -- 两条 z = const 边（北/南边，沿 X 轴分布）
        local span_x = r.max_x - r.min_x
        local steps_x = math.max(2, math.floor(span_x / spacing + 0.5))
        local dx = span_x / steps_x
        for i = 1, steps_x - 1 do
            local wx = r.min_x + dx * i
            local near_c = (wx - r.min_x) < MM_CORNER_GUARD_DIST or (r.max_x - wx) < MM_CORNER_GUARD_DIST
            add_marker(wx, r.min_z, kind, "z_const", false, near_c)
            add_marker(wx, r.max_z, kind, "z_const", false, near_c)
        end

        -- 两条 x = const 边（西/东边，沿 Z 轴分布）
        local span_z = r.max_z - r.min_z
        local steps_z = math.max(2, math.floor(span_z / spacing + 0.5))
        local dz = span_z / steps_z
        for i = 1, steps_z - 1 do
            local wz = r.min_z + dz * i
            local near_c = (wz - r.min_z) < MM_CORNER_GUARD_DIST or (r.max_z - wz) < MM_CORNER_GUARD_DIST
            add_marker(r.min_x, wz, kind, "x_const", false, near_c)
            add_marker(r.max_x, wz, kind, "x_const", false, near_c)
        end
    end
end

function WorldBorderMap.SyncMinimapMarkers(mw)
    if #_mm_markers == 0 or mw == nil or mw.minimap == nil then
        return
    end
    local zoom = mw.minimap:GetZoom() or 2.0
    local h_z, h_x, solid_tier, warn_tier = ComputeMinimapState(zoom)
    if h_z == _mm_last_h_z
        and h_x == _mm_last_h_x
        and solid_tier == _mm_last_solid_tier
        and warn_tier == _mm_last_warn_tier
    then
        return
    end

    _mm_last_h_z = h_z
    _mm_last_h_x = h_x
    _mm_last_solid_tier = solid_tier
    _mm_last_warn_tier = warn_tier

    for i = 1, #_mm_markers do
        local m = _mm_markers[i]
        if not m.is_corner and m.inst ~= nil and m.inst:IsValid() then
            local new_icon = ResolveMarkerIcon(m, h_z, h_x, solid_tier, warn_tier)
            if new_icon ~= m.icon then
                m.mm:SetIcon(new_icon)
                m.icon = new_icon
            end
        end
    end
end

-- ============================================================================
-- 模块统一入口
-- ============================================================================

function WorldBorderMap.Init(env, opts)
    local GLOBAL = env.GLOBAL
    opts = opts or {}

    local mode = opts.mode or "always"
    if mode ~= "always" and mode ~= "explored" then
        return
    end
    local style = opts.style or "losecontrol"
    if style ~= "losecontrol" and style ~= "both" and style ~= "warn" then
        style = "losecontrol"
    end

    -- 仅海难/哈姆雷特环境下生效，纯本体/巨人国直接零开销跳过
    if type(GLOBAL.rawget(GLOBAL, "BOATEQUIPSLOTS")) ~= "table" then
        return
    end

    _mode = mode
    _style = style

    if mode == "always" then
        -- 模式 1：无视迷雾直接显示（MapScreen 手绘线段浮层）
        local WorldBorderOverlay = GLOBAL.require("widgets/world_border_overlay")
        EnsureMapWidgetHook(env)

        env.AddClassPostConstruct("screens/mapscreen", function(self)
            if self.minimap == nil then
                return
            end

            local overlay = self:AddChild(WorldBorderOverlay(self.minimap))
            self._sw_border_overlay = overlay

            -- 严格锁定层级：位于 self.minimap 之上、位于 MapControls / 标点 / Boss / 眼骨浮层之下
            overlay:MoveToBack()
            self.minimap:MoveToBack()

            local old_become_active = self.OnBecomeActive
            self.OnBecomeActive = function(scr, ...)
                WorldBorderMap.ResetPan(scr.minimap)
                local ret = old_become_active(scr, ...)
                overlay:Refresh(true)
                return ret
            end

            local old_onupdate = self.OnUpdate
            self.OnUpdate = function(scr, dt, ...)
                local ret = old_onupdate(scr, dt, ...)
                overlay:Refresh(false)
                return ret
            end
        end)
    elseif mode == "explored" then
        -- 模式 2：仅已探索区域显示（原生 MiniMapEntity 沿边路标）
        env.AddSimPostInit(function()
            _mm_markers = {}
            _cached_world = nil
            if not WorldBorderMap.IsShipwreckedWorld() then
                return
            end
            local world = GLOBAL.GetWorld()
            if world == nil or world.Map == nil then
                return
            end
            local w = world.Map:GetSize()
            if type(w) == "number" and w > 0 then
                SpawnMinimapMarkers()
            else
                world:DoTaskInTime(0, SpawnMinimapMarkers)
            end
        end)

        env.AddClassPostConstruct("screens/mapscreen", function(self)
            if self.minimap == nil then
                return
            end

            local old_become_active = self.OnBecomeActive
            self.OnBecomeActive = function(scr, ...)
                local ret = old_become_active(scr, ...)
                WorldBorderMap.SyncMinimapMarkers(scr.minimap)
                return ret
            end

            local old_onupdate = self.OnUpdate
            self.OnUpdate = function(scr, dt, ...)
                local ret = old_onupdate(scr, dt, ...)
                WorldBorderMap.SyncMinimapMarkers(scr.minimap)
                return ret
            end
        end)
    end
end

return WorldBorderMap
