-- ============================================================================
-- 模块 15：Boss 战斗血条控制器（BossHealthBar）
-- 复用共享 BossTrackerCore，零全图实体扫描（绝不调用 FindEntities），无 Boss 时 0.000ms 开销。
--
-- 核心机制：
--   1. 事件驱动即时响应：
--      - 玩家侧监听 onhitother / attacked / working / finishedwork，通过 ResolveBossEntity
--        自动将哈姆雷特大蛇身体段（pugalisk_body/tail/segment）与毒桦栗树地刺（deciduous_root）
--        映射至对应 Boss 主体，攻击瞬间零延迟弹出并锁定为主血条；
--      - Boss 侧监听 healthdelta（含随从/火药/燃烧/中毒扣血）与 newcombattarget（仇恨指向
--        玩家或玩家随从）。
--   2. 智能作战判定 + 滞回防闪烁：
--      - "smart" 模式：交火/仇恨锁定/或清醒 Boss 进入作战近距（大 Boss 26、小 Boss 22）即显示，
--        脱战退出距离放宽至 34~42，风筝拉扯绝不反复闪烁；路过安抚休眠的树精不误弹；
--      - "combat_only" 模式：仅在双方交火、附近受伤或 Boss 仇恨指向玩家阵营时显示。
--   3. 零空转调度：
--      - 仅在当前世界存在 >= 1 只追踪中 Boss 时运行 0.35s 轻量内存表遍历（通常 1~5 只）；
--      - 世界中所有 Boss 死亡或移除后立即 Cancel 定时器，回归 0.000ms。
-- ============================================================================

local BossHealthBar = {}

local POLL_INTERVAL = 0.35
local DIRECT_INTERACT_STICKY = 10.0
local DIRECT_PRIORITY_WINDOW = 6.0
local COMBAT_ENGAGE_STICKY = 9.0

local DIRECT_MAX_DIST_SQ = 42 * 42
local COMBAT_MAX_DIST_SQ = 38 * 38
local AGGRO_MAX_DIST_SQ = 36 * 36
local DAMAGE_HEAR_DIST_SQ = 36 * 36

local MAJOR_ENTER_DIST_SQ = 26 * 26
local MAJOR_EXIT_DIST_SQ = 34 * 34
local MINI_ENTER_DIST_SQ = 22 * 22
local MINI_EXIT_DIST_SQ = 30 * 30

local function GetNow()
    local fn = rawget(_G, "GetTime")
    return type(fn) == "function" and fn() or 0
end

local function GetActivePlayer()
    local fn = rawget(_G, "GetPlayer")
    local player = type(fn) == "function" and fn() or nil
    if player ~= nil and player:IsValid() then
        return player
    end
    return nil
end

local function IsBossAsleep(inst)
    if inst == nil or not inst:IsValid() then
        return false
    end
    if inst.components ~= nil and inst.components.sleeper ~= nil and inst.components.sleeper:IsAsleep() then
        return true
    end
    if inst.sg ~= nil and inst.sg.HasStateTag ~= nil and inst.sg:HasStateTag("sleeping") then
        return true
    end
    return false
end

local function IsTargetPlayerSide(target, player)
    if target == nil or player == nil or not target:IsValid() then
        return false
    end
    if target == player then
        return true
    end
    if target.components ~= nil and target.components.follower ~= nil then
        return target.components.follower.leader == player
    end
    return false
end

local function IsBossTargetingPlayerSide(inst, player)
    if inst == nil or player == nil or inst.components == nil or inst.components.combat == nil then
        return false
    end
    return IsTargetPlayerSide(inst.components.combat.target, player)
end

