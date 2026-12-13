-- ============================================================================
-- 模块 4：椰树叶棚箱子级双向紧凑摆放（PalmleafHutSpacing）
-- 适用于《饥荒：单机版》海难及哈姆雷特兼容海难（纯本体/巨人国零开销跳过）：
--   1. 动态对齐普通木箱（treasurechest）的运行时 min_spacing（原版 1.0；
--      若工坊「几何布局」开启 REDUCECHESTSPACING 则自动对齐为 0.9），并将
--      palmleaf_hut 同步写入全套配方表，兼容跨世界 MergeRecipes 重合并；
--   2. 在 Builder 原型级（严格位于几何布局 BuilderPostInit Snap 之内）对
--      附近已建椰树叶棚实现双向紧凑判定：
--        - 先建火坑/壁炉/锅/箱子后贴着建椰树叶棚：1 格即可摆放；
--        - 先建椰树叶棚后在棚旁/棚下建火坑/锅/冰箱等：同样 1 格即可摆放；
--        - 距离 < 目标间距（1.0 / 0.9）时依然严格阻断，杜绝 0 距离重叠；
--   3. 使用纯事件维护的在场椰树叶棚轻量索引表替代 FindEntities，日常游玩
--      0.000 ms 开销，几何布局大网格预览亦无感零卡顿，零自定义存档键。
-- ============================================================================

local PalmleafHutSpacing = {}

local DEFAULT_CHEST_SPACING = 1.0
local RECIPE_TABLE_NAMES = {
    "Recipes",
    "Common_Recipes",
    "Shipwrecked_Recipes",
    "Porkland_Recipes",
    "RoG_Recipes",
    "Vanilla_Recipes",
}

local _active_huts = {}
local _active_hut_count = 0
local _builder_hooked = false

local function GetChestSpacing(GLOBAL)
    local get_recipe = GLOBAL.rawget(GLOBAL, "GetRecipe")
    if type(get_recipe) == "function" then
        local chest = get_recipe("treasurechest")
        if type(chest) == "table" and type(chest.min_spacing) == "number"
            and chest.min_spacing > 0 and chest.min_spacing <= 1.5
        then
            return chest.min_spacing
        end
    end
    local common = GLOBAL.rawget(GLOBAL, "Common_Recipes")
    if type(common) == "table" and type(common.treasurechest) == "table"
        and type(common.treasurechest.min_spacing) == "number"
        and common.treasurechest.min_spacing > 0 and common.treasurechest.min_spacing <= 1.5
    then
        return common.treasurechest.min_spacing
    end
    return DEFAULT_CHEST_SPACING
end

local function SyncPalmleafHutRecipeSpacing(GLOBAL)
    local target = GetChestSpacing(GLOBAL)
    for i = 1, #RECIPE_TABLE_NAMES do
        local tbl = GLOBAL.rawget(GLOBAL, RECIPE_TABLE_NAMES[i])
        if type(tbl) == "table" and type(tbl.palmleaf_hut) == "table" then
            tbl.palmleaf_hut.min_spacing = target
        end
    end
    local get_recipe = GLOBAL.rawget(GLOBAL, "GetRecipe")
    if type(get_recipe) == "function" then
        local rec = get_recipe("palmleaf_hut")
        if type(rec) == "table" then
            rec.min_spacing = target
        end
    end
    return target
end

local function RegisterHut(inst)
    if inst == nil or _active_huts[inst] then
        return
    end
    _active_huts[inst] = true
    _active_hut_count = _active_hut_count + 1
    inst:ListenForEvent("onremove", function(ent)
        if _active_huts[ent] then
            _active_huts[ent] = nil
            _active_hut_count = _active_hut_count - 1
            if _active_hut_count < 0 then
                _active_hut_count = 0
            end
        end
    end)
end

