-- ============================================================================
-- 模块 18：雇佣石虾瞬移行为优化 (Rocky Leash Tweaks)
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特（API Version 6）。
--
-- 核心目标：
--   解决雇佣石虾 (`rocky`) 被玩家用石墙/围栏/木门/地形围起圈养后，玩家拉远距离、
--   跳虫洞、钻洞穴入口或进哈姆雷特室内时仍被原版机制隔墙闪现拉走的问题。
--
-- 支持三档运行模式（默认 "smart"）：
--   1. "smart"（智能围闭防越狱，推荐）：
--      - 离屏牵引 (`Follower:StartLeashing` -> `entitysleep`) 时采用三层可达性判定：
--        (a) 岛屿隔离快速判定 (`Map:GetIslandAtPoint`)；
--        (b) 石虾真实碰撞半径 (`R ≈ 1.0`, 留 0.12 缓冲 -> `R_CLEAR = 0.88`) 的
--            0.5 格高精度局部物理连通搜索：精准识别全封闭墙体、闭合木门、树篱、
--            缺失四斜角墙、1 格窄缝/单扇木门、箱子/巨石/雕像堵口及墙体+海岸/悬崖围合；
--            同时允许 2 格及以上宽口或双扇打开木门 (`d_mid = 1.50 >= 1.38`) 正常放行；
--        (c) 宏观世界异步 C++ `Pathfinder:SubmitSearch`：兜底超大院落（> 10x10 地皮）
--            或整个半岛被石墙封死的情形。
--      - 同步传送口防护 (`Teleporter:Activate` 虫洞、`SaveIndex:GetSaveFollowers`
--        洞穴/火山/跨世界、`InteriorSpawner:ExecuteTeleport` 哈姆雷特室内门)：
--        若石虾被围住、跨岛或已被离屏牵引判定阻塞，则不随角色强行拉走；
--        若在开放洞穴/地表且位于传送口附近可走达（如带石虾爬洞穴绳子上地表），
--        则正常跟随通过。
--   2. "surface_disable"（仅地表禁用瞬移）：
--      - 地表世界直接禁止石虾离屏瞬移，且虫洞/下洞穴不拉走被围或较远石虾；
--      - 洞穴/远古保留原版离屏牵引（依然尊重围闭校验以防洞内石墙圈养越狱）。
--   3. "disable"（完全禁用瞬移）：
--      - 全地图禁止石虾离屏瞬移；虫洞/洞穴仅允许紧邻角色且无遮挡的石虾通行。
--
-- 性能与存档安全：
--   - 日常游玩 0.000ms 开销：无每帧 OnUpdate、无轮询定时器、无 AddPrefabPostInitAny；
--     仅作用于 prefab == "rocky"，完全不影响切斯特/鹈鹕/鸟箱及其他随从。
--   - 零自定义存档字段写入，随时开关或卸载 Mod 均不损坏存档。
-- ============================================================================

local RockyLeashTweaks = {}

local NO_ISLAND = 127
local STATUS_CALCULATING = 0
local STATUS_FOUNDPATH = 1

local LEASH_DIST_SQ = 1600 -- 原版 distsq > 1600（40 单位 = 10 格地皮）
local GRID_STEP = 0.5
local INV_STEP = 2
local KEY_OFFSET = 64
local KEY_STRIDE = 128

local LOCAL_SCAN_RADIUS_LEASH = 20  -- 覆盖最高 40x40 单位（10x10 地皮）围栏的精确窄缝判定
local LOCAL_SCAN_RADIUS_PORTAL = 24 -- 传送口同步校验范围（12x12 地皮）
local PORTAL_NEAR_DIST_SQ = 14 * 14 -- 禁瞬移模式下允许紧随过洞口/虫洞的最大距离
local CAVE_AWAKE_PORTAL_DIST_SQ = 36 * 36 -- 洞穴内未休眠且未围闭石虾随行爬绳的最大距离
local REACHED_TARGET_DIST_SQ = 1.65 * 1.65

local ASYNC_POLL_TIMEOUT = 0.60
local BLOCK_EXCLUDE_TAGS = {
    "INLIMBO",
    "FX",
    "NOCLICK",
    "NOBLOCK",
    "DECOR",
    "player",
    "character",
    "monster",
    "animal",
    "smallcreature",
    "insect",
    "bird",
    "epic",
    "inventoryitem",
    "stump",
}

