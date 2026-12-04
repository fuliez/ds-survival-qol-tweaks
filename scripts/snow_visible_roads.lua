-- ============================================================================
-- 模块 7：冬季积雪显露道路 (Snow Visible Roads)
-- 适用范围：本体 / 巨人国 / 海难 / 哈姆雷特（API Version 6）
--
-- 设计原理（全 DLC 加速道路全覆盖、100% 实心无阴影感、零崩溃隐患、零存档侵入）：
--   1. 自然生成道路（RoadManager：蜿蜒泥土小径 & 猪王村自然卵石大道）：
--      在 LoadAssets -> ModManager:RegisterPrefabs 阶段（早于 DoInitGame）挂载
--      RoadManager 原型方法 SetStripEffect，将原版 "shaders/road.ksh" 替换为经过
--      resolvefilepath 解析后的模组着色器路径（仅对 GROUND_COL0.r > 0.5 的冬季纯白
--      积雪层抑制/削减积雪混合，巨人国春季 mud.tex 半透明水渍保持 100% 原版效果）。
--      纯 GPU 着色器执行，0.000ms CPU 开销。
--   2. 人工铺设加速道路地皮（GROUND.ROAD 卵石路 & 哈姆雷特 GROUND.COBBLEROAD 石板路）：
--      因单机版 C++ MapComponent 硬编码加载 "shaders/ground_overlay.ksh" 且不查询
--      OnAssetPathResolve，不能安全劫持全局地皮着色器；本模块采用「原版 48 态外延实心
--      视口对象池」：
--      - 无雪期（春/夏/秋、洞穴、火山、海难、哈姆雷特无雪态，snow <= 0.01）：完全休眠，
--        0 实体、0 定时器、0 开销，巨人国春季泥水光泽 100% 原版保留。
--      - 冬季积雪期：监听 snowcoverchange、seasonChange、enterinterior/exitinterior 与
--        Map:SetTile，仅在镜头视野内复刻原版 MapComponent 的完整 48 态瓦片拓扑（含铺设格
--        #01 与外延至相邻地皮的 #02~#48 手绘粗黑墨边与内凹拐角），100% 实心不透明渲染
--        （alpha = 1.0，彻底消除半透明阴影感、雪斑透底与相邻格重叠黑缝），通过图集 1.18x
--        预增益 + 严格 [0, 1] 范围内的 SetMultColour/SetAddColour 随雪深平滑微调冷霜色调
--        （snow=0 瞬间 1:1 匹配原版裸露石路，起雪/融雪零跳变），草叉挖铺当帧实时刷新。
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

local COBBLE_ANIM_ZIP = "anim/qol_road_turf_overlay.zip"
local COBBLE_BANK = "qol_road_turf_overlay"
local COBBLE_BUILD = "qol_road_turf_overlay"

local STONEROAD_ANIM_ZIP = "anim/qol_stoneroad_turf_overlay.zip"
local STONEROAD_BANK = "qol_stoneroad_turf_overlay"
local STONEROAD_BUILD = "qol_stoneroad_turf_overlay"

local STATE_KEY = "_qol_snow_road_state"
local TILE_STEP = 4.0
local SCAN_RADIUS_TILES = 9       -- 19x19 格（76x76 单位），完整覆盖最远视距屏幕四角
local GRID_MARGIN = SCAN_RADIUS_TILES + 1
local GRID_SPAN = GRID_MARGIN * 2 + 1  -- 21x21 单次读取缓存网格（供 19x19 全部 8 邻接查表）
local TRACKER_INTERVAL = 0.15     -- 仅在冬季有雪时运行的轻量坐标比对间隔
local SNOW_ACTIVE_EPS = 0.01      -- 低于此雪深视为无雪，彻底休眠释放实体
local MAX_FREE_POOL = 160         -- 空闲对象池上限，兼容大型卵石基地广场与外延描边瓦片

-- 图集烘焙了 1.18x 预增益（仅提亮非墨线石面，保护暗色黑描边不发灰），
-- 使运行时 SetMultColour / SetAddColour 全部严格保持在 [0.0, 1.0] 安全区间内。
local BASE_NEUTRAL_MULT = 1.0 / 1.18

