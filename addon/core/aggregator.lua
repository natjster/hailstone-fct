-- Rapid-hit / DoT / HoT / Raid-burst aggregator.

local constants = require("core.constants")

local M = {}

local Aggregator = {}
Aggregator.__index = Aggregator

function M.new()
    return setmetatable({}, Aggregator)
end

function Aggregator:get_window_ms(ev, cfg, active_count)
    local perf = cfg.performance
    local window = 0
    if ev.category == constants.CATEGORIES.DOT
        or ev.category == constants.CATEGORIES.HOT
        or ev.direction == constants.DIRECTIONS.PET then
        window = perf.dot_hot_merge_window_ms or 350
    else
        window = perf.merge_window_ms or 0
    end

    -- Raid Auto-Throttle: widen merge window automatically when active count crosses threshold.
    if perf.raid_auto_throttle and active_count >= (perf.raid_threshold or 30) then
        window = math.max(window, 400)
    end
    return window
end

local MERGE_MAX_LIFE = 0.5 -- fraction of a number's duration during which it still takes merges

-- Attempts to merge `ev` into an existing active slot in `pool`.
-- Returns true and the slot if merged, false if a new slot should be acquired.
function Aggregator:try_merge(pool, ev, anchor_key, cfg, formatter)
    if ev.category == constants.CATEGORIES.AVOID or ev.category == constants.CATEGORIES.RESIST then
        return false
    end
    if (ev.amount or 0) <= 0 then
        return false -- a word ("BURNED", "ABSORB"), not a number to add up
    end

    local window = self:get_window_ms(ev, cfg, pool:active_count())
    if window <= 0 then
        return false
    end

    local now_ms = ev.timestamp_ms or 0
    local is_crit = (ev.is_crit or ev.is_crippling) and "1" or "0"
    local group_key = anchor_key .. "|" .. ev.direction .. "|" .. ev.category .. "|" .. is_crit
        .. (constants.is_ds_subkind(ev.subkind) and "|ds" or "")

    -- Only into a number in the first half of its life. A merge no longer rewinds the number
    -- (that made it jump back to where it started), so a later hit starts a new one instead.
    local match = nil
    for i = 1, pool:capacity() do
        local slot = pool:slot_at(i)
        if slot.active and slot.group_key == group_key
            and (now_ms - (slot.last_merge_ms or 0)) <= window
            and slot.age <= slot.duration * MERGE_MAX_LIFE then
            match = slot
            break
        end
    end

    if not match then
        return false
    end

    match.amount = (match.amount or 0) + (ev.amount or 0)
    match.hit_count = (match.hit_count or 1) + 1
    match.last_merge_ms = now_ms
    match.text = formatter.format_event({
        category = match.category,
        subkind = match.subkind,
        amount = match.amount,
        is_crit = match.is_crit,
        is_crippling = match.is_crippling,
        spell_name = ev.spell_name,
    }, cfg.style, match.hit_count)

    return true, match
end

-- Takes `ev` back out of the slot it was merged into (a crit that turned up after its hit is
-- shown on its own). Releases the slot when nothing is left in it.
function Aggregator:unmerge(pool, slot, ev, cfg, formatter)
    slot.amount = (slot.amount or 0) - (ev.amount or 0)
    slot.hit_count = (slot.hit_count or 1) - 1
    if slot.hit_count < 1 or slot.amount <= 0 then
        pool:release(slot)
        return
    end
    slot.text = formatter.format_event({
        category = slot.category,
        subkind = slot.subkind,
        amount = slot.amount,
        is_crit = slot.is_crit,
        is_crippling = slot.is_crippling,
        spell_name = ev.spell_name,
    }, cfg.style, slot.hit_count)
end

return M
