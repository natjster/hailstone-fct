-- HUD anchoring against the real window size, and the nameplate observer's viewport.

local schema      = require("core.config_schema")
local anchors_mod = require("adapters.anchors")

local M = {}

local function fake_runtime(w, h, with_nameplates)
    local rt = {
        log = function() end,
        get_time_ms = function() return 0 end,
        get_spawn = function() return nil end,
        get_viewport_size = function() return w, h, 1.0, 60 end,
    }
    if with_nameplates then
        rt.hs = {
            nameplates = {
                Register = function(name, fn) rt.nameplate_cb = fn end,
                Unregister = function() end,
            },
        }
    end
    return rt
end

function M.test_hud_uses_real_window_size(T)
    local cfg = schema.defaults()
    local a = anchors_mod.new(fake_runtime(2560, 1440, false))
    T.assert_eq(a:mode(), "hud")
    local x, y = a:get_hud_anchor("outgoing_center", cfg)
    T.assert_near(x, 0.50 * 2560, 1e-6, "x from the 2560-wide window, not 1920")
    T.assert_near(y, 0.36 * 1440, 1e-6, "y from the 1440-high window, not 1080")
end

function M.test_nameplate_viewport_used_when_given(T)
    local cfg = schema.defaults()
    local rt = fake_runtime(2560, 1440, true)
    local a = anchors_mod.new(rt)
    T.assert_eq(a:mode(), "nameplates")

    -- Before any nameplate frame: the window size.
    local x0 = a:get_hud_anchor("outgoing_center", cfg)
    T.assert_near(x0, 1280, 1e-6)

    T.assert_eq(rt.nameplate_cb({}, { viewport = { x = 100, y = 50, w = 2000, h = 1000 } }), nil,
        "observer leaves nameplates alone")
    local x1, y1 = a:get_hud_anchor("outgoing_center", cfg)
    T.assert_near(x1, 100 + 0.5 * 2000, 1e-6, "3D viewport x/w")
    T.assert_near(y1, 50 + 0.36 * 1000, 1e-6, "3D viewport y/h")

    rt.nameplate_cb({}, { viewport = { x = 0, y = 0, width = 3840, height = 2160 } })
    local x2 = a:get_hud_anchor("outgoing_center", cfg)
    T.assert_near(x2, 1920, 1e-6, "width/height spelling accepted")

    rt.nameplate_cb({}, { viewport = {} })
    local x3 = a:get_hud_anchor("outgoing_center", cfg)
    T.assert_near(x3, 1280, 1e-6, "a viewport with no size falls back to the window")
end

function M.test_visible_set_cached_per_frame(T)
    local rt = fake_runtime(1920, 1080, true)
    local a = anchors_mod.new(rt)
    rt.nameplate_cb({ { spawn = { id = 7 }, x = 1, y = 2 } }, {})
    local v1 = a:get_visible_candidates()
    T.assert_true(v1[7] ~= nil, "spawn 7 visible")
    T.assert_true(a:get_visible_candidates() == v1, "same table within a frame")

    rt.nameplate_cb({ { spawn = { id = 8 }, x = 1, y = 2 } }, {})
    local v2 = a:get_visible_candidates()
    T.assert_true(v2 ~= v1 and v2[8] ~= nil and v2[7] == nil, "rebuilt for the next frame")

    a:clear()
    T.assert_eq(next(a:get_visible_candidates()), nil, "nothing visible after a zone change")
end

