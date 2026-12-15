-- Tabbed Dear ImGui configuration window for Hailstone FCT (`/fct`, `/fct config`).

local constants = require("core.constants")
local guard_mod = require("core.guard")
local formatter = require("core.formatter")

local M = {}

local ConfigWindow = {}
ConfigWindow.__index = ConfigWindow

local ANCHOR_LABELS = { "world", "hybrid", "screen" }
local ANCHOR_HELP = {
    world  = "3D: hits on you over your character, your hits over the mob.",
    hybrid = "Your hits over the mob; hits on you in the screen columns.",
    screen = "Everything in fixed screen columns.",
}
local OUTLINE_LABELS = { "outline4", "outline8", "shadow", "none" }
local NUMBER_LABELS = { "comma", "compact", "plain" }

local CATEGORY_LIST = {
    { key = "outgoing_melee", label = "Outgoing Melee" },
    { key = "outgoing_spell", label = "Outgoing Spells" },
    { key = "outgoing_dot",   label = "Outgoing DoTs" },
    { key = "outgoing_crit",  label = "Outgoing Crits" },
    { key = "outgoing_pet",   label = "Pet Damage" },
    { key = "incoming_melee", label = "Incoming Melee" },
    { key = "incoming_spell", label = "Incoming Spells" },
    { key = "incoming_dot",   label = "Incoming DoTs" },
    { key = "incoming_crit",  label = "Incoming Crits" },
    { key = "heal",           label = "Direct Heals" },
    { key = "hot",            label = "Heals Over Time" },
    { key = "avoid",          label = "Miss / Dodge / Parry" },
    { key = "resist",         label = "Spell Resists" },
    { key = "absorb",         label = "Runes / Absorbs" },
    { key = "env",            label = "Environmental" },
}

function M.new(runtime, config_schema, pool, anchors, overlay, storage, guard)
    return setmetatable({
        _rt             = runtime,
        _guard          = guard or guard_mod.new(runtime.log),
        _schema         = config_schema,
        _pool           = pool,
        _anchors        = anchors,
        _overlay        = overlay,
        _storage        = storage,
        _open           = false,
        _confirm_reset  = false,
        _command        = nil, -- FCT's own /fct handler (set_command_handler)
    }, ConfigWindow)
end

-- The Test buttons run FCT's own /fct handler directly, never through the game's command line:
-- FCT does not ask for the permission to run game commands, and a script put in by hand would
-- have it. tools/privacy_audit.sh keeps it that way.
function ConfigWindow:set_command_handler(fn)
    self._command = fn
end

function ConfigWindow:_run(args)
    if self._command then
        self._command(args)
    end
end

function ConfigWindow:toggle()
    self._open = not self._open
end

function ConfigWindow:is_open()
    return self._open
end

local function combo_items(options, idx)
    for i, v in ipairs(options) do
        if ImGui.Selectable(v, i == idx) then
            return v, true
        end
    end
    return nil, false
end

local function combo_enum(label, current, options)
    local idx = 1
    for i, v in ipairs(options) do
        if v == current then
            idx = i
            break
        end
    end
    if ImGui.BeginCombo(label, options[idx]) then
        local picked, changed = guard_mod.closing(ImGui.EndCombo, combo_items, options, idx)
        if changed then
            return picked, true
        end
    end
    return current, false
end

-- The "Min" slider steps through these, from 0 to the settings' own limit of 10,000,000. A plain
-- 0..5000 slider could not reach most of the range the settings allow (Hailstone has no InputInt).
local MIN_STEPS = { 0, 10, 25, 50, 100, 250, 500, 1000, 2500, 5000, 10000, 25000, 50000, 100000,
                    250000, 500000, 1000000, 2500000, 5000000, 10000000 }

-- The step at or just below `amount`.
local function min_step_index(amount)
    local idx = 1
    for i = 1, #MIN_STEPS do
        if MIN_STEPS[i] <= amount then idx = i end
    end
    return idx
end

