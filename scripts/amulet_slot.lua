-- ============================================================================
-- 模块 12：独立护符装备槽（位于装备栏最右侧 EQUIPSLOTS.NECK）
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特，零每帧开销。
--
-- 核心设计：
--   1. 新增 EQUIPSLOTS.NECK = "neck"，置于装备栏最右侧（sortkey = 10，
--      顺序：手部 → 身体 → [背包] → 头部 → 护符），自带 67×67 原版质感空护符槽底图，
--      并自动右移哈姆雷特 special_slots 与海难船槽、自适应拉伸底部物品栏底板。
--   2. 覆盖全 DLC 6 种护符（生命/寒冰/梦魇/懒人/建造/魔光护符）、哈姆雷特薇尔芭银项链
--      （silvernecklace）及第三方带 "amulet" 标签的护符。
--   3. 复用 equip_slot_core 共享三槽单通道 swap_body 协调器，支持服装/护甲 + 背包 + 护符
--      三件同穿且全部属性/光照/减耗/回血/格数 100% 同步生效。
--   4. 补齐全 DLC 原版写死检查 EQUIPSLOTS.BODY 的 4 处护符底层机制：
--      - Resurrectable（CanResurrect / FindClosestResurrector / DoResurrect）识别 NECK 生命护符
--        （保留海难救生衣溺水优先权）；
--      - SGwilson 与 SGwilsonboating 的 amulet_rebirth 退出时正确销毁 NECK 生命护符（防无限复活）；
--      - 海难/哈姆雷特 beachresurrector 溺水冲滩复活正确进入 amulet_rebirth；
--      - RecipePopup:Refresh 正确显示 NECK 建造护符（greenamulet）的半价小图标。
-- ============================================================================

local AmuletSlot = {}

local SLOT_ATLAS = "images/equip_slot_neck.xml"
local SLOT_IMAGE = "equip_slot_neck.tex"

-- 全 DLC 护符/项链白名单（6 种原版护符 + 哈姆雷特薇尔芭银项链）
local AMULET_PREFABS = {
    amulet = true,          -- 生命护符
    blueamulet = true,      -- 寒冰护符
    purpleamulet = true,    -- 梦魇护符
    orangeamulet = true,    -- 懒人护符
    greenamulet = true,     -- 建造护符
    yellowamulet = true,    -- 魔光护符
    silvernecklace = true,  -- 银项链（哈姆雷特薇尔芭）
}

local function IsAmuletItem(inst, EQUIPSLOTS)
    if inst == nil or not inst:IsValid() then
        return false
    end
    local cmp = inst.components
    if cmp == nil or cmp.equippable == nil then
        return false
    end
    if AMULET_PREFABS[inst.prefab] then
        return true
    end
    if cmp.equippable.equipslot == EQUIPSLOTS.BODY and inst:HasTag("amulet") then
        return true
    end
    return false
end

local function GetNeckLifeAmulet(inst, EQUIPSLOTS)
    local inv = inst ~= nil and inst.components and inst.components.inventory or nil
    if inv == nil or EQUIPSLOTS.NECK == nil then
        return nil
    end
    local neck = inv:GetEquippedItem(EQUIPSLOTS.NECK)
    if neck ~= nil and neck:IsValid() and neck.prefab == "amulet" then
        return neck
    end
    return nil
end

-- 在纯只读原版检测函数执行期间，临时将 NECK 生命护符映射至 BODY（仅在 BODY 未穿救生衣时使用），
-- 以便完整复用海难/哈姆雷特溺水冲滩查找与 beachresurrector 生成逻辑，pcall 结束无条件还原。
local function CallWithNeckAmuletShadowedAsBody(GLOBAL, inst, EQUIPSLOTS, fn, ...)
    local inv = inst ~= nil and inst.components and inst.components.inventory or nil
    if inv == nil or inv.equipslots == nil then
        return fn(...)
    end
    local neck_amulet = GetNeckLifeAmulet(inst, EQUIPSLOTS)
    if neck_amulet == nil then
        return fn(...)
    end
    local prev_body = inv.equipslots[EQUIPSLOTS.BODY]
    if prev_body ~= nil and prev_body.prefab == "armor_lifejacket" then
        return fn(...)
    end

    inv.equipslots[EQUIPSLOTS.BODY] = neck_amulet
    local results = { GLOBAL.pcall(fn, ...) }
    inv.equipslots[EQUIPSLOTS.BODY] = prev_body

    if not results[1] then
        GLOBAL.error(results[2], 0)
    end
    return GLOBAL.unpack(results, 2)
