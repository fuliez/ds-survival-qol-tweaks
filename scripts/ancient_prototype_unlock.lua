-- ============================================================================
-- 模块 16：远古科技（及可选海难黑曜石科技）原型蓝图解锁
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特（API Version 6，支持跨 DLC 穿梭）。
--
-- 设计原则：
--   1. 全表同步清除 nounlock：同时遍历 Recipes / Common_Recipes / Vanilla_Recipes /
--      RoG_Recipes / Shipwrecked_Recipes / Porkland_Recipes 与 GetAllRecipes()，
--      使远古（及可选黑曜石）配方支持原版「首次在制作台旁制作即解锁原型」机制，
--      解锁后自动写入原版 builder.recipes 存档（停用 Mod 零坏档风险）。
--   2. 哈姆雷特 (DLC0003) 制作台放行适配：保留 RECIPETABS.ANCIENT / OBSIDIAN 的
--      crafting_station = true 属性以复用底部「制作台聚合栏」防 UI 溢出，仅在原型级
--      Hook Builder:KnowsRecipeWithoutJellyBrainHat，对已学会的目标配方豁免离站拦截；
--      天然兼容海难「智慧帽」(戴帽临时制作不提前解锁，已解锁配方不耗耐久)。
--   3. 随机蓝图池屏蔽：在 blueprint 的 PrefabPostInit 中，将偶然随到目标配方的
--      新生成随机蓝图重新随机为常规科技/魔法配方（读档 OnLoad 晚于 PostInit，
--      不影响既有存档蓝图），保持必须亲赴遗迹/火山亲手制作解锁的探险节奏。
--   4. 零每帧开销（0.000ms）：无 OnUpdate、无 FindEntities，仅初始化一次遍历与
--      O(1) 查表判断。
-- ============================================================================

local AncientPrototypeUnlock = {}

local RECIPE_TABLE_NAMES = {
    "Recipes",
    "Common_Recipes",
    "Vanilla_Recipes",
    "RoG_Recipes",
    "Shipwrecked_Recipes",
    "Porkland_Recipes",
}

local function ContainsString(list, target)
    if type(list) ~= "table" or target == nil then
        return false
    end
    for _, v in pairs(list) do
        if v == target then
            return true
        end
    end
    return false
end

local function IsTargetRecipe(recipe, enable_obsidian)
    if type(recipe) ~= "table" then
        return false
    end
    if recipe.is_deconstruction_recipe or recipe.subcategory ~= nil then
        return false
    end

    local tab = recipe.tab
    local tab_str = type(tab) == "table" and tab.str or nil
    if tab_str == "ANCIENT" then
        return true
    end
    if enable_obsidian and tab_str == "OBSIDIAN" then
        return true
    end

    local level = recipe.level
    if type(level) == "table" then
        if (level.ANCIENT or 0) > 0 then
            return true
        end
        if enable_obsidian and (level.OBSIDIAN or 0) > 0 then
            return true
        end
    end

    return false
end

