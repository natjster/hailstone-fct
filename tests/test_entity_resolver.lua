local constants    = require("core.constants")
local resolver_mod = require("core.entity_resolver")

local M = {}

function M.test_normalize_matches_chat_to_raw_spawn_names(T)
    local n = resolver_mod.normalize_name
    T.assert_eq(n("a_rat01"), "a rat", "spawn number stripped")
    T.assert_eq(n("a_decaying_skeleton00"), "a decaying skeleton")
    T.assert_eq(n("A gantru moktor"), "a gantru moktor", "chat capital folded")
    T.assert_eq(n("Shak_Dathor_Warlord00"), "shak dathor warlord")
    T.assert_eq(n("Testchar`s_Animated_Corpse00"), "testchar`s animated corpse", "backtick kept")
    T.assert_eq(n("Testchar"), "testchar", "player names unchanged")
    T.assert_eq(resolver_mod.squash("a withered caretaker"), "awitheredcaretaker")
end

function M.test_duplicate_mob_names_and_aoe_spread(T)
    local r = resolver_mod.new()
    -- Raw names, as hailstone.spawns() gives them (chat shows "a decaying skeleton").
    local ctx = {
        player = { spawn_id = 1, target_id = 102, pet_id = 50, x = 0, y = 0, z = 0 },
        spawns = {
            { id = 101, name = "a_decaying_skeleton00", x = 10, y = 0, z = 0, corpse = false },
            { id = 102, name = "a_decaying_skeleton01", x = 20, y = 0, z = 0, corpse = false },
        },
        xtargets = {},
        visible = { [101] = true, [102] = true },
        now_ms = 1000,
    }

    -- Melee hit prefers current target (102).
    local melee_ev = { direction = constants.DIRECTIONS.OUTGOING, category = constants.CATEGORIES.MELEE, timestamp_ms = 1000 }
    T.assert_eq(r:resolve_target("a decaying skeleton", melee_ev, ctx), 102, "prefers current target")

    -- AoE spell hits within 50ms spread across 102 and 101.
    local spell1 = { direction = constants.DIRECTIONS.OUTGOING, category = constants.CATEGORIES.SPELL, timestamp_ms = 1010 }
    local spell2 = { direction = constants.DIRECTIONS.OUTGOING, category = constants.CATEGORIES.SPELL, timestamp_ms = 1020 }
    local id1 = r:resolve_target("a decaying skeleton", spell1, ctx)
    local id2 = r:resolve_target("a decaying skeleton", spell2, ctx)
    T.assert_true(id1 ~= id2, "AoE burst spreads across duplicate mobs")
end

function M.test_index_lookup_squash_fallback_and_corpses(T)
    local r = resolver_mod.new()
    local idx = resolver_mod.build_index({
        { id = 201, name = "a_withered_caretaker00" },
        { id = 202, name = "a_gantru_moktor00", corpse = true },
        { id = 203, name = "a_gantru_moktor01" },
    })
    local ev = { direction = constants.DIRECTIONS.OUTGOING, category = constants.CATEGORIES.SPELL, timestamp_ms = 1 }
    local ctx = { player = { spawn_id = 1 }, index = idx, now_ms = 1 }
    T.assert_eq(r:resolve_target("awitheredcaretaker", ev, ctx), 201, "space-less server name resolved")
    T.assert_eq(r:resolve_target("A gantru moktor", ev, ctx), 203, "corpse skipped")
    T.assert_true(resolver_mod.knows_name(idx, "a gantru moktor"))
    T.assert_false(resolver_mod.knows_name(idx, "a fire beetle"))
end

function M.test_player_position_from_own_spawn(T)
    -- hailstone.player() carries no coordinates; the player's spawn does.
    local r = resolver_mod.new()
    local ctx = {
        player = { spawn_id = 1, target_id = 0 },
        spawns = {
            { id = 1, name = "Testchar", x = 0, y = 0, z = 0 },
            { id = 301, name = "a_goblin00", x = 900, y = 0, z = 0 },
            { id = 302, name = "a_goblin01", x = 12, y = 0, z = 0 },
        },
        now_ms = 1,
    }
    local ev = { direction = constants.DIRECTIONS.OUTGOING, category = constants.CATEGORIES.MELEE, timestamp_ms = 1 }
    T.assert_eq(r:resolve_target("a goblin", ev, ctx), 302, "melee picks the goblin in reach")
end

local OUT, PET = constants.DIRECTIONS.OUTGOING, constants.DIRECTIONS.PET
local C = constants.CATEGORIES

