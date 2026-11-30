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

local function IsGroundOverlayPath(filepath)
    if type(filepath) ~= "string" then
        return false
    end
    return filepath == GROUND_OVERLAY_TARGET or filepath == "/" .. GROUND_OVERLAY_TARGET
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
    local road_shader = ROAD_SHADER_BY_MODE[mode]
    if road_shader == nil then
        return
    end

    local road_noise = ROAD_NOISE_BY_MODE[mode]
    local cobble_noise = COBBLEROAD_NOISE_BY_MODE[mode]
    local include_turfs = (road_noise ~= nil and cobble_noise ~= nil)

    -- 1. 在 LoadPrefabFile("prefabs/global") 之前拦截 ground_overlay.ksh 路径解析
    if include_turfs and type(GLOBAL.resolvefilepath) == "function" then
        if not GLOBAL._qol_snow_resolve_wrapped then
            local orig_resolvefilepath = GLOBAL.resolvefilepath
            GLOBAL._qol_snow_resolve_wrapped = true
            GLOBAL._qol_snow_orig_resolvefilepath = orig_resolvefilepath
            GLOBAL.resolvefilepath = function(filepath, ...)
                if GLOBAL._qol_snow_turfs_active and IsGroundOverlayPath(filepath) then
                    return orig_resolvefilepath(GROUND_OVERLAY_CUSTOM, ...)
                end
                return orig_resolvefilepath(filepath, ...)
            end
        end
        GLOBAL._qol_snow_turfs_active = true
    else
        GLOBAL._qol_snow_turfs_active = false
    end

    -- 2. 安装底层 C++ 渲染管理器原型 Hook（支持热重载与跨世界跳转）
    local function InstallNativeHooks()
        -- 同步更新 TheSim 资源路径映射（兼容游戏已启动后再从模组菜单开启本功能）
        if include_turfs and GLOBAL.TheSim ~= nil and GLOBAL.TheSim.OnAssetPathResolve ~= nil then
            local resolved_overlay = GLOBAL.resolvefilepath(GROUND_OVERLAY_CUSTOM)
            if type(resolved_overlay) == "string" and resolved_overlay ~= "" then
                GLOBAL.TheSim:OnAssetPathResolve(GROUND_OVERLAY_TARGET, resolved_overlay)
            end
        end

        -- 2a. 拦截 RoadManager:SetStripEffect（自然生成泥土小径与卵石大道）
        local rm = GLOBAL.rawget(GLOBAL, "RoadManager")
        local rm_mt = rm ~= nil and GLOBAL.getmetatable(rm) or nil
        local rm_idx = rm_mt ~= nil and rm_mt.__index or nil
        if type(rm_idx) == "table" and type(rm_idx.SetStripEffect) == "function" then
            rm_idx._qol_road_shader = road_shader
            if not rm_idx._qol_road_shader_hooked then
                local orig_set_strip_effect = rm_idx.SetStripEffect
                rm_idx._qol_road_shader_hooked = true
                rm_idx.SetStripEffect = function(self, strip, effect_path, ...)
                    local replacement = rm_idx._qol_road_shader
                    if replacement ~= nil and effect_path == "shaders/road.ksh" then
                        effect_path = replacement
                    end
                    return orig_set_strip_effect(self, strip, effect_path, ...)
                end
            end
        end

        -- 2b. 拦截 MapLayerManager:CreateRenderLayer（卵石路 GROUND.ROAD 与石板路 GROUND.COBBLEROAD 地皮）
        local mlm = GLOBAL.rawget(GLOBAL, "MapLayerManager")
        local mlm_mt = mlm ~= nil and GLOBAL.getmetatable(mlm) or nil
        local mlm_idx = mlm_mt ~= nil and mlm_mt.__index or nil
        if type(mlm_idx) == "table" and type(mlm_idx.CreateRenderLayer) == "function" then
            mlm_idx._qol_road_turfs_enabled = include_turfs
            mlm_idx._qol_road_noise_tex = road_noise
            mlm_idx._qol_cobble_noise_tex = cobble_noise

            if not mlm_idx._qol_road_layer_hooked then
                local orig_create_render_layer = mlm_idx.CreateRenderLayer
                mlm_idx._qol_road_layer_hooked = true
                mlm_idx.CreateRenderLayer = function(self, tile_type, atlas_path, image_path, noise_path, ...)
                    if mlm_idx._qol_road_turfs_enabled and type(atlas_path) == "string" then
                        local ground_tbl = GLOBAL.rawget(GLOBAL, "GROUND")
                        if ground_tbl ~= nil then
                            local road_id = GLOBAL.rawget(ground_tbl, "ROAD")
                            local cobble_id = GLOBAL.rawget(ground_tbl, "COBBLEROAD")

                            -- 严格核对 cobblestone.xml / stoneroad.xml，排除 minimap(map_edge.xml) 与海难内涝(flood.xml)
                            if road_id ~= nil and tile_type == road_id
                                and mlm_idx._qol_road_noise_tex ~= nil
                                and string.find(atlas_path, "cobblestone", 1, true) ~= nil
                            then
                                noise_path = GLOBAL.resolvefilepath(mlm_idx._qol_road_noise_tex)
                            elseif cobble_id ~= nil and tile_type == cobble_id
                                and mlm_idx._qol_cobble_noise_tex ~= nil
                                and string.find(atlas_path, "stoneroad", 1, true) ~= nil
                            then
                                noise_path = GLOBAL.resolvefilepath(mlm_idx._qol_cobble_noise_tex)
                            end
                        end
                    end
                    return orig_create_render_layer(self, tile_type, atlas_path, image_path, noise_path, ...)
                end
            end
        end
    end

    -- 关键时序保障：Start() 中 require("gamelogic") 早于 Check_Mods (GamePostInit) 执行，
    -- 因此必须在 LoadAssets 内的 ModManager:RegisterPrefabs 阶段提前完成原生原型挂载。
    local mod_mgr = GLOBAL.rawget(GLOBAL, "ModManager")
    if type(mod_mgr) == "table" and type(mod_mgr.RegisterPrefabs) == "function" then
        if not mod_mgr._qol_snow_reg_wrapped then
            local orig_register_prefabs = mod_mgr.RegisterPrefabs
            mod_mgr._qol_snow_reg_wrapped = true
            mod_mgr.RegisterPrefabs = function(self, ...)
                local ret = orig_register_prefabs(self, ...)
                if mod_mgr._qol_snow_install_fn ~= nil then
                    mod_mgr._qol_snow_install_fn()
                end
                return ret
            end
        end
        mod_mgr._qol_snow_install_fn = InstallNativeHooks
    end

    if env.AddGamePostInit ~= nil then
        env.AddGamePostInit(InstallNativeHooks)
    end
end

return SnowVisibleRoads
