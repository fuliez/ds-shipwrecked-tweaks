-- ============================================================================
-- 大地图海难世界边界手绘浮层（WorldBorderOverlay）
-- 挂载在 MapScreen 上（位于 MapWidget 之上、MapControls 与各模组标记浮层之下）：
--   1. 将校准后的海难世界边界矩形投影到当前大地图屏幕坐标系；
--   2. 采用 Liang-Barsky 视口裁剪 + 边锚定等分无缝平铺，仅渲染视口内可见线段，
--      在平移/缩放/Q&E 旋转/视角回正时零漂移、零虚线爬行、零边角溢出；
--   3. 全控件 SetClickable(false)，状态未变化时 O(1) 短路零开销。
-- ============================================================================

local Widget = require "widgets/widget"
local Image = require "widgets/image"
local WorldBorderMap = require "world_border_map"

local ATLAS = WorldBorderMap.OVERLAY_ATLAS
local TEX_SOLID = "sw_border_solid.tex"
local TEX_DASHED = "sw_border_dashed.tex"
local TEX_CORNER_SOLID = "sw_border_corner.tex"
local TEX_CORNER_DASHED = "sw_border_corner_dash.tex"

-- 原图条带纵横比 512 / 48 ≈ 10.6667，按 1:1 比例平铺保持手绘笔触与虚线节拍自然
local STRIP_ASPECT = 512 / 48
local VIEWPORT_PAD = 36
local TILE_OVERLAP_PX = 1.2
local RAD_TO_DEG = 180 / math.pi

-- Liang-Barsky 2D 线段矩形裁剪：返回可见参数区间 (t0, t1) in [0, 1]，完全不可见则返回 nil
local function ClipSegmentToRect(x0, y0, x1, y1, xmin, ymin, xmax, ymax)
    local dx = x1 - x0
    local dy = y1 - y0
    local t0 = 0.0
    local t1 = 1.0

    local function clip_edge(p, q)
        if p == 0 then
            return q >= 0
        end
        local r = q / p
        if p < 0 then
            if r > t1 then
                return false
            end
            if r > t0 then
                t0 = r
            end
        else
            if r < t0 then
                return false
            end
            if r < t1 then
                t1 = r
            end
        end
        return true
    end

    if not clip_edge(-dx, x0 - xmin) then return nil end
    if not clip_edge(dx, xmax - x0) then return nil end
    if not clip_edge(-dy, y0 - ymin) then return nil end
    if not clip_edge(dy, ymax - y0) then return nil end

    if t1 <= t0 then
        return nil
    end
    return t0, t1
end

local WorldBorderOverlay = Class(Widget, function(self, map_widget)
    Widget._ctor(self, "SWWorldBorderOverlay")

    self.map_widget = map_widget

    -- 左下角 1:1 屏幕像素坐标系（与 TheSim:GetScreenSize() 完全对齐）
    self:SetHAnchor(ANCHOR_LEFT)
    self:SetVAnchor(ANCHOR_BOTTOM)
    self:SetClickable(false)

    -- 线段在下、转角菱形饰钉在上，确保直角交汇处收口干净自然
    self.lines_root = self:AddChild(Widget("SWBorderLinesRoot"))
    self.lines_root:SetClickable(false)

    self.corners_root = self:AddChild(Widget("SWBorderCornersRoot"))
    self.corners_root:SetClickable(false)

    self.pools = {
        solid = {},
        dashed = {},
        corner_solid = {},
        corner_dashed = {},
    }

    self._last_cx = nil
    self._last_cz = nil
    self._last_zoom = nil
    self._last_heading = nil
    self._last_sw = nil
    self._last_sh = nil
    self._last_ring_count = nil
end)

function WorldBorderOverlay:AcquireSprite(pool_key, parent, tex, used_counts)
    local idx = (used_counts[pool_key] or 0) + 1
    used_counts[pool_key] = idx
    local pool = self.pools[pool_key]
    local img = pool[idx]
    if img == nil then
        img = parent:AddChild(Image(ATLAS, tex))
        img:SetClickable(false)
        pool[idx] = img
    end
    img:Show()
    return img
end

function WorldBorderOverlay:HideUnused(used_counts)
    for pool_key, pool in pairs(self.pools) do
        local used = used_counts[pool_key] or 0
        for i = used + 1, #pool do
            pool[i]:Hide()
        end
    end
end

function WorldBorderOverlay:HideAll()
    for _, pool in pairs(self.pools) do
        for i = 1, #pool do
            pool[i]:Hide()
        end
    end
end

