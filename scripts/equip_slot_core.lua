-- ============================================================================
-- 装备栏扩展共享核心：三槽单通道 swap_body 躯干贴图协调器 + 全 DLC HUD 布局适配
-- 供「独立背包装备槽 (backpack_slot)」与「独立护符装备槽 (amulet_slot)」共同复用，
-- 任意单开或双开均仅安装一次原型 Hook，零重复包裹与每帧开销。
-- ============================================================================

local EquipSlotCore = {}

-- HUD 布局常量（与原版 widgets/inventorybar.lua 严格一致）
local W = 68
local SEP = 12
local INTERSEP = 28
local BASE_TOTAL_W = 1480
local BASE_BG_SCALE = 1.15

-- 兼容工坊「状态显示 (Combined Status)」在哈姆雷特兼容海难下未适配 BoatBadge 的防遮挡高度：
-- 原版 BoatBadge 无 bg/maxnum；状态显示在 HAM=true/SW=false 下跳过 BoatBadge 钩子，将 bg 留在 y=-40
-- 且字号被 BoatBadge 重置为 40，导致 1.3x 缩放后被底部栏顶边 inventory_bg 截断下半截（纯海难 -27.5 亦轻微裁边）。
-- 抬升至 -21.0 后，底框完整位于底部栏顶边（含整合背包与停泊查看船舱）上方且不遮挡船身图标。
local BOAT_BADGE_BG_Y = -21.0
local BOAT_BADGE_NUM_Y = -21.5

local body_channel_slots = {}
local body_visual_priority = "body"
local equippable_postinit_registered = false
local equippable_hooked = false
local unequip_all_postinit_registered = false
local unequip_all_hooked = false
local invbar_layout_hooked = false
local boatbadge_hooked = false

local function IsPlayerEntity(ent)
    return ent ~= nil and ent:IsValid() and ent:HasTag("player")
end

-- 维护最近穿戴槽位栈（供 "latest" 模式在三槽同穿卸下任一件时按时间倒序精准回退）
local function PushRecentSlot(inv, eslot)
    inv._qol_body_slot_order = inv._qol_body_slot_order or {}
    local order = inv._qol_body_slot_order
    for i = #order, 1, -1 do
        if order[i] == eslot then
            table.remove(order, i)
        end
    end
    table.insert(order, eslot)
end

local function RemoveRecentSlot(inv, eslot)
    local order = inv._qol_body_slot_order
    if order == nil then
        return
    end
    for i = #order, 1, -1 do
        if order[i] == eslot then
            table.remove(order, i)
        end
    end
end

-- 按配置优先级从已穿戴的 BODY / BACK / NECK 视觉缓存中挑选唯一展示到 swap_body 的外观
local function ApplyBodyVisual(owner, EQUIPSLOTS, just_equipped_slot)
    if not IsPlayerEntity(owner) then
        return
    end
    local inv = owner.components and owner.components.inventory or nil
    if inv == nil then
        return
    end
    local anim = owner.AnimState
    if anim == nil then
        return
    end
    if type(anim) == "table" and anim._qol_real_anim ~= nil then
        anim = anim._qol_real_anim
    end

    local visuals = inv._qol_body_visuals
    if visuals == nil then
        return
    end

    if just_equipped_slot ~= nil then
        PushRecentSlot(inv, just_equipped_slot)
    end

    local rec_body = EQUIPSLOTS.BODY ~= nil and visuals[EQUIPSLOTS.BODY] or nil
    local rec_back = EQUIPSLOTS.BACK ~= nil and visuals[EQUIPSLOTS.BACK] or nil
    local rec_neck = EQUIPSLOTS.NECK ~= nil and visuals[EQUIPSLOTS.NECK] or nil
    local chosen = nil

    if body_visual_priority == "back" then
        chosen = rec_back or rec_body or rec_neck
    elseif body_visual_priority == "neck" then
        chosen = rec_neck or rec_body or rec_back
    elseif body_visual_priority == "latest" then
        local order = inv._qol_body_slot_order
        if order ~= nil then
            for i = #order, 1, -1 do
                local rec = visuals[order[i]]
                if rec ~= nil then
                    chosen = rec
                    break
                end
            end
        end
        if chosen == nil then
            chosen = rec_body or rec_back or rec_neck
        end
    else
        -- 默认 "body"：优先服装/护甲 > 背包 > 护符
        chosen = rec_body or rec_back or rec_neck
    end

    if chosen ~= nil then
        anim:OverrideSymbol("swap_body", chosen.build, chosen.sym)
    else
        anim:ClearOverrideSymbol("swap_body")
    end
