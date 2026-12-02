-- ============================================================================
-- 大地图 Boss 实时位置浮层（BossMapOverlay）
-- 挂载在 MapScreen 上（位于 MapPinOverlay 弹窗之下），负责：
--   1. 通过共享 MapCoordCore 将当前世界存活 Boss 的世界坐标投影到大地图屏幕坐标，
--      穿透战争迷雾全图实时可见（完美支持缩放、左键拖拽、WASD 平移、Q/E 旋转与视角回正）。
--   2. 渲染 18 种 Boss 专属徽章图标（大 Boss 红金圆徽 / 精英小 Boss 橙铜八角徽），
--      支持名称与实时血量条标签（常驻名称悬停血量 / 常驻名称血量 / 仅悬停 / 仅图标）。
--   3. 当当前世界存在存活 Boss 时，在左上角低调显示存活 Boss 摘要提示，方便缩放查找；
--      全部控件 SetClickable(false)，零干扰地图拖拽与右键插旗。
-- ============================================================================

local Widget = require "widgets/widget"
local Image = require "widgets/image"
local Text = require "widgets/text"
local MapCoordCore = require "map_coord_core"
local BossMapIcons = require "boss_map_icons"

local BOSS_ATLAS = BossMapIcons.ATLAS

local MAJOR_ICON_SIZE = 40
local MAJOR_ICON_HOVER_SIZE = 46
local MINI_ICON_SIZE = 34
local MINI_ICON_HOVER_SIZE = 40
local HIT_RADIUS_PX = 24

local HP_BAR_MIN_WIDTH = 72
local HP_BAR_HEIGHT = 5

local function FormatNumber(n)
    if type(n) ~= "number" then
        return "0"
    end
    return tostring(math.max(0, math.floor(n + 0.5)))
end

-- 读取 Boss 实时血量信息（或毒桦栗树剩余砍伐次数）
local function GetBossVitalInfo(inst, def)
    if inst == nil or not inst:IsValid() then
        return nil
    end

    if def ~= nil and def.is_deciduous_monster then
        local workable = inst.components ~= nil and inst.components.workable or nil
        local left = workable ~= nil and workable.workleft or nil
        if type(left) == "number" and left > 0 then
            local max_chops = TUNING and TUNING.DECIDUOUS_CHOPS_MONSTER or 12
            if type(max_chops) ~= "number" or max_chops <= 0 then
                max_chops = 12
            end
            local pct = math.min(1, math.max(0, left / max_chops))
            return {
                text = "砍伐 " .. FormatNumber(left) .. "/" .. FormatNumber(max_chops),
                pct = pct,
                is_work = true,
            }
        end
        return nil
    end

    local health = inst.components ~= nil and inst.components.health or nil
    if health == nil then
        return nil
    end

    local cur = health.currenthealth or 0
    local max = health.maxhealth or 0
    if max <= 0 then
        return nil
    end
    local pct = math.min(1, math.max(0, cur / max))
    return {
        text = FormatNumber(cur) .. " / " .. FormatNumber(max),
        pct = pct,
        is_work = false,
    }
end

