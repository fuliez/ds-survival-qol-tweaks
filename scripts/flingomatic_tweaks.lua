-- ============================================================================
-- 模块 9：雪球发射器体验优化（点击显示范围 + 不主动灭营地火坑且免疫溅射）
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特（顺带支持哈姆雷特摇头风扇 basefan 范围显示）。
--
-- 设计原则：
--   1. 点击显示范围：
--      - 拦截 ACTIONS.LOOKAT.fn（左键查看/检查，不干扰右键开关机、加燃料或锤拆），
--        在雪球发射器（firesuppressor）与哈姆雷特风扇（basefan）上切换常驻范围圈显示/隐藏。
--      - 直接复用原版内置 firefighter_placement 地面光圈（persists = false，零自定义贴图、
--        零存档残留、零每帧开销），并根据实际 firedetector.range 动态按比例缩放（基准 15 -> 1.55）。
--   2. 不灭营地火坑（主动瞄准屏蔽 + 溅射熄灭免疫）：
--      - 为全 DLC 营地火坑/篝火/壁炉/暗影灯（共 8 种）挂载运行时标签 "qol_fling_ignore_fire"
--        （不写存档），并将其加入 FireDetector.NOTAGS，由 C++ FindEntities 原生过滤，
--        彻底避免高优先级火坑阻塞低优先级的冒烟自燃（smolder）与枯萎植物（witherable）检测。
--      - 包装 firesuppressorprojectile 的 complexprojectile.onhitfn，在雪球溅射作用域内
--        拦截 Burnable:Extinguish，保护范围内营地火坑不被相邻救火雪球溅灭，
--        同时完整保留燃料耗尽、玩家手动扑灭、降雨/积水熄灭等一切原版机制。
-- ============================================================================

local FlingomaticTweaks = {}

-- 支持左键查看切换范围圈的机器白名单
local RANGE_PREFABS = {
    firesuppressor = {
        base_scale = 1.55,
        base_range = 15,
        mult_color = { 0.55, 0.88, 1.0, 0.78 },
        add_color = { 0.08, 0.25, 0.40, 0.0 },
    },
    basefan = {
        base_scale = 1.55,
        base_range = 15,
        mult_color = { 0.65, 0.96, 0.80, 0.75 },
        add_color = { 0.06, 0.24, 0.16, 0.0 },
    },
}

-- 受保护的营地火坑与可控光源白名单（不主动瞄准 + 免疫雪球溅射熄灭）
local PROTECTED_FIRE_PREFABS = {
    "firepit",          -- 石头火坑
    "coldfirepit",      -- 吸热火坑
    "campfire",         -- 篝火
    "coldfire",         -- 吸热营火
    "obsidianfirepit",  -- 黑曜石火坑（海难）
    "chiminea",         -- 火山壁炉（海难/哈姆雷特）
    "sea_chiminea",     -- 海上壁炉（海难/哈姆雷特）
    "nightlight",       -- 暗影灯（巨人国/海难/哈姆雷特）
}

local IGNORE_FIRE_TAG = "qol_fling_ignore_fire"

local function RemoveRangeIndicator(parent)
    if parent == nil then
        return
    end
    local fx = parent._qol_range_fx
    parent._qol_range_fx = nil
    if fx ~= nil and fx:IsValid() then
        fx:Remove()
    end
end

local function CreateRangeIndicator(GLOBAL, parent, spec)
    local fx = GLOBAL.CreateEntity()
    fx.entity:AddTransform()
    fx.entity:AddAnimState()

    fx:AddTag("FX")
    fx:AddTag("NOCLICK")
    fx:AddTag("DECOR")
    fx:AddTag("NOBLOCK")
    fx.persists = false

    fx.AnimState:SetBank("firefighter_placement")
    fx.AnimState:SetBuild("firefighter_placement")
    fx.AnimState:PlayAnimation("idle", true)
    fx.AnimState:SetOrientation(GLOBAL.ANIM_ORIENTATION.OnGround)
    fx.AnimState:SetLayer(GLOBAL.LAYER_BACKGROUND)
    fx.AnimState:SetSortOrder(3)
    if fx.AnimState.SetLightOverride ~= nil then
        fx.AnimState:SetLightOverride(1)
    end
    if fx.AnimState.SetMultColour ~= nil and spec.mult_color ~= nil then
        fx.AnimState:SetMultColour(spec.mult_color[1], spec.mult_color[2], spec.mult_color[3], spec.mult_color[4])
    end
    if fx.AnimState.SetAddColour ~= nil and spec.add_color ~= nil then
        fx.AnimState:SetAddColour(spec.add_color[1], spec.add_color[2], spec.add_color[3], spec.add_color[4])
    end

    local range = spec.base_range
    if parent.components ~= nil
        and parent.components.firedetector ~= nil
        and type(parent.components.firedetector.range) == "number"
        and parent.components.firedetector.range > 0
    then
        range = parent.components.firedetector.range
    elseif GLOBAL.TUNING ~= nil and type(GLOBAL.TUNING.FIRE_DETECTOR_RANGE) == "number" and GLOBAL.TUNING.FIRE_DETECTOR_RANGE > 0 then
        range = GLOBAL.TUNING.FIRE_DETECTOR_RANGE
    end

    local scale = spec.base_scale * (range / spec.base_range)
    fx.Transform:SetScale(scale, scale, scale)
    fx.entity:SetParent(parent.entity)
    fx.Transform:SetPosition(0, 0, 0)

    if not parent._qol_range_cleanup_bound then
        parent._qol_range_cleanup_bound = true
        parent:ListenForEvent("onremove", RemoveRangeIndicator)
    end

    parent._qol_range_fx = fx
    return fx
