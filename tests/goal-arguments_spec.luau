-- Run with `luau tests/goal-arguments_spec.luau` from the repo root.
local GoalPlan = require("../src/games/calamity/goal-plan")
local Plan = require("../src/games/calamity/decide/goal-arguments")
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

local function reader(goal, change)
	local values = {
		FarmGoal = goal,
		FarmFiller = "quests",
		FarmQueue = { "raid", "jobs", "quests", "raid" },
		FarmQueueOn = { raid = true, quests = true },
		FarmRaidRuns = 2,
		FarmJobWaitEnemies = false,
		FarmAutoVouch = true,
		FarmAutoStats = false,
		FarmAutoAssess = false,
	}
	for key, value in change or {} do
		values[key] = value
	end
	return function(id)
		eq(Settings.schema.byId[id] ~= nil, true, id .. " is a setting")
		eq(values[id] ~= nil, true, id)
		return values[id]
	end
end
local function resolve(goal, change, reroll)
	return Plan.resolve(reader(goal, change), reroll)
end
local function order(...)
	return table.concat(resolve(...).order, " ")
end

test("the queue runs the plan the menu shows, for every goal", function()
	for _, option in Settings.schema.byId.FarmGoal.options do
		if option.key ~= "custom" then
			eq(order(option.key), table.concat(GoalPlan.plan(reader(option.key)), " "), option.key)
			eq(resolve(option.key).reason, if option.key == "off" then "Off" else nil, option.key)
		end
	end
	eq(order("custom"), "raid quests", "an entry given twice runs once")
end)

test("raids are the ones in the settings", function()
	for _, option in Settings.schema.byId.FarmRaidArena.options do
		eq(Raids.byId(option.key).name, option.label, option.key)
	end
end)

test("what runs until the phone rings", function()
	eq(resolve("job", { FarmJobWaitEnemies = true }).arguments.jobs.whileWaiting, true)
	eq(resolve("job").arguments.jobs.whileWaiting, false)
	eq(resolve("grade").arguments.jobs.whileWaiting, false, "a boss is no way to pass the time")
	local on = { raid = true, jobs = true, quests = true }
	eq(resolve("custom", { FarmQueueOn = on }).arguments.jobs.whileWaiting, true)
	eq(resolve("custom", { FarmQueueOn = { raid = true, jobs = true } }).arguments.jobs.whileWaiting, false, "last")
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
	local none = { FarmRaidRuns = 0 }
	eq(resolve("raid", none).arguments.raid.runs, 0, "no limit in the goal")
	eq(resolve("custom", none).arguments.raid.runs, 1, "one raid, then the entries below")
	eq(resolve("custom", { FarmRaidRuns = 0, FarmQueueOn = { raid = true } }).arguments.raid.runs, 0, "nobody to wait for")
end)

test("Reroll supplies its own order and arena", function()
	local plan = resolve("reroll", nil, function()
		return { "raid" }, { raid = { runs = 0, arena = "ton" } }
	end)
	eq(table.concat(plan.order, " "), "raid")
	eq(plan.arguments.raid.arena, "ton")
	eq(resolve("reroll", nil, function()
		return {}
	end).reason, "Reroll has nothing to do now")
end)

test("empty plans say why", function()
	eq(resolve("custom", { FarmQueueOn = {} }).reason, "Your order is empty. Turn on an activity in it")
	eq(resolve("dance").reason, "There is no goal called dance")
end)

test("jobs in the player's order get vouched first, unless turned off", function()
	local jobs = { FarmQueue = { "raid", "jobs" }, FarmQueueOn = { raid = true, jobs = true }, FarmAutoVouch = true }
	eq(table.concat(resolve("custom", jobs).order, " "), "vouch raid jobs")
	jobs.FarmAutoVouch = false
	eq(table.concat(resolve("custom", jobs).order, " "), "raid jobs")
end)

print(string.format("goal-arguments_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("goal-arguments_spec failed", 0)
end
