-- ============================================================================
-- 模块 14：Boss 地图位置显示（BossMapIcons）
-- 复用共享核心 BossTrackerCore 与 MapCoordCore，日常游玩零每帧开销（0.000ms）。
--
-- 双模式可见性：
--   - "always"（全图穿雾显示）：通过 MapScreen 浮层（BossMapOverlay）渲染专属徽章、
--     中文名称与实时血量条，穿透战争迷雾且不留存档；同时关闭海妖原版 quacken.png 防重影。
--   - "explored"（仅已探索区域）：挂载引擎原生 MiniMapEntity（优先级 9/8），天然遵守
--     战争迷雾且缩放/旋转零漂移；死亡或毒桦栗树恢复常态时自动关闭/还原原版树标。
-- ============================================================================

local BossMapIcons = {}

local _map_scope = "all"

local function ApplyNativeMinimapIcon(inst, def)
    if inst == nil or not inst:IsValid() then
        return
    end
    local minimap = inst.MiniMapEntity
    if minimap == nil then
        minimap = inst.entity:AddMiniMapEntity()
    end
    if minimap == nil then
        return
    end
    minimap:SetIcon(def.icon)
    if minimap.SetPriority ~= nil then
        minimap:SetPriority(def.priority or 8)
    end
    if minimap.SetEnabled ~= nil then
        minimap:SetEnabled(true)
    end
end

local function DisableNativeMinimapIcon(inst, def)
    if inst == nil or not inst:IsValid() or inst.MiniMapEntity == nil then
        return
    end
    if def ~= nil and def.is_deciduous_monster then
        -- 毒桦栗树恢复普通桦树时还原原版树标；若已被砍桩或烧毁则保留原版树桩/焦树图标
        if not inst:HasTag("stump") and not inst:HasTag("burnt") then
            inst.MiniMapEntity:SetIcon("tree_leaf.png")
            if inst.MiniMapEntity.SetPriority ~= nil then
                inst.MiniMapEntity:SetPriority(-1)
            end
        end
        return
    end
    if inst.MiniMapEntity.SetEnabled ~= nil then
        inst.MiniMapEntity:SetEnabled(false)
    end
end

function BossMapIcons.GetActiveBosses()
    local BossTrackerCore = require("boss_tracker_core")
    return BossTrackerCore.GetActiveBosses(_map_scope)
end

function BossMapIcons.Init(env, opts)
    local GLOBAL = env.GLOBAL
    opts = opts or {}

    local mode = opts.mode or "always"
    if mode ~= "always" and mode ~= "explored" then
        return
    end

    local scope = opts.scope or "all"
    local label_mode = opts.label_mode or "name_hover_hp"
    _map_scope = scope

    local BossTrackerCore = GLOBAL.require("boss_tracker_core")
    BossMapIcons.ATLAS = BossTrackerCore.ATLAS

    -- 1. 订阅共享 BossTrackerCore 生命周期事件，按地图模式同步原版/专属 MiniMapEntity
    BossTrackerCore.AddLifecycleListener({
        on_add = function(inst, def)
            if not BossTrackerCore.MatchesScope(def, scope) then
                return
            end
            if mode == "always" then
                -- 海妖原版自带 quacken.png 地图图标；穿雾浮层模式下关闭原版图标，避免双图标重影
                if def.has_vanilla_icon and inst.MiniMapEntity ~= nil and inst.MiniMapEntity.SetEnabled ~= nil then
                    inst.MiniMapEntity:SetEnabled(false)
                end
            elseif mode == "explored" then
                ApplyNativeMinimapIcon(inst, def)
            end
        end,
        on_remove = function(inst, def)
            if not BossTrackerCore.MatchesScope(def, scope) then
                return
            end
            if mode == "explored" then
                DisableNativeMinimapIcon(inst, def)
            end
        end,
    })

    BossTrackerCore.EnsureTracking(env, scope)

    -- 2. 仅已探索区域模式由 C++ MiniMapEntity 原生绘制，无需挂载大地图浮层
    if mode ~= "always" then
        return
    end

    -- 3. 全图穿雾模式：挂载共享 MapCoordCore 与 BossMapOverlay 大地图浮层
    local MapCoordCore = GLOBAL.require("map_coord_core")
    local BossMapOverlay = GLOBAL.require("widgets/boss_map_overlay")

    MapCoordCore.EnsureHook(env)

    env.AddClassPostConstruct("screens/mapscreen", function(self)
        if self.minimap == nil then
            return
        end

        local overlay = self:AddChild(BossMapOverlay(self.minimap, {
            label_mode = label_mode,
        }))
        self._qol_boss_overlay = overlay
        self.minimap._qol_boss_overlay = overlay

        local old_become_active = self.OnBecomeActive
        self.OnBecomeActive = function(scr, ...)
            MapCoordCore.ResetPan(scr.minimap)
            local ret = old_become_active(scr, ...)
            overlay:Refresh()
            return ret
        end

        local old_onupdate = self.OnUpdate
        self.OnUpdate = function(scr, dt, ...)
            local ret = old_onupdate(scr, dt, ...)
            overlay:Refresh()
            return ret
        end
    end)
end

return BossMapIcons
