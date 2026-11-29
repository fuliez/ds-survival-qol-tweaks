-- ============================================================================
-- 模块 6：按 ESC 优先关闭已打开的外部容器（箱子 / 冰箱 / 切斯特 / 烹饪锅等）
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特，与「背包右键整理」100% 协同无冲突。
--
-- 设计原则：
--   1. 当画面上存在已打开的外部容器（木箱、冰箱、切斯特/鹈鹕/鸟箱、龙鳞箱、树根箱、
--      烹饪锅、货架、岸上查看的停泊船舱等）时，按 ESC 先关闭这些打开的容器，不弹出暂停菜单；
--      所有外部容器关闭后再次按 ESC，正常弹出原版暂停菜单。
--   2. 严格排除不可被 ESC 误关的常驻/特殊状态容器：
--      - 玩家身上穿戴的背包（含侧边独立背包与整合背包、旋涡斗篷）
--      - 海难/哈姆雷特当前正在驾驶的船只底部栏（boatwidget / driver.vehicle）
--      - 正在打包中的捆绑纸/蜡纸（bundle，避免打断 Bundler 状态机导致动作卡死）
--      - 冒险模式激活中的传送台（teleportato）
--   3. 跨 Mod 顺序无关保护：
--      - 若「背包右键整理」菜单正在打开，第一次按 ESC 仅关闭右键菜单，绝不连带关闭下层箱子；
--      - 采用按下武装（_qol_esc_armed）状态机，从大地图/控制台按 ESC 退回主画面时的抬起事件
--        绝不会误关原本开着的箱子。
-- ============================================================================

local EscCloseContainers = {}

local function IsOrganizerMenuOpen(hud)
    local menu = hud and hud.controls and hud.controls._inventory_organizer_menu or nil
    return menu ~= nil and menu.IsMenuOpen ~= nil and menu:IsMenuOpen()
end

local function CollectEscClosableContainers(hud)
    local result = {}
    if hud == nil or not hud.shown or hud.controls == nil or type(hud.controls.containers) ~= "table" then
        return result
    end

    local owner = hud.owner
    local inv = owner and owner.components and owner.components.inventory or nil
    local driver = owner and owner.components and owner.components.driver or nil
    local bundler = owner and owner.components and owner.components.bundler or nil
    local side_root = hud.controls.containerroot_side
    local inv_boatwidget = hud.controls.inv and hud.controls.inv.boatwidget or nil

    for k, cw in pairs(hud.controls.containers) do
        local ent = (cw ~= nil and cw.container) or k
        if cw ~= nil and cw.isopen and ent ~= nil and ent.IsValid ~= nil and ent:IsValid() then
            local cont = ent.components and ent.components.container or nil
            if cont ~= nil and cont:IsOpen() then
                local is_worn_pack = cont.side_widget
                    or (side_root ~= nil and cw.parent == side_root)
                    or (inv ~= nil and ent == inv.overflow)
                    or (ent.components.equippable ~= nil and ent.components.equippable:IsEquipped())

                local is_driven_boat = (driver ~= nil and driver.vehicle == ent)
                    or (inv_boatwidget ~= nil and cw == inv_boatwidget)

                local is_special_locked = ent:HasTag("bundle")
                    or ent:HasTag("teleportato")
                    or (bundler ~= nil and bundler.bundlinginst == ent)

                if not is_worn_pack and not is_driven_boat and not is_special_locked then
                    table.insert(result, {
                        ent = ent,
                        cw = cw,
                        cont = cont,
                    })
                end
            end
        end
    end

    return result
end

function EscCloseContainers.Init(env)
    local GLOBAL = env.GLOBAL
    local TheInput = GLOBAL.TheInput
    local CONTROL_PAUSE = GLOBAL.CONTROL_PAUSE
    local CONTROL_CANCEL = GLOBAL.CONTROL_CANCEL

    env.AddClassPostConstruct("screens/playerhud", function(self)
        local old_oncontrol = self.OnControl
        if type(old_oncontrol) ~= "function" then
            return
        end

        self._qol_esc_armed = false
        self._qol_esc_menu_guard_time = nil

        local old_lose_focus = self.OnLoseFocus
        if type(old_lose_focus) == "function" then
            self.OnLoseFocus = function(hud, ...)
                hud._qol_esc_armed = false
                hud._qol_esc_menu_guard_time = nil
                return old_lose_focus(hud, ...)
            end
        end

        self.OnControl = function(hud, control, down, ...)
            -- 手柄模式保持原版逻辑（B 键原生关闭容器，Start 键直接暂停）
            if not hud.shown or (TheInput ~= nil and TheInput:ControllerAttached()) then
                hud._qol_esc_armed = false
                hud._qol_esc_menu_guard_time = nil
                return old_oncontrol(hud, control, down, ...)
            end

            -- 协同保护：若「背包右键整理」菜单正处于打开状态，本次 ESC 完整让渡给右键菜单关闭，绝不连带关箱子或弹暂停
            if control == CONTROL_PAUSE or control == CONTROL_CANCEL then
                local now = (GLOBAL.GetTime and GLOBAL.GetTime()) or 0
                if IsOrganizerMenuOpen(hud) then
                    hud._qol_esc_armed = false
                    hud._qol_esc_menu_guard_time = now
                    return old_oncontrol(hud, control, down, ...)
                elseif hud._qol_esc_menu_guard_time ~= nil then
                    if not down and math.abs(now - hud._qol_esc_menu_guard_time) < 0.05 then
                        -- 吞掉同一帧 ESC 抬起伴随的第二个控制信号（CONTROL_CANCEL / CONTROL_PAUSE 双发），避免误弹暂停
                        return true
                    end
                    hud._qol_esc_menu_guard_time = nil
                end
            end

            if control == CONTROL_PAUSE then
                if down then
                    local targets = CollectEscClosableContainers(hud)
                    if #targets > 0 then
                        hud._qol_esc_armed = true
                        return true
                    else
                        hud._qol_esc_armed = false
                    end
                else
                    if hud._qol_esc_armed then
                        hud._qol_esc_armed = false
                        local targets = CollectEscClosableContainers(hud)
                        if #targets > 0 then
                            local owner = hud.owner
                            for i = 1, #targets do
                                local item = targets[i]
                                if item.ent:IsValid() and item.cont:IsOpen() then
                                    item.cont:Close(owner)
                                    if owner ~= nil and owner:IsValid() then
                                        owner:PushEvent("closecontainer", { container = item.ent })
                                    end
                                end
                                if item.cw ~= nil and item.cw.isopen then
                                    item.cw:Close()
                                end
                            end
                            return true
                        end
                    end
                end
            end

            return old_oncontrol(hud, control, down, ...)
        end
    end)
end

return EscCloseContainers
