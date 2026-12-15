-- Thin, capability-safe wrappers around Hailstone and MQ Lua APIs.

local redact = require("core.redact")

local M = {}

local ok_mq, mq_mod = pcall(require, "mq")
local ok_hs, hs_mod = pcall(require, "hailstone")

M.mq = ok_mq and mq_mod or nil
M.hs = ok_hs and hs_mod or nil

-- Everything FCT says goes through here. It reaches the chat window and Hailstone's log, so file
-- paths lose the folders that say whose computer this is (core/redact.lua).
function M.log(msg)
    local line = "[FCT] " .. redact.paths(msg)
    if M.mq and M.mq.printf then
        pcall(M.mq.printf, "%s", line)
    else
        print(line)
    end
end

function M.get_time_ms()
    if M.mq and M.mq.gettime then
        local ok, t = pcall(M.mq.gettime)
        if ok and type(t) == "number" then
            return t
        end
    end
    return math.floor(os.clock() * 1000)
end

function M.get_ui_time()
    if ui and ui.GetTime then
        local ok, t = pcall(ui.GetTime)
        if ok and type(t) == "number" then
            return t
        end
    end
    return os.clock()
end

function M.get_player()
    if M.hs and M.hs.player then
        local ok, p = pcall(M.hs.player)
        if ok then return p end
    end
    return nil
end

function M.is_in_game()
    local p = M.get_player()
    if not p then return false end
    if p.in_zone ~= nil then
        return p.in_zone == true
    end
    return p.game_state == 5
end

function M.get_spawn(id)
    if not id or id == 0 then return nil end
    if M.hs and M.hs.spawn then
        local ok, s = pcall(M.hs.spawn, id)
        if ok then return s end
    end
    return nil
end

function M.get_spawns()
    if M.hs and M.hs.spawns then
        local ok, list = pcall(M.hs.spawns)
        if ok and type(list) == "table" then
            return list
        end
    end
    return {}
end

function M.get_xtarget(index)
    if M.hs and M.hs.xtarget then
        local ok, xt = pcall(M.hs.xtarget, index)
        if ok then return xt end
    end
    return nil
end

function M.get_server_name()
    if M.hs and M.hs.server then
        local ok, s = pcall(M.hs.server)
        if ok and type(s) == "table" then
            return s.short_name or s.name or s.world or "default"
        elseif ok and type(s) == "string" then
            return s
        end
    end
    return "default"
end

function M.get_viewport_size()
    if ui and ui.GetIO then
        local ok, view = pcall(ui.GetIO)
        if ok and type(view) == "table" and view.width and view.height then
            return view.width, view.height, view.uiScale or 1.0, view.fps or 60
        end
    end
    return 1920, 1080, 1.0, 60
end

return M
