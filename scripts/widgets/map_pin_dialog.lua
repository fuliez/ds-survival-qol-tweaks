-- ============================================================================
-- 饥荒手绘风格大地图标点编辑面板（MapPinDialog）
-- 功能：
--   - 支持新建标点与编辑/删除已有标点
--   - 8 色手绘小旗子图标可视化选择
--   - 稳健输入框：鼠标移出不掉焦点、UTF-8 逐字精准退格（支持长按连删）、回车直接确认
--   - 最多 12 个可在 Mod 配置界面自由定制的中文预设标签，支持「替换 / 追加」拼接模式
--   - 自动适配 HUD 缩放与屏幕边缘防溢出定位
-- ============================================================================

local Widget = require "widgets/widget"
local Button = require "widgets/button"
local Image = require "widgets/image"
local ImageButton = require "widgets/imagebutton"
local Text = require "widgets/text"
local TextEdit = require "widgets/textedit"
local QoLMapPins = require "components/qol_mappins"

local PIN_ATLAS = "images/map_pins.xml"

local PANEL_W = 348
local PANEL_H = 324
local PAD_X = 16
local SCREEN_MARGIN = 14
local MAX_TEXT_BYTES = 36

local BACKSPACE_INITIAL_DELAY = 0.38
local BACKSPACE_REPEAT_INTERVAL = 0.055

local FALLBACK_PRESETS = {
    "基地", "猪王", "牛群", "矿区",
    "Boss", "虫洞", "洞口", "齿轮",
    "沼泽", "资源", "危险", "传送",
}

-- 安全删除字符串末尾一个完整的 UTF-8 字符（绝不截断半个汉字导致乱码）
local function RemoveLastUtf8Char(str)
    if type(str) ~= "string" then
        return ""
    end
    local len = #str
    if len == 0 then
        return ""
    end
    local i = len
    while i > 1 do
        local b = string.byte(str, i)
        -- UTF-8 多字节续字节范围为 0x80..0xBF (128..191)
        if b >= 128 and b <= 191 then
            i = i - 1
        else
            break
        end
    end
    return string.sub(str, 1, i - 1)
end

