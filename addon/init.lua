-- Hailstone Floating Combat Text (FCT) entry point.

local constants     = require("core.constants")
local config_schema = require("core.config_schema")
local pool_mod      = require("core.pool")
local formatter     = require("core.formatter")
local guard_mod     = require("core.guard")

local runtime       = require("adapters.runtime")
local anchors_mod   = require("adapters.anchors")
local harness_mod   = require("adapters.test_harness")
local overlay_mod   = require("ui.overlay")

-- Optional Phase 2/3 modules loaded safely if present.
local ok_layout, layout_mod     = pcall(require, "core.layout")
local ok_agg, aggregator_mod    = pcall(require, "core.aggregator")
local ok_events, events_mod     = pcall(require, "adapters.events")
local ok_storage, storage_mod   = pcall(require, "adapters.storage")
local ok_cfg_ui, config_ui_mod  = pcall(require, "ui.config_window")

local cfg = config_schema.defaults()
local storage = ok_storage and storage_mod.new(runtime, config_schema) or nil
if storage then
    cfg = storage:load()
end

local pool = pool_mod.new(cfg.performance.max_active)
local anchors = anchors_mod.new(runtime)
local aggregator = ok_agg and aggregator_mod.new() or nil
local layout_solver = ok_layout and layout_mod or nil
-- One error reporter for all drawing: Hailstone stops a script whose ImGui callback errors.
local guard = guard_mod.new(runtime.log)
local overlay = overlay_mod.new(runtime, pool, anchors, layout_solver, guard)
local config_ui = ok_cfg_ui and config_ui_mod.new(runtime, config_schema, pool, anchors, overlay, storage, guard) or nil

local running = true
local last_zone_id = nil
local last_in_game = false
local lane_counter = 0

local function next_lane()
    lane_counter = (lane_counter + 1) % 3
    return lane_counter - 1 -- -1, 0, +1
end

local function emit_event(ev)
    if not cfg.enabled then return end

    local cat_key = config_schema.category_style_key(ev)
    local cat_cfg = cfg.categories[cat_key]
    if cat_cfg then
        if not cat_cfg.enabled then return end
        if (ev.amount or 0) > 0 and (ev.amount or 0) < (cat_cfg.min_amount or 0) then
            return
        end
    end

    local region, arc_side = anchors:determine_region_and_arc(ev)
    local anchor_type = "hud"
    local anchor_key = "hud:" .. region
    local base_x, base_y = anchors:get_hud_anchor(region, cfg)
    local native_scale = 1.0

    -- 3D (world) mode: what happens to you over your own character, the rest over the spawn it
    -- hit. Hybrid keeps what happens to you in the HUD columns.
    local mode = cfg.anchor_mode
    local self_id = anchors:self_id()
    local on_you = mode == constants.ANCHOR_MODES.WORLD
        and (ev.direction == constants.DIRECTIONS.INCOMING
            or (self_id ~= 0 and ev.target_id == self_id))
    local want_world = not on_you and (mode == constants.ANCHOR_MODES.WORLD
        or (mode == constants.ANCHOR_MODES.HYBRID and ev.direction ~= constants.DIRECTIONS.INCOMING))

    if on_you then
        anchor_type = "self"
        anchor_key = "self"
        base_x, base_y, native_scale = anchors:resolve_self(cfg)
    elseif want_world and ev.target_id and ev.target_id ~= 0 then
        local wx, wy, nscale, vis = anchors:resolve_world(ev.target_id, nil, nil)
        if vis and wx and wy then
            anchor_type = "world"
            anchor_key = "spawn:" .. tostring(ev.target_id)
            base_x = wx
            base_y = wy
            native_scale = nscale or 1.0
        end
        -- Not on screen now (behind the camera, or plates off): the HUD, so the number is not lost.
    end

    -- Optional burst aggregation (Phase 2).
    if aggregator then
        local merged, into = aggregator:try_merge(pool, ev, anchor_key, cfg, formatter)
        if merged then
            ev._fct_slot, ev._fct_seq, ev._fct_merged = into, into and into.seq, true
            return
        end
    end

    local prio = constants.compute_priority(ev)
    local slot = pool:acquire(prio)
    if not slot then return end
    ev._fct_slot, ev._fct_seq, ev._fct_merged = slot, slot.seq, false

    local col = (cat_cfg and cat_cfg.color) or { 1.0, 1.0, 1.0 }
    local is_crit = ev.is_crit or ev.is_crippling
    local dur = cfg.style.duration * (is_crit and 1.35 or 1.0)

    slot.anchor_type  = anchor_type
    slot.anchor_key   = anchor_key
    slot.spawn_id     = ev.target_id or 0
    slot.hud_region   = region
    slot.base_x       = base_x
    slot.base_y       = base_y
    slot.native_scale = native_scale
    slot.lane         = (anchor_type == "world") and next_lane() or 0
    slot.arc_side     = (anchor_type ~= "world") and arc_side or 0 -- on you: hits left, heals right
    slot.x            = base_x
    slot.y            = base_y
    slot.scale        = 1.0
    slot.alpha        = 1.0
    slot.duration     = dur
    slot.is_crit      = ev.is_crit == true
    slot.is_crippling = ev.is_crippling == true
    slot.direction    = ev.direction
    slot.category     = ev.category
    slot.subkind      = ev.subkind
    slot.amount       = ev.amount or 0
    slot.hit_count    = 1
    slot.created_ms   = ev.timestamp_ms or runtime.get_time_ms()
    slot.last_merge_ms = slot.created_ms
    slot.group_key    = anchor_key .. "|" .. ev.direction .. "|" .. ev.category .. "|" .. (is_crit and "1" or "0")
        .. (constants.is_ds_subkind(ev.subkind) and "|ds" or "")
    slot.r, slot.g, slot.b = col[1], col[2], col[3]
    slot.text         = formatter.format_event(ev, cfg.style, 1)
