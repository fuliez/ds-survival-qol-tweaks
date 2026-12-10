-- ============================================================================
-- 模块 24：冒险模式通关保留原人物（不强制替换为麦斯威尔 / 王座原角色）
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特，日常 0.000ms 性能开销、零自定义存档键。
--
-- 工作机制：
--   1. 全 DLC 冒险模式第 6 章均共用 data/scripts/prefabs/maxwellthrone.lua 与
--      data/scripts/screens/endgamedialog.lua：
--      - 过场动画结束时，原版会先执行 DoCharacterUnlock（永久解锁麦斯威尔与对应成就，
--        并写入下次冒险王座角色 characterinthrone），随后弹出 EndGameDialog（「剧终。」）；
--      - 原版点击确认按钮后会先调用 SaveGameIndex:SetSlotCharacter(slot, inst.previousLock)
--        将当前生存档人物替换为麦斯威尔（或多周目时的王座原角色），再调用 OnFailAdventure
--        清除冒险档并重载生存档。
--   2. 本模块仅通过 AddClassPostConstruct("screens/endgamedialog", ...) 单点介入：
--      - "ask"（默认）：在「剧终。」界面提供「保留<原人物>」与「换为<麦斯威尔/王座角色>」
--        双按钮二选一（默认焦点为保留原人物，支持键盘/手柄左右切换），附带已解锁提示；
--        若当前通关角色与王座原角色本就相同，则自动保持原版单按钮；
--      - "keep"：保持原版单按钮外观，点击后跳过 SetSlotCharacter 直接以原人物返回生存档，
--        并展示简短确认提示；
--      - 麦斯威尔角色解锁与成就、过场动画、王座传承记录均 100% 保持原版不受影响。
-- ============================================================================

local AdventureKeepCharacter = {}

-- 覆盖全 DLC 角色简洁中文名，避免「威尔逊.P.希格斯伯里」等长全名撑出按钮边框
local SHORT_CHAR_NAMES = {
    wilson       = "威尔逊",
    willow       = "薇洛",
    wolfgang     = "沃尔夫冈",
    wendy        = "温蒂",
    wx78         = "WX-78",
    wickerbottom = "薇克巴顿",
    woodie       = "伍迪",
    wes          = "韦斯",
    waxwell      = "麦斯威尔",
    wathgrithr   = "薇格弗德",
    webber       = "韦伯",
    walani       = "瓦拉尼",
    warly        = "沃利",
    wilbur       = "威尔伯",
    woodlegs     = "伍德莱格",
    wilba        = "薇尔芭",
    wormwood     = "沃姆伍德",
    wheeler      = "薇勒尔",
    wagstaff     = "瓦格斯塔夫",
    warbucks     = "沃巴克斯",
}

local function EstimateDisplayUnits(str)
    if type(str) ~= "string" or str == "" then
        return 0
    end
    local units = 0
    local i = 1
    local len = #str
    while i <= len do
        local b = string.byte(str, i)
        if b < 0x80 then
            units = units + 0.55
            i = i + 1
        elseif b >= 0xF0 then
            units = units + 1.0
            i = i + 4
        elseif b >= 0xE0 then
            units = units + 1.0
            i = i + 3
        elseif b >= 0xC0 then
            units = units + 0.65
            i = i + 2
        else
            i = i + 1
        end
    end
    return units
end

local function ResolveShortCharacterName(GLOBAL, prefab)
    if type(prefab) ~= "string" or prefab == "" then
        return nil
    end
    local known = SHORT_CHAR_NAMES[prefab]
    if known ~= nil then
        return known
    end

    local STRINGS = GLOBAL.rawget(GLOBAL, "STRINGS")
    local raw_name = STRINGS and STRINGS.CHARACTER_NAMES and STRINGS.CHARACTER_NAMES[prefab] or nil
    if type(raw_name) == "string" and raw_name ~= "" then
        if EstimateDisplayUnits(raw_name) <= 5.0 then
            return raw_name
        end
    end
    return nil
end

local function BuildActionLabel(prefix, short_name, fallback_label)
    if short_name ~= nil and short_name ~= "" then
        local combined = prefix .. short_name
        if EstimateDisplayUnits(combined) <= 7.2 then
            return combined
        end
    end
    return fallback_label
