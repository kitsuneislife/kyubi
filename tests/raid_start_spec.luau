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

test("three requests, then the raid is set aside for two minutes", function()
	local attempts = RaidStart.newAttempts("pit")
	local asked = {}
	local now = 100
	while not RaidStart.asideReason(attempts, now) and now < 200 do
		if RaidStart.mayAsk(attempts, now) then
			table.insert(asked, now)
		end
		now += 0.5
	end
	eq(table.concat(asked, ","), "100,104,109")
	eq(RaidStart.asideReason(attempts, 124), "Raid did not start, next try in 120 s")
	eq(RaidStart.asideReason(attempts, 244), nil)
	eq(RaidStart.mayAsk(attempts, 244), true)
end)

test("requests of an earlier attempt are forgotten", function()
	local attempts = RaidStart.newAttempts("pit")
	RaidStart.mayAsk(attempts, 100)
	RaidStart.mayAsk(attempts, 104)
	RaidStart.mayAsk(attempts, 109)
	eq(RaidStart.mayAsk(attempts, 500), true)
	eq(attempts.tries, 1)
end)

test("a missing entrance gets time to load, then the raid is set aside", function()
	local attempts = RaidStart.newAttempts("pit")
	eq(RaidStart.waitForEntrance(attempts, 100), true)
	eq(RaidStart.waitForEntrance(attempts, 105), true)
	eq(RaidStart.waitForEntrance(attempts, 106), false)
	eq(RaidStart.asideReason(attempts, 106), "Raid entrance not found, next try in 120 s")
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("raid start spec failed")
end
