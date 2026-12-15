-- Pure Lua constants for Hailstone Floating Combat Text (FCT).
-- Zero dependencies on Hailstone or ImGui globals.

local M = {}

M.VERSION = "1.3.0"
M.SCHEMA_VERSION = 1

-- Maximum pre-allocated pool slots. Never exceeded at runtime.
M.MAX_POOL_CAPACITY = 128

-- Hailstone built-in font indices (src/ui/imgui_layer.cpp):
-- PushFont(5) = regular sans UI font; PushChatFont(6) = bold sans chat font.
M.FONT_NORMAL_INDEX = 5
M.FONT_CRIT_CHAT_INDEX = 6

M.DIRECTIONS = {
    OUTGOING = "outgoing",
    INCOMING = "incoming",
    PET      = "pet",
    OTHER    = "other",
}

M.CATEGORIES = {
    MELEE  = "melee",
    SPELL  = "spell",
    DOT    = "dot",
    HEAL   = "heal",
    HOT    = "hot",
    AVOID  = "avoid",
    RESIST = "resist",
    ABSORB = "absorb",
    ENV    = "env",
}

M.SUBKINDS = {
    MISS         = "miss",
    DODGE        = "dodge",
    PARRY        = "parry",
    RIPOSTE      = "riposte",
    BLOCK        = "block",
    INVULN       = "invuln",
    RUNE         = "rune",
    RESIST       = "resist",
    RAMPAGE      = "rampage",
    WILD_RAMPAGE = "wild_rampage",
    DAMAGE_SHIELD = "damage_shield",
    -- Environmental and damage-shield damage on you: the client prints no amount for these.
    FALL         = "fall",
    DROWN        = "drown",
    SUFFOCATE    = "suffocate",
    BURNING      = "burning", -- lava
    BURNED       = "burned",  -- a fire damage shield
    THORNS       = "thorns",
    TORMENTED    = "tormented",
    CHILLED      = "chilled",
    FREEZING     = "freezing",
    TRAP         = "trap",
}

local DS_SUBKINDS = {
    [M.SUBKINDS.DAMAGE_SHIELD] = true,
    [M.SUBKINDS.BURNED]        = true,
    [M.SUBKINDS.THORNS]        = true,
    [M.SUBKINDS.TORMENTED]     = true,
    [M.SUBKINDS.CHILLED]       = true,
    [M.SUBKINDS.FREEZING]      = true,
}

function M.is_ds_subkind(subkind)
    return subkind ~= nil and DS_SUBKINDS[subkind] == true
end

-- Priority weights for pool eviction when active count hits max_active.
-- Higher priority survives over lower priority.
M.PRIORITIES = {
    CRIT          = 4,
    INCOMING_CORE = 3,
    OUTGOING_CORE = 2,
    LOW           = 1,
}

M.ANCHOR_MODES = {
    HYBRID = "hybrid",
    WORLD  = "world",
    SCREEN = "screen",
}

M.OUTLINE_STYLES = {
    OUTLINE4 = "outline4",
    OUTLINE8 = "outline8",
    SHADOW   = "shadow",
    NONE     = "none",
}

M.NUMBER_FORMATS = {
    COMMA   = "comma",
    COMPACT = "compact",
    PLAIN   = "plain",
}

M.PALETTES = {
    default = {
        outgoing_melee  = { 0.96, 0.96, 0.96 }, -- #F5F5F5
        outgoing_spell  = { 1.00, 0.82, 0.30 }, -- #FFD24C
        outgoing_dot    = { 1.00, 0.62, 0.27 }, -- #FF9E44
        outgoing_crit   = { 1.00, 0.94, 0.40 }, -- #FFF066
        outgoing_pet    = { 0.50, 0.85, 0.75 }, -- #7FD8BE
        incoming_melee  = { 1.00, 0.30, 0.30 }, -- #FF4D4D
        incoming_spell  = { 1.00, 0.36, 0.36 }, -- #FF5C5C
        incoming_dot    = { 0.95, 0.42, 0.32 }, -- #F26B52
        incoming_crit   = { 1.00, 0.12, 0.35 }, -- #FF1F5A
        heal            = { 0.30, 0.88, 0.48 }, -- #4CE07A
        hot             = { 0.55, 0.94, 0.71 }, -- #8CF0B5
        avoid           = { 0.72, 0.76, 0.80 }, -- #B8C2CC
        resist          = { 0.72, 0.76, 0.80 }, -- #B8C2CC
        absorb          = { 0.40, 0.85, 1.00 }, -- #66D9FF
        env             = { 1.00, 0.45, 0.25 }, -- #FF7340
    },
    colorblind = {
        outgoing_melee  = { 0.96, 0.96, 0.96 }, -- White
        outgoing_spell  = { 0.90, 0.62, 0.00 }, -- Okabe-Ito Orange
        outgoing_dot    = { 0.95, 0.75, 0.25 }, -- Warm Amber
        outgoing_crit   = { 0.80, 0.47, 0.65 }, -- Okabe-Ito Reddish Purple
        outgoing_pet    = { 0.35, 0.70, 0.90 }, -- Sky Blue
        incoming_melee  = { 0.84, 0.37, 0.00 }, -- Vermilion
        incoming_spell  = { 0.88, 0.44, 0.10 },
        incoming_dot    = { 0.80, 0.40, 0.15 },
        incoming_crit   = { 0.95, 0.25, 0.55 }, -- Vivid Magenta
        heal            = { 0.00, 0.62, 0.45 }, -- Bluish Green
        hot             = { 0.35, 0.82, 0.68 },
        avoid           = { 0.75, 0.78, 0.82 },
        resist          = { 0.75, 0.78, 0.82 },
        absorb          = { 0.35, 0.70, 0.90 }, -- Sky Blue
        env             = { 0.84, 0.37, 0.00 },
    },
}

function M.compute_priority(ev)
    if ev.is_crit or ev.is_crippling then
        return M.PRIORITIES.CRIT
    end
    if ev.direction == M.DIRECTIONS.INCOMING then
        if ev.category == M.CATEGORIES.AVOID or ev.category == M.CATEGORIES.RESIST then
            return M.PRIORITIES.LOW
        end
        return M.PRIORITIES.INCOMING_CORE
    end
    if ev.direction == M.DIRECTIONS.OUTGOING then
        if ev.category == M.CATEGORIES.MELEE or ev.category == M.CATEGORIES.SPELL or ev.category == M.CATEGORIES.HEAL then
            return M.PRIORITIES.OUTGOING_CORE
        end
        return M.PRIORITIES.LOW
    end
    return M.PRIORITIES.LOW
end

return M