-- A runtime whose nameplate Register returns `ret` (a list of values) and whose clock is rt.now.
local function plate_runtime(ret)
    local rt = { now = 0, logs = {}, unregistered = {} }
    rt.log = function(m) rt.logs[#rt.logs + 1] = m end
    rt.get_time_ms = function() return rt.now end
    rt.get_spawn = function(id) return rt.spawns and rt.spawns[id] end
    rt.get_viewport_size = function() return 1920, 1080, 1.0, 60 end
    rt.hs = {
        nameplates = {
            Register = function(name, fn)
                rt.nameplate_cb = fn
                ret = ret or { "handle-1" }
                return table.unpack(ret, 1, ret.n or #ret)
            end,
            Unregister = function(h) rt.unregistered[#rt.unregistered + 1] = h end,
        },
    }
    return rt
end

-- One plate frame in Hailstone's shape: a single frame table holding the candidates.
local function frame(cands, font_size)
    return { serial = 1, now_ms = 0, dt_ms = 16, font_size = font_size or 10,
             viewport = { x = 0, y = 0, w = 1920, h = 1080 }, candidates = cands }
end

function M.test_frame_shaped_callback_fills_positions(T)
    local rt = plate_runtime()
    local a = anchors_mod.new(rt)
    T.assert_eq(a:mode(), "nameplates")
    local ret = rt.nameplate_cb(frame({
        { token = 1, spawn = { id = 101, incarnation = 1 }, x = 1200, y = 400, depth = 30, native_scale = 0.5 },
    }, 10))
    T.assert_eq(ret, nil, "the observer leaves the plate alone")
    local x, y, ns, vis, dead = a:resolve_world(101)
    T.assert_true(vis and not dead, "the goblin's plate is on screen")
    T.assert_eq(x, 1200)
    T.assert_near(y, 400 - 10 * anchors_mod.PLATE_LIFT * 0.5, 1e-9, "lifted one plate line, scaled")
    T.assert_eq(ns, 0.5)
    T.assert_true(a:get_visible_candidates()[101] ~= nil, "counts as visible for target matching")

    rt.nameplate_cb(frame({}))
    rt.spawns = { [101] = { id = 101 } }
    local _, _, _, vis2 = a:resolve_world(101)
    T.assert_true(not vis2, "a live mob without a plate this frame is off screen")
end

function M.test_self_over_own_plate_then_last_place_then_hud_point(T)
    local cfg = schema.defaults()
    local rt = plate_runtime()
    local a = anchors_mod.new(rt)
    a:set_self_id(1)

    local x0, y0 = a:resolve_self(cfg)
    T.assert_near(x0, 0.50 * 1920, 1e-9, "never seen: the over_you point")
    T.assert_near(y0, 0.40 * 1080, 1e-9)

    rt.nameplate_cb(frame({ { spawn = { id = 1 }, x = 950, y = 520, native_scale = 1.0 } }, 10))
    local x1, y1, s1 = a:resolve_self(cfg)
    T.assert_eq(x1, 950, "over your own plate")
    T.assert_near(y1, 520 - 10 * anchors_mod.PLATE_LIFT, 1e-9)
    T.assert_eq(s1, 1.0)

    rt.now = 1000
    rt.nameplate_cb(frame({}))
    local x2 = a:resolve_self(cfg)
    T.assert_eq(x2, 950, "plate gone a moment: where it last was")

    rt.now = 1000 + anchors_mod.SELF_STALE_MS + 1
    local x3, y3 = a:resolve_self(cfg)
    T.assert_near(x3, 0.50 * 1920, 1e-9, "gone for good: the over_you point")
    T.assert_near(y3, 0.40 * 1080, 1e-9)

    cfg.hud_regions.over_you.x, cfg.hud_regions.over_you.y = 0.25, 0.75
    local x4, y4 = a:resolve_self(cfg)
    T.assert_near(x4, 0.25 * 1920, 1e-9, "the point follows the settings")
    T.assert_near(y4, 0.75 * 1080, 1e-9)
end

function M.test_self_found_by_context_flag(T)
    local rt = plate_runtime()
    local a = anchors_mod.new(rt) -- self id not known yet
    rt.nameplate_cb(frame({ { spawn = { id = 9 }, x = 700, y = 300, context = { is_self = true } } }))
    local x = a:resolve_self(schema.defaults())
    T.assert_eq(x, 700, "the plate marked as yours")
end

function M.test_zone_change_forgets_own_plate(T)
    local cfg = schema.defaults()
    local rt = plate_runtime()
    local a = anchors_mod.new(rt)
    a:set_self_id(1)
    rt.nameplate_cb(frame({ { spawn = { id = 1 }, x = 950, y = 520 } }))
    a:clear()
    local x = a:resolve_self(cfg)
    T.assert_near(x, 0.50 * 1920, 1e-9, "a new zone starts at the over_you point")
end

function M.test_refused_registration_falls_back_to_hud(T)
    local rt = plate_runtime({ n = 2, nil, "extend is not allowed on this server" })
    local a = anchors_mod.new(rt)
    T.assert_eq(a:mode(), "hud", "nil and a reason means refused")
    T.assert_true(rt.logs[1] and rt.logs[1]:find("extend is not allowed", 1, true) ~= nil, "says why")
end

function M.test_unregister_gets_the_handle(T)
    local rt = plate_runtime({ "handle-7" })
    local a = anchors_mod.new(rt)
    a:shutdown()
    T.assert_eq(rt.unregistered[1], "handle-7", "Unregister takes Register's handle")
end

function M.test_observer_error_logged_once_and_plate_kept(T)
    local rt = plate_runtime()
    local a = anchors_mod.new(rt)
    rt.get_time_ms = function() error("clock broke") end
    T.assert_eq(rt.nameplate_cb(frame({})), nil)
    T.assert_eq(rt.nameplate_cb(frame({})), nil)
    local n = 0
    for _, m in ipairs(rt.logs) do
        if m:find("clock broke", 1, true) then n = n + 1 end
    end
    T.assert_eq(n, 1, "logged once")
    T.assert_eq(a:mode(), "nameplates")
end

function M.test_bad_candidates_skipped(T)
    local rt = plate_runtime()
    local a = anchors_mod.new(rt)
    rt.nameplate_cb(frame({ "junk", { spawn = {} , x = 1, y = 2 }, { spawn = { id = 5 } },
        { spawn = { id = 6 }, x = 10, y = 20 } }))
    local v = a:get_visible_candidates()
    T.assert_true(v[6] ~= nil and v[5] == nil, "only the candidate with an id and a position")
end

function M.test_plate_context_state_and_target(T)
    local rt = plate_runtime()
    local a = anchors_mod.new(rt)
    T.assert_eq(a:plate_target_id(), 0, "no target before any frame")
    T.assert_eq(a:get_plate_state(101), nil, "no state before any frame")

    rt.nameplate_cb(frame({
        {
            spawn = { id = 101, corpse = false },
            x = 120, y = 200,
            context = { hp_percent = 74, target = true, aggro_percent = 95 },
        },
        {
            spawn = { id = 102, corpse = true },
            x = 300, y = 200,
            context = { hp_percent = 0, target = false },
        },
    }))

    local hp, is_tgt, aggro, corpse = a:get_plate_state(101)
    T.assert_eq(hp, 74)
    T.assert_eq(is_tgt, true)
    T.assert_eq(aggro, 95)
    T.assert_eq(corpse, false)
    T.assert_eq(a:plate_target_id(), 101)

    local hp2, is_tgt2, aggro2, corpse2 = a:get_plate_state(102)
    T.assert_eq(hp2, 0)
    T.assert_eq(is_tgt2, false)
    T.assert_eq(aggro2, nil)
    T.assert_eq(corpse2, true)

    -- Stale frame: spawn 101 missing from next frame.
    rt.nameplate_cb(frame({}))
    T.assert_eq(a:get_plate_state(101), nil, "stale frame state not returned")
    T.assert_eq(a:plate_target_id(), 0, "target cleared when absent")

    -- Clear resets state.
    rt.nameplate_cb(frame({
        { spawn = { id = 101 }, x = 120, y = 200, context = { hp_percent = 50, target = true } },
    }))
    a:clear()
    T.assert_eq(a:get_plate_state(101), nil)
    T.assert_eq(a:plate_target_id(), 0)
end

return M
