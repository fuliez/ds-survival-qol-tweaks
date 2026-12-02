-- ============================================================================
-- 模块 14：Boss 地图位置显示（BossMapIcons）
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特，日常游玩零每帧开销（0.000ms）。
--
-- 核心机制：
--   1. 零轮询事件追踪：仅在精确的 18 个 Boss Prefab + 毒桦栗树 deciduoustreeupdater
--      组件上挂载初始化回调；生成/读档即登记，死亡（death）/移除（onremove）/恢复常态
--      立即注销，绝不扫描全图实体、绝不使用 AddPrefabPostInitAny。
--   2. 双模式可见性：
--      - "always"（全图穿雾显示）：通过 MapScreen 浮层（BossMapOverlay）复用共享
--        MapCoordCore 双向投影渲染专属徽章、中文名称与实时血量条，穿透战争迷雾且不留存档。
--      - "explored"（仅已探索区域）：挂载引擎原生 MiniMapEntity（高优先级 9/8），
--        天然遵守战争迷雾且缩放/旋转零漂移；死亡或恢复普通树时自动关闭/还原图标。
--   3. 全 DLC 边界保护：
--      - 海妖（kraken）原版自带 quacken.png：穿雾模式禁用原版图标防重影，已探索模式升级为专属徽章；
--      - 大蛇（pugalisk）仅追踪蛇头 pugalisk，不标蛇身/蛇尾/尸体；
--      - 毒桦栗树仅 Hook deciduoustreeupdater 原型，对数千棵普通桦树零开销；
--      - 自动过滤哈姆雷特 INTERIOR_LIMBO 跨房间实体，室内地图自动隐藏室外浮层。
-- ============================================================================

local BossMapIcons = {}

local BOSS_ATLAS = "images/boss_map_icons.xml"
BossMapIcons.ATLAS = BOSS_ATLAS

-- 核心大 Boss（红金圆徽，priority = 9）
local MAJOR_BOSS_DEFS = {
    deerclops      = { name = "独眼巨鹿",   icon = "qol_boss_deerclops.tex",      tier = "major", priority = 9 },
    bearger        = { name = "熊獾",       icon = "qol_boss_bearger.tex",        tier = "major", priority = 9 },
    moose          = { name = "麋鹿鹅",     icon = "qol_boss_moose.tex",          tier = "major", priority = 9 },
    dragonfly      = { name = "龙蝇",       icon = "qol_boss_dragonfly.tex",      tier = "major", priority = 9 },
    minotaur       = { name = "远古守护者", icon = "qol_boss_minotaur.tex",       tier = "major", priority = 9 },
    tigershark     = { name = "虎鲨",       icon = "qol_boss_tigershark.tex",     tier = "major", priority = 9 },
    twister        = { name = "飓风海豹",   icon = "qol_boss_twister.tex",        tier = "major", priority = 9 },
    kraken         = { name = "海妖",       icon = "qol_boss_kraken.tex",         tier = "major", priority = 9, has_vanilla_icon = true },
    pugalisk       = { name = "大蛇",       icon = "qol_boss_pugalisk.tex",       tier = "major", priority = 9 },
    ancient_herald = { name = "远古先驱",   icon = "qol_boss_ancient_herald.tex", tier = "major", priority = 9 },
    ancient_hulk   = { name = "远古铁巨人", icon = "qol_boss_ancient_hulk.tex",   tier = "major", priority = 9 },
    antqueen       = { name = "蚁后",       icon = "qol_boss_antqueen.tex",       tier = "major", priority = 9 },
}

