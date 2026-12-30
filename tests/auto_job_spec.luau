-- Run with `luau tests/auto_job_spec.luau` from the repo root.
local Arbiter = require("../src/core/arbiter")
local Machine = require("../src/core/state-machine")
local AutoJob = require("../src/games/calamity/activities/auto-job")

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

local function point(x, y, z)
	return { X = x, Y = y, Z = z }
end
local function gap(a, b)
	return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2)
end

local function setup()
	local world = { now = 100, did = {}, travel = nil, went = nil, attacker = false, beaten = {}, door = nil, spots = {},
		prompt = nil, foes = {}, ally = nil }
	world.me = { life = "a", character = "a", at = point(0, 0, 0), health = 100, level = 20, inCombat = false }
	world.job = { inJob = false, complete = false, fading = false, serial = 0, changes = 0, run = 7, jobId = "home", stage = 1,
		pins = {} }
	world.call, world.phone, world.note = nil, "off", ""
	world.settings = {}
	local function did(name)
		world.did[name] = (world.did[name] or 0) + 1
	end
	local hands = {
		me = function()
			return world.me
		end,
		gap = function(at)
			return gap(world.me.at, at)
		end,
		between = gap,
		go = function(goal)
			did("go")
			world.went = goal
			if world.travel then
				local status = world.travel(goal)
				if status then
					return status, "Going to " .. goal.label
				end
			end
			if gap(world.me.at, goal.at) <= goal.reach then
				return "arrived"
			end
			return "moving", "Going to " .. goal.label
		end,
		stay = function()
			did("stay")
		end,
		fight = function(foe)
			did("fight")
			world.fought = foe.key
			return not world.beaten[foe.key], "Fighting " .. foe.name
		end,
		defend = function()
			if world.attacker then
				did("defend")
			end
			return world.attacker
		end,
		press = function(prompt)
			did("press")
			world.pressed = prompt
			return true
		end,
	}
	world.auto = AutoJob.new({
		arbiter = Arbiter.new({
			clock = function()
				return world.now
			end,
			gate = function()
				return true
			end,
		}),
		phone = {
			state = function()
				return world.phone
			end,
			note = function()
				return world.note
			end,
			call = function()
				return world.call
			end,
			clockIn = function()
				did("clockIn")
			end,
			answer = function()
				did("answer")
			end,
		},
		mission = {
			read = function()
				return world.job
			end,
			carrying = function()
				return world.carrying == true
			end,
			pins = function(job)
				for _, pin in job.pins do
					pin.distance = gap(pin.at, world.me.at)
				end
				return job.pins
			end,
			foes = function(_character, _from, radius)
				local list = {}
				for _, foe in world.foes do
					foe.distance = gap(foe.at, world.me.at)
					if foe.distance <= radius then
						table.insert(list, foe)
					end
				end
				return list
			end,
			bossPin = function()
				return nil
			end,
			ally = function()
				return world.ally
			end,
			reply = function(_ask, id)
				world.replied = id
			end,
			advanceTalk = function()
				did("advance")
			end,
			endTalk = function()
				did("endTalk")
			end,
			sense = function()
				did("sense")
			end,
			carry = function()
				did("carry")
			end,
		},
		place = {
			get = function()
				return {}
			end,
			bossRoom = function()
				return nil
			end,
			nextSpot = function(_info, _stage, _from, seen)
				for _, spot in world.spots do
					if not seen[spot] then
						return spot, #world.spots
					end
				end
				return nil, #world.spots
			end,
			door = function(_info, _near, tried)
				return if world.door and not tried[world.door.id] then world.door else nil
			end,
			usedDoor = function()
				did("usedDoor")
				world.door = nil
			end,
			promptNear = function()
				return world.prompt
			end,
			promptAt = function()
				return nil
			end,
			routePoint = function(_info, route)
				return route.via
			end,
		},
		prompts = {
			busy = function()
				return false
			end,
			release = function() end,
		},
		hands = hands,
		raidId = function()
			return world.raid
		end,
		route = function()
			return world.route
		end,
		setting = function(id)
			return world.settings[id]
		end,
		serverNow = function()
			return world.now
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
	function world.enter(pins)
		world.phone, world.call = "on", nil
		world.job.inJob = true
		world.job.pins = pins or {}
	end
	world.auto:refresh(world.now, TICK)
	world.auto:start()
	return world
end

local function foe(key, at, health)
	return { key = key, name = key, at = at, health = health or 1, disguised = false, run = 7, inZone = true }
end

test("every state has a limit and a text", function()
	local world = setup()
	world.run(0.1)
	eq(world.status.phase, "running")
	for name, state in AutoJob.states do
		eq(state.terminal ~= nil or state.timeout ~= nil, true, name)
		eq(state.text ~= nil, true, name)
	end
end)

test("clocks in, waits, rides, comes back and starts over", function()
	local world = setup()
	world.run(3)
	eq(world.status.state, "ClockIn")
	eq(world.did.clockIn > 0, true, "clocked in")
	world.phone = "waiting"
	eq(world.run(1), "Waiting: a call from the school")
	world.call = "ringing"
	world.run(0.2)
	eq(world.status.state, "Answer")
	world.call = nil
	world.job.car = { at = point(100, 0, 0) }
	eq(world.run(0.5), "Going to the car")
	eq(world.went.key, "car")
	world.job.car, world.job.travel = nil, "out"
	world.run(0.5)
	eq(world.status.state, "Transit")
	world.job.travel = nil
	world.enter({ { key = "b", kind = "boss", name = "Boss", at = point(50, 0, 0), run = 7 } })
	world.run(0.5)
	eq(world.status.state, "Boss")
	world.job.inJob, world.job.complete = false, true
	world.job.serial, world.job.outcome, world.job.name = 1, "won", "Home"
	world.run(0.5)
	eq(world.status.state, "Return")
	world.job.complete, world.phone = false, "off"
	world.run(0.5)
	eq(world.status.state, "Check")
	eq(world.auto.record.won, 1)
	world.run(3)
	eq(world.status.state, "ClockIn")
end)

test("a phone that never clocks in is set aside after one try, with its reason", function()
	local world = setup()
	world.run(33)
	eq(world.status.phase, "setAside")
	eq(world.status.why, "clocking in got no answer")
	eq(world.status.secondsLeft, 300)
end)

test("fights back while waiting for a call", function()
	local world = setup()
	world.phone = "waiting"
	world.run(1)
	eq(world.status.state, "WaitCall")
	eq(world.did.defend, nil)
	world.attacker, world.me.inCombat = true, true
	world.run(1)
	eq(world.did.defend >= 9, true, "fought back")
	eq(world.status.state, "WaitCall", "and still takes the call")
end)

test("a car that cannot be reached gives the turn away, and the next car is tried", function()
	local world = setup()
	world.job.car = { at = point(100, 0, 0) }
	world.run(0.5)
	eq(world.auto:committed(), true)
	world.travel = function()
		return "aside"
	end
	world.run(0.3)
	eq(world.auto:committed(), false, "holds the farm")
	local ok, reason = world.auto:ready()
	eq(ok, false)
	eq(reason, "The car for the job can't be reached")
	world.travel = nil
	world.run(125)
	eq(world.auto:committed(), true, "never tried again")
	world.travel = function()
		return "aside"
	end
	world.run(0.3)
	world.job.car = nil
	world.run(0.1)
	world.job.car = { at = point(50, 0, 0) }
	world.run(0.1)
	eq(world.auto:committed(), true, "another car")
end)

test("a wait lets the next entry work, a ringing phone does not", function()
	local world = setup()
	world.auto:setArguments({ whileWaiting = true })
	world.phone = "waiting"
	world.run(0.1)
	local ok, reason = world.auto:ready()
	eq(ok, false)
	eq(reason, "Waiting for a call")
	world.call = "ringing"
	world.run(0.1)
	eq(world.auto:ready(), true)
	eq(world.auto:busy(), true)
end)

test("stops after losing in a row, and a new run forgets it", function()
	local world = setup()
	for serial = 1, 3 do
		world.job.serial, world.job.outcome, world.job.name = serial, "lost", "Home"
		world.run(0.2)
	end
	local ok, reason = world.auto:ready()
	eq(ok, false)
	eq(reason, "Stopped: 3 jobs failed in a row. Last: Home")
	world.auto:newRun()
	world.run(0.2)
	eq(world.auto:ready(), true)
	eq(world.auto.record.lost, 0, "the old job is not counted again")
end)

test("asks questions before accusing, and replies once per question", function()
	local world = setup()
	world.enter()
	world.job.talk = { ask = "q", choices = { { Id = "accuse" }, { Id = "where" }, { Id = "leave" } }, name = "Aunt" }
	eq(world.run(0.3), "Questioning Aunt")
	eq(world.replied, nil, "reads first")
	world.run(0.3)
	eq(world.replied, "where")
	eq(world.did.endTalk, 1)
end)

test("a target that cannot be reached: the nearest door, then set aside, then the hunt", function()
	local world = setup()
	world.enter({ { key = "i", kind = "clue", name = "Clue", at = point(60, 0, 0), run = 7 } })
	world.door = { id = "d", at = point(20, 0, 0), label = "the door", prompt = "DOOR" }
	world.travel = function(goal)
		return if goal.key == "i" then "waiting" else nil
	end
	eq(world.run(1), "Going to the door")
	world.me.at = point(20, 0, 0)
	world.run(0.2)
	eq(world.pressed, "DOOR")
	world.run(4) -- the door did not help
	eq(world.status.text, "Searching with cursed sense")
	world.travel = nil
	world.run(10.5)
	eq(world.went.key, "i", "tried again")
end)

test("the route's door waits for the foes of this floor", function()
	local world = setup()
	world.enter()
	world.job.route = { ok = true, via = point(30, 0, 0) }
	world.door = { id = "d", at = point(30, 0, 0), label = "the door", prompt = "DOOR" }
	world.foes = { foe("curse", point(40, 0, 0)) }
	eq(world.run(0.3), "Fighting curse")
	world.foes = {}
	eq(world.run(0.3), "Going to the door")
end)

test("a new stage or a death forgets what was set aside", function()
	local world = setup()
	world.enter()
	world.foes = { foe("curse", point(10, 0, 0)) }
	world.beaten.curse = true
	world.run(0.3)
	eq(world.did.fight, 1, "set aside")
	world.job.stage = 2
	world.run(0.1)
	eq(world.did.fight, 2, "new stage")
	world.me.life = "b"
	world.run(0.1)
	eq(world.did.fight, 3, "new life")
end)

test("searches each spot once, senses there, and says when it is lost", function()
	local world = setup()
	world.enter()
	world.spots = { { Position = point(5, 0, 0) }, { Position = point(6, 0, 0) } }
	eq(world.run(1), "Searching the hiding spots")
	eq(world.did.sense > 0, true)
	world.run(3)
	eq(world.status.text, "Searching with cursed sense")
	world.run(185)
	eq(world.status.text, "Can't find what this job wants. Finish it by hand")
	world.job.changes = 1
	world.run(0.2)
	eq(world.status.text ~= "Can't find what this job wants. Finish it by hand", true, "progress")
end)

test("a long walk is not being stuck", function()
	local world = setup()
	world.enter({ { key = "i", kind = "clue", name = "Clue", at = point(900, 0, 0), run = 7 } })
	world.run(200)
	eq(world.status.text, "Going to Clue")
end)

test("escort: guards, waits, then leads at the ally's pace", function()
	local world = setup()
	world.enter({ { key = "e", kind = "exit", name = "Exit", at = point(100, 0, 0), run = 7 } })
	world.ally = { model = "ally", at = point(5, 0, 0), alive = true }
	world.foes = { foe("curse", point(12, 0, 0)) }
	eq(world.run(0.2), "Fighting curse")
	world.foes = {}
	world.run(0.2)
	eq(world.went.key, "lead")
	eq(world.went.mode, "walk")
	world.ally.at = point(-60, 0, 0)
	eq(world.run(0.2), "Waiting: the ally to catch up")
end)

print(`{passed} passed, {failed} failed`)
if failed > 0 then
	error("specs failed", 0)
end
