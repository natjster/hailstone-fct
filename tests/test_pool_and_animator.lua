local constants = require("core.constants")
local pool_mod  = require("core.pool")
local animator  = require("core.animator")
local formatter = require("core.formatter")

local M = {}

function M.test_pool_eviction_by_priority_and_age(T)
    local p = pool_mod.new(3)
    local s1 = p:acquire(constants.PRIORITIES.LOW)
    s1.text = "low_old"
    local s2 = p:acquire(constants.PRIORITIES.CRIT)
    s2.text = "crit"
    local s3 = p:acquire(constants.PRIORITIES.LOW)
    s3.text = "low_new"

    T.assert_eq(p:active_count(), 3, "pool should have 3 active")

    -- Acquiring a 4th should evict s1 (LOW, oldest).
    local s4 = p:acquire(constants.PRIORITIES.OUTGOING_CORE)
    s4.text = "outgoing"
    T.assert_eq(p:active_count(), 3, "pool cap enforced")

    local found = {}
    p:each_active(function(slot)
        found[slot.text] = true
    end)
    T.assert_false(found["low_old"], "oldest low-priority slot should be evicted")
    T.assert_true(found["crit"], "crit slot should survive")
    T.assert_true(found["low_new"], "newer low-priority slot should survive")
    T.assert_true(found["outgoing"], "newly acquired slot should be active")
    T.assert_eq(p:stats().evicted, 1, "evicted count should be 1")
end

function M.test_animator_dt_invariance_and_clamp(T)
    -- Clamp extreme dt hitch (e.g. 2.0s freeze -> 0.1s max step).
    T.assert_near(animator.clamp_dt(2.0), 0.1, 1e-6, "dt clamped to 0.1")
    T.assert_near(animator.clamp_dt(-0.5), 0.0, 1e-6, "negative dt clamped to 0")

    local style = { rise_distance = 80, arc_width = 40, crit_scale = 1.35 }
    local slot_a = { base_x = 100, base_y = 200, lane = 0, arc_side = 0, age = 0, duration = 1.0, is_crit = false }
    local slot_b = { base_x = 100, base_y = 200, lane = 0, arc_side = 0, age = 0, duration = 1.0, is_crit = false }

    -- Step slot_a in 10x 0.05s steps vs slot_b in 50x 0.01s steps (both total 0.5s).
    for _ = 1, 10 do
        T.assert_true(animator.step(slot_a, 0.05, style))
    end
    for _ = 1, 50 do
        T.assert_true(animator.step(slot_b, 0.01, style))
    end

    T.assert_near(slot_a.y, slot_b.y, 1e-3, "y should be frame-rate independent")
    T.assert_near(slot_a.alpha, slot_b.alpha, 1e-3, "alpha should be frame-rate independent")
    T.assert_near(slot_a.alpha, 1.0, 1e-3, "alpha solid before 0.65")

    -- Step past duration -> expires.
    for _ = 1, 6 do
        animator.step(slot_a, 0.1, style)
    end
    T.assert_false(animator.step(slot_a, 0.1, style), "slot should expire after duration")
end

