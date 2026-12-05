-- Combat event adapter:
--   1. Auto-detects upstream `hailstone.on_combat` if available.
--   2. Otherwise registers ONE catch-all `mq.event` and lets core/parser.lua classify each chat line.
--   3. Feeds normalized events through parser -> entity_resolver -> emit_fn.
--
-- Why one catch-all: Hailstone's `mq.event` matches the way MacroQuest's does, so every registered
-- pattern that matches a line fires. Overlapping masks ("#*# for #*# of damage." is a superset of
-- "You #*# for #*# of damage.") made one melee line pop twice and a self-heal three times.

local constants       = require("core.constants")
local parser_mod      = require("core.parser")
local resolver_mod    = require("core.entity_resolver")

local M = {}

local EventsAdapter = {}
EventsAdapter.__index = EventsAdapter

M.EVENT_NAME = "fct_chat"
M.EVENT_MASK = "#*#"

-- FCT's own chat output (debug lines) comes back through the catch-all; skip it cheaply.
local OWN_PREFIX = "[FCT] "

-- The spawn list is read at most this often (a whole zone of tables), as dpsmeter does ...
M.WORLD_REFRESH_MS = 1000
-- ... or sooner when a line names a spawn the index has not seen yet (a mob or pet that just spawned).
M.WORLD_MISS_REFRESH_MS = 250

local MAX_XTARGET_SLOTS = 30

-- HP watch: which of several mobs with one name a hit landed on. The server sends the HP (as a
-- whole percent, when it changes) of every mob on the extended target list and of your target,
-- and it arrives with the hit's chat line. So each poll looks at those mobs, and the one whose HP
-- just fell is the one hit. Only mobs that share their name with another are watched, and only
-- while combat lines keep coming: after this long without one the watch stops.
M.HP_WATCH_IDLE_MS = 5000

-- upgrade_fn(ev), optional: called when a crit line arrives after the hit it belongs to, with the
-- hit's event (already passed to emit_fn) now marked is_crit.
function M.new(runtime, anchors, emit_fn, get_cfg_fn, upgrade_fn)
    local self = setmetatable({
        _rt       = runtime,
        _anchors  = anchors,
        _emit     = emit_fn,
        _get_cfg  = get_cfg_fn,
        _upgrade  = upgrade_fn,
        _parser   = parser_mod.new(100),
        _resolver = resolver_mod.new(),
        _mode     = "mq_event",
        _names    = {},
        _player   = nil, -- read once per poll
        _world    = nil, -- { at_ms, index, xtargets, watch, watching }
        _hp_prev  = {},  -- [spawn_id] = HP percent at the last poll, for the watched mobs
        _hp_dropped = {}, -- [spawn_id] = true: HP fell since the last poll
    }, EventsAdapter)
    -- Built once, not per line: the parser keeps it with each recent hit.
    self._on_upgrade = function(ev) self:_upgrade_event(ev) end

    self:_init()
    return self
end

-- The spawn index and extended-target set, re-read at most every WORLD_REFRESH_MS (or when forced).
function EventsAdapter:_get_world(now_ms, force)
    local w = self._world
    if w and not force and (now_ms - w.at_ms) < M.WORLD_REFRESH_MS then
        return w
    end
    local p = self._player or self._rt.get_player()
    local xtargets = {}
    local slots = math.min(MAX_XTARGET_SLOTS, tonumber(p and p.xtarget_slots) or 20)
    for i = 1, slots do
        local xt = self._rt.get_xtarget(i)
        local id = xt and (xt.spawn_id or xt.id) -- hailstone.xtarget gives spawn_id
        if id and id ~= 0 then
            xtargets[id] = true
        end
    end
    w = {
        at_ms    = now_ms,
        index    = resolver_mod.build_index(self._rt.get_spawns()),
        xtargets = xtargets,
    }
    self:_pick_watch(w, p)
    self._world = w
    return w
end