end

-- 轻量级 AnimState 代理：仅在 onequipfn / onunequipfn 执行瞬间拦截 swap_body 覆盖与清理
local function CreateAnimStateProxy(real_anim, visuals, eslot, is_unequip)
    local proxy = {
        _qol_real_anim = real_anim,
    }

    function proxy:OverrideSymbol(symbol, build, new_symbol)
        if symbol == "swap_body" then
            if not is_unequip then
                visuals[eslot] = { build = build, sym = new_symbol }
            end
            return
        end
        return real_anim:OverrideSymbol(symbol, build, new_symbol)
    end

    function proxy:ClearOverrideSymbol(symbol)
        if symbol == "swap_body" then
            visuals[eslot] = nil
            return
        end
        if symbol == "backpack" then
            return
        end
        return real_anim:ClearOverrideSymbol(symbol)
    end

    setmetatable(proxy, {
        __index = function(_, key)
            local val = real_anim[key]
            if type(val) == "function" then
                return function(_, ...)
                    return val(real_anim, ...)
                end
            end
            return val
        end,
    })

    return proxy
end

-- 注册需要共享 swap_body 通道的装备槽（自动包含 EQUIPSLOTS.BODY）
function EquipSlotCore.RegisterBodyChannelSlot(env, slot_id, priority)
    local GLOBAL = env.GLOBAL
    local EQUIPSLOTS = GLOBAL.EQUIPSLOTS
    if EQUIPSLOTS == nil then
        return
    end

    if type(priority) == "string" and priority ~= "" then
        body_visual_priority = priority
    end

    if EQUIPSLOTS.BODY ~= nil then
        body_channel_slots[EQUIPSLOTS.BODY] = true
    end
    if slot_id ~= nil then
        body_channel_slots[slot_id] = true
    end

    -- 1. 原型级 Hook Equippable:Equip / Unequip（全局仅安装一次）
    if not equippable_postinit_registered then
        equippable_postinit_registered = true
        env.AddComponentPostInit("equippable", function(self)
            if equippable_hooked then
                return
            end
            local mt = GLOBAL.getmetatable(self)
            local cls = (type(mt) == "table" and mt.__index) or mt
            if type(cls) ~= "table" or type(cls.Equip) ~= "function" or type(cls.Unequip) ~= "function" then
                return
            end
            equippable_hooked = true

            local old_equip = cls.Equip
            cls.Equip = function(eq, owner, ...)
                local eslot = eq.equipslot
                if eslot ~= nil and body_channel_slots[eslot] and IsPlayerEntity(owner) and owner.AnimState ~= nil then
                    local inv = owner.components and owner.components.inventory or nil
                    if inv ~= nil then
                        inv._qol_body_visuals = inv._qol_body_visuals or {}
                        inv._qol_body_visuals[eslot] = nil

                        local prev_anim = owner.AnimState
                        local real_anim = (type(prev_anim) == "table" and prev_anim._qol_real_anim) or prev_anim
                        owner.AnimState = CreateAnimStateProxy(real_anim, inv._qol_body_visuals, eslot, false)

                        local results = { GLOBAL.pcall(old_equip, eq, owner, ...) }
                        owner.AnimState = prev_anim

                        if not results[1] then
                            GLOBAL.error(results[2], 0)
                        end

                        ApplyBodyVisual(owner, EQUIPSLOTS, eslot)
                        return GLOBAL.unpack(results, 2)
                    end
                end
                return old_equip(eq, owner, ...)
            end

            local old_unequip = cls.Unequip
            cls.Unequip = function(eq, owner, ...)
                local eslot = eq.equipslot
                if eslot ~= nil and body_channel_slots[eslot] and IsPlayerEntity(owner) and owner.AnimState ~= nil then
                    local inv = owner.components and owner.components.inventory or nil
                    if inv ~= nil then
                        inv._qol_body_visuals = inv._qol_body_visuals or {}
                        inv._qol_body_visuals[eslot] = nil
                        RemoveRecentSlot(inv, eslot)

                        local prev_anim = owner.AnimState
                        local real_anim = (type(prev_anim) == "table" and prev_anim._qol_real_anim) or prev_anim
                        owner.AnimState = CreateAnimStateProxy(real_anim, inv._qol_body_visuals, eslot, true)

                        local results = { GLOBAL.pcall(old_unequip, eq, owner, ...) }
                        owner.AnimState = prev_anim

                        if not results[1] then
                            GLOBAL.error(results[2], 0)
                        end

                        ApplyBodyVisual(owner, EQUIPSLOTS, nil)
                        return GLOBAL.unpack(results, 2)
                    end
                end
                return old_unequip(eq, owner, ...)
            end
        end)
    end

    -- 2. 原型级 Hook Inventory:UnequipAll 清空躯干外观缓存（全局仅安装一次）
    if not unequip_all_postinit_registered then
        unequip_all_postinit_registered = true
        env.AddComponentPostInit("inventory", function(self)
            if unequip_all_hooked then
                return
            end
            local mt = GLOBAL.getmetatable(self)
            local cls = (type(mt) == "table" and mt.__index) or mt
            if type(cls) ~= "table" or type(cls.UnequipAll) ~= "function" then
                return
            end
            unequip_all_hooked = true

            local old_unequip_all = cls.UnequipAll
            cls.UnequipAll = function(inv, ...)
                local ret = old_unequip_all(inv, ...)
                inv._qol_body_visuals = {}
                inv._qol_body_slot_order = {}
                if IsPlayerEntity(inv.inst) and inv.inst.AnimState ~= nil then
                    inv.inst.AnimState:ClearOverrideSymbol("swap_body")
                end
                return ret
            end
        end)
    end
