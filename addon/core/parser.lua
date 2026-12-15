-- Pure-Lua RoF2 / EQEmu combat message parser & 100ms crit correlator.
-- Zero dependencies on Hailstone or ImGui globals.

local constants = require("core.constants")

local M = {}

local Parser = {}
Parser.__index = Parser

local OUTGOING_VERBS = {
    crush = true, slash = true, hit = true, backstab = true, bash = true,
    strike = true, kick = true, pierce = true, frenzy = true, punch = true,
    bite = true, claw = true, maul = true, sting = true, slice = true,
    gore = true, smash = true, rend = true,
}

local INCOMING_VERBS = {
    crushes = true, slashes = true, hits = true, backstabs = true, bashes = true,
    strikes = true, kicks = true, pierces = true, frenzies = true, punches = true,
    bites = true, claws = true, mauls = true, stings = true, slices = true,
    gores = true, smashes = true, rends = true,
}

-- Third-person verb phrases that take two words ("a rat frenzies on YOU").
local INCOMING_TWO_WORD = { ["frenzies on"] = true }

-- "a gnoll pup slashes a decaying skeleton" -> "a gnoll pup", "slashes", "a decaying skeleton":
-- the first third-person melee verb with a name on both sides. A greedy pattern cannot do this:
-- "^(.+) (%a+) (.+)" splits at the LAST word that fits ("a gnoll pup slashes a" / "decaying").
local function split_attack(head)
    local words = {}
    for w in head:gmatch("%S+") do
        words[#words + 1] = w
    end
    for i = 2, #words - 1 do
        local one = words[i]:lower()
        if i < #words - 1 and INCOMING_TWO_WORD[one .. " " .. words[i + 1]:lower()] then
            return table.concat(words, " ", 1, i - 1), one .. " " .. words[i + 1]:lower(),
                table.concat(words, " ", i + 2)
        end
        if INCOMING_VERBS[one] then
            return table.concat(words, " ", 1, i - 1), one, table.concat(words, " ", i + 1)
        end
    end
    return nil
end

M.split_attack = split_attack

-- "on a rat" after "frenzy" is the second word of the verb, not part of the target.
local function strip_frenzy_on(verb, target)
    if verb and verb:lower() == "frenzy" and target then
        local rest = target:match("^on (.+)$")
        if rest then return rest end
    end
    return target
end

local function parse_number(s)
    if not s then return 0 end
    local clean = s:gsub(",", "")
    return tonumber(clean) or 0
end

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Guard against spoofed player speech (says/tells/shouts/auctions/whispers/ooc/quotes/colons).
local function is_spoofed_speech(line)
    if line:find('^"') or line:find("^'") then
        return true
    end
    local lower = line:lower()
    if lower:find(" says,", 1, true)
        or lower:find(" tells ", 1, true)
        or lower:find(" shouts,", 1, true)
        or lower:find(" auctions,", 1, true)
        or lower:find(" whispers,", 1, true)
        or lower:find(" says out of character,", 1, true)
        or lower:find(" told you,", 1, true)
        or lower:find(" -> ", 1, true) then
        return true
    end
    return false
end

-- Reflexive targets: "Soandso has healed himself for 221 points of damage."
local REFLEXIVE = {
    himself = true, herself = true, itself = true,
    themself = true, themselves = true, yourself = true,
}

-- Splits one trailing " (Something)" off a line, unless it is a number (a crit's own amount).
-- Project Triune appends the spell or ability to stock sentences:
--   "You deliver a critical blast! (3190) (Flame Lick)"
--   "Soandso hit a rat for 3190 points of non-melee damage. (Flame Lick)"
-- Stock rampage tags arrive the same way: "... points of damage. (Wild Rampage)".
local function split_suffix(s)
    local body, tag = s:match("^(.-)%s*%(([^()]+)%)$")
    if body and body ~= "" and not tag:match("^[%d,]+$") then
        return body, tag
    end
    return s, nil
end

-- "Soandso`s Animated Corpse (Owner: Soandso)" -> "Soandso`s Animated Corpse", "Soandso"
local function split_owner(name)
    local pet, owner = name:match("^(.-)%s*%(Owner: (.+)%)$")
    if pet and pet ~= "" then
        return pet, owner
    end
    return name, nil
end

-- The clause after "but" ends in the defender's verb (eqstr 12144-12157: "a goblin dodges",
-- "YOU block", "miss", "YOU are INVULNERABLE"). Read that last word, not the whole clause, which
-- holds the defender's name: "but a missionary dodges" is a dodge, not a miss.
local AVOID_WORDS = {
    miss = constants.SUBKINDS.MISS, misses = constants.SUBKINDS.MISS,
    dodge = constants.SUBKINDS.DODGE, dodges = constants.SUBKINDS.DODGE,
    parry = constants.SUBKINDS.PARRY, parries = constants.SUBKINDS.PARRY,
    riposte = constants.SUBKINDS.RIPOSTE, ripostes = constants.SUBKINDS.RIPOSTE,
    block = constants.SUBKINDS.BLOCK, blocks = constants.SUBKINDS.BLOCK,
    invulnerable = constants.SUBKINDS.INVULN,
}

local function parse_avoid_clause(clause)
    local c = clause:lower()
    if c:find("magical skin absorbs the blow$") then -- 12154 / 12155
        return constants.CATEGORIES.ABSORB, constants.SUBKINDS.RUNE
    end
    local sub = AVOID_WORDS[c:match("(%a+)%s*$") or ""]
    if sub then
        return constants.CATEGORIES.AVOID, sub
    end
    return nil, nil
end

-- Environmental and damage-shield damage on you (eqstr 12118-12141), whole lines, lowercased.
-- The client prints no amount for any of them.
local ENV_LINES = {
    ["you were injured by falling."]   = constants.SUBKINDS.FALL,
    ["you are drowning!"]              = constants.SUBKINDS.DROWN,
    ["you are suffocating!"]           = constants.SUBKINDS.SUFFOCATE,
    ["you are burning!"]               = constants.SUBKINDS.BURNING,
    ["you are burned!"]                = constants.SUBKINDS.BURNED,
    ["you are pierced by thorns!"]     = constants.SUBKINDS.THORNS,
    ["you are tormented!"]             = constants.SUBKINDS.TORMENTED,
    ["you are chilled to the bone!"]   = constants.SUBKINDS.CHILLED,
    ["you are freezing!"]              = constants.SUBKINDS.FREEZING,
    ["you were sliced by a saw blade."] = constants.SUBKINDS.TRAP,
    ["you were skewered by a spear."]  = constants.SUBKINDS.TRAP,
    ["you were sliced by a pendulum."] = constants.SUBKINDS.TRAP,
    ["you were slashed by a blade."]   = constants.SUBKINDS.TRAP,
    ["you were crushed."]              = constants.SUBKINDS.TRAP,
    ["you were injured by a trap."]    = constants.SUBKINDS.TRAP,
}

M.split_suffix = split_suffix
M.split_owner = split_owner

function M.new(crit_window_ms)
    return setmetatable({
        _crit_window_ms = crit_window_ms or 100,
        _pending_crits  = {}, -- { actor, amount, domain, is_crippling, ts_ms }
        _recent_hits    = {}, -- { actor, amount, domain, ev, ts_ms }
        _self_lower     = nil, -- the character's name, lower case (set_self_name)
    }, Parser)
end

-- The character's own name. Project Triune prints it where stock EQEmu prints "You"
-- ("Soandso hit a rat for 50 points of non-melee damage."); the parser treats the two alike.
function Parser:set_self_name(name)
    if type(name) == "string" and name ~= "" then
        self._self_lower = name:lower()
    else
        self._self_lower = nil
    end
end

-- True for "You" / "YOU" / "yourself" and for the character's own name.
function Parser:_is_self(name)
    if type(name) ~= "string" then return false end
    local lo = name:lower()
    return lo == "you" or lo == "yourself" or (self._self_lower ~= nil and lo == self._self_lower)
end

-- An actor as the correlator keys it: the character is always "You".
function Parser:_actor(name)
    if self:_is_self(name) then return "You" end
    return name
end

function Parser:reset()
    self._pending_crits = {}
    self._recent_hits = {}
end

-- Drops recent hits older than the crit window, in place (parse_line runs on every chat line).
function Parser:_prune(now_ms)
    local hits = self._recent_hits
    local n = #hits
    if n == 0 then return end
    local w = self._crit_window_ms
    local j = 0
    for i = 1, n do
        local h = hits[i]
        if (now_ms - h.ts_ms) <= w then
            j = j + 1
            hits[j] = h
        end
    end
    for i = j + 1, n do
        hits[i] = nil
    end
end

local NO_CRITS = setmetatable({}, { __newindex = function() error("read-only", 2) end })

-- Does a crit announcement belong to a hit? A heal crit's amount is what the heal could have done;
-- the heal line after it shows what it did, capped by missing hit points ("You perform an
-- exceptional heal! (6380)" then "Soandso has healed himself for 221 points of damage."). So heal
-- crits pair with the caster's heal whatever its amount, and never with damage. Other crits pair
-- with a hit of the same amount.
local function crit_pairs(crit_domain, crit_amount, hit_domain, hit_amount)
    local crit_heal, hit_heal = crit_domain == "heal", hit_domain == "heal"
    if crit_heal or hit_heal then
        return crit_heal and hit_heal
    end
    return crit_amount == hit_amount
end

-- Flushes expired standalone crit announcements (when normal hits were filtered out).
-- Keeps the unexpired ones in place; allocates only the returned list, and only when one expired.
-- Heal crits are dropped instead: their amount is not what was healed (see crit_pairs), and with
-- no heal line after them nothing was healed at all (a lifetap at full health).
-- Returns a shared empty (read-only) list when nothing is pending, so polling allocates nothing.
function Parser:flush_expired_crits(now_ms, out_list)
    if #self._pending_crits == 0 then
        return out_list or NO_CRITS
    end
    local w = self._crit_window_ms
    local pending = self._pending_crits
    local n, kept = #pending, 0
    for i = 1, n do
        local c = pending[i]
        if (now_ms - c.ts_ms) >= w and c.domain == "heal" then
            -- Dropped: see above.
        elseif (now_ms - c.ts_ms) >= w then
            local cat = constants.CATEGORIES.MELEE
            if c.domain == "spell" then
                cat = constants.CATEGORIES.SPELL
            elseif c.domain == "dot" then
                cat = constants.CATEGORIES.DOT
            elseif c.domain == "heal" then
                cat = constants.CATEGORIES.HEAL
            end
            out_list = out_list or {}
            out_list[#out_list + 1] = {
                direction    = c.direction or constants.DIRECTIONS.OUTGOING,
                category     = cat,
                amount       = c.amount,
                is_crit      = true,
                is_crippling = c.is_crippling == true,
                source_name  = c.actor,
                target_name  = c.direction == constants.DIRECTIONS.INCOMING and "You" or "",
                timestamp_ms = c.ts_ms,
            }
        else
            kept = kept + 1
            pending[kept] = c
        end
    end
    for i = kept + 1, n do
        pending[i] = nil
    end
    return out_list or NO_CRITS
end

function Parser:_handle_crit_announcement(actor, amount, domain, is_crippling, now_ms)
    local w = self._crit_window_ms
    -- 1. Check if matching hit already arrived within window -> upgrade in-place, suppress duplicate.
    -- Not for heal crits: the server announces those before the heal, and with amounts that never
    -- match, a heal seen just before would be a guess (often the previous cast's).
    for i = (domain == "heal") and 0 or #self._recent_hits, 1, -1 do
        local h = self._recent_hits[i]
        if (now_ms - h.ts_ms) <= w and h.actor == actor and crit_pairs(domain, amount, h.domain, h.amount) then
            table.remove(self._recent_hits, i)
            -- The hit was already returned (and likely shown): mark it, and tell the caller so it
            -- can show it again as a crit.
            if h.ev then
                h.ev.is_crit = true
                h.ev.is_crippling = is_crippling == true
            end
            if h.on_upgrade then
                h.on_upgrade(h.ev, is_crippling == true)
            end
            return nil
        end
    end

    -- 2. Otherwise buffer crit so an immediately following hit line merges with it.
    self._pending_crits[#self._pending_crits + 1] = {
        actor        = actor,
        amount       = amount,
        domain       = domain,
        is_crippling = is_crippling == true,
        direction    = (actor == "You") and constants.DIRECTIONS.OUTGOING or constants.DIRECTIONS.OTHER,
        ts_ms        = now_ms,
    }
    return nil
end

function Parser:_apply_pending_crit(ev, actor, domain, now_ms, on_upgrade)
    local w = self._crit_window_ms
    for i = 1, #self._pending_crits do
        local c = self._pending_crits[i]
        if (now_ms - c.ts_ms) <= w and c.actor == actor and crit_pairs(c.domain, c.amount, domain, ev.amount) then
            ev.is_crit = true
            ev.is_crippling = c.is_crippling == true
            table.remove(self._pending_crits, i)
            return ev
        end
    end
    self._recent_hits[#self._recent_hits + 1] = {
        actor      = actor,
        amount     = ev.amount,
        domain     = domain,
        ev         = ev,
        on_upgrade = on_upgrade,
        ts_ms      = now_ms,
    }
    return ev
end

-- Parses a single RoF2 / EQEmu chat line, including Project Triune's variants (the character's
-- name for "You", a trailing "(Spell Name)", "(Owner: X)" on pets). Call set_self_name first.
-- Returns normalized event table or nil.
function Parser:parse_line(line, now_ms, on_upgrade)
    if type(line) ~= "string" or line == "" then
        return nil
    end
    now_ms = now_ms or 0
    self:_prune(now_ms)

    local s = trim(line)
    if is_spoofed_speech(s) then
        return nil
    end

    -- Project Triune's trailing "(Spell Name)" (and stock rampage tags) come off first, so the
    -- stock sentence patterns below still end where they expect.
    local suffix
    s, suffix = split_suffix(s)

    -- 1. Crit & Crippling Blow announcements
    do
        local amt = s:match("^You score a critical hit! %(([%d,]+)%)$")
        if amt then
            return self:_handle_crit_announcement("You", parse_number(amt), "melee", false, now_ms)
        end
        local actor, mamt = s:match("^(.+) scores a critical hit! %(([%d,]+)%)$")
        if actor and mamt then
            return self:_handle_crit_announcement(self:_actor(actor), parse_number(mamt), "melee", false, now_ms)
        end
        -- eqstr 1024 DEADLY_STRIKE "%1 scores a Deadly Strike!(%2)": a rogue's thrown crit.
        amt = s:match("^You score a Deadly Strike!%s*%(([%d,]+)%)$")
        if amt then
            return self:_handle_crit_announcement("You", parse_number(amt), "melee", false, now_ms)
        end
        actor, mamt = s:match("^(.+) scores a Deadly Strike!%s*%(([%d,]+)%)$")
        if actor and mamt then
            return self:_handle_crit_announcement(self:_actor(actor), parse_number(mamt), "melee", false, now_ms)
        end
        -- Comes just before "You deliver a critical blast! (N)", which carries the amount and pairs
        -- with the hit; this one has no amount and adds nothing.
        if s:find("^Your arcane mastery triggers a critical blast on .+!$") then
            return nil
        end
        amt = s:match("^You land a Crippling Blow!%s*%(([%d,]+)%)$")
        if amt then
            return self:_handle_crit_announcement("You", parse_number(amt), "melee", true, now_ms)
        end
        actor, mamt = s:match("^(.+) lands a Crippling Blow!%s*%(([%d,]+)%)$")
        if actor and mamt then
            return self:_handle_crit_announcement(self:_actor(actor), parse_number(mamt), "melee", true, now_ms)
        end
        amt = s:match("^You deliver a critical blast! %(([%d,]+)%)$")
        if amt then
            return self:_handle_crit_announcement("You", parse_number(amt), "spell", false, now_ms)
        end
        actor, mamt = s:match("^(.+) delivers a critical blast! %(([%d,]+)%)$")
        if actor and mamt then
            return self:_handle_crit_announcement(self:_actor(actor), parse_number(mamt), "spell", false, now_ms)
        end
        amt = s:match("^You perform an exceptional heal! %(([%d,]+)%)$")
        if amt then
            return self:_handle_crit_announcement("You", parse_number(amt), "heal", false, now_ms)
        end
        actor, mamt = s:match("^(.+) performs an exceptional heal! %(([%d,]+)%)$")
        if actor and mamt then
            return self:_handle_crit_announcement(self:_actor(actor), parse_number(mamt), "heal", false, now_ms)
        end
        amt = s:match("^You deliver a critical DoT! %(([%d,]+)%)$")
        if amt then
            return self:_handle_crit_announcement("You", parse_number(amt), "dot", false, now_ms)
        end
    end

    -- 2. Partial Rune / Absorb
    do
        local amt = s:match("^Your magical skin absorbs ([%d,]+) points? of damage%.$")
        if amt then
            return {
                direction = constants.DIRECTIONS.INCOMING,
                category = constants.CATEGORIES.ABSORB,
                subkind = constants.SUBKINDS.RUNE,
                amount = parse_number(amt),
                target_name = "You",
                timestamp_ms = now_ms,
            }
        end
        -- A named rune: someone else's (dropped at dispatch), or yours where Project Triune prints
        -- your name ("Soandso has shielded himself from 120 points of damage. (Silver Skin)").
        local target, ramt = s:match("^The rune on (.+) absorbs ([%d,]+) points? of damage%.$")
        if not target then
            local who, whom
            who, whom, ramt = s:match("^(.+) has shielded (%a+) from ([%d,]+) points? of damage%.$")
            if who and REFLEXIVE[whom:lower()] then target = who end
        end
        if target and ramt then
            local mine = self:_is_self(target)
            return {
                direction = mine and constants.DIRECTIONS.INCOMING or constants.DIRECTIONS.OTHER,
                category = constants.CATEGORIES.ABSORB,
                subkind = constants.SUBKINDS.RUNE,
                amount = parse_number(ramt),
                target_name = mine and "You" or target,
                spell_name = suffix,
                timestamp_ms = now_ms,
            }
        end
    end

    -- 3. Outgoing & Incoming Melee Misses / Avoidance / Invuln / Full Rune
    do
        local verb, target, how = s:match("^You try to (%a+) (.+), but (.+)!$")
        if verb and OUTGOING_VERBS[verb:lower()] and target and how then
            local cat, sub = parse_avoid_clause(how)
            if cat then
                return {
                    direction = constants.DIRECTIONS.OUTGOING,
                    category = cat,
                    subkind = sub,
                    amount = 0,
                    source_name = "You",
                    target_name = strip_frenzy_on(verb, target),
                    timestamp_ms = now_ms,
                }
            end
        end

        -- A rune that takes a whole spell: "<caster> tries to cast on YOU, but YOUR magical skin
        -- absorbs the spell."
        local caster = s:match("^(.+) tries to cast on YOU, but YOUR magical skin absorbs the spell%.$")
        if caster then
            return {
                direction = constants.DIRECTIONS.INCOMING,
                category = constants.CATEGORIES.ABSORB,
                subkind = constants.SUBKINDS.RUNE,
                amount = 0,
                source_name = caster,
                target_name = "You",
                timestamp_ms = now_ms,
            }
        end

        local attacker, iverb, ihow = s:match("^(.+) tries to (%a+) YOU, but (.+)!$")
        if not attacker then
            attacker, ihow = s:match("^(.+) tries to frenzy on YOU, but (.+)!$")
            iverb = attacker and "frenzy"
        end
        if attacker and iverb and OUTGOING_VERBS[iverb:lower()] and ihow then
            local cat, sub = parse_avoid_clause(ihow)
            if cat then
                return {
                    direction = constants.DIRECTIONS.INCOMING,
                    category = cat,
                    subkind = sub,
                    amount = 0,
                    source_name = attacker,
                    target_name = "You",
                    timestamp_ms = now_ms,
                }
            end
        end
    end

    -- 4. Spell Resists
    do
        local spell = s:match("^Your target resisted the (.+) spell%.$")
        if spell then
            return {
                direction = constants.DIRECTIONS.OUTGOING,
                category = constants.CATEGORIES.RESIST,
                subkind = constants.SUBKINDS.RESIST,
                amount = 0,
                spell_name = spell,
                source_name = "You",
                timestamp_ms = now_ms,
            }
        end
        local target, rspell = s:match("^(.+) resisted your (.+)!$")
        if target and rspell then
            return {
                direction = constants.DIRECTIONS.OUTGOING,
                category = constants.CATEGORIES.RESIST,
                subkind = constants.SUBKINDS.RESIST,
                amount = 0,
                target_name = target,
                spell_name = rspell,
                source_name = "You",
                timestamp_ms = now_ms,
            }
        end
        local ispell = s:match("^You resist the (.+) spell!$")
        if ispell then
            return {
                direction = constants.DIRECTIONS.INCOMING,
                category = constants.CATEGORIES.RESIST,
                subkind = constants.SUBKINDS.RESIST,
                amount = 0,
                spell_name = ispell,
                target_name = "You",
                timestamp_ms = now_ms,
            }
        end
    end

    -- 5. Direct Heals & HoTs
    do
        local target, amt = s:match("^You have healed (.+) for ([%d,]+) points? of damage%.$")
        if target and amt then
            local ev = {
                direction = constants.DIRECTIONS.OUTGOING,
                category = constants.CATEGORIES.HEAL,
                amount = parse_number(amt),
                source_name = "You",
                target_name = target,
                spell_name = suffix,
                timestamp_ms = now_ms,
            }
            return self:_apply_pending_crit(ev, "You", "heal", now_ms, on_upgrade)
        end

        local caster, hamt = s:match("^(.+) has healed you for ([%d,]+) points? of damage%.$")
        if caster and hamt then
            local ev = {
                direction = constants.DIRECTIONS.INCOMING,
                category = constants.CATEGORIES.HEAL,
                amount = parse_number(hamt),
                source_name = caster,
                target_name = "You",
                spell_name = suffix,
                timestamp_ms = now_ms,
            }
            return self:_apply_pending_crit(ev, caster, "heal", now_ms, on_upgrade)
        end

        amt = s:match("^You have been healed for ([%d,]+) points? of damage%.$")
        if amt then
            local ev = {
                direction = constants.DIRECTIONS.INCOMING,
                category = constants.CATEGORIES.HEAL,
                amount = parse_number(amt),
                target_name = "You",
                spell_name = suffix,
                timestamp_ms = now_ms,
            }
            -- Your own heal on yourself: another caster's would name them ("X has healed you").
            return self:_apply_pending_crit(ev, "You", "heal", now_ms, on_upgrade)
        end

        local hot_amt, hot_spell = s:match("^You have been healed over time for ([%d,]+) points? of damage by (.+)%.$")
        if hot_amt and hot_spell then
            return {
                direction = constants.DIRECTIONS.INCOMING,
                category = constants.CATEGORIES.HOT,
                amount = parse_number(hot_amt),
                spell_name = hot_spell,
                target_name = "You",
                timestamp_ms = now_ms,
            }
        end

        local ht_target, ht_amt, ht_spell = s:match("^You have healed (.+) over time for ([%d,]+) points? of damage with (.+)%.$")
        if ht_target and ht_amt then
            return {
                direction = constants.DIRECTIONS.OUTGOING,
                category = constants.CATEGORIES.HOT,
                amount = parse_number(ht_amt),
                source_name = "You",
                target_name = ht_target,
                spell_name = ht_spell,
                timestamp_ms = now_ms,
            }
        end

        local ht_caster, htc_amt, htc_spell = s:match("^(.+) has healed you over time for ([%d,]+) points? of damage with (.+)%.$")
        if ht_caster and htc_amt then
            return {
                direction = constants.DIRECTIONS.INCOMING,
                category = constants.CATEGORIES.HOT,
                amount = parse_number(htc_amt),
                source_name = ht_caster,
                target_name = "You",
                spell_name = htc_spell,
                timestamp_ms = now_ms,
            }
        end

        -- Heals that name the character instead of saying "You" (Project Triune), lifetaps among them:
        --   "Soandso has healed himself for 221 points of damage. (Lifetap)"
        --   "Soandso has healed Tank for 900 points of damage. (Light Healing)"
        --   "Cleric has healed Soandso for 900 points of damage."
        local g_caster, g_target, g_amt = s:match("^(.+) has healed (.+) for ([%d,]+) points? of damage%.$")
        if g_caster and g_target and g_amt then
            local caster_self = self:_is_self(g_caster)
            local target_self = self:_is_self(g_target)
                or (caster_self and REFLEXIVE[g_target:lower()] == true)
            if target_self then
                local src = caster_self and "You" or g_caster
                local ev = {
                    direction = constants.DIRECTIONS.INCOMING,
                    category = constants.CATEGORIES.HEAL,
                    amount = parse_number(g_amt),
                    source_name = src,
                    target_name = "You",
                    spell_name = suffix,
                    timestamp_ms = now_ms,
                }
                return self:_apply_pending_crit(ev, src, "heal", now_ms, on_upgrade)
            elseif caster_self then
                local ev = {
                    direction = constants.DIRECTIONS.OUTGOING,
                    category = constants.CATEGORIES.HEAL,
                    amount = parse_number(g_amt),
                    source_name = "You",
                    target_name = g_target,
                    spell_name = suffix,
                    timestamp_ms = now_ms,
                }
                return self:_apply_pending_crit(ev, "You", "heal", now_ms, on_upgrade)
            end
            return nil -- Someone else's heal on someone else.
        end
    end

    -- 6. DoT Ticks
    do
        local target, amt, spell = s:match("^(.+) has taken ([%d,]+) damage from your (.+)%.$")
        if target and amt then
            local ev = {
                direction = constants.DIRECTIONS.OUTGOING,
                category = constants.CATEGORIES.DOT,
                amount = parse_number(amt),
                source_name = "You",
                target_name = target,
                spell_name = spell,
                timestamp_ms = now_ms,
            }
            return self:_apply_pending_crit(ev, "You", "dot", now_ms, on_upgrade)
        end

        -- A DoT on you. eqstr 12954 YOU_TAKE_DOT "You have taken %1 damage from %2 by %3": the
        -- caster, then the spell, and no final period (the server's own format; accepted with one
        -- too). 12956 "You have taken %1 damage from %2" has no caster.
        local iamt, ifrom = s:match("^You have taken ([%d,]+) damage from (.+)$")
        if iamt then
            ifrom = ifrom:gsub("%.$", "")
            local icaster, ispell = ifrom:match("^(.+) by (.+)$")
            return {
                direction = constants.DIRECTIONS.INCOMING,
                category = constants.CATEGORIES.DOT,
                amount = parse_number(iamt),
                source_name = icaster,
                target_name = "You",
                spell_name = ispell or ifrom,
                timestamp_ms = now_ms,
            }
        end

        -- Spell damage on you, after the spell's own message when it has one: eqstr 12203
        -- "%1  You have taken %2 points of damage." ("You stagger in pain as every bone in your
        -- body pulses.  You have taken 1234 points of damage.").
        local iamt2 = s:match("^You have taken ([%d,]+) points? of damage%.$")
            or s:match("^.-[%.!]%s+You have taken ([%d,]+) points? of damage%.$")
        if iamt2 then
            return {
                direction = constants.DIRECTIONS.INCOMING,
                category = constants.CATEGORIES.SPELL,
                amount = parse_number(iamt2),
                target_name = "You",
                timestamp_ms = now_ms,
            }
        end

        -- Anyone's DoT on anyone. eqstr 13327 OTHER_HIT_DOT "%1 has taken %2 damage from %3 by %4.":
        -- target, amount, caster, spell. Project Triune prints your own DoTs this way, with your
        -- name where stock EQEmu says "from your <spell>"; pets can carry "(Owner: <name>)".
        local dtarget, damt, dcaster, dspell = s:match("^(.+) has taken ([%d,]+) damage from (.+) by (.+)%.$")
        if dtarget and damt then
            local pet_name, owner = split_owner(dcaster)
            local dir, src = constants.DIRECTIONS.OTHER, pet_name
            if self:_is_self(dtarget) then
                dir, dtarget = constants.DIRECTIONS.INCOMING, "You"
            elseif self:_is_self(pet_name) then
                dir, src = constants.DIRECTIONS.OUTGOING, "You"
            elseif owner and self:_is_self(owner) then
                dir = constants.DIRECTIONS.PET
            end
            local ev = {
                direction = dir,
                category = constants.CATEGORIES.DOT,
                amount = parse_number(damt),
                source_name = src,
                owner_name = owner,
                target_name = dtarget,
                spell_name = dspell,
                timestamp_ms = now_ms,
            }
            if dir == constants.DIRECTIONS.OUTGOING then
                return self:_apply_pending_crit(ev, "You", "dot", now_ms, on_upgrade)
            end
            return ev
        end
    end

    -- 7. Direct Spell Damage & Non-Melee
    do
        -- The spell's "(Name)" was already split off into `suffix`. The caster can be the character's
        -- own name (Project Triune) and can carry a pet's owner: "Pet (Owner: Soandso) hit ...".
        local caster, target, amt = s:match("^(.+) hit (.+) for ([%d,]+) points? of non%-melee damage%.$")
        if caster and target and amt then
            local pet_name, owner = split_owner(caster)
            local dir = constants.DIRECTIONS.OTHER
            local src = pet_name
            if self:_is_self(target) then
                -- Damage on you (a spell of your own that hits you counts as damage taken).
                dir = constants.DIRECTIONS.INCOMING
                src = self:_actor(pet_name)
                target = "You"
            elseif self:_is_self(pet_name) then
                dir = constants.DIRECTIONS.OUTGOING
                src = "You"
            elseif owner and self:_is_self(owner) then
                dir = constants.DIRECTIONS.PET
            end
            local ev = {
                direction = dir,
                category = constants.CATEGORIES.SPELL,
                amount = parse_number(amt),
                source_name = src,
                target_name = target,
                owner_name = owner,
                spell_name = suffix,
                timestamp_ms = now_ms,
            }
            return self:_apply_pending_crit(ev, src, "spell", now_ms, on_upgrade)
        end

        local i_amt = s:match("^You were hit by non%-melee for ([%d,]+) points? of damage%.$")
        if i_amt then
            return {
                direction = constants.DIRECTIONS.INCOMING,
                category = constants.CATEGORIES.SPELL,
                subkind = constants.SUBKINDS.DAMAGE_SHIELD,
                amount = parse_number(i_amt),
                target_name = "You",
                timestamp_ms = now_ms,
            }
        end

        local nm_target, nm_amt = s:match("^(.+) was hit by non%-melee for ([%d,]+) points? of damage%.$")
        if nm_target and nm_amt then
            return {
                direction = constants.DIRECTIONS.OUTGOING,
                category = constants.CATEGORIES.SPELL,
                subkind = constants.SUBKINDS.DAMAGE_SHIELD,
                amount = parse_number(nm_amt),
                target_name = nm_target,
                timestamp_ms = now_ms,
            }
        end
    end

    -- 8. Outgoing Melee Hits (with optional Rampage/Wild Rampage tag, split off into `suffix`)
    do
        local ramp_tag = (suffix == "Rampage" or suffix == "Wild Rampage") and suffix or nil
        local verb, target, amt = s:match("^You (%a+) (.+) for ([%d,]+) points? of damage%.$")
        if verb and OUTGOING_VERBS[verb:lower()] and target and amt then
            local subkind = nil
            if ramp_tag == "Rampage" then subkind = constants.SUBKINDS.RAMPAGE
            elseif ramp_tag == "Wild Rampage" then subkind = constants.SUBKINDS.WILD_RAMPAGE end
            local ev = {
                direction = constants.DIRECTIONS.OUTGOING,
                category = constants.CATEGORIES.MELEE,
                subkind = subkind,
                amount = parse_number(amt),
                source_name = "You",
                target_name = strip_frenzy_on(verb, target),
                timestamp_ms = now_ms,
            }
            return self:_apply_pending_crit(ev, "You", "melee", now_ms, on_upgrade)
        end
    end

    -- 9. Incoming Melee Hits
    do
        local attacker, verb, amt = s:match("^(.+) (%a+) YOU for ([%d,]+) points? of damage%.$")
        if verb == "on" and attacker then
            -- "a rat frenzies on YOU": the verb is two words.
            local a2 = attacker:match("^(.+) frenzies$")
            if a2 then attacker, verb = a2, "frenzies" end
        end
        if attacker and verb and INCOMING_VERBS[verb:lower()] and amt then
            local ev = {
                direction = constants.DIRECTIONS.INCOMING,
                category = constants.CATEGORIES.MELEE,
                amount = parse_number(amt),
                source_name = attacker,
                target_name = "You",
                timestamp_ms = now_ms,
            }
            return self:_apply_pending_crit(ev, attacker, "melee", now_ms, on_upgrade)
        end
    end

    -- 10. Pet / Other Melee Hits ("Soandso`s Animated Corpse slashes a decaying skeleton for 50 ...")
    do
        local head, amt = s:match("^(.+) for ([%d,]+) points? of damage%.$")
        local attacker, verb, target
        if head then
            attacker, verb, target = split_attack(head)
        end
        if attacker and verb and target and amt then
            local pet_name, owner = split_owner(attacker)
            local dir = constants.DIRECTIONS.OTHER
            local src = pet_name
            if self:_is_self(target) then
                dir = constants.DIRECTIONS.INCOMING
                target = "You"
            elseif self:_is_self(pet_name) then
                dir = constants.DIRECTIONS.OUTGOING
                src = "You"
            elseif owner and self:_is_self(owner) then
                dir = constants.DIRECTIONS.PET
            end
            local ev = {
                direction = dir,
                category = constants.CATEGORIES.MELEE,
                amount = parse_number(amt),
                source_name = src,
                target_name = target,
                owner_name = owner,
                timestamp_ms = now_ms,
            }
            return self:_apply_pending_crit(ev, src, "melee", now_ms, on_upgrade)
        end
    end

    -- 11. Environmental and damage-shield damage on you (no amount: shown as a word)
    do
        local sub = ENV_LINES[s:lower()]
        if sub then
            return {
                direction = constants.DIRECTIONS.INCOMING,
                category = constants.CATEGORIES.ENV,
                subkind = sub,
                amount = 0,
                target_name = "You",
                timestamp_ms = now_ms,
            }
        end
    end

    return nil
end

return M
