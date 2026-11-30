-- ============================================================================
-- 模块 8：用锤子锤拆建筑/家具不亏损材料（100% 全额返还配方材料）
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特（含哈姆雷特室内家具与呼噜币建筑、跨水木桥）。
--
-- 设计原则：
--   1. 原型级 Hook Workable:WorkedBy（零实例闭包与每帧开销），与「砍树无树桩」
--      的 ACTIONS.CHOP 逻辑完全正交，任意加载顺序均 100% 兼容。
--   2. 严格限定仅在「玩家使用锤子拆除（worker == GetPlayer() 且 ACTIONS.HAMMER）」
--      执行期间，将 TUNING.HAMMER_LOOT_PERCENT 临时提升为 1.0，并用 pcall + 嵌套计数
--      无条件还原；Boss 破坏/爆炸摧毁及非锤拆掉落均保持原版规则。
--   3. 保留原版合理防刷机制：已烧毁建筑（burnt）继续走 TUNING.BURNT_HAMMER_LOOT_PERCENT；
--      帐篷/凉棚等带 finiteuses 耐久的建筑继续按剩余耐久比例返还。
-- ============================================================================

local HammerFullRefund = {}

function HammerFullRefund.Init(env)
    local GLOBAL = env.GLOBAL
    local ACTIONS = GLOBAL.ACTIONS
    local getmetatable = GLOBAL.getmetatable
    local pcall = GLOBAL.pcall
    local type = GLOBAL.type

    local active_depth = 0
    local saved_hammer_pct = nil

    env.AddComponentPostInit("workable", function(self)
        local mt = getmetatable(self)
        if mt == nil or mt._qol_hammer_refund_hooked or type(mt.WorkedBy) ~= "function" then
            return
        end
        mt._qol_hammer_refund_hooked = true

        local old_workedby = mt.WorkedBy
        mt.WorkedBy = function(cmp, worker, numworks)
            local player = GLOBAL.GetPlayer and GLOBAL.GetPlayer() or nil
            local tuning = GLOBAL.TUNING
            local is_player_hammer = (
                tuning ~= nil
                and player ~= nil
                and worker == player
                and cmp ~= nil
                and cmp.GetWorkAction ~= nil
                and cmp:GetWorkAction() == ACTIONS.HAMMER
            )

            if not is_player_hammer then
                return old_workedby(cmp, worker, numworks)
            end

            if active_depth == 0 then
                saved_hammer_pct = tuning.HAMMER_LOOT_PERCENT
            end
            active_depth = active_depth + 1
            tuning.HAMMER_LOOT_PERCENT = 1

            local ok, res = pcall(old_workedby, cmp, worker, numworks)

            active_depth = active_depth - 1
            if active_depth <= 0 then
                active_depth = 0
                tuning.HAMMER_LOOT_PERCENT = saved_hammer_pct
                saved_hammer_pct = nil
            end

            if not ok then
                GLOBAL.error(res, 0)
            end
            return res
        end
    end)
end

return HammerFullRefund
