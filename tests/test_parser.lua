local constants  = require("core.constants")
local parser_mod = require("core.parser")

local M = {}

function M.test_all_outgoing_verbs_and_commas(T)
    local p = parser_mod.new(100)
    local verbs = {
        "crush", "slash", "hit", "backstab", "bash", "strike", "kick",
        "pierce", "frenzy", "punch", "bite", "claw", "maul", "sting",
        "slice", "gore", "smash", "rend",
    }
    for i, v in ipairs(verbs) do
        local line = string.format("You %s a decaying skeleton for 1,234 points of damage.", v)
        local ev = p:parse_line(line, i * 200)
        T.assert_true(ev ~= nil, "verb " .. v .. " parsed")
        T.assert_eq(ev.direction, constants.DIRECTIONS.OUTGOING)
        T.assert_eq(ev.category, constants.CATEGORIES.MELEE)
        T.assert_eq(ev.amount, 1234, "comma stripped for " .. v)
        T.assert_eq(ev.target_name, "a decaying skeleton")
    end

    local ramp = p:parse_line("You slash a goblin for 500 points of damage. (Wild Rampage)", 99999)
    T.assert_eq(ramp.subkind, constants.SUBKINDS.WILD_RAMPAGE)
    T.assert_eq(ramp.amount, 500)
end

function M.test_anti_spoof_speech_rejection(T)
    local p = parser_mod.new(100)
    local spoofs = {
        'Player says, "You slash a rat for 99999 points of damage."',
        "Player tells you, 'You score a critical hit! (9999)'",
        "Player shouts, You have healed Tank for 5000 points of damage.",
        "Player -> You: a mob hits YOU for 9000 points of damage.",
    }
    for _, line in ipairs(spoofs) do
        T.assert_eq(p:parse_line(line, 1000), nil, "spoofed speech rejected: " .. line)
    end
end

