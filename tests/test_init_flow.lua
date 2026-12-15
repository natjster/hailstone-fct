-- The whole add-on, from chat line to the numbers drawn on screen: loads addon/init.lua against
-- fake `mq` and `hailstone` modules and a fake ImGui, stops its main loop at the first wait, then
-- drives the chat event and the ImGui frame callback it registered.

local M = {}

local SELF = "Testchar"
local STOP = "test: main loop stopped"

local ZONE = {
    { id = 1, name = SELF, x = 0, y = 0, z = 0 },
    { id = 50, name = "Testpet", owner = 1, x = 3, y = 0, z = 0 },
    { id = 101, name = "a_goblin_warrior00", x = 10, y = 0, z = 0 },
}

local WINDOW_FLAGS = {
    NoTitleBar = 1, NoResize = 2, NoMove = 4, NoScrollbar = 8, NoScrollWithMouse = 16,
    NoCollapse = 32, NoBackground = 128, NoSavedSettings = 256, NoInputs = 512, NoNav = 1024,
    NoFocusOnAppearing = 2048, NoBringToFrontOnFocus = 4096,
}

local GLOBALS = { "ImGui", "ui", "ImGuiCond", "ImGuiWindowFlags" }

local PLATE_FONT = 10
local LIFT = PLATE_FONT * 1.2 -- anchors.PLATE_LIFT plate lines over the head
local function PLATE_FRAME(cands)
    return { serial = 1, now_ms = 0, dt_ms = 16, font_size = PLATE_FONT,
             viewport = { x = 0, y = 0, w = 1920, h = 1080 }, candidates = cands }
end
local ME_PLATE = { token = 1, spawn = { id = 1 }, x = 400, y = 800, native_scale = 1.0 }
local GOBLIN_PLATE = { token = 2, spawn = { id = 101 }, x = 1500, y = 300, native_scale = 1.0 }
local MODULES = { "mq", "hailstone", "adapters.runtime" }

