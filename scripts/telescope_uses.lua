-- ============================================================================
-- 模块 3：望远镜使用次数拓展（TelescopeUses）
-- 适用于《饥荒：单机版》海难及哈姆雷特兼容海难（纯本体/巨人国零开销跳过）：
--   - 分别调整普通望远镜（telescope，原版 5 次 -> 默认 20 次）与
--     超级望远镜（supertelescope，原版 5 次 -> 默认 30 次）的使用次数上限；
--   - 仅在初始化与 Prefab 生成期生效，日常游玩 0.000 ms 开销、零额外资产、
--     零自定义存档键；
--   - 兼容读档升降档：满耐久旧望远镜自动升级至新上限，已使用望远镜保留原剩余
--     次数，若后续调低上限则在 FiniteUses:OnLoad 自动钳制防 >100% 显示异常。
-- ============================================================================

local TelescopeUses = {}

local VANILLA_TELESCOPE_USES = 5

local function ApplyUsesToPrefab(env, prefab_name, target_uses)
    env.AddPrefabPostInit(prefab_name, function(inst)
        if inst == nil or inst.components == nil or inst.components.finiteuses == nil then
            return
        end
        local fu = inst.components.finiteuses
        fu:SetMaxUses(target_uses)
        fu:SetUses(target_uses)

        -- 防止日后调低配置上限时，旧档已存 uses 超过新 total 导致耐久度 >100%
        local old_onload = fu.OnLoad
        if type(old_onload) == "function" then
            fu.OnLoad = function(self, data, ...)
                local ret = old_onload(self, data, ...)
                if self.current ~= nil and self.total ~= nil and self.current > self.total then
                    self:SetUses(self.total)
                end
                return ret
            end
        end
    end)
end

function TelescopeUses.Init(env, opts)
    local GLOBAL = env.GLOBAL
    opts = opts or {}

    -- 仅在海难/哈姆雷特环境下生效，纯本体/巨人国直接零开销跳过
    if type(GLOBAL.rawget(GLOBAL, "BOATEQUIPSLOTS")) ~= "table" then
        return
    end
    local tuning = GLOBAL.rawget(GLOBAL, "TUNING")
    if type(tuning) ~= "table" or tuning.TELESCOPE_USES == nil then
        return
    end

    local normal_uses = opts.normal_uses
    if type(normal_uses) ~= "number" or normal_uses < 1 then
        normal_uses = 20
    end

    local super_uses = opts.super_uses
    if type(super_uses) ~= "number" or super_uses < 1 then
        super_uses = 30
    end

    -- 两者均设为原版 5 次时完全不修改 TUNING、不挂载任何 Prefab Hook
    if normal_uses == VANILLA_TELESCOPE_USES and super_uses == VANILLA_TELESCOPE_USES then
        return
    end

    -- 同步更新 TUNING.TELESCOPE_USES，确保工坊属性提示模组读取到普通望远镜的新上限
    tuning.TELESCOPE_USES = normal_uses

    -- 分别显式设置两款望远镜上限（支持普通与超级独立配置，互不覆盖）
    ApplyUsesToPrefab(env, "telescope", normal_uses)
    ApplyUsesToPrefab(env, "supertelescope", super_uses)
end

return TelescopeUses
