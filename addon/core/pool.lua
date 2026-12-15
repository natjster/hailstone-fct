-- Fixed-size object pool with priority-based eviction for FCT slots.
-- Pre-allocates MAX_POOL_CAPACITY slots once to avoid per-frame GC churn.

local constants = require("core.constants")

local M = {}

local Pool = {}
Pool.__index = Pool

local function make_slot(index)
    return {
        _pool_index    = index,
        active         = false,
        seq            = 0,
        priority       = 1,
        age            = 0,
        duration       = 1.35,
        anchor_type    = "hud", -- "world" | "hud"
        anchor_key     = "hud:outgoing_center",
        spawn_id       = 0,
        hud_region     = "outgoing_center",
        base_x         = 0,
        base_y         = 0,
        depth          = 0,
        native_scale   = 1.0,
        lane           = 0,
        arc_side       = 0,
        x              = 0,
        y              = 0,
        scale          = 1.0,
        alpha          = 1.0,
        text           = "",
        r              = 1.0,
        g              = 1.0,
        b              = 1.0,
        is_crit        = false,
        is_crippling   = false,
        direction      = "outgoing",
        category       = "melee",
        subkind        = nil,
        amount         = 0,
        hit_count      = 1,
        created_ms     = 0,
        last_merge_ms  = 0,
        group_key      = "",
        dead_hold_left = 0,
    }
end

function M.new(max_active)
    local cap = math.min(constants.MAX_POOL_CAPACITY, math.max(1, max_active or 45))
    local slots = {}
    for i = 1, constants.MAX_POOL_CAPACITY do
        slots[i] = make_slot(i)
    end
    return setmetatable({
        _slots         = slots,
        _max_active    = cap,
        _active_count  = 0,
        _next_seq      = 0,
        _evicted       = 0,
        _dropped       = 0,
        _total_spawned = 0,
    }, Pool)
end

function Pool:set_max_active(max_active)
    self._max_active = math.min(constants.MAX_POOL_CAPACITY, math.max(1, max_active or 45))
end

function Pool:active_count()
    return self._active_count
end

function Pool:stats()
    return {
        active        = self._active_count,
        max_active    = self._max_active,
        evicted       = self._evicted,
        dropped       = self._dropped,
        total_spawned = self._total_spawned,
    }
end

function Pool:clear()
    for i = 1, constants.MAX_POOL_CAPACITY do
        self._slots[i].active = false
    end
    self._active_count = 0
end

function Pool:release(slot)
    if slot and slot.active then
        slot.active = false
        self._active_count = math.max(0, self._active_count - 1)
    end
end

-- Acquires an inactive slot. When the pool is full, evicts the lowest-priority, oldest slot, but
-- only if the new number matters at least as much: a full pool of crits is never thinned out for
-- a DoT tick or a miss. Returns nil (and counts a drop) when the new number loses.
function Pool:acquire(priority)
    local prio = priority or 1
    local free_slot = nil

    if self._active_count < self._max_active then
        for i = 1, constants.MAX_POOL_CAPACITY do
            if not self._slots[i].active then
                free_slot = self._slots[i]
                break
            end
        end
    end

    if not free_slot then
        -- Evict lowest-priority, oldest (smallest seq) active slot.
        local victim = nil
        for i = 1, constants.MAX_POOL_CAPACITY do
            local s = self._slots[i]
            if s.active then
                if not victim
                    or s.priority < victim.priority
                    or (s.priority == victim.priority and s.seq < victim.seq) then
                    victim = s
                end
            end
        end
        if victim and victim.priority > prio then
            self._dropped = self._dropped + 1
            return nil
        end
        if victim then
            free_slot = victim
            self._evicted = self._evicted + 1
            self._active_count = math.max(0, self._active_count - 1)
        end
    end

    if not free_slot then
        return nil
    end

    self._next_seq = self._next_seq + 1
    self._total_spawned = self._total_spawned + 1
    self._active_count = self._active_count + 1

    free_slot.active = true
    free_slot.seq = self._next_seq
    free_slot.priority = prio
    free_slot.age = 0
    free_slot.hit_count = 1
    free_slot.subkind = nil
    free_slot.dead_hold_left = 0
    return free_slot
end

-- Slot access by index, so per-frame loops need no closure: for i = 1, pool:capacity() do ... end
function Pool:capacity()
    return constants.MAX_POOL_CAPACITY
end

function Pool:slot_at(i)
    return self._slots[i]
end

function Pool:each_active(fn)
    for i = 1, constants.MAX_POOL_CAPACITY do
        local s = self._slots[i]
        if s.active then
            fn(s)
        end
    end
end

function Pool:find_active(predicate)
    for i = 1, constants.MAX_POOL_CAPACITY do
        local s = self._slots[i]
        if s.active and predicate(s) then
            return s
        end
    end
    return nil
end

return M
