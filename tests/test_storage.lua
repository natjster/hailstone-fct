-- Settings files: FCT's own folder, migration from 1.0.0's shared settings.lua, and per-character
-- profiles that no longer overwrite the global one. Runs against an in-memory file system.

local schema      = require("core.config_schema")
local storage_mod = require("adapters.storage")

local M = {}

local ROOT = "root/scripts/config"

local function fake_runtime(config_dir)
    local rt = { files = {}, logs = {}, now = 0, player = nil, server = "Test Server" }
    rt.mq = {
        configDir = config_dir or ROOT,
        pickle = function(path, data)
            if rt.pickle_error then error(rt.pickle_error) end
            rt.files[path] = schema.deep_copy(data)
        end,
    }
    rt.loadfile = function(path)
        local t = rt.files[path]
        if t == nil then return nil, "no such file" end
        return function() return schema.deep_copy(t) end
    end
    rt.log = function(msg) rt.logs[#rt.logs + 1] = msg end
    rt.get_time_ms = function() return rt.now end
    rt.get_player = function() return rt.player end
    rt.get_server_name = function() return rt.server end
    return rt
end

local function saved(anchor_mode, profile_mode)
    local t = schema.defaults()
    t.anchor_mode = anchor_mode
    t.profile_mode = profile_mode or "global"
    return t
end

function M.test_paths_in_fcts_own_folder(T)
    local s = storage_mod.new(fake_runtime(ROOT), schema)
    T.assert_eq(s:_global_path(), ROOT .. "/fct/settings.lua", "hand-copied script: fct/ added")

    local s2 = storage_mod.new(fake_runtime(ROOT .. "/fct"), schema)
    T.assert_eq(s2:_global_path(), ROOT .. "/fct/settings.lua", "store install: already fct/, same file")

    local s3 = storage_mod.new(fake_runtime("C:\\hs\\scripts\\config\\"), schema)
    T.assert_eq(s3:_global_path(), "C:\\hs\\scripts\\config/fct/settings.lua", "trailing separator trimmed")

    -- Client 0.7.5-beta gives a hand-run script its own scripts/config/<script>/ too.
    local s5 = storage_mod.new(fake_runtime(ROOT .. "/fct-dev"), schema)
    T.assert_eq(s5:_global_path(), ROOT .. "/fct-dev/settings.lua", "test copy: its own folder, nothing added")
    T.assert_eq(s5:_legacy_global_path(), nil, "test copy: no 1.0.0 file to look for")

    local s6 = storage_mod.new(fake_runtime(ROOT .. "/fctx"), schema)
    T.assert_eq(s6:_global_path(), ROOT .. "/fctx/fct/settings.lua", "another script's folder: fct/ added")

    local rt = fake_runtime(ROOT)
    local s4 = storage_mod.new(rt, schema)
    T.assert_eq(s4:_character_path(), nil, "no profile path before a character is known")
    rt.player = { name = "Testchar" }
    T.assert_eq(s4:_character_path(), ROOT .. "/fct/profiles/test_server_testchar.lua")
end

function M.test_migrates_1_0_0_settings_once(T)
    local rt = fake_runtime(ROOT)
    rt.files[ROOT .. "/settings.lua"] = saved("screen")
    local s = storage_mod.new(rt, schema)
    local cfg = s:load()
    T.assert_eq(cfg.anchor_mode, "screen", "old settings read")
    T.assert_true(s:is_dirty(), "queued to be saved at the new place")

    rt.now = 1000
    s:tick(cfg)
    T.assert_eq(rt.files[ROOT .. "/fct/settings.lua"].anchor_mode, "screen", "saved in fct/")
    T.assert_eq(rt.files[ROOT .. "/settings.lua"].anchor_mode, "screen", "old file left alone")

    -- Next start reads the new file, not the old one.
    rt.files[ROOT .. "/settings.lua"].anchor_mode = "world"
    T.assert_eq(storage_mod.new(rt, schema):load().anchor_mode, "screen")
end

function M.test_ignores_another_scripts_settings(T)
    local rt = fake_runtime(ROOT)
    rt.files[ROOT .. "/settings.lua"] = { anchor_mode = "screen", volume = 3 }
    local s = storage_mod.new(rt, schema)
    T.assert_eq(s:load().anchor_mode, "world", "a foreign settings.lua is not FCT's: defaults")
    T.assert_false(s:is_dirty())
end

function M.test_character_profiles_leave_global_alone(T)
    local rt = fake_runtime(ROOT)
    rt.files[ROOT .. "/fct/settings.lua"] = saved("screen", "character")
    rt.files[ROOT .. "/fct/profiles/test_server_alpha.lua"] = saved("world", "character")

    rt.player = { name = "Alpha" }
    local s = storage_mod.new(rt, schema)
    local cfg = s:load()
    T.assert_eq(cfg.anchor_mode, "world", "Alpha's profile")
    T.assert_eq(cfg.profile_mode, "character")

    cfg.anchor_mode = "hybrid"
    s:flush(cfg)
    T.assert_eq(rt.files[ROOT .. "/fct/profiles/test_server_alpha.lua"].anchor_mode, "hybrid", "Alpha saved")
    T.assert_eq(rt.files[ROOT .. "/fct/settings.lua"].anchor_mode, "screen", "global profile untouched")

    -- A change saved after camping to another character still goes to Alpha's profile.
    cfg.anchor_mode = "world"
    rt.player = { name = "Bravo" }
    s:flush(cfg)
    T.assert_eq(rt.files[ROOT .. "/fct/profiles/test_server_alpha.lua"].anchor_mode, "world")
    T.assert_eq(rt.files[ROOT .. "/fct/profiles/test_server_bravo.lua"], nil, "Bravo's profile not written")

    -- Bravo has no profile yet: starts from the global one.
    local bcfg = s:load()
    T.assert_eq(bcfg.anchor_mode, "screen")
    T.assert_eq(bcfg.profile_mode, "character")
end

function M.test_switching_profile_mode(T)
    local rt = fake_runtime(ROOT)
    rt.player = { name = "Alpha" }
    rt.files[ROOT .. "/fct/settings.lua"] = saved("screen", "global")
    local s = storage_mod.new(rt, schema)
    local cfg = s:load()

    cfg = s:set_profile_mode(cfg, "character")
    T.assert_eq(cfg.profile_mode, "character")
    T.assert_eq(cfg.anchor_mode, "screen", "new profile starts from the current settings")
    T.assert_eq(rt.files[ROOT .. "/fct/settings.lua"].profile_mode, "character", "switch recorded")
    T.assert_true(rt.files[ROOT .. "/fct/profiles/test_server_alpha.lua"] ~= nil, "profile created")

    cfg.anchor_mode = "world"
    s:flush(cfg)

    cfg = s:set_profile_mode(cfg, "global")
    T.assert_eq(cfg.profile_mode, "global")
    T.assert_eq(cfg.anchor_mode, "screen", "global settings come back")
    T.assert_eq(rt.files[ROOT .. "/fct/profiles/test_server_alpha.lua"].anchor_mode, "world", "profile kept")

    cfg = s:set_profile_mode(cfg, "character")
    T.assert_eq(cfg.anchor_mode, "world", "existing profile loaded, not overwritten")
end

function M.test_save_failure_reported_once(T)
    local rt = fake_runtime(ROOT)
    rt.pickle_error = "folder full"
    local s = storage_mod.new(rt, schema)
    local cfg = s:load()
    T.assert_false(s:flush(cfg))
    T.assert_false(s:flush(cfg))
    T.assert_eq(#rt.logs, 1, "one warning, not one per save")
    T.assert_true(rt.logs[1]:find("folder full", 1, true) ~= nil)
end

function M.test_debug_flag_is_never_saved(T)
    local rt = fake_runtime(ROOT)
    local s = storage_mod.new(rt, schema)
    local cfg = s:load()
    cfg.debug = true -- /fct debug
    cfg.anchor_mode = "screen"
    s:flush(cfg)
    local file = rt.files[ROOT .. "/fct/settings.lua"]
    T.assert_eq(file.anchor_mode, "screen")
    T.assert_eq(file.debug, nil, "not written")
    T.assert_true(cfg.debug, "the session keeps it")

    rt.files[ROOT .. "/fct/settings.lua"].debug = true -- an older file that has it
    T.assert_false(storage_mod.new(rt, schema):load().debug, "and never read back")
end

return M