-- 单个 Boss 地图标记控件（徽章图标 + 悬停高光圈 + 名称/血量胶囊）
local BossMarkerItem = Class(Widget, function(self, def)
    Widget._ctor(self, "QoLBossMarkerItem")

    self.def = def
    self.is_major = (def ~= nil and def.tier == "major")

    -- 悬停光晕底框
    self.hover_glow = self:AddChild(Image("images/global.xml", "square.tex"))
    self.hover_glow:SetSize(self.is_major and 50 or 44, self.is_major and 50 or 44)
    if self.is_major then
        self.hover_glow:SetTint(255 / 255, 204 / 255, 92 / 255, 0.24)
    else
        self.hover_glow:SetTint(232 / 255, 162 / 255, 78 / 255, 0.22)
    end
    self.hover_glow:SetClickable(false)
    self.hover_glow:Hide()

    -- Boss 专属徽章图标
    self.icon = self:AddChild(Image(BOSS_ATLAS, def.icon))
    local base_sz = self.is_major and MAJOR_ICON_SIZE or MINI_ICON_SIZE
    self.icon:SetSize(base_sz, base_sz)
    self.icon:SetClickable(false)

    -- 下方名称与血量胶囊
    self.label_root = self:AddChild(Widget("BossLabelRoot"))
    self.label_root:SetPosition(0, self.is_major and -29 or -26, 0)

    self.border = self.label_root:AddChild(Image("images/global.xml", "square.tex"))
    self.border:SetClickable(false)

    self.bg = self.label_root:AddChild(Image("images/global.xml", "square.tex"))
    self.bg:SetTint(20 / 255, 14 / 255, 12 / 255, 0.88)
    self.bg:SetClickable(false)

    self.accent_bar = self.label_root:AddChild(Image("images/global.xml", "square.tex"))
    if self.is_major then
        self.accent_bar:SetTint(222 / 255, 58 / 255, 52 / 255, 1)
    else
        self.accent_bar:SetTint(224 / 255, 140 / 255, 52 / 255, 1)
    end
    self.accent_bar:SetClickable(false)

    self.name_text = self.label_root:AddChild(Text(UIFONT, 19))
    if self.is_major then
        self.name_text:SetColour(255 / 255, 240 / 255, 206 / 255, 1)
    else
        self.name_text:SetColour(242 / 255, 228 / 255, 202 / 255, 1)
    end
    self.name_text:SetHAlign(ANCHOR_MIDDLE)
    self.name_text:SetVAlign(ANCHOR_MIDDLE)
    self.name_text:SetClickable(false)

    self.hp_text = self.label_root:AddChild(Text(UIFONT, 15))
    self.hp_text:SetColour(236 / 255, 186 / 255, 174 / 255, 0.96)
    self.hp_text:SetHAlign(ANCHOR_MIDDLE)
    self.hp_text:SetVAlign(ANCHOR_MIDDLE)
    self.hp_text:SetClickable(false)
    self.hp_text:Hide()

    self.hp_track = self.label_root:AddChild(Image("images/global.xml", "square.tex"))
    self.hp_track:SetTint(54 / 255, 24 / 255, 22 / 255, 0.95)
    self.hp_track:SetClickable(false)
    self.hp_track:Hide()

    self.hp_fill = self.label_root:AddChild(Image("images/global.xml", "square.tex"))
    self.hp_fill:SetClickable(false)
    self.hp_fill:Hide()

    self._cached_key = nil
    self._cached_hover = nil
end)

function BossMarkerItem:UpdateState(inst, show_name, show_hp, is_hovered)
    if self._cached_hover ~= is_hovered then
        self._cached_hover = is_hovered
        if is_hovered then
            self.hover_glow:Show()
            local sz = self.is_major and MAJOR_ICON_HOVER_SIZE or MINI_ICON_HOVER_SIZE
            self.icon:SetSize(sz, sz)
        else
            self.hover_glow:Hide()
            local sz = self.is_major and MAJOR_ICON_SIZE or MINI_ICON_SIZE
            self.icon:SetSize(sz, sz)
        end
    end

    if not show_name then
        self.label_root:Hide()
        return
    end

    self.label_root:Show()
    local vital = show_hp and GetBossVitalInfo(inst, self.def) or nil
    local hp_str = vital ~= nil and vital.text or ""
    local pct_bucket = vital ~= nil and math.floor(vital.pct * 100 + 0.5) or -1
    local layout_key = (self.def.name or "") .. "|" .. hp_str .. "|" .. tostring(pct_bucket)

    if self._cached_key ~= layout_key then
        self._cached_key = layout_key

        self.name_text:SetString(self.def.name or "Boss")
        local nw, nh = self.name_text:GetRegionSize()
        nw = math.max(36, nw or 44)
        nh = math.max(17, nh or 19)

        if vital ~= nil then
            self.hp_text:Show()
            self.hp_text:SetString(hp_str)
            local hw, hh = self.hp_text:GetRegionSize()
            hw = math.max(HP_BAR_MIN_WIDTH, hw or HP_BAR_MIN_WIDTH)
            hh = math.max(13, hh or 14)

            local content_w = math.max(nw, hw, HP_BAR_MIN_WIDTH)
            local box_w = content_w + 20
            local box_h = nh + hh + HP_BAR_HEIGHT + 13

            self.border:SetSize(box_w + 2, box_h + 2)
            self.bg:SetSize(box_w, box_h)
            self.accent_bar:SetSize(4, box_h - 4)
            self.accent_bar:SetPosition(-box_w * 0.5 + 4, 0, 0)

            -- 垂直排布：上行名称、中行血量数字、底行血量进度条
            local top_y = box_h * 0.5
            self.name_text:SetPosition(3, top_y - 4 - nh * 0.5, 0)
            self.hp_text:SetPosition(3, top_y - 6 - nh - hh * 0.5, 0)

            local bar_w = content_w + 4
            local bar_y = -box_h * 0.5 + 4 + HP_BAR_HEIGHT * 0.5
            self.hp_track:Show()
            self.hp_track:SetSize(bar_w, HP_BAR_HEIGHT)
            self.hp_track:SetPosition(3, bar_y, 0)

            local fill_w = math.max(2, bar_w * vital.pct)
            self.hp_fill:Show()
            self.hp_fill:SetSize(fill_w, HP_BAR_HEIGHT)
            self.hp_fill:SetPosition(3 - (bar_w - fill_w) * 0.5, bar_y, 0)
            if vital.is_work then
                self.hp_fill:SetTint(176 / 255, 114 / 255, 224 / 255, 1)
            elseif self.is_major then
                self.hp_fill:SetTint(222 / 255, 58 / 255, 50 / 255, 1)
            else
                self.hp_fill:SetTint(232 / 255, 146 / 255, 48 / 255, 1)
            end

            -- 胶囊变高后略微下移，保持顶边紧贴徽章底缘
            local base_off = self.is_major and -22 or -19
            self.label_root:SetPosition(0, base_off - box_h * 0.5, 0)
        else
            self.hp_text:Hide()
            self.hp_track:Hide()
            self.hp_fill:Hide()

            local box_w = nw + 18
            local box_h = nh + 6

            self.border:SetSize(box_w + 2, box_h + 2)
            self.bg:SetSize(box_w, box_h)
            self.accent_bar:SetSize(4, box_h - 4)
            self.accent_bar:SetPosition(-box_w * 0.5 + 4, 0, 0)
            self.name_text:SetPosition(3, 0, 0)

            local base_off = self.is_major and -22 or -19
            self.label_root:SetPosition(0, base_off - box_h * 0.5, 0)
        end
    end

    if is_hovered then
        self.border:SetTint(252 / 255, 214 / 255, 112 / 255, 0.98)
    elseif self.is_major then
        self.border:SetTint(214 / 255, 168 / 255, 80 / 255, 0.86)
    else
        self.border:SetTint(176 / 255, 120 / 255, 64 / 255, 0.82)
    end