function M.test_formatter_modes(T)
    T.assert_eq(formatter.format_number(12345, "comma"), "12,345", "comma format")
    T.assert_eq(formatter.format_number(12345, "plain"), "12345", "plain format")
    T.assert_eq(formatter.format_number(1250, "compact"), "1.2k", "compact k")
    T.assert_eq(formatter.format_number(2500000, "compact"), "2.5M", "compact M")

    local heal_txt = formatter.format_event({
        category = constants.CATEGORIES.HEAL,
        amount = 1450,
        is_crit = true,
    }, { number_format = "comma", crit_tag = "!" }, 2)
    T.assert_eq(heal_txt, "1,450 (x2)", "heal crit + count format without + or !")

    T.assert_eq(formatter.format_event({
        direction = constants.DIRECTIONS.INCOMING,
        category = constants.CATEGORIES.MELEE,
        amount = 512,
    }, { number_format = "comma" }, 1), "512", "incoming damage has no -")

    T.assert_eq(formatter.format_event({
        direction = constants.DIRECTIONS.OUTGOING,
        category = constants.CATEGORIES.MELEE,
        amount = 2500,
        is_crit = true,
    }, { number_format = "comma" }, 1), "2,500", "outgoing crit has no !")

    T.assert_eq(formatter.format_event({
        direction = constants.DIRECTIONS.INCOMING,
        category = constants.CATEGORIES.HOT,
        amount = 425,
    }, { number_format = "comma" }, 1), "425", "HoT has no +")

    local ds_ev = {
        direction = constants.DIRECTIONS.OUTGOING,
        category = constants.CATEGORIES.SPELL,
        subkind = constants.SUBKINDS.DAMAGE_SHIELD,
        amount = 52,
    }
    T.assert_eq(formatter.format_event(ds_ev, { number_format = "comma", show_ds_tag = true }, 1), "52 [Damage Shield]", "DS tag shown")
    T.assert_eq(formatter.format_event(ds_ev, { number_format = "comma", show_ds_tag = false }, 1), "52", "DS tag hidden")
    T.assert_eq(formatter.format_event({
        direction = constants.DIRECTIONS.OUTGOING,
        category = constants.CATEGORIES.SPELL,
        subkind = constants.SUBKINDS.DAMAGE_SHIELD,
        amount = 32,
    }, { number_format = "comma", show_ds_tag = true }, 2), "32 (x2) [Damage Shield]", "merged DS count + tag")

    local inc_ds = {
        direction = constants.DIRECTIONS.INCOMING,
        category = constants.CATEGORIES.ENV,
        subkind = constants.SUBKINDS.TORMENTED,
        amount = 45,
    }
    T.assert_eq(formatter.format_event(inc_ds, { number_format = "comma", show_ds_tag = true }, 1),
        "45 [Damage Shield]", "incoming DS with HP-drop amount")
    T.assert_eq(formatter.format_event(inc_ds, { number_format = "comma", show_ds_tag = false }, 1),
        "45", "incoming DS without tag")
    inc_ds.amount = 0
    T.assert_eq(formatter.format_event(inc_ds, { number_format = "comma", show_ds_tag = true }, 1),
        "TORMENTED", "word fallback has no [Damage Shield] tag")
    T.assert_eq(formatter.format_event({
        direction = constants.DIRECTIONS.INCOMING,
        category = constants.CATEGORIES.ENV,
        subkind = constants.SUBKINDS.FALL,
        amount = 320,
    }, { number_format = "comma", show_ds_tag = true }, 1), "320", "non-DS env amount has no [Damage Shield] tag")
end

function M.test_full_pool_of_crits_is_not_thinned_by_ticks(T)
    local p = pool_mod.new(3)
    local crits = {}
    for i = 1, 3 do
        crits[i] = p:acquire(constants.PRIORITIES.CRIT)
    end
    T.assert_eq(p:acquire(constants.PRIORITIES.LOW), nil, "a DoT tick or miss does not push a crit off")
    T.assert_eq(p:acquire(constants.PRIORITIES.INCOMING_CORE), nil, "nor does an ordinary hit")
    local st = p:stats()
    T.assert_eq(st.active, 3)
    T.assert_eq(st.evicted, 0)
    T.assert_eq(st.dropped, 2, "refused numbers are counted")

    local s = p:acquire(constants.PRIORITIES.CRIT)
    T.assert_true(s == crits[1], "a new crit still replaces the oldest crit")
    T.assert_eq(p:stats().evicted, 1)
end

function M.test_compact_format_rolls_over_to_millions(T)
    local C = constants.NUMBER_FORMATS.COMPACT
    T.assert_eq(formatter.format_number(999999, C), "1.0M", "not 1000.0k")
    T.assert_eq(formatter.format_number(999950, C), "1.0M")
    T.assert_eq(formatter.format_number(999949, C), "999.9k")
    T.assert_eq(formatter.format_number(1500, C), "1.5k")
    T.assert_eq(formatter.format_number(999, C), "999")
end

return M
