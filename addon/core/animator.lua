-- Frame-rate-independent animation math for floating combat text.

local M = {}

function M.clamp_dt(dt)
    if type(dt) ~= "number" or dt ~= dt then
        return 0
    end
    if dt < 0 then return 0 end
    if dt > 0.1 then return 0.1 end
    return dt
end

-- Computes normalized progress t in [0, 1], alpha, scale, and (dx, dy) offsets.
function M.evaluate(age, duration, is_crit, rise_distance, arc_side, arc_width, crit_scale)
    local dur = math.max(0.1, duration or 1.35)
    local t = age / dur
    if t < 0 then t = 0 end
    if t > 1 then t = 1 end

    -- Smooth ease-out upward drift: y_offset = -rise * (1 - (1 - t)^2)
    local inv = 1.0 - t
    local dy = -(rise_distance or 78) * (1.0 - inv * inv)

    -- Parabolic lateral offset for HUD arc regions.
    local dx = 0
    if arc_side and arc_side ~= 0 and (arc_width or 0) > 0 then
        dx = arc_side * arc_width * math.sin(t * math.pi)
    end

    -- Solid alpha for t <= 0.65, cubic ease-out fade for t > 0.65.
    local alpha = 1.0
    if t > 0.65 then
        local f = (t - 0.65) / 0.35
        if f > 1.0 then f = 1.0 end
        alpha = 1.0 - (f * f * f)
    end

    -- Elastic pop-in scale for critical hits / crippling blows.
    local scale = 1.0
    if is_crit then
        local peak = math.max(1.15, (crit_scale or 1.35) * 1.10)
        local settle = crit_scale or 1.35
        if age < 0.12 then
            local p = age / 0.12
            scale = 1.0 + (peak - 1.0) * p
        elseif age < 0.25 then
            local p = (age - 0.12) / 0.13
            scale = peak + (settle - peak) * p
        else
            scale = settle
        end
    end

    return t, dx, dy, alpha, scale
end

-- Advances a slot by dt seconds. Returns false when the slot has expired.
function M.step(slot, dt, style_cfg)
    local clamped = M.clamp_dt(dt)
    slot.age = slot.age + clamped
    if slot.age >= slot.duration then
        return false
    end

    local _, dx, dy, alpha, scale = M.evaluate(
        slot.age,
        slot.duration,
        slot.is_crit or slot.is_crippling,
        style_cfg.rise_distance,
        slot.arc_side,
        style_cfg.arc_width,
        style_cfg.crit_scale
    )

    slot.x = slot.base_x + dx + (slot.lane or 0) * 24
    slot.y = slot.base_y + dy
    slot.alpha = alpha
    slot.scale = scale
    return true
end

return M