local NEIGHBOR_OFFSETS = {
    {  1,  0 },
    { -1,  0 },
    {  0,  1 },
    {  0, -1 },
    {  1,  1 },
    {  1, -1 },
    { -1,  1 },
    { -1, -1 },
}

function RockyLeashTweaks.Init(env, mode)
    if mode ~= "smart" and mode ~= "surface_disable" and mode ~= "disable" then
        return
    end

    local GLOBAL = env.GLOBAL
    local rawget = GLOBAL.rawget
    local getmetatable = GLOBAL.getmetatable
    local pairs = GLOBAL.pairs
    local ipairs = GLOBAL.ipairs
    local pcall = GLOBAL.pcall
    local type = GLOBAL.type
    local math = GLOBAL.math
    local table = GLOBAL.table

    local function GetWorldSafe()
        local fn = rawget(GLOBAL, "GetWorld")
        return type(fn) == "function" and fn() or nil
    end

    local function GetTimeSafe()
        local fn = rawget(GLOBAL, "GetTime")
        return type(fn) == "function" and fn() or 0
    end

    local function IsRocky(inst)
        return inst ~= nil and inst.IsValid ~= nil and inst:IsValid() and inst.prefab == "rocky"
    end

    local function IsCaveWorld(world)
        world = world or GetWorldSafe()
        if world == nil then
            return false
        end
        if world.IsCave ~= nil then
            return world:IsCave() == true
        end
        return world.prefab == "cave"
    end

    local function IsGroundTileWalkable(map, x, z)
        if map == nil or map.GetTileAtPoint == nil then
            return true
        end
        local tile = map:GetTileAtPoint(x, 0, z)
        local ground_enum = rawget(GLOBAL, "GROUND")
        if tile == nil then
            return false
        end
        if type(ground_enum) == "table" then
            if ground_enum.IMPASSABLE ~= nil and tile == ground_enum.IMPASSABLE then
                return false
            end
            if ground_enum.UNDERGROUND ~= nil and tile >= ground_enum.UNDERGROUND then
                return false
            end
        end
        if map.IsWater ~= nil and map:IsWater(tile) then
            return false
        end
        return true
    end

    -- 海岸/洞穴深渊边缘附加 0.5 单位安全留白，防止石虾 (R=1.0) 被误判可沿贴岸 1 格窄边溜出
    local function IsWalkableWithShoreMargin(map, x, z)
        if not IsGroundTileWalkable(map, x, z) then
            return false
        end
        if not IsGroundTileWalkable(map, x + 0.5, z) then
            return false
        end
        if not IsGroundTileWalkable(map, x - 0.5, z) then
            return false
        end
        if not IsGroundTileWalkable(map, x, z + 0.5) then
            return false
        end
        if not IsGroundTileWalkable(map, x, z - 0.5) then
            return false
        end
        return true
    end

    local function IsActiveSolidBlocker(ent, rocky, leader)
        if ent == nil or ent == rocky or ent == leader or not ent:IsValid() then
            return false
        end
        if ent.Physics == nil or ent.parent ~= nil then
            return false
        end
        if ent.components ~= nil then
            if ent.components.placer ~= nil
                or ent.components.locomotor ~= nil
                or ent.components.inventoryitem ~= nil
            then
                return false
            end
        end
        if ent.entity ~= nil and ent.entity.IsVisible ~= nil and not ent.entity:IsVisible() then
            return false
        end
        -- 放行打开的木门 (fence_gate)
        if ent.isdoor and ent.isopen then
            return false
        end
        -- 放行已破损归零的墙体/树篱（原版归零后 clearobstacle 允许通过）
        if ent:HasTag("wall") and ent.components ~= nil and ent.components.health ~= nil then
            if ent.components.health:GetPercent() <= 0 then
                return false
            end
        end
        -- 放行冬季结冰可通行的池塘
        if ent.frozen == true then
            return false
        end
        -- 放行降下的理智/噩梦方尖碑
        if ent.prefab == "insanityrock" or ent.prefab == "sanityrock" then
            if ent.AnimState ~= nil
                and (ent.AnimState:IsCurrentAnimation("idle_inactive")
                    or ent.AnimState:IsCurrentAnimation("lower"))
            then
                return false
            end
        end

        local rad = 0
        if ent.Physics.GetRadius ~= nil then
            rad = ent.Physics:GetRadius() or 0
        end
        if rad <= 0.01 then
            if ent:HasTag("wall") then
                rad = 0.5
            else
                return false
            end
        end
        return true, rad
    end

    -- 线段到点（障碍物中心）最短距离校验，防止极近墙两侧误触发 REACHED_TARGET
    local function HasSolidBetween(x0, z0, x1, z1, obstacles, clear_r)
        local seg_x = x1 - x0
        local seg_z = z1 - z0
        local seg_len_sq = seg_x * seg_x + seg_z * seg_z
        if seg_len_sq < 1e-6 then
            return false
        end
        for i = 1, #obstacles do
            local obs = obstacles[i]
            local min_r = obs.r + clear_r * 0.55
            local dx = obs.x - x0
            local dz = obs.z - z0
            local t = (dx * seg_x + dz * seg_z) / seg_len_sq
            if t > 0 and t < 1 then
                local px = x0 + t * seg_x
                local pz = z0 + t * seg_z
                local d2 = (obs.x - px) * (obs.x - px) + (obs.z - pz) * (obs.z - pz)
                if d2 < min_r * min_r then
                    return true
                end
            end
        end
        return false
    end

    -- 同步局部物理连通性检测（0.5 格网格 + 障碍物光栅化 + 朝向目标贪心 DFS）
    -- 返回值：
    --   "TRAPPED"        -> 石虾在物理体型下无法从当前围闭区域走出（含缺角墙/1格窄缝/单门/非墙堵口）
    --   "REACHED_TARGET" -> 石虾可直接无遮挡走到目标位置附近
    --   "ESCAPED_LOCAL"  -> 石虾可走出局部扫描半径，交由宏观寻路/距离规则继续判定
    local function CheckLocalPhysicalEscape(rocky, leader, target_x, target_z, scan_radius)
        local world = GetWorldSafe()
        local map = world ~= nil and world.Map or nil
        local the_sim = rawget(GLOBAL, "TheSim")
        if map == nil or the_sim == nil then
            return "ESCAPED_LOCAL"
        end

        local rx, _, rz = rocky.Transform:GetWorldPosition()
        local rocky_rad = 1.0
        if rocky.Physics ~= nil and rocky.Physics.GetRadius ~= nil then
            local r = rocky.Physics:GetRadius()
            if type(r) == "number" and r > 0.2 then
                rocky_rad = r
            end
        end
        -- R_CLEAR = 0.88（对 R=1.0 石虾 + R=0.5 墙体 -> 膨胀半径 1.38）：
        --   密封墙(0.50) / 缺角墙(0.707) / 1格窄缝或单扇木门(1.00) / 错位1格缝(1.118) -> 全部阻断
        --   2格宽口或双扇打开木门(1.50) / 斜向2格口(1.414) -> 顺畅放行
        local clear_r = math.max(0.45, math.min(rocky_rad, 1.0) - 0.12)

        local cx = math.floor(rx * INV_STEP + 0.5)
        local cz = math.floor(rz * INV_STEP + 0.5)
        local max_steps = math.floor(scan_radius * INV_STEP)
        local max_steps_sq = max_steps * max_steps

        -- 采集局部固体障碍物并一次性光栅化到 blocked 表中（O(1) 网格查询）
        local ents = the_sim:FindEntities(rx, 0, rz, scan_radius + 3.0, { "blocker" }, BLOCK_EXCLUDE_TAGS)
        local blocked = {}
        local obstacles = {}
        local obs_count = 0

        if ents ~= nil then
            for i = 1, #ents do
                local ent = ents[i]
                local is_solid, obs_rad = IsActiveSolidBlocker(ent, rocky, leader)
                if is_solid then
                    local ox, _, oz = ent.Transform:GetWorldPosition()
                    obs_count = obs_count + 1
                    obstacles[obs_count] = { x = ox, z = oz, r = obs_rad }

                    local eff_r = obs_rad + clear_r
                    local eff_r_sq = eff_r * eff_r
                    local min_dx = math.max(-max_steps, math.floor((ox - eff_r) * INV_STEP) - cx)
                    local max_dx = math.min(max_steps, math.ceil((ox + eff_r) * INV_STEP) - cx)
                    local min_dz = math.max(-max_steps, math.floor((oz - eff_r) * INV_STEP) - cz)
                    local max_dz = math.min(max_steps, math.ceil((oz + eff_r) * INV_STEP) - cz)

                    for dx = min_dx, max_dx do
                        local wx = (cx + dx) * GRID_STEP
                        local diff_x_sq = (wx - ox) * (wx - ox)
                        local row_base = (dx + KEY_OFFSET) * KEY_STRIDE + KEY_OFFSET
                        for dz = min_dz, max_dz do
                            local wz = (cz + dz) * GRID_STEP
                            local diff_z = wz - oz
                            if diff_x_sq + diff_z * diff_z < eff_r_sq then
                                blocked[row_base + dz] = true
                            end
                        end
                    end
                end
            end
        end

        -- 起步即已在目标无墙近距内
        local init_tdx = rx - target_x
        local init_tdz = rz - target_z
        if init_tdx * init_tdx + init_tdz * init_tdz <= REACHED_TARGET_DIST_SQ
            and not HasSolidBetween(rx, rz, target_x, target_z, obstacles, clear_r)
        then
            return "REACHED_TARGET"
        end

        -- 按朝向目标的方向排列栈压入顺序（最贴近目标的方向最后压入 -> 最先弹出，开阔地 ~40 步即结束）
        local dir_tx = target_x - rx
        local dir_tz = target_z - rz
        local ordered_dirs = {}
        for i = 1, 8 do
            local d = NEIGHBOR_OFFSETS[i]
            local len = (d[1] ~= 0 and d[2] ~= 0) and 1.41421356 or 1.0
            local score = (d[1] * dir_tx + d[2] * dir_tz) / len
            ordered_dirs[i] = { dx = d[1], dz = d[2], score = score }
        end
        table.sort(ordered_dirs, function(a, b)
            return a.score < b.score
        end)

        local start_key = KEY_OFFSET * KEY_STRIDE + KEY_OFFSET
        local visited = { [start_key] = true }
        local stack_dx = { 0 }
        local stack_dz = { 0 }
        local top = 1
        local visit_budget = 8000

        while top > 0 do
            local cur_dx = stack_dx[top]
            local cur_dz = stack_dz[top]
            top = top - 1

            for i = 1, 8 do
                local dir = ordered_dirs[i]
                local ndx = cur_dx + dir.dx
                local ndz = cur_dz + dir.dz
                local nkey = (ndx + KEY_OFFSET) * KEY_STRIDE + (ndz + KEY_OFFSET)

                if not visited[nkey] then
                    visited[nkey] = true
                    if not blocked[nkey] then
                        local wx = (cx + ndx) * GRID_STEP
                        local wz = (cz + ndz) * GRID_STEP
                        if IsWalkableWithShoreMargin(map, wx, wz) then
                            local tdx = wx - target_x
                            local tdz = wz - target_z
                            if tdx * tdx + tdz * tdz <= REACHED_TARGET_DIST_SQ
                                and not HasSolidBetween(wx, wz, target_x, target_z, obstacles, clear_r)
                            then
                                return "REACHED_TARGET"
                            end

                            if ndx * ndx + ndz * ndz >= max_steps_sq then
                                return "ESCAPED_LOCAL"
                            end

                            visit_budget = visit_budget - 1
                            if visit_budget <= 0 then
                                return "ESCAPED_LOCAL"
                            end

                            top = top + 1
                            stack_dx[top] = ndx
                            stack_dz[top] = ndz
                        end
                    end
                end
            end
        end

        return "TRAPPED"
    end

    local function AreOnDifferentIslands(map, rx, rz, lx, lz)
        if map == nil or map.GetIslandAtPoint == nil then
            return false
        end
        local isle_r = map:GetIslandAtPoint(rx, 0, rz)
        local isle_l = map:GetIslandAtPoint(lx, 0, lz)
        return isle_r ~= nil
            and isle_l ~= nil
            and isle_r ~= NO_ISLAND
            and isle_l ~= NO_ISLAND
            and isle_r ~= isle_l
    end

    local function CleanupPendingSearch(inst)
        if inst == nil then
            return
        end
        if inst._qol_rocky_search_task ~= nil then
            inst._qol_rocky_search_task:Cancel()
            inst._qol_rocky_search_task = nil
        end
        if inst._qol_rocky_search_handle ~= nil then
            local world = GetWorldSafe()
            if world ~= nil and world.Pathfinder ~= nil and world.Pathfinder.KillSearch ~= nil then
                pcall(world.Pathfinder.KillSearch, world.Pathfinder, inst._qol_rocky_search_handle)
            end
            inst._qol_rocky_search_handle = nil
        end
    end

    local function MarkLeashBlocked(inst, rx, rz)
        inst._qol_rocky_leash_blocked = {
            x = rx,
            z = rz,
            time = GetTimeSafe(),
        }
    end

    local function IsCachedLeashBlocked(inst)
        local info = inst._qol_rocky_leash_blocked
        if info == nil then
            return false
        end
        local rx, _, rz = inst.Transform:GetWorldPosition()
        local dx = rx - info.x
        local dz = rz - info.z
        if dx * dx + dz * dz <= 4.0 then
            return true
        end
        inst._qol_rocky_leash_blocked = nil
        return false
    end

    -- 统一判定雇佣石虾是否允许跟随玩家通过传送口（虫洞 / 洞穴出入口 / 火山 / 哈姆雷特室内门）
    local function CanRockyFollowThroughPortal(rocky, player)
        if not IsRocky(rocky) or player == nil or not player:IsValid() then
            return true
        end
        if rocky.components ~= nil and rocky.components.health ~= nil and rocky.components.health:IsDead() then
            return false
        end

        local world = GetWorldSafe()
        local map = world ~= nil and world.Map or nil
        local rx, _, rz = rocky.Transform:GetWorldPosition()
        local px, _, pz = player.Transform:GetWorldPosition()
        local dsq = (rx - px) * (rx - px) + (rz - pz) * (rz - pz)

        -- 跨岛直接阻断
        if AreOnDifferentIslands(map, rx, rz, px, pz) then
            return false
        end

        -- 已在离屏休眠时被宏观寻路/围闭检测证实困在墙内，且尚未移出原位
        if rocky:IsAsleep() and IsCachedLeashBlocked(rocky) then
            return false
        end

        -- 同步局部物理围闭与无墙直达检测
        local local_res = CheckLocalPhysicalEscape(rocky, player, px, pz, LOCAL_SCAN_RADIUS_PORTAL)
        if local_res == "TRAPPED" then
            return false
        end

        -- 禁瞬移模式（完全禁瞬移 或 地表禁瞬移且当前处于地表）：
        -- 仅允许紧跟在玩家身边且物理无遮挡直达传送口的石虾通行（避免洞口/虫洞强行吸走远处石虾）
        if mode == "disable" or (mode == "surface_disable" and not IsCaveWorld(world)) then
            return local_res == "REACHED_TARGET" and dsq <= PORTAL_NEAR_DIST_SQ
        end

        -- 智能模式 ("smart")：
        --   1. 若物理直达玩家（含开放环境 24 单位内，例如在洞穴带石虾走到绳子旁），放行；
        --   2. 若玩家在另一侧围墙外或距离超过 24 单位且直线被墙/水阻挡，则检查玩家侧是否被围；
        --      若石虾已处于离屏休眠且距离较远 (> 24 单位) 或直线被墙阻隔，则不强行吸走。
        if local_res == "REACHED_TARGET" then
            return true
        end

        -- 石虾与玩家之间存在墙/水阻隔（例如在超大 >24 格围栏院落内，玩家已走到院外洞口/虫洞旁）
        local has_los = false
        if world ~= nil and world.Pathfinder ~= nil and world.Pathfinder.IsClear ~= nil then
            has_los = world.Pathfinder:IsClear(rx, 0, rz, px, 0, pz, { ignorewalls = false, ignorecreep = true }) == true
        end
        if has_los then
            return true
        end

        -- 无直线通视且局部搜索未能直接走到玩家：
        -- 在地表或石虾已离屏时，一律不强行隔墙/远距拉走；
        -- 在洞穴且石虾未休眠、未陷入局部围闭时（例如洞穴走廊转弯跟在身后），仍放行随行上地表。
        if not IsCaveWorld(world) or rocky:IsAsleep() then
            return false
        end
        return dsq <= CAVE_AWAKE_PORTAL_DIST_SQ
    end

    local active_blocked_interior = nil

    -- ========================================================================
    -- Hook 1：Follower:StartLeashing / StopLeashing / CanFollowLeaderToInterior
    -- ========================================================================
    env.AddComponentPostInit("follower", function(self)
        local mt = getmetatable(self)
        if mt == nil or mt._qol_rocky_leash_hooked then
            return
        end
        mt._qol_rocky_leash_hooked = true

        local old_start_leashing = mt.StartLeashing
        local old_stop_leashing = mt.StopLeashing
        local old_can_follow_interior = mt.CanFollowLeaderToInterior

        if type(old_can_follow_interior) == "function" then
            mt.CanFollowLeaderToInterior = function(cmp, exit_destination)
                if active_blocked_interior ~= nil
                    and cmp ~= nil
                    and cmp.inst ~= nil
                    and active_blocked_interior[cmp.inst]
                then
                    return false
                end
                return old_can_follow_interior(cmp, exit_destination)
            end
        end

        if type(old_stop_leashing) == "function" then
            mt.StopLeashing = function(cmp)
                if cmp ~= nil and cmp.inst ~= nil then
                    CleanupPendingSearch(cmp.inst)
                end
                return old_stop_leashing(cmp)
            end
        end

        if type(old_start_leashing) ~= "function" then
            return
        end

        mt.StartLeashing = function(cmp)
            if cmp == nil or not IsRocky(cmp.inst) then
                return old_start_leashing(cmp)
            end

            local inst = cmp.inst
            -- 先清理可能残留的旧监听器与异步寻路句柄（同时顺带规避原版重复 StartLeashing 泄漏）
            if cmp.StopLeashing ~= nil then
                cmp:StopLeashing()
            end

            old_start_leashing(cmp)

            local raw_port = inst.portnearleader
            if type(raw_port) ~= "function" then
                return
            end

            inst:RemoveEventCallback("entitysleep", raw_port)

            if not inst._qol_rocky_lifecycle_hooked then
                inst._qol_rocky_lifecycle_hooked = true
                inst:ListenForEvent("onremove", CleanupPendingSearch)
                inst:ListenForEvent("entitywake", function(ent)
                    CleanupPendingSearch(ent)
                    ent._qol_rocky_leash_blocked = nil
                end)
            end

            local function wrapped_port()
                if not inst:IsValid() then
                    return
                end
                local leader = cmp.leader
                if leader == nil or not leader:IsValid() then
                    return
                end
                if leader:IsAsleep() and not leader:HasTag("follower_leash") then
                    return
                end

                local rx, _, rz = inst.Transform:GetWorldPosition()
                local lx, _, lz = leader.Transform:GetWorldPosition()
                local dx = lx - rx
                local dz = lz - rz
                if dx * dx + dz * dz <= LEASH_DIST_SQ then
                    return
                end

                -- 提前对齐 SW 水面 / 哈姆雷特室内原版短路条件，避免无意义的寻路开销
                if leader.GetIsOnWater ~= nil and leader:GetIsOnWater() then
                    local exit_enum = rawget(GLOBAL, "EXIT_DESTINATION")
                    if cmp.CanFollowLeaderThroughExit ~= nil
                        and type(exit_enum) == "table"
                        and exit_enum.WATER ~= nil
                        and not cmp:CanFollowLeaderThroughExit(exit_enum.WATER)
                    then
                        return
                    end
                end
                if inst.UpdateIsInInterior ~= nil and inst.CheckIsInInterior ~= nil then
                    inst:UpdateIsInInterior()
                    if inst:CheckIsInInterior() then
                        return
                    end
                end

                local world = GetWorldSafe()
                local in_cave = IsCaveWorld(world)

                -- 模式 2 / 模式 3：完全禁瞬移或地表禁瞬移
                if mode == "disable" or (mode == "surface_disable" and not in_cave) then
                    MarkLeashBlocked(inst, rx, rz)
                    return
                end

                -- 模式 1 ("smart")，以及 "surface_disable" 在洞穴内仍做围闭防护：
                local map = world ~= nil and world.Map or nil
                if AreOnDifferentIslands(map, rx, rz, lx, lz) then
                    MarkLeashBlocked(inst, rx, rz)
                    return
                end

                local local_res = CheckLocalPhysicalEscape(inst, leader, lx, lz, LOCAL_SCAN_RADIUS_LEASH)
                if local_res == "TRAPPED" then
                    MarkLeashBlocked(inst, rx, rz)
                    return
                end
                if local_res == "REACHED_TARGET" then
                    inst._qol_rocky_leash_blocked = nil
                    return raw_port()
                end

                -- 局部扫描逃出 20 单位后，使用原版 C++ Pathfinder 检查宏观围墙/封闭半岛
                local pathfinder = world ~= nil and world.Pathfinder or nil
                local pathcaps = { ignorewalls = false, ignorecreep = true }
                if pathfinder == nil then
                    inst._qol_rocky_leash_blocked = nil
                    return raw_port()
                end

                if pathfinder.IsClear ~= nil
                    and pathfinder:IsClear(rx, 0, rz, lx, 0, lz, pathcaps)
                then
                    inst._qol_rocky_leash_blocked = nil
                    return raw_port()
                end

                if pathfinder.SubmitSearch == nil or pathfinder.GetSearchStatus == nil then
                    inst._qol_rocky_leash_blocked = nil
                    return raw_port()
                end

                CleanupPendingSearch(inst)

                local handle = pathfinder:SubmitSearch(rx, 0, rz, lx, 0, lz, pathcaps)
                if handle == nil then
                    MarkLeashBlocked(inst, rx, rz)
                    return
                end

                inst._qol_rocky_search_handle = handle
                local deadline = GetTimeSafe() + ASYNC_POLL_TIMEOUT
                local poll_period = rawget(GLOBAL, "FRAMES") or (1 / 30)

                inst._qol_rocky_search_task = world:DoPeriodicTask(poll_period, function()
                    if not inst:IsValid()
                        or not inst:IsAsleep()
                        or cmp.leader ~= leader
                        or not leader:IsValid()
                        or (leader:IsAsleep() and not leader:HasTag("follower_leash"))
                    then
                        CleanupPendingSearch(inst)
                        return
                    end

                    local status = pathfinder:GetSearchStatus(handle)
                    if status == STATUS_CALCULATING then
                        if GetTimeSafe() < deadline then
                            return
                        end
                        -- 超时未算出路径：保守拦截防止意外闪现越狱
                        CleanupPendingSearch(inst)
                        MarkLeashBlocked(inst, rx, rz)
                        return
                    end

                    CleanupPendingSearch(inst)

                    if status == STATUS_FOUNDPATH then
                        inst._qol_rocky_leash_blocked = nil
                        raw_port()
                    else
                        MarkLeashBlocked(inst, rx, rz)
                    end
                end)
            end

            inst.portnearleader = wrapped_port
            inst:ListenForEvent("entitysleep", wrapped_port)
        end
    end)

    -- ========================================================================
    -- Hook 2：Teleporter:Activate / Teleport（虫洞防越狱）
    -- ========================================================================
    local active_blocked_teleports = nil

    env.AddComponentPostInit("teleporter", function(self)
        local mt = getmetatable(self)
        if mt == nil or mt._qol_rocky_teleporter_hooked then
            return
        end
        if type(mt.Activate) ~= "function" or type(mt.Teleport) ~= "function" then
            return
        end
        mt._qol_rocky_teleporter_hooked = true

        local old_activate = mt.Activate
        local old_teleport = mt.Teleport

        mt.Teleport = function(cmp, obj)
            if active_blocked_teleports ~= nil and obj ~= nil and active_blocked_teleports[obj] then
                return
            end
            return old_teleport(cmp, obj)
        end

        mt.Activate = function(cmp, doer)
            local blocked = nil
            if doer ~= nil
                and doer:IsValid()
                and doer:HasTag("player")
                and doer.components ~= nil
                and doer.components.leader ~= nil
                and doer.components.leader.followers ~= nil
            then
                for follower in pairs(doer.components.leader.followers) do
                    if IsRocky(follower) and not CanRockyFollowThroughPortal(follower, doer) then
                        blocked = blocked or {}
                        blocked[follower] = true
                    end
                end
            end

            if blocked == nil then
                return old_activate(cmp, doer)
            end

            local prev_blocked = active_blocked_teleports
            active_blocked_teleports = blocked
            local ok, r1, r2, r3 = pcall(old_activate, cmp, doer)
            active_blocked_teleports = prev_blocked
            if not ok then
                GLOBAL.error(r1)
            end
            return r1, r2, r3
        end
    end)

    -- ========================================================================
    -- Hook 3：SaveIndex:GetSaveFollowers（洞穴/远古/火山等跨世界防越狱）
    -- ========================================================================
    local function InstallSaveIndexHook()
        local save_index_class = rawget(GLOBAL, "SaveIndex")
        if save_index_class == nil then
            local sgi = rawget(GLOBAL, "SaveGameIndex")
            if sgi ~= nil then
                save_index_class = getmetatable(sgi)
            end
        end
        if save_index_class == nil
            or save_index_class._qol_rocky_savefollowers_hooked
            or type(save_index_class.GetSaveFollowers) ~= "function"
        then
            return
        end
        save_index_class._qol_rocky_savefollowers_hooked = true

        local old_get_save_followers = save_index_class.GetSaveFollowers
        save_index_class.GetSaveFollowers = function(self, doer, exit_destination)
            if doer ~= nil
                and doer:IsValid()
                and doer.components ~= nil
                and doer.components.leader ~= nil
                and doer.components.leader.followers ~= nil
            then
                local to_detach = nil
                for follower in pairs(doer.components.leader.followers) do
                    if IsRocky(follower) and not CanRockyFollowThroughPortal(follower, doer) then
                        to_detach = to_detach or {}
                        table.insert(to_detach, follower)
                    end
                end
                if to_detach ~= nil then
                    -- 与原版 GetSaveFollowers 无法通过出口时的分支一致：
                    -- 仅解除跟随关系让石虾安全留在当前世界围墙内，不触发 Remove() 也不打进跨世界 followers 包。
                    for i = 1, #to_detach do
                        doer.components.leader:RemoveFollower(to_detach[i])
                    end
                end
            end
            return old_get_save_followers(self, doer, exit_destination)
        end
    end

    env.AddGamePostInit(InstallSaveIndexHook)
    env.AddSimPostInit(InstallSaveIndexHook)

    -- ========================================================================
    -- Hook 4：哈姆雷特 InteriorSpawner:ExecuteTeleport（室内门防越狱）
    -- ========================================================================
    env.AddComponentPostInit("interiorspawner", function(self)
        local mt = getmetatable(self)
        if mt == nil or mt._qol_rocky_interior_hooked then
            return
        end
        if type(mt.ExecuteTeleport) ~= "function" then
            return
        end
        mt._qol_rocky_interior_hooked = true

        local old_execute = mt.ExecuteTeleport

        mt.ExecuteTeleport = function(cmp, doer, destination, direction)
            local blocked = nil
            if doer ~= nil
                and doer:IsValid()
                and doer:HasTag("player")
                and doer.components ~= nil
                and doer.components.leader ~= nil
                and doer.components.leader.followers ~= nil
            then
                for follower in pairs(doer.components.leader.followers) do
                    if IsRocky(follower) and not CanRockyFollowThroughPortal(follower, doer) then
                        blocked = blocked or {}
                        blocked[follower] = true
                    end
                end
            end

            if blocked == nil then
                return old_execute(cmp, doer, destination, direction)
            end

            local prev_blocked = active_blocked_interior
            active_blocked_interior = blocked
            local ok, r1, r2, r3 = pcall(old_execute, cmp, doer, destination, direction)
            active_blocked_interior = prev_blocked
            if not ok then
                GLOBAL.error(r1)
            end
            return r1, r2, r3
        end
    end)
end

return RockyLeashTweaks