end

local function ToggleRangeIndicator(GLOBAL, parent)
    if parent == nil or not parent:IsValid() then
        return
    end
    local spec = RANGE_PREFABS[parent.prefab]
    if spec == nil then
        return
    end
    if parent._qol_range_fx ~= nil and parent._qol_range_fx:IsValid() then
        RemoveRangeIndicator(parent)
    else
        CreateRangeIndicator(GLOBAL, parent, spec)
    end
end

local function TableContains(list, val)
    if type(list) ~= "table" then
        return false
    end
    for i = 1, #list do
        if list[i] == val then
            return true
        end
    end
    return false
end

function FlingomaticTweaks.Init(env, opts)
    local GLOBAL = env.GLOBAL
    local ACTIONS = GLOBAL.ACTIONS
    local getmetatable = GLOBAL.getmetatable
    local pcall = GLOBAL.pcall
    local type = GLOBAL.type

    opts = opts or {}
    local enable_range = opts.enable_range ~= false
    local ignore_firepit = opts.ignore_firepit ~= false

    -- ------------------------------------------------------------------------
    -- 子功能 A：左键查看（LOOKAT）雪球发射器 / 哈姆雷特风扇切换常驻范围圈
    -- ------------------------------------------------------------------------
    if enable_range and ACTIONS ~= nil and ACTIONS.LOOKAT ~= nil then
        if not ACTIONS.LOOKAT._qol_fling_range_hooked and type(ACTIONS.LOOKAT.fn) == "function" then
            ACTIONS.LOOKAT._qol_fling_range_hooked = true
            local old_lookat_fn = ACTIONS.LOOKAT.fn
            ACTIONS.LOOKAT.fn = function(act)
                if act ~= nil then
                    local targ = act.target or act.invobject
                    if targ ~= nil and targ:IsValid() and RANGE_PREFABS[targ.prefab] ~= nil and not targ:HasTag("burnt") then
                        ToggleRangeIndicator(GLOBAL, targ)
                    end
                end
                return old_lookat_fn(act)
            end
        end
    end

    -- ------------------------------------------------------------------------
    -- 子功能 B：雪球发射器不主动瞄准营地火坑 + 免疫救火雪球溅射熄灭
    -- ------------------------------------------------------------------------
    if ignore_firepit then
        -- 1. 给全 DLC 营地火坑与可控光源挂载运行时过滤标签（不存盘）
        for _, prefab_name in ipairs(PROTECTED_FIRE_PREFABS) do
            env.AddPrefabPostInit(prefab_name, function(inst)
                if inst ~= nil and inst.AddTag ~= nil then
                    inst:AddTag(IGNORE_FIRE_TAG)
                end
            end)
        end

        -- 2. 将过滤标签注入 FireDetector.NOTAGS，由原生 FindEntities 直接排除
        env.AddComponentPostInit("firedetector", function(self)
            if type(self.NOTAGS) == "table" and not TableContains(self.NOTAGS, IGNORE_FIRE_TAG) then
                table.insert(self.NOTAGS, IGNORE_FIRE_TAG)
            end
        end)

        -- 3. 拦截雪球弹丸落地溅射作用域，防止相邻救火时把 4 格内的营地火坑顺带浇灭
        local splash_depth = 0

        local function WrapProjectileOnHit(fn)
            if type(fn) ~= "function" then
                return fn
            end
            return function(inst, attacker, target)
                splash_depth = splash_depth + 1
                local ok, err = pcall(fn, inst, attacker, target)
                splash_depth = splash_depth - 1
                if splash_depth < 0 then
                    splash_depth = 0
                end
                if not ok then
                    GLOBAL.error(err, 0)
                end
            end
        end

        env.AddPrefabPostInit("firesuppressorprojectile", function(inst)
            local cp = inst and inst.components and inst.components.complexprojectile or nil
            if cp == nil then
                return
            end
            if type(cp.onhitfn) == "function" then
                cp.onhitfn = WrapProjectileOnHit(cp.onhitfn)
            end
            if type(cp.SetOnHit) == "function" and not cp._qol_onhit_wrapped then
                cp._qol_onhit_wrapped = true
                local old_setonhit = cp.SetOnHit
                cp.SetOnHit = function(cmp, fn)
                    return old_setonhit(cmp, WrapProjectileOnHit(fn))
                end
            end
        end)

        env.AddComponentPostInit("burnable", function(self)
            local mt = getmetatable(self)
            if mt == nil or mt._qol_fling_splash_hooked or type(mt.Extinguish) ~= "function" then
                return
            end
            mt._qol_fling_splash_hooked = true

            local old_extinguish = mt.Extinguish
            mt.Extinguish = function(cmp, ...)
                if splash_depth > 0
                    and cmp ~= nil
                    and cmp.inst ~= nil
                    and cmp.inst:IsValid()
                    and cmp.inst:HasTag(IGNORE_FIRE_TAG)
                then
                    return
                end
                return old_extinguish(cmp, ...)
            end
        end)
    end
end

return FlingomaticTweaks