end

function AmuletSlot.Init(env, priority)
    local GLOBAL = env.GLOBAL
    local EQUIPSLOTS = GLOBAL.EQUIPSLOTS
    if EQUIPSLOTS == nil then
        return
    end

    local EquipSlotCore = GLOBAL.require("equip_slot_core")

    -- 1. 注册全局护符槽常量
    if EQUIPSLOTS.NECK == nil then
        EQUIPSLOTS.NECK = "neck"
    end

    -- 2. 将所有护符/项链迁移至 EQUIPSLOTS.NECK
    env.AddPrefabPostInitAny(function(inst)
        if IsAmuletItem(inst, EQUIPSLOTS) then
            inst.components.equippable.equipslot = EQUIPSLOTS.NECK
        end
    end)

    -- 3. 注册至共享单通道 swap_body 躯干贴图协调器
    EquipSlotCore.RegisterBodyChannelSlot(env, EQUIPSLOTS.NECK, priority)

    -- 4. HUD 物品栏：放在装备栏最右侧（sortkey = 10）并启用共享布局与哈姆雷特 special_slots 适配
    env.AddClassPostConstruct("widgets/inventorybar", function(self)
        local already_added = false
        for _, info in ipairs(self.equipslotinfo) do
            if info.slot == EQUIPSLOTS.NECK then
                already_added = true
                break
            end
        end
        if not already_added then
            self:AddEquipSlot(EQUIPSLOTS.NECK, SLOT_ATLAS, SLOT_IMAGE, 10)
        end
    end)
    EquipSlotCore.EnsureInventoryBarLayout(env)

    -- 5. 适配全 DLC Resurrectable（本体/RoG/海难/哈姆雷特 生命护符复活检测与触发）
    local resurrectable_hooked = false
    env.AddComponentPostInit("resurrectable", function(self)
        if resurrectable_hooked then
            return
        end
        local mt = GLOBAL.getmetatable(self)
        local cls = (type(mt) == "table" and mt.__index) or mt
        if type(cls) ~= "table" then
            return
        end
        resurrectable_hooked = true

        if type(cls.CanResurrect) == "function" then
            local old_can = cls.CanResurrect
            cls.CanResurrect = function(cmp, cause)
                local neck_amulet = GetNeckLifeAmulet(cmp.inst, EQUIPSLOTS)
                if neck_amulet == nil then
                    return old_can(cmp, cause)
                end

                if cause == "drowning" then
                    -- 溺水时优先让两栖自救、海豚救援、救生衣按原版顺序判定
                    local res = old_can(cmp, cause)
                    if res and (cmp.resurrectionmethod == "amphibious"
                        or cmp.resurrectionmethod == "ballphins"
                        or cmp.resurrectionmethod == "lifejacket")
                    then
                        return true
                    end
                    cmp.resurrectionmethod = "amulet"
                    return true
                end

                cmp.resurrectionmethod = "amulet"
                return true
            end
        end

        if type(cls.FindClosestResurrector) == "function" then
            local old_find = cls.FindClosestResurrector
            cls.FindClosestResurrector = function(cmp, cause)
                local neck_amulet = GetNeckLifeAmulet(cmp.inst, EQUIPSLOTS)
                if neck_amulet == nil then
                    return old_find(cmp, cause)
                end

                if cause == "drowning" then
                    if cmp.resurrectionmethod == "amphibious" or cmp.resurrectionmethod == "ballphins" then
                        return old_find(cmp, cause)
                    end
                    return CallWithNeckAmuletShadowedAsBody(GLOBAL, cmp.inst, EQUIPSLOTS, old_find, cmp, cause)
                end

                return neck_amulet
            end
        end

        if type(cls.DoResurrect) == "function" then
            local old_do = cls.DoResurrect
            cls.DoResurrect = function(cmp, res, cause)
                if res == nil then
                    -- 本体 / 巨人国：DoResurrect 无参且内部直接检查 EQUIPSLOTS.BODY
                    local neck_amulet = GetNeckLifeAmulet(cmp.inst, EQUIPSLOTS)
                    if neck_amulet ~= nil then
                        return CallWithNeckAmuletShadowedAsBody(GLOBAL, cmp.inst, EQUIPSLOTS, old_do, cmp, res, cause)
                    end
                end
                return old_do(cmp, res, cause)
            end
        end
    end)

    -- 6. 适配海难/哈姆雷特 beachresurrector（溺水冲滩时以护符复活，避免误退回普通醒来且不消耗护符）
    env.AddPrefabPostInit("beachresurrector", function(inst)
        if inst == nil or type(inst.doresurrect) ~= "function" or inst._qol_neck_hooked then
            return
        end
        inst._qol_neck_hooked = true
        local old_dores = inst.doresurrect
        inst.doresurrect = function(res_inst, dude)
            local res_cmp = dude ~= nil and dude.components and dude.components.resurrectable or nil
            local method = res_cmp ~= nil and res_cmp.resurrectionmethod or nil
            if method ~= "amphibious" and method ~= "ballphins" and method ~= "lifejacket" then
                return CallWithNeckAmuletShadowedAsBody(GLOBAL, dude, EQUIPSLOTS, old_dores, res_inst, dude)
            end
            return old_dores(res_inst, dude)
        end
    end)

    -- 7. 适配 SGwilson 与 SGwilsonboating 的 amulet_rebirth 状态：复活后正确消耗销毁 NECK 生命护符
    local function HookAmuletRebirthSG(sg)
        if sg == nil or sg.states == nil then
            return
        end
        local state = sg.states["amulet_rebirth"]
        if state == nil or state._qol_neck_rebirth_hooked then
            return
        end
        state._qol_neck_rebirth_hooked = true

        local old_onexit = state.onexit
        state.onexit = function(inst)
            if old_onexit ~= nil then
                old_onexit(inst)
            end
            local inv = inst ~= nil and inst.components and inst.components.inventory or nil
            if inv ~= nil then
                local neck_amulet = GetNeckLifeAmulet(inst, EQUIPSLOTS)
                if neck_amulet ~= nil then
                    local removed = inv:RemoveItem(neck_amulet)
                    if removed ~= nil then
                        removed:Remove()
                        removed.persists = false
                    end
                end
            end
        end
    end

    if env.AddStategraphPostInit ~= nil then
        env.AddStategraphPostInit("wilson", HookAmuletRebirthSG)
        env.AddStategraphPostInit("wilsonboating", HookAmuletRebirthSG)
    end

    -- 8. 适配 RecipePopup:Refresh：佩戴建造护符（greenamulet）在 NECK 槽时正常显示半价绿护符图标
    env.AddClassPostConstruct("widgets/recipepopup", function(self)
        if self == nil or type(self.Refresh) ~= "function" or self._qol_neck_greenamulet_hooked then
            return
        end
        self._qol_neck_greenamulet_hooked = true

        local old_refresh = self.Refresh
        self.Refresh = function(popup, ...)
            local ret = old_refresh(popup, ...)

            local owner = popup.owner
            local recipe = popup.recipe
            if owner ~= nil and recipe ~= nil and popup.amulet ~= nil
                and owner.components ~= nil
                and owner.components.inventory ~= nil
                and owner.components.builder ~= nil
            then
                local neck_item = owner.components.inventory:GetEquippedItem(EQUIPSLOTS.NECK)
                if neck_item ~= nil and neck_item.prefab == "greenamulet" then
                    local builder = owner.components.builder
                    local knows = builder:KnowsRecipe(recipe.name) or recipe.nounlock
                    local tech_level = builder.accessible_tech_trees
                    local should_hint_fn = GLOBAL.rawget(GLOBAL, "ShouldHintRecipe")
                    local can_proto_fn = GLOBAL.rawget(GLOBAL, "CanPrototypeRecipe")
                    local should_hint = false
                    if not knows and type(should_hint_fn) == "function" and type(can_proto_fn) == "function" and tech_level ~= nil then
                        should_hint = should_hint_fn(recipe.level, tech_level) and not can_proto_fn(recipe.level, tech_level)
                    end
                    if not should_hint then
                        popup.amulet:Show()
                    end
                end
            end

            return ret
        end
    end)
end

return AmuletSlot
