-- ============================================================================
-- 模块 23：切斯特眼骨及全 DLC 宠物箱召唤物地图位置显示（EyeboneMapIcons）
-- 覆盖：切斯特眼骨（普通/冰切/影切、睁眼/闭眼）、海难帕克姆鱼骨、哈姆雷特鸟箱砂囊石与鸟箱蛋。
-- 复用共享核心 MapCoordCore，日常游玩零每帧开销（0.000ms），不写入存档。
--
-- 双模式可见性：
--   - "always"（全图穿雾显示，默认）：通过 MapScreen 浮层（EyeboneMapOverlay）渲染专属
--     徽章与名称标签，穿透战争迷雾全图实时可见；玩家随身携带时自动隐藏，放在地面或存入
--     外部箱子/地上背包/停泊船舱时精准定位并标注容器提示。
--   - "explored"（仅已探索区域）：挂载引擎原生 MiniMapEntity（优先级 9），天然遵守战争
--     迷雾；放入外部箱子/地上背包时自动通过轻量不存盘代理实体（persists = false）跟随
--     容器坐标显示，随身携带或进入哈姆雷特室内自动隐藏。
-- ============================================================================

local EyeboneMapIcons = {}

EyeboneMapIcons.ATLAS = "images/eyebone_map_icons.xml"

local ACCENT_NORMAL = { 232 / 255, 190 / 255, 92 / 255, 1 }
local ACCENT_SNOW   = { 146 / 255, 206 / 255, 240 / 255, 1 }
local ACCENT_SHADOW = { 188 / 255, 146 / 255, 232 / 255, 1 }
local ACCENT_PACKIM = { 104 / 255, 204 / 255, 196 / 255, 1 }
local ACCENT_ROBIN  = { 186 / 255, 204 / 255, 108 / 255, 1 }
local ACCENT_EGG    = { 232 / 255, 184 / 255, 96 / 255, 1 }
local ACCENT_MUTED  = { 172 / 255, 166 / 255, 156 / 255, 1 }

local TRACKED_DEFS = {
    chester_eyebone = {
        name = "切斯特眼骨",
        default_icon = "qol_eyebone_normal.tex",
        priority = 9,
    },
    packim_fishbone = {
        name = "帕克姆鱼骨",
        default_icon = "qol_packim_fishbone.tex",
        priority = 9,
    },
    ro_bin_gizzard_stone = {
        name = "鸟箱砂囊石",
        default_icon = "qol_robin_stone.tex",
        priority = 9,
    },
    roc_robin_egg = {
        name = "鸟箱蛋",
        default_icon = "qol_robin_egg.tex",
        priority = 9,
    },
}

-- 已追踪的目标实体表：[inst] = def
local _tracked = {}
local _mode = "off"

local function GetCurrentPlayer()
    local get_player = rawget(_G, "GetPlayer")
    if type(get_player) == "function" then
        return get_player()
    end
    return nil
end

local function GetGrandOwnerSafe(inst)
    local cur = inst
    for _ = 1, 8 do
        local invitem = cur.components and cur.components.inventoryitem or nil
        local owner = invitem and invitem.owner or nil
        if owner == nil or not owner:IsValid() or owner == cur then
            break
        end
        cur = owner
    end
    if cur == inst then
        return nil
    end
    return cur
end

-- 解析实体当前对应的图标名、中文名称与边框强调色
function EyeboneMapIcons.ResolveVisual(inst, def)
    local prefab = inst.prefab
    local invitem = inst.components and inst.components.inventoryitem or nil
    local img = invitem and invitem.imagename or nil

    if prefab == "chester_eyebone" then
        local is_closed = (inst.respawntask ~= nil)
            or (type(img) == "string" and string.find(img, "closed", 1, true) ~= nil)
        local state = inst.EyeboneState
        if state == "SNOW" then
            return is_closed and "qol_eyebone_snow_closed.tex" or "qol_eyebone_snow.tex",
                "冰切眼骨",
                is_closed and ACCENT_MUTED or ACCENT_SNOW
        elseif state == "SHADOW" then
            return is_closed and "qol_eyebone_shadow_closed.tex" or "qol_eyebone_shadow.tex",
                "影切眼骨",
                is_closed and ACCENT_MUTED or ACCENT_SHADOW
        else
            return is_closed and "qol_eyebone_normal_closed.tex" or "qol_eyebone_normal.tex",
                "切斯特眼骨",
                is_closed and ACCENT_MUTED or ACCENT_NORMAL
        end
    elseif prefab == "packim_fishbone" then
        local is_dead = (inst.respawntask ~= nil) or img == "packim_fishbone_dead"
        return is_dead and "qol_packim_fishbone_dead.tex" or "qol_packim_fishbone.tex",
            "帕克姆鱼骨",
            is_dead and ACCENT_MUTED or ACCENT_PACKIM
    elseif prefab == "ro_bin_gizzard_stone" then
        local is_closed = (inst.respawntask ~= nil) or img == "ro_bin_gem_closed"
        return is_closed and "qol_robin_stone_closed.tex" or "qol_robin_stone.tex",
            "鸟箱砂囊石",
            is_closed and ACCENT_MUTED or ACCENT_ROBIN
    elseif prefab == "roc_robin_egg" then
        return "qol_robin_egg.tex", "鸟箱蛋", ACCENT_EGG
    end

    return (def and def.default_icon) or "qol_eyebone_normal.tex",
        (def and def.name) or tostring(prefab or ""),
        ACCENT_NORMAL
