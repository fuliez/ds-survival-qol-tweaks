-- ============================================================================
-- 模块 19：左侧制作栏可制作提示音与图标跳动自定义开关
-- 兼容本体 / 巨人国 / 海难 / 哈姆雷特（含哈姆雷特底部制作台聚合栏 multitab）。
--
-- 设计原则：
--   1. 仅作用于 CraftTabs 专属 TabGroup（标记 _qol_craft_tabs_group），避免影响
--      第三方 Mod 复用 TabGroup/Tab 的其他界面。
--   2. 严格区分「被动状态刷新」与「玩家主动操作」：
--      - 被动刷新：Highlight（已学会可制作提示音 recipe_ready + 2x 弹出跳动）、
--        Overlay（可解锁新原型灯泡提示音 research_available + 2x 弹出跳动）、
--        UnHighlight（失去可制作时的 0.75x 回缩跳动）与 AlternateHighlight 缩放；
--      - 主动操作：手动点击打开/关闭/切换标签页音效（craft_open / craft_close）、
--        选中/取消选中缩放（Select / Deselect）与点击解锁科技音效（research_unlock）
--        均 100% 原样保留。
--   3. 保留静态绿色高亮底图（tab_highlight.tex）与静态可解锁灯泡角标（tab_researchable.tex）；
--      关闭对应跳动或音效时同步省去原版 0.2s 延迟计时器（零额外每帧开销，且顺手避免
--      快速进出箱子/科技范围时因延迟回调导致的绿底或灯泡状态错位）。
-- ============================================================================

local CraftTabFeedback = {}

local function NormalizeMode(val)
    if val == "off" or val == "research_only" or val == "on" then
        return val
    end
    return "off"
end

local function NOOP()
end

function CraftTabFeedback.Init(env, opts)
    opts = opts or {}
    local sound_mode = NormalizeMode(opts.sound_mode)
    local bounce_mode = NormalizeMode(opts.bounce_mode)

    -- 若音效与跳动均为原版全开，不挂载任何 Hook
    if sound_mode == "on" and bounce_mode == "on" then
        return
    end

    local GLOBAL = env.GLOBAL
    local getmetatable = GLOBAL.getmetatable
    local pcall = GLOBAL.pcall
    local rawget = GLOBAL.rawget
    local rawset = GLOBAL.rawset
    local type = GLOBAL.type

    local allow_highlight_sound = (sound_mode == "on")
    local allow_overlay_sound = (sound_mode == "on" or sound_mode == "research_only")

    local allow_highlight_bounce = (bounce_mode == "on")
    local allow_overlay_bounce = (bounce_mode == "on" or bounce_mode == "research_only")
    local allow_unhighlight_bounce = (bounce_mode == "on")

    local function IsManagedCraftTab(tab)
        return tab ~= nil
            and tab.group ~= nil
            and tab.group._qol_craft_tabs_group == true
    end

    local function RunWithoutScaleTo(tab, fn, ...)
        local prev_scaleto = rawget(tab, "ScaleTo")
        rawset(tab, "ScaleTo", NOOP)
        local ok, res = pcall(fn, tab, ...)
        rawset(tab, "ScaleTo", prev_scaleto)
        if not ok then
            GLOBAL.error(res, 0)
        end
        return res
    end

    -- Hook 1：在 CraftTabs 构造完成后标记其 TabGroup，并按配置包装被动提示音回调
    env.AddClassPostConstruct("widgets/crafttabs", function(self)
        local tabs = self and self.tabs or nil
        if tabs == nil then
            return
        end
        tabs._qol_craft_tabs_group = true

        local old_onhighlight = tabs.onhighlight
        tabs.onhighlight = function(...)
            local delay = nil
            if allow_highlight_sound and type(old_onhighlight) == "function" then
                delay = old_onhighlight(...)
            end
            -- 关闭对应跳动时不再延迟 0.2s，使绿色高亮底图立即同步刷新且不分配计时器
            if not allow_highlight_bounce then
                return nil
            end
            return delay
        end

        local old_onoverlay = tabs.onoverlay
        tabs.onoverlay = function(...)
            local delay = nil
            if allow_overlay_sound and type(old_onoverlay) == "function" then
                delay = old_onoverlay(...)
            end
            if not allow_overlay_bounce then
                return nil
            end
            return delay
        end
    end)

    -- Hook 2：Tab 原型级轻量 Hook（仅挂载一次，零实例闭包与每帧开销）
    if not allow_highlight_bounce or not allow_overlay_bounce or not allow_unhighlight_bounce then
        env.AddClassPostConstruct("widgets/tab", function(self)
            local mt = getmetatable(self)
            if mt == nil or mt._qol_craft_tab_feedback_hooked then
                return
            end
            mt._qol_craft_tab_feedback_hooked = true

            if not allow_highlight_bounce and type(mt.Highlight) == "function" then
                local old_highlight = mt.Highlight
                mt.Highlight = function(tab, num, ...)
                    if IsManagedCraftTab(tab) then
                        return RunWithoutScaleTo(tab, old_highlight, num, ...)
                    end
                    return old_highlight(tab, num, ...)
                end
            end

            if not allow_overlay_bounce and type(mt.Overlay) == "function" then
                local old_overlay = mt.Overlay
                mt.Overlay = function(tab, ...)
                    if IsManagedCraftTab(tab) then
                        return RunWithoutScaleTo(tab, old_overlay, ...)
                    end
                    return old_overlay(tab, ...)
                end
            end

            if not allow_highlight_bounce and type(mt.AlternateHighlight) == "function" then
                local old_althighlight = mt.AlternateHighlight
                mt.AlternateHighlight = function(tab, num, doscaling, ...)
                    if IsManagedCraftTab(tab) then
                        doscaling = false
                    end
                    return old_althighlight(tab, num, doscaling, ...)
                end
            end

            if not allow_unhighlight_bounce and type(mt.UnHighlight) == "function" then
                local old_unhighlight = mt.UnHighlight
                mt.UnHighlight = function(tab, noscaling, ...)
                    if IsManagedCraftTab(tab) then
                        noscaling = true
                    end
                    return old_unhighlight(tab, noscaling, ...)
                end
            end
        end)
    end
end

return CraftTabFeedback
