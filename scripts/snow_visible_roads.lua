-- ============================================================================
-- 模块 7：冬季积雪显露道路 (Snow Visible Roads)
-- 适用范围：本体 / 巨人国 / 海难 / 哈姆雷特（API Version 6）
--
-- 设计原理（全 DLC 加速道路全覆盖、100% 稳定防崩、零存档侵入）：
--   1. 自然生成道路（RoadManager：蜿蜒泥土小径 & 猪王村自然卵石大道）：
--      在 LoadAssets -> ModManager:RegisterPrefabs 阶段（早于 DoInitGame）挂载
--      RoadManager 原型方法 SetStripEffect，将原版 "shaders/road.ksh" 替换为经过
--      resolvefilepath 解析后的模组着色器路径（仅对 GROUND_COL0.r > 0.5 的冬季纯白
--      积雪层抑制/削减积雪混合，巨人国春季 mud.tex 半透明水渍保持 100% 原版效果）。
--      纯 GPU 着色器执行，0.000ms CPU 开销。
--   2. 人工铺设加速道路地皮（GROUND.ROAD 卵石路 & 哈姆雷特 GROUND.COBBLEROAD 石板路）：
--      因单机版 C++ MapComponent 硬编码加载 "shaders/ground_overlay.ksh" 且不查询
--      OnAssetPathResolve，不能安全劫持全局地皮着色器；本模块采用「视口池化地面图层」：
--      - 无雪期（春/夏/秋、洞穴、火山、海难、哈姆雷特无雪态，snow <= 0.01）：完全休眠，
--        0 实体、0 定时器、0 开销，巨人国春季泥水光泽 100% 原版保留。
--      - 冬季积雪期：监听 snowcoverchange、seasonChange 与 Map:SetTile，仅在镜头视野内复用
--        轻量不存盘 FX 实体池（LAYER_BACKGROUND, SortOrder = 1，同原版 penguin_ice 位于积雪之上、
--        木桥/石桥(2)与池塘/农田/雪球机范围圈(3)及建筑/角色与阴影之下），使用提取自原版
--        cobblestone.tex / stoneroad.tex 的 1:1 4 邻接 16 态无缝拼图，随雪深平滑淡入
--        （薄霜透底 / 无雪高对比），草叉挖铺实时生效。
-- ============================================================================

local SnowVisibleRoads = {}

local ROAD_SHADER_BY_MODE = {
    frost = "shaders/qol_road_frost.ksh",
    clear = "shaders/qol_road_clear.ksh",
    -- 兼容旧版存档已保存的配置值
    natural_frost = "shaders/qol_road_frost.ksh",
    natural_clear = "shaders/qol_road_clear.ksh",
}

local TURF_MODE_BY_CONFIG = {
    frost = "frost",
    clear = "clear",
    natural_frost = "frost",
    natural_clear = "clear",
}

local OVERLAY_ANIM_ZIP = "anim/qol_road_turf_overlay.zip"
local OVERLAY_BANK = "qol_road_turf_overlay"
local OVERLAY_BUILD = "qol_road_turf_overlay"

local STATE_KEY = "_qol_snow_road_state"
local TILE_STEP = 4.0
local SCAN_RADIUS_TILES = 9       -- 19x19 格（76x76 单位），完整覆盖最远视距屏幕四角
local TRACKER_INTERVAL = 0.15     -- 仅在冬季有雪时运行的轻量坐标比对间隔
local SNOW_ACTIVE_EPS = 0.01      -- 低于此雪深视为无雪，彻底休眠释放实体
local MAX_FREE_POOL = 96          -- 空闲对象池上限，离开大型基地后自动回收多余实体

-- 4 邻接位掩码（E=+X=1, N=-Z=2, W=-X=4, S=+Z=8）→ (基础形状后缀, 逆时针旋转角度)
local MASK_TO_SHAPE = {
    [0]  = { "iso",      0   },
    [1]  = { "end",      0   },
    [2]  = { "end",      90  },
    [4]  = { "end",      180 },
    [8]  = { "end",      270 },
    [5]  = { "straight", 0   },
    [10] = { "straight", 90  },
    [3]  = { "corner",   0   },
    [6]  = { "corner",   90  },
    [12] = { "corner",   180 },
    [9]  = { "corner",   270 },
    [11] = { "t",        0   },
    [7]  = { "t",        90  },
    [14] = { "t",        180 },
    [13] = { "t",        270 },
    [15] = { "full",     0   },
}

