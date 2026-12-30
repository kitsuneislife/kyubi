-- Run with `luau tests/auto_raid_spec.luau` from the repo root.
local Arbiter = require("../src/core/arbiter")
local Machine = require("../src/core/state-machine")
local AutoRaid = require("../src/games/calamity/activities/auto-raid")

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

local function setup()
	local world = { now = 100, did = {}, status = nil, travel = "moving", ring = nil, ringGap = 100, foes = {}, votes = 0,
		settings = { FarmRaidArena = "pit", FarmRaidGrade = "auto" }, live = { state = "", wave = 0 } }
	world.me = { life = "a", character = "a", at = 0, health = 100, level = 50, inCombat = false }
	local function did(name)
		world.did[name] = (world.did[name] or 0) + 1
	end
	world.auto = AutoRaid.new({
		arbiter = Arbiter.new({
			clock = function()
				return world.now
			end,
			gate = function()
				return true
			end,
		}),
		hands = {
			me = function()
				return world.me
			end,
			gap = function()
				return 0
			end,
			go = function(goal)
				did("go")
				world.went = goal
				return world.travel, "Going to " .. goal.label
			end,
			stay = function()
				did("stay")
			end,
			fight = function(foe)
				did("fight")
				world.fought = foe.key
				return not foe.lost, "Fighting " .. foe.key
			end,
			defend = function()
				did("defend")
				return world.attacker == true
			end,
			press = function()
				did("press")
			end,
		},
		prompts = {
			busy = function()
				return false
			end,
			release = function() end,
		},
		raid = {
			anchors = { pit = 1, vault = 2, ton = 3 },
			gradeLabels = { auto = "Auto Match My Power" },
			id = function()
				return world.id
			end,
			live = function()
				return { state = world.live.state, wave = world.live.wave, of = world.live.of, left = world.live.left,
					votes = world.votes, votesNeed = 1 }
			end,
			down = function()
				return world.down == true
			end,
			mateDown = function()
				return false
			end,
			zone = function(_id, _from, loose)
				if world.similar and not loose then
					return nil, math.huge, world.seen
				end
				return world.ring, world.ringGap, world.seen
			end,
			grade = function()
				return "Grade 2", 3
			end,
			beginStart = function(index)
				did("begin")
				world.index = index
			end,
			stepStart = function() end,
			endStart = function()
				did("end")
			end,
			vote = function()
				did("vote")
			end,
			arena = function()
				return { center = 0 }
			end,
			foes = function(_character, _from, guard)
				world.guard = guard
				return world.foes
			end,
			loot = function()
				return world.loot
			end,
		},
		inJob = function()
			return false
		end,
		calling = function()
			return world.call == true
		end,
		setting = function(id)
			return world.settings[id]
		end,
	})
	function world.run(seconds)
		for _ = 1, math.max(1, math.floor(seconds / TICK + 0.5)) do
			world.now += TICK
			world.auto:refresh(world.now, TICK)
			world.status = world.auto:step(TICK)
		end
		return world.status.text
	end
	world.auto:refresh(world.now, TICK)
	world.auto:start()
	return world
end

local function foe(key, distance, extra)
	local one = { key = key, distance = distance, pointDistance = distance, health = 1, onUs = false, boss = false }
	for name, value in extra or {} do
		one[name] = value
	end
	return one
end

test("every state has a limit and a text", function()
	for name, state in AutoRaid.states do
		eq(state.terminal ~= nil or state.timeout ~= nil, true, name)
		eq(state.text ~= nil, true, name)
	end
	eq(Machine.RETRY, "Retry")
end)

test("goes to the ring, starts once, fights, votes and counts one win", function()
	local world = setup()
	eq(world.run(1), "Going to the Disciplinary Pit")
	world.ring, world.ringGap, world.travel = 5, 3, "arrived"
	world.run(1)
	eq(world.status.state, "Start")
	eq(world.did.begin, 1)
	eq(world.index, 3)
	world.id, world.live = "pit", { state = "wave", wave = 1, of = 15, left = 2 }
	world.foes = { foe("near", 5), foe("far", 40) }
	eq(world.run(0.5), "Wave 1 of 15, 2 enemies left")
	eq(world.fought, "near")
	eq(world.did.begin, 1, "asked once")
	world.settings.FarmRaidAutoSkip = true
	world.foes, world.live = {}, { state = "rest", wave = 1, of = 15, left = 0 }
	world.run(1)
	eq(world.did.vote, 1)
	world.live = { state = "won", wave = 15, of = 15, left = 0 }
	world.run(2)
	eq(world.auto.record.won, 1)
	world.id = nil
	world.run(1)
	eq(world.auto.record.done, 1, "counted once")
end)

