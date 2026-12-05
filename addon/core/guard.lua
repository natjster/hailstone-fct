-- Keeps one failing piece of drawing code from stopping the whole add-on.
-- Hailstone ends a script whose ImGui callback raises an error, so the overlay and settings
-- window run their drawing through these helpers and report each distinct error once.

local M = {}

local Guard = {}
Guard.__index = Guard

local MAX_REPORTS = 8 -- distinct errors logged per session; later ones are counted only

function M.new(log)
    return setmetatable({
        _log     = log or function() end,
        _seen    = {},
        _reports = 0,
        _errors  = 0,
    }, Guard)
end

-- Logs `err` the first time it is seen for `where`; repeats of it are only counted.
function Guard:report(where, err)
    self._errors = self._errors + 1
    local msg = tostring(err)
    local key = where .. "\n" .. msg
    if self._seen[key] or self._reports >= MAX_REPORTS then
        return
    end
    self._seen[key] = true
    self._reports = self._reports + 1
    self._log(string.format("Error in %s (FCT keeps running; further repeats are not logged): %s", where, msg))
end

-- Calls fn(...) and reports an error instead of raising it. Returns ok, then fn's first two results.
function Guard:call(where, fn, ...)
    local ok, a, b = pcall(fn, ...)
    if not ok then
        self:report(where, a)
        return false
    end
    return true, a, b
end

function Guard:error_count()
    return self._errors
end

-- Calls fn(...), then always close(), then re-raises fn's error if it had one. Use it between an
-- ImGui Push/Begin and its Pop/End so an error inside cannot leave the pair unbalanced.
function M.closing(close, fn, ...)
    local ok, a, b = pcall(fn, ...)
    close()
    if not ok then
        error(a, 0)
    end
    return a, b
end

return M
