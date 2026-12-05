-- Click-through Dear ImGui overlay renderer ("##fct_overlay").
-- Window name starts with "##" so Hailstone Layout Profiles ignore it.

local constants = require("core.constants")
local animator  = require("core.animator")
local guard_mod = require("core.guard")

local M = {}

local Overlay = {}
Overlay.__index = Overlay

-- The overlay must never take the mouse or show a title bar: without these flags it would be an
-- ordinary full-screen window over the game. Read on first use (not at load) and only kept once
-- every flag is there; until then the overlay draws nothing.
local REQUIRED_FLAGS = {
    "NoTitleBar", "NoResize", "NoMove", "NoScrollbar", "NoScrollWithMouse", "NoCollapse",
    "NoBackground", "NoSavedSettings", "NoInputs", "NoNav", "NoFocusOnAppearing",
    "NoBringToFrontOnFocus",
}

local function read_window_flags()
    local src = rawget(_G, "ImGuiWindowFlags")
    if src == nil and type(rawget(_G, "ui")) == "table" then
        src = ui.WindowFlags
    end
    if src == nil then
        return nil, "ImGuiWindowFlags is missing"
    end
    local total = 0
    for _, name in ipairs(REQUIRED_FLAGS) do
        local ok, v = pcall(function() return src[name] end)
        if not ok or type(v) ~= "number" or v <= 0 then
            return nil, "ImGuiWindowFlags." .. name .. " is missing"
        end
        total = total + v
    end
    return total
end

function Overlay:_get_window_flags()
    if not self._window_flags then
        local flags, why = read_window_flags()
        if not flags then
            return nil, why
        end
        self._window_flags = flags
    end
    return self._window_flags
end

function M.new(runtime, pool, anchors, layout_solver, guard)
    return setmetatable({
        _rt           = runtime,
        _guard        = guard or guard_mod.new(runtime.log),
        _font_pushed  = false, -- what the draw has pushed, so an error can undo it
        _foreground   = false,
        _pool         = pool,
        _anchors      = anchors,
        _layout       = layout_solver,
        _last_ui_time = nil,
        _last_draw_ms = 0,
        _draw_items   = {}, -- reused every frame
        _expired      = {},
    }, Overlay)
end

function Overlay:last_draw_ms()
    return self._last_draw_ms
end

local function draw_outlined_text(x, y, r, g, b, a, text, size, outline_style)
    local oa = a * 0.88
    if outline_style == constants.OUTLINE_STYLES.SHADOW then
        local o = math.max(1, math.floor(size * 0.07 + 0.5))
        ui.DrawText(x + o, y + o, 0, 0, 0, oa, text, size)
    elseif outline_style == constants.OUTLINE_STYLES.OUTLINE4 then
        local o = math.max(1, math.floor(size * 0.06 + 0.5))
        ui.DrawText(x - o, y, 0, 0, 0, oa, text, size)
        ui.DrawText(x + o, y, 0, 0, 0, oa, text, size)
        ui.DrawText(x, y - o, 0, 0, 0, oa, text, size)
        ui.DrawText(x, y + o, 0, 0, 0, oa, text, size)
    elseif outline_style == constants.OUTLINE_STYLES.OUTLINE8 then
        local o = math.max(1, math.floor(size * 0.06 + 0.5))
        ui.DrawText(x - o, y, 0, 0, 0, oa, text, size)
        ui.DrawText(x + o, y, 0, 0, 0, oa, text, size)
        ui.DrawText(x, y - o, 0, 0, 0, oa, text, size)
        ui.DrawText(x, y + o, 0, 0, 0, oa, text, size)
        ui.DrawText(x - o, y - o, 0, 0, 0, oa * 0.7, text, size)
        ui.DrawText(x + o, y - o, 0, 0, 0, oa * 0.7, text, size)
        ui.DrawText(x - o, y + o, 0, 0, 0, oa * 0.7, text, size)
        ui.DrawText(x + o, y + o, 0, 0, 0, oa * 0.7, text, size)
    end
    ui.DrawText(x, y, r, g, b, a, text, size)
end

function Overlay:render(cfg)
    if not cfg.enabled or not self._rt.is_in_game() then
        self._last_ui_time = self._rt.get_ui_time()
        return
    end

    local flags, why = self:_get_window_flags()
    if not flags then
        self._guard:report("the overlay", why .. "; not drawing it, so it cannot block the mouse")
        return
    end

    local now = self._rt.get_ui_time()
    local dt = self._last_ui_time and (now - self._last_ui_time) or 0.016
    self._last_ui_time = now

    local start_clock = os.clock()
    local vw, vh = self._rt.get_viewport_size()
    if self._anchors.set_window_size then
        self._anchors:set_window_size(vw, vh) -- read once a frame, not once per number
    end

    ImGui.SetNextWindowPos(0, 0)
    ImGui.SetNextWindowSize(vw, vh)

    -- No open flag: Hailstone's ImGui.Begin then returns just whether to draw.
    local visible = ImGui.Begin("##fct_overlay", nil, flags)
    if visible then
        local ok, err = pcall(self._draw, self, cfg, dt)
        if not ok then
            -- Undo what the failed draw left pushed, so End() below is balanced.
            if self._font_pushed and ui.PopFont then pcall(ui.PopFont) end
            if self._foreground and ui.Foreground then pcall(ui.Foreground, false) end
            self._font_pushed = false
            self._foreground = false
            self._guard:report("the overlay", err)
        end
    end
    ImGui.End()

    self._last_draw_ms = (os.clock() - start_clock) * 1000.0
