-- Number and event text formatting for FCT.

local constants = require("core.constants")

local M = {}

local SUBKIND_LABELS = {
    [constants.SUBKINDS.MISS]         = "MISS",
    [constants.SUBKINDS.DODGE]        = "DODGE",
    [constants.SUBKINDS.PARRY]        = "PARRY",
    [constants.SUBKINDS.RIPOSTE]      = "RIPOSTE",
    [constants.SUBKINDS.BLOCK]        = "BLOCK",
    [constants.SUBKINDS.INVULN]       = "INVULN",
    [constants.SUBKINDS.RESIST]       = "RESIST",
    [constants.SUBKINDS.RUNE]         = "ABSORB",
    [constants.SUBKINDS.FALL]         = "FALL",
    [constants.SUBKINDS.DROWN]        = "DROWNING",
    [constants.SUBKINDS.SUFFOCATE]    = "SUFFOCATING",
    [constants.SUBKINDS.BURNING]      = "BURNING",
    [constants.SUBKINDS.BURNED]       = "BURNED",
    [constants.SUBKINDS.THORNS]       = "THORNS",
    [constants.SUBKINDS.TORMENTED]    = "TORMENTED",
    [constants.SUBKINDS.CHILLED]      = "CHILLED",
    [constants.SUBKINDS.FREEZING]     = "FREEZING",
    [constants.SUBKINDS.TRAP]         = "TRAP",
}

function M.format_number(n, mode)
    local num = math.floor(tonumber(n) or 0)
    if num < 0 then num = 0 end

    if mode == constants.NUMBER_FORMATS.PLAIN then
        return tostring(num)
    elseif mode == constants.NUMBER_FORMATS.COMPACT then
        -- From 999,950 up, one decimal of thousands would round to "1000.0k".
        if num >= 999950 then
            return string.format("%.1fM", num / 1000000)
        elseif num >= 1000 then
            return string.format("%.1fk", num / 1000)
        end
        return tostring(num)
    end

    -- Default: "comma" thousands separator.
    local s = tostring(num)
    local formatted = s
    local k
    while true do
        formatted, k = string.gsub(formatted, "^(-?%d+)(%d%d%d)", "%1,%2")
        if k == 0 then break end
    end
    return formatted
end

function M.format_event(ev, style_cfg, hit_count)
    local fmt_mode = (style_cfg and style_cfg.number_format) or constants.NUMBER_FORMATS.COMMA
    local crit_tag = (style_cfg and style_cfg.crit_tag) or "!"
    local show_spell = style_cfg and style_cfg.show_spell_tag

    local text
    if ev.category == constants.CATEGORIES.AVOID or ev.category == constants.CATEGORIES.RESIST then
        text = SUBKIND_LABELS[ev.subkind] or "MISS"
    elseif ev.category == constants.CATEGORIES.ENV and (ev.amount or 0) <= 0 then
        -- The client prints no amount for falling, drowning, lava or damage shields: a word, not "0".
        text = SUBKIND_LABELS[ev.subkind] or "OUCH"
    elseif ev.category == constants.CATEGORIES.ABSORB then
        if (ev.amount or 0) > 0 then
            text = "ABSORB " .. M.format_number(ev.amount, fmt_mode)
        else
            text = "ABSORB"
        end
    else
        local num_str = M.format_number(ev.amount or 0, fmt_mode)
        if ev.category == constants.CATEGORIES.HEAL or ev.category == constants.CATEGORIES.HOT then
            text = "+" .. num_str
        else
            text = num_str
        end
        if ev.is_crit or ev.is_crippling then
            text = text .. crit_tag
        end
    end

    if (hit_count or 1) > 1 then
        text = text .. string.format(" (x%d)", hit_count)
    end

    if show_spell and ev.spell_name and ev.spell_name ~= "" then
        text = text .. " [" .. ev.spell_name .. "]"
    end

    return text
end

return M
