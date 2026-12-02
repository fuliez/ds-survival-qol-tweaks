-- ============================================================================
-- Boss 战斗血条 HUD 控件（BossHealthBar）
-- 挂载在 controls.top_root（屏幕顶部居中，与右上角状态显示及底部物品栏完全错开）：
--   1. 支持主血条 + 最多 1 条紧凑副血条（同时面对 2 只 Boss 时自动叠放不遮挡主视野）；
--   2. 复用 18 枚全 DLC Boss 专属徽章（大 Boss 红金饰框 / 精英小 Boss 橙铜饰框 / 毒桦栗树紫金伐木条）；
--   3. 内置掉血残影平滑回缩（0.24s 停顿后缓动追赶）、受击高光微闪、25%/50%/75% 阶段刻度线与
--      击败后「已击败」1.6s 缓隐；
--   4. 全控件 SetClickable(false) 不拦截点击走位；隐藏后立即 StopUpdating() 归零每帧开销。
-- ============================================================================

local Widget = require "widgets/widget"
local Image = require "widgets/image"
local Text = require "widgets/text"
local BossTrackerCore = require "boss_tracker_core"

local BOSS_ATLAS = BossTrackerCore.ATLAS

local FADE_IN_SPEED = 5.5
local FADE_OUT_SPEED = 2.8
local TRAIL_HOLD_SEC = 0.24
local HIT_FLASH_SEC = 0.16
local DEFEATED_HOLD_SEC = 1.65

local PALETTES = {
    major = {
        rim        = { 224 / 255, 176 / 255,  84 / 255 },
        fill       = { 206 / 255,  46 / 255,  42 / 255 },
        highlight  = { 242 / 255, 108 / 255,  96 / 255 },
        trail      = { 248 / 255, 214 / 255, 126 / 255 },
        name       = { 255 / 255, 236 / 255, 184 / 255 },
        hp         = { 246 / 255, 224 / 255, 198 / 255 },
    },
    mini = {
        rim        = { 190 / 255, 124 / 255,  62 / 255 },
        fill       = { 214 / 255, 122 / 255,  42 / 255 },
        highlight  = { 246 / 255, 174 / 255,  96 / 255 },
        trail      = { 252 / 255, 224 / 255, 152 / 255 },
        name       = { 246 / 255, 228 / 255, 196 / 255 },
        hp         = { 238 / 255, 216 / 255, 188 / 255 },
    },
    work = {
        rim        = { 184 / 255, 124 / 255, 224 / 255 },
        fill       = { 154 / 255,  78 / 255, 200 / 255 },
        highlight  = { 208 / 255, 140 / 255, 246 / 255 },
        trail      = { 240 / 255, 196 / 255, 255 / 255 },
        name       = { 244 / 255, 222 / 255, 255 / 255 },
        hp         = { 236 / 255, 212 / 255, 248 / 255 },
    },
}

local function FormatInt(n)
    if type(n) ~= "number" then
        return "0"
    end
    return tostring(math.max(0, math.floor(n + 0.5)))
end

local function MakeRect(parent, w, h, r, g, b, a)
    local img = parent:AddChild(Image("images/global.xml", "square.tex"))
    img:SetSize(w, h)
    img:SetTint(r, g, b, a or 1)
    img:SetClickable(false)
    return img
end

