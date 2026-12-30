-- Run with `luau tests/recover_spec.luau` from the repo root.
local Arbiter = require("../src/core/arbiter")
local Ladder = require("../src/core/ladder")
local Machine = require("../src/core/state-machine")
local Profile = require("../src/games/calamity/decide/profile")
local Recover = require("../src/games/calamity/activities/recover")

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
	local world = { now = 100, travel = "travelling", trips = 0, stops = 0, items = 0, refuge = { kind = "near" }, last = nil }
	world.facts = {
		health = 100,
		inCombat = true,
		settings = {},
		profile = Profile.build({ energyAttr = "none", items = { Bandage = 5 }, moves = {} }),
	}
	for key, value in change or {} do
		world.facts[key] = value
	end
	world.arb = Arbiter.new({
		clock = function()
			return world.now
		end,
		gate = function()
			return true
		end,
	})
	world.recover = Recover.new({
		arbiter = world.arb,
		clock = function()
			return world.now
		end,
		hands = {
			refuge = function()
				return world.refuge
			end,
			go = function(lease)
				if world.lease ~= lease then
					world.lease = lease
					world.trips += 1
				end
				return world
			end,
			poll = function()
				return { status = world.travel }
			end,
			stop = function()
				world.stops += 1
			end,
			useItem = function()
				world.items += 1
				world.facts.health += world.heals or 0
			end,
			useMove = function()
				return true
			end,
		},
	})
	function world.run(seconds)
		for _ = 1, math.max(1, math.floor(seconds / TICK + 0.5)) do
			world.now += TICK
			world.result, world.status = world.recover:step(world.facts, TICK)
			if world.result ~= "recovering" and world.status then
				world.last = world.status
				break
			end
		end
		return world.result
	end
	return world
end

test("every state has a limit and a text", function()
	Machine.check(Recover.DEFINITION)
end)

test("a healthy character is left alone", function()
	local world = setup()
	eq(world.run(1), "fine")
	eq(world.arb:holderOf("move"), nil)
end)

test("retreats, heals, and gives the character back", function()
	local world = setup({ health = 30 })
	world.heals = 12
	eq(world.run(3), "recovering")
	eq(world.status.text, "Retreating, 30% HP")
	eq(world.items, 0, "no item on the way")
	world.travel = "arrived"
	eq(world.run(1), "recovering")
	eq(world.stops, 0, "the trip goes on in the pocket")
	eq(world.run(60), "fine")
	eq(world.last.text, "Back to the fight")
	eq(world.facts.health >= 70, true, "healed")
	eq(world.stops, 1, "trip ended")
	eq(world.arb:holderOf("move"), nil, "lease")
end)

test("rests out of combat up to 85 without a trip", function()
	local world = setup({ health = 44, inCombat = false })
	world.heals = 12
	eq(world.run(60), "fine")
	eq(world.facts.health >= 85, true, "health")
	eq(world.trips, 0, "trips")
end)

test("a rest ends when something better waits, but not when too hurt or when it began there", function()
	local world = setup({ health = 30, inCombat = false, canRest = true })
	world.run(1)
	world.facts.canRest = false -- the car of a job came
	eq(world.run(1), "recovering", "still too hurt")
	world.facts.health = 40
	eq(world.run(1), "fine")

	world = setup({ health = 30, inCombat = false, canRest = false })
	world.run(1)
	world.facts.health = 40
	eq(world.run(1), "recovering", "a rest inside a job goes on")
end)

test("attacked while resting: fights, or retreats when low", function()
	local world = setup({ health = 44, inCombat = false })
	eq(world.run(1), "recovering")
	world.facts.inCombat = true
	eq(world.run(0.1), "fine")
	eq(world.arb:holderOf("move"), nil, "lease")

	world = setup({ health = 30, inCombat = false })
	eq(world.run(1), "recovering")
	eq(world.recover:isResting(), true, "resting")
	world.facts.inCombat = true
	eq(world.run(1), "recovering")
	eq(world.recover:isResting(), false, "resting")
	eq(world.trips, 1, "trips")
end)

test("no refuge heals where it stands", function()
	local world = setup({ health = 30 })
	world.refuge = nil
	world.run(1)
	eq(world.status.state, "Healing")
	eq(world.trips, 0)
end)

test("asks for the trip again with the new lease after a pause", function()
	local world = setup({ health = 30 })
	world.run(1)
	eq(world.trips, 1)
	world.arb:claim({ owner = "Manual fly", rung = Ladder.MANUAL, need = { "move" }, reason = "You are flying" })
	eq(world.run(0.1), "recovering")
	eq(world.status.text, "Paused: You are flying")
	world.run(1)
	eq(world.trips, 2, "trips")
end)

test("nothing to heal with: goes on when it is enough, gives up when not", function()
	local world = setup({ health = 30 })
	world.facts.profile = Profile.build({ energyAttr = "none", items = {}, moves = {} })
	world.travel = "arrived"
	world.run(25)
	eq(world.status.text, "Nothing left to heal with. Waiting for health")
	world.facts.health = 41
	eq(world.run(1), "fine")
	eq(world.last.text, "Going on with what health is left")
	eq(world.stops, 1, "trip")

	world.facts.health = 30
	eq(world.run(200), "gaveUp")
	eq(world.arb:holderOf("move"), nil, "lease")
	eq(world.stops, 2, "trip")
end)

test("bandages without a readable count stop after two useless ones", function()
	local world = setup({ health = 30 })
	world.facts.profile = Profile.build({ energyAttr = "none", moves = {} })
	world.travel = "arrived"
	world.run(60)
	eq(world.items, 2)
end)

test("a new recovery tries bandages again", function()
	local world = setup({ health = 30 })
	world.facts.profile = Profile.build({ energyAttr = "none", moves = {} })
	world.travel = "arrived"
	world.run(25)
	eq(world.items, 2)
	world.facts.health = 90
	eq(world.run(0.1), "fine")
	world.facts.health = 30
	world.run(5)
	eq(world.items, 3)
end)

test("no heal is spent while knocked down", function()
	local world = setup({ health = 30, knocked = true })
	world.travel = "arrived"
	world.run(5)
	eq(world.items, 0)
	world.facts.knocked = false
	world.run(0.2)
	eq(world.items, 1)
end)

test("poison does not stop the healing, a hit does", function()
	local world = setup({ health = 30 })
	world.travel = "arrived"
	world.run(0.1)
	world.facts.health = 29
	world.run(0.3)
	eq(world.items, 1, "with poison")

	world = setup({ health = 30 })
	world.travel = "arrived"
	world.run(0.1)
	world.facts.health = 25
	world.run(1.5)
	eq(world.items, 0, "right after a hit")
	world.run(1)
	eq(world.items, 1, "once it is quiet")
end)

test("stop frees the character and the trip", function()
	local world = setup({ health = 30 })
	world.run(1)
	world.recover:stop()
	eq(world.stops, 1)
	eq(world.arb:holderOf("move"), nil)
	world.recover:stop()
	eq(world.stops, 1, "twice")
end)

print(`recover_spec: {passed} passed, {failed} failed`)
if failed > 0 then
	error("recover_spec failed")
end
