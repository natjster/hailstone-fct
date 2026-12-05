-- Deterministic O(K log K) per-anchor anti-overlap collision solver.

local M = {}

-- Per-anchor lists, kept between frames so a frame allocates nothing once they exist.
-- buckets[key] = { n = count this frame, max = entries filled last time, [1..n] = items }
local buckets = {}
local bucket_count = 0
local used_keys = {}
local MAX_BUCKETS = 256 -- anchor keys include spawn ids; start over rather than grow forever

local function newer_first(a, b)
    return (a.seq or 0) > (b.seq or 0)
end

-- Adjusts `_draw_y` of active draw_items grouped by `anchor_key` so overlapping
-- numbers are pushed cleanly upward without iterative physics loops.
function M.resolve(draw_items)
    if not draw_items or #draw_items <= 1 then
        return
    end

    if bucket_count > MAX_BUCKETS then
        buckets, bucket_count = {}, 0
    end

    local n_used = 0
    for i = 1, #draw_items do
        local item = draw_items[i]
        local key = item.anchor_key or "global"
        local b = buckets[key]
        if not b then
            b = { n = 0, max = 0 }
            buckets[key] = b
            bucket_count = bucket_count + 1
        end
        if b.n == 0 then
            n_used = n_used + 1
            used_keys[n_used] = key
        end
        b.n = b.n + 1
        b[b.n] = item
    end

    for u = 1, n_used do
        local list = buckets[used_keys[u]]
        local n = list.n
        for k = n + 1, list.max do
            list[k] = nil -- last frame's leftovers, so the sort sees exactly this frame's items
        end
        list.max = n
        list.n = 0

        if n > 1 then
            -- Sort newest-to-oldest (largest seq first) so newest stays closest to origin
            -- and older numbers are pushed upward.
            table.sort(list, newer_first)

            for i = 2, n do
                local cur = list[i]
                local cur_h = (cur._draw_size or 20) * 1.05
                local cur_x = cur._draw_x or cur.x or 0
                for j = 1, i - 1 do
                    local newer = list[j]
                    local newer_x = newer._draw_x or newer.x or 0
                    -- Only separate if horizontally close enough to overlap.
                    if math.abs(cur_x - newer_x) < 72 then
                        local newer_y = newer._draw_y or newer.y or 0
                        local cur_y = cur._draw_y or cur.y or 0
                        local min_gap = math.max(cur_h, (newer._draw_size or 20) * 1.05)
                        if math.abs(cur_y - newer_y) < min_gap then
                            cur._draw_y = newer_y - min_gap
                        end
                    end
                end
            end
        end
        used_keys[u] = nil
    end
end

return M