-- 单条 Boss 血条槽位（支持主血条与紧凑副血条两种规格）
local BossBarSlot = Class(Widget, function(self, is_secondary)
    Widget._ctor(self, is_secondary and "QoLBossBarSecondary" or "QoLBossBarPrimary")

    self.is_secondary = is_secondary and true or false
    self.bar_w = self.is_secondary and 316 or 432
    self.bar_h = self.is_secondary and 13 or 20
    self.icon_sz = self.is_secondary and 34 or 48
    self.bar_cx = self.is_secondary and 10 or 14
    self.bar_left = self.bar_cx - self.bar_w * 0.5
    self.bar_right = self.bar_cx + self.bar_w * 0.5
    self.header_y = self.is_secondary and 18 or 24
    self.name_font_sz = self.is_secondary and 18 or 23
    self.hp_font_sz = self.is_secondary and 15 or 18
    self.highlight_h = self.is_secondary and 3 or 4

    -- 顶部标题栏半透明深底条（保证冬季雪地/浅色地形上名称与数字极度清晰）
    local header_h = self.is_secondary and 20 or 26
    local header_w = self.bar_w + 8
    self.header_bg = MakeRect(self, header_w, header_h, 16 / 255, 11 / 255, 9 / 255, 0.56)
    self.header_bg:SetPosition(self.bar_cx, self.header_y, 0)

    -- 血条外阴影与多层饥荒手绘感铁金边框
    self.shadow = MakeRect(self, self.bar_w + 16, self.bar_h + 14, 0, 0, 0, 0.42)
    self.shadow:SetPosition(self.bar_cx, -2, 0)

    self.outer_ink = MakeRect(self, self.bar_w + 10, self.bar_h + 10, 22 / 255, 15 / 255, 11 / 255, 0.96)
    self.outer_ink:SetPosition(self.bar_cx, 0, 0)

    self.rim = MakeRect(self, self.bar_w + 6, self.bar_h + 6, 224 / 255, 176 / 255, 84 / 255, 0.95)
    self.rim:SetPosition(self.bar_cx, 0, 0)

    self.inner_ink = MakeRect(self, self.bar_w + 2, self.bar_h + 2, 26 / 255, 16 / 255, 13 / 255, 1)
    self.inner_ink:SetPosition(self.bar_cx, 0, 0)

    self.track = MakeRect(self, self.bar_w, self.bar_h, 36 / 255, 17 / 255, 17 / 255, 0.96)
    self.track:SetPosition(self.bar_cx, 0, 0)

    -- 掉血残影层
    self.trail_fill = MakeRect(self, self.bar_w, self.bar_h, 248 / 255, 214 / 255, 126 / 255, 0.92)
    self.trail_fill:SetPosition(self.bar_cx, 0, 0)

    -- 实时血量层 + 顶部微高光棱面
    self.hp_fill = MakeRect(self, self.bar_w, self.bar_h, 206 / 255, 46 / 255, 42 / 255, 1)
    self.hp_fill:SetPosition(self.bar_cx, 0, 0)

    self.hp_highlight = MakeRect(self, self.bar_w, self.highlight_h, 242 / 255, 108 / 255, 96 / 255, 0.55)
    self.hp_highlight:SetPosition(self.bar_cx, (self.bar_h - self.highlight_h) * 0.5, 0)

    -- 25% / 50% / 75% 阶段参考刻度线
    self.ticks = {}
    for i = 1, 3 do
        local frac = i * 0.25
        local tick = MakeRect(self, 1.5, self.bar_h - 2, 16 / 255, 10 / 255, 8 / 255, 0.40)
        tick:SetPosition(self.bar_left + self.bar_w * frac, 0, 0)
        table.insert(self.ticks, tick)
    end

    -- 受击高光闪白层
    self.hit_flash = MakeRect(self, self.bar_w, self.bar_h, 1, 244 / 255, 212 / 255, 0)
    self.hit_flash:SetPosition(self.bar_cx, 0, 0)

    -- 左侧 Boss 专属徽章（骑跨在血条左端形成勋章效果）
    self.icon = self:AddChild(Image(BOSS_ATLAS, "qol_boss_deerclops.tex"))
    self.icon:SetSize(self.icon_sz, self.icon_sz)
    self.icon:SetPosition(self.bar_left - (self.is_secondary and 4 or 6), self.is_secondary and 6 or 9, 0)
    self.icon:SetClickable(false)

    -- 名称与血量数字（带深色文字阴影保证任意背景高对比）
    self.name_shadow = self:AddChild(Text(UIFONT, self.name_font_sz))
    self.name_shadow:SetColour(14 / 255, 10 / 255, 8 / 255, 0.9)
    self.name_shadow:SetHAlign(ANCHOR_MIDDLE)
    self.name_shadow:SetVAlign(ANCHOR_MIDDLE)
    self.name_shadow:SetClickable(false)

    self.name_text = self:AddChild(Text(UIFONT, self.name_font_sz))
    self.name_text:SetHAlign(ANCHOR_MIDDLE)
    self.name_text:SetVAlign(ANCHOR_MIDDLE)
    self.name_text:SetClickable(false)

    self.hp_shadow = self:AddChild(Text(UIFONT, self.hp_font_sz))
    self.hp_shadow:SetColour(14 / 255, 10 / 255, 8 / 255, 0.9)
    self.hp_shadow:SetHAlign(ANCHOR_MIDDLE)
    self.hp_shadow:SetVAlign(ANCHOR_MIDDLE)
    self.hp_shadow:SetClickable(false)

    self.hp_text = self:AddChild(Text(UIFONT, self.hp_font_sz))
    self.hp_text:SetHAlign(ANCHOR_MIDDLE)
    self.hp_text:SetVAlign(ANCHOR_MIDDLE)
    self.hp_text:SetClickable(false)

    -- 运行态状态
    self.target_inst = nil
    self.target_def = nil
    self.palette = PALETTES.major
    self.cur_pct = 1
    self.trail_pct = 1
    self.trail_hold = 0
    self.flash_timer = 0
    self.icon_bump = 0
    self.alpha = 0
    self.want_visible = false
    self.defeated_timer = 0
    self.is_defeated = false
    self.last_max = 0
    self.last_is_work = false

    self._cached_icon = nil
    self._cached_name = nil
    self._cached_hp_str = nil

    self:Hide()
end)

