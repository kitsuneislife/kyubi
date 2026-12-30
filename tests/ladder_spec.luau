-- Run with `luau tests/ladder_spec.luau` from the repo root.
local Ladder = require("../src/core/ladder")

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

test("rungs are listed once, best first, with names", function()
	eq(#Ladder.RUNGS, 10)
	for index, rung in Ladder.RUNGS do
		eq(rung.id, index - 1)
		assert(rung.name ~= "" and Ladder.nameOf(rung.id) == rung.name)
	end
	eq(Ladder.nameOf(10), nil)
end)

test("only rungs 1 to 9 can be claimed", function()
	for _, rung in Ladder.RUNGS do
		eq(Ladder.isClaimable(rung.id), rung.id ~= Ladder.GATE)
	end
	eq(Ladder.isClaimable(10), false)
	eq(Ladder.isClaimable(1.5), false)
end)

test("resources are the nine of the standard, without repeats", function()
	eq(#Ladder.RESOURCES, 9)
	local seen = {}
	for _, resource in Ladder.RESOURCES do
		assert(not seen[resource], resource)
		seen[resource] = true
		assert(Ladder.isResource(resource))
	end
	eq(Ladder.isResource("legs"), false)
end)

print(string.format("ladder_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("ladder_spec failed", 0)
end
