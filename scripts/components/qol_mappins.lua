-- ============================================================================
-- 世界级地图标点持久化与原生 MiniMapEntity 管理组件
-- 挂载在当前世界的 world 实体上（地上 / 洞穴 / 海难 / 火山 / 哈姆雷特各自独立保存）
--
-- 安全性设计：
--   1. 所有标点数据以纯 Lua 表存于本组件的 OnSave / OnLoad，不依赖自定义 Prefab。
--   2. 每个小旗子仅作为轻量纯表现实体（persists = false, FX, NOCLICK, 无物理无动画），
--      停用 Mod 后旧存档绝不会因找不到 Prefab 而崩溃。
--   3. 使用原生 MiniMapEntity:SetIcon 渲染小旗子，在任意分辨率/缩放/旋转下 100% 钉死地形。
-- ============================================================================

local PIN_COLORS = {
    { id = "red",    label = "红", icon = "qol_pin_red.tex",    rgba = { 228 / 255, 66 / 255,  54 / 255,  1 } },
    { id = "orange", label = "橙", icon = "qol_pin_orange.tex", rgba = { 238 / 255, 138 / 255, 40 / 255,  1 } },
    { id = "yellow", label = "黄", icon = "qol_pin_yellow.tex", rgba = { 242 / 255, 206 / 255, 56 / 255,  1 } },
    { id = "green",  label = "绿", icon = "qol_pin_green.tex",  rgba = { 78 / 255,  190 / 255, 88 / 255,  1 } },
    { id = "cyan",   label = "青", icon = "qol_pin_cyan.tex",   rgba = { 56 / 255,  188 / 255, 204 / 255, 1 } },
    { id = "blue",   label = "蓝", icon = "qol_pin_blue.tex",   rgba = { 72 / 255,  134 / 255, 235 / 255, 1 } },
    { id = "purple", label = "紫", icon = "qol_pin_purple.tex", rgba = { 164 / 255, 96 / 255,  222 / 255, 1 } },
    { id = "white",  label = "白", icon = "qol_pin_white.tex",  rgba = { 242 / 255, 238 / 255, 226 / 255, 1 } },
}

local COLOR_MAP = {}
for _, def in ipairs(PIN_COLORS) do
    COLOR_MAP[def.id] = def
end

local function NormalizeColor(color_id)
    if color_id ~= nil and COLOR_MAP[color_id] ~= nil then
        return color_id
    end
    return "red"
end

local function GetColorDef(color_id)
    return COLOR_MAP[NormalizeColor(color_id)]
end

local function SpawnPinIconEntity(pin)
    local ent = CreateEntity()
    ent.entity:AddTransform()
    local minimap = ent.entity:AddMiniMapEntity()

    ent:AddTag("FX")
    ent:AddTag("NOCLICK")
    ent:AddTag("DECOR")
    ent:AddTag("CLASSIFIED")
    ent.persists = false
    ent.entity:SetCanSleep(false)

    ent.Transform:SetPosition(pin.x, 0, pin.z)

    local cdef = GetColorDef(pin.color)
    minimap:SetIcon(cdef.icon)
    if minimap.SetPriority ~= nil then
        minimap:SetPriority(10)
    end
    if minimap.SetEnabled ~= nil then
        minimap:SetEnabled(true)
    end

    return ent
end

local QoLMapPins = Class(function(self, inst)
    self.inst = inst
    self.pins = {}
    self.entities = {}
    self.next_id = 1
    self.last_color = "red"
end)

QoLMapPins.COLORS = PIN_COLORS
QoLMapPins.GetColorDef = GetColorDef

function QoLMapPins:GetPins()
    return self.pins
end

function QoLMapPins:GetPinById(id)
    for _, pin in ipairs(self.pins) do
        if pin.id == id then
            return pin
        end
    end
    return nil
end

function QoLMapPins:GetLastColor()
    return NormalizeColor(self.last_color)
end

function QoLMapPins:SpawnAllEntities()
    for _, pin in ipairs(self.pins) do
        local ent = self.entities[pin.id]
        if ent == nil or not ent:IsValid() then
            self.entities[pin.id] = SpawnPinIconEntity(pin)
        end
    end
