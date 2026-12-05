-- Pure-Lua entity-ID resolver for disambiguating display names (duplicate mobs, pets, AoE).
--
-- Chat names a spawn the way the client shows it ("a gantru moktor"), while the spawn list holds the
-- raw name ("a_gantru_moktor01"). normalize_name brings both to one key; squash is the fallback for
-- server lines whose names lost their spaces ("awitheredcaretaker").

local constants = require("core.constants")

local M = {}

local Resolver = {}
Resolver.__index = Resolver

-- "a_gantru_moktor01" / "A gantru moktor" -> "a gantru moktor"
local function normalize_name(name)
    if type(name) ~= "string" then return "" end
    local s = name:gsub("_", " "):gsub("%d+%s*$", ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return s:lower()
end

-- Letters and backticks only, lower case: the key a name and its space-less form meet at.
local function squash(name)
    if type(name) ~= "string" then return "" end
    return (name:lower():gsub("%d+$", ""):gsub("[^%a`]", ""))
end

M.normalize_name = normalize_name
M.squash = squash

-- Builds the lookup tables for one snapshot of the spawn list (rebuild when the list is re-read).
--   by_id[id] = spawn; by_norm[name] = { spawn, ... }; by_squash[key] = { spawn, ... }
function M.build_index(spawns)
    local idx = { by_id = {}, by_norm = {}, by_squash = {} }
    for _, sp in pairs(spawns or {}) do
        if type(sp) == "table" and sp.id and sp.id ~= 0 then
            idx.by_id[sp.id] = sp
            local n = normalize_name(sp.name)
            if n ~= "" then
                local list = idx.by_norm[n]
                if not list then list = {}; idx.by_norm[n] = list end
                list[#list + 1] = sp
                local q = squash(sp.name)
                local qlist = idx.by_squash[q]
                if not qlist then qlist = {}; idx.by_squash[q] = qlist end
                qlist[#qlist + 1] = sp
            end
        end
    end
    return idx
end

function M.new()
    return setmetatable({
        _recent_combatants = {}, -- [spawn_id] = last_seen_ms
        _aoe_cursor        = {}, -- [norm_name] = { last_ms, idx }
    }, Resolver)
end

function Resolver:reset()
    self._recent_combatants = {}
    self._aoe_cursor = {}
end

function Resolver:mark_combatant(spawn_id, now_ms)
    if spawn_id and spawn_id ~= 0 then
        self._recent_combatants[spawn_id] = now_ms or 0
    end
end

-- The spawns a chat name can mean: by normalized name, else by its squashed form.
local function lookup(idx, name)
    local n = normalize_name(name)
    if n == "" then return nil, n end
    local list = idx.by_norm[n]
    if not list or #list == 0 then
        list = idx.by_squash[squash(name)]
    end
    return list, n
end

-- True when some spawn in `idx` can be meant by `name` (a miss may mean a spawn newer than the index).
function M.knows_name(idx, name)
    local list = lookup(idx, name)
    return list ~= nil and #list > 0
end

-- Checks if `attacker_name` belongs to the player: the focused pet, a pet whose spawn names the
-- player as owner, or a swarm pet named for the player ("Soandso`s Animated Corpse", "Soandso`s
-- warder"). Stock EQEmu spawns swarm pets with no owner in their record, so the name is all there is.
-- `index` is optional (built from `spawns` when absent).
function Resolver:is_player_pet(attacker_name, player, spawns, index)
    if not player or type(attacker_name) ~= "string" or attacker_name == "" then
        return false, 0
    end
    local idx = index or M.build_index(spawns)
    local self_id = player.spawn_id or 0
    local pet_id = player.pet_id or 0
    local list, norm = lookup(idx, attacker_name)

    for _, sp in ipairs(list or {}) do
        if (pet_id ~= 0 and sp.id == pet_id) or (self_id ~= 0 and sp.owner == self_id) then
            return true, sp.id
        end
    end

    local me = normalize_name(player.name)
    if me ~= "" then
        local p1, p2 = me .. "`s ", me .. "'s "
        if norm:sub(1, #p1) == p1 or norm:sub(1, #p2) == p2 then
            local sp = list and list[1]
            return true, sp and sp.id or 0
        end
    end
    return false, 0
end

local function dist_sq(a, b)
    if not a or not b or not a.x or not b.x then return nil end
    local dx = (a.x or 0) - (b.x or 0)
    local dy = (a.y or 0) - (b.y or 0)
    local dz = (a.z or 0) - (b.z or 0)
    return dx * dx + dy * dy + dz * dz
end

-- Resolves a display name to the best matching spawn_id using priority scoring & AoE spread.
-- ctx: player, spawns or index, xtargets (set of ids), visible (set of ids), now_ms.
function Resolver:resolve_target(target_name, ev, ctx)
    local player = ctx.player
    local self_id = (player and player.spawn_id) or 0
    local idx = ctx.index or M.build_index(ctx.spawns)
    local list, norm = lookup(idx, target_name)

    if norm == "" then
        if ev.direction == constants.DIRECTIONS.OUTGOING and player and player.target_id and player.target_id ~= 0 then
            return player.target_id
        end
        return 0
    end

    if norm == "you" or norm == "yourself" then
        return self_id
    end

    if not list or #list == 0 then
        return 0
    end

    local now_ms = ev.timestamp_ms or ctx.now_ms or 0
    local target_id = (player and player.target_id) or 0
    local xtargets = ctx.xtargets or {}
    local visible = ctx.visible or {}
    -- The player's position: hailstone.player() may not carry one; the player's own spawn does.
    local me_pos = (player and player.x and player) or idx.by_id[self_id]
    local candidates = {}

    for _, sp in ipairs(list) do
        if not sp.corpse then
            local score = 0
            if sp.id == target_id then
                score = score + 100
            end
            if xtargets[sp.id] then
                score = score + 50
            end
            local recent_ts = self._recent_combatants[sp.id]
            if recent_ts and (now_ms - recent_ts) <= 8000 then
                score = score + 40
            end
            if visible[sp.id] then
                score = score + 20
            end
            local d2 = dist_sq(me_pos, sp)
            if d2 then
                if ev.category == constants.CATEGORIES.MELEE and d2 <= (35 * 35) then
                    score = score + 30
                end
                score = score - math.min(19, math.sqrt(d2) * 0.05)
            end
            candidates[#candidates + 1] = { id = sp.id, score = score }
        end
    end

    if #candidates == 0 then
        return 0
    end

    table.sort(candidates, function(a, b)
        if a.score ~= b.score then
            return a.score > b.score
        end
        return a.id < b.id
    end)

    -- AoE burst spread: if identical target name repeats within 50ms for spell/dot, round-robin.
    local chosen = candidates[1].id
    if #candidates > 1 and (ev.category == constants.CATEGORIES.SPELL or ev.category == constants.CATEGORIES.DOT) then
        local cur = self._aoe_cursor[norm]
        if cur and (now_ms - cur.last_ms) <= 50 then
            cur.idx = (cur.idx % #candidates) + 1
            cur.last_ms = now_ms
            chosen = candidates[cur.idx].id
        else
            self._aoe_cursor[norm] = { last_ms = now_ms, idx = 1 }
        end
    end

    self:mark_combatant(chosen, now_ms)
    return chosen
end

return M
