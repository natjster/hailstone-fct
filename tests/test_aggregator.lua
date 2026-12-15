local constants      = require("core.constants")
local pool_mod       = require("core.pool")
local aggregator_mod = require("core.aggregator")
local formatter      = require("core.formatter")
local schema         = require("core.config_schema")

local M = {}

function M.test_dot_aggregation_and_raid_throttle(T)
    local cfg = schema.defaults()
    local pool = pool_mod.new(45)
    local agg = aggregator_mod.new()

    local slot = pool:acquire(constants.PRIORITIES.LOW)
    slot.group_key = "spawn:10|outgoing|dot|0"
    slot.category = constants.CATEGORIES.DOT
    slot.amount = 200
    slot.hit_count = 1
    slot.last_merge_ms = 1000
    slot.duration = 1.35

    local ev = {
        direction = constants.DIRECTIONS.OUTGOING,
        category = constants.CATEGORIES.DOT,
        amount = 250,
        timestamp_ms = 1200, -- within 350ms
    }

    local merged = agg:try_merge(pool, ev, "spawn:10", cfg, formatter)
    T.assert_true(merged, "DoT tick merged within 350ms")
    T.assert_eq(slot.amount, 450, "amounts summed")
    T.assert_eq(slot.hit_count, 2, "hit_count incremented")
    T.assert_eq(slot.text, "450 (x2)", "formatted merged text")

    -- Avoidance events never merge.
    local avoid_ev = {
        direction = constants.DIRECTIONS.INCOMING,
        category = constants.CATEGORIES.AVOID,
        subkind = constants.SUBKINDS.DODGE,
        timestamp_ms = 1210,
    }
    T.assert_false(agg:try_merge(pool, avoid_ev, "hud:incoming_damage", cfg, formatter), "avoidance never merges")
end

function M.test_unmerge_takes_a_hit_back_out(T)
    local cfg = schema.defaults()
    local pool = pool_mod.new(45)
    local agg = aggregator_mod.new()
    local slot = pool:acquire(constants.PRIORITIES.LOW)
    slot.group_key = "spawn:10|pet|melee|0"
    slot.category = constants.CATEGORIES.MELEE
    slot.amount, slot.hit_count, slot.last_merge_ms, slot.duration = 100, 1, 1000, 1.35

    local ev = { direction = constants.DIRECTIONS.PET, category = constants.CATEGORIES.MELEE,
                 amount = 150, timestamp_ms = 1100 }
    local merged, into = agg:try_merge(pool, ev, "spawn:10", cfg, formatter)
    T.assert_true(merged and into == slot, "try_merge says where it merged")
    T.assert_eq(slot.text, "250 (x2)")

    agg:unmerge(pool, slot, ev, cfg, formatter)
    T.assert_eq(slot.amount, 100, "the hit's amount taken back")
    T.assert_eq(slot.hit_count, 1)
    T.assert_eq(slot.text, "100", "and the text redone")
    T.assert_true(slot.active)

    agg:unmerge(pool, slot, { amount = 100 }, cfg, formatter)
    T.assert_false(slot.active, "an emptied slot is released")
end

function M.test_merge_does_not_rewind_the_number(T)
    local cfg = schema.defaults()
    local pool = pool_mod.new(45)
    local agg = aggregator_mod.new()
    local slot = pool:acquire(constants.PRIORITIES.LOW)
    slot.group_key = "spawn:10|outgoing|dot|0"
    slot.category = constants.CATEGORIES.DOT
    slot.amount, slot.hit_count, slot.last_merge_ms, slot.duration = 200, 1, 1000, 1.35
    slot.age = 0.5

    local tick = { direction = constants.DIRECTIONS.OUTGOING, category = constants.CATEGORIES.DOT, amount = 250, timestamp_ms = 1200 }
    T.assert_true(agg:try_merge(pool, tick, "spawn:10", cfg, formatter), "merged early in its life")
    T.assert_eq(slot.age, 0.5, "age untouched: the number keeps its place")

    slot.age = 0.9 -- past half its life
    tick.timestamp_ms = 1300
    T.assert_false(agg:try_merge(pool, tick, "spawn:10", cfg, formatter), "a late hit starts a new number")

    local word = { direction = constants.DIRECTIONS.INCOMING, category = constants.CATEGORIES.ENV, amount = 0, timestamp_ms = 1310 }
    T.assert_false(agg:try_merge(pool, word, "hud:incoming_damage", cfg, formatter), "words never merge")
end

function M.test_damage_shield_merges_separately_with_ds_tag(T)
    local cfg = schema.defaults()
    cfg.performance.merge_window_ms = 500
    local pool = pool_mod.new(45)
    local agg = aggregator_mod.new()

    local slot = pool:acquire(constants.PRIORITIES.OUTGOING_CORE)
    slot.group_key = "spawn:10|outgoing|spell|0|ds"
    slot.category = constants.CATEGORIES.SPELL
    slot.subkind = constants.SUBKINDS.DAMAGE_SHIELD
    slot.amount, slot.hit_count, slot.last_merge_ms, slot.duration = 16, 1, 1000, 1.35

    local ds2 = {
        direction = constants.DIRECTIONS.OUTGOING,
        category = constants.CATEGORIES.SPELL,
        subkind = constants.SUBKINDS.DAMAGE_SHIELD,
        amount = 16,
        timestamp_ms = 1100,
    }
    T.assert_true(agg:try_merge(pool, ds2, "spawn:10", cfg, formatter), "DS hits merge")
    T.assert_eq(slot.text, "32 (x2) [Damage Shield]", "merged DS keeps [Damage Shield] tag")

    local spell = {
        direction = constants.DIRECTIONS.OUTGOING,
        category = constants.CATEGORIES.SPELL,
        amount = 300,
        spell_name = "Flame Lick",
        timestamp_ms = 1150,
    }
    T.assert_false(agg:try_merge(pool, spell, "spawn:10", cfg, formatter), "regular spell does not merge into DS")
end

return M
