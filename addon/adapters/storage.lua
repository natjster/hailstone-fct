-- Sandboxed portable persistence strictly under `mq.configDir`.
-- Uses `mq.pickle` and `loadfile(..., "t", {})` (never writes outside mq.configDir).
--
-- Layout, inside FCT's own folder (see _base_dir):
--   <fct>/settings.lua                   the global profile, and the profile_mode switch
--   <fct>/profiles/<server>_<char>.lua   one character's profile (when profile_mode = "character")
-- A store-installed add-on's mq.configDir is already its own folder (scripts/config/fct/), and from
-- client 0.7.5-beta so is a hand-run script's (scripts/config/<script>/, such as fct-dev/). Before
-- that, a script copied in by hand ran with the shared scripts/config/, so FCT adds "fct/" itself
-- when the folder is not one of its own. Version 1.0.0 wrote <mq.configDir>/settings.lua and profiles/ directly, where
-- another script's settings.lua could overwrite it; those files are read once and saved at the new
-- place (the old ones are left alone).

local M = {}

local Storage = {}
Storage.__index = Storage

local RESERVED_NAMES = {
    con = true, prn = true, aux = true, nul = true,
    com1 = true, com2 = true, com3 = true, com4 = true, com5 = true,
    com6 = true, com7 = true, com8 = true, com9 = true,
    lpt1 = true, lpt2 = true, lpt3 = true, lpt4 = true, lpt5 = true,
    lpt6 = true, lpt7 = true, lpt8 = true, lpt9 = true,
}

local function sanitize_key(s)
    if type(s) ~= "string" or s == "" then
        return "default"
    end
    local clean = s:lower():gsub("[^a-z0-9_-]", "_")
    clean = clean:gsub("^_+", ""):gsub("_+$", "")
    if clean == "" or RESERVED_NAMES[clean] then
        clean = "p_" .. clean
    end
    return clean
end

M.sanitize_key = sanitize_key

-- A table FCT saved (and not some other script's settings.lua in the shared folder).
local function looks_like_fct(t)
    return type(t) == "table"
        and t.schema_version ~= nil
        and type(t.categories) == "table"
        and type(t.categories.outgoing_melee) == "table"
end

M.looks_like_fct = looks_like_fct

function M.new(runtime, config_schema)
    return setmetatable({
        _rt               = runtime,
        _schema           = config_schema,
        _dirty            = false,
        _dirty_at_ms      = 0,
        _debounce_ms      = 750,
        _global           = config_schema.defaults(), -- the global profile as last loaded / saved
        _loaded_char_path = nil, -- the character profile the current settings belong to
        _save_warned      = false,
    }, Storage)
end

-- mq.configDir without a trailing separator, or nil.
function Storage:_config_dir()
    local mq = self._rt.mq
    if mq and type(mq.configDir) == "string" and mq.configDir ~= "" then
        return (mq.configDir:gsub("[/\\]+$", ""))
    end
    return nil
end

-- FCT's own folder: mq.configDir when it already is one (a store install's fct/, or the test copy's
-- fct-dev/ on client 0.7.5-beta and newer), else <mq.configDir>/fct.
function Storage:_base_dir()
    local dir = self:_config_dir()
    if not dir then return nil end
    local last = (dir:match("([^/\\]+)$") or ""):lower()
    if last == "fct" or last == "fct-dev" then
        return dir
    end
    return dir .. "/fct"
end

function Storage:_global_path()
    local dir = self:_base_dir()
    if not dir then return nil end
    return dir .. "/settings.lua"
end

-- The key for this character's profile, or nil while no character is known (login screen).
function Storage:_character_key()
    local p = self._rt.get_player()
    local char_name = p and p.name
    if type(char_name) ~= "string" or char_name == "" then
        return nil
    end
    return sanitize_key(self._rt.get_server_name() .. "_" .. char_name)
end

function Storage:_character_path()
    local dir = self:_base_dir()
    local key = self:_character_key()
    if not dir or not key then return nil end
    return dir .. "/profiles/" .. key .. ".lua"
end

-- Where 1.0.0 kept them (nil when that is the new place already).
function Storage:_legacy_global_path()
    local dir = self:_config_dir()
    if not dir or dir == self:_base_dir() then return nil end
    return dir .. "/settings.lua"
end

function Storage:_legacy_character_path()
    local dir = self:_config_dir()
    local key = self:_character_key()
    if not dir or not key or dir == self:_base_dir() then return nil end
    return dir .. "/profiles/" .. key .. ".lua"
end

function Storage:_read(path)
    if not path then return nil end
    local load_fn = self._rt.loadfile or loadfile
    local chunk = load_fn(path, "t", {})
    if not chunk then
        return nil
    end
    local ok, data = pcall(chunk)
    if not ok or type(data) ~= "table" then
        return nil
    end
    return data
end