-- Starts FCT in a fake client and calls fn(w); puts globals and modules back afterwards.
-- opts.plates: the client offers hailstone.nameplates (3D positions through w.plate_frame).
local function with_fct(fn, opts)
    opts = opts or {}
    local w = { now = 10000, t = 0, logs = {}, files = {}, texts = {}, pos = {}, crit_font = {} }
    w.player = { name = SELF, spawn_id = 1, target_id = 101, pet_id = 50, in_zone = true, zone_id = 7 }

    local fake_mq = {
        configDir = "testroot/config",
        event = function(name, _, fn) w.chat = fn end,
        unevent = function() end,
        doevents = function() end,
        printf = function(fmt, ...) w.logs[#w.logs + 1] = string.format(fmt, ...) end,
        gettime = function() return w.now end,
        imgui = { init = function(_, fn) w.frame = fn end },
        bind = function(_, f) w.command = f end,
        unbind = function() end,
        pickle = function(path, t) w.files[path] = t end,
        cmd = function() end,
        delay = function() error(STOP, 0) end,
    }
    local fake_hs = {
        player = function() return w.player end,
        spawns = function() return ZONE end,
        spawn = function(id) for _, s in ipairs(ZONE) do if s.id == id then return s end end end,
        xtarget = function() return nil end,
        server = function() return "Test Server" end,
        option = function(opt) w.options = w.options or {}; w.options[opt.name] = opt end,
    }
    if opts.plates then
        fake_hs.nameplates = {
            Register = function(_, f) w.plates = f; return "handle" end,
            Unregister = function() end,
        }
    end
    local noop = function() end
    local in_crit_font = false
    local fake_ui = setmetatable({
        GetTime  = function() return w.t end,
        GetIO    = function() return { width = 1920, height = 1080 } end,
        PushChatFont = function() in_crit_font = true end,
        PushFont = function() in_crit_font = false end,
        PopFont  = function() in_crit_font = false end,
        -- The outline is drawn first, the number itself last: keep the last place per text.
        DrawText = function(x, y, _, _, _, _, text)
            w.texts[text] = true
            w.pos[text] = { x = x, y = y }
            w.crit_font[text] = in_crit_font
        end,
    }, { __index = function() return noop end })
    local fake_imgui = setmetatable({
        Begin = function(_, open)
            if open == nil then return true end
            return true, true
        end,
    }, { __index = function() return noop end })

    local saved_globals, saved_loaded, saved_preload = {}, {}, {}
    for _, n in ipairs(GLOBALS) do saved_globals[n] = rawget(_G, n) end
    for _, m in ipairs(MODULES) do
        saved_loaded[m], saved_preload[m] = package.loaded[m], package.preload[m]
        package.loaded[m] = nil
    end
    _G.ImGui, _G.ui, _G.ImGuiCond, _G.ImGuiWindowFlags = fake_imgui, fake_ui, { FirstUseEver = 4 }, WINDOW_FLAGS
    package.preload.mq = function() return fake_mq end
    package.preload.hailstone = function() return fake_hs end

    local ok, err = pcall(function()
        local chunk = assert(loadfile("addon/init.lua", "t"))
        local ran, why = pcall(chunk)
        assert(not ran and why == STOP, "init.lua should stop at the loop's first wait: " .. tostring(why))
        assert(w.chat and w.frame, "init.lua registered its chat event and frame callback")

        -- Feeds chat lines `step_ms` apart (default 50: inside crit and merge windows).
        function w.say(line, step_ms)
            w.now = w.now + (step_ms or 50)
            w.chat(line)
        end
        -- One world-plate pass with these candidates, in Hailstone's frame shape.
        function w.plate_frame(cands)
            assert(w.plates(PLATE_FRAME(cands)) == nil, "the observer leaves plates alone")
        end
        -- Draws one frame and returns the numbers on screen, sorted.
        function w.screen()
            w.texts = {}
            w.pos = {}
            w.crit_font = {}
            w.t = w.t + 0.016
            w.frame()
            local out = {}
            for text in pairs(w.texts) do out[#out + 1] = text end
            table.sort(out)
            return table.concat(out, " | ")
        end
        fn(w)
    end)

    for _, n in ipairs(GLOBALS) do _G[n] = saved_globals[n] end
    for _, m in ipairs(MODULES) do
        package.loaded[m], package.preload[m] = saved_loaded[m], saved_preload[m]
    end
    if not ok then error(err, 0) end
end

local function no_errors_logged(T, w)
    for _, line in ipairs(w.logs) do
        T.assert_true(not line:find("Error in", 1, true), "unexpected: " .. line)
    end
end

function M.test_crit_after_its_hit_shows_as_a_crit(T)
    with_fct(function(w)
        w.say("You crush a goblin warrior for 1,800 points of damage.")
        T.assert_eq(w.screen(), "1,800", "the hit")
        T.assert_eq(w.crit_font["1,800"], false, "regular font before crit")
        w.say("You land a Crippling Blow! (1,800)", 20)
        T.assert_eq(w.screen(), "1,800", "the same number, now a crit, and only once")
        T.assert_eq(w.crit_font["1,800"], true, "crit font after upgrade")
        no_errors_logged(T, w)
    end)
end

function M.test_crit_after_a_merged_pet_hit(T)
    with_fct(function(w)
        w.say("Testpet slashes a goblin warrior for 100 points of damage.")
        w.say("Testpet slashes a goblin warrior for 150 points of damage.")
        T.assert_eq(w.screen(), "250 (x2)", "pet hits merge")
        w.say("Testpet scores a critical hit! (150)", 20)
        T.assert_eq(w.screen(), "100 | 150", "the crit hit leaves the total and shows on its own")
        T.assert_eq(w.crit_font["100"], false, "regular hit uses regular font")
        T.assert_eq(w.crit_font["150"], true, "crit hit uses crit font")
        no_errors_logged(T, w)
    end)
end

function M.test_crit_first_still_one_number(T)
    with_fct(function(w)
        w.say("You deliver a critical blast! (3,190) (Flame Lick)")
        w.say(SELF .. " hit a goblin warrior for 3,190 points of non-melee damage. (Flame Lick)", 10)
        T.assert_eq(w.screen(), "3,190")
        T.assert_eq(w.crit_font["3,190"], true, "crit uses crit font")
        no_errors_logged(T, w)
    end)
end

-- Where `text` was drawn, as its centre x (estimated) and top y.
local function drawn_at(T, w, text)
    local p = w.pos[text]
    T.assert_true(p ~= nil, "drawn: " .. text)
    return p.x, p.y
end

-- True when (x, y) is within the number's lane/arc spread and its first frame's rise of (ax, ay).
local function near(x, y, ax, ay)
    return math.abs(x - ax) <= 90 and math.abs(y - ay) <= 8
end

function M.test_3d_hits_on_you_over_your_character_and_yours_over_the_mob(T)
    with_fct(function(w)
        w.plate_frame({ ME_PLATE, GOBLIN_PLATE })
        w.say("A goblin warrior hits YOU for 75 points of damage.")
        w.say(SELF .. " hit a goblin warrior for 300 points of non-melee damage. (Flame Lick)", 400)
        T.assert_eq(w.screen(), "300 | 75")
        local x1, y1 = drawn_at(T, w, "75")
        T.assert_true(near(x1, y1, ME_PLATE.x, ME_PLATE.y - LIFT),
            string.format("hit on you over your plate, got %.0f,%.0f", x1, y1))
        local x2, y2 = drawn_at(T, w, "300")
        T.assert_true(near(x2, y2, GOBLIN_PLATE.x, GOBLIN_PLATE.y - LIFT),
            string.format("your hit over the goblin, got %.0f,%.0f", x2, y2))

        -- The numbers follow the plates as the camera turns.
        w.plate_frame({ { spawn = { id = 1 }, x = 600, y = 700 }, { spawn = { id = 101 }, x = 1000, y = 500 } })
        w.screen()
        local x3, y3 = drawn_at(T, w, "75")
        T.assert_true(near(x3, y3, 600, 700 - LIFT), string.format("moved with you, got %.0f,%.0f", x3, y3))
        local x4, y4 = drawn_at(T, w, "300")
        T.assert_true(near(x4, y4, 1000, 500 - LIFT), string.format("moved with the goblin, got %.0f,%.0f", x4, y4))
        no_errors_logged(T, w)
    end, { plates = true })
end

function M.test_3d_heal_on_you_over_your_character(T)
    with_fct(function(w)
        w.plate_frame({ ME_PLATE })
        w.say("Otherguy has healed you for 1,200 points of damage.")
        T.assert_eq(w.screen(), "1,200")
        local x, y = drawn_at(T, w, "1,200")
        T.assert_true(near(x, y, ME_PLATE.x, ME_PLATE.y - LIFT), string.format("got %.0f,%.0f", x, y))
    end, { plates = true })
end

function M.test_3d_without_your_own_plate_uses_the_over_you_point(T)
    with_fct(function(w)
        w.plate_frame({ GOBLIN_PLATE }) -- Show My Name off, or first person
        w.say("A goblin warrior hits YOU for 75 points of damage.")
        w.screen()
        local x, y = drawn_at(T, w, "75")
        T.assert_true(near(x, y, 0.50 * 1920, 0.40 * 1080), string.format("got %.0f,%.0f", x, y))
    end, { plates = true })
end

function M.test_3d_without_plates_at_all(T)
    with_fct(function(w) -- a client or server without name plate access
        w.say("A goblin warrior hits YOU for 75 points of damage.")
        w.say(SELF .. " hit a goblin warrior for 300 points of non-melee damage. (Flame Lick)", 400)
        w.screen()
        local x1, y1 = drawn_at(T, w, "75")
        T.assert_true(near(x1, y1, 0.50 * 1920, 0.40 * 1080), string.format("over you, got %.0f,%.0f", x1, y1))
        local x2, y2 = drawn_at(T, w, "300")
        T.assert_true(near(x2, y2, 0.50 * 1920, 0.36 * 1080), string.format("HUD centre, got %.0f,%.0f", x2, y2))
        no_errors_logged(T, w)
    end)
end

function M.test_mob_off_screen_falls_back_to_the_hud(T)
    with_fct(function(w)
        w.plate_frame({ ME_PLATE }) -- the goblin is behind the camera
        w.say(SELF .. " hit a goblin warrior for 300 points of non-melee damage. (Flame Lick)")
        w.screen()
        local x, y = drawn_at(T, w, "300")
        T.assert_true(near(x, y, 0.50 * 1920, 0.36 * 1080), string.format("got %.0f,%.0f", x, y))
    end, { plates = true })
end

function M.test_hybrid_keeps_hits_on_you_in_the_hud_column(T)
    with_fct(function(w)
        w.command("mode hybrid")
        w.plate_frame({ ME_PLATE, GOBLIN_PLATE })
        w.say("A goblin warrior hits YOU for 75 points of damage.")
        w.say(SELF .. " hit a goblin warrior for 300 points of non-melee damage. (Flame Lick)", 400)
        w.screen()
        local x1, y1 = drawn_at(T, w, "75")
        T.assert_true(near(x1, y1, 0.36 * 1920, 0.52 * 1080), string.format("HUD column, got %.0f,%.0f", x1, y1))
        local x2, y2 = drawn_at(T, w, "300")
        T.assert_true(near(x2, y2, GOBLIN_PLATE.x, GOBLIN_PLATE.y - LIFT), string.format("got %.0f,%.0f", x2, y2))

        w.command("mode 3d")
        w.say("A goblin warrior hits YOU for 80 points of damage.")
        w.screen()
        local x3, y3 = drawn_at(T, w, "80")
        T.assert_true(near(x3, y3, ME_PLATE.x, ME_PLATE.y - LIFT), string.format("3D again, got %.0f,%.0f", x3, y3))

        w.command("mode sideways")
        T.assert_true(w.logs[#w.logs]:find("use /fct mode", 1, true) ~= nil, "an unknown mode says what works")
    end, { plates = true })
end

function M.test_hailstone_option_accepts_integer_toggle(T)
    with_fct(function(w)
        local opt = w.options and w.options.enabled
        T.assert_true(opt ~= nil, "enabled option registered")
        T.assert_eq(opt.section, "General", "option grouped under General")
        T.assert_eq(opt.get(), true, "starts enabled")

        w.say("You crush a goblin warrior for 500 points of damage.")
        T.assert_eq(w.screen(), "500")

        opt.set(0)
        T.assert_eq(opt.get(), false, "0 disables FCT")
        T.assert_eq(w.screen(), "", "disabling clears active floating text")

        opt.set(1)
        T.assert_eq(opt.get(), true, "1 re-enables FCT")
        w.say("You crush a goblin warrior for 600 points of damage.")
        T.assert_eq(w.screen(), "600", "draws again after re-enabling")

        opt.set(false)
        T.assert_eq(opt.get(), false, "boolean false still works")
        opt.set(true)
        T.assert_eq(opt.get(), true, "boolean true still works")
    end)
end

function M.test_server_name_falls_back_to_world(T)
    local runtime = require("adapters.runtime")
    local saved = runtime.hs
    runtime.hs = { server = function() return { world = "Project Triune" } end }
    T.assert_eq(runtime.get_server_name(), "Project Triune", "falls back to world when name is absent")
    runtime.hs = { server = function() return { name = "Saved", world = "Project Triune" } end }
    T.assert_eq(runtime.get_server_name(), "Saved", "prefers saved server name")
    runtime.hs = saved
end

function M.test_hailstone_options_general_controls(T)
    with_fct(function(w)
        local expected = { "enabled", "anchor_mode", "draw_above_ui", "base_font_size", "show_spell_tag", "show_ds_tag" }
        for _, name in ipairs(expected) do
            T.assert_true(w.options and w.options[name] ~= nil, "option registered: " .. name)
            T.assert_eq(w.options[name].section, "General", "section General: " .. name)
        end

        local am = w.options.anchor_mode
        T.assert_eq(am.get(), 0, "starts in world mode (0)")
        am.set(1)
        T.assert_eq(am.get(), 1, "switches to hybrid (1)")
        am.set(2)
        T.assert_eq(am.get(), 2, "switches to screen (2)")
        am.set(99)
        T.assert_eq(am.get(), 2, "out-of-range anchor mode ignored")

        local above = w.options.draw_above_ui
        T.assert_eq(above.get(), false)
        above.set(1)
        T.assert_eq(above.get(), true)
        above.set(0)
        T.assert_eq(above.get(), false)

        local fs = w.options.base_font_size
        fs.set(5)
        T.assert_eq(fs.get(), 12, "clamped to min 12")
        fs.set(99)
        T.assert_eq(fs.get(), 48, "clamped to max 48")
        fs.set(28)
        T.assert_eq(fs.get(), 28, "valid font size applied")

        local tag = w.options.show_spell_tag
        T.assert_eq(tag.get(), false)
        tag.set(1)
        T.assert_eq(tag.get(), true)
        w.say(SELF .. " hit a goblin warrior for 300 points of non-melee damage. (Flame Lick)")
        T.assert_eq(w.screen(), "300 [Flame Lick]", "spell tag shown when enabled via option")

        local dstag = w.options.show_ds_tag
        T.assert_eq(dstag.get(), true, "DS tag starts enabled")
        w.command("clear")
        w.say("a goblin warrior was hit by non-melee for 52 points of damage.", 500)
        T.assert_eq(w.screen(), "52 [Damage Shield]", "DS tag shown when enabled")
        w.command("clear")
        dstag.set(0)
        T.assert_eq(dstag.get(), false)
        w.say("a goblin warrior was hit by non-melee for 53 points of damage.", 500)
        T.assert_eq(w.screen(), "53", "DS tag hidden when disabled")
    end)
end

return M
