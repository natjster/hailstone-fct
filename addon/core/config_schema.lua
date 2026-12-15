-- Configuration schema, defaults, deep-copy, migration, and bounds clamping.

local constants = require("core.constants")

local M = {}

M.SCHEMA_VERSION = constants.SCHEMA_VERSION

local function deep_copy(val)
    if type(val) ~= "table" then
        return val
    end
    local out = {}
    for k, v in pairs(val) do
        out[k] = deep_copy(v)
    end
    return out
end

M.deep_copy = deep_copy

local function clamp(val, lo, hi, fallback)
    if type(val) ~= "number" or val ~= val then
        return fallback
    end
    if val < lo then return lo end
    if val > hi then return hi end
    return val
end

local function clamp_color(col, fallback)
    if type(col) ~= "table" then
        return deep_copy(fallback)
    end
    return {
        clamp(col[1], 0.0, 1.0, fallback[1]),
        clamp(col[2], 0.0, 1.0, fallback[2]),
        clamp(col[3], 0.0, 1.0, fallback[3]),
    }
end

local function valid_enum(val, allowed, fallback)
    for _, v in pairs(allowed) do
        if val == v then
            return val
        end
    end
    return fallback
end

function M.defaults()
    local pal = constants.PALETTES.default
    return {
        schema_version = M.SCHEMA_VERSION,
        enabled = true,
        anchor_mode = constants.ANCHOR_MODES.WORLD, -- 3D: over you and over what you hit
        draw_above_ui = false,
        palette_preset = "default",
        profile_mode = "global",
        debug = false,
        chat_filter_hint_dismissed = false,
        hud_regions = {
            incoming_damage = { x = 0.36, y = 0.52 },
            incoming_heal   = { x = 0.64, y = 0.52 },
            outgoing_center = { x = 0.50, y = 0.36 },
            -- Numbers on you in 3D mode when your own name plate is not drawn (Show My Name off, or
            -- first person): about where your character stands in a third-person view.
            over_you        = { x = 0.50, y = 0.40 },
        },
        style = {
            base_font_size = 20,
            crit_scale     = 1.35,
            outline_style  = constants.OUTLINE_STYLES.OUTLINE4,
            duration       = 1.35,
            rise_distance  = 78,
            arc_width      = 42,
            number_format  = constants.NUMBER_FORMATS.COMMA,
            crit_tag       = "",
            show_spell_tag = false,
            show_ds_tag    = true,
        },
        performance = {
            max_active              = 45,
            merge_window_ms         = 0,
            dot_hot_merge_window_ms = 350,
            raid_auto_throttle      = true,
            raid_threshold          = 30,
        },
        categories = {
            outgoing_melee = { enabled = true, min_amount = 0, color = deep_copy(pal.outgoing_melee) },
            outgoing_spell = { enabled = true, min_amount = 0, color = deep_copy(pal.outgoing_spell) },
            outgoing_dot   = { enabled = true, min_amount = 0, color = deep_copy(pal.outgoing_dot) },
            outgoing_crit  = { enabled = true, min_amount = 0, color = deep_copy(pal.outgoing_crit) },
            outgoing_pet   = { enabled = true, min_amount = 0, color = deep_copy(pal.outgoing_pet) },
            incoming_melee = { enabled = true, min_amount = 0, color = deep_copy(pal.incoming_melee) },
            incoming_spell = { enabled = true, min_amount = 0, color = deep_copy(pal.incoming_spell) },
            incoming_dot   = { enabled = true, min_amount = 0, color = deep_copy(pal.incoming_dot) },
            incoming_crit  = { enabled = true, min_amount = 0, color = deep_copy(pal.incoming_crit) },
            heal           = { enabled = true, min_amount = 0, color = deep_copy(pal.heal) },
            hot            = { enabled = true, min_amount = 0, color = deep_copy(pal.hot) },
            avoid          = { enabled = true, min_amount = 0, color = deep_copy(pal.avoid) },
            resist         = { enabled = true, min_amount = 0, color = deep_copy(pal.resist) },
            absorb         = { enabled = true, min_amount = 0, color = deep_copy(pal.absorb) },
            env            = { enabled = true, min_amount = 0, color = deep_copy(pal.env) },
        },
    }
end

function M.apply_palette_preset(cfg, preset_name)
    local pal = constants.PALETTES[preset_name]
    if not pal then return false end
    cfg.palette_preset = preset_name
    for key, col in pairs(pal) do
        if cfg.categories[key] then
            cfg.categories[key].color = deep_copy(col)
        end
    end
    return true
end

