-- ============================================================================
-- 模块 4：大地图右键小旗子标点系统入口
-- 负责：
--   1. 在全版本所有世界 Prefab 上挂载 qol_mappins 持久化组件
--   2. Hook MapWidget 精确追踪大地图世界平移偏移（兼容鼠标拖拽与 WASD 平移）
--   3. Hook MapScreen 挂载 MapPinOverlay 与右键弹窗，严格隔离输入框按键与地图热键
-- ============================================================================

local MapPins = {}

local WORLD_PREFABS = {
    "world",
    "forest",
    "cave",
    "shipwrecked",
    "volcanolevel",
    "porkland",
}

local function ResetMapPan(mw)
    mw._qol_pan_wx = 0
    mw._qol_pan_wz = 0
end

-- 将 MapWidget:Offset(dx, dy) 累积转换为世界坐标中心偏移 (pan_wx, pan_wz)
-- 数学依据：
--   屏幕正右 u_right = (-sin_h, +cos_h), 屏幕正上 u_up = (-cos_h, -sin_h)
--   地图画面移动 (+dx, +dy) => 屏幕中心对应世界点移动 (-dx * zoom) * u_right + (-dy * zoom) * u_up
local function AccumulateMapPan(mw, dx, dy, GLOBAL)
    if mw == nil or mw.minimap == nil then
        return
    end
    if dx == 0 and dy == 0 then
        return
    end

    local zoom = mw.minimap:GetZoom() or 1
    local heading = 45
    if GLOBAL.TheCamera ~= nil and GLOBAL.TheCamera.GetHeading ~= nil then
        heading = GLOBAL.TheCamera:GetHeading()
    end
    local rad = heading * math.pi / 180
    local cos_h = math.cos(rad)
    local sin_h = math.sin(rad)

    mw._qol_pan_wx = (mw._qol_pan_wx or 0) + zoom * (dx * sin_h + dy * cos_h)
    mw._qol_pan_wz = (mw._qol_pan_wz or 0) + zoom * (-dx * cos_h + dy * sin_h)
end

