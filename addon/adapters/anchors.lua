-- Dual-mode 3D-to-2D AnchorResolver:
--   1. Upstream hailstone.world_to_screen (when available)
--   2. Read-only hailstone.nameplates.Register observer (0.7.4-beta+, returns nil)
--   3. Automatic Screen-Space HUD Arcs/Columns fallback
-- and the "over you" point for numbers on your own character (resolve_self).

local constants = require("core.constants")

local M = {}

-- Numbers start this many plate lines above a plate's head point, so they rise over the name
-- rather than across it.
M.PLATE_LIFT = 1.2
-- Your own plate's last place stands in for it this long (the camera follows you, so it barely
-- moves); after that, the "over_you" HUD point.
M.SELF_STALE_MS = 3000

local AnchorResolver = {}
AnchorResolver.__index = AnchorResolver

function M.new(runtime)
    local self = setmetatable({
        _rt             = runtime,
        _mode           = "hud", -- "world_to_screen" | "nameplates" | "hud"
        _registered     = false,
        _handle         = nil,   -- what Register returned; Unregister takes it
        _nameplate_name = "fct_anchor_probe",
        _cache          = {},    -- [spawn_id] = { x, y, depth, native_scale, serial, last_seen_ms }
        -- The 3D viewport as the nameplate observer reports it; w/h stay 0 until it does, and the
        -- HUD then uses the real window size (ui.GetIO) instead of an assumed 1920x1080.
        _viewport       = { x = 0, y = 0, w = 0, h = 0 },
        _plate_font     = 15,    -- the plates' font size, from the frame
        _frame_serial   = 0,
        _visible        = nil, -- get_visible_candidates' table, rebuilt once per nameplate frame
        _visible_serial = -1,
        _extend_denied  = false,
        _plate_error    = false, -- an observer error is logged once
        _self_id        = 0,     -- the player's spawn id (set_self_id)
        _self           = { x = 0, y = 0, scale = 1.0, serial = -1, seen_ms = nil },
        _plate_target_id     = 0,
        _plate_target_serial = -1,
    }, AnchorResolver)

    self:init_probe()
    return self
end

-- The spawn id in a nameplate candidate: its read-only spawn snapshot's id.
local function candidate_id(item)
    local sp = item.spawn
    if type(sp) == "table" then
        local id = tonumber(sp.id or sp.spawn_id)
        if id then return id end
    end
    return tonumber(item.spawn_id)
end

-- Whether a candidate is the player: by spawn id, or by the context's self flag if it has one.
local function is_self_candidate(item, id, self_id)
    if self_id ~= 0 and id == self_id then
        return true
    end
    local c = item.context
    return type(c) == "table" and (c.is_self == true or c.self == true)
end

-- One world-plate pass. Hailstone calls the observer with the frame table
-- ({ serial, now_ms, dt_ms, font_size, viewport, candidates }); an older shape passed
-- (candidates, context). Each candidate's x, y is its projected head point in window pixels.
function AnchorResolver:_on_plates(a, b)
    local cands, ctx = a, b
    if type(a) == "table" and type(a.candidates) == "table" then
        cands, ctx = a.candidates, a
    end

    self._frame_serial = self._frame_serial + 1
    local serial = self._frame_serial
    local now_ms = self._rt.get_time_ms()

    if type(ctx) == "table" then
        self:_set_viewport(ctx.viewport)
        local fs = tonumber(ctx.font_size)
        if fs and fs > 0 then
            self._plate_font = fs
        end
    end
    if type(cands) ~= "table" then
        return
    end

    local lift = self._plate_font * M.PLATE_LIFT
    local self_id = self._self_id
    local frame_target = 0
    for i = 1, #cands do
        local item = cands[i]
        if type(item) == "table" then
            local id = candidate_id(item)
            local x, y = tonumber(item.x), tonumber(item.y)
            if id and id ~= 0 and x and y then
                local ns = tonumber(item.native_scale) or 1.0
                local ic = type(item.context) == "table" and item.context or nil
                local sp = type(item.spawn) == "table" and item.spawn or nil
                local entry = self._cache[id]
                if not entry then
                    entry = {}
                    self._cache[id] = entry
                end
                entry.x = x
                entry.y = y - lift * ns
                entry.depth = tonumber(item.depth) or 0
                entry.native_scale = ns
                entry.serial = serial
                entry.last_seen_ms = now_ms
                entry.hp_percent = ic and tonumber(ic.hp_percent) or nil
                entry.is_target = (ic ~= nil and ic.target == true)
                entry.aggro_percent = ic and tonumber(ic.aggro_percent) or nil
                entry.corpse = (sp ~= nil and sp.corpse == true)
                if entry.is_target then
                    frame_target = id
                end
                if is_self_candidate(item, id, self_id) then
                    local s = self._self
                    s.x, s.y, s.scale, s.serial, s.seen_ms = entry.x, entry.y, ns, serial, now_ms
                end
            end
        end
    end
    self._plate_target_id = frame_target
    self._plate_target_serial = serial
