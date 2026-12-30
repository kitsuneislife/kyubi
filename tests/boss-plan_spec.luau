-- boss-plan spec: run with `luau tests/boss-plan_spec.luau` from the repo root.
local BossPlan = require("../src/games/calamity/decide/boss-plan")
local Settings = require("../src/games/calamity/settings")

local passed, failed = 0, 0
local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end
local function eq(got: any, want: any)
	if got ~= want then
		error(string.format("expected %s, got %s", tostring(want), tostring(got)), 2)
	end
end
local function boss(name: string, extra: any?): any
	local made: any = {
		key = string.lower(name), name = name, level = 40, distance = 100, isUp = true, sealed = false,
		waitSec = 0, payWaitSec = 0, taken = false, asideSec = 0,
	}
	for key, value in extra or {} do
		made[key] = value
	end
	return made
end
local RULES = { level = 48, fullRewardOnly = true, aboveLevel = false }
local ANY_REWARD = { level = 48, fullRewardOnly = false, aboveLevel = false }
local function picked(bosses: any, rules: any): (string?, string)
	local best, why = BossPlan.pick(bosses, rules)
	return best and best.name, why
end

test("a full reward beats a shorter way, then the nearest wins", function()
	local near, far = boss("Near", { payWaitSec = 60, distance = 10 }), boss("Far", { distance = 900 })
	eq(picked({ near, far }, ANY_REWARD), "Far")
	eq(picked({ far, boss("Mid", { distance = 300 }), near }, ANY_REWARD), "Mid")
	eq(picked({ near }, ANY_REWARD), "Near")
	eq(picked({ near }, RULES), nil)
end)

test("each state says its reason", function()
	local function why(extra: any?): string
		local _, text = BossPlan.judge(boss("Choso", extra), RULES)
		return text
	end
	eq(why(), "ready, full reward")
	eq(why({ isUp = false, waitSec = 250 }), "back in 4:10")
	eq(why({ payWaitSec = 749.2 }), "reward in 12:30, skipped")
	eq(why({ level = 55 }), "level 55 advised, you are 48")
	eq(why({ sealed = true, isUp = false }), "someone is fighting it")
	eq(why({ taken = true }), "someone is fighting it")
	eq(why({ asideSec = 5 }), "could not start it, again in 0:05")
	local ready, text = BossPlan.judge({
		key = "x", name = "X", isUp = true, sealed = false, waitSec = 0, payWaitSec = 0, taken = false, asideSec = 0,
	}, RULES)
	eq(ready, false)
	eq(text, "location unknown")
end)

test("an unknown level never blocks, and the switch lifts the gate", function()
	local unknown = boss("Someone New")
	unknown.level = nil
	local ok, text = BossPlan.judge(unknown, RULES)
	eq(ok, true)
	eq(text, "ready, full reward, level unknown")
	local high = boss("Yuta", { level = 55 })
	eq(picked({ high }, RULES), nil)
	eq(picked({ high }, { level = 48, fullRewardOnly = true, aboveLevel = true }), "Yuta")
	eq(picked({ high }, { fullRewardOnly = true, aboveLevel = false }), "Yuta", "own level not known")
end)

test("while nothing is ready it names the boss that opens first", function()
	local _, why = picked({
		boss("Yuta", { level = 55 }), boss("Jogo", { isUp = false, waitSec = 250 }), boss("Hanami", { payWaitSec = 100 }),
	}, RULES)
	eq(why, "Hanami: reward in 1:40, skipped")
	_, why = picked({ boss("Yuta", { level = 55 }) }, RULES)
	eq(why, "Yuta: level 55 advised, you are 48")
	_, why = picked({}, RULES)
	eq(why, "No bosses selected")
	-- A respawn that is near does not hide a reward that is far
	_, why = picked({ boss("Jogo", { isUp = false, waitSec = 10, payWaitSec = 900 }), boss("Choso", { payWaitSec = 100 }) }, RULES)
	eq(why, "Choso: reward in 1:40, skipped")
end)

test("levels: by key or name, never by a shared part, and the same as the menu says", function()
	eq(BossPlan.levelOf("maki", "Maki Zen'in"), 50)
	eq(BossPlan.levelOf("boss_7", "Mei Mei"), 50)
	eq(BossPlan.levelOf("red_oni", "Red Oni"), nil)
	eq(BossPlan.mammothLevel({ "true", "Curse_Spider" }), 32)
	eq(BossPlan.mammothLevel({ "Mammoth" }), nil)
	for _, option in Settings.schema.byId.FarmBossTargets.options do
		local said = nil
		for _, value in option do
			said = said or (type(value) == "string" and tonumber(string.match(value, "^Level (%d+)$")) or nil)
		end
		assert(said, option.key .. " has no level text")
		eq(BossPlan.levelOf(option.key, option.label), said)
	end
end)

print(string.format("boss-plan_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("boss-plan_spec failed")
end
