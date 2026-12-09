-- ============================================================================
-- 大地图切斯特眼骨与宠物箱召唤物位置浮层（EyeboneMapOverlay）
-- 挂载在 MapScreen 上（位于 MapPinOverlay 弹窗之下），负责：
--   1. 通过共享 MapCoordCore 将当前世界的切斯特眼骨、海难鱼骨、哈姆雷特鸟箱砂囊石/鸟箱蛋
--      坐标实时投影至大地图屏幕坐标，穿透战争迷雾清晰可见（完美兼容缩放/拖拽/旋转/视角回正）。
--   2. 渲染专属 64x64 羊皮金框徽章与紧凑中文名称胶囊（含箱内/包内/船舱状态提示），
--      全控件 SetClickable(false)，零干扰地图拖拽与右键小旗子标点。
-- ============================================================================

local Widget = require "widgets/widget"
local Image = require "widgets/image"
local Text = require "widgets/text"
local MapCoordCore = require "map_coord_core"
local EyeboneMapIcons = require "eyebone_map_icons"

local ATLAS = EyeboneMapIcons.ATLAS

local ICON_SIZE = 38
local ICON_HOVER_SIZE = 44
local HIT_RADIUS_PX = 24

local EyeboneMarkerItem = Class(Widget, function(self, icon_name)
    Widget._ctor(self, "QoLEyeboneMarkerItem")

    -- 悬停柔光底框
    self.hover_glow = self:AddChild(Image("images/global.xml", "square.tex"))
    self.hover_glow:SetSize(48, 48)
    self.hover_glow:SetTint(255 / 255, 224 / 255, 130 / 255, 0.24)
    self.hover_glow:SetClickable(false)
    self.hover_glow:Hide()

    -- 徽章图标
    self.icon = self:AddChild(Image(ATLAS, icon_name))
    self.icon:SetSize(ICON_SIZE, ICON_SIZE)
    self.icon:SetClickable(false)

    -- 下方紧凑名称胶囊
    self.label_root = self:AddChild(Widget("EyeboneLabelRoot"))
    self.label_root:SetPosition(0, -32, 0)

    self.border = self.label_root:AddChild(Image("images/global.xml", "square.tex"))
    self.border:SetClickable(false)

    self.bg = self.label_root:AddChild(Image("images/global.xml", "square.tex"))
    self.bg:SetTint(20 / 255, 16 / 255, 12 / 255, 0.88)
    self.bg:SetClickable(false)

    self.accent_bar = self.label_root:AddChild(Image("images/global.xml", "square.tex"))
    self.accent_bar:SetClickable(false)

    self.name_text = self.label_root:AddChild(Text(UIFONT, 18))
    self.name_text:SetColour(255 / 255, 244 / 255, 212 / 255, 1)
    self.name_text:SetHAlign(ANCHOR_MIDDLE)
    self.name_text:SetVAlign(ANCHOR_MIDDLE)
    self.name_text:SetClickable(false)

    self._cached_icon = icon_name
    self._cached_label = nil
    self._cached_hover = nil
end)

function EyeboneMarkerItem:UpdateState(entry, is_hovered)
    local icon_changed = (self._cached_icon ~= entry.icon)
    if icon_changed then
        self._cached_icon = entry.icon
        self.icon:SetTexture(ATLAS, entry.icon)
    end

    if self._cached_hover ~= is_hovered or icon_changed then
        self._cached_hover = is_hovered
        if is_hovered then
            self.hover_glow:Show()
            self.icon:SetSize(ICON_HOVER_SIZE, ICON_HOVER_SIZE)
        else
            self.hover_glow:Hide()
            self.icon:SetSize(ICON_SIZE, ICON_SIZE)
        end
    end

    local label = entry.label or "切斯特眼骨"
    if self._cached_label ~= label then
        self._cached_label = label
        self.name_text:SetString(label)
        local nw, nh = self.name_text:GetRegionSize()
        nw = math.max(44, nw or 60)
        nh = math.max(16, nh or 18)

        local box_w = nw + 18
        local box_h = nh + 6
        self.border:SetSize(box_w + 2, box_h + 2)
        self.bg:SetSize(box_w, box_h)
        self.accent_bar:SetSize(4, box_h - 4)
        self.accent_bar:SetPosition(-box_w * 0.5 + 4, 0, 0)
        self.name_text:SetPosition(3, 0, 0)
        self.label_root:SetPosition(0, -21 - box_h * 0.5, 0)
    end

    local accent = entry.accent
    if accent ~= nil then
        self.accent_bar:SetTint(accent[1], accent[2], accent[3], accent[4] or 1)
    end

    if is_hovered then
        self.border:SetTint(255 / 255, 224 / 255, 128 / 255, 0.98)
    elseif accent ~= nil then
        self.border:SetTint(accent[1], accent[2], accent[3], 0.86)
    else
        self.border:SetTint(222 / 255, 182 / 255, 92 / 255, 0.86)
    end
end

local EyeboneMapOverlay = Class(Widget, function(self, map_widget)
    Widget._ctor(self, "QoLEyeboneMapOverlay")

    self.map_widget = map_widget

    -- 与 MapPinOverlay / BossMapOverlay 一致：左下角像素 1:1 坐标系
    self:SetHAnchor(ANCHOR_LEFT)
    self:SetVAnchor(ANCHOR_BOTTOM)

    self.markers_root = self:AddChild(Widget("EyeboneMarkersRoot"))
    self.marker_widgets = {}
end)

function EyeboneMapOverlay:Refresh()
    if MapCoordCore.IsInHamletInterior() then
        self.markers_root:Hide()
        return
    end

    local p = MapCoordCore.GetProjectionParams(self.map_widget)
    if p == nil then
        self.markers_root:Hide()
        return
    end

    local entries = EyeboneMapIcons.GetActiveEntries()
    if #entries == 0 then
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

    local projected = {}
    local hovered_inst = nil
    local best_dsq = HIT_RADIUS_PX * HIT_RADIUS_PX
    local margin = 90

    for _, entry in ipairs(entries) do
        local sx, sy = MapCoordCore.WorldToScreen(self.map_widget, entry.wx, entry.wz, p)
        local in_bounds = sx ~= nil
            and sx >= -margin and sx <= p.sw + margin
            and sy >= -margin and sy <= p.sh + margin

        projected[entry.inst] = {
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
                hovered_inst = entry.inst
            end
        end
    end

    local active_set = {}
    local hovered_widget = nil

    for _, entry in ipairs(entries) do
        local inst = entry.inst
        local info = projected[inst]
        active_set[inst] = true

        local item = self.marker_widgets[inst]
        if item == nil then
            item = self.markers_root:AddChild(EyeboneMarkerItem(entry.icon))
            self.marker_widgets[inst] = item
        end

        if info.in_bounds then
            local is_hovered = (hovered_inst == inst)
            item:Show()
            item:SetPosition(info.sx, info.sy, 0)
            item:UpdateState(entry, is_hovered)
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

    for inst, item in pairs(self.marker_widgets) do
        if not active_set[inst] then
            item:Kill()
            self.marker_widgets[inst] = nil
        end
    end
end

return EyeboneMapOverlay