end

function AnchorResolver:init_probe()
    local hs = self._rt.hs
    if hs and type(hs.world_to_screen) == "function" then
        self._mode = "world_to_screen"
        return
    end

    if hs and hs.nameplates and type(hs.nameplates.Register) == "function" then
        local observer = function(a, b)
            local ok, err = pcall(self._on_plates, self, a, b)
            if not ok and not self._plate_error then
                self._plate_error = true
                self._rt.log("Name plate positions: " .. tostring(err))
            end
            -- Always nil, so stock nameplates and third-party nameplate add-ons are untouched.
            return nil
        end
        -- Register returns a handle, or nil and the reason it refused.
        local ok, handle, why = pcall(hs.nameplates.Register, self._nameplate_name, observer)
        if ok and handle ~= false and not (handle == nil and why ~= nil) then
            self._mode = "nameplates"
            self._registered = true
            self._handle = handle
        else
            self._mode = "hud"
            self._extend_denied = true
            self._rt.log("World nameplate anchor unavailable ("
                .. tostring(ok and why or handle) .. "); using Screen-Space HUD mode.")
        end
    else
        self._mode = "hud"
    end
end

function AnchorResolver:mode()
    return self._mode
end

function AnchorResolver:clear()
    self._cache = {}
    self._frame_serial = 0
    self._visible = nil -- the serial restarts, so a cached set could match a new frame by accident
    self._visible_serial = -1
    local s = self._self
    s.serial, s.seen_ms = -1, nil -- a new zone, a new camera
    self._plate_target_id = 0
    self._plate_target_serial = -1
end

function AnchorResolver:shutdown()
    if self._registered and self._rt.hs and self._rt.hs.nameplates and self._rt.hs.nameplates.Unregister then
        local h = self._handle
        if h == nil then h = self._nameplate_name end
        pcall(self._rt.hs.nameplates.Unregister, h)
    end
    self._registered = false
    self._handle = nil
    self:clear()
end

-- The player's spawn id, from the main loop.
function AnchorResolver:set_self_id(id)
    self._self_id = tonumber(id) or 0
end

function AnchorResolver:self_id()
    return self._self_id
end

-- Where numbers on your own character go: over your own name plate when the client draws it
-- (Nameplate Manager > Standard Names > Show My Name on 0.7.6+, or Options > Display on older clients, in a third-person view), else where it last was, else the
-- "over_you" HUD point. Always on screen. Returns x, y, native_scale.
function AnchorResolver:resolve_self(cfg)
    local s = self._self
    if s.seen_ms and (s.serial == self._frame_serial
        or (self._rt.get_time_ms() - s.seen_ms) <= M.SELF_STALE_MS) then
        return s.x, s.y, s.scale
    end
    local x, y = self:get_hud_anchor("over_you", cfg)
    return x, y, 1.0
end

-- Takes the nameplate frame's viewport ({x, y, w, h} or {x, y, width, height}) when it carries a
-- usable size; otherwise forgets it, so the HUD falls back to the window size.
function AnchorResolver:_set_viewport(vp)
    local v = self._viewport
    if type(vp) ~= "table" then
        v.w, v.h = 0, 0
        return
    end
    local w = tonumber(vp.w or vp.width)
    local h = tonumber(vp.h or vp.height)
    if w and h and w > 0 and h > 0 then
        v.x = tonumber(vp.x) or 0
        v.y = tonumber(vp.y) or 0
        v.w, v.h = w, h
    else
        v.w, v.h = 0, 0
    end