end

local BossMapOverlay = Class(Widget, function(self, map_widget, config)
    Widget._ctor(self, "QoLBossMapOverlay")

    self.map_widget = map_widget
    self.config = config or {}
    self.label_mode = self.config.label_mode or "name_hover_hp"

    -- 与 MapPinOverlay 一致：左下角像素 1:1 坐标系
    self:SetHAnchor(ANCHOR_LEFT)
    self:SetVAnchor(ANCHOR_BOTTOM)

    self.markers_root = self:AddChild(Widget("BossMarkersRoot"))
    self.marker_widgets = {}

    -- 左上角轻量 Boss 存活摘要条（仅当前世界存在存活 Boss 时显示，绝不遮挡顶部标点提示与右下按钮）
    self.summary_root = self:AddChild(Widget("BossSummaryRoot"))
    self.summary_border = self.summary_root:AddChild(Image("images/global.xml", "square.tex"))
    self.summary_border:SetTint(198 / 255, 148 / 255, 72 / 255, 0.78)
    self.summary_border:SetClickable(false)

    self.summary_bg = self.summary_root:AddChild(Image("images/global.xml", "square.tex"))
    self.summary_bg:SetTint(22 / 255, 14 / 255, 12 / 255, 0.78)
    self.summary_bg:SetClickable(false)

    self.summary_bar = self.summary_root:AddChild(Image("images/global.xml", "square.tex"))
    self.summary_bar:SetTint(222 / 255, 58 / 255, 52 / 255, 1)
    self.summary_bar:SetClickable(false)

    self.summary_text = self.summary_root:AddChild(Text(UIFONT, 18))
    self.summary_text:SetColour(250 / 255, 232 / 255, 198 / 255, 0.96)
    self.summary_text:SetHAlign(ANCHOR_MIDDLE)
    self.summary_text:SetVAlign(ANCHOR_MIDDLE)
    self.summary_text:SetClickable(false)

    self.summary_root:Hide()
    self._cached_summary = nil
end)

function BossMapOverlay:UpdateSummary(bosses, sw, sh)
    local count = #bosses
    if count == 0 then
        self.summary_root:Hide()
        return
    end

    -- 汇总当前世界存活 Boss 名称（大 Boss 优先，同名自动合并为「名称×N」，最多列 4 类）
    local major_order, major_counts = {}, {}
    local mini_order, mini_counts = {}, {}
    for _, entry in ipairs(bosses) do
        local name = entry.def.name or "Boss"
        if entry.def.tier == "major" then
            if major_counts[name] == nil then
                major_counts[name] = 1
                table.insert(major_order, name)
            else
                major_counts[name] = major_counts[name] + 1
            end
        else
            if mini_counts[name] == nil then
                mini_counts[name] = 1
                table.insert(mini_order, name)
            else
                mini_counts[name] = mini_counts[name] + 1
            end
        end
    end

    local shown_parts = {}
    local max_groups = 4
    local total_groups = #major_order + #mini_order
    for _, n in ipairs(major_order) do
        if #shown_parts < max_groups then
            local c = major_counts[n]
            table.insert(shown_parts, c > 1 and (n .. "×" .. tostring(c)) or n)
        end
    end
    for _, n in ipairs(mini_order) do
        if #shown_parts < max_groups then
            local c = mini_counts[n]
            table.insert(shown_parts, c > 1 and (n .. "×" .. tostring(c)) or n)
        end
    end

    local summary_str = "当前地图 Boss (" .. tostring(count) .. ")：" .. table.concat(shown_parts, " · ")
    if total_groups > #shown_parts then
        summary_str = summary_str .. " 等"
    end

    if self._cached_summary ~= summary_str then
        self._cached_summary = summary_str
        self.summary_text:SetString(summary_str)
        local tw, th = self.summary_text:GetRegionSize()
        tw = math.max(120, tw or 160)
        th = math.max(18, th or 18)

        local box_w = tw + 22
        local box_h = th + 10
        self.summary_border:SetSize(box_w + 2, box_h + 2)
        self.summary_bg:SetSize(box_w, box_h)
        self.summary_bar:SetSize(4, box_h - 4)
        self.summary_bar:SetPosition(-box_w * 0.5 + 4, 0, 0)
        self.summary_text:SetPosition(4, 0, 0)
        self._summary_half_w = box_w * 0.5
    end

    self.summary_root:Show()
    self.summary_root:SetPosition(18 + (self._summary_half_w or 90), sh - 24, 0)