-- 预生成原版 48 态动画名查表（#17 为空无覆盖），避免扫描循环内产生字符串分配
local TILE_INDEX_TO_ANIM = {}
for i = 1, 48 do
    if i ~= 17 then
        TILE_INDEX_TO_ANIM[i] = (i < 10) and ("t0" .. i) or ("t" .. i)
    end
end

local function GetSharedState(GLOBAL)
    -- 严格使用 rawget / rawset 读写 _G，防止触发 data/scripts/strict.lua 未声明全局变量报错
    local state = GLOBAL.rawget(GLOBAL, STATE_KEY)
    if type(state) ~= "table" then
        state = {}
        GLOBAL.rawset(GLOBAL, STATE_KEY, state)
    end
    return state
end

local STONEROAD_ASSET_REGISTERED = false

function SnowVisibleRoads.GetRequiredAssets(Asset, mode, has_cobbleroad)
    local list = {}
    local road_shader = ROAD_SHADER_BY_MODE[mode]
    if road_shader ~= nil then
        table.insert(list, Asset("SHADER", road_shader))
        table.insert(list, Asset("ANIM", COBBLE_ANIM_ZIP))
        if has_cobbleroad then
            table.insert(list, Asset("ANIM", STONEROAD_ANIM_ZIP))
            STONEROAD_ASSET_REGISTERED = true
        end
    end
    return list
end

-- 原版 48 态外延拓扑映射（严格对应 cobblestone.xml / stoneroad.xml #02~#48）：
-- 坐标映射已对齐 ANIM_ORIENTATION.OnGround (rotation = 0)：
--   L = tx-1 (-X / PNG 左), T = ty-1 (-Z / PNG 上), R = tx+1 (+X / PNG 右), B = ty+1 (+Z / PNG 下)
local function ComputeOverhangTileIndex(l, t, r, b, tl, tr, br, bl)
    local e = (l and 1 or 0) + (t and 2 or 0) + (r and 4 or 0) + (b and 8 or 0)
    if e == 0 then
        local c = (tl and 1 or 0) + (tr and 2 or 0) + (br and 4 or 0) + (bl and 8 or 0)
        if c == 0 then
            return nil
        end
        return 17 + c
    elseif e == 1 then -- 仅左邻 (L)
        if tr and br then
            return 40
        elseif tr then
            return 36
        elseif br then
            return 44
        end
        return 2
    elseif e == 2 then -- 仅上邻 (T)
        if bl and br then
            return 37
        elseif br then
            return 33
        elseif bl then
            return 41
        end
        return 3
    elseif e == 4 then -- 仅右邻 (R)
        if tl and bl then
            return 38
        elseif bl then
            return 34
        elseif tl then
            return 42
        end
        return 5
    elseif e == 8 then -- 仅下邻 (B)
        if tl and tr then
            return 39
        elseif tl then
            return 35
        elseif tr then
            return 43
        end
        return 9
    elseif e == 3 then -- 左 + 上 (LT)
        return br and 45 or 4
    elseif e == 6 then -- 上 + 右 (TR)
        return bl and 46 or 7
    elseif e == 9 then -- 左 + 下 (LB)
        return tr and 47 or 10
    elseif e == 12 then -- 右 + 下 (RB)
        return tl and 48 or 13
    end
    return e + 1
end

