-- Privacy: what FCT prints never names the computer's account or folders, a settings file that
-- cannot be saved is named without its path, and the settings window never runs a game command.

local redact      = require("core.redact")
local schema      = require("core.config_schema")
local storage_mod = require("adapters.storage")
local config_mod  = require("ui.config_window")
local pool_mod    = require("core.pool")
local guard_mod   = require("core.guard")

local M = {}

-- The account name used below; no output may hold it.
local ACCOUNT = "Someone"

local function assert_clean(T, out, msg)
    T.assert_true(not out:find(ACCOUNT, 1, true), (msg or "redacted") .. ": " .. out)
end

function M.test_paths_start_at_scripts(T)
    local cases = {
        { "C:\\Users\\" .. ACCOUNT .. "\\Games\\hailstone\\scripts\\fct\\ui\\overlay.lua:12: boom",
          "scripts\\fct\\ui\\overlay.lua:12: boom" },
        { "D:/Users/" .. ACCOUNT .. "/My Games/hailstone/scripts/config/fct/settings.lua",
          "scripts/config/fct/settings.lua" },
        { "\\\\nas\\" .. ACCOUNT .. "\\hailstone\\scripts\\fct\\init.lua:3: x",
          "scripts\\fct\\init.lua:3: x" },
        { "...ers\\" .. ACCOUNT .. "\\hailstone\\scripts\\fct\\core\\pool.lua:9: y",
          "scripts\\fct\\core\\pool.lua:9: y" },
        { "/home/" .. ACCOUNT .. "/Games/hailstone/scripts/fct/init.lua:1: z",
          "scripts/fct/init.lua:1: z" },
        { "error in /Users/" .. ACCOUNT .. "/Library/Application Support/Hailstone/scripts/fct/a.lua",
          "error in scripts/fct/a.lua" },
        { "C:\\Users\\" .. ACCOUNT .. "\\Games\\hailstone\\scripts\\lua\\fct\\ui\\overlay.lua:12: boom",
          "scripts\\lua\\fct\\ui\\overlay.lua:12: boom" },
        { "/home/" .. ACCOUNT .. "/Games/hailstone/scripts/lua/fct-dev/init.lua:1: z",
          "scripts/lua/fct-dev/init.lua:1: z" },
    }
    for _, c in ipairs(cases) do
        T.assert_eq(redact.paths(c[1]), c[2], c[1])
    end
end

function M.test_home_folders_become_tilde(T)
    local cases = {
        { "C:\\Users\\" .. ACCOUNT .. "\\Desktop\\x.lua", "~\\Desktop\\x.lua" },
        { "C:\\Users\\SOMEON~1\\AppData\\x", "~\\AppData\\x" },
        { "c:/users/" .. ACCOUNT .. "/x", "~/x" },
        { "/var/home/" .. ACCOUNT .. "/x", "~/x" },
        { "/home/" .. ACCOUNT .. "/x", "~/x" },
        { "/Users/" .. ACCOUNT .. "/x", "~/x" },
        { "/run/media/" .. ACCOUNT .. "/disk/x", "/run/media/~/disk/x" },
    }
    for _, c in ipairs(cases) do
        local out = redact.paths(c[1])
        T.assert_eq(out, c[2], c[1])
        assert_clean(T, out, c[1])
    end
end

function M.test_ordinary_text_is_untouched(T)
    local lines = {
        "Commands: /fct [config|toggle|on|off|mode [world|hybrid|screen]|test]",
        "Anchor mode: world (use /fct mode world|hybrid|screen)",
        "Loaded v1.2.0 (anchor mode: nameplates). Type /fct test to preview.",
        "Parsed outgoing/melee amt=1245 crit=false target=a rat(42)",
    }
    for _, line in ipairs(lines) do
        T.assert_eq(redact.paths(line), line)
    end
    T.assert_eq(redact.paths(nil), "nil", "not a string: printed as Lua would")
end

function M.test_everything_fct_prints_is_redacted(T)
    local runtime = require("adapters.runtime")
    local saved = runtime.mq
    local printed = {}
    runtime.mq = { printf = function(fmt, ...) printed[#printed + 1] = string.format(fmt, ...) end }
    local ok, err = pcall(runtime.log,
        "Error in the overlay: C:\\Users\\" .. ACCOUNT .. "\\hs\\scripts\\fct\\ui\\overlay.lua:5: boom")
    runtime.mq = saved
    T.assert_true(ok, tostring(err))
    T.assert_eq(printed[1], "[FCT] Error in the overlay: scripts\\fct\\ui\\overlay.lua:5: boom")
end

local function failing_storage(err_fn)
    local rt = { logs = {}, player = { name = ACCOUNT }, server = "Some Server" }
    rt.mq = {
        configDir = "C:\\Users\\" .. ACCOUNT .. "\\hs\\scripts\\config",
        pickle = function(path) error(err_fn(path), 0) end,
    }
    rt.loadfile = function() return nil, "no such file" end
    rt.log = function(msg) rt.logs[#rt.logs + 1] = redact.paths(msg) end
    rt.get_time_ms = function() return 0 end
    rt.get_player = function() return rt.player end
    rt.get_server_name = function() return rt.server end
    return rt, storage_mod.new(rt, schema)
end

function M.test_save_failure_names_no_path(T)
    local rt, s = failing_storage(function(path) return "cannot open " .. path .. ": Permission denied" end)
    local cfg = s:load()
    T.assert_false(s:flush(cfg))
    T.assert_eq(#rt.logs, 1)
    T.assert_eq(rt.logs[1],
        "Could not save FCT's settings (cannot open FCT's settings: Permission denied).")
end

function M.test_profile_save_failure_names_no_character(T)
    local rt, s = failing_storage(function(path)
        return "cannot open " .. path:gsub("/", "\\") .. ": disk full" -- another spelling of the path
    end)
    local cfg = s:load()
    cfg.profile_mode = "character"
    T.assert_false(s:flush(cfg))
    T.assert_eq(#rt.logs, 1)
    local line = rt.logs[1]
    T.assert_true(line:find("Could not save this character's FCT profile (", 1, true) == 1, line)
    assert_clean(T, line, "no account or character name")
    T.assert_true(not line:lower():find("some_server", 1, true), "no profile file name: " .. line)
end

function M.test_settings_window_never_runs_game_commands(T)
    local via_cmd = {}
    local rt = { log = function() end, mq = { cmd = function(line) via_cmd[#via_cmd + 1] = line end } }
    local win = config_mod.new(rt, schema, pool_mod.new(10),
        { mode = function() return "hud" end },
        { last_draw_ms = function() return 0 end },
        nil, guard_mod.new(rt.log))
    win:_run("test crit") -- no handler set: nothing runs, and nothing goes to the game's command line
    T.assert_eq(#via_cmd, 0, "mq.cmd never used")
end

return M