function BossBarSlot:SelectPalette(def, is_work)
    if is_work or (def ~= nil and def.is_deciduous_monster) then
        return PALETTES.work
    elseif def ~= nil and def.tier == "major" then
        return PALETTES.major
    end
    return PALETTES.mini
end

function BossBarSlot:SetBarFillGeometry(cur_pct, trail_pct)
    cur_pct = math.min(1, math.max(0, cur_pct or 0))
    trail_pct = math.min(1, math.max(cur_pct, trail_pct or cur_pct))

    local cur_w = self.bar_w * cur_pct
    if cur_w <= 0.5 then
        self.hp_fill:Hide()
        self.hp_highlight:Hide()
    else
        self.hp_fill:Show()
        self.hp_fill:SetSize(cur_w, self.bar_h)
        self.hp_fill:SetPosition(self.bar_left + cur_w * 0.5, 0, 0)

        self.hp_highlight:Show()
        self.hp_highlight:SetSize(cur_w, self.highlight_h)
        self.hp_highlight:SetPosition(self.bar_left + cur_w * 0.5, (self.bar_h - self.highlight_h) * 0.5, 0)
    end

    local trail_w = self.bar_w * trail_pct
    if trail_w <= cur_w + 0.5 then
        self.trail_fill:Hide()
    else
        self.trail_fill:Show()
        self.trail_fill:SetSize(trail_w, self.bar_h)
        self.trail_fill:SetPosition(self.bar_left + trail_w * 0.5, 0, 0)
    end
end

function BossBarSlot:UpdateTexts(name_str, hp_str)
    if self._cached_name ~= name_str then
        self._cached_name = name_str
        self.name_text:SetString(name_str)
        self.name_shadow:SetString(name_str)
        local nw = select(1, self.name_text:GetRegionSize()) or 64
        local left_pad = self.is_secondary and 18 or 24
        local nx = self.bar_left + left_pad + nw * 0.5
        self.name_text:SetPosition(nx, self.header_y, 0)
        self.name_shadow:SetPosition(nx + 1.5, self.header_y - 1.5, 0)
    end

    if self._cached_hp_str ~= hp_str then
        self._cached_hp_str = hp_str
        self.hp_text:SetString(hp_str)
        self.hp_shadow:SetString(hp_str)
        local hw = select(1, self.hp_text:GetRegionSize()) or 80
        local hx = self.bar_right - 4 - hw * 0.5
        self.hp_text:SetPosition(hx, self.header_y, 0)
        self.hp_shadow:SetPosition(hx + 1.5, self.header_y - 1.5, 0)
    end
end

function BossBarSlot:ApplyVisuals(alpha)
    local p = self.palette or PALETTES.major

    self.header_bg:SetTint(16 / 255, 11 / 255, 9 / 255, 0.56 * alpha)
    self.shadow:SetTint(0, 0, 0, 0.42 * alpha)
    self.outer_ink:SetTint(22 / 255, 15 / 255, 11 / 255, 0.96 * alpha)
    self.rim:SetTint(p.rim[1], p.rim[2], p.rim[3], 0.95 * alpha)
    self.inner_ink:SetTint(26 / 255, 16 / 255, 13 / 255, alpha)
    self.track:SetTint(36 / 255, 17 / 255, 17 / 255, 0.96 * alpha)
    self.trail_fill:SetTint(p.trail[1], p.trail[2], p.trail[3], 0.92 * alpha)
    self.hp_fill:SetTint(p.fill[1], p.fill[2], p.fill[3], alpha)
    self.hp_highlight:SetTint(p.highlight[1], p.highlight[2], p.highlight[3], 0.55 * alpha)

    for _, tick in ipairs(self.ticks) do
        tick:SetTint(16 / 255, 10 / 255, 8 / 255, 0.40 * alpha)
    end

    local flash_a = 0
    if self.flash_timer > 0 then
        flash_a = (self.flash_timer / HIT_FLASH_SEC) * 0.34 * alpha
    end
    self.hit_flash:SetTint(1, 244 / 255, 212 / 255, flash_a)

    self.icon:SetTint(1, 1, 1, alpha)
    if self.icon_bump > 0 then
        local s = 1 + 0.12 * (self.icon_bump / HIT_FLASH_SEC)
        self.icon:SetSize(self.icon_sz * s, self.icon_sz * s)
    else
        self.icon:SetSize(self.icon_sz, self.icon_sz)
    end

    self.name_shadow:SetColour(14 / 255, 10 / 255, 8 / 255, 0.9 * alpha)
    self.name_text:SetColour(p.name[1], p.name[2], p.name[3], alpha)

    self.hp_shadow:SetColour(14 / 255, 10 / 255, 8 / 255, 0.9 * alpha)
    if self.is_defeated then
        self.hp_text:SetColour(255 / 255, 218 / 255, 106 / 255, alpha)
    else
        self.hp_text:SetColour(p.hp[1], p.hp[2], p.hp[3], alpha)
    end
