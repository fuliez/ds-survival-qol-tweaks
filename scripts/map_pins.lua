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

    local MapCoordCore = GLOBAL.require("map_coord_core")
    local MapPinOverlay = GLOBAL.require("widgets/map_pin_overlay")

    -- 1. 给全 DLC 世界实体挂载标点数据持久化组件
    for _, prefab in ipairs(WORLD_PREFABS) do
        env.AddPrefabPostInit(prefab, function(inst)
            if inst ~= nil and inst.components ~= nil and inst.components.qol_mappins == nil then
                inst:AddComponent("qol_mappins")
            end
        end)
    end

    -- 2. 注册共享 MapWidget 平移追踪 Hook（幂等，与 boss_map_icons 共享）
    MapCoordCore.EnsureHook(env)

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
            MapCoordCore.ResetPan(scr.minimap)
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
                if scr._qol_boss_overlay ~= nil and scr._qol_boss_overlay.Refresh ~= nil then
                    scr._qol_boss_overlay:Refresh()
                end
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