end

local function PickButtonFontSize(label)
    local units = EstimateDisplayUnits(label)
    if units > 6.2 then
        return 28
    end
    return 32
end

local function ResolveOriginalCharacter(GLOBAL)
    local SaveGameIndex = GLOBAL.rawget(GLOBAL, "SaveGameIndex")
    if SaveGameIndex ~= nil and type(SaveGameIndex.GetSlotCharacter) == "function" then
        local ok, ch = GLOBAL.pcall(SaveGameIndex.GetSlotCharacter, SaveGameIndex)
        if ok and type(ch) == "string" and ch ~= "" then
            return ch
        end
    end
    local GetPlayer = GLOBAL.rawget(GLOBAL, "GetPlayer")
    local player = type(GetPlayer) == "function" and GetPlayer() or nil
    if player ~= nil and type(player.prefab) == "string" and player.prefab ~= "" then
        return player.prefab
    end
    return "wilson"
end

local function ResolveThroneTargetCharacter(GLOBAL)
    local TheSim = GLOBAL.rawget(GLOBAL, "TheSim")
    if TheSim ~= nil and type(TheSim.FindFirstEntityWithTag) == "function" then
        local throne = TheSim:FindFirstEntityWithTag("maxwellthrone")
        if throne ~= nil and type(throne.previousLock) == "string" and throne.previousLock ~= "" then
            return throne.previousLock
        end
    end
    return "waxwell"
end

local function ReturnWithOriginalCharacter(GLOBAL, fallback_cb)
    local SaveGameIndex = GLOBAL.rawget(GLOBAL, "SaveGameIndex")
    local StartNextInstance = GLOBAL.rawget(GLOBAL, "StartNextInstance")
    local RESET_ACTION = GLOBAL.rawget(GLOBAL, "RESET_ACTION")

    if SaveGameIndex == nil or StartNextInstance == nil or RESET_ACTION == nil then
        if type(fallback_cb) == "function" then
            fallback_cb()
        end
        return
    end

    local slot = SaveGameIndex:GetCurrentSaveSlot()
    local slot_data = SaveGameIndex.data and SaveGameIndex.data.slots and SaveGameIndex.data.slots[slot] or nil
    local adv_mode = slot_data and slot_data.modes and slot_data.modes.adventure or nil

    -- 非冒险模式（如控制台手动预览 EndGameDialog）：仅关闭弹窗，避免 OnFailAdventure 访问空表
    if SaveGameIndex:GetCurrentMode() ~= "adventure" or adv_mode == nil then
        return
    end

    -- 跳过 SaveGameIndex:SetSlotCharacter，直接清除冒险档并重载原生存档
    SaveGameIndex:OnFailAdventure(function()
        StartNextInstance({
            reset_action = RESET_ACTION.LOAD_SLOT,
            save_slot = slot,
            playeranim = "wakeup",
        }, true)
    end)
end

local function AddChoiceHint(GLOBAL, screen, text_str)
    if screen == nil or screen.proot == nil then
        return
    end
    local Text = GLOBAL.require("widgets/text")
    local BODYTEXTFONT = GLOBAL.rawget(GLOBAL, "BODYTEXTFONT")

    -- 略微上移并微缩原版结局正文，确保中英文长段落与提示行之间留白充裕、绝不重叠
    if screen.text ~= nil then
        screen.text:SetPosition(0, -35, 0)
        screen.text:SetSize(27)
    end

    local hint = screen.proot:AddChild(Text(BODYTEXTFONT, 24))
    hint:SetPosition(0, -162, 0)
    hint:SetColour(0.96, 0.88, 0.62, 1)
    hint:SetString(text_str)
    screen._qol_choice_hint = hint
end

local function CreateDialogButton(GLOBAL, parent, x_pos, label, on_click)
    local ImageButton = GLOBAL.require("widgets/imagebutton")
    local BUTTONFONT = GLOBAL.rawget(GLOBAL, "BUTTONFONT")

    -- 复用原版 199x71 button_long.tex，仅缩放背景底图（不拉伸文字、不受 SetTexture 尺寸重置影响）
    local btn = parent:AddChild(
        ImageButton("images/ui.xml", "button_long.tex", "button_long_over.tex", "button_long_disabled.tex")
    )
    btn.image:SetScale(1.32, 1.05, 1.0)
    btn:SetPosition(x_pos, 0, 0)
    btn:SetFont(BUTTONFONT)
    btn:SetText(label)
    btn:SetTextSize(PickButtonFontSize(label))
    btn:SetTextColour(0, 0, 0, 1)
    btn:SetTextFocusColour(0, 0, 0, 1)
    btn:SetOnClick(on_click)
    return btn