end

-- 绑定当前槽位显示的 Boss（切换新 Boss 时无缝重置残影，同一 Boss 保持平滑过渡）
function BossBarSlot:BindBoss(inst, def)
    if inst == nil or def == nil then
        if not self.is_defeated then
            self.want_visible = false
        end
        return
    end

    local is_new = (self.target_inst ~= inst)
    self.target_inst = inst
    self.target_def = def
    self.is_defeated = false
    self.defeated_timer = 0
    self.want_visible = true

    if self._cached_icon ~= def.icon then
        self._cached_icon = def.icon
        self.icon:SetTexture(BOSS_ATLAS, def.icon)
    end

    local vital = BossTrackerCore.GetBossVitalInfo(inst, def)
    local is_work = vital ~= nil and vital.is_work or (def.is_deciduous_monster == true)
    self.palette = self:SelectPalette(def, is_work)

    if vital ~= nil then
        self.last_max = vital.max
        self.last_is_work = vital.is_work
        if is_new then
            self.cur_pct = vital.pct
            self.trail_pct = vital.pct
            self.trail_hold = 0
            self.flash_timer = 0
            self.icon_bump = 0
        elseif vital.pct < self.cur_pct - 0.0005 then
            self.cur_pct = vital.pct
            self.trail_hold = TRAIL_HOLD_SEC
            self.flash_timer = HIT_FLASH_SEC
            self.icon_bump = HIT_FLASH_SEC
        else
            self.cur_pct = vital.pct
            if self.trail_pct < self.cur_pct then
                self.trail_pct = self.cur_pct
            end
        end

        local pct_int = math.floor(vital.pct * 100 + 0.5)
        local hp_str
        if vital.is_work then
            hp_str = vital.text
        else
            hp_str = vital.text .. "  (" .. tostring(pct_int) .. "%)"
        end
        self:UpdateTexts(def.name or "Boss", hp_str)
    else
        self:UpdateTexts(def.name or "Boss", "")
    end

    self:SetBarFillGeometry(self.cur_pct, self.trail_pct)
    if self.alpha > 0 then
        self:ApplyVisuals(self.alpha)
    end
    if not self.shown then
        self:Show()
    end
end

-- 当前展示中的 Boss 被击败：将血条归零、保留残影缓降并短暂显示「已击败」
function BossBarSlot:NotifyDefeated(inst)
    if self.target_inst ~= inst or self.alpha <= 0.01 then
        return false
    end
    self.is_defeated = true
    self.defeated_timer = DEFEATED_HOLD_SEC
    self.want_visible = true
    self.cur_pct = 0
    self.trail_hold = 0.18
    self.flash_timer = HIT_FLASH_SEC
    self.icon_bump = HIT_FLASH_SEC

    local name = (self.target_def ~= nil and self.target_def.name) or "Boss"
    local label = self.last_is_work and "已砍倒" or ("已击败  0 / " .. FormatInt(self.last_max))
    self:UpdateTexts(name, label)
    self:SetBarFillGeometry(0, self.trail_pct)
    return true
end

