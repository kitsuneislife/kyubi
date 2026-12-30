-- raid_start spec: run with `luau tests/raid_start_spec.luau` from the repo root.
local RaidStart = require("../src/games/calamity/farm/raid-start")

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

test("the chosen raid is the one entered", function()
	eq(RaidStart.chosen("Disciplinary Pit (Endless)", 1), "pit")
	eq(RaidStart.chosen("Cursed Warehouse", 1), "vault")
	eq(RaidStart.chosen("Ton Room", 40), "ton")
end)

test("a raid that can't be entered is refused with a reason, never swapped", function()
	local id, reason = RaidStart.chosen("Ton Room", 39)
	eq(id, nil)
	eq(reason, "Ton Room needs level 40")
	id, reason = RaidStart.chosen(nil, 60)
	eq(id, nil)
	eq(reason, "No raid chosen")
end)

test("another raid's entrance is not ours", function()
	eq(RaidStart.isEntranceOf("Pit", "pit"), true)
	eq(RaidStart.isEntranceOf("vault", "pit"), false)
	eq(RaidStart.isEntranceOf(nil, "pit"), false)
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("raid start spec failed")
end
