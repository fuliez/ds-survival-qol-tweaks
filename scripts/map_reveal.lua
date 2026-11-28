-- ============================================================================
-- 模块 3：地图迷雾开启范围匹配最远视距
-- 原理：
--   直接调用游戏 C++ 引擎原生接口 MiniMap:SetRevealRadiusMultiplier(mult)，
--   零每帧 Lua 计算开销。
--   - 海难 / 哈姆雷特：通过原型级 Hook farseer:ReCalculateBonus 将倍率平滑叠加，
--     完整保留船只视野加成、海盗帽加成与飓风视野惩罚，且不向存档写入脏数据。
--   - 本体 / 巨人国：在角色进入世界/读档首帧安全应用倍率。
-- ============================================================================

local MapReveal = {}

local function SafeApplyRevealMultiplier(GLOBAL, mult)
    if type(mult) ~= "number" or mult <= 0 then
        return false
    end
    local world = GLOBAL.GetWorld and GLOBAL.GetWorld() or nil
    if world == nil or world.minimap == nil or world.minimap.MiniMap == nil then
        return false
    end
    local minimap = world.minimap.MiniMap
    if type(minimap.SetRevealRadiusMultiplier) ~= "function" then
        return false
    end
    local ok = GLOBAL.pcall(function()
        minimap:SetRevealRadiusMultiplier(mult)
    end)
    return ok
end

function MapReveal.Init(env, mult)
    local GLOBAL = env.GLOBAL
    if type(mult) ~= "number" or mult == 1.0 or mult <= 0 then
        return
    end

    -- 1. 兼容海难 / 哈姆雷特的 farseer 组件（不修改 adders/multipliers 表，存档零污染）
    local farseer_hooked = false
    env.AddComponentPostInit("farseer", function(self)
        if farseer_hooked then
            return
        end
        local mt = GLOBAL.getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) ~= "table" or type(cls.ReCalculateBonus) ~= "function" then
            return
        end
        farseer_hooked = true

        local old_recalc = cls.ReCalculateBonus
        cls.ReCalculateBonus = function(fs, ...)
            local ret = old_recalc(fs, ...)
            local base_total = fs.totalbonus or 1
            local final_total = base_total * mult
            fs.totalbonus = final_total
            SafeApplyRevealMultiplier(GLOBAL, final_total)
            return ret
        end
    end)

    -- 2. 进入世界 / 读档 / 切换洞穴时立即应用（覆盖本体 / 巨人国无 farseer 及海难/哈姆雷特初始帧）
    env.AddPlayerPostInit(function(player)
        if player == nil then
            return
        end
        player:DoTaskInTime(0, function(inst)
            if inst == nil or not inst:IsValid() then
                return
            end
            if inst.components ~= nil and inst.components.farseer ~= nil then
                inst.components.farseer:ReCalculateBonus()
            else
                SafeApplyRevealMultiplier(GLOBAL, mult)
            end
        end)
    end)
end

return MapReveal
