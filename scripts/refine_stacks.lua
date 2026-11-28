-- ============================================================================
-- 模块 1：精炼类物品堆叠上限对齐原材料
-- 原则：
--   1. 若精炼产物原版堆叠上限 < 原材料堆叠上限，则调高至与原材料一致。
--   2. 只升不降：若其他 Mod 已将上限调得更高，保留更高值，绝不覆盖降级。
--   3. 存档安全：停用 Mod 后旧存档已有大堆叠物品不会丢失。
-- ============================================================================

local RefineStacks = {}

-- 标准精炼栏（RECIPETABS.REFINE）中上限低于原材料的物品
local STANDARD_TARGETS = {
    rope = "STACK_SIZE_SMALLITEM",               -- 3x 割草(40) -> 原版 20 -> 40
    boards = "STACK_SIZE_MEDITEM",               -- 4x 木头(20) -> 原版 10 -> 20
    cutstone = "STACK_SIZE_SMALLITEM",           -- 3x 石头(40) -> 原版 10 -> 40
    fabric = "STACK_SIZE_SMALLITEM",             -- 3x 竹子(40) -> 原版 20 -> 40 (SW/Hamlet)
    limestone = "STACK_SIZE_SMALLITEM",          -- 3x 珊瑚(40) -> 原版 10 -> 40 (SW/Hamlet)
    messagebottleempty = "STACK_SIZE_SMALLITEM", -- 3x 沙子(40) -> 原版 20 -> 40 (SW/Hamlet)
    venomgland = "STACK_SIZE_SMALLITEM",         -- 3x 毒蛙腿(40) -> 原版 20 -> 40 (Hamlet)
}

-- 扩展精炼项：海难金币精炼的金块 + 哈姆雷特熔炉精炼的合金
local EXTENDED_TARGETS = {
    goldnugget = "STACK_SIZE_SMALLITEM",         -- 3x 金币(40) -> 原版 20 -> 40
    alloy = "STACK_SIZE_SMALLITEM",              -- 4x 铁矿(40) -> 原版 20 -> 40 (Hamlet 熔炉)
}

local function ApplyStackLimit(env, prefab, tuning_key)
    local GLOBAL = env.GLOBAL
    env.AddPrefabPostInit(prefab, function(inst)
        if inst == nil or inst.components == nil or inst.components.stackable == nil then
            return
        end
        local TUNING = GLOBAL.TUNING
        local target = TUNING and TUNING[tuning_key] or nil
        if type(target) ~= "number" then
            return
        end
        local current = inst.components.stackable.maxsize or 0
        if current < target then
            inst.components.stackable.maxsize = target
        end
    end)
end

function RefineStacks.Init(env, mode)
    for prefab, tuning_key in pairs(STANDARD_TARGETS) do
        ApplyStackLimit(env, prefab, tuning_key)
    end

    if mode == "all" then
        for prefab, tuning_key in pairs(EXTENDED_TARGETS) do
            ApplyStackLimit(env, prefab, tuning_key)
        end
    end
end

return RefineStacks