local MapPinDialog = Class(Widget, function(self, on_confirm, on_delete, on_close, preset_labels)
    Widget._ctor(self, "QoLMapPinDialog")

    self.on_confirm = on_confirm
    self.on_delete = on_delete
    self.on_close = on_close

    self.is_open = false
    self.mode = "create" -- "create" | "edit"
    self.target_pin_id = nil
    self.target_wx = 0
    self.target_wz = 0
    self.selected_color = "red"
    self.input_text = ""
    self.append_mode = false -- false: 点击预设标签替换；true: 点击预设标签追加拼接

    -- Backspace 长按连删状态
    self.bs_held = false
    self.bs_timer = 0

    local presets = preset_labels
    if type(presets) ~= "table" then
        presets = FALLBACK_PRESETS
    end
    self.preset_labels = presets

    local has_presets = #self.preset_labels > 0
    local preset_rows = has_presets and math.ceil(math.min(#self.preset_labels, 12) / 4) or 0
    local panel_h = has_presets and (224 + preset_rows * 32) or 212
    if panel_h > PANEL_H then
        panel_h = PANEL_H
    end

    self.panel_w = PANEL_W
    self.panel_h = panel_h

    -- 与 TheInput:GetScreenPosition() 一致的左下角屏幕坐标系
    self:SetHAnchor(ANCHOR_LEFT)
    self:SetVAnchor(ANCHOR_BOTTOM)

    self.panel = self:AddChild(Widget("PinDialogPanel"))

    -- 外层柔和阴影
    self.shadow = self.panel:AddChild(Image("images/global.xml", "square.tex"))
    self.shadow:SetSize(PANEL_W + 10, panel_h + 10)
    self.shadow:SetPosition(4, -4, 0)
    self.shadow:SetTint(0, 0, 0, 0.5)
    self.shadow:SetClickable(false)

    -- 复古暗金外边框
    self.border = self.panel:AddChild(Image("images/global.xml", "square.tex"))
    self.border:SetSize(PANEL_W + 4, panel_h + 4)
    self.border:SetTint(146 / 255, 118 / 255, 80 / 255, 0.96)

    -- 深木褐底板
    self.bg = self.panel:AddChild(Image("images/global.xml", "square.tex"))
    self.bg:SetSize(PANEL_W, panel_h)
    self.bg:SetTint(28 / 255, 22 / 255, 17 / 255, 0.96)

    local top_y = panel_h * 0.5

    -- 顶部标题
    self.title = self.panel:AddChild(Text(UIFONT, 26))
    self.title:SetColour(240 / 255, 214 / 255, 166 / 255, 1)
    self.title:SetPosition(0, top_y - 22, 0)
    self.title:SetRegionSize(PANEL_W - PAD_X * 2, 30)
    self.title:SetHAlign(ANCHOR_MIDDLE)
    self.title:SetVAlign(ANCHOR_MIDDLE)

    -- 分割线
    self.divider = self.panel:AddChild(Image("images/global.xml", "square.tex"))
    self.divider:SetSize(PANEL_W - PAD_X * 2, 2)
    self.divider:SetPosition(0, top_y - 40, 0)
    self.divider:SetTint(146 / 255, 118 / 255, 80 / 255, 0.6)
    self.divider:SetClickable(false)

    -- 1. 颜色选择区（8 色小旗子，1 行 8 列）
    local color_label = self.panel:AddChild(Text(UIFONT, 19))
    color_label:SetString("旗帜颜色")
    color_label:SetColour(198 / 255, 178 / 255, 142 / 255, 1)
    color_label:SetPosition(-PANEL_W * 0.5 + PAD_X + 36, top_y - 58, 0)
    color_label:SetHAlign(ANCHOR_LEFT)

    self.color_buttons = {}
    self.color_highlights = {}
    local colors = QoLMapPins.COLORS
    local col_span = (PANEL_W - PAD_X * 2) / #colors
    local start_cx = -PANEL_W * 0.5 + PAD_X + col_span * 0.5
    local color_y = top_y - 88

    for idx, cdef in ipairs(colors) do
        local cx = start_cx + (idx - 1) * col_span

        local hl = self.panel:AddChild(Image("images/global.xml", "square.tex"))
        hl:SetSize(36, 36)
        hl:SetPosition(cx, color_y, 0)
        hl:SetTint(244 / 255, 210 / 255, 120 / 255, 0.92)
        hl:SetClickable(false)
        hl:Hide()
        self.color_highlights[cdef.id] = hl

        local slot_bg = self.panel:AddChild(Image("images/global.xml", "square.tex"))
        slot_bg:SetSize(32, 32)
        slot_bg:SetPosition(cx, color_y, 0)
        slot_bg:SetTint(46 / 255, 38 / 255, 30 / 255, 0.95)
        slot_bg:SetClickable(false)

        local btn = self.panel:AddChild(ImageButton(PIN_ATLAS, cdef.icon, cdef.icon, cdef.icon))
        btn:SetPosition(cx, color_y, 0)
        btn:SetScale(0.46, 0.46, 1)
        btn:SetTooltip(cdef.label .. "色旗帜")
        btn:SetOnClick(function()
            self:SelectColor(cdef.id)
        end)
        self.color_buttons[cdef.id] = btn
    end

    -- 2. 名称输入框（直接敲英数、Backspace 逐字删、右上角支持切换「替换/追加」拼接模式）
    local name_label = self.panel:AddChild(Text(UIFONT, 18))
    name_label:SetString("标点名称（英数直输 / 预设中文可配）")
    name_label:SetColour(198 / 255, 178 / 255, 142 / 255, 1)
    name_label:SetPosition(-36, top_y - 120, 0)
    name_label:SetRegionSize(PANEL_W - PAD_X * 2 - 76, 22)
    name_label:SetHAlign(ANCHOR_LEFT)

    self.mode_btn = self:CreateChipButton("点选:替换", 74, 22, function()
        self.append_mode = not self.append_mode
        self:UpdateModeButtonLabel()
    end)
    self.mode_btn:SetPosition(PANEL_W * 0.5 - PAD_X - 37, top_y - 120, 0)
    self.mode_btn:SetTextSize(16)
    self.mode_btn:SetTooltip("切换点击预设标签时是替换名称还是追加拼接")
    if not has_presets then
        self.mode_btn:Hide()
    end

    local input_y = top_y - 148
    local input_w = PANEL_W - PAD_X * 2 - 50
    local input_x = -PANEL_W * 0.5 + PAD_X + input_w * 0.5

    self.input_border = self.panel:AddChild(Image("images/global.xml", "square.tex"))
    self.input_border:SetSize(input_w + 2, 32)
    self.input_border:SetPosition(input_x, input_y, 0)
    self.input_border:SetTint(176 / 255, 142 / 255, 92 / 255, 0.92)
    self.input_border:SetClickable(false)

    self.input_bg = self.panel:AddChild(Image("images/global.xml", "square.tex"))
    self.input_bg:SetSize(input_w, 30)
    self.input_bg:SetPosition(input_x, input_y, 0)
    self.input_bg:SetTint(18 / 255, 14 / 255, 11 / 255, 0.98)
    self.input_bg:SetClickable(false)

    self.name_input = self.panel:AddChild(TextEdit(DEFAULTFONT, 22, ""))
    self.name_input:SetPosition(input_x, input_y, 0)
    self.name_input:SetRegionSize(input_w - 8, 30)
    self.name_input:SetHAlign(ANCHOR_LEFT)
    self.name_input:SetVAlign(ANCHOR_MIDDLE)
    self.name_input:SetColour(245 / 255, 236 / 255, 214 / 255, 1)
    self.name_input:SetTextLengthLimit(MAX_TEXT_BYTES)
    if self.name_input.SetAllowClipboardPaste ~= nil then
        self.name_input:SetAllowClipboardPaste(true)
    end
    -- 关键修复：弹窗打开期间鼠标移到颜色/预设按钮上绝不退出编辑状态
    self.name_input.OnLoseFocus = function(ed)
        Widget.OnLoseFocus(ed)
    end
    self.name_input.OnTextEntered = function()
        self:Confirm()
    end

    -- 清空名称按钮
    self.clear_btn = self:CreateStyledButton("清空", 44, 30, 18, function()
        self:SetInputText("")
    end)
    self.clear_btn:SetPosition(PANEL_W * 0.5 - PAD_X - 22, input_y, 0)

    -- 3. 预设中文标签区（最多 12 个，4 列 × N 行，来源于 Mod 配置或 custom_pin_labels.lua）
    self.preset_buttons = {}
    if has_presets then
        local cols = 4
        local gap_x = 6
        local gap_y = 6
        local chip_w = math.floor((PANEL_W - PAD_X * 2 - (cols - 1) * gap_x) / cols)
        local chip_h = 26
        local grid_start_x = -PANEL_W * 0.5 + PAD_X + chip_w * 0.5
        local grid_start_y = top_y - 186

        local count = math.min(#self.preset_labels, 12)
        for idx = 1, count do
            local label = self.preset_labels[idx]
            local col_i = (idx - 1) % cols
            local row_i = math.floor((idx - 1) / cols)
            local bx = grid_start_x + col_i * (chip_w + gap_x)
            local by = grid_start_y - row_i * (chip_h + gap_y)

            local chip = self:CreateChipButton(label, chip_w, chip_h, function()
                if self.append_mode then
                    local combined = (self.input_text or "") .. label
                    if #combined <= MAX_TEXT_BYTES then
                        self:SetInputText(combined)
                    end
                else
                    self:SetInputText(label)
                end
            end)
            chip:SetPosition(bx, by, 0)
            table.insert(self.preset_buttons, chip)
        end
    end

    -- 4. 底部操作栏（新建：确认 / 取消；编辑：保存 / 删除 / 取消）
    local footer_y = -top_y + 28
    self.confirm_btn = self:CreateStyledButton("确认插旗", 120, 36, 22, function()
        self:Confirm()
    end)
    self.delete_btn = self:CreateStyledButton("删除标点", 96, 36, 21, function()
        self:Delete()
    end)
    self.cancel_btn = self:CreateStyledButton("取消", 96, 36, 22, function()
        self:Close()
    end)

    self.confirm_btn:SetPosition(-64, footer_y, 0)
    self.delete_btn:SetPosition(0, footer_y, 0)
    self.cancel_btn:SetPosition(64, footer_y, 0)
    self.delete_btn:Hide()

    self:Hide()
end)

function MapPinDialog:UpdateModeButtonLabel()
    if self.mode_btn ~= nil then
        self.mode_btn:SetText(self.append_mode and "点选:追加" or "点选:替换")
    end
end

function MapPinDialog:PlayClickSound()
    if TheFrontEnd ~= nil and TheFrontEnd.GetSound ~= nil then
        TheFrontEnd:GetSound():PlaySound("dontstarve/HUD/click_move")
    end
end

function MapPinDialog:CreateStyledButton(label, width, height, font_size, onclick)
    local btn = self.panel:AddChild(ImageButton(
        "images/ui.xml",
        "button_long.tex",
        "button_long_over.tex",
        "button_long_disabled.tex"
    ))
    local bw, bh = btn:GetSize()
    if bw > 0 and bh > 0 then
        btn.image:SetScale(width / bw, height / bh, 1)
    end
    btn:SetFont(BUTTONFONT)
    btn:SetText(label)
    btn:SetTextSize(font_size or 22)
    btn:SetTextColour(25 / 255, 18 / 255, 12 / 255, 1)
    btn:SetTextFocusColour(0, 0, 0, 1)
    btn:SetOnClick(onclick)
    return btn
end

function MapPinDialog:CreateChipButton(label, width, height, onclick)
    local btn = self.panel:AddChild(Button())
    btn.bg = btn:AddChild(Image("images/global.xml", "square.tex"))
    btn.bg:MoveToBack()
    btn.bg:SetSize(width, height)
    btn.bg:SetTint(54 / 255, 44 / 255, 34 / 255, 0.95)
    btn.clickoffset = Vector3(0, -1, 0)

    btn:SetFont(UIFONT)
    btn:SetText(label)
    btn:SetTextSize(19)
    btn:SetTextColour(232 / 255, 214 / 255, 180 / 255, 1)
    btn:SetTextFocusColour(1, 1, 1, 1)

    btn.OnGainFocus = function(b)
        Button.OnGainFocus(b)
        b.bg:SetTint(96 / 255, 76 / 255, 52 / 255, 0.98)
    end
    btn.OnLoseFocus = function(b)
        Button.OnLoseFocus(b)
        b.bg:SetTint(54 / 255, 44 / 255, 34 / 255, 0.95)
    end
    btn:SetOnClick(onclick)
    return btn
end

function MapPinDialog:GetInputText()
    if self.name_input ~= nil then
        local widget_str = nil
        if self.name_input.GetLineEditString ~= nil then
            widget_str = self.name_input:GetLineEditString()
        else
            widget_str = self.name_input:GetString()
        end
        if type(widget_str) == "string" then
            self.input_text = widget_str
        end
    end
    return self.input_text or ""
end

function MapPinDialog:SetInputText(str)
    self.input_text = type(str) == "string" and str or ""
    if self.name_input ~= nil then
        self.name_input:SetString(self.input_text)
        if self.is_open then
            self.name_input.editing = true
            if self.name_input.inst ~= nil and self.name_input.inst.TextWidget ~= nil then
                self.name_input.inst.TextWidget:ShowEditCursor(true)
            end
        end
    end
end

function MapPinDialog:DeleteLastChar()
    local cur = self:GetInputText()
    if #cur > 0 then
        self:SetInputText(RemoveLastUtf8Char(cur))
    end
end

function MapPinDialog:SelectColor(color_id)
    self.selected_color = color_id
    for id, hl in pairs(self.color_highlights) do
        if id == color_id then
            hl:Show()
        else
            hl:Hide()
        end
    end
end

function MapPinDialog:IsOpen()
    return self.is_open and self.shown
end

function MapPinDialog:IsEditingText()
    return self:IsOpen()
end

function MapPinDialog:IsPointInside(x, y)
    if not self:IsOpen() then
        return false
    end
    local pos = self:GetPosition()
    local scale = self:GetScale()
    local sx = (scale and scale.x) or 1
    local sy = (scale and scale.y) or 1
    local half_w = self.panel_w * 0.5 * sx + 6
    local half_h = self.panel_h * 0.5 * sy + 6
    return x >= (pos.x - half_w) and x <= (pos.x + half_w)
        and y >= (pos.y - half_h) and y <= (pos.y + half_h)
end

function MapPinDialog:PositionNearScreenPoint(screen_pos)
    local sw, sh = TheSim:GetScreenSize()
    local hud_scale = (TheFrontEnd and TheFrontEnd.GetHUDScale) and TheFrontEnd:GetHUDScale() or 1
    local ui_scale = math.max(0.75, math.min(1.15, hud_scale))
    self:SetScale(ui_scale, ui_scale, 1)

    local half_w = self.panel_w * 0.5 * ui_scale
    local half_h = self.panel_h * 0.5 * ui_scale

    local mx = (screen_pos and screen_pos.x) or (sw * 0.5)
    local my = (screen_pos and screen_pos.y) or (sh * 0.5)

    local px = mx + half_w + 18
    if px + half_w + SCREEN_MARGIN > sw then
        px = mx - half_w - 18
    end
    local py = my
    px = math.max(half_w + SCREEN_MARGIN, math.min(sw - half_w - SCREEN_MARGIN, px))
    py = math.max(half_h + SCREEN_MARGIN, math.min(sh - half_h - SCREEN_MARGIN, py))

    self:SetPosition(px, py, 0)
end

function MapPinDialog:OpenCreate(wx, wz, default_color, screen_pos)
    self.mode = "create"
    self.target_pin_id = nil
    self.target_wx = wx
    self.target_wz = wz
    self.is_open = true
    self.bs_held = false
    self.bs_timer = 0

    self.title:SetString("新建地图标点")
    self:SelectColor(default_color or "red")
    self:SetInputText("")

    local footer_y = -self.panel_h * 0.5 + 28
    self.confirm_btn.o_pos = nil
    self.cancel_btn.o_pos = nil
    self.delete_btn.o_pos = nil
    self.confirm_btn:SetText("确认插旗")
    self.confirm_btn:SetPosition(-64, footer_y, 0)
    self.cancel_btn:SetPosition(64, footer_y, 0)
    self.delete_btn:Hide()

    self:PositionNearScreenPoint(screen_pos)
    self:Show()
    self:MoveToFront()
    self.name_input:SetEditing(true)
    self:PlayClickSound()
end

function MapPinDialog:OpenEdit(pin, screen_pos)
    if pin == nil then
        return
    end
    self.mode = "edit"
    self.target_pin_id = pin.id
    self.target_wx = pin.x
    self.target_wz = pin.z
    self.is_open = true
    self.bs_held = false
    self.bs_timer = 0

    self.title:SetString("编辑地图标点")
    self:SelectColor(pin.color or "red")
    self:SetInputText(pin.name or "")

    local footer_y = -self.panel_h * 0.5 + 28
    self.confirm_btn.o_pos = nil
    self.cancel_btn.o_pos = nil
    self.delete_btn.o_pos = nil
    self.confirm_btn:SetText("保存")
    self.confirm_btn:SetPosition(-102, footer_y, 0)
    self.delete_btn:SetPosition(4, footer_y, 0)
    self.delete_btn:Show()
    self.cancel_btn:SetPosition(106, footer_y, 0)

    self:PositionNearScreenPoint(screen_pos)
    self:Show()
    self:MoveToFront()
    self.name_input:SetEditing(true)
    self:PlayClickSound()
end

function MapPinDialog:Confirm()
    if not self:IsOpen() then
        return
    end
    local text = self:GetInputText()

    local payload = {
        mode = self.mode,
        id = self.target_pin_id,
        x = self.target_wx,
        z = self.target_wz,
        color = self.selected_color,
        name = text,
    }

    self:Close()
    if TheFrontEnd ~= nil and TheFrontEnd.GetSound ~= nil then
        TheFrontEnd:GetSound():PlaySound("dontstarve/HUD/click_object")
    end
    if self.on_confirm ~= nil then
        self.on_confirm(payload)
    end
end

function MapPinDialog:Delete()
    if not self:IsOpen() or self.target_pin_id == nil then
        return
    end
    local pin_id = self.target_pin_id
    self:Close()
    if TheFrontEnd ~= nil and TheFrontEnd.GetSound ~= nil then
        TheFrontEnd:GetSound():PlaySound("dontstarve/HUD/click_object")
    end
    if self.on_delete ~= nil then
        self.on_delete(pin_id)
    end
end

function MapPinDialog:Close()
    if not self.is_open and not self.shown then
        return
    end
    self.is_open = false
    self.bs_held = false
    self.bs_timer = 0
    if self.name_input ~= nil then
        self.name_input:SetEditing(false)
    end
    self:Hide()
    if self.on_close ~= nil then
        self.on_close()
    end
end

-- 驱动长按 Backspace 连删（由 MapScreen:OnUpdate 调用，暂停期间同样流畅生效）
function MapPinDialog:OnDialogUpdate(dt)
    if not self:IsOpen() then
        self.bs_held = false
        return
    end
    if self.bs_held then
        if not TheInput:IsKeyDown(KEY_BACKSPACE) then
            self.bs_held = false
            return
        end
        self.bs_timer = self.bs_timer - (dt or 0)
        if self.bs_timer <= 0 then
            self:DeleteLastChar()
            self.bs_timer = BACKSPACE_REPEAT_INTERVAL
        end
    end
end

function MapPinDialog:HandleTextInput(text)
    if not self:IsOpen() or type(text) ~= "string" or #text == 0 then
        return false
    end
    -- 过滤退格/回车/控制字符，防止混入文本
    local first_byte = string.byte(text, 1)
    if first_byte ~= nil and (first_byte < 32 or first_byte == 127) then
        return true
    end
    local cur = self:GetInputText()
    if #cur + #text <= MAX_TEXT_BYTES then
        self:SetInputText(cur .. text)
    end
    return true
end

function MapPinDialog:HandleRawKey(key, down)
    if not self:IsOpen() then
        return false
    end

    if key == KEY_ENTER then
        if down then
            self:Confirm()
        end
        return true
    end

    if key == KEY_BACKSPACE then
        if down then
            if not self.bs_held then
                self:DeleteLastChar()
                self.bs_held = true
                self.bs_timer = BACKSPACE_INITIAL_DELAY
            end
        else
            self.bs_held = false
            self.bs_timer = 0
        end
        return true
    end

    if key == KEY_DELETE then
        if down then
            self:DeleteLastChar()
        end
        return true
    end

    -- 仅透传 Ctrl+V 粘贴给底层 TextEdit，其余普通按键由 HandleTextInput 统一处理，彻底杜绝双字或误触发快捷键
    if down and key == KEY_V and TheInput:IsKeyDown(KEY_CTRL) and self.name_input ~= nil then
        self.name_input.editing = true
        self.name_input:OnRawKey(key, down)
        self.input_text = self:GetInputText()
    end
    return true
end

return MapPinDialog
