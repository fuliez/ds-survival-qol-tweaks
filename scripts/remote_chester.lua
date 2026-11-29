-- ============================================================================
-- 模块 5：远程打开切斯特与储物容器（木箱 / 冰箱 / 龙鳞箱 / 树根箱 / 软木桶 / 水上箱 / 宠物箱等）
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特，零额外帧率开销。
--
-- 设计原则：
--   1. 默认自动同步「附近取材制作 (nearby_crafting)」的 search_radius（默认 12 = 3 格地皮），
--      也可在配置中手动指定 1.5~5 格或关闭。
--   2. 默认覆盖全部常规储物工具（木箱、冰箱、龙鳞箱、水上箱、软木桶、哈姆雷特树根箱、蜂蜜箱、
--      野外宝箱、第三方储物箱）与跟随宠物箱（切斯特/冰切/暗影切、海难鹈鹕、哈姆雷特鸟箱），
--      可选包含停泊船舱，亦可切回仅宠物箱模式。
--   3. 严格安全排除：烹饪锅、便携锅、熔炉、货架展柜、打包纸、传送台、未触发陷阱箱（scenariorunner）、
--      上锁/燃烧/烧毁箱，以及玩家身上穿戴的背包与正在驾驶的船只。
--   4. 范围内点击直接原地转身打开/存入（无需跑近贴脸），对已打开容器内的物品执行针线包/加燃料等
--      互动同样支持原地执行；范围外点击自动走到刚好进入范围即停步打开。
--   5. 海难/哈姆雷特下，当目标容器已在远程交互半径内时，允许隔岸交互近岸水上木箱/鹈鹕或船上开岸边箱。
--   6. 同步放宽 ContainerWidget:OnUpdate 的自动关闭距离（额外 +1.5 单位防抖缓冲）。
-- ============================================================================

local RemoteChester = {}

local CLOSE_HYSTERESIS = 1.5

local EXCLUDED_PREFABS = {
    roottrunk = true, -- 哈姆雷特隐藏共享主箱，玩家实际点击的是实体子箱 roottrunk_child
    teleportato_base = true,
    teleportato_sw_base = true,
    teleportato_hamlet_base = true,
}

local function IsChesterPet(ent)
    if ent == nil or not ent:IsValid() then
        return false
    end
    local prefab = ent.prefab
    return prefab == "chester"
        or prefab == "packim"
        or prefab == "ro_bin"
        or ent:HasTag("chester")
end

local function IsEligibleRemoteContainer(ent, player, scope)
    if ent == nil or ent == player or not ent:IsValid() then
        return false
    end
    if ent:HasTag("INLIMBO")
        or ent:HasTag("INTERIOR_LIMBO")
        or ent:HasTag("burnt")
        or ent:HasTag("bundle")
        or ent:HasTag("teleportato")
    then
        return false
    end

    local prefab = ent.prefab or ""
    if EXCLUDED_PREFABS[prefab] then
        return false
    end
    if string.sub(prefab, 1, 6) == "shelf_" or prefab == "shelf" then
        return false
    end

    local cmp = ent.components
    if cmp == nil or cmp.container == nil then
        return false
    end
    if cmp.health ~= nil and cmp.health:IsDead() then
        return false
    end
    if cmp.burnable ~= nil and cmp.burnable:IsBurning() then
        return false
    end
    if cmp.lock ~= nil and cmp.lock:IsLocked() then
        return false
    end
    -- 排除带有未触发彩蛋/陷阱脚本的野外箱子（触发一次后 scenariorunner 会自动移除并恢复远程可用）
    if cmp.scenariorunner ~= nil then
        return false
    end

    -- 排除被持有的物品型容器与穿戴装备
    if cmp.inventoryitem ~= nil and cmp.inventoryitem.owner ~= nil then
        return false
    end
    if cmp.equippable ~= nil and cmp.equippable:IsEquipped() then
        return false
    end
    local inv = player and player.components and player.components.inventory or nil
    if inv ~= nil and ent == inv.overflow then
        return false
    end

    local container = cmp.container
    -- 排除侧边背包、货架、烹饪锅/熔炉等加工台
    if container.side_widget or container.type == "pack" then
        return false
    end
    if container.isshelf or container.type == "cooker" then
        return false
    end
    if cmp.stewer ~= nil or cmp.melter ~= nil then
        return false
    end

    local is_boat = (container.type == "boat")
    if is_boat then
        -- 排除玩家当前正踩在脚下驾驶的船只（仅对停泊在旁边的船舱生效）
        local driver = player and player.components and player.components.driver or nil
        if driver ~= nil and driver.vehicle == ent then
            return false
        end
    elseif not container.canbeopened then
        return false
    end

    local numslots = (container.GetNumSlots and container:GetNumSlots()) or container.numslots or 0
    if is_boat then
        if numslots <= 0 then
            return false
        end
    else
        if numslots <= 1 then
            return false
        end
    end

    if IsChesterPet(ent) then
        return true
    end
    if scope == "pet_only" then
        return false
    end
    if is_boat then
        return scope == "with_boat"
    end

    -- 覆盖木箱、冰箱及全部标准储物箱（含第三方 Mod 储物箱/地窖/盐箱）
    if container.type == "chest" or ent:HasTag("chest") or ent:HasTag("fridge") then
        return true
    end

    return false
