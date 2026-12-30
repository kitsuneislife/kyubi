-- escort_rules spec: run with `luau tests/escort_rules_spec.luau` from the repo root.
local EscortRules = require("../src/games/calamity/farm/escort-rules")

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
local function eq(got, want)
	if got ~= want then
		error(string.format("expected %s, got %s", tostring(want), tostring(got)), 2)
	end
end

test("only an escort of our own run counts", function()
	eq(EscortRules.isOwn(7, nil, 7), true)
	eq(EscortRules.isOwn(nil, 7, 7), true)
	eq(EscortRules.isOwn(8, 8, 7), false)
	eq(EscortRules.isOwn(nil, nil, 7), false)
	eq(EscortRules.isOwn(true, "7", 7), false)
end)

test("an ally left behind is fetched, at the exit too", function()
	for _, atExit in { false, true } do
		eq(EscortRules.isBehind(60, false, atExit), true)
		eq(EscortRules.move(60, true, 0, atExit), "wait")
		eq(EscortRules.move(60, true, 9, atExit), "fetch")
		eq(EscortRules.move(120, true, 0, atExit), "fetch")
	end
end)

test("the exit needs the ally closer than the walk does", function()
	eq(EscortRules.isBehind(30, false, false), false)
	eq(EscortRules.isBehind(30, false, true), true)
	eq(EscortRules.isBehind(30, true, false), true)
	eq(EscortRules.isBehind(20, true, true), false)
	eq(EscortRules.move(20, false, 0, true), "leave")
	eq(EscortRules.move(20, false, 0, false), "lead")
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("escort rules spec failed")
end