-- 精英 / 生态小 Boss（橙铜八角徽，priority = 8）
local MINI_BOSS_DEFS = {
    spiderqueen    = { name = "蜘蛛女王",   icon = "qol_boss_spiderqueen.tex",    tier = "mini",  priority = 8 },
    leif           = { name = "树精守卫",   icon = "qol_boss_leif.tex",           tier = "mini",  priority = 8 },
    leif_sparse    = { name = "树精守卫",   icon = "qol_boss_leif.tex",           tier = "mini",  priority = 8 },
    treeguard      = { name = "棕榈树精",   icon = "qol_boss_treeguard.tex",      tier = "mini",  priority = 8 },
    warg           = { name = "座狼",       icon = "qol_boss_warg.tex",           tier = "mini",  priority = 8 },
    spat           = { name = "钢羊",       icon = "qol_boss_spat.tex",           tier = "mini",  priority = 8 },
}

-- 毒桦栗树专属定义（不挂在普通 deciduoustree 上，仅由 deciduoustreeupdater 怪物态触发）
local DECIDUOUS_MONSTER_DEF = {
    name = "毒桦栗树",
    icon = "qol_boss_deciduous.tex",
    tier = "mini",
    priority = 8,
    is_deciduous_monster = true,
}

-- 内存追踪表：[inst] = def（仅存当前世界活体 Boss，通常 0~5 项）
local _tracked_bosses = {}
local _deciduous_hooked = false

local function IsBossAliveAndOutsideLimbo(inst, def)
    if inst == nil or not inst:IsValid() then
        return false
    end
    if inst.IsInLimbo ~= nil and inst:IsInLimbo() then
        return false
    end
    if inst:HasTag("INTERIOR_LIMBO") then
        return false
    end
    if def ~= nil and def.is_deciduous_monster then
        if not inst.monster or inst:HasTag("stump") or inst:HasTag("burnt") then
            return false
        end
        return true
    end
    if inst.components ~= nil and inst.components.health ~= nil and inst.components.health:IsDead() then
        return false
    end
    return true
end

-- 供 BossMapOverlay 查询当前存活且可见于室外大地图的 Boss 列表
function BossMapIcons.GetActiveBosses()
    local list = {}
    local stale = nil

    for inst, def in pairs(_tracked_bosses) do
        if inst == nil or not inst:IsValid() then
            stale = stale or {}
            table.insert(stale, inst)
        elseif def.is_deciduous_monster and (not inst.monster or inst:HasTag("stump") or inst:HasTag("burnt")) then
            stale = stale or {}
            table.insert(stale, inst)
        elseif inst.components ~= nil and inst.components.health ~= nil and inst.components.health:IsDead() then
            stale = stale or {}
            table.insert(stale, inst)
        elseif IsBossAliveAndOutsideLimbo(inst, def) then
            table.insert(list, {
                inst = inst,
                def = def,
            })
        end
    end

    if stale ~= nil then
        for _, inst in ipairs(stale) do
            _tracked_bosses[inst] = nil
        end
    end

    -- 排序：大 Boss 在前（高层级后绘可盖在小 Boss 上），同级按 GUID 保证稳定顺序
    table.sort(list, function(a, b)
        if a.def.tier ~= b.def.tier then
            return a.def.tier == "mini"
        end
        return (a.inst.GUID or 0) < (b.inst.GUID or 0)
    end)

    return list
end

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

local function TrackStandardBoss(inst, def, mode)
    if inst == nil or not inst:IsValid() then
        return
    end
    if inst.components ~= nil and inst.components.health ~= nil and inst.components.health:IsDead() then
        return
    end

    if mode == "always" then
        _tracked_bosses[inst] = def
        -- 海妖原版自带 quacken.png 地图图标；穿雾浮层模式下关闭原版图标，避免双图标重影
        if def.has_vanilla_icon and inst.MiniMapEntity ~= nil and inst.MiniMapEntity.SetEnabled ~= nil then
            inst.MiniMapEntity:SetEnabled(false)
        end
    elseif mode == "explored" then
        ApplyNativeMinimapIcon(inst, def)
    end

    local function Cleanup()
        _tracked_bosses[inst] = nil
        if mode == "explored" then
            DisableNativeMinimapIcon(inst, def)
        end
    end

    inst:ListenForEvent("death", Cleanup)
    inst:ListenForEvent("onremove", Cleanup)

    -- 读档时 OnLoad 晚于 AddPrefabPostInit 执行，延迟 0 秒兜底剔除已死亡存档实体
    inst:DoTaskInTime(0, function(ent)
        if ent == nil or not ent:IsValid() then
            _tracked_bosses[inst] = nil
            return
        end
        if ent.components ~= nil and ent.components.health ~= nil and ent.components.health:IsDead() then
            Cleanup()
        end
    end)