end

local function ExecuteActionInPlace(lm, bufferedaction, face_target)
    lm.throttle = 1
    local success, reason = bufferedaction:TestForStart()
    if not success then
        lm.inst:PushEvent("actionfailed", { action = bufferedaction, reason = reason })
        return
    end
    lm:Stop()
    lm:Clear()
    if face_target ~= nil and face_target.Transform ~= nil then
        lm.inst:FacePoint(face_target.Transform:GetWorldPosition())
    end
    lm.inst:PushBufferedAction(bufferedaction)
end

function RemoteChester.Init(env, open_radius, scope)
    local GLOBAL = env.GLOBAL
    local ACTIONS = GLOBAL.ACTIONS
    if type(open_radius) ~= "number" or open_radius <= 0 then
        return
    end

    if scope ~= "chest_and_pet" and scope ~= "with_boat" and scope ~= "pet_only" then
        scope = "chest_and_pet"
    end

    local open_dist_sq = open_radius * open_radius
    local close_radius = open_radius + CLOSE_HYSTERESIS
    local close_dist_sq = close_radius * close_radius

    -- 1. 原型级 Hook LocoMotor:PushAction
    --    a) 对符合范围的容器执行 RUMMAGE（打开/关闭）或 STORE（直接放入物品）时放宽距离并在范围内原地执行
    --    b) 对已打开远程容器内部的物品执行使用动作（如针线包缝补、加燃料等）时同样原地执行，无需跑近箱子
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
            if bufferedaction ~= nil and lm.inst ~= nil and lm.inst:HasTag("player") then
                local player = lm.inst
                local target = bufferedaction.target

                if (bufferedaction.action == ACTIONS.RUMMAGE or bufferedaction.action == ACTIONS.STORE)
                    and IsEligibleRemoteContainer(target, player, scope)
                then
                    local cur_dist = bufferedaction.distance or 0
                    if cur_dist < open_radius then
                        bufferedaction.distance = open_radius
                    end

                    local dsq = player:GetDistanceSqToInst(target)
                    if dsq ~= nil and dsq <= open_dist_sq then
                        ExecuteActionInPlace(lm, bufferedaction, target)
                        return
                    end
                elseif target ~= nil
                    and target.components ~= nil
                    and target.components.inventoryitem ~= nil
                    and target.components.inventoryitem.owner ~= nil
                then
                    -- 目标物品正存放在已打开的远程储物容器内（例如手持针线包右键修补箱内衣物）
                    local container_owner = target.components.inventoryitem.owner
                    local inv = player.components and player.components.inventory or nil
                    if inv ~= nil
                        and inv.opencontainers ~= nil
                        and inv.opencontainers[container_owner]
                        and IsEligibleRemoteContainer(container_owner, player, scope)
                    then
                        local dsq = player:GetDistanceSqToInst(container_owner)
                        if dsq ~= nil and dsq <= close_dist_sq then
                            ExecuteActionInPlace(lm, bufferedaction, container_owner)
                            return
                        end
                    end
                end
            end

            return old_push_action(lm, bufferedaction, run, try_instant, ...)
        end
    end)

    -- 2. 海难 / 哈姆雷特跨水陆边界适配（仅当目标容器已在远程打开半径内时，允许隔岸开水上木箱/鹈鹕或船上开岸边箱）
    local picker_hooked = false
    env.AddComponentPostInit("playeractionpicker", function(self)
        if picker_hooked then
            return
        end
        local mt = GLOBAL.getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) ~= "table" then
            return
        end
        picker_hooked = true

        -- 仅在具备水陆边界检测的 DLC（含 crosseswaterboundary 字段或 driver 组件）中包裹
        if ACTIONS.RUMMAGE == nil or ACTIONS.STORE == nil then
            return
        end

        local in_water_bridge_scope = false

        if type(cls.SortActionList) == "function" then
            local old_sort = cls.SortActionList
            cls.SortActionList = function(picker, actions, target, useitem, ...)
                local acts = old_sort(picker, actions, target, useitem, ...)
                if in_water_bridge_scope and type(acts) == "table" then
                    for _, act in GLOBAL.ipairs(acts) do
                        if act.action == ACTIONS.RUMMAGE or act.action == ACTIONS.STORE then
                            act.crosseswaterboundary = true
                        end
                    end
                end
                return acts
            end
        end

        local function WrapPickerMethod(orig_fn)
            if type(orig_fn) ~= "function" then
                return orig_fn
            end
            return function(picker, target_ent, position, ...)
                if target_ent ~= nil
                    and picker.inst ~= nil
                    and picker.inst.components ~= nil
                    and picker.inst.components.driver ~= nil
                    and IsEligibleRemoteContainer(target_ent, picker.inst, scope)
                then
                    local dsq = picker.inst:GetDistanceSqToInst(target_ent)
                    if dsq ~= nil and dsq <= open_dist_sq then
                        local prev_rummage = ACTIONS.RUMMAGE.crosseswaterboundary
                        local prev_store = ACTIONS.STORE.crosseswaterboundary
                        local prev_scope = in_water_bridge_scope

                        ACTIONS.RUMMAGE.crosseswaterboundary = true
                        ACTIONS.STORE.crosseswaterboundary = true
                        in_water_bridge_scope = true

                        local results = { GLOBAL.pcall(orig_fn, picker, target_ent, position, ...) }

                        ACTIONS.RUMMAGE.crosseswaterboundary = prev_rummage
                        ACTIONS.STORE.crosseswaterboundary = prev_store
                        in_water_bridge_scope = prev_scope

                        if not results[1] then
                            GLOBAL.error(results[2], 0)
                        end
                        return GLOBAL.unpack(results, 2)
                    end
                end
                return orig_fn(picker, target_ent, position, ...)
            end
        end

        cls.GetClickActions = WrapPickerMethod(cls.GetClickActions)
        cls.GetRightClickActions = WrapPickerMethod(cls.GetRightClickActions)
    end)

    -- 3. Hook ContainerWidget:OnUpdate：同步放宽符合条件储物容器与宠物箱的自动关闭距离，防止打开后秒关
    env.AddClassPostConstruct("widgets/containerwidget", function(self)
        local old_onupdate = self.OnUpdate
        if type(old_onupdate) ~= "function" then
            return
        end

        self.OnUpdate = function(cw, dt, ...)
            if cw.isopen and cw.owner ~= nil and cw.container ~= nil and IsEligibleRemoteContainer(cw.container, cw.owner, scope) then
                if not cw.owner:IsValid() then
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
