-- ============================================================================
-- 模块 13：自定义快捷键一键恢复初始视角朝向（45°）
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特，零每帧开销（仅按键瞬间执行单次角度归位）。
--
-- 设计原则：
--   1. 最短路径平滑回正：原版 Q/E 旋转会持续累加 headingtarget（如 495° 或 -315°）；
--      回正前先将当前 heading 沿 360° 整数倍平移至与 45° 相差 [-180°, 180°) 的等价角，
--      保证主画面平滑插值走不超过 180° 的最短弧线，不改当前缩放视距，无原地狂转。
--   2. 鼠标中键 + 键盘全支持：
--      单机版 Input:OnMouseButton 直接转发给 TheFrontEnd:OnMouseButton（不触发 onmousedown），
--      因此统一通过 PlayerHud / MapScreen 的 OnMouseButton 与 OnRawKey 拦截，天然隔离
--      暂停菜单、控制台、死亡弹窗与配置界面；且不依赖易卡死的 ALT/CTRL 修饰键轮询。
--   3. 全 DLC 场景安全保护：
--      - 主画面（未暂停）：平滑过渡回正至 45°；
--      - 大地图界面（暂停态）：立即可视旋转地图朝向至 45°（不扰动镜头距离/偏移），
--        并严格避让大地图小旗子标点弹窗（编辑文字/选色期间绝不误触）；
--      - 自动跳过哈姆雷特室内固定视角（TheCamera.interior）、过场动画（cutscene）与
--        锁定视角（CanControl() == false）。
-- ============================================================================

local CameraReset = {}

local DEFAULT_HEADING = 45

local function NormalizeShortestDiff(angle, target)
    return ((angle - target) % 360 + 540) % 360 - 180
end

local function CanResetCamera(GLOBAL)
    local TheCamera = GLOBAL.rawget(GLOBAL, "TheCamera")
    if TheCamera == nil then
        return nil
    end
    if TheCamera.interior then
        return nil
    end
    if TheCamera.cutscene then
        return nil
    end
    if TheCamera.CanControl ~= nil and not TheCamera:CanControl() then
        return nil
    end
    return TheCamera
end

local function ResetCameraHeading(GLOBAL, instant_for_map)
    local TheCamera = CanResetCamera(GLOBAL)
    if TheCamera == nil then
        return false
    end

    if instant_for_map then
        -- 大地图处于暂停态，FollowCamera:Update 不会推进插值，需即时写入并应用朝向；
        -- 与原版 PlayerController:RotLeft/RotRight 在大地图中的行为一致，且不重置缩放/平移。
        local get_world = GLOBAL.rawget(GLOBAL, "GetWorld")
        local world = type(get_world) == "function" and get_world() or nil
        if world == nil
            or world.minimap == nil
            or world.minimap.MiniMap == nil
            or not world.minimap.MiniMap:IsVisible()
        then
            return false
        end

        if TheCamera.SetHeadingTarget ~= nil then
            TheCamera:SetHeadingTarget(DEFAULT_HEADING)
        else
            TheCamera.headingtarget = DEFAULT_HEADING
        end
        TheCamera.heading = DEFAULT_HEADING

        if TheCamera.Apply ~= nil then
            TheCamera:Apply()
        elseif TheCamera.Snap ~= nil then
            TheCamera:Snap()
        end
        return true
    end

    if TheCamera.paused then
        return false
    end

    -- 主画面未暂停态：将当前 heading 按 360° 整数倍归一化到距 45° 最近的等价角，
    -- 再将 headingtarget 设为 45°，交给 FollowCamera:Update 沿最短弧线平滑插值归位。
    local cur_heading = TheCamera.heading
    if type(cur_heading) ~= "number" then
        if TheCamera.GetHeadingTarget ~= nil then
            cur_heading = TheCamera:GetHeadingTarget()
        else
            cur_heading = TheCamera.headingtarget
        end
    end
    if type(cur_heading) ~= "number" then
        cur_heading = DEFAULT_HEADING
    end

    local diff = NormalizeShortestDiff(cur_heading, DEFAULT_HEADING)
    TheCamera.heading = DEFAULT_HEADING + diff

    if TheCamera.SetHeadingTarget ~= nil then
        TheCamera:SetHeadingTarget(DEFAULT_HEADING)
    else
        TheCamera.headingtarget = DEFAULT_HEADING
    end

    return true
end

local function IsMapPinDialogOpen(scr)
    local overlay = scr ~= nil and scr._qol_pin_overlay or nil
    return overlay ~= nil and overlay.IsDialogOpen ~= nil and overlay:IsDialogOpen()
end