end

-- 解析当前应显示的宿主实体与容器位置后缀：
--   返回 anchor_ent, suffix_str, is_external_container
--   若随身携带、在驾驶船舱内、在哈姆雷特室内或隐藏共享树根箱内，则返回 nil（隐藏）
function EyeboneMapIcons.ResolveAnchor(inst)
    if inst == nil or not inst:IsValid() then
        return nil, nil, false
    end

    local invitem = inst.components and inst.components.inventoryitem or nil
    local is_held = (invitem ~= nil and invitem:IsHeld())

    if not is_held then
        if inst:HasTag("INTERIOR_LIMBO") or inst:HasTag("INLIMBO") then
            return nil, nil, false
        end
        return inst, "", false
    end

    local grand_owner = GetGrandOwnerSafe(inst)
    if grand_owner == nil or not grand_owner:IsValid() then
        return nil, nil, false
    end

    local player = GetCurrentPlayer()
    if player ~= nil and grand_owner == player then
        -- 玩家随身携带（主物品栏 / 光标手持 / 穿戴背包）时隐藏，避免遮挡人物头像
        return nil, nil, false
    end

    -- 玩家当前正在驾驶的船舱内也与玩家重合，隐藏避免遮挡
    if player ~= nil
        and player.components ~= nil
        and player.components.driver ~= nil
        and player.components.driver.vehicle == grand_owner
    then
        return nil, nil, false
    end

    -- 隔离哈姆雷特室内实体与隐藏在原点的共享树根箱本体
    if grand_owner:HasTag("INTERIOR_LIMBO") or grand_owner:HasTag("INLIMBO") then
        return nil, nil, false
    end
    if grand_owner.prefab == "roottrunk" then
        return nil, nil, false
    end

    local suffix = " (箱内)"
    local cont = grand_owner.components and grand_owner.components.container or nil
    if grand_owner:HasTag("boat") or (cont ~= nil and cont.type == "boat") then
        suffix = " (船舱)"
    elseif grand_owner.components ~= nil and grand_owner.components.equippable ~= nil then
        suffix = " (包内)"
    elseif cont == nil then
        suffix = " (被拾走)"
    end

    return grand_owner, suffix, true
end

local function CleanupProxy(inst)
    local proxy = inst ~= nil and inst._qol_eyebone_map_proxy or nil
    if proxy ~= nil then
        inst._qol_eyebone_map_proxy = nil
        if proxy:IsValid() then
            proxy:Remove()
        end
    end
end

local function SyncNativeIcon(inst, def)
    if _mode ~= "explored" then
        return
    end
    if inst == nil or not inst:IsValid() then
        CleanupProxy(inst)
        return
    end

    local anchor, _, is_external = EyeboneMapIcons.ResolveAnchor(inst)
    local icon = EyeboneMapIcons.ResolveVisual(inst, def)
    local priority = (def and def.priority) or 9

    if anchor == nil then
        if inst.MiniMapEntity ~= nil and inst.MiniMapEntity.SetEnabled ~= nil then
            inst.MiniMapEntity:SetEnabled(false)
        end
        CleanupProxy(inst)
        return
    end

    if not is_external then
        -- 在地面上：直接启用实体自身 MiniMapEntity
        CleanupProxy(inst)
        local mm = inst.MiniMapEntity or inst.entity:AddMiniMapEntity()
        if mm ~= nil then
            mm:SetIcon(icon)
            if mm.SetPriority ~= nil then
                mm:SetPriority(priority)
            end
            if mm.SetEnabled ~= nil then
                mm:SetEnabled(true)
            end
        end
    else
        -- 在外部容器/地上背包/停泊船舱内：本体处于 INLIMBO 被引擎隐藏，挂载轻量不存盘代理实体跟随容器
        if inst.MiniMapEntity ~= nil and inst.MiniMapEntity.SetEnabled ~= nil then
            inst.MiniMapEntity:SetEnabled(false)
        end
        local proxy = inst._qol_eyebone_map_proxy
        if proxy == nil or not proxy:IsValid() then
            local CreateEntity = rawget(_G, "CreateEntity")
            if type(CreateEntity) == "function" then
                proxy = CreateEntity()
                proxy.entity:AddTransform()
                proxy.entity:AddMiniMapEntity()
                proxy:AddTag("NOCLICK")
                proxy:AddTag("FX")
                proxy.persists = false
                inst._qol_eyebone_map_proxy = proxy
            end
        end
        if proxy ~= nil and proxy:IsValid() then
            if proxy.parent ~= anchor then
                anchor:AddChild(proxy)
                proxy.Transform:SetPosition(0, 0, 0)
            end
            local mm = proxy.MiniMapEntity
            if mm ~= nil then
                mm:SetIcon(icon)
                if mm.SetPriority ~= nil then
                    mm:SetPriority(priority)
                end
                if mm.SetEnabled ~= nil then
                    mm:SetEnabled(true)
                end
            end
        end
    end
