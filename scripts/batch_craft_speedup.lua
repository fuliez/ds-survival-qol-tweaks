-- ============================================================================
-- 模块 10：批量制作同种物品 & 火上连烤同种食物渐进加速 + 长按连做优化
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特（含船上制作/烤食 SGwilsonboating 及工坊 Craft Ingredient）。
--
-- 设计原则：
--   1. 渐进加速曲线（制作与火上烤食共用同一套逻辑）：
--      - 制作同一种非建筑类配方，或在火源（火坑/篝火/黑曜石火坑/壁炉/海上壁炉/熔岩池/唤星灯等
--        带 cooker 组件的火源）上烹饪同一种食材时，第 1 个保持原版 1.0x 速度（timeout = 1.0s）；
--      - 在连击时间窗（2.5s）内继续制作同配方或烤同种食材时，后续动画与耗时逐级加速：
--        第 2 个 2x → 第 3 个 3x → 第 4 个及以后 4x（可配置最高倍率 2x / 3x / 4x / 5x）。
--      - 同步设置 AnimState:SetDeltaTimeMultiplier(mult) 并在状态退出（onexit）无条件还原 1，
--        视觉上角色动作干净利落地提速，零每帧轮询开销。
--   2. 安全边界：
--      - 制作侧仅对通过 dolongaction 制作的非建筑（recipe.placer == nil）配方生效，
--        自动排除消耗生命值/生命上限的特殊配方；
--      - 烤食侧严格限定 target 具备 cooker 组件且 invobject 具备 cookable 组件，
--        绝不干扰烹饪锅（stewer）开锅或哈姆雷特熔炉（melter）冶炼；
--      - 仅在真正产出物品（builditem 事件 / Cooker:CookItem 返回成品）时推进连击计数；
--      - 切换不同配方/食材、跨行为切换（制作↔烤食）或停顿超时均自动重置回原速。
--   3. 连续交互顺滑度优化：
--      - 制作栏（RecipePopup / CraftSlot）：首次直接按住 >= 0.32s 即自动连续制作，
--        短按仍为单次制作，材料耗尽立即静默停手并主动复位按钮防卡键；
--      - 火上连烤：持续按住烤食时，在动作完成瞬间清零 PlayerController 的
--        ACTION_REPEAT_COOLDOWN（原版 0.2s），消除高速连烤时每烤一个之间的随机顿挫。
-- ============================================================================

local BatchCraftSpeedup = {}

local STREAK_WINDOW = 2.5    -- 两次同配方制作/同食材烹饪之间的连击保留窗口（秒）
local HOLD_TRIGGER_DELAY = 0.32 -- 直接按住触发连续制作的阈值（秒）
local MIN_FAST_TIMEOUT = 0.16   -- 最短动作超时（确保 > 4*FRAMES，避免 busy 标签时序冲突）

local function ResetStreak(inst)
    if inst == nil then
        return
    end
    inst._qol_batch_last_key = nil
    inst._qol_batch_last_time = nil
    inst._qol_batch_streak = 0
    inst._qol_batch_in_streak = false
end

local function AdvanceStreak(GLOBAL, inst, key)
    if inst == nil or GLOBAL.type(key) ~= "string" then
        ResetStreak(inst)
        return
    end
    local now = GLOBAL.GetTime and GLOBAL.GetTime() or 0
    if inst._qol_batch_last_key == key and inst._qol_batch_in_streak then
        inst._qol_batch_streak = (inst._qol_batch_streak or 1) + 1
    else
        inst._qol_batch_streak = 1
    end
    inst._qol_batch_last_key = key
    inst._qol_batch_last_time = now
    inst._qol_batch_in_streak = false
end

local function IsFireCookAction(GLOBAL, ba)
    if ba == nil or ba.action ~= GLOBAL.ACTIONS.COOK then
        return false
    end
    local target = ba.target
    if target == nil or not target:IsValid() then
        return false
    end
    if target.components == nil or target.components.cooker == nil then
        return false
    end
    local item = ba.invobject
    if item == nil or not item:IsValid() then
        return false
    end
    if item.components == nil or item.components.cookable == nil then
        return false
    end
    return GLOBAL.type(item.prefab) == "string"
end

local function HasHealthCost(GLOBAL, recipe)
    if recipe == nil or type(recipe.character_ingredients) ~= "table" then
        return false
    end
    local char_ing = GLOBAL.rawget(GLOBAL, "CHARACTER_INGREDIENT")
    if char_ing == nil then
        return false
    end
    for _, ing in ipairs(recipe.character_ingredients) do
        if ing ~= nil and (ing.type == char_ing.HEALTH or ing.type == char_ing.MAX_HEALTH) then
            return true
        end
    end
    return false