end

-- 将哈姆雷特 special_slots（原版写死锚定在 HEAD 右侧）平移到最右侧装备槽之外，彻底防重叠
local function RepositionHamletSpecialSlots(inv, EQUIPSLOTS)
    if inv == nil or inv.equip == nil or inv.equipslotinfo == nil or #inv.equipslotinfo == 0 then
        return
    end
    local head_slot = EQUIPSLOTS ~= nil and inv.equip[EQUIPSLOTS.HEAD] or nil
    local rightmost_info = inv.equipslotinfo[#inv.equipslotinfo]
    local rightmost_slot = rightmost_info ~= nil and inv.equip[rightmost_info.slot] or nil
    if head_slot == nil or rightmost_slot == nil or head_slot == rightmost_slot then
        return
    end

    local head_pos = head_slot:GetPosition()
    local right_pos = rightmost_slot:GetPosition()
    local delta_x = right_pos.x - head_pos.x
    if delta_x <= 0.01 then
        return
    end

    if inv.special_bg ~= nil and inv.special_bg.GetPosition ~= nil then
        local p = inv.special_bg:GetPosition()
        inv.special_bg:SetPosition(p.x + delta_x, p.y, p.z)
    end
    if type(inv.special_slots) == "table" then
        for _, entry in pairs(inv.special_slots) do
            if entry ~= nil and entry.inst ~= nil and entry.inst.GetPosition ~= nil then
                local p = entry.inst:GetPosition()
                entry.inst:SetPosition(p.x + delta_x, p.y, p.z)
            end
        end
    end
end

local function AdjustCombinedStatusBoatBadge(badge, GLOBAL)
    if badge == nil or badge.inst == nil or not badge.inst:IsValid() then
        return
    end
    -- 仅在第三方「状态显示」Mod 为 BoatBadge 附加了底框 bg 与上限文本 maxnum 时生效
    if badge.bg == nil or badge.num == nil or badge.maxnum == nil then
        return
    end
    if type(badge.bg.GetPosition) ~= "function" or type(badge.bg.SetPosition) ~= "function" then
        return
    end

    local bg_pos = badge.bg:GetPosition()
    -- 跳过已置于徽章上方（如 RPG HUD 的 y=+35）或已处于安全高度的布局
    if bg_pos == nil or bg_pos.y >= BOAT_BADGE_BG_Y then
        return
    end

    badge.bg:SetPosition(bg_pos.x, BOAT_BADGE_BG_Y, bg_pos.z or 0)

    local number_font = GLOBAL.rawget(GLOBAL, "NUMBERFONT")
    if number_font ~= nil and type(badge.num.SetFont) == "function" then
        badge.num:SetFont(number_font)
    end
    if type(badge.num.SetSize) == "function" then
        badge.num:SetSize(28)
    end
    if type(badge.num.GetPosition) == "function" and type(badge.num.SetPosition) == "function" then
        local num_pos = badge.num:GetPosition()
        badge.num:SetPosition(
            num_pos ~= nil and num_pos.x or 3.5,
            BOAT_BADGE_NUM_Y,
            num_pos ~= nil and num_pos.z or 0
        )
    end
    if type(badge.num.SetScale) == "function" then
        badge.num:SetScale(1, 0.78, 1)
    end
    if type(badge.num.MoveToFront) == "function" then
        badge.num:MoveToFront()
    end
    if type(badge.num.Show) == "function" then
        badge.num:Show()
    end
end

-- 修复工坊「状态显示 (Combined Status)」在哈姆雷特兼容海难下跳过 BoatBadge 适配导致的船耐久遮挡与字号过大
function EquipSlotCore.EnsureBoatBadgeVisibility(env)
    if boatbadge_hooked then
        return
    end
    boatbadge_hooked = true

    local GLOBAL = env.GLOBAL
    -- AddClassPostConstruct 会立即 require 目标模块，先用 pcall 探测避免纯本体/巨人国无 boatbadge.lua 报错
    local ok = GLOBAL.pcall(GLOBAL.require, "widgets/boatbadge")
    if not ok then
        return
    end

    env.AddClassPostConstruct("widgets/boatbadge", function(self)
        AdjustCombinedStatusBoatBadge(self, GLOBAL)
        if self.inst ~= nil and type(self.inst.DoTaskInTime) == "function" then
            -- 兼容任意 Mod 加载顺序：若状态显示的 BoatBadge 钩子晚于本模块执行，下一帧兜底校准
            self.inst:DoTaskInTime(0, function()
                AdjustCombinedStatusBoatBadge(self, GLOBAL)
            end)
        end
    end)
end

-- 统一安装 InventoryBar 底板宽自适应 + 海难船槽对齐 + 哈姆雷特 special_slots 防遮挡（全局仅一次）
function EquipSlotCore.EnsureInventoryBarLayout(env)
    EquipSlotCore.EnsureBoatBadgeVisibility(env)

    if invbar_layout_hooked then
        return
    end
    invbar_layout_hooked = true

    local GLOBAL = env.GLOBAL
    local EQUIPSLOTS = GLOBAL.EQUIPSLOTS

    env.AddClassPostConstruct("widgets/inventorybar", function(self)
        if self._qol_invbar_layout_hooked then
            return
        end
        self._qol_invbar_layout_hooked = true

        if type(self.RebuildSpecialSlots) == "function" then
            local old_rebuild_special = self.RebuildSpecialSlots
            self.RebuildSpecialSlots = function(inv, ...)
                local ret = old_rebuild_special(inv, ...)
                RepositionHamletSpecialSlots(inv, EQUIPSLOTS)
                return ret
            end
        end

        if type(self.AddSpecialSlot) == "function" then
            local old_add_special = self.AddSpecialSlot
            self.AddSpecialSlot = function(inv, slotkey, owner, ...)
                local had_bg = inv.special_bg ~= nil
                local ret = old_add_special(inv, slotkey, owner, ...)
                local head_slot = EQUIPSLOTS ~= nil and inv.equip ~= nil and inv.equip[EQUIPSLOTS.HEAD] or nil
                local rightmost_info = inv.equipslotinfo ~= nil and inv.equipslotinfo[#inv.equipslotinfo] or nil
                local rightmost_slot = rightmost_info ~= nil and inv.equip ~= nil and inv.equip[rightmost_info.slot] or nil
                if head_slot ~= nil and rightmost_slot ~= nil and head_slot ~= rightmost_slot then
                    local delta_x = rightmost_slot:GetPosition().x - head_slot:GetPosition().x
                    if delta_x > 0.01 then
                        if not had_bg and inv.special_bg ~= nil then
                            local p = inv.special_bg:GetPosition()
                            inv.special_bg:SetPosition(p.x + delta_x, p.y, p.z)
                        end
                        local entry = inv.special_slots ~= nil and inv.special_slots[slotkey] or nil
                        if entry ~= nil and entry.inst ~= nil then
                            local p = entry.inst:GetPosition()
                            entry.inst:SetPosition(p.x + delta_x, p.y, p.z)
                        end
                    end
                end
                return ret
            end
        end

        local old_rebuild = self.Rebuild
        if type(old_rebuild) == "function" then
            self.Rebuild = function(inv, ...)
                local ret = old_rebuild(inv, ...)

                if inv.owner ~= nil and inv.owner.components ~= nil and inv.owner.components.inventory ~= nil then
                    local num_slots = inv.owner.components.inventory:GetNumSlots()
                    local num_equip = #inv.equipslotinfo
                    local num_intersep = math.floor(num_slots / 5) + 1
                    local total_w = (num_slots + num_equip) * W
                        + (num_slots + num_equip - 2 - num_intersep) * SEP
                        + INTERSEP * num_intersep

                    local bg_scale = (BASE_BG_SCALE * total_w) / BASE_TOTAL_W
                    local has_wide_pack = inv.backpackinv ~= nil and inv.inv ~= nil and #inv.backpackinv > #inv.inv
                    if inv.bg ~= nil then
                        local cur_sx = inv.bg:GetScale().x
                        if not has_wide_pack or bg_scale > cur_sx then
                            inv.bg:SetScale(bg_scale, 1, 1)
                        end
                    end
                    if inv.bgcover ~= nil then
                        local cur_sx = inv.bgcover:GetScale().x
                        if not has_wide_pack or bg_scale > cur_sx then
                            inv.bgcover:SetScale(bg_scale, 1, 1)
                        end
                    end

                    -- 兼容海难（DLC0002 硬编码 X=700）与哈姆雷特（DLC0003 近似比例 700*total_w/1480 在 5 槽时偏左 4.3px），
                    -- 统一将船只状态栏精确对齐至最右侧装备槽中轴（全角色含薇勒与 3~5 槽通用），并保留 boat_offset。
                    if inv.boatwidget ~= nil and inv.boatwidget.inst ~= nil and inv.boatwidget.inst:IsValid() then
                        local rightmost_info = inv.equipslotinfo ~= nil and inv.equipslotinfo[#inv.equipslotinfo] or nil
                        local rightmost_slot = rightmost_info ~= nil and inv.equip ~= nil and inv.equip[rightmost_info.slot] or nil
                        local target_x = (rightmost_slot ~= nil and type(rightmost_slot.GetPosition) == "function" and rightmost_slot:GetPosition().x)
                            or ((700 * total_w) / BASE_TOTAL_W)
                        local boat_offset = type(inv.boat_offset) == "number" and inv.boat_offset or 0
                        local pos = inv.boatwidget:GetPosition()
                        inv.boatwidget:SetPosition(GLOBAL.Vector3(target_x + boat_offset, pos.y, pos.z))
                        if inv.boatwidget.boatbadge ~= nil then
                            AdjustCombinedStatusBoatBadge(inv.boatwidget.boatbadge, GLOBAL)
                        end
                    end

                    -- 手柄提示文字微调防遮挡
                    if inv.openhint ~= nil and total_w > BASE_TOTAL_W then
                        local pos = inv.openhint:GetPosition()
                        inv.openhint:SetPosition((940 * total_w) / BASE_TOTAL_W, pos.y, pos.z)
                    end
                end

                return ret
            end
        end
    end)
end

return EquipSlotCore
