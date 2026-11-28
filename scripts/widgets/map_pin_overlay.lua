-- ============================================================================
-- 大地图标点交互浮层（MapPinOverlay）
-- 挂载在 MapScreen 上，负责：
--   1. 单机版 MiniMap 世界坐标 <-> 屏幕像素坐标的严格互逆双向换算（支持缩放/拖动/Q&E旋转）
--   2. 在大地图原生小旗子下方渲染清晰的名称标签（支持常驻显示或仅鼠标悬停显示）
--   3. 鼠标悬停命中高亮与右键菜单分发（空白处右键新建、已有标点右键编辑/改色/删除）
--   4. 自动在哈姆雷特室内地图隐藏与停用
-- ============================================================================

local Widget = require "widgets/widget"
local Image = require "widgets/image"
local Text = require "widgets/text"
local QoLMapPins = require "components/qol_mappins"
local MapPinDialog = require "widgets/map_pin_dialog"

-- 单机版 MiniMap 渲染比例常数（zoom = 1 时每世界单位对应的屏幕像素）
local MAP_PIXEL_SCALE = 4.5
local HIT_RADIUS_PX = 26
local LABEL_OFFSET_Y = -22

local function IsInHamletInterior()
    local world = GetWorld and GetWorld() or nil
    if world ~= nil and world.components ~= nil and world.components.interiorspawner ~= nil then
        local spawner = world.components.interiorspawner
        if spawner.IsInInterior ~= nil and spawner:IsInInterior() then
            return true
        end
    end
    return false
end

local function GetPinManager()
    local world = GetWorld and GetWorld() or nil
    if world == nil or world.components == nil then
        return nil
    end
    if world.components.qol_mappins == nil then
        world:AddComponent("qol_mappins")
    end
    return world.components.qol_mappins
end

-- 单个标点的轻量名称标签 + 悬停指示圈
local PinLabelItem = Class(Widget, function(self)
    Widget._ctor(self, "QoLPinLabelItem")

    -- 悬停命中提示圈（瞄准已有标点时微亮提示可右键编辑/删除）
    self.hover_ring = self:AddChild(Image("images/global.xml", "square.tex"))
    self.hover_ring:SetSize(28, 28)
    self.hover_ring:SetPosition(0, 6, 0)
    self.hover_ring:SetTint(255 / 255, 224 / 255, 130 / 255, 0.28)
    self.hover_ring:SetClickable(false)
    self.hover_ring:Hide()

    -- 名称胶囊底框（深色半透明，在草地/雪地/沙漠/黑夜地图均清晰可读）
    self.label_root = self:AddChild(Widget("LabelRoot"))
    self.label_root:SetPosition(0, LABEL_OFFSET_Y, 0)

    self.border = self.label_root:AddChild(Image("images/global.xml", "square.tex"))
    self.border:SetTint(146 / 255, 118 / 255, 80 / 255, 0.85)
    self.border:SetClickable(false)

    self.bg = self.label_root:AddChild(Image("images/global.xml", "square.tex"))
    self.bg:SetTint(20 / 255, 16 / 255, 13 / 255, 0.84)
    self.bg:SetClickable(false)

    -- 左侧颜色小标条
    self.color_bar = self.label_root:AddChild(Image("images/global.xml", "square.tex"))
    self.color_bar:SetClickable(false)

    self.text = self.label_root:AddChild(Text(UIFONT, 20))
    self.text:SetColour(245 / 255, 236 / 255, 214 / 255, 1)
    self.text:SetHAlign(ANCHOR_MIDDLE)
    self.text:SetVAlign(ANCHOR_MIDDLE)
    self.text:SetClickable(false)
end)

function PinLabelItem:UpdateContent(pin, show_label, is_hovered)
    if is_hovered then
        self.hover_ring:Show()
    else
        self.hover_ring:Hide()
    end

    local has_name = pin.name ~= nil and pin.name ~= ""
    if not has_name or not show_label then
        self.label_root:Hide()
        return
    end

    self.label_root:Show()
    if self._cached_name ~= pin.name or self._cached_color ~= pin.color then
        self._cached_name = pin.name
        self._cached_color = pin.color

        self.text:SetString(pin.name)
        local tw, th = self.text:GetRegionSize()
        tw = math.max(32, (tw or 40))
        th = math.max(18, (th or 20))

        local box_w = tw + 18
        local box_h = th + 6
        self.border:SetSize(box_w + 2, box_h + 2)
        self.bg:SetSize(box_w, box_h)

        local cdef = QoLMapPins.GetColorDef(pin.color)
        local r, g, b, a = cdef.rgba[1], cdef.rgba[2], cdef.rgba[3], cdef.rgba[4]
        self.color_bar:SetSize(4, box_h - 4)
        self.color_bar:SetPosition(-box_w * 0.5 + 4, 0, 0)
        self.color_bar:SetTint(r, g, b, a)
        self.text:SetPosition(3, 0, 0)
    end

    if is_hovered then
        self.border:SetTint(244 / 255, 210 / 255, 120 / 255, 0.98)
    else
        self.border:SetTint(146 / 255, 118 / 255, 80 / 255, 0.8)
    end
