-- Synthetic combat & raid-stress generator for `/fct test`.

local constants = require("core.constants")

local M = {}

local Harness = {}
Harness.__index = Harness

function M.new(runtime, spawn_fn)
    return setmetatable({
        _rt          = runtime,
        _spawn       = spawn_fn,
        _raid_active = false,
        _raid_until  = 0,
        _next_tick   = 0,
        _step        = 0,
    }, Harness)
end

function Harness:is_raid_running()
    return self._raid_active
end

function Harness:stop()
    self._raid_active = false
end

function Harness:trigger(subcmd)
    local arg = (subcmd or ""):lower()
    if arg == "stop" then
        self:stop()
        self._rt.log("Synthetic raid test stopped.")
        return
    end

    local p = self._rt.get_player()
    local self_id = (p and p.spawn_id) or 0
    local target_id = (p and p.target_id) or 0
    local target_name = "Training Dummy"
    if target_id ~= 0 then
        local sp = self._rt.get_spawn(target_id)
        if sp and sp.name then
            target_name = sp.name
        end
    end
    local now_ms = self._rt.get_time_ms()

    if arg == "crit" then
        self._spawn({
            direction   = constants.DIRECTIONS.OUTGOING,
            category    = constants.CATEGORIES.MELEE,
            amount      = 1482,
            is_crit     = true,
            source_id   = self_id,
            target_id   = target_id,
            target_name = target_name,
            timestamp_ms = now_ms,
        })
        self._spawn({
            direction   = constants.DIRECTIONS.OUTGOING,
            category    = constants.CATEGORIES.SPELL,
            amount      = 3290,
            is_crit     = true,
            source_id   = self_id,
            target_id   = target_id,
            target_name = target_name,
            spell_name  = "Strike of Solusek",
            timestamp_ms = now_ms,
        })
    elseif arg == "heal" then
        self._spawn({
            direction   = constants.DIRECTIONS.INCOMING,
            category    = constants.CATEGORIES.HEAL,
            amount      = 1640,
            is_crit     = false,
            source_id   = 0,
            target_id   = self_id,
            target_name = "You",
            timestamp_ms = now_ms,
        })
        self._spawn({
            direction   = constants.DIRECTIONS.INCOMING,
            category    = constants.CATEGORIES.HOT,
            amount      = 425,
            is_crit     = false,
            source_id   = 0,
            target_id   = self_id,
            target_name = "You",
            spell_name  = "Elixir of Renewal",
            timestamp_ms = now_ms,
        })
    elseif arg == "incoming" then
        self._spawn({
            direction   = constants.DIRECTIONS.INCOMING,
            category    = constants.CATEGORIES.MELEE,
            amount      = 512,
            is_crit     = false,
            source_id   = target_id,
            target_id   = self_id,
            source_name = target_name,
            target_name = "You",
            timestamp_ms = now_ms,
        })
        self._spawn({
            direction   = constants.DIRECTIONS.INCOMING,
            category    = constants.CATEGORIES.AVOID,
            amount      = 0,
            subkind     = constants.SUBKINDS.DODGE,
            source_id   = target_id,
            target_id   = self_id,
            target_name = "You",
            timestamp_ms = now_ms,
        })
    elseif arg == "raid" then
        self._raid_active = true
        self._raid_until = now_ms + 8000
        self._next_tick = now_ms
        self._step = 0
        self._rt.log("Started 8s synthetic raid burst test (use '/fct test stop' to cancel).")
    else
        -- Default burst: showcase outgoing hit, crit, spell, incoming hit, dodge, and heal.
        self._spawn({
            direction = constants.DIRECTIONS.OUTGOING, category = constants.CATEGORIES.MELEE,
            amount = 428, is_crit = false, source_id = self_id, target_id = target_id,
            target_name = target_name, timestamp_ms = now_ms,
        })
        self._spawn({
            direction = constants.DIRECTIONS.OUTGOING, category = constants.CATEGORIES.MELEE,
            amount = 1350, is_crit = true, source_id = self_id, target_id = target_id,
            target_name = target_name, timestamp_ms = now_ms,
        })
        self._spawn({
            direction = constants.DIRECTIONS.OUTGOING, category = constants.CATEGORIES.SPELL,
            amount = 2140, is_crit = false, source_id = self_id, target_id = target_id,
            target_name = target_name, spell_name = "Flame Lick", timestamp_ms = now_ms,
        })
        self._spawn({
            direction = constants.DIRECTIONS.INCOMING, category = constants.CATEGORIES.MELEE,
            amount = 315, is_crit = false, source_id = target_id, target_id = self_id,
            target_name = "You", timestamp_ms = now_ms,
        })
        self._spawn({
            direction = constants.DIRECTIONS.INCOMING, category = constants.CATEGORIES.HEAL,
            amount = 890, is_crit = false, source_id = 0, target_id = self_id,
            target_name = "You", timestamp_ms = now_ms,
        })
    end
end

function Harness:tick()
    if not self._raid_active then return end
    local now_ms = self._rt.get_time_ms()
    if now_ms >= self._raid_until then
        self._raid_active = false
        self._rt.log("Synthetic raid burst test finished.")
        return
    end
    if now_ms < self._next_tick then return end
    self._next_tick = now_ms + 32 -- ~30-60 events/sec
    self._step = self._step + 1

    local p = self._rt.get_player()
    local self_id = (p and p.spawn_id) or 0
    local target_id = (p and p.target_id) or 0
    local mod = self._step % 6

    if mod == 0 then
        self._spawn({
            direction = constants.DIRECTIONS.OUTGOING, category = constants.CATEGORIES.MELEE,
            amount = 900 + (self._step * 37) % 1400, is_crit = (self._step % 12 == 0),
            source_id = self_id, target_id = target_id, target_name = "Raid Boss", timestamp_ms = now_ms,
        })
    elseif mod == 1 then
        self._spawn({
            direction = constants.DIRECTIONS.OUTGOING, category = constants.CATEGORIES.DOT,
            amount = 240 + (self._step * 19) % 300, is_crit = false,
            source_id = self_id, target_id = target_id, target_name = "Raid Boss",
            spell_name = "Venom", timestamp_ms = now_ms,
        })
    elseif mod == 2 then
        self._spawn({
            direction = constants.DIRECTIONS.PET, category = constants.CATEGORIES.MELEE,
            amount = 180 + (self._step * 13) % 220, is_crit = false,
            source_id = 0, target_id = target_id, target_name = "Raid Boss", timestamp_ms = now_ms,
        })
    elseif mod == 3 then
        self._spawn({
            direction = constants.DIRECTIONS.INCOMING, category = constants.CATEGORIES.MELEE,
            amount = 650 + (self._step * 29) % 800, is_crit = (self._step % 15 == 0),
            source_id = target_id, target_id = self_id, target_name = "You", timestamp_ms = now_ms,
        })
    elseif mod == 4 then
        self._spawn({
            direction = constants.DIRECTIONS.INCOMING, category = constants.CATEGORIES.HOT,
            amount = 410, is_crit = false, source_id = 0, target_id = self_id,
            target_name = "You", spell_name = "Elixir", timestamp_ms = now_ms,
        })
    else
        self._spawn({
            direction = constants.DIRECTIONS.OUTGOING, category = constants.CATEGORIES.AVOID,
            amount = 0, subkind = constants.SUBKINDS.PARRY,
            source_id = self_id, target_id = target_id, target_name = "Raid Boss", timestamp_ms = now_ms,
        })
    end
end

return M