function AncientPrototypeUnlock.Init(env, mode)
    if mode ~= "ancient_only" and mode ~= "ancient_and_obsidian" then
        return
    end

    local GLOBAL = env.GLOBAL
    local rawget = GLOBAL.rawget
    local getmetatable = GLOBAL.getmetatable
    local pairs = GLOBAL.pairs
    local ipairs = GLOBAL.ipairs
    local pcall = GLOBAL.pcall
    local type = GLOBAL.type
    local table = GLOBAL.table
    local string = GLOBAL.string
    local math = GLOBAL.math

    local enable_obsidian = (mode == "ancient_and_obsidian")
    local patched_recipes = {}

    local function PatchRecipeTable(tbl)
        if type(tbl) ~= "table" then
            return
        end
        for _, recipe in pairs(tbl) do
            if IsTargetRecipe(recipe, enable_obsidian) then
                if recipe.nounlock then
                    recipe.nounlock = false
                end
                if type(recipe.name) == "string" then
                    patched_recipes[recipe.name] = true
                end
            end
        end
    end

    local function PatchAllRecipes()
        for _, tbl_name in ipairs(RECIPE_TABLE_NAMES) do
            PatchRecipeTable(rawget(GLOBAL, tbl_name))
        end

        local get_all = rawget(GLOBAL, "GetAllRecipes")
        if type(get_all) == "function" then
            local ok, all_recipes = pcall(get_all)
            if ok and type(all_recipes) == "table" then
                PatchRecipeTable(all_recipes)
            end
        end

        local get_all_known = rawget(GLOBAL, "GetAllKnownRecipes")
        if type(get_all_known) == "function" then
            local ok, all_known = pcall(get_all_known)
            if ok and type(all_known) == "table" then
                PatchRecipeTable(all_known)
            end
        end
    end

    -- 延迟至 GamePostInit / PlayerPostInit / SimPostInit 再修改 nounlock，
    -- 既保证 prefabs/blueprint.lua 预加载阶段保持原版状态，又涵盖全部第三方 Mod 配方
    -- 且早于 PlayerHud:SetMainCharacter / CraftTabs:DoUpdateRecipes 执行。
    env.AddGamePostInit(function()
        PatchAllRecipes()
    end)

    env.AddPlayerPostInit(function()
        PatchAllRecipes()
    end)

    env.AddSimPostInit(function(player)
        PatchAllRecipes()
        if player ~= nil
            and player.HUD ~= nil
            and player.HUD.controls ~= nil
            and player.HUD.controls.crafttabs ~= nil
            and player.HUD.controls.crafttabs.UpdateRecipes ~= nil
        then
            player.HUD.controls.crafttabs:UpdateRecipes()
        end
    end)

    -- 哈姆雷特 (DLC0003) 兼容：Builder:KnowsRecipeWithoutJellyBrainHat 对带
    -- crafting_station = true 的标签在离开制作台时会强行判定 crafting_station_pass = false。
    -- 原型级放行已解锁的远古（及可选黑曜石）配方，同时保留其他制作台（如 HOME / CITY）限制。
    env.AddComponentPostInit("builder", function(self)
        local mt = getmetatable(self)
        if mt == nil
            or mt._qol_ancient_unlock_hooked
            or type(mt.KnowsRecipeWithoutJellyBrainHat) ~= "function"
        then
            return
        end
        mt._qol_ancient_unlock_hooked = true

        local old_knows = mt.KnowsRecipeWithoutJellyBrainHat
        mt.KnowsRecipeWithoutJellyBrainHat = function(cmp, recname)
            if old_knows(cmp, recname) then
                return true
            end
            if type(recname) ~= "string" then
                return false
            end
            if cmp == nil or not ContainsString(cmp.recipes, recname) then
                return false
            end

            local get_recipe = rawget(GLOBAL, "GetRecipe")
            local recipe = type(get_recipe) == "function" and get_recipe(recname) or nil
            if recipe == nil or not IsTargetRecipe(recipe, enable_obsidian) then
                return false
            end

            local recipetabs = rawget(GLOBAL, "RECIPETABS")
            if type(recipetabs) == "table" and type(recipe.level) == "table" then
                local trees = cmp.accessible_tech_trees
                for tech_key, req_level in pairs(recipe.level) do
                    local is_exempt = (tech_key == "ANCIENT")
                        or (enable_obsidian and tech_key == "OBSIDIAN")
                    if not is_exempt and type(req_level) == "number" and req_level > 0 then
                        local tab_def = recipetabs[tech_key]
                        if type(tab_def) == "table" and tab_def.crafting_station then
                            if trees == nil or (trees[tech_key] or 0) == 0 then
                                return false
                            end
                        end
                    end
                end
            end

            return true
        end
    end)

    -- 屏蔽随机蓝图池：防止风滚草/墓穴/宝箱直接掉出远古/黑曜石蓝图
    local function CanRollRandomBlueprint(recipe)
        if type(recipe) ~= "table" or type(recipe.name) ~= "string" then
            return false
        end
        if recipe.nounlock or recipe.builder_tag ~= nil then
            return false
        end
        if recipe.is_deconstruction_recipe or recipe.subcategory ~= nil then
            return false
        end
        if patched_recipes[recipe.name] or IsTargetRecipe(recipe, enable_obsidian) then
            return false
        end
        local tab = recipe.tab
        if type(tab) == "table" and (tab.isReno or tab.crafting_station) then
            return false
        end
        local level = recipe.level
        if type(level) ~= "table" then
            return false
        end
        local hastech = false
        for _, v in pairs(level) do
            if type(v) == "number" then
                if v >= 10 then
                    return false
                elseif v > 0 then
                    hastech = true
                end
            end
        end
        return hastech
    end

    env.AddPrefabPostInit("blueprint", function(inst)
        if inst == nil or type(inst.recipetouse) ~= "string" then
            return
        end

        local get_recipe = rawget(GLOBAL, "GetRecipe")
        local cur_recipe = type(get_recipe) == "function" and get_recipe(inst.recipetouse) or nil
        if not patched_recipes[inst.recipetouse] and not IsTargetRecipe(cur_recipe, enable_obsidian) then
            return
        end

        local get_all = rawget(GLOBAL, "GetAllRecipes")
        local all_recipes = type(get_all) == "function" and get_all() or nil
        if type(all_recipes) ~= "table" then
            return
        end

        local get_player = rawget(GLOBAL, "GetPlayer")
        local player = type(get_player) == "function" and get_player() or nil
        local builder = player ~= nil and player.components ~= nil and player.components.builder or nil
        local unknown_recipes = {}
        local known_recipes = {}

        for _, rec in pairs(all_recipes) do
            if CanRollRandomBlueprint(rec) then
                local known = builder ~= nil
                    and builder.KnowsRecipe ~= nil
                    and builder:KnowsRecipe(rec.name)
                    or false
                if known then
                    table.insert(known_recipes, rec.name)
                else
                    table.insert(unknown_recipes, rec.name)
                end
            end
        end

        local chosen = "unknown"
        if #unknown_recipes > 0 then
            chosen = unknown_recipes[math.random(#unknown_recipes)]
        elseif #known_recipes > 0 then
            chosen = known_recipes[math.random(#known_recipes)]
        end

        inst.recipetouse = chosen
        if inst.components ~= nil then
            if inst.components.teacher ~= nil and inst.components.teacher.SetRecipe ~= nil then
                inst.components.teacher:SetRecipe(chosen)
            end
            if inst.components.named ~= nil and inst.components.named.SetName ~= nil then
                local strings = rawget(GLOBAL, "STRINGS")
                local names = type(strings) == "table" and strings.NAMES or nil
                local rec_label = (type(names) == "table" and (names[string.upper(chosen)] or names.UNKNOWN)) or "Unknown"
                local bp_label = (type(names) == "table" and names.BLUEPRINT) or "Blueprint"
                inst.components.named:SetName(rec_label .. " " .. bp_label)
            end
        end
    end)
end

return AncientPrototypeUnlock