test("the entrance clock runs only while standing there", function()
	local world = setup()
	world.travel = "arrived"
	world.run(4)
	world.auto:stop("left for a job")
	world.now += 60
	world.travel = "moving"
	world.auto:refresh(world.now, TICK)
	world.auto:start()
	world.run(10)
	eq(world.status.state, "Travel", "still tried")
	world.travel = "arrived"
	world.run(5)
	eq(world.status.state, "Travel")
	world.run(1.5)
	eq(world.status.phase, "setAside")
	eq(world.status.why, "Raid entrance not found")
end)

test("a similar entrance is taken only after waiting for the exact one, and unknown ones are named", function()
	local world = setup()
	world.travel, world.similar, world.ring, world.ringGap, world.seen = "arrived", true, 5, 3, { "pit_event" }
	world.run(5)
	eq(world.status.state, "Travel")
	world.run(1.5)
	eq(world.status.state, "Start")
	eq(world.did.begin, 1)

	world = setup()
	world.travel, world.seen = "arrived", { "gate_a", "gate_b" }
	world.run(6.5)
	eq(world.status.why, "Raid entrance not found. Here: gate_a, gate_b")
end)

test("a start without an answer is tried a few times, then set aside", function()
	local world = setup()
	world.ring, world.ringGap, world.travel = 5, 3, "arrived"
	world.run(120)
	eq(world.status.phase, "setAside")
	eq(world.did.begin >= 2 and world.did.begin <= 4, true, "tries " .. tostring(world.did.begin))
	eq(world.did["end"], world.did.begin, "every request is closed")
end)

test("the Warehouse is guarded from its middle", function()
	local world = setup()
	world.id, world.live = "vault", { state = "wave", wave = 2, of = 10 }
	world.foes = { foe("mine", 10, { pointDistance = 80 }), foe("thief", 20, { pointDistance = 5 }) }
	world.run(0.3)
	eq(world.guard, 0)
	eq(world.fought, "thief")
end)

test("a foe that is not worth it gives way to the next", function()
	local world = setup()
	world.id, world.live = "pit", { state = "wave", wave = 2 }
	world.foes = { foe("ghost", 5, { lost = true }), foe("real", 20) }
	world.run(1)
	eq(world.fought, "real")
	eq(world.did.fight, 11, "the ghost was tried once")
end)

test("a loss is counted once; the second in a row stops the raids", function()
	local world = setup()
	for _ = 1, 2 do
		world.id, world.live = "pit", { state = "lost", wave = 4 }
		world.run(1)
		world.id = nil
		world.run(0.2)
	end
	eq(world.auto.record.lost, 2)
	eq((world.auto:ready()), false)
	world.auto:newRun()
	world.run(0.1)
	eq((world.auto:ready()), true)
end)

test("another grade or raid forgets the losses in a row", function()
	local world = setup()
	for _ = 1, 2 do
		world.id, world.live = "pit", { state = "lost", wave = 4 }
		world.run(1)
		world.id = nil
		world.run(0.2)
	end
	eq((world.auto:ready()), false)
	world.settings.FarmRaidGrade = "grade4"
	world.run(0.1)
	eq((world.auto:ready()), true)
end)

test("an entrance that navigation gave up on is set aside at once", function()
	local world = setup()
	world.run(2)
	world.travel = "aside"
	world.run(0.3)
	eq(world.status.phase, "setAside")
	eq(world.status.why, "Going to the Disciplinary Pit")
end)

test("a raid that never ends says how to leave", function()
	local world = setup()
	world.id, world.live = "pit", { state = "won", wave = 15 }
	world.run(61)
	eq(string.find(world.auto:status().text, "menu", 1, true) ~= nil
		or string.find(world.auto:status().why or "", "menu", 1, true) ~= nil, true, world.auto:status().text)
end)

test("a raid that opens during a retry is played at once", function()
	local world = setup()
	world.ring, world.ringGap = 1, 2
	for _ = 1, 600 do
		world.run(0.1)
		if world.auto:status().phase == "retrying" then break end
	end
	eq(world.auto:status().phase, "retrying")
	world.id, world.live, world.foes = "pit", { state = "fight", wave = 1 }, { { key = "a", at = 1, health = 1, gap = 5 } }
	world.run(0.5)
	eq(world.auto:status().phase, "running", world.auto:status().text)
end)

test("a missing level is something only the player can solve", function()
	local world = setup()
	world.settings.FarmRaidArena, world.me.level = "ton", 12
	world.run(0.1)
	eq(world.auto:needs().kind, "level")
	eq(world.auto:needs().text, "Ton Room needs level 40. You are 12")
	world.me.level = 40
	world.run(0.1)
	eq(world.auto:needs(), nil)
end)

print(`{passed} passed, {failed} failed`)
if failed > 0 then
	error("specs failed", 0)
end