end

function EyeboneMapIcons.SyncAllNativeIcons()
    if _mode ~= "explored" then
        return
    end
    for inst, def in pairs(_tracked) do
        if inst == nil or not inst:IsValid() then
            CleanupProxy(inst)
            _tracked[inst] = nil
        else
            SyncNativeIcon(inst, def)
        end
    end
end

-- 返回大地图浮层当前应显示的全部目标列表
function EyeboneMapIcons.GetActiveEntries()
    local list = {}
    for inst, def in pairs(_tracked) do
        if inst == nil or not inst:IsValid() then
            CleanupProxy(inst)
            _tracked[inst] = nil
        else
            local anchor, suffix = EyeboneMapIcons.ResolveAnchor(inst)
            if anchor ~= nil and anchor.Transform ~= nil then
                local wx, _, wz = anchor.Transform:GetWorldPosition()
                if wx ~= nil and wz ~= nil then
                    local icon, base_name, accent = EyeboneMapIcons.ResolveVisual(inst, def)
                    table.insert(list, {
                        inst = inst,
                        anchor = anchor,
                        wx = wx,
                        wz = wz,
                        icon = icon,
                        label = base_name .. (suffix or ""),
                        accent = accent,
                    })
                end
            end
        end
    end
    return list
end

local function TrackInstance(inst, def)
    if inst == nil or not inst:IsValid() or _tracked[inst] ~= nil then
        return
    end
    _tracked[inst] = def

    inst:ListenForEvent("onremove", function(e)
        CleanupProxy(e)
        _tracked[e] = nil
    end)

    if _mode == "explored" then
        local function ScheduleSync(e)
            if e == nil or not e:IsValid() then
                return
            end
            if e._qol_eyebone_sync_task ~= nil then
                return
            end
            e._qol_eyebone_sync_task = e:DoTaskInTime(0, function(target)
                target._qol_eyebone_sync_task = nil
                SyncNativeIcon(target, def)
            end)
        end

        inst:ListenForEvent("ondropped", ScheduleSync)
        inst:ListenForEvent("onputininventory", ScheduleSync)
        inst:ListenForEvent("imagechange", ScheduleSync)
        inst:ListenForEvent("enterlimbo", ScheduleSync)
        inst:ListenForEvent("exitlimbo", ScheduleSync)

        -- 读档 OnLoad 与容器装载完成后再同步一次，确保初态准确
        ScheduleSync(inst)
    end
end

function EyeboneMapIcons.Init(env, mode)
    if mode ~= "always" and mode ~= "explored" then
        return
    end
    _mode = mode

    local GLOBAL = env.GLOBAL

    for prefab, def in pairs(TRACKED_DEFS) do
        env.AddPrefabPostInit(prefab, function(inst)
            TrackInstance(inst, def)
        end)
    end

    if mode == "explored" then
        -- 打开大地图瞬间重新校验一次容器归属（例如把装着眼骨的地上背包背回身上）
        env.AddClassPostConstruct("screens/mapscreen", function(self)
            local old_become_active = self.OnBecomeActive
            self.OnBecomeActive = function(scr, ...)
                EyeboneMapIcons.SyncAllNativeIcons()
                if old_become_active ~= nil then
                    return old_become_active(scr, ...)
                end
            end
        end)
        return
    end

    -- 全图穿雾模式：复用共享 MapCoordCore 与 EyeboneMapOverlay 大地图浮层
    local MapCoordCore = GLOBAL.require("map_coord_core")
    local EyeboneMapOverlay = GLOBAL.require("widgets/eyebone_map_overlay")

    MapCoordCore.EnsureHook(env)

    env.AddClassPostConstruct("screens/mapscreen", function(self)
        if self.minimap == nil then
            return
        end

        local overlay = self:AddChild(EyeboneMapOverlay(self.minimap))
        self._qol_eyebone_overlay = overlay
        self.minimap._qol_eyebone_overlay = overlay

        local old_become_active = self.OnBecomeActive
        self.OnBecomeActive = function(scr, ...)
            MapCoordCore.ResetPan(scr.minimap)
            local ret = old_become_active(scr, ...)
            overlay:Refresh()
            return ret
        end

        local old_onupdate = self.OnUpdate
        self.OnUpdate = function(scr, dt, ...)
            local ret = old_onupdate(scr, dt, ...)
            overlay:Refresh()
            return ret
        end
    end)
end

return EyeboneMapIcons