end

local MapPinOverlay = Class(Widget, function(self, map_widget, config)
    Widget._ctor(self, "QoLMapPinOverlay")

    self.map_widget = map_widget
    self.config = config or {}
    self.label_mode = self.config.label_mode or "always" -- "always" | "hover"

    -- 使用与屏幕像素 1:1 对应的左下角坐标系
    self:SetHAnchor(ANCHOR_LEFT)
    self:SetVAnchor(ANCHOR_BOTTOM)

    self.labels_root = self:AddChild(Widget("PinLabelsRoot"))
    self.label_widgets = {}
    self.hovered_pin_id = nil

    -- 顶部极简操作提示条（鼠标打开地图时低调提醒操作方式）
    self.hint_root = self:AddChild(Widget("PinHintRoot"))
    self.hint_bg = self.hint_root:AddChild(Image("images/global.xml", "square.tex"))
    self.hint_bg:SetSize(330, 26)
    self.hint_bg:SetTint(20 / 255, 16 / 255, 13 / 255, 0.68)
    self.hint_bg:SetClickable(false)

    self.hint_text = self.hint_root:AddChild(Text(UIFONT, 18))
    self.hint_text:SetString("地图标点：右键空白处插旗 · 右键旗帜编辑/删除")
    self.hint_text:SetColour(226 / 255, 206 / 255, 170 / 255, 0.92)
    self.hint_text:SetClickable(false)

    -- 标点新建/编辑弹窗（传入用户配置的预设标签）
    self.dialog = self:AddChild(MapPinDialog(
        function(payload) self:OnDialogConfirm(payload) end,
        function(pin_id) self:OnDialogDelete(pin_id) end,
        nil,
        self.config.preset_labels
    ))
end)

function MapPinOverlay:IsDialogOpen()
    return self.dialog ~= nil and self.dialog:IsOpen()
end

function MapPinOverlay:IsEditingText()
    return self.dialog ~= nil and self.dialog:IsEditingText()
end

function MapPinOverlay:CloseDialog()
    if self.dialog ~= nil then
        self.dialog:Close()
    end
end

-- 获取当前大地图坐标系状态（玩家位置、世界平移偏移、缩放、相机朝向正余弦）
function MapPinOverlay:GetMapProjectionParams()
    local player = GetPlayer and GetPlayer() or nil
    if player == nil or not player:IsValid() or self.map_widget == nil or self.map_widget.minimap == nil then
        return nil
    end

    local px, _, pz = player.Transform:GetWorldPosition()
    local pan_wx = self.map_widget._qol_pan_wx or 0
    local pan_wz = self.map_widget._qol_pan_wz or 0

    local zoom = self.map_widget.minimap:GetZoom() or 1
    if zoom <= 0.01 then
        zoom = 0.01
    end

    local heading = 45
    if TheCamera ~= nil and TheCamera.GetHeading ~= nil then
        heading = TheCamera:GetHeading()
    end
    local rad = heading * math.pi / 180
    local cos_h = math.cos(rad)
    local sin_h = math.sin(rad)

    local sw, sh = TheSim:GetScreenSize()
    return {
        cx_world = px + pan_wx,
        cz_world = pz + pan_wz,
        zoom = zoom,
        cos_h = cos_h,
        sin_h = sin_h,
        sw = sw,
        sh = sh,
    }
end

-- 世界坐标 (wx, wz) -> 屏幕像素坐标 (sx, sy)
function MapPinOverlay:WorldToScreen(wx, wz, p)
    p = p or self:GetMapProjectionParams()
    if p == nil then
        return nil, nil
    end
    local dwx = wx - p.cx_world
    local dwz = wz - p.cz_world

    -- 屏幕正右 u_right = (-sin_h, +cos_h), 屏幕正上 u_up = (-cos_h, -sin_h)
    local right_world = dwx * (-p.sin_h) + dwz * p.cos_h
    local up_world = dwx * (-p.cos_h) + dwz * (-p.sin_h)

    local scale = MAP_PIXEL_SCALE / p.zoom
    local sx = p.sw * 0.5 + right_world * scale
    local sy = p.sh * 0.5 + up_world * scale
    return sx, sy
end

-- 屏幕像素坐标 (sx, sy) -> 世界坐标 (wx, wz)
function MapPinOverlay:ScreenToWorld(sx, sy, p)
    p = p or self:GetMapProjectionParams()
    if p == nil then
        return nil, nil
    end
    local inv_scale = p.zoom / MAP_PIXEL_SCALE
    local right_world = (sx - p.sw * 0.5) * inv_scale
    local up_world = (sy - p.sh * 0.5) * inv_scale

    local wx = p.cx_world + right_world * (-p.sin_h) + up_world * (-p.cos_h)
    local wz = p.cz_world + right_world * p.cos_h + up_world * (-p.sin_h)
    return wx, wz