local function ComputeVisualTint(snow_pct, active_mode)
    -- 原版 Map:SetOverlayLerp(ground_snow_level * 3) 在 snow ≈ 0.35~0.40 达到满雪，
    -- 随雪深按 snow * 2.5 平滑过渡冷霜色调；全程保持 alpha = 1.0（100% 实心不透明），
    -- 彻底消除半透明阴影感、雪斑透底与相邻格重叠黑缝。
    local cover = snow_pct * 2.5
    if cover > 1.0 then
        cover = 1.0
    elseif cover < 0.0 then
        cover = 0.0
    end

    if active_mode == "clear" then
        -- 完全无雪：100% 实心原版卵石路（零泛白，满雪时轻微提亮至 1.086x 对齐图二自然卵石路清晰度）
        local mr = BASE_NEUTRAL_MULT + (0.92 - BASE_NEUTRAL_MULT) * cover
        local mg = mr
        local mb = BASE_NEUTRAL_MULT + (0.94 - BASE_NEUTRAL_MULT) * cover
        return cover, mr, mg, mb, 1.0, 0.0, 0.0, 0.0, 1.0
    else
        -- 清晰薄霜（方案 A）：100% 实心原版石路 + 随雪深平滑爬坡的冷白微霜（纯黑描边不发灰，起雪/融雪零跳变）
        local mr = BASE_NEUTRAL_MULT + (0.94 - BASE_NEUTRAL_MULT) * cover
        local mg = BASE_NEUTRAL_MULT + (0.96 - BASE_NEUTRAL_MULT) * cover
        local mb = BASE_NEUTRAL_MULT + (1.00 - BASE_NEUTRAL_MULT) * cover
        local ar = 0.040 * cover
        local ag = 0.050 * cover
        local ab = 0.066 * cover
        return cover, mr, mg, mb, 1.0, ar, ag, ab, 1.0
    end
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
    -- 部分 2：人工铺设加速道路地皮 48 态实心显形（GROUND.ROAD & GROUND.COBBLEROAD）
    -- ========================================================================
    if turf_mode == nil or env.AddSimPostInit == nil then
        return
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
        local cobbleroad_tile_id = STONEROAD_ASSET_REGISTERED and rawget(ground_tbl, "COBBLEROAD") or nil
        if road_tile_id == nil and cobbleroad_tile_id == nil then
            return
        end

        local underground_id = rawget(ground_tbl, "UNDERGROUND") or 128
        local impassable_id = rawget(ground_tbl, "IMPASSABLE")

        -- 从当前 DLC 的 worldtiledefs 读取原生渲染优先级（索引越小越靠顶层绘制，优先外延覆盖下层地皮）
        local tile_priority = {}
        local ok_defs, tiledefs = pcall(GLOBAL.require, "worldtiledefs")
        if ok_defs and type(tiledefs) == "table" and type(tiledefs.ground) == "table" then
            for idx, entry in ipairs(tiledefs.ground) do
                if type(entry) == "table" and type(entry[1]) == "number" then
                    tile_priority[entry[1]] = idx
                end
            end
        end

        local road_prio = road_tile_id ~= nil and tile_priority[road_tile_id] or 1

        -- 阻止石板路外延到沙滩/室内/水域/红树林等不可外延地皮
        local stoneroad_no_overhang = {}
        local stoneroad_blocked_names = {
            "ROAD", "COBBLEROAD", "INTERIOR", "BEACH", "IMPASSABLE",
            "MANGROVE", "MANGROVE_SHORE", "LILYPOND",
            "OCEAN_SHORE", "OCEAN_SHALLOW", "OCEAN_CORAL", "OCEAN_CORAL_SHORE",
            "OCEAN_MEDIUM", "OCEAN_DEEP", "OCEAN_SHIPGRAVEYARD",
        }
        for _, gname in ipairs(stoneroad_blocked_names) do
            local gid = rawget(ground_tbl, gname)
            if gid ~= nil then
                stoneroad_no_overhang[gid] = true
            end
        end

        local function CanRoadOverhangOnto(target_tile)
            if target_tile == nil or target_tile == road_tile_id then
                return false
            end
            if target_tile >= underground_id then
                return false
            end
            local tp = tile_priority[target_tile]
            if tp ~= nil and tp < road_prio then
                -- 海难/哈姆雷特中 BEACH / INTERIOR / MANGROVE 优先级高于 ROAD，不反向压盖
                return false
            end
            return true
        end

        local function CanStoneRoadOverhangOnto(target_tile)
            if target_tile == nil or target_tile >= underground_id then
                return false
            end
            if stoneroad_no_overhang[target_tile] then
                return false
            end
            if impassable_id ~= nil and target_tile == impassable_id then
                return false
            end
            return true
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
            grid = {},            -- 复用的 21x21 瓦片 ID 缓存数组，零 GC 抖动
            last_tx = nil,
            last_ty = nil,
            last_cover = -1,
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

        local function ApplyEntityKind(ent, kind)
            if ent._qol_kind == kind then
                return
            end
            if kind == "stone" then
                ent.AnimState:SetBank(STONEROAD_BANK)
                ent.AnimState:SetBuild(STONEROAD_BUILD)
            else
                ent.AnimState:SetBank(COBBLE_BANK)
                ent.AnimState:SetBuild(COBBLE_BUILD)
            end
            ent._qol_kind = kind
            ent._qol_anim = nil
        end

        local function AcquireEntity(kind)
            local n = #ctrl.free_pool
            while n > 0 do
                local ent = ctrl.free_pool[n]
                ctrl.free_pool[n] = nil
                n = n - 1
                if ent ~= nil and ent:IsValid() then
                    ApplyEntityKind(ent, kind)
                    ent:Show()
                    return ent
                end
            end

            local ent = create_entity()
            ent.persists = false
            ent.entity:AddTransform()
            ent.entity:AddAnimState()

            if kind == "stone" then
                ent.AnimState:SetBank(STONEROAD_BANK)
                ent.AnimState:SetBuild(STONEROAD_BUILD)
                ent._qol_kind = "stone"
            else
                ent.AnimState:SetBank(COBBLE_BANK)
                ent.AnimState:SetBuild(COBBLE_BUILD)
                ent._qol_kind = "cobble"
            end
            ent.AnimState:SetOrientation(on_ground_orient)
            ent.AnimState:SetLayer(layer_bg)
            -- 单机版无 LAYER_GROUND：MapComponent 地形与积雪位于 LAYER_BACKGROUND 的 SortOrder 0 之上、1 之下；
            -- 设为 1（同原版冬季 penguin_ice）即可显露于积雪之上，同时严格低于木桥(2)、农田/池塘/范围圈(3)。
            ent.AnimState:SetSortOrder(1)
            ent.Transform:SetRotation(0)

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
            ctrl.last_cover = -1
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

            local cover, mr, mg, mb, ma, ar, ag, ab, aa = ComputeVisualTint(snow_pct, state.turf_mode or "frost")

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
            local tint_changed = math.abs(cover - ctrl.last_cover) > 0.015

            if not need_scan then
                if tint_changed then
                    for _, ent in pairs(ctrl.active) do
                        if ent ~= nil and ent:IsValid() then
                            ent.AnimState:SetMultColour(mr, mg, mb, ma)
                            ent.AnimState:SetAddColour(ar, ag, ab, aa)
                        end
                    end
                    ctrl.last_cover = cover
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

            -- 阶段 1：单次读取 21x21 瓦片至复用扁平数组（每个坐标仅 1 次 C++ GetTile），并快速短路无路区域
            local grid = ctrl.grid
            local has_road = false
            local has_stone = false
            local idx = 0
            for gy = -GRID_MARGIN, GRID_MARGIN do
                local ty = ty0 + gy
                local row_ok = (ty >= 0 and ty < map_h)
                for gx = -GRID_MARGIN, GRID_MARGIN do
                    idx = idx + 1
                    local tile = nil
                    if row_ok then
                        local tx = tx0 + gx
                        if tx >= 0 and tx < map_w then
                            tile = map:GetTile(tx, ty)
                            if tile == road_tile_id then
                                has_road = true
                            elseif cobbleroad_tile_id ~= nil and tile == cobbleroad_tile_id then
                                has_stone = true
                            end
                        end
                    end
                    grid[idx] = tile
                end
            end

            if not has_road and not has_stone then
                if next(ctrl.active) ~= nil then
                    ClearAllActive()
                end
                ctrl.last_tx = tx0
                ctrl.last_ty = ty0
                ctrl.last_cover = cover
                ctrl.dirty = false
                return
            end

            -- 阶段 2：在 19x19 可视网格内通过纯 Lua 数组查表匹配原版 48 态瓦片（核心 #01 + 外延描边 #02~#48）
            local keep = {}
            local span = GRID_SPAN
            local center_offset = GRID_MARGIN

            for dy = -SCAN_RADIUS_TILES, SCAN_RADIUS_TILES do
                local ty = ty0 + dy
                if ty >= 0 and ty < map_h then
                    local wz = cz0 + dy * tile_scale
                    local row_base = (dy + center_offset) * span + center_offset + 1
                    for dx = -SCAN_RADIUS_TILES, SCAN_RADIUS_TILES do
                        local tx = tx0 + dx
                        if tx >= 0 and tx < map_w then
                            local gidx = row_base + dx
                            local tile = grid[gidx]
                            local kind = nil
                            local tile_shape = nil

                            if has_road and tile == road_tile_id then
                                kind = "cobble"
                                tile_shape = 1
                            elseif has_stone and tile == cobbleroad_tile_id then
                                kind = "stone"
                                tile_shape = 1
                            else
                                if has_road and CanRoadOverhangOnto(tile) then
                                    local l  = (grid[gidx - 1] == road_tile_id)
                                    local t  = (grid[gidx - span] == road_tile_id)
                                    local r  = (grid[gidx + 1] == road_tile_id)
                                    local b  = (grid[gidx + span] == road_tile_id)
                                    local tl = (grid[gidx - span - 1] == road_tile_id)
                                    local tr = (grid[gidx - span + 1] == road_tile_id)
                                    local br = (grid[gidx + span + 1] == road_tile_id)
                                    local bl = (grid[gidx + span - 1] == road_tile_id)
                                    if l or t or r or b or tl or tr or br or bl then
                                        tile_shape = ComputeOverhangTileIndex(l, t, r, b, tl, tr, br, bl)
                                        if tile_shape ~= nil then
                                            kind = "cobble"
                                        end
                                    end
                                end

                                if kind == nil and has_stone and CanStoneRoadOverhangOnto(tile) then
                                    local l  = (grid[gidx - 1] == cobbleroad_tile_id)
                                    local t  = (grid[gidx - span] == cobbleroad_tile_id)
                                    local r  = (grid[gidx + 1] == cobbleroad_tile_id)
                                    local b  = (grid[gidx + span] == cobbleroad_tile_id)
                                    local tl = (grid[gidx - span - 1] == cobbleroad_tile_id)
                                    local tr = (grid[gidx - span + 1] == cobbleroad_tile_id)
                                    local br = (grid[gidx + span + 1] == cobbleroad_tile_id)
                                    local bl = (grid[gidx + span - 1] == cobbleroad_tile_id)
                                    if l or t or r or b or tl or tr or br or bl then
                                        tile_shape = ComputeOverhangTileIndex(l, t, r, b, tl, tr, br, bl)
                                        if tile_shape ~= nil then
                                            kind = "stone"
                                        end
                                    end
                                end
                            end

                            if kind ~= nil and tile_shape ~= nil then
                                local anim_name = TILE_INDEX_TO_ANIM[tile_shape]
                                if anim_name ~= nil then
                                    local key = ty * 65536 + tx
                                    keep[key] = true
                                    local ent = ctrl.active[key]
                                    if ent == nil or not ent:IsValid() then
                                        ent = AcquireEntity(kind)
                                        ctrl.active[key] = ent
                                        ent.Transform:SetPosition(cx0 + dx * tile_scale, 0, wz)
                                        ent.AnimState:PlayAnimation(anim_name, false)
                                        ent.AnimState:SetMultColour(mr, mg, mb, ma)
                                        ent.AnimState:SetAddColour(ar, ag, ab, aa)
                                        ent._qol_anim = anim_name
                                    else
                                        if ent._qol_kind ~= kind then
                                            ApplyEntityKind(ent, kind)
                                        end
                                        if ent._qol_anim ~= anim_name then
                                            ent.AnimState:PlayAnimation(anim_name, false)
                                            ent._qol_anim = anim_name
                                        end
                                        if tint_changed or force_scan then
                                            ent.AnimState:SetMultColour(mr, mg, mb, ma)
                                            ent.AnimState:SetAddColour(ar, ag, ab, aa)
                                        end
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
            ctrl.last_cover = cover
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
