-- The chat adapter against a fake runtime whose `mq.event` matches the way Hailstone's (and
-- MacroQuest's) does: case ignored, `#*#` takes any text, the whole line must match, and EVERY
-- registered event whose pattern matches a line fires.

local constants  = require("core.constants")
local events_mod = require("adapters.events")

local M = {}

local SELF = "Testchar"

-- MacroQuest-style event mask -> Lua pattern.
local function mq_match(mask, line)
    local pat = mask:lower():gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"):gsub("#%%%*#", ".-")
    return line:lower():match("^" .. pat .. "$") ~= nil
end

-- opts: spawns (list), player (fields merged over the default), xtargets ([slot] = record)
local function fake_world(opts)
    opts = opts or {}
    -- w.hp[id]: a spawn's HP percent as hailstone.spawn(id) reports it (100 by default);
    -- w.hp_reads counts those reads.
    local w = { registered = {}, queue = {}, emitted = {}, upgraded = {}, now = 1000, spawn_reads = 0,
                hp = {}, hp_reads = 0 }
    local player = { name = SELF, spawn_id = 1, target_id = 0, pet_id = 0 }
    for k, v in pairs(opts.player or {}) do player[k] = v end
    w.player = player
    w.rt = {
        mq = {
            event = function(name, mask, fn)
                w.registered[#w.registered + 1] = { name = name, mask = mask, fn = fn }
            end,
            doevents = function()
                local lines = w.queue
                w.queue = {}
                for _, line in ipairs(lines) do
                    for _, e in ipairs(w.registered) do
                        if mq_match(e.mask, line) then e.fn(line) end
                    end
                end
            end,
            unevent = function(name)
                for i = #w.registered, 1, -1 do
                    if w.registered[i].name == name then table.remove(w.registered, i) end
                end
            end,
        },
        hs = nil,
        log = function() end,
        get_time_ms = function() return w.now end,
        get_player = function() return w.player end,
        get_spawns = function()
            w.spawn_reads = w.spawn_reads + 1
            return opts.spawns or {}
        end,
        get_xtarget = function(i) return (opts.xtargets or {})[i] end,
        get_spawn = function(id)
            w.hp_reads = w.hp_reads + 1
            for _, sp in ipairs(opts.spawns or {}) do
                if sp.id == id then
                    return { id = id, name = sp.name, corpse = sp.corpse, hp_percent = w.hp[id] or 100 }
                end
            end
            return nil
        end,
    }
    w.anchors = { get_visible_candidates = function() return {} end }
    w.adapter = events_mod.new(w.rt, w.anchors, function(ev)
        w.emitted[#w.emitted + 1] = ev
    end, function() return { debug = false } end, function(ev)
        w.upgraded[#w.upgraded + 1] = ev
    end)

    -- Feeds one chat line through a full poll and returns the events it produced.
    -- `step_ms` (default 500) is how far the clock moves first: past the crit window by default.
    function w.feed(line, step_ms)
        w.emitted = {}
        w.queue[#w.queue + 1] = line
        w.now = w.now + (step_ms or 500)
        w.adapter:poll()
        return w.emitted
    end
    return w
end

-- A zone as hailstone.spawns() gives it: raw names with spawn numbers.
local ZONE = {
    { id = 1, name = SELF, x = 0, y = 0, z = 0 },
    { id = 50, name = "Testpet", owner = 1, x = 3, y = 0, z = 0 },
    { id = 61, name = SELF .. "`s_Animated_Corpse00", owner = 0, x = 5, y = 0, z = 0 },
    { id = 101, name = "a_goblin_warrior00", x = 10, y = 0, z = 0 },
    { id = 102, name = "a_goblin_warrior01", x = 14, y = 0, z = 0 },
    { id = 103, name = "Otherguy", x = 30, y = 0, z = 0 },
}

function M.test_spawn_list_read_at_most_once_a_second(T)
    local w = fake_world({ spawns = ZONE, player = { pet_id = 50 } })
    local lines = {
        "You crush a goblin warrior for 379 points of damage.",
        "A goblin warrior hits YOU for 78 points of damage.",
        SELF .. " hit a goblin warrior for 3190 points of non-melee damage. (Flame Lick)",
        "Testpet slashes a goblin warrior for 50 points of damage.",
        "Otherguy hit a goblin warrior for 500 points of non-melee damage. (Ice Comet)",
    }
    for i = 1, 20 do
        w.feed(lines[(i % #lines) + 1], 40) -- 20 lines in 800 ms
    end
    T.assert_eq(w.spawn_reads, 1, "one spawn-list read for a burst of known names")

    w.feed(lines[1], 400) -- now 1.2 s after the first read
    T.assert_eq(w.spawn_reads, 2, "re-read once the index is a second old")
end

function M.test_unknown_name_refreshes_early_but_bounded(T)
    local w = fake_world({ spawns = ZONE })
    w.feed("You crush a goblin warrior for 379 points of damage.", 40)
    T.assert_eq(w.spawn_reads, 1)
    w.feed("You crush a fire beetle for 20 points of damage.", 100) -- index 100 ms old: no re-read
    T.assert_eq(w.spawn_reads, 1, "no re-read inside 250 ms")
    w.feed("You crush a fire beetle for 20 points of damage.", 200) -- 300 ms old: re-read for the new name
    T.assert_eq(w.spawn_reads, 2, "re-read for a name the index has not seen")
    w.feed("A fire beetle hits YOU for 5 points of damage.", 40)
    T.assert_eq(w.spawn_reads, 2, "hits on you never force a re-read")
end

function M.test_targets_resolve_to_spawns(T)
    -- Raw names with spawn numbers now match chat names, so outgoing numbers can anchor to the mob.
    local w = fake_world({ spawns = ZONE, player = { target_id = 102 } })
    local out = w.feed("You crush a goblin warrior for 379 points of damage.")
    T.assert_eq(out[1].target_id, 102, "current target chosen among duplicates")

    -- The extended target list is read from spawn_id.
    local w2 = fake_world({ spawns = ZONE, xtargets = { [1] = { type = 1, spawn_id = 102 } } })
    local out2 = w2.feed("You crush a goblin warrior for 379 points of damage.")
    T.assert_eq(out2[1].target_id, 102, "xtarget hater preferred")

    -- All of the player's extended target slots are read, not just the first 20.
    local w3 = fake_world({ spawns = ZONE, player = { xtarget_slots = 25 },
                            xtargets = { [23] = { type = 1, spawn_id = 102 } } })
    local out3 = w3.feed("You crush a goblin warrior for 379 points of damage.")
    T.assert_eq(out3[1].target_id, 102, "slot 23 of 25 read")
end

function M.test_hp_watch_finds_the_mob_hit(T)
    -- Two goblin warriors on the extended target list; you target 102 after putting a DoT on 101.
    local w = fake_world({ spawns = ZONE, player = { target_id = 102 },
                           xtargets = { [1] = { spawn_id = 101 }, [2] = { spawn_id = 102 } } })
    local tick = "A goblin warrior has taken 50 damage from your Flame Lick."
    -- 100 ms apart: lines within 50 ms of each other are one AoE burst, spread over the mobs.
    T.assert_eq(w.feed("You crush a goblin warrior for 379 points of damage.", 40)[1].target_id, 102,
        "your swing: your target")
    T.assert_eq(w.feed(tick, 100)[1].target_id, 102, "first look at their HP: nothing to compare yet")

    w.hp[101] = 93 -- the tick's HP arrives with its line
    T.assert_eq(w.feed(tick, 100)[1].target_id, 101, "the warrior whose HP fell")
    T.assert_eq(w.feed(tick, 100)[1].target_id, 102, "a drop counts once: next poll, back to the target")

    w.hp[101], w.hp[102] = 85, 90 -- both hit at once: the drop does not decide
    T.assert_eq(w.feed(tick, 100)[1].target_id, 102, "your target, as without HP")

    -- No combat for a while: the watch stops, and an old HP cannot pass for a fresh drop.
    local reads = w.hp_reads
    for _ = 1, 10 do
        w.now = w.now + 1000
        w.adapter:poll()
    end
    T.assert_true(w.hp_reads - reads <= 5 * 2, "it stopped reading HP once combat went quiet")
    w.hp[101] = 40
    T.assert_eq(w.feed(tick, 100)[1].target_id, 102, "no false drop after the pause")

    -- Mobs with a name of their own are never watched.
    local w2 = fake_world({ spawns = ZONE, xtargets = { [1] = { spawn_id = 103 } } })
    for _ = 1, 5 do w2.feed("You crush Otherguy for 10 points of damage.", 40) end
    T.assert_eq(w2.hp_reads, 0, "nothing to tell apart, nothing read")
end

function M.test_heal_crit_through_adapter(T)
    local w = fake_world()
    w.emitted = {}
    w.queue = {
        "You perform an exceptional heal! (6380)",
        SELF .. " has healed himself for 221 points of damage. (Scream of Death Strike)",
        SELF .. " hit a goblin warrior for 3190 points of non-melee damage. (Scream of Death Strike)",
    }
    w.adapter:poll()
    T.assert_eq(#w.emitted, 2, "the heal and the hit")
    T.assert_true(w.emitted[1].is_crit and w.emitted[1].amount == 221, "crit heal at the healed amount")
    T.assert_false(w.emitted[2].is_crit, "the hit is not the heal crit")

    w.queue = { "You perform an exceptional heal! (1800)" } -- full health: no heal line follows
    w.adapter:poll()
    w.now = w.now + 500
    w.adapter:poll()
    T.assert_eq(#w.emitted, 2, "no \"+1,800!\" later")
end

function M.test_pets_reach_the_screen(T)
    local w = fake_world({ spawns = ZONE, player = { pet_id = 50 } })

    local melee = w.feed("Testpet slashes a goblin warrior for 50 points of damage.")
    T.assert_eq(#melee, 1, "pet melee on a multi-word target shown")
    T.assert_eq(melee[1].direction, constants.DIRECTIONS.PET)
    T.assert_eq(melee[1].source_id, 50)

    local swarm = w.feed(SELF .. "`s Animated Corpse hit a goblin warrior for 77 points of non-melee damage. (Envenomed Bolt)")
    T.assert_eq(#swarm, 1, "ownerless swarm pet's nuke shown")
    T.assert_eq(swarm[1].direction, constants.DIRECTIONS.PET)
    T.assert_eq(swarm[1].source_id, 61)

    T.assert_eq(#w.feed("Otherguy`s Animated Corpse hit a goblin warrior for 77 points of non-melee damage. (Plague)"), 0,
        "another player's swarm pet ignored")
end

function M.test_fake_matcher_fires_overlapping_masks(T)
    -- Sanity check of the fake: these two old FCT masks both match one melee line, which is what
    -- made every hit pop twice.
    local line = "You crush a goblin warrior for 379 points of damage."
    T.assert_true(mq_match("You #*# for #*# of damage.", line), "specific mask matches")
    T.assert_true(mq_match("#*# for #*# of damage.", line), "catch-all-ish mask also matches")
    T.assert_false(mq_match("#*# for #*# of damage.", line .. " (Flame Lick)"), "whole line must match")
end

function M.test_one_catch_all_event_registered(T)
    local w = fake_world()
    T.assert_eq(#w.registered, 1, "exactly one chat event")
    T.assert_eq(w.registered[1].mask, "#*#", "catch-all mask")

    w.adapter:shutdown()
    T.assert_eq(#w.registered, 0, "unregistered on shutdown")
end

function M.test_each_line_emits_once(T)
    local w = fake_world()
    local cases = {
        { "You crush a goblin warrior for 379 points of damage.", constants.DIRECTIONS.OUTGOING, constants.CATEGORIES.MELEE },
        { "A goblin warrior hits YOU for 78 points of damage.", constants.DIRECTIONS.INCOMING, constants.CATEGORIES.MELEE },
        { "You have been healed for 120 points of damage.", constants.DIRECTIONS.INCOMING, constants.CATEGORIES.HEAL },
        { "You try to crush a goblin warrior, but a goblin warrior parries!", constants.DIRECTIONS.OUTGOING, constants.CATEGORIES.AVOID },
        { SELF .. " hit a goblin warrior for 3190 points of non-melee damage. (Flame Lick)", constants.DIRECTIONS.OUTGOING, constants.CATEGORIES.SPELL },
        { "a goblin shaman hit " .. SELF .. " for 412 points of non-melee damage. (Winged Death)", constants.DIRECTIONS.INCOMING, constants.CATEGORIES.SPELL },
        { SELF .. " has healed himself for 221 points of damage. (Lifetap)", constants.DIRECTIONS.INCOMING, constants.CATEGORIES.HEAL },
    }
    for _, c in ipairs(cases) do
        local out = w.feed(c[1])
        T.assert_eq(#out, 1, "one event for: " .. c[1])
        T.assert_eq(out[1].direction, c[2], "direction for: " .. c[1])
        T.assert_eq(out[1].category, c[3], "category for: " .. c[1])
    end
end

function M.test_triune_spell_crit_through_adapter(T)
    local w = fake_world()
    -- Both lines arrive in the same doevents batch, as they do in game.
    w.emitted = {}
    w.queue = {
        "You deliver a critical blast! (13829) (Flame Lick)",
        SELF .. " hit a goblin warrior for 13829 points of non-melee damage. (Flame Lick)",
    }
    w.adapter:poll()
    T.assert_eq(#w.emitted, 1, "one number for crit announcement + hit")
    T.assert_true(w.emitted[1].is_crit, "shown as a crit")
    T.assert_eq(w.emitted[1].amount, 13829)

    w.now = w.now + 500
    w.adapter:poll()
    T.assert_eq(#w.emitted, 1, "no late standalone crit")
end

function M.test_ignored_lines(T)
    local w = fake_world()
    T.assert_eq(#w.feed("Otherguy hit a goblin warrior for 500 points of non-melee damage. (Ice Comet)"), 0,
        "another player's nuke is not shown")
    T.assert_eq(#w.feed("[FCT] Parsed outgoing/melee amt=379 crit=false target=a goblin warrior(0)"), 0,
        "FCT's own debug output is skipped")
    T.assert_eq(#w.feed("Otherguy tells you, 'You crush a rat for 99999 points of damage.'"), 0,
        "speech is not combat")
end

function M.test_crit_after_its_hit_is_passed_on(T)
    -- Rare on Triune (it sends the crit first), but the hit has been shown by the time the crit
    -- arrives: the adapter hands the same event back, marked, so it can be shown again as a crit.
    local w = fake_world({ spawns = ZONE, player = { pet_id = 50 } })
    w.emitted = {}
    w.queue = {
        "You crush a goblin warrior for 1,800 points of damage.",
        "You land a Crippling Blow! (1,800)",
    }
    w.adapter:poll()
    T.assert_eq(#w.emitted, 1, "the hit, once")
    T.assert_eq(#w.upgraded, 1, "then the upgrade")
    T.assert_true(w.upgraded[1] == w.emitted[1], "for the same event")
    T.assert_true(w.upgraded[1].is_crit and w.upgraded[1].is_crippling)

    -- Someone else's hit never reached the screen, so their crit is not passed on either.
    w.upgraded = {}
    w.queue = {
        "Otherguy crushes a goblin warrior for 900 points of damage.",
        "Otherguy scores a critical hit! (900)",
    }
    w.adapter:poll()
    T.assert_eq(#w.upgraded, 0)
end

function M.test_other_players_runes_stay_off_screen(T)
    local w = fake_world({ spawns = ZONE })
    T.assert_eq(#w.feed("The rune on Otherguy absorbs 80 points of damage."), 0, "no source name: not yours")
    T.assert_eq(#w.feed("Otherguy has shielded himself from 120 points of damage. (Silver Skin)"), 0)
    local mine = w.feed(SELF .. " has shielded himself from 120 points of damage. (Silver Skin)")
    T.assert_eq(#mine, 1, "your own rune shows")
    T.assert_eq(mine[1].category, constants.CATEGORIES.ABSORB)
end

return M
