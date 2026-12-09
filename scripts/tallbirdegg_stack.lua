-- ============================================================================
-- 模块 22：高脚鸟蛋叠放（上限对齐普通鸡蛋 40，叠放态防误孵吞蛋）
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特，日常 0.000ms 性能开销、零自定义存档键。
--
-- 设计原则：
--   1. 上限对齐普通鸡蛋（TUNING.STACK_SIZE_SMALLITEM，原版为 40）：
--      - 生高脚鸟蛋（tallbirdegg）：原版无 stackable 组件，补挂并设为 40（只升不降）；
--      - 煎高脚鸟蛋（tallbirdegg_cooked）：原版默认仅 20，对齐至 40（只升不降）；
--      - 已开裂的孵化高脚鸟蛋（tallbirdegg_cracked）：携带独立 3 天孵化与冷热濒死进度，
--        保持原版不可叠放。
--   2. 叠放态孵化安全保护（根除原版 OnHatchState("crack") 删整堆吞蛋缺陷）：
--      - 原版 tallbirdegg 靠近火堆 10 秒开裂时会生成 1 颗 tallbirdegg_cracked 并直接
--        inst:Remove()（海难/哈姆雷特水面分支亦同），若不加保护会瞬间销毁同堆其余 39 颗蛋；
--      - 当生高脚鸟蛋处于叠放态（stacksize >= 2）时，自动暂停 hatchable 周期检测并清零
--        未开裂进度，杜绝在营地火坑旁整理/死亡掉包或水面掉落时整组误孵与吞蛋；
--      - 一旦在地面拆分为单个蛋（stacksize == 1）且未被持有，立即恢复原版孵化逻辑。
--   3. 跨组件与读档顺序无关：
--      - 原型级保护 Hatchable:StartUpdating / OnUpdate / OnState（仅对标记的 tallbirdegg
--        叠放态生效），配合 stacksizechange 事件双向同步，无论读档时 Stackable:OnLoad 与
--        Hatchable:OnLoad 谁先执行均收敛至完全一致的安全状态。
-- ============================================================================

local TallbirdEggStack = {}

local DEFAULT_EGG_STACK_SIZE = 40

local function GetTargetEggMaxSize(GLOBAL)
    local TUNING = GLOBAL.rawget(GLOBAL, "TUNING")
    local target = TUNING and TUNING.STACK_SIZE_SMALLITEM or nil
    if GLOBAL.type(target) == "number" and target > 0 then
        return target
    end
    return DEFAULT_EGG_STACK_SIZE
end

local function RaiseStackMaxSize(inst, target)
    if inst == nil or inst.components == nil or inst.components.stackable == nil then
        return
    end
    local current = inst.components.stackable.maxsize or 0
    if current < target then
        inst.components.stackable.maxsize = target
    end
end

local function IsStackedTallbirdEgg(inst)
    if inst == nil or not inst._qol_stackable_tallbirdegg then
        return false
    end
    local stackable = inst.components and inst.components.stackable or nil
    return stackable ~= nil and stackable:StackSize() > 1
end

local function SyncHatchableForStack(inst)
    if inst == nil or not inst:IsValid() then
        return
    end
    local cmp = inst.components
    if cmp == nil or cmp.hatchable == nil or cmp.stackable == nil then
        return
    end

    local hatchable = cmp.hatchable
    if cmp.stackable:StackSize() > 1 then
        hatchable:StopUpdating()
        if hatchable.state == "unhatched" then
            hatchable.progress = 0
        end
        if inst.SoundEmitter ~= nil then
            inst.SoundEmitter:KillSound("uncomfy")
        end
    else
        local invitem = cmp.inventoryitem
        local is_held = (invitem ~= nil and invitem:IsHeld()) or inst:HasTag("INLIMBO")
        if not is_held and hatchable.state == "unhatched" then
            hatchable:StartUpdating()
        end
    end
end

function TallbirdEggStack.Init(env)
    local GLOBAL = env.GLOBAL
    local type = GLOBAL.type

    -- 1. 原型级保护 Hatchable：叠放态（>=2）生高脚鸟蛋暂停孵化检测，杜绝开裂销毁整堆
    local hatchable_hooked = false
    env.AddComponentPostInit("hatchable", function(self)
        if hatchable_hooked then
            return
        end
        local mt = GLOBAL.getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) ~= "table" then
            return
        end
        hatchable_hooked = true

        if type(cls.StartUpdating) == "function" then
            local old_start = cls.StartUpdating
            cls.StartUpdating = function(hself, ...)
                if IsStackedTallbirdEgg(hself.inst) then
                    hself:StopUpdating()
                    if hself.state == "unhatched" then
                        hself.progress = 0
                    end
                    return
                end
                return old_start(hself, ...)
            end
        end

        if type(cls.OnUpdate) == "function" then
            local old_update = cls.OnUpdate
            cls.OnUpdate = function(hself, dt, ...)
                if IsStackedTallbirdEgg(hself.inst) then
                    hself:StopUpdating()
                    if hself.state == "unhatched" then
                        hself.progress = 0
                    end
                    return
                end
                return old_update(hself, dt, ...)
            end
        end

        if type(cls.OnState) == "function" then
            local old_onstate = cls.OnState
            cls.OnState = function(hself, state, ...)
                if state == "crack" and IsStackedTallbirdEgg(hself.inst) then
                    hself:StopUpdating()
                    hself.progress = 0
                    return
                end
                return old_onstate(hself, state, ...)
            end
        end
    end)

    -- 2. 生高脚鸟蛋（tallbirdegg）：补挂 stackable（上限对齐普通鸡蛋 40）并绑定堆叠孵化同步
    env.AddPrefabPostInit("tallbirdegg", function(inst)
        if inst == nil or inst.components == nil then
            return
        end
        if inst.components.stackable == nil then
            inst:AddComponent("stackable")
        end
        RaiseStackMaxSize(inst, GetTargetEggMaxSize(GLOBAL))

        if not inst._qol_stackable_tallbirdegg then
            inst._qol_stackable_tallbirdegg = true
            inst:ListenForEvent("stacksizechange", function(egg)
                SyncHatchableForStack(egg)
            end)
        end
        SyncHatchableForStack(inst)
    end)

    -- 3. 煎高脚鸟蛋（tallbirdegg_cooked）：原版默认上限仅 20，对齐至普通煎鸡蛋 40（只升不降）
    env.AddPrefabPostInit("tallbirdegg_cooked", function(inst)
        if inst == nil or inst.components == nil or inst.components.stackable == nil then
            return
        end
        RaiseStackMaxSize(inst, GetTargetEggMaxSize(GLOBAL))
    end)
end

return TallbirdEggStack
