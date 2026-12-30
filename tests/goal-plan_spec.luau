-- Run with `luau tests/goal-plan_spec.luau` from the repo root.
local Plan = require("../src/games/calamity/decide/goal-plan")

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
		filler = "Side Quests",
		queue = { { id = "raid", on = true }, { id = "job", on = false }, { id = "quests", on = true }, { id = "raid", on = true } },
		raidRuns = 2,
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
	eq(order("Off"), "")
	eq(order("Level Up"), "quests job nearby")
	eq(order("Auto Job"), "job quests")
	eq(order("Auto Grade Up"), "grade")
	eq(order("Auto Raid"), "raid quests")
	eq(order("Farm Bosses"), "boss quests")
	eq(order("Custom"), "raid quests")
	eq(order("Reroll", { reroll = function()
		return { "raid", "nonsense" }
	end }), "raid")
	for _, goal in Plan.GOALS do
		local resolved = plan(goal)
		eq(#resolved.order > 0 or resolved.reason ~= nil, true, goal)
	end
end)

test("the filler is skipped when it is the main activity or None", function()
	eq(order("Auto Job", { filler = "Phone Jobs" }), "job")
	eq(order("Auto Raid", { filler = "None" }), "raid")
end)

test("raid runs are a limit in a goal and a turn in the player's queue", function()
	eq(plan("Auto Raid").arguments.raid.runs, 2)
	eq(plan("Auto Raid").arguments.raid.turn, false)
	eq(plan("Custom").arguments.raid.turn, true)
	eq(plan("Custom", { queue = { { id = "raid", on = true } } }).arguments.raid.turn, false, "alone")
end)

test("empty plans say why", function()
	eq(plan("Custom", { queue = {} }).reason, "Your queue is empty. Turn on an activity in it")
	eq(plan("Reroll").reason, "Reroll Farm has nothing to do now")
	eq(plan("Dance").reason, "There is no goal called Dance")
	eq(Plan.text(plan("Off")), "Off")
	eq(Plan.text(plan("Auto Raid")), "Raids, then Side Quests")
end)

print(string.format("goal-plan_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("goal-plan_spec failed", 0)
end