end

-- A crit line that arrived after its hit: take back the number the hit got (its own slot, or its
-- share of a merged total) and show the event again, now as a crit, with a crit's colour, size,
-- priority and duration. A hit that was filtered out or refused gets its chance as a crit.
local function upgrade_event(ev)
    local slot = ev._fct_slot
    if slot and slot.active and slot.seq == ev._fct_seq then
        if ev._fct_merged and aggregator then
            aggregator:unmerge(pool, slot, ev, cfg, formatter)
        else
            pool:release(slot)
        end
    end
    ev._fct_slot, ev._fct_seq, ev._fct_merged = nil, nil, nil
    emit_event(ev)
end

local harness = harness_mod.new(runtime, emit_event)
local events_adapter = ok_events and events_mod.new(runtime, anchors, emit_event, function() return cfg end, upgrade_event) or nil

local function handle_command(line)
    local arg = (line or ""):match("^%s*(.-)%s*$")
    local cmd, rest = arg:match("^(%S+)%s*(.*)$")
    cmd = (cmd or ""):lower()

    if cmd == "" or cmd == "config" or cmd == "ui" then
        if config_ui then
            config_ui:toggle()
        else
            runtime.log("Config UI not loaded; use '/fct test' or '/fct toggle'.")
        end
    elseif cmd == "toggle" then
        cfg.enabled = not cfg.enabled
        if storage then storage:mark_dirty(cfg) end
        runtime.log("Floating Combat Text " .. (cfg.enabled and "enabled." or "disabled."))
    elseif cmd == "on" then
        cfg.enabled = true
        if storage then storage:mark_dirty(cfg) end
        runtime.log("Floating Combat Text enabled.")
    elseif cmd == "off" then
        cfg.enabled = false
        pool:clear()
        if storage then storage:mark_dirty(cfg) end
        runtime.log("Floating Combat Text disabled.")
    elseif cmd == "debug" then
        cfg.debug = not cfg.debug
        runtime.log("Debug mode " .. (cfg.debug and "enabled." or "disabled."))
    elseif cmd == "test" then
        local sub = (rest or ""):lower()
        if sub == "parser" and events_adapter and events_adapter.run_parser_smoke then
            events_adapter:run_parser_smoke()
        else
            harness:trigger(rest)
        end
    elseif cmd == "mode" then
        local want = (rest or ""):lower()
        if want == "3d" then want = constants.ANCHOR_MODES.WORLD end
        local known = false
        for _, v in pairs(constants.ANCHOR_MODES) do
            if v == want then known = true end
        end
        if known then
            cfg.anchor_mode = want
            pool:clear()
            if storage then storage:mark_dirty(cfg) end
        end
        runtime.log("Anchor mode: " .. cfg.anchor_mode .. (known and "" or " (use /fct mode world|hybrid|screen)"))
    elseif cmd == "clear" then
        pool:clear()
    elseif cmd == "stop" or cmd == "unload" then
        running = false
    else
        runtime.log("Commands: /fct [config|toggle|on|off|mode [world|hybrid|screen]|test [crit|heal|incoming|raid|stop]|clear|debug|stop]")
    end
end

if runtime.mq and runtime.mq.bind then
    pcall(runtime.mq.bind, "/fct", handle_command)
end
if config_ui then
    config_ui:set_command_handler(handle_command)
end

