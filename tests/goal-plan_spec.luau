-- Run with `luau tests/goal-plan_spec.luau` from the repo root.
local Plan = require("../src/games/calamity/decide/goal-plan")
local Raids = require("../src/games/calamity/decide/raid-list")
local Settings = require("../src/games/calamity/settings")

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

local function resolve(goal, change, reroll)
	local values = {
		FarmGoal = goal,
		FarmFiller = "quests",
		FarmQueue = { "raid", "jobs", "quests", "raid" },
		FarmQueueOn = { raid = true, quests = true },
		FarmRaidRuns = 2,
		FarmJobWaitEnemies = false,
		FarmAutoVouch = true,
	}
	for key, value in change or {} do
		values[key] = value
	end
	return Plan.resolve(function(id)
		eq(Settings.schema.byId[id] ~= nil, true, id .. " is a setting")
		eq(values[id] ~= nil, true, id)
		return values[id]
	end, reroll)
end
local function order(goal, change, reroll)
	return table.concat(resolve(goal, change, reroll).order, " ")
end

test("the plan of every goal", function()
	eq(order("off"), "")
	eq(order("level"), "grade quests jobs nearby")
	eq(order("job"), "grade jobs")
	eq(order("grade"), "grade jobs boss")
	eq(order("raid"), "raid quests")
	eq(order("boss"), "boss quests")
	eq(order("reroll"), "quests raid")
	eq(order("custom"), "raid quests", "an entry given twice runs once")
end)

test("goals, activities and raids are the ones in the settings", function()
	for _, option in Settings.schema.byId.FarmGoal.options do
		eq(resolve(option.key).reason ~= `There is no goal called {option.key}`, true, option.key)
	end
	for _, option in Settings.activities do
		eq(Plan.ACTIVITIES[option.key], option.label, option.key)
	end
	for _, option in Settings.schema.byId.FarmRaidArena.options do
		eq(Raids.byId(option.key).name, option.label, option.key)
	end
end)

test("the filler only fills raids and bosses, and none adds nothing", function()
	eq(order("raid", { FarmFiller = "none" }), "raid")
	eq(order("boss", { FarmFiller = "jobs" }), "boss jobs")
	eq(order("job", { FarmFiller = "jobs" }), "grade jobs")
end)

test("a player who asks for vouches himself has no grade step outside the grade goal", function()
	eq(order("job", { FarmAutoVouch = false }), "jobs")
	eq(order("grade", { FarmAutoVouch = false }), "grade jobs boss")
	eq(resolve("job").arguments.grade.vouchOnly, true)
	eq(resolve("grade").arguments.grade.vouchOnly, false)
end)

test("what runs until the phone rings", function()
	eq(order("job", { FarmJobWaitEnemies = true }), "grade jobs nearby")
	eq(resolve("job", { FarmJobWaitEnemies = true }).arguments.jobs.whileWaiting, true)
	eq(resolve("job").arguments.jobs.whileWaiting, false)
	eq(resolve("grade").arguments.jobs.whileWaiting, false, "a boss is no way to pass the time")
	eq(resolve("level").arguments.jobs.whileWaiting, true)
	eq(order("raid", { FarmJobWaitEnemies = true }), "raid quests")
end)

test("bounties run once", function()
	local own = { FarmQueue = { "quests", "bounties" }, FarmQueueOn = { quests = true, bounties = true } }
	eq(resolve("custom", own).arguments.quests.noBounties, true)
	eq(resolve("level").arguments.quests.noBounties, false)
end)

test("raid runs are a limit in a goal and a turn in the player's order", function()
	eq(resolve("raid").arguments.raid.runs, 2)
	eq(resolve("raid").arguments.raid.turn, false)
	eq(resolve("custom").arguments.raid.turn, true)
	eq(resolve("custom", { FarmQueueOn = { raid = true } }).arguments.raid.turn, false, "alone")
end)

test("Reroll supplies its own order and arena", function()
	local plan = resolve("reroll", nil, function()
		return { "raid", "nonsense" }, { raid = { runs = 0, arena = "ton" } }
	end)
	eq(table.concat(plan.order, " "), "raid")
	eq(plan.arguments.raid.arena, "ton")
	eq(resolve("reroll", nil, function()
		return {}
	end).reason, "Reroll has nothing to do now")
end)

test("empty plans say why, and the menu reads the same plan", function()
	eq(resolve("custom", { FarmQueueOn = {} }).reason, "Your order is empty. Turn on an activity in it")
	eq(resolve("dance").reason, "There is no goal called dance")
	eq(Plan.text(resolve("off")), "Off")
	eq(Plan.text(resolve("raid")), "Raids, then Side quests")
	eq(Plan.plan(function()
		return "custom"
	end), nil)
	eq(#Plan.plan(function()
		return "off"
	end), 0)
end)

print(string.format("goal-plan_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("goal-plan_spec failed", 0)
end