function M.test_own_swings_land_on_your_target(T)
    -- Your target (102) is off screen; the other skeleton is on the extended target list, was
    -- fought a moment ago and is on screen. It outscored the target, but melee only hits the target.
    local function setup()
        local r = resolver_mod.new()
        r:mark_combatant(101, 990)
        local ctx = {
            player = { spawn_id = 1, target_id = 102, x = 0, y = 0, z = 0 },
            spawns = {
                { id = 101, name = "a_decaying_skeleton00", x = 5, y = 0, z = 0 },
                { id = 102, name = "a_decaying_skeleton01", x = 20, y = 0, z = 0 },
            },
            xtargets = { [101] = true },
            visible = { [101] = true },
            now_ms = 1000,
        }
        return r, ctx
    end
    local r, ctx = setup()
    T.assert_eq(r:resolve_target("a decaying skeleton", { direction = OUT, category = C.MELEE, amount = 80, timestamp_ms = 1000 }, ctx),
        102, "a hit goes to your target")
    T.assert_eq(r:resolve_target("a decaying skeleton", { direction = OUT, category = C.AVOID, amount = 0, timestamp_ms = 1000 }, ctx),
        102, "and so does a miss")
    r, ctx = setup()
    T.assert_eq(r:resolve_target("a decaying skeleton", { direction = OUT, category = C.MELEE, amount = 80,
        subkind = constants.SUBKINDS.RAMPAGE, timestamp_ms = 1000 }, ctx), 101, "a rampage is scored as before")
end

function M.test_mobs_beyond_melee_reach_are_ruled_out(T)
    local r = resolver_mod.new()
    r:mark_combatant(101, 990)
    local ctx = {
        player = { spawn_id = 1, target_id = 0 },
        spawns = {
            { id = 1, name = "Testchar", x = 0, y = 0, z = 0 },
            { id = 50, name = "Testpet", owner = 1, x = 500, y = 0, z = 0 },
            { id = 101, name = "a_goblin00", x = 200, y = 0, z = 0 },
            { id = 102, name = "a_goblin01", x = 10, y = 0, z = 0 },
            { id = 103, name = "a_goblin02", x = 505, y = 0, z = 0 },
        },
        xtargets = { [101] = true, [103] = true },
        visible = { [101] = true, [103] = true },
        now_ms = 1000,
    }
    local melee = { direction = OUT, category = C.MELEE, amount = 40, timestamp_ms = 1000 }
    T.assert_eq(r:resolve_target("a goblin", melee, ctx), 102, "the goblins 200 and 505 away cannot be hit in melee")
    local spell = { direction = OUT, category = C.SPELL, amount = 40, timestamp_ms = 2000 }
    T.assert_true(r:resolve_target("a goblin", spell, ctx) ~= 102, "a spell reaches them, so scoring decides")

    -- A pet swings from where it stands, not where you do.
    local pet_hit = { direction = PET, category = C.MELEE, amount = 40, source_id = 50, timestamp_ms = 3000 }
    T.assert_eq(r:resolve_target("a goblin", pet_hit, ctx), 103, "the goblin beside the pet")
    local by_name = { direction = PET, category = C.MELEE, amount = 40, source_name = "Testpet", timestamp_ms = 4000 }
    T.assert_eq(r:resolve_target("a goblin", by_name, ctx), 103, "the pet found by its name too")

    -- None in reach: the positions must be off, so nobody is ruled out.
    ctx.spawns[4].x = 300
    T.assert_eq(r:resolve_target("a goblin", { direction = OUT, category = C.MELEE, amount = 40, timestamp_ms = 5000 }, ctx),
        101, "still resolved, by score")
end

