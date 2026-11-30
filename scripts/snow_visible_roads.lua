-- ============================================================================
-- 模块 7：冬季积雪显露道路 (Snow Visible Roads)
-- 适用范围：本体 / 巨人国 / 海难 / 哈姆雷特（API Version 6）
--
-- 设计原理（0.000ms CPU 开销、零实体、零存档侵入）：
--   1. 自然生成道路 (RoadManager：泥土小径 & 自然卵石大道)：
--      在 LoadAssets -> ModManager:RegisterPrefabs 阶段（早于 DoInitGame）挂载
--      RoadManager 原型方法 SetStripEffect，将原版 "shaders/road.ksh" 替换为
--      自定义着色器（仅对 GROUND_COL0.r > 0.5 的冬季纯白积雪层抑制/削减积雪混合，
--      春季 mud.tex 半透明水渍保持 100% 原版效果）。
--   2. 地皮类道路 (GROUND.ROAD 卵石路地皮 & GROUND.COBBLEROAD 石板路地皮)：
--      全 DLC 共 56 张原版地皮噪点贴图 Alpha 恒为 1.0，且原版 ground_overlay.ksh
--      未使用 noise.a。本模块将 "shaders/ground_overlay.ksh" 重定向至
--      "shaders/qol_ground_overlay.ksh"，并在 MapLayerManager:CreateRenderLayer
--      仅为 cobblestone (GROUND.ROAD) 与 stoneroad (GROUND.COBBLEROAD) 注入携带
--      模式权重的专属无缝噪点贴图（排除了 minimap 的 map_edge 与海难 flood）。
--      草地/森林等其余全部地皮因 noise.a == 1.0 保持 100% 原版雪景，草叉随时挖铺实时生效。
-- ============================================================================

local SnowVisibleRoads = {}

local ROAD_SHADER_BY_MODE = {
    frost = "shaders/qol_road_frost.ksh",
    clear = "shaders/qol_road_clear.ksh",
    natural_frost = "shaders/qol_road_frost.ksh",
    natural_clear = "shaders/qol_road_clear.ksh",
}

local ROAD_NOISE_BY_MODE = {
    frost = "images/qol_road_noise_frost.tex",
    clear = "images/qol_road_noise_clear.tex",
}

local COBBLEROAD_NOISE_BY_MODE = {
    frost = "images/qol_cobbleroad_noise_frost.tex",
    clear = "images/qol_cobbleroad_noise_clear.tex",
}

local GROUND_OVERLAY_TARGET = "shaders/ground_overlay.ksh"
local GROUND_OVERLAY_CUSTOM = "shaders/qol_ground_overlay.ksh"
local STATE_KEY = "_qol_snow_road_state"

local function IsGroundOverlayPath(filepath)
    if type(filepath) ~= "string" then
        return false
    end
    return filepath == GROUND_OVERLAY_TARGET or filepath == "/" .. GROUND_OVERLAY_TARGET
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

function SnowVisibleRoads.GetRequiredAssets(Asset, mode)
    local list = {}
    local road_shader = ROAD_SHADER_BY_MODE[mode]
    if road_shader == nil then
        return list
    end

    table.insert(list, Asset("SHADER", road_shader))

    local road_noise = ROAD_NOISE_BY_MODE[mode]
    local cobble_noise = COBBLEROAD_NOISE_BY_MODE[mode]
    if road_noise ~= nil and cobble_noise ~= nil then
        table.insert(list, Asset("SHADER", GROUND_OVERLAY_CUSTOM))
        table.insert(list, Asset("IMAGE", road_noise))
        table.insert(list, Asset("IMAGE", cobble_noise))
    end

    return list
end

