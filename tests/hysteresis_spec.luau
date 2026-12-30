-- Run with `luau tests/hysteresis_spec.luau` from the repo root.
local Hysteresis = require("../src/core/hysteresis")

local passed, failed = 0, 0
local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end
local function eq(actual, expected, what)
	if actual ~= expected then
		error(`{what or "value"}: expected {tostring(expected)}, got {tostring(actual)}`, 2)
	end
end

test("latch enters and leaves at different limits", function()
	eq(Hysteresis.latch(false, 36, 35, 70), false)
	eq(Hysteresis.latch(false, 35, 35, 70), true)
	eq(Hysteresis.latch(true, 69, 35, 70), true)
	eq(Hysteresis.latch(true, 70, 35, 70), false)
end)

test("noise around one limit does not flip the latch", function()
	local active, flips = false, 0
	for step = 1, 100 do
		local nextActive = Hysteresis.latch(active, if step % 2 == 0 then 34 else 37, 35, 70)
		if nextActive ~= active then
			flips += 1
		end
		active = nextActive
	end
	eq(flips, 1)
end)

test("an unreadable value changes nothing", function()
	eq(Hysteresis.latch(true, 0 / 0, 35, 70), true)
	eq(Hysteresis.latch(false, 0 / 0, 35, 70), false)
end)

test("a target is kept until gone or another is 25% better", function()
	eq(Hysteresis.shouldSwitch(100, 124), false)
	eq(Hysteresis.shouldSwitch(100, 125), true)
	eq(Hysteresis.shouldSwitch(nil, 1), true)
	eq(Hysteresis.shouldSwitch(nil, 1, true), true)
	eq(Hysteresis.shouldSwitch(10, 20, true), false, "a distance or HP: lower is better")
	eq(Hysteresis.shouldSwitch(10, 8.5, true), false)
	eq(Hysteresis.shouldSwitch(10, 8, true), true)
end)

test("a value that is bad when high latches the other way round", function()
	eq(Hysteresis.latch(false, 7, 8, 3), false)
	eq(Hysteresis.latch(false, 8, 8, 3), true)
	eq(Hysteresis.latch(true, 4, 8, 3), true)
	eq(Hysteresis.latch(true, 3, 8, 3), false)
	eq(Hysteresis.latch(true, 0 / 0, 8, 3), true)
	eq(Hysteresis.latch(false, 0 / 0, 8, 3), false)
end)

print(string.format("hysteresis_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("hysteresis_spec failed", 0)
end