end

local function InstallDeciduousMonsterHook(env, mode)
    if _deciduous_hooked then
        return
    end
    _deciduous_hooked = true

    local function OnMonsterActivate(inst)
        if inst == nil or not inst:IsValid() then
            return
        end
        if inst:HasTag("stump") or inst:HasTag("burnt") then
            return
        end
        if mode == "always" then
            _tracked_bosses[inst] = DECIDUOUS_MONSTER_DEF
        elseif mode == "explored" then
            ApplyNativeMinimapIcon(inst, DECIDUOUS_MONSTER_DEF)
        end
    end

    local function OnMonsterDeactivate(inst)
        if inst == nil then
            return
        end
        _tracked_bosses[inst] = nil
        if mode == "explored" then
            DisableNativeMinimapIcon(inst, DECIDUOUS_MONSTER_DEF)
        end
    end

    env.AddComponentPostInit("deciduoustreeupdater", function(self, inst)
        inst = inst or self.inst
        local mt = getmetatable(self)
        local proto = (mt ~= nil and type(mt.__index) == "table") and mt.__index or mt
        if proto ~= nil and not proto._qol_boss_map_hooked then
            proto._qol_boss_map_hooked = true

            local old_start = proto.StartMonster
            if type(old_start) == "function" then
                proto.StartMonster = function(comp, ...)
                    local ret = old_start(comp, ...)
                    if comp.monster then
                        OnMonsterActivate(comp.inst)
                    end
                    return ret
                end
            end

            local old_stop = proto.StopMonster
            if type(old_stop) == "function" then
                proto.StopMonster = function(comp, ...)
                    OnMonsterDeactivate(comp.inst)
                    return old_stop(comp, ...)
                end
            end

            local old_onremove = proto.OnRemoveFromEntity
            proto.OnRemoveFromEntity = function(comp, ...)
                OnMonsterDeactivate(comp.inst)
                if type(old_onremove) == "function" then
                    return old_onremove(comp, ...)
                end
            end
        end

        if inst ~= nil and inst:IsValid() then
            inst:ListenForEvent("onremove", function(ent)
                _tracked_bosses[ent] = nil
            end)
            if self.monster or inst.monster then
                OnMonsterActivate(inst)
            end
        end
    end)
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

    -- 1. 按配置范围注册精确 Boss Prefab 钩子
    local active_defs = {}
    for prefab, def in pairs(MAJOR_BOSS_DEFS) do
        active_defs[prefab] = def
    end
    if scope ~= "major_only" then
        for prefab, def in pairs(MINI_BOSS_DEFS) do
            active_defs[prefab] = def
        end
    end

    for prefab, def in pairs(active_defs) do
        env.AddPrefabPostInit(prefab, function(inst)
            TrackStandardBoss(inst, def, mode)
        end)
    end

    -- 2. 精英小 Boss 包含毒桦栗树（仅在变身怪物态时通过 deciduoustreeupdater 零开销追踪）
    if scope ~= "major_only" then
        InstallDeciduousMonsterHook(env, mode)
    end

    -- 3. 仅已探索区域模式由 C++ MiniMapEntity 原生绘制，无需挂载大地图浮层
    if mode ~= "always" then
        return
    end

    -- 4. 全图穿雾模式：挂载共享 MapCoordCore 与 BossMapOverlay 大地图浮层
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