end

-- 查找离屏幕坐标 (mx, my) 最近且在命中半径内的标点
function MapPinOverlay:FindPinAtScreenPos(mx, my, p)
    local mgr = GetPinManager()
    if mgr == nil then
        return nil
    end
    p = p or self:GetMapProjectionParams()
    if p == nil then
        return nil
    end

    local best_pin = nil
    local best_dist_sq = HIT_RADIUS_PX * HIT_RADIUS_PX

    for _, pin in ipairs(mgr:GetPins()) do
        local sx, sy = self:WorldToScreen(pin.x, pin.z, p)
        if sx ~= nil then
            -- 旗帜图标锚点略偏旗杆中部上方 (+6px) 手感更贴合视觉重心
            local dx = mx - sx
            local dy = my - (sy + 6)
            local dsq = dx * dx + dy * dy
            if dsq <= best_dist_sq then
                best_dist_sq = dsq
                best_pin = pin
            end
        end
    end

    return best_pin
end

function MapPinOverlay:Refresh()
    if IsInHamletInterior() then
        self.labels_root:Hide()
        self.hint_root:Hide()
        if self:IsDialogOpen() then
            self:CloseDialog()
        end
        return
    end

    self.labels_root:Show()
    local p = self:GetMapProjectionParams()
    if p == nil then
        return
    end

    -- 顶部操作提示条定位
    if TheInput:ControllerAttached() then
        self.hint_root:Hide()
    else
        self.hint_root:Show()
        self.hint_root:SetPosition(p.sw * 0.5, p.sh - 24, 0)
    end

    local mgr = GetPinManager()
    if mgr == nil then
        return
    end

    local mouse_pos = TheInput:GetScreenPosition()
    local hovered_pin = nil
    if not self:IsDialogOpen() and mouse_pos ~= nil then
        hovered_pin = self:FindPinAtScreenPos(mouse_pos.x, mouse_pos.y, p)
    end
    self.hovered_pin_id = hovered_pin and hovered_pin.id or nil

    local active_ids = {}
    local pins = mgr:GetPins()
    local margin = 80

    for _, pin in ipairs(pins) do
        active_ids[pin.id] = true
        local item = self.label_widgets[pin.id]
        if item == nil then
            item = self.labels_root:AddChild(PinLabelItem())
            self.label_widgets[pin.id] = item
        end

        local sx, sy = self:WorldToScreen(pin.x, pin.z, p)
        if sx ~= nil and sx >= -margin and sx <= p.sw + margin and sy >= -margin and sy <= p.sh + margin then
            item:Show()
            item:SetPosition(sx, sy, 0)
            local is_hovered = (self.hovered_pin_id == pin.id)
            local show_label = (self.label_mode == "always") or is_hovered
            item:UpdateContent(pin, show_label, is_hovered)
        else
            item:Hide()
        end
    end

    -- 清理已删除标点的 UI 控件
    for id, item in pairs(self.label_widgets) do
        if not active_ids[id] then
            item:Kill()
            self.label_widgets[id] = nil
        end
    end
end

function MapPinOverlay:HandleRightClick()
    if IsInHamletInterior() or TheInput:ControllerAttached() then
        return false
    end

    local mgr = GetPinManager()
    if mgr == nil then
        return false
    end

    local mp = TheInput:GetScreenPosition()
    if mp == nil then
        return false
    end

    local p = self:GetMapProjectionParams()
    if p == nil then
        return false
    end

    local hit_pin = self:FindPinAtScreenPos(mp.x, mp.y, p)
    if hit_pin ~= nil then
        self.dialog:OpenEdit(hit_pin, mp)
        return true
    end

    local wx, wz = self:ScreenToWorld(mp.x, mp.y, p)
    if wx ~= nil and wz ~= nil then
        self.dialog:OpenCreate(wx, wz, mgr:GetLastColor(), mp)
        return true
    end

    return false
end

function MapPinOverlay:OnDialogConfirm(payload)
    local mgr = GetPinManager()
    if mgr == nil or payload == nil then
        return
    end
    if payload.mode == "edit" and payload.id ~= nil then
        mgr:UpdatePin(payload.id, payload.color, payload.name)
    else
        mgr:AddPin(payload.x, payload.z, payload.color, payload.name)
    end
    self:Refresh()
end

function MapPinOverlay:OnDialogDelete(pin_id)
    local mgr = GetPinManager()
    if mgr == nil or pin_id == nil then
        return
    end
    mgr:RemovePin(pin_id)
    self:Refresh()
end

return MapPinOverlay