-- The mobs whose HP to watch: on the extended target list or targeted (the server sends only
-- their HP), alive, and sharing their name with another live mob (else there is nothing to tell).
function EventsAdapter:_pick_watch(w, player)
    local watch, watching = {}, {}
    local function consider(id)
        local sp = w.index.by_id[id]
        if not sp or sp.corpse or watching[id] then return end
        local alive = 0
        for _, other in ipairs(w.index.by_norm[resolver_mod.normalize_name(sp.name)] or {}) do
            if not other.corpse then alive = alive + 1 end
        end
        if alive > 1 then
            watch[#watch + 1] = id
            watching[id] = true
        end
    end
    for id in pairs(w.xtargets) do consider(id) end
    local target = tonumber(player and player.target_id) or 0
    if target ~= 0 then consider(target) end
    w.watch, w.watching = watch, watching

    -- A mob no longer watched loses its last HP: if it comes back, an old value would look like a drop.
    for id in pairs(self._hp_prev) do
        if not watching[id] then self._hp_prev[id] = nil end
    end
end

-- Compares each watched mob's HP with the last poll's and marks the ones that fell. Runs at the
-- start of a poll, before its chat lines: the HP for a hit arrives with the hit's line.
function EventsAdapter:_watch_hp(now_ms)
    local dropped, prev = self._hp_dropped, self._hp_prev
    for id in pairs(dropped) do dropped[id] = nil end

    local w = self._world
    if not w or not w.watch or #w.watch == 0 or not self._rt.get_spawn
        or (now_ms - w.at_ms) > M.HP_WATCH_IDLE_MS then
        for id in pairs(prev) do prev[id] = nil end
        return
    end
    for i = 1, #w.watch do
        local id = w.watch[i]
        local sp = self._rt.get_spawn(id)
        local hp = sp and not sp.corpse and tonumber(sp.hp_percent)
        if hp then
            local before = prev[id]
            if before and hp < before then
                dropped[id] = true
            end
            prev[id] = hp
        else
            prev[id] = nil
        end
    end
end

-- The world, re-read early when `name` is not in it and the index is older than WORLD_MISS_REFRESH_MS.
function EventsAdapter:_world_knowing(name, now_ms)
    local w = self:_get_world(now_ms)
    local n = resolver_mod.normalize_name(name)
    if n ~= "" and n ~= "you" and n ~= "yourself"
        and not resolver_mod.knows_name(w.index, name)
        and (now_ms - w.at_ms) >= M.WORLD_MISS_REFRESH_MS then
        w = self:_get_world(now_ms, true)
    end
    return w
end

function EventsAdapter:_dispatch_event(ev)
    if not ev then return end
    local now_ms = ev.timestamp_ms or self._rt.get_time_ms()
    local player = self._player or self._rt.get_player()

    -- Third-party lines first: only the player's pets get past here, before any target lookup.
    -- A line with no source ("The rune on Otherguy absorbs ...") is never the player's.
    if ev.direction == constants.DIRECTIONS.OTHER then
        if not ev.source_name or ev.source_name == "" then
            return
        end
        local w = self:_world_knowing(ev.source_name, now_ms)
        local is_pet, pet_id = self._resolver:is_player_pet(ev.source_name, player, nil, w.index)
        if is_pet then
            ev.direction = constants.DIRECTIONS.PET
            ev.source_id = pet_id
        else
            return -- Ignore unrelated third-party combat.
        end
    end

    if not ev.target_id or ev.target_id == 0 then
        local w = self:_world_knowing(ev.target_name, now_ms)
        ev.target_id = self._resolver:resolve_target(ev.target_name, ev, {
            player     = player,
            index      = w.index,
            xtargets   = w.xtargets,
            visible    = self._anchors:get_visible_candidates(),
            now_ms     = now_ms,
            hp_dropped = self._hp_dropped,
        })
    end

    local cfg = self._get_cfg and self._get_cfg()
    if cfg and cfg.debug then
        self._rt.log(string.format("Parsed %s/%s amt=%d crit=%s target=%s(%d)",
            tostring(ev.direction), tostring(ev.category), ev.amount or 0,
            tostring(ev.is_crit == true), tostring(ev.target_name), ev.target_id or 0))
    end

    ev._fct_emitted = true -- an upgrade may show it again
    self._emit(ev)
end

-- A crit line after its hit. Only hits that got past dispatch (yours, your pets') are shown again.
function EventsAdapter:_upgrade_event(ev)
    if ev and ev._fct_emitted and self._upgrade then
        self._upgrade(ev)
    end
end

function EventsAdapter:_on_chat_line(line)
    if type(line) ~= "string" or line:sub(1, #OWN_PREFIX) == OWN_PREFIX then
        return
    end
    local now_ms = self._rt.get_time_ms()
    local ev = self._parser:parse_line(line, now_ms, self._on_upgrade)
    if ev then
        self:_dispatch_event(ev)
    end
end

function EventsAdapter:_init()
    local hs = self._rt.hs
    if hs and type(hs.on_combat) == "function" then
        local ok = pcall(hs.on_combat, function(raw)
            if type(raw) ~= "table" then return end
            self:_dispatch_event({
                direction    = raw.direction or constants.DIRECTIONS.OUTGOING,
                category     = raw.category or raw.kind or constants.CATEGORIES.MELEE,
                subkind      = raw.subkind,
                amount       = raw.amount or 0,
                is_crit      = raw.is_crit == true,
                is_crippling = raw.is_crippling == true,
                source_id    = raw.source_id or 0,
                target_id    = raw.target_id or 0,
                source_name  = raw.source_name or "",
                target_name  = raw.target_name or "",
                spell_name   = raw.spell_name,
                timestamp_ms = self._rt.get_time_ms(),
            })
        end)
        if ok then
            self._mode = "on_combat"
            return
        end
    end

    if self._rt.mq and self._rt.mq.event then
        local ok, err = pcall(self._rt.mq.event, M.EVENT_NAME, M.EVENT_MASK, function(line)
            self:_on_chat_line(line)
        end)
        if ok then
            self._names[#self._names + 1] = M.EVENT_NAME
        else
            self._rt.log("Could not listen to chat (" .. tostring(err) .. "); combat text from chat is off.")
        end
    end
end

-- Tells the parser the character's name: Project Triune prints it instead of "You"
-- ("Soandso hit a rat for 50 points of non-melee damage. (Flame Lick)").
function EventsAdapter:set_self_name(name)
    self._parser:set_self_name(name)
end

-- `player` is optional (the main loop already read it this tick).
function EventsAdapter:poll(player)
    local p = player or self._rt.get_player()
    self._player = p
    if p and p.name then
        self._parser:set_self_name(p.name)
    end
    local now_ms = self._rt.get_time_ms()
    self:_watch_hp(now_ms)
    if self._mode == "mq_event" and self._rt.mq and self._rt.mq.doevents then
        pcall(self._rt.mq.doevents)
    end
    local expired = self._parser:flush_expired_crits(now_ms)
    for i = 1, #expired do
        self:_dispatch_event(expired[i])
    end
end

function EventsAdapter:reset()
    self._parser:reset()
    self._resolver:reset()
    self._world = nil -- a new zone: its spawns mean nothing here
    for id in pairs(self._hp_prev) do self._hp_prev[id] = nil end
    for id in pairs(self._hp_dropped) do self._hp_dropped[id] = nil end
end

function EventsAdapter:shutdown()
    if self._rt.mq and self._rt.mq.unevent then
        for _, name in ipairs(self._names) do
            pcall(self._rt.mq.unevent, name)
        end
    end
    self._names = {}
end

function EventsAdapter:run_parser_smoke()
    local samples = {
        "You slash a decaying skeleton for 1,245 points of damage.",
        "You score a critical hit! (2,500)",
        "You crush a decaying skeleton for 2,500 points of damage.",
        "a decaying skeleton hits YOU for 312 points of damage.",
        "a decaying skeleton tries to hit YOU, but YOU dodge!",
        "You have healed yourself for 1,450 points of damage.",
        "a decaying skeleton has taken 420 damage from your Flame Lick.",
    }
    local count = 0
    local now_ms = self._rt.get_time_ms()
    for i, line in ipairs(samples) do
        local ev = self._parser:parse_line(line, now_ms + i)
        if ev then
            count = count + 1
            self:_dispatch_event(ev)
        end
    end
    self._rt.log(string.format("Parser smoke test emitted %d events from %d sample lines.", count, #samples))
end

return M
