local schema = require("core.config_schema")
local constants = require("core.constants")

local M = {}

function M.test_defaults_and_clamping(T)
    local cfg = schema.merge_and_validate({
        enabled = false,
        anchor_mode = "invalid_mode",
        style = {
            base_font_size = 999,
            crit_scale = 0.2,
            outline_style = "bogus",
            duration = 100,
        },
        performance = {
            max_active = 9999,
            merge_window_ms = -50,
        },
        categories = {
            outgoing_melee = { enabled = false, min_amount = -10, color = { 2.0, -1.0, 0.5 } },
        },
    })

    T.assert_false(cfg.enabled, "enabled preserved")
    T.assert_eq(cfg.anchor_mode, "world", "invalid anchor_mode falls back to the 3D default")
    T.assert_eq(cfg.style.base_font_size, 48, "font size clamped to 48")
    T.assert_near(cfg.style.crit_scale, 1.0, 1e-4, "crit_scale clamped to 1.0")
    T.assert_eq(cfg.style.outline_style, "outline4", "invalid outline falls back")
    T.assert_near(cfg.style.duration, 4.0, 1e-4, "duration clamped to 4.0")
    T.assert_eq(cfg.performance.max_active, constants.MAX_POOL_CAPACITY, "max_active clamped to 128")
    T.assert_eq(cfg.performance.merge_window_ms, 0, "negative merge window clamped to 0")
    T.assert_false(cfg.categories.outgoing_melee.enabled, "category enabled preserved")
    T.assert_eq(cfg.categories.outgoing_melee.min_amount, 0, "min_amount clamped to 0")
    T.assert_near(cfg.categories.outgoing_melee.color[1], 1.0, 1e-4, "color r clamped")
    T.assert_near(cfg.categories.outgoing_melee.color[2], 0.0, 1e-4, "color g clamped")
    T.assert_near(cfg.categories.outgoing_melee.color[3], 0.5, 1e-4, "color b preserved")
end

function M.test_palette_preset(T)
    local cfg = schema.defaults()
    T.assert_true(schema.apply_palette_preset(cfg, "colorblind"), "colorblind preset applied")
    T.assert_eq(cfg.palette_preset, "colorblind")
    T.assert_near(cfg.categories.heal.color[1], 0.00, 1e-4, "colorblind heal r")
    T.assert_near(cfg.categories.heal.color[2], 0.62, 1e-4, "colorblind heal g")
end

return M