function BossBarSlot:Tick(dt)
    -- 1. 若绑定活体 Boss，实时读取最新血量（防止非事件型掉血如毒/火/毒桦栗树砍伐漏刷新）
    if self.want_visible and not self.is_defeated and self.target_inst ~= nil then
        local vital = BossTrackerCore.GetBossVitalInfo(self.target_inst, self.target_def)
        if vital ~= nil then
            self.last_max = vital.max
            self.last_is_work = vital.is_work
            if vital.pct < self.cur_pct - 0.0005 then
                self.cur_pct = vital.pct
                self.trail_hold = TRAIL_HOLD_SEC
                self.flash_timer = HIT_FLASH_SEC
                self.icon_bump = HIT_FLASH_SEC
            elseif vital.pct > self.cur_pct + 0.0005 then
                self.cur_pct = vital.pct
                if self.trail_pct < self.cur_pct then
                    self.trail_pct = self.cur_pct
                end
            end

            local pct_int = math.floor(vital.pct * 100 + 0.5)
            local hp_str = vital.is_work and vital.text or (vital.text .. "  (" .. tostring(pct_int) .. "%)")
            self:UpdateTexts((self.target_def ~= nil and self.target_def.name) or "Boss", hp_str)
        end
    end

    -- 2. 击败展示倒计时
    if self.is_defeated then
        self.defeated_timer = self.defeated_timer - dt
        if self.defeated_timer <= 0 then
            self.is_defeated = false
            self.want_visible = false
        end
    end

    -- 3. 残影回缩动画
    if self.trail_pct > self.cur_pct then
        if self.trail_hold > 0 then
            self.trail_hold = math.max(0, self.trail_hold - dt)
        else
            local diff = self.trail_pct - self.cur_pct
            local speed = math.max(0.45, diff * 3.8)
            self.trail_pct = math.max(self.cur_pct, self.trail_pct - speed * dt)
        end
    else
        self.trail_pct = self.cur_pct
    end

    -- 4. 受击微闪与徽章轻弹
    if self.flash_timer > 0 then
        self.flash_timer = math.max(0, self.flash_timer - dt)
    end
    if self.icon_bump > 0 then
        self.icon_bump = math.max(0, self.icon_bump - dt)
    end

    -- 5. 淡入 / 淡出透明动画
    if self.want_visible then
        self.alpha = math.min(1, self.alpha + FADE_IN_SPEED * dt)
    else
        self.alpha = math.max(0, self.alpha - FADE_OUT_SPEED * dt)
    end

    if self.alpha <= 0.001 and not self.want_visible then
        self.alpha = 0
        self.target_inst = nil
        self.target_def = nil
        self:Hide()
        return false
    end

    if not self.shown then
        self:Show()
    end
    self:SetBarFillGeometry(self.cur_pct, self.trail_pct)
    self:ApplyVisuals(self.alpha)
    return true
end

-- 顶层 Boss 血条容器（管理主/副双血条，并在全部淡出后彻底 StopUpdating）
local BossHealthBarWidget = Class(Widget, function(self)
    Widget._ctor(self, "QoLBossHealthBarWidget")

    self.primary_bar = self:AddChild(BossBarSlot(false))
    self.primary_bar:SetPosition(0, -50, 0)

    self.secondary_bar = self:AddChild(BossBarSlot(true))
    self.secondary_bar:SetPosition(0, -108, 0)

    self._updating = false
    self:Hide()
end)

function BossHealthBarWidget:EnsureUpdating()
    if not self.shown then
        self:Show()
    end
    if not self._updating then
        self._updating = true
        self:StartUpdating()
    end
end

-- 由 boss_health_bar 控制器推送排序后的前 1~2 只接战 Boss
function BossHealthBarWidget:SetActiveBosses(primary_entry, secondary_entry)
    local need_update = false

    -- 若主槽位正在展示「已击败」且此时没有新 Boss 顶替，保留击败缓隐动画
    if primary_entry ~= nil then
        self.primary_bar:BindBoss(primary_entry.inst, primary_entry.def)
        need_update = true
    elseif not self.primary_bar.is_defeated then
        self.primary_bar:BindBoss(nil, nil)
    end

    if secondary_entry ~= nil then
        self.secondary_bar:BindBoss(secondary_entry.inst, secondary_entry.def)
        need_update = true
    elseif not self.secondary_bar.is_defeated then
        self.secondary_bar:BindBoss(nil, nil)
    end

    if need_update or self.primary_bar.shown or self.secondary_bar.shown then
        self:EnsureUpdating()
    end
end

function BossHealthBarWidget:NotifyBossDefeated(inst)
    local hit_primary = self.primary_bar:NotifyDefeated(inst)
    local hit_secondary = self.secondary_bar:NotifyDefeated(inst)
    if hit_primary or hit_secondary then
        self:EnsureUpdating()
    end
end

function BossHealthBarWidget:OnUpdate(dt)
    if type(dt) ~= "number" or dt <= 0 then
        dt = 1 / 30
    elseif dt > 0.1 then
        dt = 0.1
    end

    local p_alive = self.primary_bar:Tick(dt)
    local s_alive = self.secondary_bar:Tick(dt)

    if not p_alive and not s_alive then
        self._updating = false
        self:StopUpdating()
        self:Hide()
    end
end

return BossHealthBarWidget