function CameraReset.Init(env, opts)
    local GLOBAL = env.GLOBAL
    local type = GLOBAL.type

    opts = opts or {}
    local key_name = opts.key_name
    if type(key_name) ~= "string" or key_name == "" or key_name == "OFF" then
        return
    end

    local is_mouse_middle = (key_name == "MOUSE_MIDDLE")
    local mouse_button = nil
    local keycode = nil
    local upper_keycode = nil

    if is_mouse_middle then
        mouse_button = GLOBAL.rawget(GLOBAL, "MOUSEBUTTON_MIDDLE")
        if type(mouse_button) ~= "number" then
            mouse_button = 1002
        end
    else
        keycode = GLOBAL.rawget(GLOBAL, "KEY_" .. key_name)
        if type(keycode) ~= "number" then
            return
        end
        -- 兼容极少数虚拟键盘/远程桌面发送大写 ASCII (65..90，constants.lua 中无冲突键码)
        if keycode >= 97 and keycode <= 122 then
            upper_keycode = keycode - 32
        end
    end

    local function MatchesKey(key)
        return key == keycode or (upper_keycode ~= nil and key == upper_keycode)
    end

    -- 1. 主游戏界面（PlayerHud）：最短路径平滑回正
    env.AddClassPostConstruct("screens/playerhud", function(self)
        if is_mouse_middle then
            local old_onmousebutton = self.OnMouseButton
            self.OnMouseButton = function(hud, button, down, x, y, ...)
                if type(old_onmousebutton) == "function" and old_onmousebutton(hud, button, down, x, y, ...) then
                    return true
                end

                if down and button == mouse_button and hud.shown then
                    local is_paused_fn = GLOBAL.rawget(GLOBAL, "IsPaused")
                    if type(is_paused_fn) == "function" and is_paused_fn() then
                        return false
                    end
                    if ResetCameraHeading(GLOBAL, false) then
                        return true
                    end
                end

                return false
            end
        else
            local old_onrawkey = self.OnRawKey
            self.OnRawKey = function(hud, key, down, ...)
                if type(old_onrawkey) == "function" and old_onrawkey(hud, key, down, ...) then
                    return true
                end

                if down and MatchesKey(key) and hud.shown then
                    local is_paused_fn = GLOBAL.rawget(GLOBAL, "IsPaused")
                    if type(is_paused_fn) == "function" and is_paused_fn() then
                        return false
                    end
                    if ResetCameraHeading(GLOBAL, false) then
                        return true
                    end
                end

                return false
            end
        end
    end)

    -- 2. 大地图界面（MapScreen）：支持在大地图内一键回正朝向，并避让标点命名弹窗
    env.AddClassPostConstruct("screens/mapscreen", function(self)
        if is_mouse_middle then
            local old_onmousebutton = self.OnMouseButton
            self.OnMouseButton = function(scr, button, down, x, y, ...)
                if type(old_onmousebutton) == "function" and old_onmousebutton(scr, button, down, x, y, ...) then
                    return true
                end

                if down and button == mouse_button and scr.shown then
                    if IsMapPinDialogOpen(scr) then
                        return false
                    end
                    if ResetCameraHeading(GLOBAL, true) then
                        if scr._qol_pin_overlay ~= nil and scr._qol_pin_overlay.Refresh ~= nil then
                            scr._qol_pin_overlay:Refresh()
                        end
                        if scr._qol_boss_overlay ~= nil and scr._qol_boss_overlay.Refresh ~= nil then
                            scr._qol_boss_overlay:Refresh()
                        end
                        if scr._qol_eyebone_overlay ~= nil and scr._qol_eyebone_overlay.Refresh ~= nil then
                            scr._qol_eyebone_overlay:Refresh()
                        end
                        return true
                    end
                end

                return false
            end
        else
            local old_onrawkey = self.OnRawKey
            self.OnRawKey = function(scr, key, down, ...)
                if type(old_onrawkey) == "function" and old_onrawkey(scr, key, down, ...) then
                    return true
                end

                if down and MatchesKey(key) and scr.shown then
                    if IsMapPinDialogOpen(scr) then
                        return false
                    end
                    if ResetCameraHeading(GLOBAL, true) then
                        if scr._qol_pin_overlay ~= nil and scr._qol_pin_overlay.Refresh ~= nil then
                            scr._qol_pin_overlay:Refresh()
                        end
                        if scr._qol_boss_overlay ~= nil and scr._qol_boss_overlay.Refresh ~= nil then
                            scr._qol_boss_overlay:Refresh()
                        end
                        if scr._qol_eyebone_overlay ~= nil and scr._qol_eyebone_overlay.Refresh ~= nil then
                            scr._qol_eyebone_overlay:Refresh()
                        end
                        return true
                    end
                end

                return false
            end
        end
    end)
end

return CameraReset