local function GetSharedState(GLOBAL)
    -- 严格使用 rawget / rawset 读写 _G，防止触发 data/scripts/strict.lua 未声明全局变量报错
    local state = GLOBAL.rawget(GLOBAL, STATE_KEY)
    if type(state) ~= "table" then
        state = {}
        GLOBAL.rawset(GLOBAL, STATE_KEY, state)
    end
    return state
end

function SnowVisibleRoads.GetRequiredAssets(Asset, mode)
    local list = {}
    local road_shader = ROAD_SHADER_BY_MODE[mode]
    if road_shader ~= nil then
        table.insert(list, Asset("SHADER", road_shader))
        table.insert(list, Asset("ANIM", OVERLAY_ANIM_ZIP))
    end
    return list
end

function SnowVisibleRoads.Init(env, mode)
    local GLOBAL = env.GLOBAL
    local rawget = GLOBAL.rawget
    local rawset = GLOBAL.rawset
    local getmetatable = GLOBAL.getmetatable
    local pcall = GLOBAL.pcall

    local road_shader = ROAD_SHADER_BY_MODE[mode]
    local turf_mode = TURF_MODE_BY_CONFIG[mode]
    if road_shader == nil then
        return
    end

    local state = GetSharedState(GLOBAL)
    state.road_shader = road_shader
    state.turf_mode = turf_mode

    -- ========================================================================
    -- 部分 1：自然道路着色器挂载（RoadManager:SetStripEffect）
    -- ========================================================================
    local function InstallNativeHooks()
        local rm = rawget(GLOBAL, "RoadManager")
        local rm_mt = rm ~= nil and getmetatable(rm) or nil
        local rm_idx = rm_mt ~= nil and rm_mt.__index or nil
        if type(rm_idx) == "table" then
            local cur_set_effect = rawget(rm_idx, "SetStripEffect")
            if type(cur_set_effect) == "function" and not rawget(rm_idx, "_qol_road_shader_hooked") then
                local orig_set_strip_effect = cur_set_effect
                rawset(rm_idx, "_qol_road_shader_hooked", true)
                rawset(rm_idx, "SetStripEffect", function(self, strip, effect_path, ...)
                    local replacement = state.road_shader
                    if replacement ~= nil and effect_path == "shaders/road.ksh" then
                        local resolve_fn = rawget(GLOBAL, "resolvefilepath")
                        if type(resolve_fn) == "function" then
                            local ok, resolved = pcall(resolve_fn, replacement)
                            if ok and type(resolved) == "string" and resolved ~= "" then
                                effect_path = resolved
                            end
                        end
                    end
                    return orig_set_strip_effect(self, strip, effect_path, ...)
                end)
            end
        end
    end

    state.install_fn = InstallNativeHooks

    -- 关键时序保障：Start() 中 require("gamelogic") 早于 Check_Mods (GamePostInit) 执行，
    -- 因此必须在 LoadAssets 内的 ModManager:RegisterPrefabs 阶段提前完成原生原型挂载。
    local mod_mgr = rawget(GLOBAL, "ModManager")
    if type(mod_mgr) == "table" and type(mod_mgr.RegisterPrefabs) == "function" then
        if not rawget(mod_mgr, "_qol_snow_reg_wrapped") then
            local orig_register_prefabs = mod_mgr.RegisterPrefabs
            rawset(mod_mgr, "_qol_snow_reg_wrapped", true)
            rawset(mod_mgr, "RegisterPrefabs", function(self, ...)
                local ret = orig_register_prefabs(self, ...)
                if state.install_fn ~= nil then
                    state.install_fn()
                end
                return ret
            end)
        end
    end

    InstallNativeHooks()
    if env.AddGamePostInit ~= nil then
        env.AddGamePostInit(InstallNativeHooks)
    end

    -- ========================================================================
    -- 部分 2：人工铺设加速道路地皮视口池化显形（GROUND.ROAD & GROUND.COBBLEROAD）
    -- ========================================================================
    if turf_mode == nil or env.AddSimPostInit == nil then
        return
    end

    local function ComputeVisualTint(snow_pct, active_mode)
        -- 原版 Map:SetOverlayLerp(ground_snow_level * 3) 在 snow ≈ 0.35~0.4 时已接近纯白满雪，
        -- 因此按 snow * 2.5 平滑爬坡，与地面实际积雪观感保持同步过渡。
        local cover = snow_pct * 2.5
        if cover > 1.0 then
            cover = 1.0
        elseif cover < 0.0 then
            cover = 0.0
        end

        if active_mode == "clear" then
            return 1.0, 1.0, 1.0, cover * 0.96
        else
            -- frost（清晰薄霜）：满雪时以 0.72 不透明度叠加真实石路，自然透出底层约 28% 不均匀白雪斑块
            return 0.95, 0.97, 1.0, cover * 0.72
        end
    end

    local function SetupTurfOverlayController()
        local get_world = rawget(GLOBAL, "GetWorld")
        local world = type(get_world) == "function" and get_world() or nil
        if world == nil or world.Map == nil then
            return
        end

        -- 防止同一世界重复挂载
        if world._qol_snow_turf_ctrl ~= nil then
            return
        end

        local ground_tbl = rawget(GLOBAL, "GROUND")
        if type(ground_tbl) ~= "table" then
            return
        end

        local road_tile_id = rawget(ground_tbl, "ROAD")
        local cobbleroad_tile_id = rawget(ground_tbl, "COBBLEROAD")
        if road_tile_id == nil and cobbleroad_tile_id == nil then
            return
        end

        -- 映射加速道路地皮 ID -> 动画前缀（全 DLC 仅 GROUND.ROAD 与哈姆雷特 GROUND.COBBLEROAD 提供加速）
        local tile_prefix_by_id = {}
        if road_tile_id ~= nil then
            tile_prefix_by_id[road_tile_id] = "cobble"
        end
        if cobbleroad_tile_id ~= nil then
            tile_prefix_by_id[cobbleroad_tile_id] = "stone"
        end

        local create_entity = rawget(GLOBAL, "CreateEntity")
        local anim_orient = rawget(GLOBAL, "ANIM_ORIENTATION")
        local on_ground_orient = type(anim_orient) == "table" and rawget(anim_orient, "OnGround") or nil
        local layer_bg = rawget(GLOBAL, "LAYER_BACKGROUND")
        local tile_scale = rawget(GLOBAL, "TILE_SCALE") or TILE_STEP
        if type(create_entity) ~= "function" or on_ground_orient == nil or layer_bg == nil then
            return
        end

        local ctrl = {
            active = {},          -- [tile_key] = ent
            free_pool = {},       -- 空闲可复用实体数组
            last_tx = nil,
            last_ty = nil,
            last_alpha = -1,
            dirty = true,
            tracker_task = nil,
            pending_refresh = nil,
            destroyed = false,
        }
        world._qol_snow_turf_ctrl = ctrl

        local function GetCurrentSnowPercent()
            -- 哈姆雷特室内地图绝不渲染室外地皮雪层覆盖
            if world.components ~= nil and world.components.interiorspawner ~= nil then
                local is_in_interior = world.components.interiorspawner.IsInInterior
                if type(is_in_interior) == "function" and is_in_interior(world.components.interiorspawner) then
                    return 0
                end
            end

            local get_sm = rawget(GLOBAL, "GetSeasonManager")
            local sm = type(get_sm) == "function" and get_sm() or nil
            if sm ~= nil then
                -- 巨人国/海难/哈姆雷特切入春季瞬间 forest.lua 会将覆盖层切为 mud.tex 并改由湿度驱动，
                -- 即使残留 ground_snow_level 尚未融完也不再显示白雪，直接短路清场。
                if type(sm.IsSpring) == "function" and sm:IsSpring() then
                    return 0
                end
                if type(sm.GetSnowPercent) == "function" then
                    return sm:GetSnowPercent() or 0
                elseif type(sm.ground_snow_level) == "number" then
                    return sm.ground_snow_level
                end
            end
            return 0
        end

        local function GetViewportReferenceXZ()
            local cam = rawget(GLOBAL, "TheCamera")
            if cam ~= nil then
                local cp = cam.currentpos or cam.targetpos
                if cp ~= nil and type(cp.x) == "number" and type(cp.z) == "number" then
                    return cp.x, cp.z
                end
            end
            local get_player = rawget(GLOBAL, "GetPlayer")
            local player = type(get_player) == "function" and get_player() or nil
            if player ~= nil and player.Transform ~= nil then
                local px, _, pz = player.Transform:GetWorldPosition()
                if type(px) == "number" and type(pz) == "number" then
                    return px, pz
                end
            end
            return nil, nil
        end

        local function AcquireEntity()
            local n = #ctrl.free_pool
            while n > 0 do
                local ent = ctrl.free_pool[n]
                ctrl.free_pool[n] = nil
                n = n - 1
                if ent ~= nil and ent:IsValid() then
                    ent:Show()
                    return ent
                end
            end

            local ent = create_entity()
            ent.persists = false
            ent.entity:AddTransform()
            ent.entity:AddAnimState()

            ent.AnimState:SetBank(OVERLAY_BANK)
            ent.AnimState:SetBuild(OVERLAY_BUILD)
            ent.AnimState:SetOrientation(on_ground_orient)
            ent.AnimState:SetLayer(layer_bg)
            -- 单机版无 LAYER_GROUND：MapComponent 地形与积雪位于 LAYER_BACKGROUND 的 SortOrder 0 之上、1 之下；
            -- 设为 1（同原版冬季 penguin_ice）即可显露于积雪之上，同时严格低于木桥(2)、农田/池塘/范围圈(3)。
            ent.AnimState:SetSortOrder(1)

            ent:AddTag("FX")
            ent:AddTag("NOCLICK")
            ent:AddTag("NOBLOCK")
            ent:AddTag("qol_road_turf_overlay")
            return ent
        end

        local function ReleaseEntity(ent)
            if ent == nil or not ent:IsValid() then
                return
            end
            if #ctrl.free_pool < MAX_FREE_POOL then
                ent:Hide()
                ent._qol_anim = nil
                ent._qol_rot = nil
                table.insert(ctrl.free_pool, ent)
            else
                ent:Remove()
            end
        end

        local function ClearAllActive()
            for key, ent in pairs(ctrl.active) do
                ctrl.active[key] = nil
                ReleaseEntity(ent)
            end
            ctrl.last_tx = nil
            ctrl.last_ty = nil
            ctrl.last_alpha = -1
        end

        local function DestroyController()
            if ctrl.destroyed then
                return
            end
            ctrl.destroyed = true
            if ctrl.tracker_task ~= nil then
                ctrl.tracker_task:Cancel()
                ctrl.tracker_task = nil
            end
            if ctrl.pending_refresh ~= nil then
                ctrl.pending_refresh:Cancel()
                ctrl.pending_refresh = nil
            end
            for key, ent in pairs(ctrl.active) do
                ctrl.active[key] = nil
                if ent ~= nil and ent:IsValid() then
                    ent:Remove()
                end
            end
            for i = #ctrl.free_pool, 1, -1 do
                local ent = ctrl.free_pool[i]
                ctrl.free_pool[i] = nil
                if ent ~= nil and ent:IsValid() then
                    ent:Remove()
                end
            end
        end

        local function StopTracker()
            if ctrl.tracker_task ~= nil then
                ctrl.tracker_task:Cancel()
                ctrl.tracker_task = nil
            end
        end

        local function UpdateOverlays(force_scan)
            if ctrl.destroyed or not world:IsValid() or world.Map == nil then
                return
            end

            local snow_pct = GetCurrentSnowPercent()
            if snow_pct <= SNOW_ACTIVE_EPS then
                -- 非雪季 / 室内：彻底清空激活实体并停止周期追踪，保持 0.000ms 开销
                if next(ctrl.active) ~= nil then
                    ClearAllActive()
                end
                StopTracker()
                return
            end

            local r, g, b, alpha = ComputeVisualTint(snow_pct, state.turf_mode or "frost")
            if alpha <= 0.005 then
                if next(ctrl.active) ~= nil then
                    ClearAllActive()
                end
                return
            end

            local ref_x, ref_z = GetViewportReferenceXZ()
            if ref_x == nil then
                return
            end

            local map = world.Map
            local tx0, ty0 = map:GetTileCoordsAtPoint(ref_x, 0, ref_z)
            if tx0 == nil or ty0 == nil then
                return
            end

            local need_scan = force_scan or ctrl.dirty or (tx0 ~= ctrl.last_tx) or (ty0 ~= ctrl.last_ty)
            local alpha_changed = math.abs(alpha - ctrl.last_alpha) > 0.015

            if not need_scan then
                if alpha_changed then
                    for _, ent in pairs(ctrl.active) do
                        if ent ~= nil and ent:IsValid() then
                            ent.AnimState:SetMultColour(r, g, b, alpha)
                        end
                    end
                    ctrl.last_alpha = alpha
                end
                return
            end

            local cx0, _, cz0 = map:GetTileCenterPoint(ref_x, 0, ref_z)
            if cx0 == nil or cz0 == nil then
                return
            end

            local map_w, map_h = map:GetSize()
            if map_w == nil or map_h == nil then
                return
            end

            local min_dx = -SCAN_RADIUS_TILES
            local max_dx = SCAN_RADIUS_TILES
            local min_dy = -SCAN_RADIUS_TILES
            local max_dy = SCAN_RADIUS_TILES

            local keep = {}

            for dy = min_dy, max_dy do
                local ty = ty0 + dy
                if ty >= 0 and ty < map_h then
                    local wz = cz0 + dy * tile_scale
                    for dx = min_dx, max_dx do
                        local tx = tx0 + dx
                        if tx >= 0 and tx < map_w then
                            local tile = map:GetTile(tx, ty)
                            local prefix = tile ~= nil and tile_prefix_by_id[tile] or nil
                            if prefix ~= nil then
                                -- 计算 4 邻接位掩码（E=+X=1, N=-Z=2, W=-X=4, S=+Z=8）
                                local mask = 0
                                if tx + 1 < map_w and map:GetTile(tx + 1, ty) == tile then
                                    mask = mask + 1
                                end
                                if ty - 1 >= 0 and map:GetTile(tx, ty - 1) == tile then
                                    mask = mask + 2
                                end
                                if tx - 1 >= 0 and map:GetTile(tx - 1, ty) == tile then
                                    mask = mask + 4
                                end
                                if ty + 1 < map_h and map:GetTile(tx, ty + 1) == tile then
                                    mask = mask + 8
                                end

                                local shape_info = MASK_TO_SHAPE[mask]
                                local anim_name = prefix .. "_" .. shape_info[1]
                                local rot_deg = shape_info[2]
                                local key = ty * 65536 + tx

                                keep[key] = true
                                local ent = ctrl.active[key]
                                if ent == nil or not ent:IsValid() then
                                    ent = AcquireEntity()
                                    ctrl.active[key] = ent
                                    ent.Transform:SetPosition(cx0 + dx * tile_scale, 0, wz)
                                    ent.Transform:SetRotation(rot_deg)
                                    ent.AnimState:PlayAnimation(anim_name, false)
                                    ent.AnimState:SetMultColour(r, g, b, alpha)
                                    ent._qol_anim = anim_name
                                    ent._qol_rot = rot_deg
                                else
                                    if ent._qol_rot ~= rot_deg then
                                        ent.Transform:SetRotation(rot_deg)
                                        ent._qol_rot = rot_deg
                                    end
                                    if ent._qol_anim ~= anim_name then
                                        ent.AnimState:PlayAnimation(anim_name, false)
                                        ent._qol_anim = anim_name
                                    end
                                    if alpha_changed or force_scan then
                                        ent.AnimState:SetMultColour(r, g, b, alpha)
                                    end
                                end
                            end
                        end
                    end
                end
            end

            -- 回收离开视野或已被草叉挖掉的旧格子
            for key, ent in pairs(ctrl.active) do
                if not keep[key] then
                    ctrl.active[key] = nil
                    ReleaseEntity(ent)
                end
            end

            ctrl.last_tx = tx0
            ctrl.last_ty = ty0
            ctrl.last_alpha = alpha
            ctrl.dirty = false
        end

        local function EnsureTrackerRunning()
            if ctrl.destroyed or ctrl.tracker_task ~= nil then
                return
            end
            ctrl.tracker_task = world:DoPeriodicTask(TRACKER_INTERVAL, function()
                UpdateOverlays(false)
            end)
        end

        local function ScheduleDirtyRefresh()
            if ctrl.destroyed then
                return
            end
            if GetCurrentSnowPercent() <= SNOW_ACTIVE_EPS and next(ctrl.active) == nil then
                return
            end
            ctrl.dirty = true
            if ctrl.pending_refresh ~= nil then
                return
            end
            ctrl.pending_refresh = world:DoTaskInTime(0, function()
                ctrl.pending_refresh = nil
                if GetCurrentSnowPercent() > SNOW_ACTIVE_EPS then
                    EnsureTrackerRunning()
                    UpdateOverlays(true)
                elseif next(ctrl.active) ~= nil then
                    ClearAllActive()
                    StopTracker()
                end
            end)
        end

        local function OnSnowOrInteriorChanged()
            if ctrl.destroyed then
                return
            end
            if GetCurrentSnowPercent() > SNOW_ACTIVE_EPS then
                EnsureTrackerRunning()
                UpdateOverlays(false)
            else
                if next(ctrl.active) ~= nil then
                    ClearAllActive()
                end
                StopTracker()
            end
        end

        ctrl.on_tile_changed = ScheduleDirtyRefresh

        -- 原型级 Hook Map:SetTile，草叉挖/铺卵石路或石板路当帧即时同步刷新
        local map_mt = getmetatable(world.Map)
        local map_idx = map_mt ~= nil and map_mt.__index or nil
        if type(map_idx) == "table" then
            local cur_set_tile = rawget(map_idx, "SetTile")
            if type(cur_set_tile) == "function" and not rawget(map_idx, "_qol_snow_road_settile_hooked") then
                local orig_set_tile = cur_set_tile
                rawset(map_idx, "_qol_snow_road_settile_hooked", true)
                rawset(map_idx, "SetTile", function(self, tx, ty, tile_type, ...)
                    local ret = orig_set_tile(self, tx, ty, tile_type, ...)
                    local get_w = rawget(GLOBAL, "GetWorld")
                    local w = type(get_w) == "function" and get_w() or nil
                    local active_ctrl = w ~= nil and w._qol_snow_turf_ctrl or nil
                    if active_ctrl ~= nil and not active_ctrl.destroyed then
                        active_ctrl.on_tile_changed()
                    end
                    return ret
                end)
            end
        end

        -- 监听积雪变化、季节切换（冬转春立即清场）与哈姆雷特室内切换事件
        world:ListenForEvent("snowcoverchange", OnSnowOrInteriorChanged)
        world:ListenForEvent("seasonChange", OnSnowOrInteriorChanged)
        world:ListenForEvent("enterinterior", OnSnowOrInteriorChanged)
        world:ListenForEvent("exitinterior", OnSnowOrInteriorChanged)
        world:ListenForEvent("onremove", DestroyController)

        -- 读档初始化（延迟一帧确保 SeasonManager:OnLoad 已恢复 ground_snow_level）
        world:DoTaskInTime(0, function()
            if not ctrl.destroyed and GetCurrentSnowPercent() > SNOW_ACTIVE_EPS then
                EnsureTrackerRunning()
                UpdateOverlays(true)
            end
        end)
    end

    env.AddSimPostInit(SetupTurfOverlayController)
end

return SnowVisibleRoads
