-- Run with `luau tests/fight_spec.luau` from the repo root.
local Arbiter = require("../src/core/arbiter")
local Ladder = require("../src/core/ladder")
local Machine = require("../src/core/state-machine")
local Fight = require("../src/games/calamity/activities/fight")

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

local function setup(change)
	local world = { now = 100, did = {}, travel = "moving", hasMove = false }
	world.s = {
		enemy = "a", name = "Fly Head", distance = 5, health = 80, now = 0,
		inDanger = false, rolling = false, defending = false, countering = false, downed = false,
		canAct = true, drawn = true, staggered = false, feintReady = true, noDamageFor = 0,
		stuckAfter = 12, criticalGap = 1.65, punchGap = 0.16, executeGap = 0.65, executeReach = 5.2,
	}
	for key, value in change or {} do
		world.s[key] = value
	end
	local function hand(name)
		return function()
			world.did[name] = (world.did[name] or 0) + 1
		end
	end
	world.arb = Arbiter.new({
		clock = function()
			return world.now
		end,
		gate = function()
			return true
		end,
	})
	world.fight = Fight.new({
		arbiter = world.arb,
		hands = {
			approach = function()
				hand("approach")()
				return world.travel, "Going to Fly Head"
			end,
			stand = hand("stand"),
			stepOut = hand("stepOut"),
			letGo = hand("letGo"),
			draw = hand("draw"),
			execute = hand("execute"),
			critical = hand("critical"),
			punch = hand("punch"),
			move = function()
				return world.hasMove
			end,
		},
	})
	function world.run(seconds)
		for _ = 1, math.max(1, math.floor(seconds / TICK + 0.5)) do
			world.now += TICK
			world.s.now = world.now
			world.on, world.status = world.fight:step(world.s, TICK)
			if not world.on then
				break
			end
		end
		return world.status.text
	end
	return world
end

test("every state has a limit and a text", function()
	Machine.check(Fight.DEFINITION)
end)

test("goes there, draws the weapon on the way, then fights", function()
	local world = setup({ distance = 60, drawn = false })
	eq(world.run(1), "Going to Fly Head")
	eq(world.did.draw, nil, "far")
	world.s.distance = 40
	world.run(1)
	eq(world.did.draw, 1, "near")
	world.s.distance, world.s.drawn = 5, true
	eq(world.run(1), "Fighting Fly Head, 80% HP")
	eq(world.did.punch > 2, true, "punches")
end)

test("does not leave the fight for a few studs", function()
	local world = setup()
	world.run(0.2)
	world.s.distance = 30
	world.run(0.5)
	eq(world.did.approach, nil)
	world.s.distance = 35
	world.run(0.2)
	eq(world.did.approach ~= nil, true)
end)

test("a weapon that never comes out does not stop the fight", function()
	local world = setup({ drawn = false })
	world.run(7)
	eq(world.did.punch, nil, "before")
	eq(world.did.draw <= 5, true, "taps")
	world.run(2)
	eq(world.did.punch ~= nil, true, "after")
end)

test("critical only on a staggered enemy, a move before a punch", function()
	local world = setup({ staggered = true })
	world.run(0.1)
	eq(world.did.critical, 1)
	world = setup()
	world.hasMove = true
	world.run(1)
	eq(world.did.critical, nil)
	eq(world.did.punch, nil)
end)

test("no attack while defending, against a counter, or without Feint", function()
	for text, change in
		{
			["Defending against Fly Head"] = { defending = true },
			["Waiting out Fly Head's counter"] = { countering = true },
			["Fighting Fly Head, 80% HP"] = { feintReady = false },
		}
	do
		local world = setup(change)
		eq(world.run(1), text)
		eq(world.did.punch, nil, text)
		eq(world.did.stand ~= nil, true, "place")
	end
end)

test("a roll moves the character alone", function()
	local world = setup({ rolling = true, defending = true, inDanger = true })
	eq(world.run(0.5), "Dodging an attack")
	eq(world.did.stand, nil)
	eq(world.did.stepOut, nil)
end)

test("steps out of danger and comes back", function()
	local world = setup({ inDanger = true })
	eq(world.run(0.3), "Stepping out of danger")
	eq(world.did.stepOut ~= nil, true)
	world.s.inDanger = false
	eq(world.run(0.3), "Fighting Fly Head, 80% HP")
end)

test("does not go back in while the danger lasts", function()
	local world = setup({ inDanger = true, dangerLasts = true })
	world.run(0.3)
	world.s.inDanger = false -- out of it by now
	eq(world.run(2), "Stepping out of danger")
	world.s.dangerLasts = false
	eq(world.run(0.3), "Fighting Fly Head, 80% HP")
end)

test("finishes a downed enemy, and gives up after a while", function()
	local world = setup({ downed = true, distance = 4 })
	eq(world.run(1), "Finishing Fly Head")
	eq(world.did.execute, 2)
	eq(world.did.punch, nil)
	world.run(12)
	eq(world.on, false)
end)

test("an enemy that takes no damage or can't be reached is set aside", function()
	local world = setup({ noDamageFor = 12 })
	world.run(1)
	eq(world.on, false)
	eq(world.arb:holderOf("move"), nil, "lease")
	-- another one starts clean
	world.s.enemy, world.s.noDamageFor = "b", 0
	world.run(0.3)
	eq(world.on, true)

	world = setup({ distance = 200 })
	world.travel = "waiting"
	world.run(1)
	eq(world.on, false)
end)

test("waits while something above it has the character", function()
	local world = setup()
	world.run(0.5)
	local punches = world.did.punch
	world.arb:claim({ owner = "Recovery", rung = Ladder.RETREAT, need = { "move" }, reason = "Retreating", ttl = 1 })
	eq(world.run(0.5), "Paused: Retreating")
	eq(world.did.punch, punches)
	world.run(4)
	eq(world.did.punch > punches, true)
end)

test("defense may take only the attack", function()
	local world = setup()
	world.run(0.3)
	world.did = {}
	world.arb:claim({ owner = "Defense", rung = Ladder.DEFENSE, need = { "attack" }, reason = "Parrying", ttl = 1 })
	world.run(0.5)
	eq(world.did.punch, nil)
	eq(world.did.stand, 5)
end)

print(`fight_spec: {passed} passed, {failed} failed`)
if failed > 0 then
	error("fight_spec failed")
end
