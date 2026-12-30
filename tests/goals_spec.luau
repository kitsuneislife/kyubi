-- Run with `luau tests/goals_spec.luau` from the repo root.
local Arbiter = require("../src/core/arbiter")
local Machine = require("../src/core/state-machine")
local Goals = require("../src/games/calamity/activities/goals")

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

local TICK = 0.1

local function setup(settings)
	local world = { now = 100, ran = {}, settings = settings or {}, ready = {}, committed = nil, level = 10, fighting = false,
		attacker = false, defended = 0, writes = 0, runs = 0, text = {} }
	local defaults = { FarmGoal = "off", FarmFiller = "none", FarmQueue = {}, FarmQueueOn = {}, FarmRaidRuns = 1,
		FarmAutoVouch = true, FarmAutoStats = false, FarmAutoAssess = false, FarmJobWaitEnemies = false }
	for key, value in defaults do
		if world.settings[key] == nil then
			world.settings[key] = value
		end
	end
	local function activity(id)
		local one = { id = id, name = id }
		function one:ready()
			local ready = world.ready[id]
			if ready == nil then
				return true
			end
			return ready, if ready then nil else "not now"
		end
		if id == "raid" or id == "jobs" then
			function one:busy()
				return world.committed == id
			end
		end
		function one:newRun()
			world.newRuns = (world.newRuns or 0) + 1
		end
		function one:start()
			world.started = id
		end
		function one:stop(why)
			world.stopped, world.stopWhy = id, why
		end
		function one:step()
			world.ran[id] = (world.ran[id] or 0) + 1
			world.last = id
			return world.result or { phase = "running", state = "x", text = "Doing " .. id }
		end
		if id == "raid" or id == "jobs" then
			function one:committed()
				return world.committed == id
			end
			function one:setArguments(arguments)
				one.arguments = arguments
			end
		end
		if id == "raid" then
			function one:newTurn()
				world.turns = (world.turns or 0) + 1
			end
		end
		if id == "jobs" then
			function one:playing()
				return world.committed == id and not world.ringing
			end
			function one:answer()
				world.answered = true
			end
		end
		if id == "quests" or id == "boss" then
			function one:try()
				return world.ready[id .. ".try"] ~= false, "no quest is open"
			end
		end
		return one
	end
	world.list = {}
	for _, id in { "vouch", "stats", "assess", "jobs", "raid", "boss", "quests", "bounties", "grounds", "nearby" } do
		table.insert(world.list, activity(id))
	end
	world.services = {
		clock = function()
			return world.now
		end,
		get = function(id)
			return world.settings[id]
		end,
		activities = world.list,
		level = function()
			return world.level
		end,
		hands = {
			fighting = function()
				return world.fighting
			end,
			defend = function()
				if world.attacker then
					world.defended += 1
				end
				return world.attacker, "Fighting back"
			end,
			stay = function() end,
		},
	}
	world.goals = Goals.new(world.services)
	function world.run(seconds)
		for _ = 1, math.max(1, math.floor(seconds / TICK + 0.5)) do
			world.now += TICK
			world.goals:step(TICK)
		end
		return world.goals:status()
	end
	return world
end

test("a goal read from a file waits for start", function()
	local world = setup({ FarmGoal = "raid" })
	world.run(5)
	eq(next(world.ran), nil)
	eq(world.goals:status().state, "off")
	world.goals:start()
	world.run(1)
	eq(world.last, "raid")
end)

test("each goal runs its first entry that can", function()
	for goal, first in { job = "jobs", raid = "raid", boss = "boss", level = "quests" } do
		local world = setup({ FarmGoal = goal })
		world.ready.vouch = false
		world.goals:start()
		eq(world.run(2).activity, first, goal)
	end
	local world = setup({ FarmGoal = "grade" })
	world.ready.vouch, world.ready.stats, world.ready.assess = false, false, false
	world.goals:start()
	eq(world.run(2).activity, "jobs")
end)

test("an old loop with nothing to do gives the next entry the same tick", function()
	local world = setup({ FarmGoal = "custom", FarmQueue = { "quests", "nearby" }, FarmQueueOn = { quests = true, nearby = true } })
	world.ready["quests.try"] = false
	world.goals:start()
	local status = world.run(0.1)
	eq(status.activity, "nearby")
	eq(string.find(status.note, "no quest is open", 1, true) ~= nil, true, status.note)
	world.ready["quests.try"] = true
	eq(world.run(7).activity, "quests")
end)

test("a raid outside the plan is only defended", function()
	local world = setup({ FarmGoal = "job" })
	world.ready.vouch = false
	world.goals:start()
	world.run(1)
	world.committed, world.attacker = "raid", true
	local before = world.ran.jobs
	eq(world.run(1).state, "blocked")
	eq(world.ran.raid, nil)
	eq(world.ran.jobs, before)
	eq(world.defended > 5, true)
end)

test("a new goal takes over after the raid; off at once", function()
	local world = setup({ FarmGoal = "raid" })
	world.goals:start()
	world.run(1)
	world.committed = "raid"
	world.run(1)
	world.settings.FarmGoal = "boss"
	local status = world.run(1)
	eq(status.state, "finishing")
	eq(status.activity, "raid")
	world.committed = nil
	eq(world.run(3).activity, "boss")
	world.settings.FarmGoal = "off"
	eq(world.run(0.1).state, "off")
	eq(world.stopped, "boss")
end)

test("a limit reached in a raid ends after it", function()
	local world = setup({ FarmGoal = "raid", FarmStopMinutes = 1 })
	world.goals:start()
	world.run(30)
	world.committed = "raid"
	eq(world.run(40).state, "finishing")
	world.committed = nil
	local status = world.run(0.2)
	eq(status.state, "off")
	eq(status.text, "Finished: 1 minutes are over")
	eq(world.goals:running(), false)
end)