end

function BossMapOverlay:Refresh()
    if MapCoordCore.IsInHamletInterior() then
        self.markers_root:Hide()
        self.summary_root:Hide()
        return
    end

    local p = MapCoordCore.GetProjectionParams(self.map_widget)
    if p == nil then
        self.markers_root:Hide()
        self.summary_root:Hide()
        return
    end

    local bosses = BossMapIcons.GetActiveBosses()
    self:UpdateSummary(bosses, p.sw, p.sh)

    if #bosses == 0 then
        self.markers_root:Hide()
        for inst, item in pairs(self.marker_widgets) do
            item:Kill()
            self.marker_widgets[inst] = nil
        end
        return
    end

    self.markers_root:Show()

    -- 若标点命名弹窗正在打开，抑制悬停高亮，避免隔空触发底层提示
    local pin_dialog_open = self.map_widget ~= nil
        and self.map_widget._qol_pin_overlay ~= nil
        and self.map_widget._qol_pin_overlay.IsDialogOpen ~= nil
        and self.map_widget._qol_pin_overlay:IsDialogOpen()

    local mouse_pos = (not pin_dialog_open and TheInput ~= nil) and TheInput:GetScreenPosition() or nil

    -- 预先投影屏幕坐标并确定最近悬停目标
    local projected = {}
    local hovered_inst = nil
    local best_dsq = HIT_RADIUS_PX * HIT_RADIUS_PX
    local margin = 90

    for _, entry in ipairs(bosses) do
        local inst = entry.inst
        local wx, _, wz = inst.Transform:GetWorldPosition()
        local sx, sy = MapCoordCore.WorldToScreen(self.map_widget, wx, wz, p)
        local in_bounds = sx ~= nil
            and sx >= -margin and sx <= p.sw + margin
            and sy >= -margin and sy <= p.sh + margin

        projected[inst] = {
            def = entry.def,
            sx = sx,
            sy = sy,
            in_bounds = in_bounds,
        }

        if in_bounds and mouse_pos ~= nil then
            local dx = mouse_pos.x - sx
            local dy = mouse_pos.y - sy
            local dsq = dx * dx + dy * dy
            if dsq <= best_dsq then
                best_dsq = dsq
                hovered_inst = inst
            end
        end
    end

    local active_set = {}
    local hovered_widget = nil

    for _, entry in ipairs(bosses) do
        local inst = entry.inst
        local info = projected[inst]
        active_set[inst] = true

        local item = self.marker_widgets[inst]
        if item == nil then
            item = self.markers_root:AddChild(BossMarkerItem(entry.def))
            self.marker_widgets[inst] = item
        end

        if info.in_bounds then
            local is_hovered = (hovered_inst == inst)
            local show_name = false
            local show_hp = false

            if self.label_mode == "always_hp" then
                show_name = true
                show_hp = true
            elseif self.label_mode == "name_hover_hp" then
                show_name = true
                show_hp = is_hovered
            elseif self.label_mode == "hover" then
                show_name = is_hovered
                show_hp = is_hovered
            else
                -- "icon_only"
                show_name = false
                show_hp = false
            end

            item:Show()
            item:SetPosition(info.sx, info.sy, 0)
            item:UpdateState(inst, show_name, show_hp, is_hovered)

            if is_hovered then
                hovered_widget = item
            end
        else
            item:Hide()
        end
    end

    if hovered_widget ~= nil then
        hovered_widget:MoveToFront()
    end

    -- 清理已死亡或移除 Boss 的 UI 控件
    for inst, item in pairs(self.marker_widgets) do
        if not active_set[inst] then
            item:Kill()
            self.marker_widgets[inst] = nil
        end
    end
end

return BossMapOverlay
