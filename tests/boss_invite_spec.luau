-- boss_invite spec: run with `luau tests/boss_invite_spec.luau` from the repo root.
local BossInvite = require("../src/games/calamity/farm/boss-invite")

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

test("an invitation is accepted at the chosen boss only", function()
	eq(BossInvite.accepts(100, 101, false), true)
	eq(BossInvite.accepts(100, 106, false), false)
	eq(BossInvite.accepts(nil, 101, false), false)
end)

test("a job or raid is never left for one", function()
	eq(BossInvite.accepts(100, 101, true), false)
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("boss invite spec failed")
end
