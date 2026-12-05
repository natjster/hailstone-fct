local layout = require("core.layout")

local M = {}

function M.test_collision_solver_prevents_overlap(T)
    local items = {
        { anchor_key = "spawn:5", seq = 1, _draw_x = 500, _draw_y = 300, _draw_size = 20 },
        { anchor_key = "spawn:5", seq = 2, _draw_x = 502, _draw_y = 302, _draw_size = 20 },
        { anchor_key = "spawn:5", seq = 3, _draw_x = 500, _draw_y = 304, _draw_size = 20 },
    }

    layout.resolve(items)

    -- Newest (seq 3) stays at 304; older items pushed upward with at least 20*1.05 = 21px gap.
    T.assert_near(items[3]._draw_y, 304, 1e-4, "newest stays at anchor")
    T.assert_true((items[3]._draw_y - items[2]._draw_y) >= 20.9, "seq 2 separated from seq 3")
    T.assert_true((items[2]._draw_y - items[1]._draw_y) >= 20.9, "seq 1 separated from seq 2")
end

return M