end

-- The window size for this frame, from the overlay (GetIO builds a new table on every call, so it
-- is read once a frame rather than once per number).
function AnchorResolver:set_window_size(w, h)
    self._win_w, self._win_h = w, h
end

function AnchorResolver:get_hud_anchor(region_key, cfg)
    local vw, vh = self._win_w, self._win_h
    if not (vw and vh and vw > 0 and vh > 0) then
        vw, vh = self._rt.get_viewport_size()
    end
    local vx, vy = 0, 0
    local v = self._viewport
    if v.w > 0 and v.h > 0 then
        vx, vy, vw, vh = v.x, v.y, v.w, v.h
    end
    local reg = (cfg.hud_regions and cfg.hud_regions[region_key]) or { x = 0.50, y = 0.36 }
    return vx + reg.x * vw, vy + reg.y * vh
end

-- Resolves screen (x, y, native_scale, visible) for an active slot or new event.
-- Returns visible=false when a live spawn is off-screen / behind camera.
function AnchorResolver:resolve_world(spawn_id, last_x, last_y)
    if not spawn_id or spawn_id == 0 then
        return nil, nil, 1.0, false
    end

    local hs = self._rt.hs
    if self._mode == "world_to_screen" and hs and hs.world_to_screen then
        local sp = self._rt.get_spawn(spawn_id)
        if sp and not sp.corpse then
            local ok, px, py, _, vis = pcall(hs.world_to_screen, sp.x, sp.y, (sp.z or 0) + 5.0)
            if ok and vis and px and py then
                return px, py, 1.0, true
            end
            return nil, nil, 1.0, false
        end
        -- Corpse or despawned: hold last screen position briefly.
        if last_x and last_y then
            return last_x, last_y, 1.0, true, true
        end
        return nil, nil, 1.0, false
    end

    if self._mode == "nameplates" then
        local cached = self._cache[spawn_id]
        if cached and cached.serial == self._frame_serial then
            return cached.x, cached.y, cached.native_scale or 1.0, true, false
        end
        -- Check if spawn is still alive (moved off-screen/behind camera) vs dead/despawned.
        local sp = self._rt.get_spawn(spawn_id)
        if sp and not sp.corpse then
            -- Live spawn is outside frustum or nameplates are off -> cull cleanly.
            return nil, nil, 1.0, false, false
        end
        -- Dead or despawned: allow short hold at last known screen position.
        if last_x and last_y then
            return last_x, last_y, 1.0, true, true
        end
    end

    return nil, nil, 1.0, false, false
end

function AnchorResolver:determine_region_and_arc(ev)
    if ev.category == constants.CATEGORIES.HEAL or ev.category == constants.CATEGORIES.HOT then
        if ev.direction == constants.DIRECTIONS.INCOMING or ev.target_id == 0 then
            return "incoming_heal", 1
        end
        return "outgoing_center", 0
    elseif ev.direction == constants.DIRECTIONS.INCOMING then
        return "incoming_damage", -1
    end
    return "outgoing_center", 0
end

-- Spawn ids with a nameplate in the latest frame. The table is shared and rebuilt at most once per
-- nameplate frame (it used to be built for every combat line); callers must not change it.
function AnchorResolver:get_visible_candidates()
    if self._visible and self._visible_serial == self._frame_serial then
        return self._visible
    end
    local out = {}
    for id, entry in pairs(self._cache) do
        if entry.serial == self._frame_serial then
            out[id] = entry
        end
    end
    self._visible = out
    self._visible_serial = self._frame_serial
    return out
end

function AnchorResolver:get_plate_state(spawn_id)
    local entry = spawn_id and self._cache[spawn_id]
    if entry and entry.serial == self._frame_serial then
        return entry.hp_percent, entry.is_target, entry.aggro_percent, entry.corpse
    end
    return nil
end

function AnchorResolver:plate_target_id()
    if self._plate_target_serial == self._frame_serial then
        return self._plate_target_id
    end
    return 0
end

return M
