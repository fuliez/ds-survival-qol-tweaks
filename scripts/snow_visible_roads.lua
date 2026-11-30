-- ============================================================================
-- 模块 7：冬季积雪显露道路 (Snow Visible Roads)
-- 适用范围：本体 / 巨人国 / 海难 / 哈姆雷特（API Version 6）
--
-- 设计原理（0.000ms CPU 开销、零实体、零存档侵入）：
--   针对自然生成道路（RoadManager：蜿蜒泥土小径 & 猪王村自然卵石大道）：
--   在 LoadAssets -> ModManager:RegisterPrefabs 阶段（早于 DoInitGame）挂载
--   RoadManager 原型方法 SetStripEffect，将原版 "shaders/road.ksh" 替换为经过
--   resolvefilepath 解析后的模组着色器路径（仅对 GROUND_COL0.r > 0.5 的冬季纯白
--   积雪层抑制/削减积雪混合，巨人国春季 mud.tex 半透明水渍保持 100% 原版效果）。
--
-- 稳定性保障：
--   1. 单机版 C++ Road.cpp(218) 不会查询 TheSim:OnAssetPathResolve，而是直接以完整
--      解析路径作为 ResourceManager 的 Effect 键名；因此 SetStripEffect 必须传入
--      resolvefilepath(replacement)，并在解析异常时无条件回退原版 "shaders/road.ksh"。
--   2. 不再劫持全局硬编码的 "shaders/ground_overlay.ksh"，彻底杜绝冷启动时覆盖
--      prefabs/global 导致的底层句柄失效隐患。
-- ============================================================================

local SnowVisibleRoads = {}

local ROAD_SHADER_BY_MODE = {
    frost = "shaders/qol_road_frost.ksh",
    clear = "shaders/qol_road_clear.ksh",
    -- 兼容旧版存档已保存的配置值
    natural_frost = "shaders/qol_road_frost.ksh",
    natural_clear = "shaders/qol_road_clear.ksh",
}

local STATE_KEY = "_qol_snow_road_state"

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
    if road_shader == nil then
        return
    end

    local state = GetSharedState(GLOBAL)
    state.road_shader = road_shader

    -- 安装底层 C++ RoadManager 原型 Hook（支持冷启动、热启用与跨世界跳转）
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
end

return SnowVisibleRoads