local function InstallBuilderPrototypeHook(GLOBAL)
    if _builder_hooked then
        return
    end
    local Builder = GLOBAL.require("components/builder")
    if type(Builder) ~= "table" or type(Builder.CanBuildAtPoint) ~= "function" then
        return
    end
    _builder_hooked = true

    local old_can_build = Builder.CanBuildAtPoint
    Builder.CanBuildAtPoint = function(self, pt, recipe, ...)
        if pt == nil or type(recipe) ~= "table" then
            return old_can_build(self, pt, recipe, ...)
        end

        local hut_spacing = GetChestSpacing(GLOBAL)

        -- 放置椰树叶棚自身：兜底确保其间距始终对齐木箱（抵御运行时外部覆盖）
        if recipe.name == "palmleaf_hut" then
            if recipe.min_spacing ~= hut_spacing then
                recipe.min_spacing = hut_spacing
            end
            return old_can_build(self, pt, recipe, ...)
        end

        -- 放置其他建筑：若当前世界无椰树叶棚，或该配方自身间距已 <= 木箱间距，直接零开销透传
        if _active_hut_count <= 0 then
            return old_can_build(self, pt, recipe, ...)
        end

        local rec_rad = recipe.min_spacing or 3.2
        if rec_rad <= hut_spacing then
            return old_can_build(self, pt, recipe, ...)
        end

        -- 仅遍历在场椰树叶棚：距离 < hut_spacing 立即拒放（防 0 距离重叠）；
        -- 距离处于 [hut_spacing, max(6, rec_rad)] 的棚临时挂 NOBLOCK 放行，pcall 后无条件还原
        local check_rad = (rec_rad > 6) and rec_rad or 6
        local check_rad_sq = check_rad * check_rad
        local min_rad_sq = hut_spacing * hut_spacing
        local px, pz = pt.x, pt.z

        local masked = nil
        local stale = nil

        for hut in pairs(_active_huts) do
            if hut == nil or not hut:IsValid() then
                if stale == nil then
                    stale = {}
                end
                stale[#stale + 1] = hut
            elseif hut ~= self.inst
                and hut.entity ~= nil and hut.entity:IsVisible()
                and hut.Transform ~= nil
                and not hut:HasTag("NOBLOCK")
                and (hut.components == nil or hut.components.placer == nil)
            then
                local hx, hy_unused, hz = hut.Transform:GetWorldPosition()
                local dx = hx - px
                local dz = hz - pz
                local dsq = dx * dx + dz * dz
                if dsq < min_rad_sq then
                    if stale ~= nil then
                        for i = 1, #stale do
                            if _active_huts[stale[i]] then
                                _active_huts[stale[i]] = nil
                                _active_hut_count = math.max(0, _active_hut_count - 1)
                            end
                        end
                    end
                    return false
                elseif dsq <= check_rad_sq then
                    if masked == nil then
                        masked = {}
                    end
                    masked[#masked + 1] = hut
                end
            end
        end

        if stale ~= nil then
            for i = 1, #stale do
                if _active_huts[stale[i]] then
                    _active_huts[stale[i]] = nil
                    _active_hut_count = math.max(0, _active_hut_count - 1)
                end
            end
        end

        if masked == nil then
            return old_can_build(self, pt, recipe, ...)
        end

        for i = 1, #masked do
            masked[i]:AddTag("NOBLOCK")
        end

        local ok, result = GLOBAL.pcall(old_can_build, self, pt, recipe, ...)

        for i = 1, #masked do
            if masked[i]:IsValid() then
                masked[i]:RemoveTag("NOBLOCK")
            end
        end

        if not ok then
            GLOBAL.error(result)
        end
        return result
    end
end

function PalmleafHutSpacing.Init(env, opts)
    local GLOBAL = env.GLOBAL
    opts = opts or {}

    if opts.mode ~= "chest" then
        return
    end

    -- 仅在海难/哈姆雷特环境下生效，纯本体/巨人国直接零开销跳过
    if type(GLOBAL.rawget(GLOBAL, "BOATEQUIPSLOTS")) ~= "table" then
        return
    end

    -- 在所有 modmain 加载完成后的各初始化节点同步配方间距（兼容任意加载顺序的几何布局）
    SyncPalmleafHutRecipeSpacing(GLOBAL)
    env.AddGamePostInit(function()
        SyncPalmleafHutRecipeSpacing(GLOBAL)
    end)
    env.AddPlayerPostInit(function()
        SyncPalmleafHutRecipeSpacing(GLOBAL)
    end)
    env.AddSimPostInit(function()
        SyncPalmleafHutRecipeSpacing(GLOBAL)
    end)

    -- 追踪在场椰树叶棚实体（纯事件，无每帧扫描）
    env.AddPrefabPostInit("palmleaf_hut", RegisterHut)

    -- 在原型级挂接 Builder:CanBuildAtPoint，确保严格位于几何布局 Snap 之后执行
    InstallBuilderPrototypeHook(GLOBAL)
end

return PalmleafHutSpacing