function SnowVisibleRoads.Init(env, mode)
    local GLOBAL = env.GLOBAL
    local rawget = GLOBAL.rawget
    local rawset = GLOBAL.rawset
    local getmetatable = GLOBAL.getmetatable

    local road_shader = ROAD_SHADER_BY_MODE[mode]
    if road_shader == nil then
        return
    end

    local road_noise = ROAD_NOISE_BY_MODE[mode]
    local cobble_noise = COBBLEROAD_NOISE_BY_MODE[mode]
    local include_turfs = (road_noise ~= nil and cobble_noise ~= nil)

    local state = GetSharedState(GLOBAL)
    state.road_shader = road_shader
    state.road_noise = road_noise
    state.cobble_noise = cobble_noise
    state.turfs_active = include_turfs

    -- 1. 在 LoadPrefabFile("prefabs/global") 之前拦截 ground_overlay.ksh 路径解析
    local cur_resolve = rawget(GLOBAL, "resolvefilepath")
    if include_turfs and type(cur_resolve) == "function" then
        if not state.resolve_wrapped then
            local orig_resolvefilepath = cur_resolve
            state.resolve_wrapped = true
            state.orig_resolvefilepath = orig_resolvefilepath
            rawset(GLOBAL, "resolvefilepath", function(filepath, ...)
                if state.turfs_active and IsGroundOverlayPath(filepath) then
                    return orig_resolvefilepath(GROUND_OVERLAY_CUSTOM, ...)
                end
                return orig_resolvefilepath(filepath, ...)
            end)
        end
    end

    -- 2. 安装底层 C++ 渲染管理器原型 Hook（支持热重载与跨世界跳转）
    local function InstallNativeHooks()
        local resolve_fn = rawget(GLOBAL, "resolvefilepath")

        -- 同步更新 TheSim 资源路径映射（兼容游戏已启动后再从模组菜单开启本功能）
        local the_sim = rawget(GLOBAL, "TheSim")
        if state.turfs_active and the_sim ~= nil and the_sim.OnAssetPathResolve ~= nil and type(resolve_fn) == "function" then
            local resolved_overlay = resolve_fn(GROUND_OVERLAY_CUSTOM)
            if type(resolved_overlay) == "string" and resolved_overlay ~= "" then
                the_sim:OnAssetPathResolve(GROUND_OVERLAY_TARGET, resolved_overlay)
            end
        end

        -- 2a. 拦截 RoadManager:SetStripEffect（自然生成泥土小径与卵石大道）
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
                        effect_path = replacement
                    end
                    return orig_set_strip_effect(self, strip, effect_path, ...)
                end)
            end
        end

        -- 2b. 拦截 MapLayerManager:CreateRenderLayer（卵石路 GROUND.ROAD 与石板路 GROUND.COBBLEROAD 地皮）
        local mlm = rawget(GLOBAL, "MapLayerManager")
        local mlm_mt = mlm ~= nil and getmetatable(mlm) or nil
        local mlm_idx = mlm_mt ~= nil and mlm_mt.__index or nil
        if type(mlm_idx) == "table" then
            local cur_create_layer = rawget(mlm_idx, "CreateRenderLayer")
            if type(cur_create_layer) == "function" and not rawget(mlm_idx, "_qol_road_layer_hooked") then
                local orig_create_render_layer = cur_create_layer
                rawset(mlm_idx, "_qol_road_layer_hooked", true)
                rawset(mlm_idx, "CreateRenderLayer", function(self, tile_type, atlas_path, image_path, noise_path, ...)
                    if state.turfs_active and type(atlas_path) == "string" then
                        local ground_tbl = rawget(GLOBAL, "GROUND")
                        local r_fn = rawget(GLOBAL, "resolvefilepath")
                        if ground_tbl ~= nil and type(r_fn) == "function" then
                            local road_id = rawget(ground_tbl, "ROAD")
                            local cobble_id = rawget(ground_tbl, "COBBLEROAD")

                            -- 严格核对 cobblestone.xml / stoneroad.xml，排除 minimap(map_edge.xml) 与海难内涝(flood.xml)
                            if road_id ~= nil and tile_type == road_id
                                and state.road_noise ~= nil
                                and string.find(atlas_path, "cobblestone", 1, true) ~= nil
                            then
                                noise_path = r_fn(state.road_noise)
                            elseif cobble_id ~= nil and tile_type == cobble_id
                                and state.cobble_noise ~= nil
                                and string.find(atlas_path, "stoneroad", 1, true) ~= nil
                            then
                                noise_path = r_fn(state.cobble_noise)
                            end
                        end
                    end
                    return orig_create_render_layer(self, tile_type, atlas_path, image_path, noise_path, ...)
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

    if env.AddGamePostInit ~= nil then
        env.AddGamePostInit(InstallNativeHooks)
    end
end

return SnowVisibleRoads