end

local function IsBatchEligibleRecipe(GLOBAL, recipe)
    if recipe == nil or type(recipe.name) ~= "string" then
        return false
    end
    if recipe.subcategory then
        return false
    end
    if recipe.placer ~= nil then
        return false
    end
    if HasHealthCost(GLOBAL, recipe) then
        return false
    end
    return true
end

local function IsAlreadyBuildingRecipe(GLOBAL, owner, recname)
    if owner == nil or not owner:IsValid() then
        return false
    end
    local ba = owner.GetBufferedAction and owner:GetBufferedAction() or nil
    if ba ~= nil and ba.action == GLOBAL.ACTIONS.BUILD and ba.recipe == recname then
        return true
    end
    return false
end

local function CanContinueCraft(GLOBAL, owner, recipe)
    if owner == nil or not owner:IsValid() or recipe == nil then
        return false
    end
    local builder = owner.components and owner.components.builder or nil
    if builder == nil then
        return false
    end
    if not builder:CanBuild(recipe.name) then
        return false
    end
    if builder:KnowsRecipe(recipe.name) or recipe.nounlock then
        return true
    end
    local can_proto = GLOBAL.rawget(GLOBAL, "CanPrototypeRecipe")
    if type(can_proto) == "function" and builder.accessible_tech_trees ~= nil then
        return can_proto(recipe.level, builder.accessible_tech_trees) and true or false
    end
    return false
end