function MapPins.Init(env, opts)
    local GLOBAL = env.GLOBAL
    local TheInput = GLOBAL.TheInput
    local CONTROL_PRIMARY = GLOBAL.CONTROL_PRIMARY
    local CONTROL_SECONDARY = GLOBAL.CONTROL_SECONDARY
    local CONTROL_ACCEPT = GLOBAL.CONTROL_ACCEPT
    local CONTROL_CANCEL = GLOBAL.CONTROL_CANCEL
    local CONTROL_MAP = GLOBAL.CONTROL_MAP

    local label_mode = "always"
    local preset_labels = nil
    if type(opts) == "table" then
        label_mode = opts.label_mode or "always"
        preset_labels = opts.preset_labels
    elseif type(opts) == "string" then
        label_mode = opts
    end

    local MapPinOverlay = GLOBAL.require("widgets/map_pin_overlay")

    -- 1. 给全 DLC 世界实体挂载标点数据持久化组件
    for _, prefab in ipairs(WORLD_PREFABS) do
        env.AddPrefabPostInit(prefab, function(inst)
            if inst ~= nil and inst.components ~= nil and inst.components.qol_mappins == nil then
                inst:AddComponent("qol_mappins")
            end
        end)
    end

    -- 2. Hook MapWidget：统一捕获拖拽与 WASD 平移，并在弹窗打开时锁住背景拖拽
    env.AddClassPostConstruct("widgets/mapwidget", function(self)
        ResetMapPan(self)

        local old_offset = self.Offset
        self.Offset = function(mw, dx, dy, ...)
            AccumulateMapPan(mw, dx or 0, dy or 0, GLOBAL)
            return old_offset(mw, dx, dy, ...)
        end

        local old_onshow = self.OnShow
        self.OnShow = function(mw, ...)
            ResetMapPan(mw)
            return old_onshow(mw, ...)
        end

        local old_onhide = self.OnHide
        self.OnHide = function(mw, ...)
            mw.lastpos = nil
            return old_onhide(mw, ...)
        end

        -- 覆写 OnUpdate：鼠标左键拖拽统一走 mw:Offset(dx, dy)，且弹窗打开时禁止误拖地图
        self.OnUpdate = function(mw, dt)
            if not mw.shown then
                return
            end
            if mw._qol_pin_overlay ~= nil and mw._qol_pin_overlay:IsDialogOpen() then
                mw.lastpos = nil
                return
            end
            if TheInput:IsControlPressed(CONTROL_PRIMARY) then
                local pos = TheInput:GetScreenPosition()
                if mw.lastpos ~= nil then
                    local scale = 0.25
                    local dx = scale * (pos.x - mw.lastpos.x)
                    local dy = scale * (pos.y - mw.lastpos.y)
                    mw:Offset(dx, dy)
                end
                mw.lastpos = pos
            else
                mw.lastpos = nil
            end
        end
    end)

    -- 3. Hook MapScreen：挂接浮层与右键弹窗，完整接管按键与鼠标交互
    env.AddClassPostConstruct("screens/mapscreen", function(self)
        if self.minimap == nil then
            return
        end

        local overlay = self:AddChild(MapPinOverlay(self.minimap, {
            label_mode = label_mode,
            preset_labels = preset_labels,
        }))
        self._qol_pin_overlay = overlay
        self.minimap._qol_pin_overlay = overlay

        -- 打开/关闭大地图时重置状态与刷新
        local old_become_active = self.OnBecomeActive
        self.OnBecomeActive = function(scr, ...)
            ResetMapPan(scr.minimap)
            local ret = old_become_active(scr, ...)
            overlay:CloseDialog()
            overlay:Refresh()
            return ret
        end

        local old_become_inactive = self.OnBecomeInactive
        self.OnBecomeInactive = function(scr, ...)
            overlay:CloseDialog()
            return old_become_inactive(scr, ...)
        end

        -- 每帧同步名称标签与悬停状态；弹窗打开时驱动长按退格并屏蔽 WASD 平移与按键缩放
        local old_onupdate = self.OnUpdate
        self.OnUpdate = function(scr, dt, ...)
            if overlay:IsDialogOpen() then
                overlay.dialog:OnDialogUpdate(dt)
            else
                old_onupdate(scr, dt, ...)
            end
            overlay:Refresh()
        end

        -- 键盘文字输入显式路由给输入框，确保打字与退格 100% 稳定
        local old_ontextinput = self.OnTextInput
        self.OnTextInput = function(scr, text, ...)
            if overlay:IsDialogOpen() and overlay.dialog:HandleTextInput(text) then
                return true
            end
            if old_ontextinput ~= nil then
                return old_ontextinput(scr, text, ...)
            end
            return false
        end

        local old_onrawkey = self.OnRawKey
        self.OnRawKey = function(scr, key, down, ...)
            if overlay:IsDialogOpen() then
                if key == GLOBAL.KEY_ESCAPE then
                    if not down then
                        overlay:CloseDialog()
                    end
                    return true
                end
                if overlay.dialog:HandleRawKey(key, down) then
                    return true
                end
            end
            if old_onrawkey ~= nil then
                return old_onrawkey(scr, key, down, ...)
            end
            return false
        end

        -- 鼠标与手柄控制拦截
        local old_oncontrol = self.OnControl
        self.OnControl = function(scr, control, down, ...)
            if overlay:IsDialogOpen() then
                -- ESC / 返回键优先关闭弹窗而不关闭大地图
                if control == CONTROL_CANCEL then
                    if not down then
                        overlay:CloseDialog()
                    end
                    return true
                end

                -- 鼠标点弹窗外：左键关闭弹窗并吞掉；右键直接关闭并在新位置重开
                if down and (control == CONTROL_ACCEPT or control == CONTROL_PRIMARY or control == CONTROL_SECONDARY) then
                    local mp = TheInput:GetScreenPosition()
                    if mp ~= nil and not overlay.dialog:IsPointInside(mp.x, mp.y) then
                        overlay:CloseDialog()
                        if control == CONTROL_SECONDARY then
                            overlay:HandleRightClick()
                        end
                        return true
                    end
                end

                -- 弹窗内部按钮/输入框先由 Screen 基类路由处理
                if scr._base.OnControl(scr, control, down) then
                    return true
                end

                -- 弹窗打开期间禁止地图关闭键(M/Tab)、旋转键(Q/E)与滚轮缩放穿透到背景地图
                if control == CONTROL_MAP
                    or control == GLOBAL.CONTROL_ROTATE_LEFT
                    or control == GLOBAL.CONTROL_ROTATE_RIGHT
                    or control == GLOBAL.CONTROL_MAP_ZOOM_IN
                    or control == GLOBAL.CONTROL_MAP_ZOOM_OUT
                then
                    return true
                end

                return false
            end

            -- 弹窗未打开时：先让原版右下角地图按钮响应，再处理大地图右键标点
            if down and control == CONTROL_SECONDARY then
                if overlay:HandleRightClick() then
                    return true
                end
            end

            return old_oncontrol(scr, control, down, ...)
        end
    end)
end

return MapPins