function M.test_hp_drop_names_the_mob_hit(T)
    local function ctx_with(dropped)
        return {
            player = { spawn_id = 1, target_id = 102, x = 0, y = 0, z = 0 },
            spawns = {
                { id = 101, name = "a_rat00", x = 10, y = 0, z = 0 },
                { id = 102, name = "a_rat01", x = 12, y = 0, z = 0 },
                { id = 103, name = "a_rat02", x = 14, y = 0, z = 0 },
            },
            xtargets = { [101] = true, [102] = true, [103] = true },
            now_ms = 1000,
            hp_dropped = dropped,
        }
    end
    local tick = { direction = OUT, category = C.DOT, amount = 50, timestamp_ms = 1000 }

    -- Your DoT ticks on the rat you cast it on, though you have since targeted another.
    T.assert_eq(resolver_mod.new():resolve_target("a rat", tick, ctx_with({ [101] = true })), 101,
        "the one rat whose HP fell beats your target")
    T.assert_eq(resolver_mod.new():resolve_target("a rat", tick, ctx_with({})), 102,
        "with no drop seen, your target as before")

    -- An AoE lands on two of the three: the numbers go to those two, never to the third.
    local r = resolver_mod.new()
    local ctx = ctx_with({ [101] = true, [103] = true })
    local seen = {}
    for i = 1, 4 do
        local id = r:resolve_target("a rat", { direction = OUT, category = C.SPELL, amount = 300, timestamp_ms = 1000 + i }, ctx)
        seen[id] = true
    end
    T.assert_true(seen[101] and seen[103] and not seen[102], "spread over the rats that took damage")

    -- A miss takes no HP, so a drop (someone else's hit) says nothing about it.
    local miss = { direction = OUT, category = C.AVOID, amount = 0, timestamp_ms = 1000 }
    local c2 = ctx_with({ [101] = true })
    c2.player.target_id = 0
    T.assert_eq(resolver_mod.new():resolve_target("a rat", miss, c2), 101, "closest rat, as without the drop")
    c2.hp_dropped = { [103] = true }
    T.assert_eq(resolver_mod.new():resolve_target("a rat", miss, c2), 101, "the drop on 103 is ignored")
end

function M.test_pet_and_swarm_pet_attribution(T)
    local r = resolver_mod.new()
    local player = { spawn_id = 1, pet_id = 50, name = "Testchar" }
    local spawns = {
        { id = 50, name = "Xabob", owner = 1 },
        { id = 51, name = "Elemental Swarm", owner = 1 },
        { id = 99, name = "Other Pet", owner = 2 },
        -- Stock EQEmu swarm pets carry no owner; they are named for it.
        { id = 61, name = "Testchar`s_Animated_Corpse00", owner = 0 },
        { id = 62, name = "Otherguy`s_Animated_Corpse00", owner = 0 },
    }
    local ok1, id1 = r:is_player_pet("Xabob", player, spawns)
    T.assert_true(ok1 and id1 == 50, "focused pet recognized")

    local ok2, id2 = r:is_player_pet("Elemental Swarm", player, spawns)
    T.assert_true(ok2 and id2 == 51, "swarm pet with owner==self recognized")

    local ok3 = r:is_player_pet("Other Pet", player, spawns)
    T.assert_false(ok3, "unrelated pet rejected")

    local ok4, id4 = r:is_player_pet("Testchar`s Animated Corpse", player, spawns)
    T.assert_true(ok4 and id4 == 61, "ownerless swarm pet named for the player recognized")

    local ok5 = r:is_player_pet("Otherguy`s Animated Corpse", player, spawns)
    T.assert_false(ok5, "another player's swarm pet rejected")

    local ok6, id6 = r:is_player_pet("Testchar's warder", player, spawns)
    T.assert_true(ok6 and id6 == 0, "named for the player but not in the list: still yours, no id")
end

function M.test_nameplate_context_sharpens_disambiguation(T)
    local r = resolver_mod.new()
    local spawns = {
        { id = 1, name = "Testchar", x = 0, y = 0, z = 0 },
        { id = 101, name = "a_goblin00", x = 10, y = 0, z = 0, corpse = false },
        { id = 102, name = "a_goblin01", x = 10, y = 0, z = 0, corpse = false },
    }
    local spell = { direction = OUT, category = C.SPELL, amount = 300, timestamp_ms = 1000 }

    -- Aggro percent breaks ties when target_id is 0 and no HP drop occurred.
    local ctx_aggro = {
        player = { spawn_id = 1, target_id = 0, x = 0, y = 0, z = 0 },
        spawns = spawns,
        visible = {
            [101] = { aggro_percent = 0 },
            [102] = { aggro_percent = 85 },
        },
        now_ms = 1000,
    }
    T.assert_eq(resolver_mod.new():resolve_target("a goblin", spell, ctx_aggro), 102, "aggro_percent > 0 breaks tie")

    -- Nameplate target_id / is_target identifies target when player.target_id is 0.
    local ctx_tgt = {
        player = { spawn_id = 1, target_id = 0, x = 0, y = 0, z = 0 },
        spawns = spawns,
        visible = {
            [101] = { is_target = true },
            [102] = { aggro_percent = 100 },
        },
        plate_target_id = 101,
        now_ms = 2000,
    }
    T.assert_eq(resolver_mod.new():resolve_target("a goblin", spell, ctx_tgt), 101, "nameplate target outscores aggro")

    -- Nameplate corpse flag skips freshly-dead mob even before spawn index refreshes.
    local ctx_corpse = {
        player = { spawn_id = 1, target_id = 0, x = 0, y = 0, z = 0 },
        spawns = spawns,
        visible = {
            [101] = { corpse = true, aggro_percent = 100 },
            [102] = { corpse = false },
        },
        now_ms = 3000,
    }
    T.assert_eq(resolver_mod.new():resolve_target("a goblin", spell, ctx_corpse), 102, "freshly-dead nameplate corpse skipped")
end

return M