end

function AdventureKeepCharacter.Init(env, mode)
    local GLOBAL = env.GLOBAL
    if mode ~= "ask" and mode ~= "keep" then
        return
    end

    env.AddClassPostConstruct("screens/endgamedialog", function(self, buttons)
        if self == nil or self.proot == nil or self.menu == nil then
            return
        end

        local btn_list = (type(buttons) == "table" and buttons)
            or (type(self.buttons) == "table" and self.buttons)
            or nil
        local orig_btn_cfg = btn_list and btn_list[1] or nil
        local orig_cb = orig_btn_cfg and orig_btn_cfg.cb or nil

        local orig_char = ResolveOriginalCharacter(GLOBAL)
        local target_char = ResolveThroneTargetCharacter(GLOBAL)

        -- 若通关人物与王座原角色一致（如麦斯威尔解救麦斯威尔），替换前后无差异，保持原版单按钮
        if orig_char == target_char then
            return
        end

        local orig_short = ResolveShortCharacterName(GLOBAL, orig_char)
        local target_short = ResolveShortCharacterName(GLOBAL, target_char)

        if mode == "keep" then
            if orig_btn_cfg ~= nil then
                local handled = false
                orig_btn_cfg.cb = function()
                    if handled then
                        return
                    end
                    handled = true
                    ReturnWithOriginalCharacter(GLOBAL, orig_cb)
                end
            end

            local keep_hint = orig_short ~= nil
                and ("麦斯威尔已永久解锁，返回生存世界将保留原人物（" .. orig_short .. "）")
                or "麦斯威尔已永久解锁，返回生存世界将保留原人物"
            AddChoiceHint(GLOBAL, self, keep_hint)
            return
        end

        -- mode == "ask"：重建底部菜单为「保留原人物」与「换为麦斯威尔/王座角色」双按钮
        local TheFrontEnd = GLOBAL.rawget(GLOBAL, "TheFrontEnd")
        local keep_label = BuildActionLabel("保留", orig_short, "保留原人物")
        local switch_label = BuildActionLabel("换为", target_short, "换为王座角色")

        AddChoiceHint(GLOBAL, self, "麦斯威尔已永久解锁，请选择返回生存世界时使用的人物：")

        self.menu:KillAllChildren()
        self.menu:SetPosition(0, -222, 0)

        local handled = false

        local keep_cb = function()
            if handled then
                return
            end
            handled = true
            if TheFrontEnd ~= nil then
                TheFrontEnd:PopScreen(self)
            end
            ReturnWithOriginalCharacter(GLOBAL, orig_cb)
        end

        local switch_cb = function()
            if handled then
                return
            end
            handled = true
            if TheFrontEnd ~= nil then
                TheFrontEnd:PopScreen(self)
            end
            if type(orig_cb) == "function" then
                orig_cb()
            end
        end

        local keep_btn = CreateDialogButton(GLOBAL, self.menu, -160, keep_label, keep_cb)
        local switch_btn = CreateDialogButton(GLOBAL, self.menu, 160, switch_label, switch_cb)

        local MOVE_LEFT = GLOBAL.rawget(GLOBAL, "MOVE_LEFT")
        local MOVE_RIGHT = GLOBAL.rawget(GLOBAL, "MOVE_RIGHT")
        if MOVE_RIGHT ~= nil then
            keep_btn:SetFocusChangeDir(MOVE_RIGHT, switch_btn)
        end
        if MOVE_LEFT ~= nil then
            switch_btn:SetFocusChangeDir(MOVE_LEFT, keep_btn)
        end

        self.buttons = {
            { text = keep_label, cb = keep_cb },
            { text = switch_label, cb = switch_cb },
        }
        self.default_focus = keep_btn
    end)
end

return AdventureKeepCharacter