-- Width and height of `text` in the current font (a line's height is the font size); nil when the
-- binding cannot measure it.
local function measure(text)
    if ui and ui.CalcTextSize then
        local ok, w, h = pcall(ui.CalcTextSize, text)
        if ok and type(w) == "table" then w, h = w.x or w[1], w.y or w[2] end
        if ok and type(w) == "number" then return w, h end
    end
    return nil
end

-- How much bigger the UI font is than ImGui's default 13 px, for pixel offsets such as SameLine.
-- Measured from the font itself; 1 if it cannot be measured.
local function ui_scale()
    local _, h = measure("M")
    if type(h) == "number" and h > 0 then
        return math.max(0.75, math.min(4, h / 13))
    end
    return 1
end

-- The room left on the current line, in pixels; nil when the binding cannot say.
local function avail_width()
    if ui and ui.GetContentRegionAvail then
        local ok, w = pcall(ui.GetContentRegionAvail)
        if ok and type(w) == "table" then w = w.x or w[1] end
        if ok and type(w) == "number" and w > 0 then return w end
    end
    return nil
end

-- Where a line starts inside the window (its left padding), in SameLine's terms.
local function line_start_x()
    if ui and ui.GetCursorPos then
        local ok, x = pcall(ui.GetCursorPos)
        if ok and type(x) == "table" then x = x.x or x[1] end
        if ok and type(x) == "number" then return x end
    end
    return 8 -- ImGui's default window padding
end

-- The Categories columns, [x] Name | colour | Min slider "Min", laid out once a frame.
local cols = { color_x = 0, color_w = 0, min_x = 0, min_w = 0 }
local widest_name, widest_at_h = nil, nil -- the widest name, and the font height it was measured at

-- Lays the columns out in the room the window has now, so all of them follow its width: the names
-- get what the widest one needs, and the colour and Min columns share the rest, 3 to 2. The colour
-- picker used to take ImGui's default width (a share of the window) while the Min slider stayed
-- at a fixed place and size, so resizing the window ran the two into each other.
-- When the binding cannot give the window's width: 1.1.0's fixed columns.
local function layout_columns(scale)
    local avail = avail_width()
    if not avail then
        cols.color_x, cols.color_w = 200 * scale, 130 * scale
        cols.min_x, cols.min_w = 340 * scale, 110 * scale
        return cols
    end

    local _, font_h = measure("M")
    font_h = (type(font_h) == "number" and font_h > 0) and font_h or 13 * scale
    if widest_at_h ~= font_h then
        widest_name, widest_at_h = 0, font_h
        for i = 1, #CATEGORY_LIST do
            local w = measure(CATEGORY_LIST[i].label)
            if not w then
                widest_name = nil
                break
            end
            if w > widest_name then widest_name = w end
        end
    end

    local gap = 12 * scale
    local names_w = 200 * scale
    if widest_name then
        -- The checkbox is a square one frame high (the font plus its padding), then a small space.
        names_w = font_h + 6 * scale + 4 * scale + widest_name + gap
    end
    local min_label = (measure("Min") or 22 * scale) + 4 * scale
    local share = avail - names_w - gap - min_label
    local color_w = math.max(110 * scale, share * 0.6)
    local min_w = math.max(60 * scale, share - color_w)

    local x0 = line_start_x()
    cols.color_x, cols.color_w = x0 + names_w, color_w
    cols.min_x, cols.min_w = x0 + names_w + color_w + gap, min_w
    return cols
end

-- One row of the Categories tab, in the columns layout_columns gave. Returns true when something
-- changed.
local function category_row(entry, c, col)
    local dirty = false
    local c_en, ch_c = ImGui.Checkbox(entry.label, c.enabled)
    if ch_c then
        c.enabled = c_en
        dirty = true
    end
    ImGui.SameLine(col.color_x)
    if ui and ui.ColorEdit3 then
        ImGui.SetNextItemWidth(col.color_w)
        local nr, ng, nb, ch_col = ui.ColorEdit3("##col", c.color[1], c.color[2], c.color[3])
        if ch_col then
            c.color[1], c.color[2], c.color[3] = nr, ng, nb
            dirty = true
        end
    end
    ImGui.SameLine(col.min_x)
    ImGui.SetNextItemWidth(col.min_w)
    local idx = min_step_index(c.min_amount)
    local new_idx, ch_min = ImGui.SliderInt("Min", idx, 1, #MIN_STEPS,
        c.min_amount == 0 and "any" or ("min " .. formatter.format_number(c.min_amount)))
    if ch_min and new_idx ~= idx then
        c.min_amount = MIN_STEPS[math.max(1, math.min(#MIN_STEPS, new_idx))]
        dirty = true
    end
    return dirty
end

function ConfigWindow:_tab_general(cfg)
    local dirty = false
    local en, ch_en = ImGui.Checkbox("Enable Floating Combat Text", cfg.enabled)
    if ch_en then
        cfg.enabled = en
        if not en then self._pool:clear() end
        dirty = true
    end

    local new_mode, ch_mode = combo_enum("Anchor Mode", cfg.anchor_mode, ANCHOR_LABELS)
    if ch_mode then
        cfg.anchor_mode = new_mode
        dirty = true
    end
    ImGui.TextDisabled(ANCHOR_HELP[cfg.anchor_mode] or "")
    ImGui.TextDisabled("Active anchor provider: " .. self._anchors:mode())

    local above, ch_ab = ImGui.Checkbox("Draw Above UI Windows", cfg.draw_above_ui)
    if ch_ab then
        cfg.draw_above_ui = above
        dirty = true
    end

    ImGui.Separator()
    ImGui.Text("HUD Arc Positions (Normalized 0.05 - 0.95)")
    local inc_x, ch_ix = ImGui.SliderFloat("Incoming Damage X", cfg.hud_regions.incoming_damage.x, 0.05, 0.95, "%.2f")
    local inc_y, ch_iy = ImGui.SliderFloat("Incoming Damage Y", cfg.hud_regions.incoming_damage.y, 0.05, 0.95, "%.2f")
    if ch_ix or ch_iy then
        cfg.hud_regions.incoming_damage.x = inc_x
        cfg.hud_regions.incoming_damage.y = inc_y
        dirty = true
    end

    local heal_x, ch_hx = ImGui.SliderFloat("Incoming Heal X", cfg.hud_regions.incoming_heal.x, 0.05, 0.95, "%.2f")
    local heal_y, ch_hy = ImGui.SliderFloat("Incoming Heal Y", cfg.hud_regions.incoming_heal.y, 0.05, 0.95, "%.2f")
    if ch_hx or ch_hy then
        cfg.hud_regions.incoming_heal.x = heal_x
        cfg.hud_regions.incoming_heal.y = heal_y
        dirty = true
    end

    ImGui.Text("Over You (3D, when your own name is not shown)")
    local you_x, ch_yx = ImGui.SliderFloat("Over You X", cfg.hud_regions.over_you.x, 0.05, 0.95, "%.2f")
    local you_y, ch_yy = ImGui.SliderFloat("Over You Y", cfg.hud_regions.over_you.y, 0.05, 0.95, "%.2f")
    if ch_yx or ch_yy then
        cfg.hud_regions.over_you.x = you_x
        cfg.hud_regions.over_you.y = you_y
        dirty = true
    end

    ImGui.Separator()
    if ImGui.Button("Test Burst") then
        self:_run("test")
    end
    ImGui.SameLine()
    if ImGui.Button("Test Crit") then
        self:_run("test crit")
    end
    ImGui.SameLine()
    if ImGui.Button("Test Raid") then
        self:_run("test raid")
    end
    return cfg, dirty
end

function ConfigWindow:_tab_categories(cfg)
    local dirty = false
    if not cfg.chat_filter_hint_dismissed then
        ImGui.TextWrapped("Tip: EQ built-in Chat Filters (Melee Hits/Misses) must remain unhidden for chat-based FCT categories to appear.")
        if ImGui.SmallButton("Dismiss Hint") then
            cfg.chat_filter_hint_dismissed = true
            dirty = true
        end
        ImGui.Separator()
    end

    if ImGui.Button("Default Palette") then
        self._schema.apply_palette_preset(cfg, "default")
        dirty = true
    end
    ImGui.SameLine()
    if ImGui.Button("Colorblind-Safe Palette") then
        self._schema.apply_palette_preset(cfg, "colorblind")
        dirty = true
    end
    ImGui.Separator()

    local col = layout_columns(ui_scale()) -- here, where the first row starts
    for _, entry in ipairs(CATEGORY_LIST) do
        local c = cfg.categories[entry.key]
        if c then
            ImGui.PushID(entry.key)
            if guard_mod.closing(ImGui.PopID, category_row, entry, c, col) then
                dirty = true
            end
        end
    end
    return cfg, dirty
end

function ConfigWindow:_tab_style(cfg)
    local dirty = false
    local s = cfg.style
    local fsize, ch_fs = ImGui.SliderInt("Base Font Size (px)", s.base_font_size, 12, 48)
    if ch_fs then s.base_font_size = fsize; dirty = true end

    local cscale, ch_cs = ImGui.SliderFloat("Crit Scale Multiplier", s.crit_scale, 1.0, 2.2, "%.2f")
    if ch_cs then s.crit_scale = cscale; dirty = true end

    local outl, ch_out = combo_enum("Outline Style", s.outline_style, OUTLINE_LABELS)
    if ch_out then s.outline_style = outl; dirty = true end

    local dur, ch_dur = ImGui.SliderFloat("Duration (sec)", s.duration, 0.4, 4.0, "%.2f")
    if ch_dur then s.duration = dur; dirty = true end

    local rise, ch_r = ImGui.SliderInt("Rise Distance (px)", s.rise_distance, 10, 260)
    if ch_r then s.rise_distance = rise; dirty = true end

    local arcw, ch_aw = ImGui.SliderInt("HUD Arc Width (px)", s.arc_width, 0, 180)
    if ch_aw then s.arc_width = arcw; dirty = true end

    local nfmt, ch_nf = combo_enum("Number Format", s.number_format, NUMBER_LABELS)
    if ch_nf then s.number_format = nfmt; dirty = true end

    local stag, ch_st = ImGui.Checkbox("Show Spell Name Tag", s.show_spell_tag)
    if ch_st then s.show_spell_tag = stag; dirty = true end

    local dstag, ch_ds = ImGui.Checkbox("Show Damage Shield Tag [Damage Shield]", s.show_ds_tag)
    if ch_ds then s.show_ds_tag = dstag; dirty = true end
    return cfg, dirty
end

function ConfigWindow:_tab_performance(cfg)
    local dirty = false
    local perf = cfg.performance
    local max_a, ch_ma = ImGui.SliderInt("Max Active Numbers", perf.max_active, 10, constants.MAX_POOL_CAPACITY)
    if ch_ma then
        perf.max_active = max_a
        self._pool:set_max_active(max_a)
        dirty = true
    end

    local mw, ch_mw = ImGui.SliderInt("Direct Hit Merge Window (ms)", perf.merge_window_ms, 0, 1000)
    if ch_mw then perf.merge_window_ms = mw; dirty = true end

    local dmw, ch_dmw = ImGui.SliderInt("DoT/HoT/Pet Merge Window (ms)", perf.dot_hot_merge_window_ms, 0, 1500)
    if ch_dmw then perf.dot_hot_merge_window_ms = dmw; dirty = true end

    local rat, ch_rat = ImGui.Checkbox("Raid Auto-Throttle", perf.raid_auto_throttle)
    if ch_rat then perf.raid_auto_throttle = rat; dirty = true end

    local rth, ch_rth = ImGui.SliderInt("Raid Throttle Threshold", perf.raid_threshold, 10, constants.MAX_POOL_CAPACITY)
    if ch_rth then perf.raid_threshold = rth; dirty = true end

    ImGui.Separator()
    local stats = self._pool:stats()
    ImGui.Text(string.format("Active: %d / %d  |  Evicted: %d  |  Dropped: %d  |  Total Spawned: %d",
        stats.active, stats.max_active, stats.evicted, stats.dropped or 0, stats.total_spawned))
    ImGui.Text(string.format("Overlay Frame Cost: %.3f ms", self._overlay:last_draw_ms()))
    return cfg, dirty
end

function ConfigWindow:_tab_profiles(cfg)
    local dirty = false
    local is_char = (cfg.profile_mode == "character")
    local new_char, ch_pm = ImGui.Checkbox("Use Per-Character Profile", is_char)
    if ch_pm then
        local mode = new_char and "character" or "global"
        if self._storage then
            -- Loads this character's profile (or the global one back) instead of
            -- copying the current settings over it.
            cfg = self._storage:set_profile_mode(cfg, mode)
            self._pool:set_max_active(cfg.performance.max_active)
        else
            cfg.profile_mode = mode
        end
    end
    ImGui.TextDisabled("Saved in FCT's own folder inside mq.configDir (kept across add-on updates).")

    ImGui.Separator()
    if ImGui.Button("Save Now") and self._storage then
        self._storage:flush(cfg)
    end
    ImGui.SameLine()
    if not self._confirm_reset then
        if ImGui.Button("Reset to Defaults") then
            self._confirm_reset = true
        end
    else
        if ImGui.Button("Confirm Reset") then
            -- Resets this profile's settings; the per-character switch stays as it is.
            local mode = cfg.profile_mode
            cfg = self._schema.defaults()
            cfg.profile_mode = mode
            self._pool:set_max_active(cfg.performance.max_active)
            if self._storage then
                self._storage:flush(cfg)
            end
            self._confirm_reset = false
        end
        ImGui.SameLine()
        if ImGui.Button("Cancel") then
            self._confirm_reset = false
        end
    end
    return cfg, dirty
end

-- Each tab draws under its own pcall between BeginTabItem and EndTabItem: a broken widget logs
-- one error and leaves that tab short, instead of stopping FCT.
local TABS = {
    { label = "General",        method = "_tab_general" },
    { label = "Categories",     method = "_tab_categories" },
    { label = "Style & Motion", method = "_tab_style" },
    { label = "Performance",    method = "_tab_performance" },
    { label = "Profiles",       method = "_tab_profiles" },
}

function ConfigWindow:render(cfg)
    if not self._open then
        return cfg
    end

    ImGui.SetNextWindowSize(520, 440, ImGuiCond.FirstUseEver)
    -- MacroQuest order, which Hailstone's ImGui.Begin follows: (still open, draw contents). The X
    -- clears the first; collapsing clears only the second.
    local open, visible = ImGui.Begin("Floating Combat Text (FCT)", self._open)
    self._open = open ~= false

    if visible then
        local ok, new_cfg = pcall(self._draw_tabs, self, cfg)
        if ok then
            cfg = new_cfg
        else
            self._guard:report("the settings window", new_cfg)
        end
    end
    ImGui.End()

    return cfg
end

function ConfigWindow:_draw_tabs(cfg)
    local dirty = false
    if ImGui.BeginTabBar("fct_tabs") then
        for i = 1, #TABS do
            local tab = TABS[i]
            if ImGui.BeginTabItem(tab.label) then
                local ok, new_cfg, changed = pcall(self[tab.method], self, cfg)
                if ok then
                    cfg = new_cfg
                    dirty = dirty or changed
                else
                    self._guard:report("the settings window's " .. tab.label .. " tab", new_cfg)
                    pcall(ImGui.TextDisabled, "Part of this tab failed to draw; the FCT log has the error.")
                end
                ImGui.EndTabItem()
            end
        end
        ImGui.EndTabBar()
    end

    if dirty and self._storage then
        self._storage:mark_dirty()
    end
    return cfg
end

return M
