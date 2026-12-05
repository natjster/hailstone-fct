-- The real UI modules against a fake ImGui that checks every Begin/End and Push/Pop pair.
-- Drawing errors must not stop FCT (Hailstone ends a script whose ImGui callback raises), so the
-- overlay and settings window catch errors themselves and log each once. Also: the overlay's
-- per-frame behaviour (dead-mob hold, centring, allocations) and settings widgets.

local schema      = require("core.config_schema")
local constants   = require("core.constants")
local pool_mod    = require("core.pool")
local guard_mod   = require("core.guard")
local overlay_mod = require("ui.overlay")
local config_mod  = require("ui.config_window")

local M = {}

-- f.stack holds what is open; f.problems collects closes that do not match; f.fail[name] makes a
-- widget raise; f.tabs records which tabs drew this session.
local function fake_imgui()
    -- f.window: what Begin reports, as the window's state { open, visible } (X clicked: open false;
    -- collapsed: visible false). f.begins counts Begin calls.
    -- f.record: keep each DrawText in f.draws (off for the allocation test); f.text_size(text):
    -- what CalcTextSize returns; f.click[label] / f.slide[label]: a button press / slider move
    -- for the next frame; f.slider_text: "label=display" per slider drawn; f.same_line: offsets.
    -- f.avail: what GetContentRegionAvail reports (nil: the binding cannot say); f.item_width:
    -- each SetNextItemWidth.
    local f = { stack = {}, problems = {}, fail = {}, tabs = {}, window = { open = true, visible = true }, begins = 0,
                record = true, draws = {}, click = {}, slide = {}, slider_text = {}, same_line = {},
                item_width = {} }
    local function push(kind) f.stack[#f.stack + 1] = kind end
    local function pop(kind)
        local top = f.stack[#f.stack]
        if top == kind then
            f.stack[#f.stack] = nil
        else
            f.problems[#f.problems + 1] = "closed " .. kind .. " while " .. tostring(top) .. " was open"
        end
    end
    local function check(name)
        if f.fail[name] then error("fake " .. name .. " failure", 0) end
    end

    local I = {
        -- Hailstone's compat ImGui.Begin, from the client's own Lua: MacroQuest's return order.
        Begin        = function(_, open)
            f.begins = f.begins + 1
            push("window")
            if open == nil then return f.window.visible end
            return f.window.open, f.window.visible
        end,
        End          = function() pop("window") end,
        BeginTabBar  = function() push("tabbar"); return true end,
        EndTabBar    = function() pop("tabbar") end,
        BeginTabItem = function(label) push("tabitem"); f.tabs[label] = true; return true end,
        EndTabItem   = function() pop("tabitem") end,
        BeginCombo   = function() push("combo"); return true end,
        EndCombo     = function() pop("combo") end,
        PushID       = function() push("id") end,
        PopID        = function() pop("id") end,
        Checkbox     = function(_, v) check("Checkbox"); return v, false end,
        SliderInt    = function(label, v, _, _, text)
            check("SliderInt")
            f.slider_text[#f.slider_text + 1] = label .. "=" .. tostring(text)
            local to = f.slide[label]
            if to ~= nil then f.slide[label] = nil; return to, true end
            return v, false
        end,
        SliderFloat  = function(_, v) check("SliderFloat"); return v, false end,
        Selectable   = function() check("Selectable"); return false end,
        Button       = function(label)
            if f.click[label] then f.click[label] = nil; return true end
            return false
        end,
        SmallButton  = function() return false end,
    }
    I.SameLine = function(x) if x then f.same_line[#f.same_line + 1] = x end end
    I.SetNextItemWidth = function(w) f.item_width[#f.item_width + 1] = w end
    for _, n in ipairs({ "SetNextWindowSize", "SetNextWindowPos", "Text", "TextDisabled",
                         "TextWrapped", "Separator" }) do
        I[n] = function() end
    end
    local U = {
        ColorEdit3 = function(_, r, g, b) check("ColorEdit3"); return r, g, b, false end,
        PushFont   = function() push("font") end,
        PopFont    = function() pop("font") end,
        Foreground = function(on) if on then push("foreground") else pop("foreground") end end,
        DrawText   = function(x, y, r, g, b, a, text, size)
            check("DrawText")
            if f.record then f.draws[#f.draws + 1] = { x = x, y = y, text = text, size = size, a = a } end
        end,
        CalcTextSize = function(text)
            if f.text_size then return f.text_size(text) end
            return nil
        end,
        GetContentRegionAvail = function() if f.avail then return f.avail, 300 end end,
        GetCursorPos = function() return 8, 60 end,
    }
    return f, I, U
end

local WINDOW_FLAGS = {
    NoTitleBar = 1, NoResize = 2, NoMove = 4, NoScrollbar = 8, NoScrollWithMouse = 16,
    NoCollapse = 32, NoBackground = 128, NoSavedSettings = 256, NoInputs = 512, NoNav = 1024,
    NoFocusOnAppearing = 2048, NoBringToFrontOnFocus = 4096,
}

-- Runs fn(f) with the fake installed as the ImGui / ui globals, and puts the old ones back.
-- opts.no_flags leaves ImGuiWindowFlags out.
local function with_fake_imgui(fn, opts)
    local f, I, U = fake_imgui()
    local names = { "ImGui", "ui", "ImGuiCond", "ImGuiWindowFlags" }
    local saved = {}
    for _, n in ipairs(names) do saved[n] = rawget(_G, n) end
    _G.ImGui, _G.ui, _G.ImGuiCond = I, U, { FirstUseEver = 4 }
    _G.ImGuiWindowFlags = not (opts and opts.no_flags) and WINDOW_FLAGS or nil
    local ok, err = pcall(fn, f)
    for _, n in ipairs(names) do _G[n] = saved[n] end
    if not ok then error(err, 0) end
end

local function settings_window(log)
    local rt = { log = log, mq = { cmd = function() end } }
    local win = config_mod.new(rt, schema, pool_mod.new(50),
        { mode = function() return "hud" end },
        { last_draw_ms = function() return 0 end },
        nil, guard_mod.new(log))
    win:toggle()
    return win
end

function M.test_guard_reports_each_error_once(T)
    local logs = {}
    local g = guard_mod.new(function(m) logs[#logs + 1] = m end)
    local ok, a, b = g:call("x", function(p, q) return p + q, "two" end, 1, 2)
    T.assert_true(ok and a == 3 and b == "two", "results passed through")

    for _ = 1, 5 do
        T.assert_false(g:call("the overlay", function() error("boom", 0) end))
    end
    T.assert_eq(#logs, 1, "one log line for a repeated error")
    T.assert_true(logs[1]:find("the overlay", 1, true) and logs[1]:find("boom", 1, true))
    g:call("the overlay", function() error("other", 0) end)
    T.assert_eq(#logs, 2, "a different error is logged too")

    for i = 1, 20 do g:report("w", "error " .. i) end
    T.assert_eq(#logs, 8, "at most 8 distinct errors logged")
    T.assert_eq(g:error_count(), 26, "but every error counted")
end

function M.test_closing_always_closes(T)
    local closed = 0
    local function close() closed = closed + 1 end
    T.assert_eq(guard_mod.closing(close, function(x) return x * 2 end, 21), 42)
    local ok, err = pcall(guard_mod.closing, close, function() error("inner", 0) end)
    T.assert_false(ok)
    T.assert_eq(err, "inner", "the original error is re-raised")
    T.assert_eq(closed, 2, "closed on success and on error")
end

function M.test_settings_tab_error_keeps_fct_running(T)
    with_fake_imgui(function(f)
        -- The 1.0.0 crash: a widget the binding lacks, inside a PushID row of the Categories tab.
        f.fail.ColorEdit3 = true
        local logs = {}
        local win = settings_window(function(m) logs[#logs + 1] = m end)
        local cfg = schema.defaults()
        for frame = 1, 3 do
            T.assert_true(win:render(cfg) == cfg, "render returns the settings, frame " .. frame)
            T.assert_eq(#f.stack, 0, "everything opened was closed, frame " .. frame)
        end
        T.assert_eq(#f.problems, 0, table.concat(f.problems, "; "))
        T.assert_eq(#logs, 1, "logged once over three frames")
        T.assert_true(logs[1]:find("Categories", 1, true) ~= nil, "names the tab")
        T.assert_true(f.tabs["Profiles"], "the tabs after the broken one still draw")
        T.assert_true(win:is_open(), "the window stays usable")
    end)
end

function M.test_settings_combo_error_closes_the_combo(T)
    with_fake_imgui(function(f)
        f.fail.Selectable = true
        local logs = {}
        local win = settings_window(function(m) logs[#logs + 1] = m end)
        win:render(schema.defaults())
        T.assert_eq(#f.stack, 0)
        T.assert_eq(#f.problems, 0, table.concat(f.problems, "; "))
        T.assert_eq(#logs, 2, "General and Style & Motion tabs each report their combo once")
    end)
end

-- An overlay with one number on screen; logs go to the returned list.
-- opts.anchors replaces the fake anchors; opts.frame_s is the time between frames.
local function overlay_with_a_number(opts)
    opts = opts or {}
    local logs = {}
    local t = 0
    local rt = {
        log = function(m) logs[#logs + 1] = m end,
        is_in_game = function() return true end,
        get_ui_time = function() t = t + (opts.frame_s or 0.016); return t end,
        get_viewport_size = function() return 1920, 1080 end,
    }
    local pool = pool_mod.new(10)
    local slot = pool:acquire(constants.PRIORITIES.OUTGOING_CORE)
    slot.anchor_type, slot.hud_region, slot.spawn_id = "hud", "outgoing_center", 0
    slot.base_x, slot.base_y, slot.x, slot.y = 960, 400, 960, 400
    slot.scale, slot.alpha, slot.duration, slot.native_scale = 1, 1, 1.5, 1
    slot.lane, slot.arc_side, slot.text, slot.r, slot.g, slot.b = 0, 0, "379", 1, 1, 1
    local anchors = opts.anchors or {
        get_hud_anchor = function() return 960, 400 end,
        resolve_world = function() return nil end,
    }
    return overlay_mod.new(rt, pool, anchors, nil, guard_mod.new(rt.log)), logs, pool, slot
end

function M.test_overlay_draw_error_keeps_fct_running(T)
    with_fake_imgui(function(f)
        f.fail.DrawText = true
        local ov, logs = overlay_with_a_number()
        local cfg = schema.defaults()
        cfg.draw_above_ui = true
        for frame = 1, 3 do
            ov:render(cfg)
            T.assert_eq(#f.stack, 0, "window, font and foreground all closed, frame " .. frame)
        end
        T.assert_eq(#f.problems, 0, table.concat(f.problems, "; "))
        T.assert_eq(#logs, 1, "logged once over three frames")
        T.assert_true(logs[1]:find("fake DrawText failure", 1, true) ~= nil, "the draw error itself")
    end)
end

function M.test_overlay_without_window_flags_draws_nothing(T)
    -- Without its flags the overlay would be a full-screen window with a title bar that takes the
    -- mouse. It must skip drawing instead.
    with_fake_imgui(function(f)
        local ov, logs = overlay_with_a_number()
        for _ = 1, 3 do ov:render(schema.defaults()) end
        T.assert_eq(f.begins, 0, "no window at all")
        T.assert_eq(#logs, 1, "logged once")
        T.assert_true(logs[1]:find("ImGuiWindowFlags", 1, true) ~= nil)

        _G.ImGuiWindowFlags = WINDOW_FLAGS -- the flags turn up: drawing starts
        ov:render(schema.defaults())
        T.assert_eq(f.begins, 1)
    end, { no_flags = true })

    with_fake_imgui(function(f)
        local partial = {}
        for k, v in pairs(WINDOW_FLAGS) do partial[k] = v end
        partial.NoInputs = nil
        _G.ImGuiWindowFlags = partial
        local ov, logs = overlay_with_a_number()
        ov:render(schema.defaults())
        T.assert_eq(f.begins, 0, "one missing flag is enough to skip")
        T.assert_true(logs[1]:find("NoInputs", 1, true) ~= nil, "names the missing flag")
    end)
end

function M.test_settings_window_close_and_collapse(T)
    with_fake_imgui(function(f)
        local win = settings_window(function() end)
        local cfg = schema.defaults()

        f.window = { open = true, visible = false } -- collapsed
        win:render(cfg)
        T.assert_true(win:is_open(), "collapsing does not close it")
        T.assert_eq(next(f.tabs), nil, "a collapsed window draws no tabs")
        T.assert_eq(#f.stack, 0, "End still called")

        f.window = { open = false, visible = true } -- the X clicked
        win:render(cfg)
        T.assert_false(win:is_open(), "the X closes it")
        T.assert_eq(#f.stack, 0)

        local begins = f.begins
        win:render(cfg)
        T.assert_eq(f.begins, begins, "a closed window is not drawn")
    end)
end

function M.test_dead_mob_hold_ends(T)
    -- A number on a mob that just died stays at the corpse briefly, then is gone for good. It used
    -- to blink off for a frame every 0.8 s until its duration ran out.
    with_fake_imgui(function(f)
        local anchors = {
            get_hud_anchor = function() return 960, 400 end,
            resolve_world = function() return 500, 300, 1.0, true, true end, -- visible, dead
        }
        local ov, _, pool, slot = overlay_with_a_number({ anchors = anchors, frame_s = 0.05 })
        slot.anchor_type, slot.spawn_id, slot.duration = "world", 77, 30
        local shown = {}
        for frame = 1, 40 do
            f.draws = {}
            ov:render(schema.defaults())
            shown[frame] = #f.draws > 0
        end
        local last_shown = 0
        for frame = 1, 40 do if shown[frame] then last_shown = frame end end
        for frame = 1, last_shown do
            T.assert_true(shown[frame], "shown without a gap, frame " .. frame)
        end
        T.assert_true(last_shown >= 14 and last_shown <= 17, "about 0.8 s at 0.05 s a frame, got " .. last_shown)
        T.assert_eq(pool:active_count(), 0, "then released, not left to blink")
    end)
end

function M.test_text_centred_by_measured_font_size(T)
    with_fake_imgui(function(f)
        local ov, _, _, slot = overlay_with_a_number()
        slot.text = "1,800"
        local cfg = schema.defaults()
        cfg.style.outline_style = constants.OUTLINE_STYLES.NONE
        -- The pushed font is 26 px, the number is drawn at 20 px (base size, scale 1).
        f.text_size = function() return 52, 26 end
        ov:render(cfg)
        local d = f.draws[#f.draws]
        local width = 52 * d.size / 26
        T.assert_near(d.x, slot._draw_x - width / 2, 1e-6, "centred on the width at the drawn size")

        -- A binding that returns a table works too; with no height, the old estimate is used.
        f.draws = {}
        f.text_size = function() return { x = 52, y = 26 } end
        ov:render(cfg)
        T.assert_near(f.draws[#f.draws].x, slot._draw_x - (52 * f.draws[#f.draws].size / 26) / 2, 1e-6)
        f.draws = {}
        f.text_size = function() return 52 end
        ov:render(cfg)
        local d3 = f.draws[#f.draws]
        T.assert_near(d3.x, slot._draw_x - (52 * d3.size / cfg.style.base_font_size) / 2, 1e-6)
    end)
end

function M.test_overlay_frames_allocate_nothing(T)
    with_fake_imgui(function(f)
        f.record = false
        f.text_size = function() return 40, 20 end
        local anchors_mod = require("adapters.anchors")
        local layout = require("core.layout")
        local t = 0
        local rt = {
            log = function() end,
            is_in_game = function() return true end,
            get_ui_time = function() t = t + 0.016; return t end,
            get_viewport_size = function() return 1920, 1080 end,
            get_time_ms = function() return 0 end,
            get_spawn = function() return nil end,
        }
        local pool = pool_mod.new(40)
        for i = 1, 20 do
            local slot = pool:acquire(constants.PRIORITIES.OUTGOING_CORE)
            slot.anchor_type, slot.hud_region, slot.spawn_id = "hud", (i % 2 == 0) and "outgoing_center" or "incoming_damage", 0
            slot.anchor_key = "hud:" .. slot.hud_region
            slot.base_x, slot.base_y, slot.x, slot.y = 960, 400, 960, 400
            slot.scale, slot.alpha, slot.duration, slot.native_scale = 1, 1, 1000, 1
            slot.lane, slot.arc_side, slot.text, slot.r, slot.g, slot.b = 0, 0, "1,234", 1, 1, 1
        end
        local ov = overlay_mod.new(rt, pool, anchors_mod.new(rt), layout, guard_mod.new(rt.log))
        local cfg = schema.defaults()
        for _ = 1, 5 do ov:render(cfg) end -- first frames build the reused lists

        collectgarbage("collect")
        collectgarbage("stop")
        local before = collectgarbage("count")
        for _ = 1, 200 do ov:render(cfg) end
        local grown = collectgarbage("count") - before
        collectgarbage("restart")
        T.assert_eq(pool:active_count(), 20, "all twenty numbers drawn every frame")
        T.assert_true(grown < 4, string.format("200 frames of 20 numbers allocated %.1f KB", grown))
    end)
end

function M.test_settings_min_slider_and_layout(T)
    with_fake_imgui(function(f)
        local win = settings_window(function() end)
        local cfg = schema.defaults()
        f.text_size = function() return 20, 26 end -- a 26 px UI font: twice ImGui's 13 px default

        win:render(cfg)
        T.assert_eq(f.slider_text[1], "Min=any", "0 shows as \"any\"")
        -- No window width from the binding (f.avail unset): 1.1.0's fixed columns.
        T.assert_true(f.same_line[1] == 400 and f.same_line[2] == 680, "column offsets follow the font size")

        f.slide["Min"] = 20 -- the last step
        win:render(cfg)
        local top = 0
        for _, c in pairs(cfg.categories) do top = math.max(top, c.min_amount) end
        T.assert_eq(top, 10000000, "the slider reaches the settings' own limit")
        local c = cfg.categories.outgoing_melee
        T.assert_eq(c.min_amount, 10000000, "first row moved")
        f.slider_text = {}
        win:render(cfg)
        T.assert_eq(f.slider_text[1], "Min=min 10,000,000", "and shows the amount")
    end)
end

-- The bug: the colour picker grew and shrank with the window while the Min slider kept its place
-- and size, so a wide window ran the colour into it and a narrow one cut the slider off.
function M.test_settings_category_columns_follow_the_window(T)
    with_fake_imgui(function(f)
        local win = settings_window(function() end)
        local cfg = schema.defaults()
        f.text_size = function(text) return #text * 10, 26 end -- 10 px a letter, a 26 px font
        local min_label = #"Min" * 10

        -- Draws the window `avail` px wide; returns the first row's columns, checking every row has them.
        local function columns(avail)
            f.avail, f.same_line, f.item_width = avail, {}, {}
            win:render(cfg)
            T.assert_eq(#f.same_line, 2 * 15, "two columns for each of the 15 categories")
            local c = { color_x = f.same_line[1], min_x = f.same_line[2],
                        color_w = f.item_width[1], min_w = f.item_width[2] }
            for i = 3, #f.same_line, 2 do
                T.assert_eq(f.same_line[i], c.color_x, "every row's colour in one column, avail " .. avail)
                T.assert_eq(f.same_line[i + 1], c.min_x, "every row's Min in one column, avail " .. avail)
                T.assert_eq(f.item_width[i], c.color_w, "every colour the same width, avail " .. avail)
                T.assert_eq(f.item_width[i + 1], c.min_w, "every slider the same width, avail " .. avail)
            end
            return c
        end

        local narrow, wide = columns(800), columns(1200)
        T.assert_true(narrow.color_x >= 8 + #"Miss / Dodge / Parry" * 10 + 26, "colours start after the widest name")
        T.assert_true(narrow.min_x >= narrow.color_x + narrow.color_w, "Min starts after the colour")
        T.assert_true(narrow.min_x + narrow.min_w + min_label <= 8 + 800, "and the row fits the window")
        T.assert_true(wide.min_x + wide.min_w + min_label <= 8 + 1200, "at either width")

        T.assert_eq(wide.color_x, narrow.color_x, "the names do not need more room in a wider window")
        T.assert_true(wide.color_w > narrow.color_w, "a wider window widens the colour")
        T.assert_true(wide.min_x > narrow.min_x, "moves the Min slider along")
        T.assert_true(wide.min_w > narrow.min_w, "and widens it too")
    end)
end

function M.test_reset_keeps_the_per_character_switch(T)
    with_fake_imgui(function(f)
        local win = settings_window(function() end)
        local cfg = schema.defaults()
        cfg.profile_mode = "character"
        cfg.style.base_font_size = 40
        f.click["Reset to Defaults"] = true
        cfg = win:render(cfg)
        f.click["Confirm Reset"] = true
        cfg = win:render(cfg)
        T.assert_eq(cfg.style.base_font_size, schema.defaults().style.base_font_size, "settings reset")
        T.assert_eq(cfg.profile_mode, "character", "but still per-character")
    end)
end

function M.test_test_buttons_run_fct_directly(T)
    with_fake_imgui(function(f)
        local win = settings_window(function() end)
        local via_cmd = {}
        win._rt.mq.cmd = function(line) via_cmd[#via_cmd + 1] = line end
        local ran = {}
        win:set_command_handler(function(args) ran[#ran + 1] = args end)
        f.click["Test Crit"] = true
        win:render(schema.defaults())
        T.assert_eq(ran[1], "test crit", "FCT's own handler, no game command needed")
        T.assert_eq(#via_cmd, 0, "mq.cmd not used")
    end)
end

return M