function BatchCraftSpeedup.Init(env, max_speed)
    local GLOBAL = env.GLOBAL
    local ACTIONS = GLOBAL.ACTIONS
    local getmetatable = GLOBAL.getmetatable
    local type = GLOBAL.type

    local cap_speed = tonumber(max_speed) or 4
    if cap_speed < 2 then
        cap_speed = 2
    elseif cap_speed > 5 then
        cap_speed = 5
    end

    -- ------------------------------------------------------------------------
    -- 1. 监听玩家 builditem 事件，精准统计连续同配方制作计数（只在真正产出物品时推进）
    -- ------------------------------------------------------------------------
    env.AddPlayerPostInit(function(player)
        if player == nil or player._qol_batch_craft_bound then
            return
        end
        player._qol_batch_craft_bound = true

        player:ListenForEvent("builditem", function(inst, data)
            local recipe = data and data.recipe or nil
            if not IsBatchEligibleRecipe(GLOBAL, recipe) then
                ResetStreak(inst)
                return
            end
            AdvanceStreak(GLOBAL, inst, "build:" .. recipe.name)
        end)
    end)

    -- ------------------------------------------------------------------------
    -- 1b. 原型级 Hook Cooker:CookItem，精准统计火上连续烹饪同种食材计数
    --     （仅在火源实际产出烤熟成品时推进，天然排除烹饪锅 stewer 与熔炉 melter）
    -- ------------------------------------------------------------------------
    if env.AddComponentPostInit ~= nil then
        env.AddComponentPostInit("cooker", function(self)
            local mt = getmetatable(self)
            if mt == nil or mt._qol_batch_cook_hooked or type(mt.CookItem) ~= "function" then
                return
            end
            mt._qol_batch_cook_hooked = true

            local old_cookitem = mt.CookItem
            mt.CookItem = function(cooker_self, item, chef, ...)
                local item_prefab = (item ~= nil and item.components ~= nil and item.components.cookable ~= nil)
                    and item.prefab or nil
                local newitem = old_cookitem(cooker_self, item, chef, ...)
                if newitem ~= nil and chef ~= nil and type(item_prefab) == "string" then
                    local get_player = GLOBAL.rawget(GLOBAL, "GetPlayer")
                    local player = type(get_player) == "function" and get_player() or nil
                    if chef == player then
                        AdvanceStreak(GLOBAL, chef, "cook:" .. item_prefab)
                    end
                end
                return newitem
            end
        end)
    end

    -- ------------------------------------------------------------------------
    -- 2. 包装 SGwilson 与 SGwilsonboating 的 dolongaction 状态（统一加速制作与火上烤食）
    -- ------------------------------------------------------------------------
    local function HookStateGraph(sg)
        if sg == nil or sg.states == nil then
            return
        end
        local state = sg.states["dolongaction"]
        if state == nil or state._qol_batch_craft_hooked then
            return
        end
        state._qol_batch_craft_hooked = true

        local old_onenter = state.onenter
        local old_ontimeout = state.ontimeout
        local old_onexit = state.onexit

        state.onenter = function(inst, timeout)
            local mult = 1
            local batch_key = nil
            local is_cook = false
            local ba = inst ~= nil and inst.GetBufferedAction and inst:GetBufferedAction() or nil

            if ba ~= nil and ba.action == ACTIONS.BUILD and type(ba.recipe) == "string" then
                local get_recipe = GLOBAL.rawget(GLOBAL, "GetRecipe")
                local recipe = type(get_recipe) == "function" and get_recipe(ba.recipe) or nil
                if IsBatchEligibleRecipe(GLOBAL, recipe) then
                    batch_key = "build:" .. ba.recipe
                end
            elseif IsFireCookAction(GLOBAL, ba) then
                batch_key = "cook:" .. ba.invobject.prefab
                is_cook = true
            end

            if batch_key ~= nil then
                local now = GLOBAL.GetTime and GLOBAL.GetTime() or 0
                if inst._qol_batch_last_key == batch_key
                    and inst._qol_batch_last_time ~= nil
                    and (now - inst._qol_batch_last_time) <= STREAK_WINDOW
                then
                    inst._qol_batch_in_streak = true
                    local streak = inst._qol_batch_streak or 1
                    mult = math.min(cap_speed, streak + 1)
                else
                    inst._qol_batch_in_streak = false
                    inst._qol_batch_streak = 0
                    mult = 1
                end
            elseif inst ~= nil then
                inst._qol_batch_in_streak = false
            end

            if old_onenter ~= nil then
                old_onenter(inst, timeout)
            end

            if inst ~= nil and inst.sg ~= nil and inst.sg.statemem ~= nil then
                inst.sg.statemem._qol_batch_key = batch_key
                inst.sg.statemem._qol_batch_is_cook = is_cook
                inst.sg.statemem._qol_craft_mult = mult
                inst.sg.statemem._qol_anim_speed_changed = false

                if mult > 1 then
                    local base_timeout = (type(timeout) == "number" and timeout > 0) and timeout or 1
                    local fast_timeout = math.max(MIN_FAST_TIMEOUT, base_timeout / mult)
                    inst.sg:SetTimeout(fast_timeout)

                    if inst.AnimState ~= nil and inst.AnimState.SetDeltaTimeMultiplier ~= nil then
                        inst.AnimState:SetDeltaTimeMultiplier(mult)
                        inst.sg.statemem._qol_anim_speed_changed = true
                    end
                end
            end
        end

        state.ontimeout = function(inst)
            local is_cook = false
            if inst ~= nil and inst.sg ~= nil and inst.sg.statemem ~= nil then
                is_cook = inst.sg.statemem._qol_batch_is_cook and true or false
                local mult = inst.sg.statemem._qol_craft_mult or 1
                if mult > 1 and inst.sg:HasStateTag("busy") then
                    inst.sg:RemoveStateTag("busy")
                end
            end
            if old_ontimeout ~= nil then
                old_ontimeout(inst)
            end
            -- 持续按住烤食时，完成瞬间清零原版 0.2s 重复冷却，确保高速连烤丝滑无随机顿挫
            if is_cook and inst ~= nil and inst:IsValid() then
                local pc = inst.components and inst.components.playercontroller or nil
                if pc ~= nil and pc.actionholding and pc.lastheldaction ~= nil then
                    local held = pc.lastheldaction
                    if held.action == ACTIONS.COOK
                        and held.target ~= nil
                        and held.target:IsValid()
                        and held.target.components ~= nil
                        and held.target.components.cooker ~= nil
                        and held.invobject ~= nil
                        and held.invobject:IsValid()
                    then
                        pc.heldactioncooldown = 0
                    end
                end
            end
        end

        state.onexit = function(inst)
            if inst ~= nil
                and inst.sg ~= nil
                and inst.sg.statemem ~= nil
                and inst.sg.statemem._qol_anim_speed_changed
                and inst.AnimState ~= nil
                and inst.AnimState.SetDeltaTimeMultiplier ~= nil
            then
                inst.AnimState:SetDeltaTimeMultiplier(1)
                inst.sg.statemem._qol_anim_speed_changed = false
            end
            if old_onexit ~= nil then
                old_onexit(inst)
            end
        end
    end

    if env.AddStategraphPostInit ~= nil then
        env.AddStategraphPostInit("wilson", HookStateGraph)
        env.AddStategraphPostInit("wilsonboating", HookStateGraph)
    end

    -- ------------------------------------------------------------------------
    -- 3. 直接长按连做优化：RecipePopup 按钮与 CraftSlot 图标（免双击再按住）
    -- ------------------------------------------------------------------------
    local function TryHoldCraftStep(widget, owner, recipe, is_down, release_btn)
        if not is_down or owner == nil or recipe == nil then
            return
        end
        if not IsBatchEligibleRecipe(GLOBAL, recipe) then
            return
        end

        local can_craft = CanContinueCraft(GLOBAL, owner, recipe)
        local now = GLOBAL.GetTime and GLOBAL.GetTime() or 0
        if not widget.recipe_held then
            if widget._qol_down_time == nil or (now - widget._qol_down_time) < HOLD_TRIGGER_DELAY then
                return
            end
            if not can_craft then
                return
            end
            widget.recipe_held = true
        end

        if not can_craft then
            -- 材料耗尽时主动复位按住状态，防止按钮因 Disable() 拦截抬起事件而卡在按下态
            widget.recipe_held = false
            widget._qol_down_time = nil
            if release_btn ~= nil then
                release_btn.down = false
                if release_btn.o_pos ~= nil and release_btn.SetPosition ~= nil then
                    release_btn:SetPosition(release_btn.o_pos)
                end
                if release_btn.StopUpdating ~= nil then
                    release_btn:StopUpdating()
                end
            else
                widget.down = false
                if widget.StopUpdating ~= nil then
                    widget:StopUpdating()
                end
            end
            return
        end

        if IsAlreadyBuildingRecipe(GLOBAL, owner, recipe.name) then
            return
        end

        local do_click = GLOBAL.rawget(GLOBAL, "DoRecipeClick")
        if type(do_click) == "function" then
            do_click(owner, recipe)
        end
    end

    env.AddClassPostConstruct("widgets/recipepopup", function(self)
        if self == nil or self.button == nil or self._qol_hold_hooked then
            return
        end
        self._qol_hold_hooked = true

        local btn = self.button
        local old_ondown = btn.ondown
        local old_onclick = btn.onclick
        local old_losefocus = btn.OnLoseFocus

        btn:SetOnDown(function()
            self._qol_down_time = GLOBAL.GetTime and GLOBAL.GetTime() or 0
            if old_ondown ~= nil then
                old_ondown()
            end
        end)

        btn:SetWhileDown(function()
            TryHoldCraftStep(self, self.owner, self.recipe, btn.down, btn)
        end)

        btn:SetOnClick(function()
            self._qol_down_time = nil
            if old_onclick ~= nil then
                old_onclick()
            end
        end)

        if type(old_losefocus) == "function" then
            btn.OnLoseFocus = function(b, ...)
                self._qol_down_time = nil
                self.recipe_held = false
                return old_losefocus(b, ...)
            end
        end
    end)

    env.AddClassPostConstruct("widgets/craftslot", function(self)
        if self == nil or self._qol_hold_hooked then
            return
        end
        self._qol_hold_hooked = true

        local old_ondown = self.OnDown
        local old_onclick = self.OnClick
        local old_onupdate = self.OnUpdate
        local old_losefocus = self.OnLoseFocus

        self.OnDown = function(slot, ...)
            slot._qol_down_time = GLOBAL.GetTime and GLOBAL.GetTime() or 0
            if type(old_ondown) == "function" then
                return old_ondown(slot, ...)
            end
        end

        self.OnUpdate = function(slot, dt)
            if slot.down and slot.recipe ~= nil and not slot.recipe.subcategory then
                if not (slot.recipepopup ~= nil and slot.recipepopup.focus) then
                    TryHoldCraftStep(slot, slot.owner, slot.recipe, slot.down)
                end
                return
            end
            if type(old_onupdate) == "function" then
                return old_onupdate(slot, dt)
            end
        end

        self.OnClick = function(slot, ...)
            slot._qol_down_time = nil
            if type(old_onclick) == "function" then
                return old_onclick(slot, ...)
            end
        end

        if type(old_losefocus) == "function" then
            self.OnLoseFocus = function(slot, ...)
                slot._qol_down_time = nil
                slot.recipe_held = false
                if slot.StopUpdating ~= nil then
                    slot:StopUpdating()
                end
                return old_losefocus(slot, ...)
            end
        end
    end)
end

return BatchCraftSpeedup