function Storage:_write(path, data)
    local mq = self._rt.mq
    if not path or not mq or type(mq.pickle) ~= "function" then
        return false
    end
    if type(data) == "table" and data.debug ~= nil then
        -- /fct debug lasts for the session; it is not a setting (and was never marked for saving).
        local copy = {}
        for k, v in pairs(data) do copy[k] = v end
        copy.debug = nil
        data = copy
    end
    local ok, err = pcall(mq.pickle, path, data)
    if not ok and not self._save_warned then
        self._save_warned = true -- once: a full folder would otherwise fail on every save
        self._rt.log("Could not save " .. self:_describe(path, path) .. " ("
            .. self:_describe(err, path) .. ").")
    end
    return ok
end

-- `text` with `path` named by what it holds, never by where it is: the folders say whose computer
-- this is, and a profile's file name holds the character's name. FCT's messages reach Hailstone's log.
function Storage:_describe(text, path)
    local what = (path == self:_global_path()) and "FCT's settings" or "this character's FCT profile"
    text = tostring(text)
    local key = self:_character_key()
    for _, secret in ipairs({ path, key }) do
        if type(secret) == "string" and secret ~= "" then
            local i, j = text:find(secret, 1, true)
            while i do
                text = text:sub(1, i - 1) .. what .. text:sub(j + 1)
                i, j = text:find(secret, i + #what, true)
            end
        end
    end
    return text
end

function Storage:load()
    local deep_copy = self._schema.deep_copy
    local migrated = false

    local global_raw = self:_read(self:_global_path())
    if not global_raw then
        local legacy = self:_read(self:_legacy_global_path())
        if looks_like_fct(legacy) then
            global_raw = legacy
            migrated = true
        end
    end
    local cfg = self._schema.merge_and_validate(global_raw)
    self._global = deep_copy(cfg)
    self._loaded_char_path = nil

    if cfg.profile_mode == "character" then
        local cpath = self:_character_path()
        self._loaded_char_path = cpath
        local char_raw = self:_read(cpath)
        if not char_raw then
            local legacy = self:_read(self:_legacy_character_path())
            if looks_like_fct(legacy) then
                char_raw = legacy
                migrated = true
            end
        end
        if char_raw then
            cfg = self._schema.merge_and_validate(char_raw)
        end
        -- A character with no profile yet starts from the global one.
        cfg.profile_mode = "character"
    end

    if migrated then
        self:mark_dirty() -- saved at the new place on the next tick
    end
    return cfg
end

function Storage:mark_dirty()
    self._dirty = true
    self._dirty_at_ms = self._rt.get_time_ms()
end

function Storage:is_dirty()
    return self._dirty
end

-- Saves `cfg` where it belongs: the global profile, or the character profile it was loaded for.
-- In character mode the global file keeps its own settings; it only records the switch.
function Storage:flush(cfg)
    self._dirty = false
    local mq = self._rt.mq
    if not mq or type(mq.pickle) ~= "function" then
        return false
    end

    if cfg.profile_mode == "character" then
        local cpath = self._loaded_char_path or self:_character_path()
        if not cpath then
            -- No character yet (login screen): keep the change until one is known.
            self._dirty = true
            return false
        end
        self._loaded_char_path = cpath
        local ok = self:_write(cpath, cfg)
        if self._global.profile_mode ~= "character" then
            self._global.profile_mode = "character"
            ok = self:_write(self:_global_path(), self._global) and ok
        end
        return ok
    end

    self._global = self._schema.deep_copy(cfg)
    return self:_write(self:_global_path(), cfg)
end

-- Switches between the global profile and per-character profiles; returns the settings to use.
--   to "character": the current settings become the global profile (if they were it), and this
--                   character's profile is loaded, or started from the current settings.
--   to "global":    the character's settings are saved to its profile, and the global one returns.
function Storage:set_profile_mode(cfg, mode)
    local deep_copy = self._schema.deep_copy
    if mode ~= "character" and mode ~= "global" then
        return cfg
    end
    if mode == cfg.profile_mode then
        return cfg
    end

    if mode == "character" then
        self._global = deep_copy(cfg)
        self._global.profile_mode = "character"
        self:_write(self:_global_path(), self._global)

        local cpath = self:_character_path()
        self._loaded_char_path = cpath
        local char_raw = self:_read(cpath)
        local new_cfg = char_raw and self._schema.merge_and_validate(char_raw) or deep_copy(cfg)
        new_cfg.profile_mode = "character"
        if cpath and not char_raw then
            self:_write(cpath, new_cfg)
        end
        self._dirty = false
        return new_cfg
    end

    local cpath = self._loaded_char_path or self:_character_path()
    if cpath then
        self:_write(cpath, cfg)
    end
    self._loaded_char_path = nil
    self._global.profile_mode = "global"
    self:_write(self:_global_path(), self._global)
    self._dirty = false
    return deep_copy(self._global)
end

function Storage:tick(cfg)
    if not self._dirty then return end
    local now_ms = self._rt.get_time_ms()
    if (now_ms - self._dirty_at_ms) >= self._debounce_ms then
        self:flush(cfg)
    end
end

return M