function WorldBorderOverlay:Refresh(force)
    local rings = WorldBorderMap.GetActiveRings()
    if rings == nil then
        if self._last_ring_count ~= 0 then
            self:HideAll()
            self._last_ring_count = 0
        end
        return
    end

    local p = WorldBorderMap.GetProjectionParams(self.map_widget)
    if p == nil then
        if self._last_ring_count ~= 0 then
            self:HideAll()
            self._last_ring_count = 0
        end
        return
    end

    local ring_count = #rings
    if not force
        and self._last_ring_count == ring_count
        and self._last_cx == p.cx_world
        and self._last_cz == p.cz_world
        and self._last_zoom == p.zoom
        and self._last_heading == p.heading
        and self._last_sw == p.sw
        and self._last_sh == p.sh
    then
        return
    end

    self._last_ring_count = ring_count
    self._last_cx = p.cx_world
    self._last_cz = p.cz_world
    self._last_zoom = p.zoom
    self._last_heading = p.heading
    self._last_sw = p.sw
    self._last_sh = p.sh

    -- 随缩放平滑微调线宽与转角饰钉尺寸：近/中景厚实清晰，极远全景细雅精致
    local zt = (p.zoom - 4.0) / 10.0
    if zt < 0 then
        zt = 0
    elseif zt > 1 then
        zt = 1
    end

    local solid_h = 20.0 - 6.0 * zt
    local dashed_h = 17.0 - 5.0 * zt
    local solid_corner_sz = 26.0 - 8.0 * zt
    local dashed_corner_sz = 22.0 - 7.0 * zt

    local vmin_x = -VIEWPORT_PAD
    local vmin_y = -VIEWPORT_PAD
    local vmax_x = p.sw + VIEWPORT_PAD
    local vmax_y = p.sh + VIEWPORT_PAD

    local used_counts = {
        solid = 0,
        dashed = 0,
        corner_solid = 0,
        corner_dashed = 0,
    }

    for r_idx = 1, ring_count do
        local ring = rings[r_idx]
        local rect = ring.rect
        local is_solid = (ring.kind == "solid")

        local line_pool_key = is_solid and "solid" or "dashed"
        local line_tex = is_solid and TEX_SOLID or TEX_DASHED
        local corner_pool_key = is_solid and "corner_solid" or "corner_dashed"
        local corner_tex = is_solid and TEX_CORNER_SOLID or TEX_CORNER_DASHED

        local strip_h = is_solid and solid_h or dashed_h
        local corner_sz = is_solid and solid_corner_sz or dashed_corner_sz
        local target_tile_len = strip_h * STRIP_ASPECT

        -- 顺时针 4 个世界转角投影到屏幕像素坐标
        local c1x, c1y = WorldBorderMap.WorldToScreen(self.map_widget, rect.min_x, rect.min_z, p)
        local c2x, c2y = WorldBorderMap.WorldToScreen(self.map_widget, rect.max_x, rect.min_z, p)
        local c3x, c3y = WorldBorderMap.WorldToScreen(self.map_widget, rect.max_x, rect.max_z, p)
        local c4x, c4y = WorldBorderMap.WorldToScreen(self.map_widget, rect.min_x, rect.max_z, p)

        local corners_x = { c1x, c2x, c3x, c4x }
        local corners_y = { c1y, c2y, c3y, c4y }

        -- 转角菱形旋转对齐第一条边界方向，确保 4 个尖角严格顺沿相交两边
        local corner_rot = -math.atan2(c2y - c1y, c2x - c1x) * RAD_TO_DEG

        for e_idx = 1, 4 do
            local next_idx = (e_idx % 4) + 1
            local ax = corners_x[e_idx]
            local ay = corners_y[e_idx]
            local bx = corners_x[next_idx]
            local by = corners_y[next_idx]

            local edx = bx - ax
            local edy = by - ay
            local total_len = math.sqrt(edx * edx + edy * edy)
            if total_len >= 1.0 then
                local t0, t1 = ClipSegmentToRect(ax, ay, bx, by, vmin_x, vmin_y, vmax_x, vmax_y)
                if t0 ~= nil then
                    local ux = edx / total_len
                    local uy = edy / total_len
                    -- DS UITransform:SetRotation 正角为顺时针，屏幕 (+X 右, +Y 上) 取 -atan2
                    local rot_deg = -math.atan2(uy, ux) * RAD_TO_DEG

                    -- 按整条边长等分瓦片（仅依赖 zoom，平移时完全锚定地图无虚线爬行）
                    local num_tiles = math.max(1, math.floor(total_len / target_tile_len + 0.5))
                    local seg_len = total_len / num_tiles
                    local draw_len = (num_tiles > 1) and (seg_len + TILE_OVERLAP_PX) or seg_len

                    local d_start = t0 * total_len
                    local d_end = t1 * total_len
                    local k_first = math.floor(d_start / seg_len)
                    if k_first < 0 then
                        k_first = 0
                    end
                    local k_last = math.ceil(d_end / seg_len) - 1
                    if k_last >= num_tiles then
                        k_last = num_tiles - 1
                    end

                    for k = k_first, k_last do
                        local mid_d = (k + 0.5) * seg_len
                        local mx = ax + ux * mid_d
                        local my = ay + uy * mid_d
                        local img = self:AcquireSprite(line_pool_key, self.lines_root, line_tex, used_counts)
                        img:SetPosition(mx, my, 0)
                        img:SetSize(draw_len, strip_h)
                        img:SetRotation(rot_deg)
                    end
                end
            end

            -- 仅当转角落在视口（含安全边距）内时渲染手绘海图菱形角饰
            if ax >= vmin_x and ax <= vmax_x and ay >= vmin_y and ay <= vmax_y then
                local c_img = self:AcquireSprite(corner_pool_key, self.corners_root, corner_tex, used_counts)
                c_img:SetPosition(ax, ay, 0)
                c_img:SetSize(corner_sz, corner_sz)
                c_img:SetRotation(corner_rot)
            end
        end
    end

    self:HideUnused(used_counts)
end

return WorldBorderOverlay