end

local DEAD_HOLD_S = 0.8 -- how long a number stays on a mob that just died

-- Width of `text` drawn at `size` px. CalcTextSize measures in the pushed font's own size, and a
-- single line's height is that size, so the width scales by size / height. Without a height,
-- falls back to assuming the font is `base_size`.
local function text_width(text, size, base_size)
    if ui.CalcTextSize then
        local ok, w, h = pcall(ui.CalcTextSize, text)
        if ok and type(w) == "table" then
            w, h = w.x or w[1], w.y or w[2]
        end
        if ok and type(w) == "number" and w > 0 then
            local font_px = (type(h) == "number" and h > 0) and h or base_size
            return w * (size / math.max(1, font_px))
        end
    end
    return size * (#text * 0.55)
end

-- Moves `slot` to its anchor for this frame. Returns visible, finished.
function Overlay:_place(slot, cfg, dt)
    if slot.anchor_type == "world" and slot.spawn_id ~= 0 then
        local wx, wy, nscale, vis, held_dead = self._anchors:resolve_world(
            slot.spawn_id, slot.base_x, slot.base_y
        )
        if not (vis and wx and wy) then
            return false, false
        end
        slot.base_x = wx
        slot.base_y = wy
        slot.native_scale = nscale or 1.0
        if held_dead then
            -- Held at the corpse for DEAD_HOLD_S, then finished. The pool starts every number at
            -- 0, meaning "not holding yet"; a finished number is released, so 0 never comes back.
            local left = slot.dead_hold_left
            if left <= 0 then
                left = DEAD_HOLD_S
            end
            left = left - dt
            slot.dead_hold_left = left
            if left <= 0 then
                return false, true
            end
        end
    elseif slot.anchor_type == "self" then
        local x, y, ns = self._anchors:resolve_self(cfg)
        slot.base_x, slot.base_y, slot.native_scale = x, y, ns or 1.0
    elseif slot.anchor_type == "hud" then
        slot.base_x, slot.base_y = self._anchors:get_hud_anchor(slot.hud_region, cfg)
    end
    return true, false
end

-- Draws the active numbers inside the overlay window. Runs under pcall in render().
-- Allocates nothing per frame: the two lists are reused and the pool is walked by index.
function Overlay:_draw(cfg, dt)
    local style_cfg = cfg.style
    if cfg.draw_above_ui and ui.Foreground then
        self._foreground = pcall(ui.Foreground, true)
    end

    local draw_items, expired = self._draw_items, self._expired
    for i = #draw_items, 1, -1 do draw_items[i] = nil end -- left over only if a draw failed
    for i = #expired, 1, -1 do expired[i] = nil end
    local n_draw, n_expired = 0, 0

    local pool = self._pool
    for i = 1, pool:capacity() do
        local slot = pool:slot_at(i)
        if slot.active then
            local visible, finished = self:_place(slot, cfg, dt)
            if finished or not animator.step(slot, dt, style_cfg) then
                n_expired = n_expired + 1
                expired[n_expired] = slot
            elseif visible and slot.alpha > 0.01 then
                local px_size = style_cfg.base_font_size * slot.scale * (slot.native_scale or 1.0)
                if px_size < 11 then px_size = 11 end
                slot._draw_size = px_size
                slot._draw_x = slot.x
                slot._draw_y = slot.y
                n_draw = n_draw + 1
                draw_items[n_draw] = slot
            end
        end
    end

    for i = 1, n_expired do
        pool:release(expired[i])
        expired[i] = nil
    end

    if self._layout and n_draw > 1 then
        self._layout.resolve(draw_items)
    end

    local outline_style = style_cfg.outline_style
    for i = 1, n_draw do
        local slot = draw_items[i]
        draw_items[i] = nil
        local is_crit = slot.is_crit or slot.is_crippling
        local pushed = false
        if is_crit and ui.PushChatFont then
            pushed = pcall(ui.PushChatFont, constants.FONT_CRIT_CHAT_INDEX)
        elseif ui.PushFont then
            pushed = pcall(ui.PushFont, constants.FONT_NORMAL_INDEX)
        end
        self._font_pushed = pushed

        local tw = text_width(slot.text, slot._draw_size, style_cfg.base_font_size)
        draw_outlined_text(slot._draw_x - tw * 0.5, slot._draw_y, slot.r, slot.g, slot.b, slot.alpha,
            slot.text, slot._draw_size, outline_style)

        if pushed and ui.PopFont then
            pcall(ui.PopFont)
        end
        self._font_pushed = false
    end

    if self._foreground then
        pcall(ui.Foreground, false)
        self._foreground = false
    end
end

return M