if runtime.hs then
    if runtime.hs.menu then
        pcall(runtime.hs.menu, "Floating Combat Text", "/fct config")
    end
    if runtime.hs.option then
        local function opt_bool(v)
            return v == true or (type(v) == "number" and v ~= 0)
        end
        local OPTION_MODES = {
            [0] = constants.ANCHOR_MODES.WORLD,
            [1] = constants.ANCHOR_MODES.HYBRID,
            [2] = constants.ANCHOR_MODES.SCREEN,
        }
        local OPTION_MODE_INDEX = {
            [constants.ANCHOR_MODES.WORLD]  = 0,
            [constants.ANCHOR_MODES.HYBRID] = 1,
            [constants.ANCHOR_MODES.SCREEN] = 2,
        }
        pcall(runtime.hs.option, {
            name    = "enabled",
            label   = "Enable Floating Combat Text",
            section = "General",
            min     = 0,
            max     = 1,
            get     = function() return cfg.enabled end,
            set     = function(v)
                -- Hailstone passes 0/1 integers to option setters; accept booleans too.
                cfg.enabled = opt_bool(v)
                if not cfg.enabled then pool:clear() end
                if storage then storage:mark_dirty(cfg) end
            end,
        })
        pcall(runtime.hs.option, {
            name    = "anchor_mode",
            label   = "Anchor Mode (0=World, 1=Hybrid, 2=Screen)",
            section = "General",
            min     = 0,
            max     = 2,
            get     = function() return OPTION_MODE_INDEX[cfg.anchor_mode] or 0 end,
            set     = function(v)
                if type(v) ~= "number" or v ~= v then return end
                local mode = OPTION_MODES[math.floor(v + 0.5)]
                if mode and mode ~= cfg.anchor_mode then
                    cfg.anchor_mode = mode
                    pool:clear()
                    if storage then storage:mark_dirty(cfg) end
                end
            end,
        })
        pcall(runtime.hs.option, {
            name    = "draw_above_ui",
            label   = "Draw Above UI Windows",
            section = "General",
            min     = 0,
            max     = 1,
            get     = function() return cfg.draw_above_ui end,
            set     = function(v)
                cfg.draw_above_ui = opt_bool(v)
                if storage then storage:mark_dirty(cfg) end
            end,
        })
        pcall(runtime.hs.option, {
            name    = "base_font_size",
            label   = "Base Font Size (px)",
            section = "General",
            min     = 12,
            max     = 48,
            get     = function() return cfg.style.base_font_size end,
            set     = function(v)
                if type(v) ~= "number" or v ~= v then return end
                cfg.style.base_font_size = math.max(12, math.min(48, math.floor(v + 0.5)))
                if storage then storage:mark_dirty(cfg) end
            end,
        })
        pcall(runtime.hs.option, {
            name    = "show_spell_tag",
            label   = "Show Spell Name Tag",
            section = "General",
            min     = 0,
            max     = 1,
            get     = function() return cfg.style.show_spell_tag end,
            set     = function(v)
                cfg.style.show_spell_tag = opt_bool(v)
                if storage then storage:mark_dirty(cfg) end
            end,
        })
        pcall(runtime.hs.option, {
            name    = "show_ds_tag",
            label   = "Show Damage Shield Tag [Damage Shield]",
            section = "General",
            min     = 0,
            max     = 1,
            get     = function() return cfg.style.show_ds_tag end,
            set     = function(v)
                cfg.style.show_ds_tag = opt_bool(v)
                if storage then storage:mark_dirty(cfg) end
            end,
        })
    end
end

if runtime.mq and runtime.mq.imgui and runtime.mq.imgui.init then
    -- overlay and config_ui catch errors inside their windows; these guards are the last resort.
    runtime.mq.imgui.init("fct_overlay", function()
        guard:call("the overlay", overlay.render, overlay, cfg)
        if config_ui then
            local ok, new_cfg = guard:call("the settings window", config_ui.render, config_ui, cfg)
            if ok and new_cfg then
                cfg = new_cfg
            end
        end
    end)
end

runtime.log("Loaded v" .. constants.VERSION .. " (anchor mode: " .. anchors:mode() .. "). Type /fct test to preview.")

while running do
    local in_game = runtime.is_in_game()
    local p = runtime.get_player()
    local zone_id = p and p.zone_id or nil

    if in_game ~= last_in_game or (in_game and zone_id ~= last_zone_id) then
        pool:clear()
        anchors:clear()
        if events_adapter and events_adapter.reset then
            events_adapter:reset()
        end
        if storage and in_game and cfg.profile_mode == "character" then
            -- Save unsaved changes to the profile they belong to before reading this character's.
            if storage:is_dirty() then
                storage:flush(cfg)
            end
            cfg = storage:load()
            pool:set_max_active(cfg.performance.max_active)
        end
        last_in_game = in_game
        last_zone_id = zone_id
    end

    if in_game then
        anchors:set_self_id(p and p.spawn_id)
        if events_adapter then
            events_adapter:poll(p)
        end
        harness:tick()
    end

    if storage then
        storage:tick(cfg)
    end

    if runtime.mq and runtime.mq.delay then
        runtime.mq.delay(16)
    else
        break
    end
end

-- Clean shutdown
pool:clear()
anchors:shutdown()
if events_adapter and events_adapter.shutdown then
    events_adapter:shutdown()
end
if storage then
    storage:flush(cfg)
end
if runtime.mq and runtime.mq.unbind then
    pcall(runtime.mq.unbind, "/fct")
end
runtime.log("Unloaded.")
