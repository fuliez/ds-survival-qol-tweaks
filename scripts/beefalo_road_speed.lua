-- ============================================================================
-- 模块 20：骑牛享受道路加速（全 DLC 加速路面与自制桥梁统一生效）
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特，与「跨水木桥与洞穴石桥」100% 正交协同。
--
-- 设计原则：
--   1. 在 LocoMotor 原型级 Hook GetFasterOnRoad（而非直接修改 beefalo.fasteronroad），
--      严格限定仅当骑手自身具备道路加速（self.fasteronroad == true）且正处于骑乘态
--      （rider:IsRiding()）时生效，确保野生未骑乘牛群与发情期牛群维持 100% 原版移速。
--   2. 原生复用全 DLC UpdateGroundSpeedMultiplier 的地形判定与优先级：
--      - 自动覆盖自然小路/猪王村卵石路（RoadManager）、人工卵石路（GROUND.ROAD）、
--        哈姆雷特石板路（GROUND.COBBLEROAD）以及自制跨水木桥/石桥；
--      - 完整保留蜘蛛网（oncreep）与海难积水（onflood）的原版减速优先级。
--   3. 支持在配置页选择原版道路 +30%（1.3x）或适度/轻度档位（1.2x / 1.15x）：
--      默认 1.3x 档位不额外包裹 UpdateGroundSpeedMultiplier；自定义档位通过 pcall
--      临时替换 fastmultiplier 并无条件还原；上下牛瞬间立即刷新地面倍率防 0.5s 滞后。
-- ============================================================================

local BeefaloRoadSpeed = {}

local function IsEligibleMountedRoadRider(lself)
    if lself == nil or not lself.fasteronroad then
        return false
    end
    local inst = lself.inst
    if inst == nil then
        return false
    end
    local rider = inst.components and inst.components.rider or nil
    return rider ~= nil and rider:IsRiding() and rider:GetMount() ~= nil
end

function BeefaloRoadSpeed.Init(env, road_mult)
    if type(road_mult) ~= "number" or road_mult <= 1.0 then
        return
    end

    local GLOBAL = env.GLOBAL
    local getmetatable = GLOBAL.getmetatable
    local pcall = GLOBAL.pcall
    local type = GLOBAL.type

    -- 默认 1.3x 与原版 LocoMotor.fastmultiplier 一致，无需额外包裹 UpdateGroundSpeedMultiplier
    local use_custom_mult = (math.abs(road_mult - 1.3) > 0.001)

    env.AddComponentPostInit("locomotor", function(self)
        local mt = getmetatable(self)
        local proto = (mt ~= nil and type(mt.__index) == "table") and mt.__index or mt
        if type(proto) ~= "table" or proto._qol_beefalo_road_speed_hooked then
            return
        end
        proto._qol_beefalo_road_speed_hooked = true

        if type(proto.GetFasterOnRoad) == "function" then
            local old_get_faster_on_road = proto.GetFasterOnRoad
            proto.GetFasterOnRoad = function(lself, ...)
                if IsEligibleMountedRoadRider(lself) then
                    return true
                end
                return old_get_faster_on_road(lself, ...)
            end
        end

        if use_custom_mult and type(proto.UpdateGroundSpeedMultiplier) == "function" then
            local old_update_ground_speed = proto.UpdateGroundSpeedMultiplier
            proto.UpdateGroundSpeedMultiplier = function(lself, ...)
                if IsEligibleMountedRoadRider(lself) then
                    local saved_fast = lself.fastmultiplier
                    lself.fastmultiplier = road_mult
                    local ok, res = pcall(old_update_ground_speed, lself, ...)
                    lself.fastmultiplier = saved_fast
                    if not ok then
                        GLOBAL.error(res, 0)
                    end
                    return res
                end
                return old_update_ground_speed(lself, ...)
            end
        end
    end)

    -- 上下牛瞬间立即刷新一次地面移速倍率，消除最多 0.5s 的 creep_check_timeout 生效延迟
    env.AddPlayerPostInit(function(player)
        if player == nil then
            return
        end
        local function RefreshGroundSpeed(inst)
            if inst ~= nil and inst:IsValid() and GLOBAL.GetWorld ~= nil and GLOBAL.GetWorld() ~= nil then
                local loco = inst.components and inst.components.locomotor or nil
                if loco ~= nil and loco.enablegroundspeedmultiplier and type(loco.UpdateGroundSpeedMultiplier) == "function" then
                    loco:UpdateGroundSpeedMultiplier()
                end
            end
        end
        player:ListenForEvent("mounted", RefreshGroundSpeed)
        player:ListenForEvent("dismounted", RefreshGroundSpeed)
    end)
end

return BeefaloRoadSpeed