end

function QoLMapPins:ClearAllEntities()
    for id, ent in pairs(self.entities) do
        if ent ~= nil and ent:IsValid() then
            ent:Remove()
        end
        self.entities[id] = nil
    end
end

function QoLMapPins:AddPin(x, z, color, name)
    if type(x) ~= "number" or type(z) ~= "number" then
        return nil
    end
    local norm_color = NormalizeColor(color)
    local clean_name = ""
    if type(name) == "string" then
        clean_name = name:match("^%s*(.-)%s*$") or ""
    end

    local pin = {
        id = self.next_id,
        x = x,
        z = z,
        color = norm_color,
        name = clean_name,
    }
    self.next_id = self.next_id + 1
    self.last_color = norm_color

    table.insert(self.pins, pin)
    self.entities[pin.id] = SpawnPinIconEntity(pin)
    self.inst:PushEvent("qol_mappins_changed")
    return pin
end

function QoLMapPins:UpdatePin(id, color, name)
    local pin = self:GetPinById(id)
    if pin == nil then
        return false
    end

    local norm_color = NormalizeColor(color)
    local clean_name = ""
    if type(name) == "string" then
        clean_name = name:match("^%s*(.-)%s*$") or ""
    end

    pin.color = norm_color
    pin.name = clean_name
    self.last_color = norm_color

    local ent = self.entities[pin.id]
    if ent ~= nil and ent:IsValid() and ent.MiniMapEntity ~= nil then
        ent.MiniMapEntity:SetIcon(GetColorDef(norm_color).icon)
    else
        self.entities[pin.id] = SpawnPinIconEntity(pin)
    end

    self.inst:PushEvent("qol_mappins_changed")
    return true
end

function QoLMapPins:RemovePin(id)
    local removed = false
    for idx, pin in ipairs(self.pins) do
        if pin.id == id then
            table.remove(self.pins, idx)
            removed = true
            break
        end
    end

    local ent = self.entities[id]
    if ent ~= nil then
        if ent:IsValid() then
            ent:Remove()
        end
        self.entities[id] = nil
    end

    if removed then
        self.inst:PushEvent("qol_mappins_changed")
    end
    return removed
end

function QoLMapPins:OnSave()
    local saved = {}
    for _, pin in ipairs(self.pins) do
        table.insert(saved, {
            id = pin.id,
            x = pin.x,
            z = pin.z,
            color = pin.color,
            name = pin.name,
        })
    end
    return {
        pins = saved,
        next_id = self.next_id,
        last_color = self.last_color,
    }
end

function QoLMapPins:OnLoad(data)
    self:ClearAllEntities()
    self.pins = {}
    self.next_id = 1
    self.last_color = "red"

    if type(data) ~= "table" then
        return
    end

    if type(data.last_color) == "string" then
        self.last_color = NormalizeColor(data.last_color)
    end

    local max_id = 0
    if type(data.pins) == "table" then
        for _, raw in ipairs(data.pins) do
            if type(raw) == "table" and type(raw.x) == "number" and type(raw.z) == "number" then
                local id = (type(raw.id) == "number" and raw.id > 0) and raw.id or (max_id + 1)
                if id > max_id then
                    max_id = id
                end
                local pin = {
                    id = id,
                    x = raw.x,
                    z = raw.z,
                    color = NormalizeColor(raw.color),
                    name = type(raw.name) == "string" and raw.name or "",
                }
                table.insert(self.pins, pin)
            end
        end
    end

    if type(data.next_id) == "number" and data.next_id > max_id then
        self.next_id = data.next_id
    else
        self.next_id = max_id + 1
    end

    -- 延迟 0 秒生成原生小地图图标实体，确保世界与 minimap 均已初始化完毕
    self.inst:DoTaskInTime(0, function()
        self:SpawnAllEntities()
    end)
end

function QoLMapPins:OnRemoveFromEntity()
    self:ClearAllEntities()
end

return QoLMapPins
