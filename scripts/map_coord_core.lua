-- ============================================================================
-- 共享核心：大地图世界坐标 <-> 屏幕像素坐标双向投影与平移追踪（MapCoordCore）
-- 由「大地图小旗子标点 (map_pins)」与「Boss 地图位置显示 (boss_map_icons)」共同复用：
--   1. 仅注册一次 widgets/mapwidget 的平移追踪 Hook（幂等防重入），
--      无论用户是否关闭小旗子标点，大地图浮层均能精准跟踪拖拽与 WASD 平移。
--   2. 统一维护全 DLC 哈姆雷特室内地图判定（IsInHamletInterior）。
-- ============================================================================

local MapCoordCore = {}

-- 单机版 MiniMap 渲染比例常数（zoom = 1 时每世界单位对应的屏幕像素）
local MAP_PIXEL_SCALE = 4.5
MapCoordCore.MAP_PIXEL_SCALE = MAP_PIXEL_SCALE

local _widget_hook_installed = false

function MapCoordCore.IsInHamletInterior()
    local get_world = rawget(_G, "GetWorld")
    local world = type(get_world) == "function" and get_world() or nil
    if world ~= nil and world.components ~= nil and world.components.interiorspawner ~= nil then
        local spawner = world.components.interiorspawner
        if spawner.IsInInterior ~= nil and spawner:IsInInterior() then
            return true
        end
    end
    return false
end

function MapCoordCore.ResetPan(mw)
    if mw == nil then
        return
    end
    mw._qol_pan_wx = 0
    mw._qol_pan_wz = 0
end

-- 将 MapWidget:Offset(dx, dy) 累积转换为世界坐标中心偏移 (pan_wx, pan_wz)
-- 数学依据：
--   屏幕正右 u_right = (-sin_h, +cos_h), 屏幕正上 u_up = (-cos_h, -sin_h)
--   地图画面移动 (+dx, +dy) => 屏幕中心对应世界点移动 (-dx * zoom) * u_right + (-dy * zoom) * u_up
function MapCoordCore.AccumulatePan(mw, dx, dy)
    if mw == nil or mw.minimap == nil then
        return
    end
    if dx == 0 and dy == 0 then
        return
    end

    local zoom = mw.minimap:GetZoom() or 1
    local heading = 45
    local cam = rawget(_G, "TheCamera")
    if cam ~= nil and cam.GetHeading ~= nil then
        heading = cam:GetHeading()
    end
    local rad = heading * math.pi / 180
    local cos_h = math.cos(rad)
    local sin_h = math.sin(rad)

    mw._qol_pan_wx = (mw._qol_pan_wx or 0) + zoom * (dx * sin_h + dy * cos_h)
    mw._qol_pan_wz = (mw._qol_pan_wz or 0) + zoom * (-dx * cos_h + dy * sin_h)
end

-- 获取当前大地图坐标系状态（玩家位置、世界平移偏移、缩放、相机朝向正余弦与屏幕尺寸）
function MapCoordCore.GetProjectionParams(mw)
    local get_player = rawget(_G, "GetPlayer")
    local player = type(get_player) == "function" and get_player() or nil
    if player == nil or not player:IsValid() or mw == nil or mw.minimap == nil then
        return nil
    end

    local px, _, pz = player.Transform:GetWorldPosition()
    local pan_wx = mw._qol_pan_wx or 0
    local pan_wz = mw._qol_pan_wz or 0

    local zoom = mw.minimap:GetZoom() or 1
    if zoom <= 0.01 then
        zoom = 0.01
    end

    local heading = 45
    local cam = rawget(_G, "TheCamera")
    if cam ~= nil and cam.GetHeading ~= nil then
        heading = cam:GetHeading()
    end
    local rad = heading * math.pi / 180
    local cos_h = math.cos(rad)
    local sin_h = math.sin(rad)

    local sim = rawget(_G, "TheSim")
    if sim == nil or sim.GetScreenSize == nil then
        return nil
    end
    local sw, sh = sim:GetScreenSize()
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
function MapCoordCore.WorldToScreen(mw, wx, wz, p)
    p = p or MapCoordCore.GetProjectionParams(mw)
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
function MapCoordCore.ScreenToWorld(mw, sx, sy, p)
    p = p or MapCoordCore.GetProjectionParams(mw)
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

-- 注册 widgets/mapwidget 平移追踪 Hook（全生命周期仅执行一次）
function MapCoordCore.EnsureHook(env)
    if _widget_hook_installed then
        return
    end
    _widget_hook_installed = true

    local GLOBAL = env.GLOBAL
    local TheInput = GLOBAL.TheInput
    local CONTROL_PRIMARY = GLOBAL.CONTROL_PRIMARY

    env.AddClassPostConstruct("widgets/mapwidget", function(self)
        MapCoordCore.ResetPan(self)

        local old_offset = self.Offset
        self.Offset = function(mw, dx, dy, ...)
            MapCoordCore.AccumulatePan(mw, dx or 0, dy or 0)
            return old_offset(mw, dx, dy, ...)
        end

        local old_onshow = self.OnShow
        self.OnShow = function(mw, ...)
            MapCoordCore.ResetPan(mw)
            return old_onshow(mw, ...)
        end

        local old_onhide = self.OnHide
        self.OnHide = function(mw, ...)
            mw.lastpos = nil
            return old_onhide(mw, ...)
        end

        -- 覆写 OnUpdate：鼠标左键拖拽统一走 mw:Offset(dx, dy)，且标点弹窗打开时禁止误拖地图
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
end

return MapCoordCore
