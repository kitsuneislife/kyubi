-- defaults spec: run with `luau tests/defaults_spec.luau` from the repo root.
local loadConfig = require("../src/games/calamity/config")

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

local ctx = { ENV = {} }
loadConfig(ctx)
local S = ctx.S

test("what can get an account punished or touches players is off", function()
	eq(S.parry.parryPlayers, false)
	eq(S.farm.instaKill, false)
	eq(S.move.travelMode, "Fly")
end)

test("nothing acts on a fresh start", function()
	for _, name in {
		"enabled", "autoBoss", "autoRaid", "autoPhoneJobs", "autoClanQuests", "autoStats", "autoFood",
		"rerollFarm", "rerollReincarnate",
	} do
		eq(S.farm[name] == true, false)
	end
	eq(S.parry.enabled, false)
	for _, name in { "flyEnabled", "noclipEnabled", "speedEnabled" } do
		eq(S.move[name] == true, false)
	end
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("defaults spec failed")
end
