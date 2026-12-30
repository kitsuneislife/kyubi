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

local function plan(goal, change)
	local options = {
		filler = "quests",
		queue = { { id = "raid", on = true }, { id = "jobs", on = false }, { id = "quests", on = true }, { id = "raid", on = true } },
		raidRuns = 2,
		waitEnemies = false,
	}
	for key, value in change or {} do
		options[key] = value
	end
	return Plan.resolve(goal, options)
end
local function order(goal, change)
	return table.concat(plan(goal, change).order, " ")
end

test("the plan of every goal", function()
	eq(order("off"), "")
	eq(order("level"), "quests jobs nearby")
	eq(order("job"), "jobs")
	eq(order("grade"), "grade jobs")
	eq(order("raid"), "raid quests")
	eq(order("boss"), "boss quests")
	eq(order("custom"), "raid quests", "an entry given twice runs once")
	eq(order("reroll", { reroll = function()
		return { "raid", "nonsense" }
	end }), "raid")
end)

test("goals, fillers and queue entries are the ones in the settings", function()
	for _, option in Settings.schema.byId.FarmGoal.options do
		eq(plan(option.key, { queue = {} }).reason ~= `There is no goal called {option.key}`, true, option.key)
	end
	for _, option in Settings.activities do
		eq(Plan.ACTIVITIES[option.key], option.label, option.key)
	end
	for _, option in Settings.schema.byId.FarmRaidArena.options do
		eq(Raids.byId(option.key).name, option.label, option.key)
	end
end)

test("the filler only fills raids and bosses, and none adds nothing", function()
	eq(order("raid", { filler = "none" }), "raid")
	eq(order("boss", { filler = "jobs" }), "boss jobs")
	eq(order("job", { filler = "quests" }), "jobs")
end)

test("nearby enemies while waiting for a call come right after the jobs", function()
	eq(order("job", { waitEnemies = true }), "jobs nearby")
	eq(order("level", { waitEnemies = true }), "quests jobs nearby")
	eq(order("raid", { waitEnemies = true }), "raid quests")
end)

test("bounties run once", function()
	local queue = { { id = "quests", on = true }, { id = "bounties", on = true } }
	eq(plan("custom", { queue = queue }).arguments.quests.noBounties, true)
	eq(plan("level").arguments.quests.noBounties, false)
end)

test("raid runs are a limit in a goal and a turn in the player's queue", function()
	eq(plan("raid").arguments.raid.runs, 2)
	eq(plan("raid").arguments.raid.turn, false)
	eq(plan("custom").arguments.raid.turn, true)
	eq(plan("custom", { queue = { { id = "raid", on = true } } }).arguments.raid.turn, false, "alone")
end)

test("empty plans say why", function()
	eq(plan("custom", { queue = {} }).reason, "Your queue is empty. Turn on an activity in it")
	eq(plan("reroll").reason, "Reroll has nothing to do now")
	eq(plan("dance").reason, "There is no goal called dance")
	eq(Plan.text(plan("off")), "Off")
	eq(Plan.text(plan("raid")), "Raids, then Side quests")
end)

print(string.format("goal-plan_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("goal-plan_spec failed", 0)
end
