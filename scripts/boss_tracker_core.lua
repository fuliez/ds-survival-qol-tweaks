-- ============================================================================
-- 共享核心：全 DLC Boss 零轮询事件追踪器（BossTrackerCore）
-- 由「Boss 地图位置显示 (boss_map_icons)」与「Boss 战斗血条 (boss_health_bar)」共用：
--   1. 统一维护全 DLC 12 类核心大 Boss + 6 类精英小 Boss（含毒桦栗树）的定义与专属徽章；
--   2. 每个 Boss Prefab 与 deciduoustreeupdater 仅注册一次 Hook（幂等防重入），
--      支持地图显示与血条功能各自独立开关或使用不同范围配置（取并集追踪、按需过滤）；
--   3. 统一处理大蛇身体段（pugalisk_body/tail/segment -> host）与毒桦栗树根（deciduous_root -> owner）
--      归属解析，及血量/毒桦栗树砍伐次数读取。
-- ============================================================================

local BossTrackerCore = {}

local BOSS_ATLAS = "images/boss_map_icons.xml"
BossTrackerCore.ATLAS = BOSS_ATLAS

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
-- passive_when_asleep: 树精被松果安抚休眠时路过不主动弹出战斗血条，苏醒/交火才弹出
local MINI_BOSS_DEFS = {
    spiderqueen    = { name = "蜘蛛女王",   icon = "qol_boss_spiderqueen.tex",    tier = "mini",  priority = 8 },
    leif           = { name = "树精守卫",   icon = "qol_boss_leif.tex",           tier = "mini",  priority = 8, passive_when_asleep = true },
    leif_sparse    = { name = "树精守卫",   icon = "qol_boss_leif.tex",           tier = "mini",  priority = 8, passive_when_asleep = true },
    treeguard      = { name = "棕榈树精",   icon = "qol_boss_treeguard.tex",      tier = "mini",  priority = 8, passive_when_asleep = true },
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

BossTrackerCore.MAJOR_BOSS_DEFS = MAJOR_BOSS_DEFS
BossTrackerCore.MINI_BOSS_DEFS = MINI_BOSS_DEFS
BossTrackerCore.DECIDUOUS_MONSTER_DEF = DECIDUOUS_MONSTER_DEF

local _tracked_bosses = {}       -- [inst] = def
local _tracked_count = 0
local _hooked_prefabs = {}       -- [prefab] = true
local _deciduous_hooked = false
local _listeners = {}            -- { on_add = fn, on_remove = fn }

local function NotifyAdd(inst, def)
    for _, listener in ipairs(_listeners) do
        if listener.on_add ~= nil then
            listener.on_add(inst, def)
        end
    end
end

local function NotifyRemove(inst, def, reason)
    for _, listener in ipairs(_listeners) do
        if listener.on_remove ~= nil then
            listener.on_remove(inst, def, reason)
        end
    end
end

local function RegisterBoss(inst, def)
    if inst == nil or not inst:IsValid() then
        return
    end
    if _tracked_bosses[inst] == nil then
        _tracked_count = _tracked_count + 1
    end
    _tracked_bosses[inst] = def
    NotifyAdd(inst, def)
end

local function UnregisterBoss(inst, reason)
    if inst == nil then
        return
    end
    local def = _tracked_bosses[inst]
    if def ~= nil then
        _tracked_bosses[inst] = nil
        _tracked_count = math.max(0, _tracked_count - 1)
        NotifyRemove(inst, def, reason)
    end
end

function BossTrackerCore.AddLifecycleListener(listener)
    if type(listener) == "table" then
        table.insert(_listeners, listener)
    end
end

function BossTrackerCore.MatchesScope(def, scope)
    if def == nil then
        return false
    end
    if scope == "major_only" then
        return def.tier == "major"
    end
    return true
end

function BossTrackerCore.GetDef(inst)
    if inst == nil then
        return nil
    end
    return _tracked_bosses[inst]
end

function BossTrackerCore.GetTrackedCount(scope)
    if scope == nil or scope == "all" then
        return _tracked_count
    end
    local count = 0
    for _, def in pairs(_tracked_bosses) do
        if BossTrackerCore.MatchesScope(def, scope) then
            count = count + 1
        end
    end
    return count
end

-- 将关联身体段或召唤攻击体解析为主 Boss 实体（支持大蛇身体/尾巴与毒桦栗树地刺）
function BossTrackerCore.ResolveBossEntity(ent)
    if ent == nil or not ent:IsValid() then
        return nil, nil
    end

    local direct_def = _tracked_bosses[ent]
    if direct_def ~= nil then
        return ent, direct_def
    end

    local prefab = ent.prefab
    if prefab == "pugalisk_body" or prefab == "pugalisk_tail" or prefab == "pugalisk_segment" then
        local host = ent.host
        if host ~= nil and host:IsValid() and _tracked_bosses[host] ~= nil then
            return host, _tracked_bosses[host]
        end
    elseif prefab == "deciduous_root" then
        local owner = ent.owner
        if owner ~= nil and owner:IsValid() and _tracked_bosses[owner] ~= nil then
            return owner, _tracked_bosses[owner]
        end
    end

    return nil, nil
end

function BossTrackerCore.IsBossAliveAndVisible(inst, def)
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

-- 查询当前世界存活且不在 Limbo 中的 Boss 列表（可按范围过滤）
function BossTrackerCore.GetActiveBosses(scope)
    local list = {}
    local stale = nil

    for inst, def in pairs(_tracked_bosses) do
        if inst == nil or not inst:IsValid() then
            stale = stale or {}
            table.insert(stale, { inst = inst, reason = "invalid" })
        elseif def.is_deciduous_monster and (not inst.monster or inst:HasTag("stump") or inst:HasTag("burnt")) then
            stale = stale or {}
            table.insert(stale, { inst = inst, reason = "calm" })
        elseif inst.components ~= nil and inst.components.health ~= nil and inst.components.health:IsDead() then
            stale = stale or {}
            table.insert(stale, { inst = inst, reason = "death" })
        elseif BossTrackerCore.MatchesScope(def, scope) and BossTrackerCore.IsBossAliveAndVisible(inst, def) then
            table.insert(list, {
                inst = inst,
                def = def,
            })
        end
    end

    if stale ~= nil then
        for _, item in ipairs(stale) do
            UnregisterBoss(item.inst, item.reason)
        end
    end

    -- 排序：小 Boss 在前、大 Boss 在后（供地图浮层将大 Boss 压在小 Boss 之上），同级按 GUID 稳定
    table.sort(list, function(a, b)
        if a.def.tier ~= b.def.tier then
            return a.def.tier == "mini"
        end
        return (a.inst.GUID or 0) < (b.inst.GUID or 0)
    end)

    return list
end

local function FormatInt(n)
    if type(n) ~= "number" then
        return "0"
    end
    return tostring(math.max(0, math.floor(n + 0.5)))
end

-- 统一读取 Boss 实时血量（或毒桦栗树剩余砍伐次数）
function BossTrackerCore.GetBossVitalInfo(inst, def)
    if inst == nil or not inst:IsValid() then
        return nil
    end

    if def ~= nil and def.is_deciduous_monster then
        local workable = inst.components ~= nil and inst.components.workable or nil
        local left = workable ~= nil and workable.workleft or nil
        if type(left) == "number" and left > 0 then
            local tuning = rawget(_G, "TUNING")
            local max_chops = (tuning ~= nil and tuning.DECIDUOUS_CHOPS_MONSTER) or 12
            if type(max_chops) ~= "number" or max_chops <= 0 then
                max_chops = 12
            end
            local pct = math.min(1, math.max(0, left / max_chops))
            return {
                cur = left,
                max = max_chops,
                pct = pct,
                text = "砍伐 " .. FormatInt(left) .. "/" .. FormatInt(max_chops),
                is_work = true,
            }
        end
        return nil
    end

    local health = inst.components ~= nil and inst.components.health or nil
    if health == nil then
        return nil
    end

    local cur = health.currenthealth or 0
    local max = health.maxhealth or 0
    if max <= 0 then
        return nil
    end
    local pct = math.min(1, math.max(0, cur / max))
    return {
        cur = cur,
        max = max,
        pct = pct,
        text = FormatInt(cur) .. " / " .. FormatInt(max),
        is_work = false,
    }
end

local function InstallStandardBossHook(env, prefab, def)
    if _hooked_prefabs[prefab] then
        return
    end
    _hooked_prefabs[prefab] = true

    env.AddPrefabPostInit(prefab, function(inst)
        if inst == nil or not inst:IsValid() then
            return
        end
        if inst.components ~= nil and inst.components.health ~= nil and inst.components.health:IsDead() then
            return
        end

        RegisterBoss(inst, def)

        inst:ListenForEvent("death", function(ent)
            UnregisterBoss(ent, "death")
        end)
        inst:ListenForEvent("onremove", function(ent)
            UnregisterBoss(ent, "remove")
        end)

        -- 读档时 OnLoad 晚于 AddPrefabPostInit 执行，延迟 0 秒兜底剔除已死亡存档实体
        inst:DoTaskInTime(0, function(ent)
            if ent == nil or not ent:IsValid() then
                UnregisterBoss(inst, "invalid")
                return
            end
            if ent.components ~= nil and ent.components.health ~= nil and ent.components.health:IsDead() then
                UnregisterBoss(ent, "death")
            end
        end)
    end)
end

local function InstallDeciduousMonsterHook(env)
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
        RegisterBoss(inst, DECIDUOUS_MONSTER_DEF)
    end

    local function OnMonsterDeactivate(inst, reason)
        if inst == nil then
            return
        end
        UnregisterBoss(inst, reason or "calm")
    end

    local function IsDeciduousDefeated(inst)
        if inst == nil then
            return false
        end
        if inst:HasTag("stump") or inst:HasTag("burnt") then
            return true
        end
        local workable = inst.components ~= nil and inst.components.workable or nil
        if workable ~= nil and type(workable.workleft) == "number" and workable.workleft <= 0 then
            return true
        end
        return false
    end

    env.AddComponentPostInit("deciduoustreeupdater", function(self, inst)
        inst = inst or self.inst
        local mt = getmetatable(self)
        local proto = (mt ~= nil and type(mt.__index) == "table") and mt.__index or mt
        if proto ~= nil and not proto._qol_boss_tracker_hooked then
            proto._qol_boss_tracker_hooked = true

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
                    OnMonsterDeactivate(comp.inst, IsDeciduousDefeated(comp.inst) and "death" or "calm")
                    return old_stop(comp, ...)
                end
            end

            local old_onremove = proto.OnRemoveFromEntity
            proto.OnRemoveFromEntity = function(comp, ...)
                OnMonsterDeactivate(comp.inst, IsDeciduousDefeated(comp.inst) and "death" or "calm")
                if type(old_onremove) == "function" then
                    return old_onremove(comp, ...)
                end
            end
        end

        if inst ~= nil and inst:IsValid() then
            inst:ListenForEvent("onremove", function(ent)
                UnregisterBoss(ent, "remove")
            end)
            if self.monster or inst.monster then
                OnMonsterActivate(inst)
            end
        end
    end)
end

-- 按需启用对应范围的 Boss 追踪（可多次调用，自动取并集且零重复注册）
function BossTrackerCore.EnsureTracking(env, scope)
    for prefab, def in pairs(MAJOR_BOSS_DEFS) do
        InstallStandardBossHook(env, prefab, def)
    end
    if scope ~= "major_only" then
        for prefab, def in pairs(MINI_BOSS_DEFS) do
            InstallStandardBossHook(env, prefab, def)
        end
        InstallDeciduousMonsterHook(env)
    end
end

return BossTrackerCore