function BossHealthBar.Init(env, opts)
    local GLOBAL = env.GLOBAL
    opts = opts or {}

    local mode = opts.mode or "smart"
    if mode ~= "smart" and mode ~= "combat_only" then
        return
    end
    local scope = opts.scope or "all"

    local BossTrackerCore = GLOBAL.require("boss_tracker_core")
    local BossHealthBarWidget = GLOBAL.require("widgets/boss_health_bar")

    local hud_widget = nil
    local poll_task = nil
    local poll_owner = nil
    local engaged = {}      -- [inst] = { last_interact = t, last_engage = t, visible = bool }
    local hooked_bosses = {} -- [inst] = true（防同实体重复绑事件）

    local function StopPollTask()
        if poll_task ~= nil then
            poll_task:Cancel()
            poll_task = nil
        end
        poll_owner = nil
    end

    local function EvaluateAndRefresh()
        if hud_widget == nil or not hud_widget.inst:IsValid() then
            hud_widget = nil
            return
        end

        local player = GetActivePlayer()
        if player == nil then
            hud_widget:SetActiveBosses(nil, nil)
            return
        end

        local bosses = BossTrackerCore.GetActiveBosses(scope)
        if #bosses == 0 then
            hud_widget:SetActiveBosses(nil, nil)
            if BossTrackerCore.GetTrackedCount(scope) <= 0 then
                StopPollTask()
            end
            return
        end

        local now = GetNow()
        local candidates = {}
        local seen_visible = {}

        for _, entry in ipairs(bosses) do
            local inst = entry.inst
            local def = entry.def
            local dsq = player:GetDistanceSqToInst(inst)
            local rec = engaged[inst]
            local was_visible = (rec ~= nil and rec.visible == true)

            local is_direct = rec ~= nil
                and rec.last_interact ~= nil
                and (now - rec.last_interact) <= DIRECT_INTERACT_STICKY
                and dsq <= DIRECT_MAX_DIST_SQ

            local is_combat = rec ~= nil
                and rec.last_engage ~= nil
                and (now - rec.last_engage) <= COMBAT_ENGAGE_STICKY
                and dsq <= COMBAT_MAX_DIST_SQ

            local is_aggro = IsBossTargetingPlayerSide(inst, player) and dsq <= AGGRO_MAX_DIST_SQ

            local qualified = is_direct or is_combat or is_aggro
            if not qualified and mode == "smart" then
                local asleep = IsBossAsleep(inst)
                if not asleep then
                    if def.tier == "major" then
                        local lim = was_visible and MAJOR_EXIT_DIST_SQ or MAJOR_ENTER_DIST_SQ
                        if dsq <= lim then
                            qualified = true
                        end
                    else
                        local lim = was_visible and MINI_EXIT_DIST_SQ or MINI_ENTER_DIST_SQ
                        if dsq <= lim then
                            qualified = true
                        end
                    end
                end
            end

            if qualified then
                seen_visible[inst] = true
                if rec == nil then
                    rec = {}
                    engaged[inst] = rec
                end
                rec.visible = true

                local recent_direct = rec.last_interact ~= nil and (now - rec.last_interact) <= DIRECT_PRIORITY_WINDOW
                table.insert(candidates, {
                    inst = inst,
                    def = def,
                    dsq = dsq,
                    recent_direct = recent_direct,
                    last_interact = rec.last_interact or -1,
                    is_major = (def.tier == "major"),
                    is_aggro = is_aggro,
                })
            end
        end

        -- 清理不再处于显示状态的可见标记
        for inst, rec in pairs(engaged) do
            if not seen_visible[inst] then
                rec.visible = false
                if inst == nil or not inst:IsValid() then
                    engaged[inst] = nil
                end
            end
        end

        if #candidates == 0 then
            hud_widget:SetActiveBosses(nil, nil)
            return
        end

        -- 优先级排序：近期直接交手 > 核心大 Boss > 仇恨锁定玩家阵营 > 距离更近
        table.sort(candidates, function(a, b)
            if a.recent_direct ~= b.recent_direct then
                return a.recent_direct
            end
            if a.recent_direct and b.recent_direct and a.last_interact ~= b.last_interact then
                return a.last_interact > b.last_interact
            end
            if a.is_major ~= b.is_major then
                return a.is_major
            end
            if a.is_aggro ~= b.is_aggro then
                return a.is_aggro
            end
            if a.dsq ~= b.dsq then
                return a.dsq < b.dsq
            end
            return (a.inst.GUID or 0) < (b.inst.GUID or 0)
        end)

        hud_widget:SetActiveBosses(candidates[1], candidates[2])
    end

    local function EnsurePollTask()
        local player = GetActivePlayer()
        if player == nil then
            return
        end
        if poll_task ~= nil and poll_owner == player then
            return
        end
        StopPollTask()
        poll_owner = player
        poll_task = player:DoPeriodicTask(POLL_INTERVAL, EvaluateAndRefresh)
    end

    local function MarkEngaged(inst, def, is_direct)
        if inst == nil or not inst:IsValid() or not BossTrackerCore.MatchesScope(def, scope) then
            return
        end
        local now = GetNow()
        local rec = engaged[inst]
        if rec == nil then
            rec = {}
            engaged[inst] = rec
        end
        rec.last_engage = now
        if is_direct then
            rec.last_interact = now
        end
        EnsurePollTask()
        EvaluateAndRefresh()
    end

    local function BindBossCombatEvents(inst, def)
        if inst == nil or not inst:IsValid() or hooked_bosses[inst] then
            return
        end
        hooked_bosses[inst] = true

        inst:ListenForEvent("healthdelta", function(ent, data)
            if data == nil or data.newpercent == nil or data.oldpercent == nil then
                return
            end
            if data.newpercent >= data.oldpercent then
                return
            end
            local player = GetActivePlayer()
            if player ~= nil and player:GetDistanceSqToInst(ent) <= DAMAGE_HEAR_DIST_SQ then
                MarkEngaged(ent, def, false)
            end
        end)

        inst:ListenForEvent("newcombattarget", function(ent, data)
            local player = GetActivePlayer()
            if player == nil then
                return
            end
            local target = data ~= nil and data.target or nil
            if IsTargetPlayerSide(target, player) and player:GetDistanceSqToInst(ent) <= AGGRO_MAX_DIST_SQ then
                MarkEngaged(ent, def, false)
            end
        end)

        if def ~= nil and def.is_deciduous_monster then
            inst:ListenForEvent("worked", function(ent, data)
                local player = GetActivePlayer()
                if player ~= nil and player:GetDistanceSqToInst(ent) <= DAMAGE_HEAR_DIST_SQ then
                    MarkEngaged(ent, def, data ~= nil and data.worker == player)
                end
            end)
        end
    end

    -- 1. 订阅共享 BossTrackerCore 生命周期事件
    BossTrackerCore.AddLifecycleListener({
        on_add = function(inst, def)
            if not BossTrackerCore.MatchesScope(def, scope) then
                return
            end
            BindBossCombatEvents(inst, def)
            EnsurePollTask()
            EvaluateAndRefresh()
        end,
        on_remove = function(inst, def, reason)
            engaged[inst] = nil
            hooked_bosses[inst] = nil
            if not BossTrackerCore.MatchesScope(def, scope) then
                return
            end
            if reason == "death" and hud_widget ~= nil and hud_widget.inst:IsValid() then
                hud_widget:NotifyBossDefeated(inst)
            end
            EvaluateAndRefresh()
            if BossTrackerCore.GetTrackedCount(scope) <= 0 then
                StopPollTask()
            end
        end,
    })

    BossTrackerCore.EnsureTracking(env, scope)

    -- 2. 玩家侧交火/砍伐事件监听（大蛇身体段与毒桦栗树地刺自动映射回 Boss 主体）
    env.AddPlayerPostInit(function(player)
        if player == nil then
            return
        end

        player:ListenForEvent("onhitother", function(p, data)
            if data == nil or data.target == nil then
                return
            end
            local boss, def = BossTrackerCore.ResolveBossEntity(data.target)
            if boss ~= nil then
                MarkEngaged(boss, def, true)
            end
        end)

        player:ListenForEvent("attacked", function(p, data)
            if data == nil or data.attacker == nil then
                return
            end
            local boss, def = BossTrackerCore.ResolveBossEntity(data.attacker)
            if boss ~= nil then
                MarkEngaged(boss, def, true)
            end
        end)

        local function OnWorkEvent(p, data)
            if data == nil or data.target == nil then
                return
            end
            local boss, def = BossTrackerCore.ResolveBossEntity(data.target)
            if boss ~= nil and def ~= nil and def.is_deciduous_monster then
                MarkEngaged(boss, def, true)
            end
        end
        player:ListenForEvent("working", OnWorkEvent)
        player:ListenForEvent("finishedwork", OnWorkEvent)

        player:ListenForEvent("onremove", function()
            StopPollTask()
        end)

        -- 读档进世界后，若场上已有存活 Boss（例如读档时正在 Boss 旁），启动一次轻量检测
        player:DoTaskInTime(0.2, function()
            if BossTrackerCore.GetTrackedCount(scope) > 0 then
                EnsurePollTask()
                EvaluateAndRefresh()
            end
        end)
    end)

    -- 3. 挂载 HUD 血条至 controls.top_root（屏幕顶部居中，自动跟随 HUDScale 与全 DLC 适配）
    env.AddClassPostConstruct("widgets/controls", function(self)
        if self.top_root == nil then
            return
        end
        local widget = self.top_root:AddChild(BossHealthBarWidget())
        self._qol_boss_health_bar = widget
        hud_widget = widget

        if BossTrackerCore.GetTrackedCount(scope) > 0 then
            EnsurePollTask()
            EvaluateAndRefresh()
        end
    end)
end

return BossHealthBar
