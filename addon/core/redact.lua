-- Takes the computer's own details out of text FCT prints.
-- FCT's lines show in the chat window (and so in screenshots and streams), and Hailstone copies
-- every chat line into logs/hailstone.log. A file path in an error message would carry the
-- system account name and the folders Hailstone is installed in, so paths are cut down first:
--   <drive>:\Users\<you>\Games\hailstone\scripts\fct\ui\overlay.lua:12: boom  ->  scripts\fct\ui\overlay.lua:12: boom
--   /home/<you>/hailstone/scripts/config/fct/settings.lua                      ->  scripts/config/fct/settings.lua
--   <drive>:\Users\<you>\Desktop\x.lua                                         ->  ~\Desktop\x.lua
-- Zero dependencies on Hailstone or ImGui globals.

local M = {}

-- What a Windows path can hold after its drive: anything but : " < > | ? * and line ends.
local IN_PATH = '[^:\r\n"<>|?*]'
-- One folder's name: the same, and no separator.
local IN_NAME = '[^/\\:\r\n"<>|?*]'

function M.paths(text)
    local s = tostring(text)
    -- Everything before Hailstone's scripts folder, in a Windows path (C:\ or C:/), a network path
    -- (\\server\share), or a path Lua shortened in an error message ("...me\hailstone\scripts\").
    s = s:gsub("%a:[/\\]" .. IN_PATH .. "-[/\\](scripts[/\\])", "%1")
    s = s:gsub("\\\\" .. IN_PATH .. "-[/\\](scripts[/\\])", "%1")
    s = s:gsub("%.%.%." .. IN_PATH .. "-[/\\](scripts[/\\])", "%1")
    -- Home folders still left: Windows (8.3 short names too), Fedora Atomic, Linux, macOS, and
    -- Linux's removable disks, which are mounted under the account's name.
    s = s:gsub("%a:[/\\][Uu][Ss][Ee][Rr][Ss][/\\]" .. IN_NAME .. "+", "~")
    s = s:gsub("/var/home/[^/%s]+", "~")
    s = s:gsub("/home/[^/%s]+", "~")
    s = s:gsub("/Users/[^/%s]+", "~")
    s = s:gsub("/run/media/[^/%s]+", "/run/media/~")
    -- Unix paths, now starting at / or ~/: everything before the scripts folder. Only a path that
    -- starts a word, so "/fct ... scripts/" in a sentence is not taken for one.
    s = (" " .. s):gsub("([%s\"'(=])~?/[^:\r\n\"]-/(scripts/)", "%1%2")
    return s:sub(2)
end

return M
