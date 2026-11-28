-- ============================================================================
-- 模块 5：远程打开切斯特（及海难鹈鹕 / 哈姆雷特鸟箱等跟随宠物箱）
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特，零额外帧率开销。
--
-- 设计原则：
--   1. 默认自动同步「附近取材制作 (nearby_crafting)」的 search_radius（默认 12 = 3 格地皮），
--      也可在配置中手动指定 1.5~5 格或关闭。
--   2. 精准作用于切斯特（含冰切/暗影切）、海难鹈鹕（含胖/火鹈鹕）与哈姆雷特鸟箱，
--      完全不影响普通木箱、冰箱、烹饪锅、船舱的原版交互距离。
--   3. 范围内点击直接原地转身打开/存入（无需跑近贴脸），范围外点击自动走到刚好进入范围即打开。
--   4. 同步放宽 ContainerWidget:OnUpdate 的自动关闭距离（额外 +1.5 单位防抖缓冲），
--      彻底杜绝刚点开就被切斯特微动或原版 3 单位阈值秒关的问题。
-- ============================================================================

local RemoteChester = {}

local CLOSE_HYSTERESIS = 1.5

local function IsChesterPet(ent)
    if ent == nil or not ent:IsValid() then
        return false
    end
    if ent.components == nil or ent.components.container == nil then
        return false
    end
    return ent.prefab == "chester"
        or ent.prefab == "packim"
        or ent.prefab == "ro_bin"
        or ent:HasTag("chester")
end

local function IsTargetAccessible(ent)
    if ent == nil or not ent:IsValid() then
        return false
    end
    if ent:HasTag("INLIMBO") or ent:HasTag("INTERIOR_LIMBO") then
        return false
    end
    if ent.components ~= nil and ent.components.health ~= nil and ent.components.health:IsDead() then
        return false
    end
    return true
end

function RemoteChester.Init(env, open_radius)
    local GLOBAL = env.GLOBAL
    local ACTIONS = GLOBAL.ACTIONS
    if type(open_radius) ~= "number" or open_radius <= 0 then
        return
    end

    local open_dist_sq = open_radius * open_radius
    local close_radius = open_radius + CLOSE_HYSTERESIS
    local close_dist_sq = close_radius * close_radius

    -- 1. 原型级 Hook LocoMotor:PushAction
    --    仅在玩家对切斯特/宠物箱执行 RUMMAGE（打开/关闭）或 STORE（直接放入物品）时放宽距离
    local locomotor_hooked = false
    env.AddComponentPostInit("locomotor", function(self)
        if locomotor_hooked then
            return
        end
        local mt = GLOBAL.getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) ~= "table" or type(cls.PushAction) ~= "function" then
            return
        end
        locomotor_hooked = true

        local old_push_action = cls.PushAction
        cls.PushAction = function(lm, bufferedaction, run, try_instant, ...)
            if bufferedaction ~= nil
                and lm.inst ~= nil
                and lm.inst:HasTag("player")
                and (bufferedaction.action == ACTIONS.RUMMAGE or bufferedaction.action == ACTIONS.STORE)
                and IsChesterPet(bufferedaction.target)
                and IsTargetAccessible(bufferedaction.target)
            then
                local target = bufferedaction.target
                local cur_dist = bufferedaction.distance or 0
                if cur_dist < open_radius then
                    bufferedaction.distance = open_radius
                end

                -- 若当前已在允许范围内：校验合法性后直接原地转身执行，无需多迈半步
                local dsq = lm.inst:GetDistanceSqToInst(target)
                if dsq ~= nil and dsq <= open_dist_sq then
                    lm.throttle = 1
                    local success, reason = bufferedaction:TestForStart()
                    if not success then
                        lm.inst:PushEvent("actionfailed", { action = bufferedaction, reason = reason })
                        return
                    end
                    lm:Stop()
                    lm:Clear()
                    if target.Transform ~= nil then
                        lm.inst:FacePoint(target.Transform:GetWorldPosition())
                    end
                    lm.inst:PushBufferedAction(bufferedaction)
                    return
                end
            end

            return old_push_action(lm, bufferedaction, run, try_instant, ...)
        end
    end)

    -- 2. Hook ContainerWidget:OnUpdate：同步放宽切斯特/宠物箱的自动关闭距离，防止打开后秒关
    env.AddClassPostConstruct("widgets/containerwidget", function(self)
        local old_onupdate = self.OnUpdate
        if type(old_onupdate) ~= "function" then
            return
        end

        self.OnUpdate = function(cw, dt, ...)
            if cw.isopen and cw.owner ~= nil and cw.container ~= nil and IsChesterPet(cw.container) then
                if not cw.owner:IsValid() or not IsTargetAccessible(cw.container) then
                    cw:Close()
                    return
                end
                local distsq = cw.owner:GetDistanceSqToInst(cw.container)
                if distsq == nil or distsq > close_dist_sq then
                    cw:Close()
                end
                return
            end

            return old_onupdate(cw, dt, ...)
        end
    end)
end

return RemoteChester
