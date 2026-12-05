-- Zero-dependency Lua unit test runner for hailstone-fct.
-- Prepend addon/ to package.path so `require("core....")` works identically to Hailstone.

package.path = "./addon/?.lua;./addon/?/init.lua;./tests/?.lua;" .. package.path

local total_passed = 0
local total_failed = 0

local T = {}

function T.assert_eq(actual, expected, msg)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", msg or "assert_eq", tostring(expected), tostring(actual)), 2)
    end
end

function T.assert_true(val, msg)
    if not val then
        error(msg or "assert_true failed", 2)
    end
end

function T.assert_false(val, msg)
    if val then
        error(msg or "assert_false failed", 2)
    end
end

function T.assert_near(actual, expected, eps, msg)
    eps = eps or 1e-4
    if type(actual) ~= "number" or math.abs(actual - expected) > eps then
        error(string.format("%s: expected ~%s, got %s", msg or "assert_near", tostring(expected), tostring(actual)), 2)
    end
end

local suites = {
    "test_config_schema",
    "test_pool_and_animator",
    "test_parser",
    "test_events_adapter",
    "test_entity_resolver",
    "test_anchors",
    "test_storage",
    "test_ui_guard",
    "test_init_flow",
    "test_aggregator",
    "test_layout",
    "test_privacy",
}

for _, suite_name in ipairs(suites) do
    local ok_mod, mod = pcall(require, suite_name)
    if ok_mod and type(mod) == "table" then
        print("== Suite: " .. suite_name .. " ==")
        for name, fn in pairs(mod) do
            if type(fn) == "function" then
                local ok, err = pcall(fn, T)
                if ok then
                    total_passed = total_passed + 1
                else
                    total_failed = total_failed + 1
                    print("  FAIL " .. name .. ": " .. tostring(err))
                end
            end
        end
    else
        -- During Phase 1, Phase 2 test files do not exist yet; skip missing suites gracefully
        -- only if the module file is not found.
        if tostring(mod):find("module '" .. suite_name .. "' not found", 1, true) then
            -- skip not-yet-implemented phase suite
        else
            total_failed = total_failed + 1
            print("FAIL loading " .. suite_name .. ": " .. tostring(mod))
        end
    end
end

print(string.format("Summary: %d passed, %d failed", total_passed, total_failed))
if total_failed > 0 then
    error("Test suite failed")
end