function M.merge_and_validate(raw)
    local cfg = M.defaults()
    if type(raw) ~= "table" then
        return cfg
    end

    -- Future schema migrations hook:
    -- if type(raw.schema_version) == "number" and raw.schema_version < M.SCHEMA_VERSION then ... end

    if type(raw.enabled) == "boolean" then cfg.enabled = raw.enabled end
    cfg.anchor_mode = valid_enum(raw.anchor_mode, constants.ANCHOR_MODES, cfg.anchor_mode)
    if type(raw.draw_above_ui) == "boolean" then cfg.draw_above_ui = raw.draw_above_ui end
    if raw.palette_preset == "default" or raw.palette_preset == "colorblind" then
        cfg.palette_preset = raw.palette_preset
    end
    if raw.profile_mode == "global" or raw.profile_mode == "character" then
        cfg.profile_mode = raw.profile_mode
    end
    -- `debug` is for this session only (/fct debug): never read back from a settings file.
    if type(raw.chat_filter_hint_dismissed) == "boolean" then
        cfg.chat_filter_hint_dismissed = raw.chat_filter_hint_dismissed
    end

    if type(raw.hud_regions) == "table" then
        for region_key, def_pos in pairs(cfg.hud_regions) do
            local r = raw.hud_regions[region_key]
            if type(r) == "table" then
                def_pos.x = clamp(r.x, 0.05, 0.95, def_pos.x)
                def_pos.y = clamp(r.y, 0.05, 0.95, def_pos.y)
            end
        end
    end

    if type(raw.style) == "table" then
        local s = raw.style
        cfg.style.base_font_size = math.floor(clamp(s.base_font_size, 12, 48, cfg.style.base_font_size) + 0.5)
        cfg.style.crit_scale     = clamp(s.crit_scale, 1.0, 2.2, cfg.style.crit_scale)
        cfg.style.outline_style  = valid_enum(s.outline_style, constants.OUTLINE_STYLES, cfg.style.outline_style)
        cfg.style.duration       = clamp(s.duration, 0.4, 4.0, cfg.style.duration)
        cfg.style.rise_distance  = math.floor(clamp(s.rise_distance, 10, 260, cfg.style.rise_distance) + 0.5)
        cfg.style.arc_width      = math.floor(clamp(s.arc_width, 0, 180, cfg.style.arc_width) + 0.5)
        cfg.style.number_format  = valid_enum(s.number_format, constants.NUMBER_FORMATS, cfg.style.number_format)
        if type(s.crit_tag) == "string" and #s.crit_tag <= 8 then
            cfg.style.crit_tag = s.crit_tag
        end
        if type(s.show_spell_tag) == "boolean" then
            cfg.style.show_spell_tag = s.show_spell_tag
        end
        if type(s.show_ds_tag) == "boolean" then
            cfg.style.show_ds_tag = s.show_ds_tag
        end
    end

    if type(raw.performance) == "table" then
        local p = raw.performance
        cfg.performance.max_active              = math.floor(clamp(p.max_active, 10, constants.MAX_POOL_CAPACITY, cfg.performance.max_active) + 0.5)
        cfg.performance.merge_window_ms         = math.floor(clamp(p.merge_window_ms, 0, 1000, cfg.performance.merge_window_ms) + 0.5)
        cfg.performance.dot_hot_merge_window_ms = math.floor(clamp(p.dot_hot_merge_window_ms, 0, 1500, cfg.performance.dot_hot_merge_window_ms) + 0.5)
        if type(p.raid_auto_throttle) == "boolean" then
            cfg.performance.raid_auto_throttle = p.raid_auto_throttle
        end
        cfg.performance.raid_threshold = math.floor(clamp(p.raid_threshold, 10, constants.MAX_POOL_CAPACITY, cfg.performance.raid_threshold) + 0.5)
    end

    if type(raw.categories) == "table" then
        for cat_key, def_cat in pairs(cfg.categories) do
            local rc = raw.categories[cat_key]
            if type(rc) == "table" then
                if type(rc.enabled) == "boolean" then
                    def_cat.enabled = rc.enabled
                end
                def_cat.min_amount = math.floor(clamp(rc.min_amount, 0, 10000000, def_cat.min_amount) + 0.5)
                def_cat.color = clamp_color(rc.color, def_cat.color)
            end
        end
    end

    cfg.schema_version = M.SCHEMA_VERSION
    return cfg
end

function M.category_style_key(ev)
    local dir = ev.direction
    local cat = ev.category
    if cat == constants.CATEGORIES.HEAL then
        return "heal"
    elseif cat == constants.CATEGORIES.HOT then
        return "hot"
    elseif cat == constants.CATEGORIES.AVOID then
        return "avoid"
    elseif cat == constants.CATEGORIES.RESIST then
        return "resist"
    elseif cat == constants.CATEGORIES.ABSORB then
        return "absorb"
    elseif cat == constants.CATEGORIES.ENV then
        return "env"
    elseif dir == constants.DIRECTIONS.INCOMING then
        if ev.is_crit or ev.is_crippling then return "incoming_crit" end
        if cat == constants.CATEGORIES.DOT then return "incoming_dot" end
        if cat == constants.CATEGORIES.SPELL then return "incoming_spell" end
        return "incoming_melee"
    elseif dir == constants.DIRECTIONS.PET then
        return "outgoing_pet"
    else
        if ev.is_crit or ev.is_crippling then return "outgoing_crit" end
        if cat == constants.CATEGORIES.DOT then return "outgoing_dot" end
        if cat == constants.CATEGORIES.SPELL then return "outgoing_spell" end
        return "outgoing_melee"
    end
end

return M