function M.test_crit_correlation_both_orders_and_standalone(T)
    -- Order 1: crit arrives before hit -> hit gets is_crit=true, no duplicate
    local p1 = parser_mod.new(100)
    local c1 = p1:parse_line("You score a critical hit! (2,400)", 1000)
    T.assert_eq(c1, nil, "crit buffered")
    local h1 = p1:parse_line("You slash a rat for 2,400 points of damage.", 1010)
    T.assert_true(h1 ~= nil and h1.is_crit, "hit upgraded by buffered crit")
    T.assert_eq(#p1:flush_expired_crits(2000), 0, "no duplicate standalone crit")

    -- Order 2: hit arrives before crit -> upgrade callback invoked, no duplicate
    local p2 = parser_mod.new(100)
    local upgraded = false
    local h2 = p2:parse_line("You land a Crippling Blow! (1,800)", 1000)
    T.assert_eq(h2, nil)
    p2:reset()
    local hit_first = p2:parse_line("You crush a rat for 1,800 points of damage.", 1000, function(ev, is_crip)
        upgraded = is_crip and ev
    end)
    T.assert_true(hit_first ~= nil)
    local crit_second = p2:parse_line("You land a Crippling Blow! (1,800)", 1020)
    T.assert_eq(crit_second, nil, "second crit line suppressed")
    T.assert_true(upgraded == hit_first, "callback gets the hit's event")
    T.assert_true(hit_first.is_crit and hit_first.is_crippling, "and the event is marked")

    -- Order 3: standalone crit when normal hit is filtered out
    local p3 = parser_mod.new(100)
    p3:parse_line("You deliver a critical blast! (3,100)", 1000)
    local flushed = p3:flush_expired_crits(1150)
    T.assert_eq(#flushed, 1, "standalone crit emitted after 100ms")
    T.assert_eq(flushed[1].category, constants.CATEGORIES.SPELL)
    T.assert_eq(flushed[1].amount, 3100)
    T.assert_true(flushed[1].is_crit)
end

function M.test_heals_dots_avoidance_resists_and_runes(T)
    local p = parser_mod.new(100)

    local avoid = p:parse_line("a goblin tries to slash YOU, but YOU dodge!", 100)
    T.assert_eq(avoid.direction, constants.DIRECTIONS.INCOMING)
    T.assert_eq(avoid.category, constants.CATEGORIES.AVOID)
    T.assert_eq(avoid.subkind, constants.SUBKINDS.DODGE)

    local rune_full = p:parse_line("You try to hit a wizard, but a wizard's magical skin absorbs the blow!", 200)
    T.assert_eq(rune_full.category, constants.CATEGORIES.ABSORB)
    T.assert_eq(rune_full.subkind, constants.SUBKINDS.RUNE)

    local rune_part = p:parse_line("Your magical skin absorbs 450 points of damage.", 300)
    T.assert_eq(rune_part.category, constants.CATEGORIES.ABSORB)
    T.assert_eq(rune_part.amount, 450)

    local dot_out = p:parse_line("a gnoll has taken 215 damage from your Ignite.", 400)
    T.assert_eq(dot_out.direction, constants.DIRECTIONS.OUTGOING)
    T.assert_eq(dot_out.category, constants.CATEGORIES.DOT)
    T.assert_eq(dot_out.amount, 215)
    T.assert_eq(dot_out.spell_name, "Ignite")

    local heal_in = p:parse_line("Cleric has healed you for 1,200 points of damage.", 500)
    T.assert_eq(heal_in.direction, constants.DIRECTIONS.INCOMING)
    T.assert_eq(heal_in.category, constants.CATEGORIES.HEAL)
    T.assert_eq(heal_in.amount, 1200)

    local res = p:parse_line("Your target resisted the Snare spell.", 600)
    T.assert_eq(res.category, constants.CATEGORIES.RESIST)
    T.assert_eq(res.spell_name, "Snare")
end

-- ---------------------------------------------------------------------------------------------
-- Project Triune line shapes (taken from real client logs; character and player names replaced).
-- Triune prints the character's name where stock EQEmu prints "You", and appends "(Spell Name)".
-- ---------------------------------------------------------------------------------------------

local SELF = "Testchar"

local function triune_parser()
    local p = parser_mod.new(100)
    p:set_self_name(SELF)
    return p
end

function M.test_suffix_split_keeps_crit_amounts(T)
    local body, tag = parser_mod.split_suffix("You deliver a critical blast! (3190) (Flame Lick)")
    T.assert_eq(body, "You deliver a critical blast! (3190)", "spell suffix removed")
    T.assert_eq(tag, "Flame Lick")

    body, tag = parser_mod.split_suffix("You score a critical hit! (2,400)")
    T.assert_eq(body, "You score a critical hit! (2,400)", "numeric crit amount kept")
    T.assert_eq(tag, nil)

    body, tag = parser_mod.split_suffix("Pet (Owner: " .. SELF .. ") hit a rat for 5 points of non-melee damage. (Plague)")
    T.assert_eq(tag, "Plague", "only the trailing parenthetical is split")
    T.assert_true(body:find("(Owner: " .. SELF .. ")", 1, true) ~= nil, "owner tag left in place")
end

function M.test_triune_own_spell_damage_is_outgoing(T)
    local line = SELF .. " hit a goblin warrior for 3,190 points of non-melee damage. (Flame Lick)"

    local ev = triune_parser():parse_line(line, 1000)
    T.assert_true(ev ~= nil, "Triune spell line parsed")
    T.assert_eq(ev.direction, constants.DIRECTIONS.OUTGOING)
    T.assert_eq(ev.category, constants.CATEGORIES.SPELL)
    T.assert_eq(ev.amount, 3190)
    T.assert_eq(ev.source_name, "You", "character name normalized to You")
    T.assert_eq(ev.target_name, "a goblin warrior")
    T.assert_eq(ev.spell_name, "Flame Lick")

    -- Without the character's name the line is someone else's (and the dispatcher drops it).
    local unknown = parser_mod.new(100):parse_line(line, 1000)
    T.assert_eq(unknown.direction, constants.DIRECTIONS.OTHER, "needs set_self_name")

    -- Another player's nuke stays third-party.
    local other = triune_parser():parse_line("Otherguy hit a goblin warrior for 500 points of non-melee damage. (Ice Comet)", 1000)
    T.assert_eq(other.direction, constants.DIRECTIONS.OTHER)
    T.assert_eq(other.source_name, "Otherguy")
end

function M.test_triune_spell_damage_on_you_is_incoming(T)
    local p = triune_parser()
    local ev = p:parse_line("a goblin shaman hit " .. SELF .. " for 412 points of non-melee damage. (Winged Death)", 1000)
    T.assert_eq(ev.direction, constants.DIRECTIONS.INCOMING)
    T.assert_eq(ev.category, constants.CATEGORIES.SPELL)
    T.assert_eq(ev.amount, 412)
    T.assert_eq(ev.source_name, "a goblin shaman")
    T.assert_eq(ev.target_name, "You")
    T.assert_eq(ev.spell_name, "Winged Death")

    -- Your own spell landing on you counts as damage taken.
    local selfhit = p:parse_line(SELF .. " hit " .. SELF .. " for 50 points of non-melee damage. (Flame Lick)", 2000)
    T.assert_eq(selfhit.direction, constants.DIRECTIONS.INCOMING)
    T.assert_eq(selfhit.source_name, "You")
end

function M.test_triune_spell_crit_with_suffix_correlates(T)
    local p = triune_parser()
    T.assert_eq(p:parse_line("You deliver a critical blast! (13,829) (Flame Lick)", 1000), nil, "crit buffered")
    local hit = p:parse_line(SELF .. " hit a goblin warrior for 13,829 points of non-melee damage. (Flame Lick)", 1010)
    T.assert_true(hit ~= nil and hit.is_crit, "spell hit upgraded by the suffixed crit line")
    T.assert_eq(hit.direction, constants.DIRECTIONS.OUTGOING)
    T.assert_eq(#p:flush_expired_crits(2000), 0, "no duplicate standalone crit")
end

function M.test_triune_lifetap_and_named_heals(T)
    local p = triune_parser()

    for _, refl in ipairs({ "himself", "herself", "itself" }) do
        local ev = p:parse_line(SELF .. " has healed " .. refl .. " for 221 points of damage. (Lifetap)", 1000)
        T.assert_true(ev ~= nil, "self heal parsed (" .. refl .. ")")
        T.assert_eq(ev.direction, constants.DIRECTIONS.INCOMING)
        T.assert_eq(ev.category, constants.CATEGORIES.HEAL)
        T.assert_eq(ev.amount, 221)
        T.assert_eq(ev.source_name, "You")
        T.assert_eq(ev.target_name, "You")
        T.assert_eq(ev.spell_name, "Lifetap")
    end

    local out = p:parse_line(SELF .. " has healed Tankguy for 900 points of damage. (Light Healing)", 2000)
    T.assert_eq(out.direction, constants.DIRECTIONS.OUTGOING, "your heal on someone else")
    T.assert_eq(out.target_name, "Tankguy")

    local inc = p:parse_line("Clericguy has healed " .. SELF .. " for 900 points of damage.", 3000)
    T.assert_eq(inc.direction, constants.DIRECTIONS.INCOMING, "someone's heal on you, by name")
    T.assert_eq(inc.source_name, "Clericguy")

    T.assert_eq(p:parse_line("Otherguy has healed himself for 50 points of damage. (Lifetap)", 4000), nil,
        "another player's self heal ignored")

    -- Stock self-heal still parses, and keeps a Triune suffix as its spell.
    local stock = p:parse_line("You have been healed for 120 points of damage. (Elixir)", 5000)
    T.assert_eq(stock.direction, constants.DIRECTIONS.INCOMING)
    T.assert_eq(stock.amount, 120)
    T.assert_eq(stock.spell_name, "Elixir")
end

function M.test_split_attack_finds_the_verb(T)
    local a, v, t = parser_mod.split_attack("a gnoll pup slashes a decaying skeleton")
    T.assert_eq(a, "a gnoll pup"); T.assert_eq(v, "slashes"); T.assert_eq(t, "a decaying skeleton")

    a, v, t = parser_mod.split_attack("a rat frenzies on a snake")
    T.assert_eq(a, "a rat"); T.assert_eq(v, "frenzies on"); T.assert_eq(t, "a snake")

    T.assert_eq(parser_mod.split_attack("a stinging nettle withers"), nil, "no verb, no split")
end

function M.test_pet_melee_on_multi_word_targets(T)
    local p = triune_parser()
    local ev = p:parse_line("Testpet slashes a decaying skeleton for 50 points of damage.", 1000)
    T.assert_true(ev ~= nil, "pet melee on a multi-word target parsed")
    T.assert_eq(ev.direction, constants.DIRECTIONS.OTHER, "pet attribution happens at dispatch")
    T.assert_eq(ev.category, constants.CATEGORIES.MELEE)
    T.assert_eq(ev.source_name, "Testpet")
    T.assert_eq(ev.target_name, "a decaying skeleton")
    T.assert_eq(ev.amount, 50)

    local swarm = p:parse_line(SELF .. "`s Animated Corpse hits a gantru raldukan for 12 points of damage.", 2000)
    T.assert_eq(swarm.source_name, SELF .. "`s Animated Corpse", "multi-word attacker kept whole")
    T.assert_eq(swarm.target_name, "a gantru raldukan")

    local tagged = p:parse_line("Fido (Owner: " .. SELF .. ") bites a gantru raldukan for 9 points of damage.", 3000)
    T.assert_eq(tagged.direction, constants.DIRECTIONS.PET, "owner tag on melee")
    T.assert_eq(tagged.source_name, "Fido")

    -- Pet crit announcement correlates with the pet's hit.
    local p2 = triune_parser()
    T.assert_eq(p2:parse_line("Testpet scores a critical hit! (150)", 1000), nil)
    local crit = p2:parse_line("Testpet slashes a decaying skeleton for 150 points of damage.", 1010)
    T.assert_true(crit.is_crit, "pet crit merged into the hit")
end

function M.test_frenzy_on_two_word_verb(T)
    local p = triune_parser()
    local out = p:parse_line("You frenzy on a rat for 40 points of damage.", 1000)
    T.assert_eq(out.direction, constants.DIRECTIONS.OUTGOING)
    T.assert_eq(out.target_name, "a rat", "'on' is part of the verb")

    local inc = p:parse_line("a rat frenzies on YOU for 40 points of damage.", 2000)
    T.assert_true(inc ~= nil, "incoming frenzy parsed")
    T.assert_eq(inc.direction, constants.DIRECTIONS.INCOMING)
    T.assert_eq(inc.source_name, "a rat")

    local miss = p:parse_line("You try to frenzy on a rat, but miss!", 3000)
    T.assert_eq(miss.subkind, constants.SUBKINDS.MISS)
    T.assert_eq(miss.target_name, "a rat")

    local dodge = p:parse_line("a rat tries to frenzy on YOU, but YOU dodge!", 4000)
    T.assert_true(dodge ~= nil, "incoming frenzy avoidance parsed")
    T.assert_eq(dodge.direction, constants.DIRECTIONS.INCOMING)
    T.assert_eq(dodge.subkind, constants.SUBKINDS.DODGE)

    local other = p:parse_line("a rat frenzies on a snake for 7 points of damage.", 5000)
    T.assert_eq(other.source_name, "a rat")
    T.assert_eq(other.target_name, "a snake")
end

function M.test_flush_without_pending_allocates_nothing(T)
    local p = triune_parser()
    local a = p:flush_expired_crits(1000)
    local b = p:flush_expired_crits(2000)
    T.assert_eq(#a, 0)
    T.assert_true(a == b, "shared empty list when nothing is pending")
end

function M.test_triune_owner_tagged_pet_spell(T)
    local p = triune_parser()
    local pet = SELF .. "`s Animated Corpse"
    local ev = p:parse_line(pet .. " (Owner: " .. SELF .. ") hit a goblin warrior for 77 points of non-melee damage. (Envenomed Bolt)", 1000)
    T.assert_eq(ev.direction, constants.DIRECTIONS.PET, "owner tag naming you makes it your pet")
    T.assert_eq(ev.source_name, pet, "owner tag stripped from the source")
    T.assert_eq(ev.owner_name, SELF)
    T.assert_eq(ev.spell_name, "Envenomed Bolt")

    local other = p:parse_line("Fido (Owner: Otherguy) hit a goblin warrior for 77 points of non-melee damage. (Plague)", 2000)
    T.assert_eq(other.direction, constants.DIRECTIONS.OTHER, "someone else's pet stays third-party")
    T.assert_eq(other.source_name, "Fido")
end

-- Heal crits. On Triune they come from lifetaps: the announced amount is about twice the damage,
-- the heal line shows what was actually healed (capped by missing health), and at full health
-- there is no heal line at all. Amounts below are from real logs.
function M.test_heal_crit_takes_the_real_heal_amount(T)
    local p = triune_parser()
    T.assert_eq(p:parse_line("You perform an exceptional heal! (6380)", 1000), nil, "buffered")
    local ev = p:parse_line(SELF .. " has healed himself for 221 points of damage. (Scream of Death Strike)", 1001)
    T.assert_true(ev ~= nil and ev.is_crit, "the lifetap heal is the crit")
    T.assert_eq(ev.amount, 221, "shows what was healed, not the announced 6380")
    T.assert_eq(ev.direction, constants.DIRECTIONS.INCOMING)
    T.assert_eq(#p:flush_expired_crits(2000), 0, "nothing left over to show on its own")
end

function M.test_unmatched_heal_crit_is_not_shown(T)
    local p = triune_parser()
    p:parse_line("You perform an exceptional heal! (1800)", 1000)
    -- Full health: only the damage line follows. A heal crit never marks damage.
    local hit = p:parse_line(SELF .. " hit a gargantuan zelniak for 1800 points of non-melee damage. (Touch of the Cursed)", 1001)
    T.assert_false(hit.is_crit, "damage of the same amount is not the heal crit")
    T.assert_eq(#p:flush_expired_crits(2000), 0, "no \"+1,800!\" for a heal that never happened")

    -- Nor does a damage crit mark a heal.
    p:parse_line("You deliver a critical blast! (500) (Lifetap)", 3000)
    local heal = p:parse_line(SELF .. " has healed himself for 500 points of damage. (Lifetap)", 3001)
    T.assert_false(heal.is_crit)
end

function M.test_heal_crit_pairs_with_every_heal_shape(T)
    local p = triune_parser()
    p:parse_line("You perform an exceptional heal! (4000)", 1000)
    local ev = p:parse_line("You have been healed for 950 points of damage.", 1001)
    T.assert_true(ev.is_crit, "\"You have been healed\" checks pending crits")
    T.assert_eq(ev.amount, 950)

    p:parse_line("Otherguy performs an exceptional heal! (5000)", 2000)
    ev = p:parse_line("Otherguy has healed you for 1200 points of damage.", 2001)
    T.assert_true(ev.is_crit, "another caster's crit heal on you")
    T.assert_eq(ev.amount, 1200)

    p:parse_line("You perform an exceptional heal! (3000)", 3000)
    ev = p:parse_line(SELF .. " has healed Otherguy for 640 points of damage. (Light Healing)", 3001)
    T.assert_true(ev.is_crit and ev.direction == constants.DIRECTIONS.OUTGOING, "your crit heal on someone else")

    -- Someone else's crit heal on someone else is never shown, now or later.
    p:parse_line("Otherguy performs an exceptional heal! (2376)", 4000)
    T.assert_eq(p:parse_line("Otherguy has healed Thirdguy for 300 points of damage.", 4001), nil)
    T.assert_eq(#p:flush_expired_crits(5000), 0)
end

function M.test_heal_crit_pairs_with_the_next_heal_only(T)
    -- From a real log: the previous cast's heal is still inside the crit window when the crit
    -- arrives. The crit belongs to the heal after it.
    local p = triune_parser()
    local before = p:parse_line(SELF .. " has healed himself for 428 points of damage. (Scream of Death Strike)", 1000)
    p:parse_line("A gantru shojen hits YOU for 77 points of damage.", 1030)
    T.assert_eq(p:parse_line("You perform an exceptional heal! (1800)", 1040), nil)
    local after = p:parse_line(SELF .. " has healed himself for 2 points of damage. (Touch of the Cursed)", 1050)
    T.assert_false(before.is_crit, "the earlier heal is left alone")
    T.assert_true(after.is_crit, "the next heal is the crit")
    T.assert_eq(after.amount, 2)
    T.assert_eq(#p:flush_expired_crits(2000), 0)
end

-- DoTs. eqstr 12954 "You have taken %1 damage from %2 by %3" (caster, then spell, no period),
-- 12956 without a caster, 13327 "%1 has taken %2 damage from %3 by %4." for anyone's DoT, and
-- 12203 "%1  You have taken %2 points of damage." after a spell's own message.
function M.test_dot_on_you(T)
    local p = triune_parser()
    local ev = p:parse_line("You have taken 215 damage from a goblin shaman by Plague", 1000)
    T.assert_true(ev ~= nil, "the server's form, no final period")
    T.assert_eq(ev.direction, constants.DIRECTIONS.INCOMING)
    T.assert_eq(ev.category, constants.CATEGORIES.DOT)
    T.assert_eq(ev.amount, 215)
    T.assert_eq(ev.source_name, "a goblin shaman")
    T.assert_eq(ev.spell_name, "Plague")

    ev = p:parse_line("You have taken 1,215 damage from a goblin shaman by Plague.", 1100)
    T.assert_true(ev ~= nil and ev.amount == 1215 and ev.spell_name == "Plague", "with a period too")

    ev = p:parse_line("You have taken 40 damage from Poison Bolt", 1200)
    T.assert_true(ev ~= nil and ev.category == constants.CATEGORIES.DOT, "no caster")
    T.assert_eq(ev.spell_name, "Poison Bolt")
    T.assert_eq(ev.source_name, nil)

    ev = p:parse_line(SELF .. " has taken 90 damage from a goblin shaman by Plague.", 1300)
    T.assert_true(ev ~= nil and ev.direction == constants.DIRECTIONS.INCOMING, "named for you (Triune)")
    T.assert_eq(ev.target_name, "You")
end

function M.test_spell_damage_on_you_after_its_message(T)
    local p = triune_parser()
    -- A real line from the logs (two spaces before "You have taken", as eqstr 12203 has).
    local ev = p:parse_line("You stagger in pain as every bone in your body pulses.  You have taken 1,234 points of damage.", 1000)
    T.assert_true(ev ~= nil, "the spell's message no longer hides the damage")
    T.assert_eq(ev.direction, constants.DIRECTIONS.INCOMING)
    T.assert_eq(ev.category, constants.CATEGORIES.SPELL)
    T.assert_eq(ev.amount, 1234)
    T.assert_eq(p:parse_line("Otherguy tells you, 'Ow.  You have taken 5 points of damage.'", 1100), nil,
        "speech is still not combat")
end

function M.test_dots_named_for_their_caster(T)
    local p = triune_parser()
    local ev = p:parse_line("a goblin warrior has taken 300 damage from " .. SELF .. " by Plague.", 1000)
    T.assert_true(ev ~= nil and ev.direction == constants.DIRECTIONS.OUTGOING, "your DoT, Triune style")
    T.assert_eq(ev.source_name, "You")
    T.assert_eq(ev.target_name, "a goblin warrior")
    T.assert_eq(ev.spell_name, "Plague")

    ev = p:parse_line("a goblin warrior has taken 60 damage from Testpet (Owner: " .. SELF .. ") by Venom.", 1100)
    T.assert_true(ev ~= nil and ev.direction == constants.DIRECTIONS.PET, "your pet's DoT")
    T.assert_eq(ev.source_name, "Testpet")

    ev = p:parse_line("a goblin warrior has taken 70 damage from Otherguy by Plague.", 1200)
    T.assert_true(ev ~= nil and ev.direction == constants.DIRECTIONS.OTHER, "someone else's: left to dispatch")
    T.assert_eq(ev.source_name, "Otherguy")

    p:parse_line("You deliver a critical DoT! (300)", 1300)
    ev = p:parse_line("a goblin warrior has taken 300 damage from " .. SELF .. " by Plague.", 1301)
    T.assert_true(ev.is_crit, "DoT crits pair with it")
end

function M.test_avoidance_read_from_the_last_word(T)
    local p = triune_parser()
    local ev = p:parse_line("You try to slash a missionary, but a missionary dodges!", 1000)
    T.assert_eq(ev.subkind, constants.SUBKINDS.DODGE, "a missionary dodging is not a miss")
    ev = p:parse_line("You try to crush a dodgy merchant, but a dodgy merchant parries!", 1100)
    T.assert_eq(ev.subkind, constants.SUBKINDS.PARRY)
    ev = p:parse_line("You try to crush a goblin, but miss!", 1200)
    T.assert_eq(ev.subkind, constants.SUBKINDS.MISS)
    ev = p:parse_line("A goblin tries to hit YOU, but YOU block!", 1300)
    T.assert_eq(ev.subkind, constants.SUBKINDS.BLOCK)
    ev = p:parse_line("A goblin tries to hit YOU, but YOU are INVULNERABLE!", 1400)
    T.assert_eq(ev.subkind, constants.SUBKINDS.INVULN)
    ev = p:parse_line("A goblin tries to hit YOU, but YOUR magical skin absorbs the blow!", 1500)
    T.assert_eq(ev.category, constants.CATEGORIES.ABSORB, "a rune taking the blow")
end

function M.test_environment_and_damage_shields_on_you(T)
    local p = triune_parser()
    local cases = {
        { "YOU are burned!", constants.SUBKINDS.BURNED, "BURNED" },    -- 42 in the logs (a fire damage shield)
        { "YOU are burning!", constants.SUBKINDS.BURNING, "BURNING" }, -- 8 (lava)
        { "YOU were injured by falling.", constants.SUBKINDS.FALL, "FALL" },
        { "YOU are drowning!", constants.SUBKINDS.DROWN, "DROWNING" },
        { "YOU are pierced by thorns!", constants.SUBKINDS.THORNS, "THORNS" },
        { "YOU were sliced by a saw blade.", constants.SUBKINDS.TRAP, "TRAP" },
    }
    local formatter = require("core.formatter")
    local style = require("core.config_schema").defaults().style
    for i, c in ipairs(cases) do
        local ev = p:parse_line(c[1], 1000 + i)
        T.assert_true(ev ~= nil, c[1])
        T.assert_eq(ev.category, constants.CATEGORIES.ENV, c[1])
        T.assert_eq(ev.subkind, c[2], c[1])
        T.assert_eq(formatter.format_event(ev, style, 1), c[3], "shown as a word, not \"0\"")
    end
end

function M.test_more_crit_and_absorb_lines(T)
    local p = triune_parser()
    T.assert_eq(p:parse_line(SELF .. " scores a Deadly Strike!(2,400)", 1000), nil, "Deadly Strike buffered")
    local hit = p:parse_line("You hit a goblin for 2,400 points of damage.", 1001)
    T.assert_true(hit.is_crit, "and pairs with its hit")

    -- Real sequence: arcane mastery, then the crit with the amount, then the hit. One crit number.
    T.assert_eq(p:parse_line("Your arcane mastery triggers a critical blast on a gantru moktor!", 2000), nil)
    T.assert_eq(p:parse_line("You deliver a critical blast! (3190) (Denon's Desperate Dirge)", 2001), nil)
    local blast = p:parse_line(SELF .. " hit a gantru moktor for 3190 points of non-melee damage. (Denon's Desperate Dirge)", 2002)
    T.assert_true(blast.is_crit and blast.amount == 3190)
    T.assert_eq(#p:flush_expired_crits(3000), 0, "nothing left over")

    local ab = p:parse_line("a corrupted elysian elder tries to cast on YOU, but YOUR magical skin absorbs the spell.", 4000)
    T.assert_true(ab ~= nil and ab.category == constants.CATEGORIES.ABSORB, "a whole spell absorbed")
    T.assert_eq(ab.direction, constants.DIRECTIONS.INCOMING)
    T.assert_eq(require("core.formatter").format_event(ab, require("core.config_schema").defaults().style, 1), "ABSORB")
end

function M.test_runes_on_you_and_on_others(T)
    local p = triune_parser()
    local ev = p:parse_line(SELF .. " has shielded himself from 120 points of damage. (Silver Skin)", 1000)
    T.assert_true(ev ~= nil and ev.direction == constants.DIRECTIONS.INCOMING, "your rune, Triune style")
    T.assert_eq(ev.amount, 120)
    ev = p:parse_line("The rune on " .. SELF .. " absorbs 80 points of damage.", 1100)
    T.assert_eq(ev.direction, constants.DIRECTIONS.INCOMING)
    ev = p:parse_line("Otherguy has shielded himself from 120 points of damage. (Silver Skin)", 1200)
    T.assert_eq(ev.direction, constants.DIRECTIONS.OTHER, "someone else's")
    ev = p:parse_line("The rune on Otherguy absorbs 80 points of damage.", 1300)
    T.assert_eq(ev.direction, constants.DIRECTIONS.OTHER)
end

return M