test("the minutes start over with a new goal", function()
	local world = setup({ FarmGoal = "raid", FarmStopMinutes = 1 })
	world.goals:start()
	world.run(40)
	world.settings.FarmGoal = "boss"
	eq(world.run(40).state, "running")
	eq(world.run(25).text, "Finished: 1 minutes are over")
end)

test("the status carries what only the player can solve, when the plan meets it", function()
	local world = setup({ FarmGoal = "job", FarmAutoVouch = false })
	local need = { kind = "vouch", text = "Needs a vouch" }
	world.list[1].needs = function()
		return need
	end
	world.goals:start()
	eq(world.run(0.2).needs, need, "jobs need the phone")
	need = { kind = "assessment", text = "Take it" }
	eq(world.run(0.2).needs, nil, "not what the goal is about")
	world.settings.FarmGoal = "grade"
	eq(world.run(0.2).needs, need)
	world.settings.FarmGoal = "boss"
	eq(world.run(0.2).needs, nil)
	world.list[5].needs = function()
		return { kind = "level", text = "Ton Room needs level 40" }
	end
	world.settings.FarmGoal = "raid"
	eq(world.run(0.2).needs.kind, "level")
	world.goals:stop()
	eq(world.goals:status().needs, nil)
end)

test("raids do not starve the entry below", function()
	local world = setup({ FarmGoal = "custom", FarmQueue = { "raid", "boss" }, FarmQueueOn = { raid = true, boss = true } })
	world.goals:start()
	world.run(1)
	eq(world.last, "raid")
	world.ready.raid = false
	world.run(2)
	eq(world.last, "boss")
	eq(world.turns, nil)
	world.fighting = true
	world.run(2)
	world.fighting = false
	world.run(0.2)
	eq(world.turns, 1, "a boss down gives the raids their turn")
end)

test("an activity set aside is not asked again for that long", function()
	local world = setup({ FarmGoal = "custom", FarmQueue = { "raid", "nearby" }, FarmQueueOn = { raid = true, nearby = true } })
	world.goals:start()
	world.result = { phase = "setAside", state = "SetAside", text = "x", why = "Raid entrance not found", secondsLeft = 120 }
	world.run(0.1)
	world.result = nil
	local status = world.run(2)
	eq(status.activity, "nearby")
	eq(string.find(status.note, "Raid entrance not found", 1, true) ~= nil, true, status.note)
	eq(world.run(125).activity, "raid")
end)

test("nothing to run: says why and fights back", function()
	local world = setup({ FarmGoal = "custom" })
	world.goals:start()
	eq(world.run(0.2).text, "Your order is empty. Turn on an activity in it")
	world.attacker = true
	eq(world.run(0.2).text, "Fighting back")
end)

test("with nothing to run the text names the goal's own entry, not a helper beside it", function()
	local world = setup({ FarmGoal = "job" })
	world.ready.vouch, world.ready.stats, world.ready.jobs = false, false, false
	world.goals:start()
	local text = world.run(0.2).text
	eq(string.find(text, "Get vouched", 1, true), nil, text)
	eq(string.sub(text, 1, 8), "Waiting:", text)
end)

test("a call outside the plan does not stop the goal, the job itself does", function()
	local world = setup({ FarmGoal = "boss" })
	world.goals:start()
	world.run(1)
	world.committed, world.ringing = "jobs", true
	eq(world.run(1).activity, "boss")
	world.ringing = false
	eq(world.run(1).state, "blocked")
end)

test("a goal changed midway starts with clean records", function()
	local world = setup({ FarmGoal = "job" })
	world.goals:start()
	world.run(1)
	local before = world.newRuns
	world.settings.FarmGoal = "raid"
	world.run(1)
	eq(world.newRuns, before * 2)
end)

test("two activities with one id are refused", function()
	local world = setup()
	table.insert(world.list, world.list[1])
	eq((pcall(Goals.new, world.services)), false)
end)

test("no goal ever writes a setting", function()
	for _, goal in { "off", "level", "job", "grade", "raid", "boss", "custom" } do
		local world = setup({ FarmGoal = goal })
		local locked = table.freeze(world.settings)
		world.goals:start()
		world.run(100)
		eq(locked.FarmGoal, goal)
	end
end)

test("a quest that needs a raid puts one before the quests, for one run", function()
	local world = setup({ FarmGoal = "custom", FarmQueue = { "quests" }, FarmQueueOn = { quests = true } })
	world.services.questNeedsRaid = function()
		return world.needsRaid == true
	end
	world.goals:start()
	eq(world.run(1).activity, "quests")
	eq(world.goals:wants("raid"), false)
	world.needsRaid = true
	eq(world.run(2).activity, "raid")
	eq(world.goals:wants("raid"), true)
	world.goals:stop("Off")
	eq(world.goals:wants("raid"), false, "stopped")
end)

test("a raid the plan drops is finished, not only defended", function()
	local world = setup({ FarmGoal = "custom", FarmQueue = { "raid", "nearby" }, FarmQueueOn = { raid = true, nearby = true } })
	world.goals:start()
	world.committed = "raid"
	world.run(1)
	world.settings.FarmQueueOn = { nearby = true }
	local status = world.run(2)
	eq(status.state, "finishing")
	eq(status.activity, "raid")
	world.committed = nil
	eq(world.run(2).activity, "nearby")
end)

print(`{passed} passed, {failed} failed`)
if failed > 0 then
	error("specs failed", 0)
end
