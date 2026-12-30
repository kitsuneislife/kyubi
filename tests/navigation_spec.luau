-- The travel service and the errand helper against a small simulated world.
-- Run from the repo root: luau tests/navigation_spec.luau
local Arbiter = require("../src/core/arbiter")
local Errand = require("../src/games/calamity/activities/errand-travel")
local Navigation = require("../src/games/calamity/activities/navigation")
local Route = require("../src/games/calamity/decide/route")

local passed, failed = 0, 0

local function test(name: string, run: () -> ())
	local ok, err = pcall(run)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end

local function eq(got: any, expected: any, what: string?)
	if got ~= expected then
		error(("%s: expected %s, got %s"):format(what or "value", tostring(expected), tostring(got)), 2)
	end
end

local FRAME = 1 / 60

local function newWorld(): any
	local world: any = {
		now = 100, at = Route.point(0, 3, 0), floor = 0, frozen = false, dead = false,
		view = { wantTeleport = false }, teleports = 0, released = 0, writes = 0, lastFace = nil, safe = false,
		pathPoints = nil, ceiling = false, highest = 0, rays = 0,
	}
	local body = {
		view = function()
			if world.dead then
				return nil
			end
			local view = table.clone(world.view)
			view.position = world.at
			return view
		end,
		move = function(to, speed, dt, face)
			world.writes += 1
			world.lastFace = face
			local at = Route.step(world.at, to, math.clamp(speed, 25, 92) * dt)
			if not world.frozen then
				world.at = at
			end
			world.highest = math.max(world.highest, world.at.Y)
			return world.at
		end,
		hold = function(at)
			world.at = at or world.at
		end,
		release = function()
			world.released += 1
		end,
		floorBelow = function(_)
			world.rays += 1
			return world.floor
		end,
		ceiling = function()
			return world.ceiling
		end,
		forbidden = function()
			return world.safe
		end,
		canTeleport = function(to)
			return Route.distance(world.at, to) >= 40
		end,
		teleport = function(to)
			world.teleports += 1
			world.at = to
		end,
		stream = function() end,
		path = function()
			return { done = true, points = world.pathPoints }
		end,
	}
	local function clock()
		return world.now
	end
	world.arbiter = Arbiter.new({ clock = clock, gate = function() return true end })
	world.nav = Navigation.new({ clock = clock, arbiter = world.arbiter, body = body })
	world.clock = clock

	-- Gravity, as a steady sinking down to the floor.
	function world.fall()
		if world.sink then
			local lowest = if world.floor then world.floor + 3 else -math.huge
			local y = math.max(world.at.Y - world.sink * FRAME, math.min(world.at.Y, lowest))
			world.at = Route.point(world.at.X, y, world.at.Z)
		end
	end
	function world.claim(owner: string?, rung: number?)
		return world.arbiter:claim({
			owner = owner or "Farm", rung = rung or 8, need = { "move" }, want = { "face", "collide" },
			reason = if owner then owner .. " moves" else "the farm is moving",
		})
	end
	-- Runs frames until `done` or the time is up; returns the last result and the seconds used.
	function world.run(goal, seconds, done: ((any) -> boolean)?, before: (() -> ())?, rung: number?)
		local started = world.now
		local result: any = nil
		while world.now - started < seconds do
			world.now += FRAME
			world.arbiter:step()
			world.fall()
			if before then
				before()
			end
			local lease = world.claim(nil, rung)
			if lease then
				world.trip = world.nav:go(lease, goal)
			end
			if world.trip then
				result = world.nav:poll(world.trip)
			end
			world.nav:step(FRAME)
			if done and result and done(result) then
				break
			end
		end
		return result, world.now - started
	end
	return world
end

local function is(status: string)
	return function(result)
		return result.status == status
	end
end

local function pointGoal(x: number, extra: any?): any
	local goal: any = { kind = "point", label = "the shop", at = Route.point(x, 1, 0), reach = 3, height = 2 }
	for key, value in extra or {} do
		goal[key] = value
	end
	return goal
end

test("flies to a point, above the roofs, and arrives in the expected time", function()
	local world = newWorld()
	local result, seconds = world.run(pointGoal(300), 20, is("arrived"))
	eq(result.status, "arrived")
	eq(result.text, "At the shop")
	eq(world.highest > 20, true, "cruised")
	eq(seconds < 8, true, "seconds " .. seconds)
	eq(world.released, 1, "soft landing")
end)

test("stays level under a ceiling", function()
	local world = newWorld()
	world.ceiling = true
	world.run(pointGoal(120), 20, is("arrived"))
	eq(world.highest <= 3.01, true, "highest " .. world.highest)
end)

test("says how far it is", function()
	local world = newWorld()
	local result = world.run(pointGoal(300), 0.1)
	eq(result.text:match("^Going to the shop, %d+ studs$") ~= nil, true, result.text)
end)

test("a defense that takes the character pauses the trip, which then goes on", function()
	local world = newWorld()
	world.run(pointGoal(300), 1)
	local before = world.at.X
	local result = world.run(pointGoal(300), 0.5, nil, function()
		world.claim("Dodge", 2)
	end)
	eq(result.status, "paused")
	eq(result.text, "Paused: Dodge moves")
	eq(math.abs(world.at.X - before) < 3, true, "no writes while paused")
	eq(world.run(pointGoal(300), 20, is("arrived")).status, "arrived")
end)

test("typing pauses the farm but not the user's own trip", function()
	local world = newWorld()
	world.view.typing = "you are typing"
	local result = world.run(pointGoal(300), 0.5)
	eq(result.text, "Waiting: you are typing")
	eq(world.writes, 0)
	world = newWorld()
	world.view.typing = "you are typing"
	eq(world.run(pointGoal(300), 20, is("arrived"), nil, 3).status, "arrived")
end)

test("a held character is not written and the trip does not fail for it", function()
	local world = newWorld()
	world.run(pointGoal(300), 0.5)
	world.view.held = "something holds you"
	local writes = world.writes
	local result = world.run(pointGoal(300), 70)
	eq(world.writes, writes)
	eq(result.text:match("^Waiting: something holds you, %d+ s$") ~= nil, true, result.text)
	world.view.held = nil
	eq(world.run(pointGoal(300), 20, is("arrived")).status, "arrived")
end)

test("gives up when it cannot move, after 16 s", function()
	local world = newWorld()
	world.frozen = true
	local result, seconds = world.run(pointGoal(300), 40, is("failed"))
	eq(result.reason, "stuck")
	eq(result.text, "Could not reach the shop: no way through")
	eq(seconds > 15 and seconds < 19, true, "seconds " .. seconds)
end)

test("a server that keeps moving us back ends the trip", function()
	local world = newWorld()
	local result = world.run(pointGoal(300), 20, is("failed"), function()
		if world.at.X > 80 then
			world.at = Route.point(50, 3, 0)
		end
	end)
	eq(result.reason, "sent_back")
	eq(result.text, "The server moved you back")
end)

test("teleports only when the user chose it, and never in a job", function()
	local world = newWorld()
	world.run(pointGoal(300), 20, is("arrived"))
	eq(world.teleports, 0)
	world = newWorld()
	world.view.wantTeleport = true
	eq(world.run(pointGoal(300), 20, is("arrived")).status, "arrived")
	eq(world.teleports, 1)
	world = newWorld()
	world.view.wantTeleport = true
	world.view.busy = "a job"
	local result = world.run(pointGoal(300), 0.5)
	eq(result.text:find("Flying: no teleport during a job", 1, true) ~= nil, true, result.text)
	eq(world.run(pointGoal(300), 20, is("arrived")).status, "arrived")
	eq(world.teleports, 0)
end)

test("a target that moves is followed", function()
	local world = newWorld()
	local x = 100
	local goal = {
		kind = "near", label = "the enemy", reach = 2, height = 0, offset = Route.point(0, 0, 4),
		find = function()
			return { position = Route.point(x, 3, 0), look = Route.point(1, 0, 0) }
		end,
	}
	eq(world.run(goal, 10, is("arrived")).status, "arrived")
	for _ = 1, 100 do
		x += 0.3
		world.run(goal, FRAME)
	end
	world.run(goal, 0.5)
	eq(math.abs(world.at.X - (x - 4)) < 0.1, true, "stands behind it, at " .. world.at.X)
end)

test("an entity that disappears ends the trip after 3 s", function()
	local world = newWorld()
	local seen = true
	local goal = {
		kind = "entity", label = "the car", reach = 3, height = 2,
		find = function()
			return if seen then { position = Route.point(900, 1, 0) } else nil
		end,
	}
	world.run(goal, 1)
	seen = false
	local result, seconds = world.run(goal, 20, is("failed"))
	eq(result.reason, "target_lost")
	eq(seconds > 2.7 and seconds < 3.5, true, "seconds " .. seconds)
end)

test("a target with no position fails with a reason; an error in find does the same", function()
	for _, find in { function() return nil end, function() error("broken") end } :: { any } do
		local world = newWorld()
		local goal = { kind = "prompt", label = "The broker", reach = 3, find = find }
		eq(world.run(goal, 10, is("failed")).text, "The broker is not on the map right now")
	end
end)

test("goes to the stored place and waits there for the target", function()
	local world = newWorld()
	local here = false
	local goal = pointGoal(100, {
		kind = "prompt", timeout = 5,
		find = function()
			return if here then { position = Route.point(100, 1, 0) } else nil
		end,
	})
	eq(world.run(goal, 4).text, "Waiting: the shop")
	here = true
	eq(world.run(goal, 5, is("arrived")).status, "arrived")
end)

test("goes through the doors in order and tries another when one stays shut", function()
	local world = newWorld()
	local open = false
	local visited: { [string]: boolean } = {}
	local goal = pointGoal(120, {
		doors = function(tried)
			if open then
				return nil
			end
			if not tried.front then
				return { id = "front", at = Route.point(50, 3, 0), wait = 2 }
			end
			return { id = "back", at = Route.point(50, 3, 40), wait = 2 }
		end,
	})
	world.run(goal, 20, function()
		if world.at.Z > 34 then
			visited.back = true
			open = true
		end
		return open
	end)
	eq(visited.back, true, "went to the second door")
	eq(world.run(goal, 20, is("arrived")).status, "arrived")
end)

test("waits in front of a barrier", function()
	local world = newWorld()
	local goal = pointGoal(100, {
		timeout = 4,
		veils = { {
			center = Route.point(50, 0, 0), right = Route.point(0, 0, 1), up = Route.point(0, 1, 0),
			look = Route.point(1, 0, 0), half = Route.point(200, 200, 1),
		} },
	})
	eq(world.run(goal, 1).text, "Waiting: a barrier is in the way")
	eq(world.run(goal, 10, is("failed")).reason, "veil")
	eq(world.at.X, 0)
end)

test("walks a path point by point", function()
	local world = newWorld()
	world.pathPoints = { Route.point(0, 0, 0), Route.point(0, 0, 40), Route.point(60, 0, 40), Route.point(60, 0, 0) }
	local side = 0
	local result = world.run(pointGoal(60, { mode = "walk", speed = 38 }), 20, is("arrived"), function()
		side = math.max(side, world.at.Z)
	end)
	eq(result.status, "arrived", result.text .. " at " .. world.at.X .. " " .. world.at.Z)
	eq(side > 30, true, "took the path")
end)

test("no trip into a safe zone during combat", function()
	local world = newWorld()
	world.safe = true
	local result = world.run(pointGoal(100), 5, is("failed"))
	eq(result.text, "Could not reach the shop: safe zones are closed during combat")
end)

test("death and stop end a trip; both can be repeated", function()
	local world = newWorld()
	world.run(pointGoal(300), 1)
	world.dead = true
	world.nav:step(FRAME)
	eq(world.nav:poll(world.trip).reason, "cancelled")
	world.nav:stop("Farm")
	world.nav:stopAll()
	world.dead = false
	eq(world.run(pointGoal(300), 20, is("arrived")).status, "arrived")
end)

test("a trip nobody asks about is dropped", function()
	local world = newWorld()
	world.run(pointGoal(3000), 0.5)
	for _ = 1, 400 do
		world.now += FRAME
		world.claim()
		world.nav:step(FRAME)
	end
	eq(world.nav:isDriving(), false)
end)

local function runErrand(world, errand, goal, seconds): (string, string)
	local status, text = "", ""
	local started = world.now
	while world.now - started < seconds do
		world.now += FRAME
		world.arbiter:step()
		status, text = errand:step(goal)
		world.nav:step(FRAME)
	end
	return status, text
end

test("an errand retries after 2, 5 and 15 s, then leaves the goal aside", function()
	local world = newWorld()
	local errand = Errand.new({
		clock = world.clock, arbiter = world.arbiter, navigation = world.nav, owner = "Farm", rung = 8,
		reason = "the farm is moving",
	})
	world.safe = true
	local _, text = runErrand(world, errand, pointGoal(100), 1)
	eq(text, "Could not reach the shop: safe zones are closed during combat. Trying again in 2 s")
	local status = runErrand(world, errand, pointGoal(100), 25)
	eq(status, "aside")
	world.safe = false
	eq(runErrand(world, errand, pointGoal(100), 10), "aside")
	eq(runErrand(world, errand, pointGoal(100, { key = "another" }), 10), "arrived", "another goal starts at once")
	eq(world.arbiter:holderOf("move").owner, "Farm")
	errand:stop()
	eq(world.arbiter:holderOf("move"), nil)
end)

test("a pocket under the ground holds the character, with or without a floor below", function()
	for _, floor in { -60, false } :: { any } do
		local world = newWorld()
		world.floor, world.sink = floor or nil, 40
		local spot = Route.point(24, -11, 0)
		local goal = {
			kind = "near", key = "pocket", label = "a safe spot", at = spot, reach = 2.5, height = 0, lift = 0,
			mode = "fly", find = function() return { position = spot } end,
		}
		eq(world.run(goal, 5, is("arrived")).status, "arrived")
		eq(world.run(goal, 20).status, "arrived")
		eq(world.nav:isDriving("Farm"), true, "driving")
		eq(Route.distance(world.at, spot) < 2.5, true, "in the pocket")
	end
end)

test("typing in mid-air holds the character there; the game taking it does not", function()
	local world = newWorld()
	world.sink = 40
	world.run(pointGoal(600), 2)
	local height = world.at.Y
	eq(height > 15, true, "in the air")
	world.view.typing = "a menu is open"
	eq(world.run(pointGoal(600), 5).text, "Waiting: a menu is open")
	eq(math.abs(world.at.Y - height) < 2, true, "height " .. world.at.Y)
	eq(world.nav:isDriving("Farm"), true)
	world.view.held = "something holds you"
	world.run(pointGoal(600), 0.5)
	eq(world.nav:isDriving("Farm"), false)
	eq(world.at.Y < height - 10, true, "the game moves it")
	world.view = { wantTeleport = false }
	eq(world.run(pointGoal(600), 30, is("arrived")).status, "arrived")
end)

test("a barrier met in mid-air is waited for in the air", function()
	local world = newWorld()
	world.sink = 40
	world.run(pointGoal(300), 2)
	local at = world.at
	local goal = pointGoal(300, { veils = { {
		center = Route.point(200, 0, 0), right = Route.point(0, 0, 1), up = Route.point(0, 1, 0),
		look = Route.point(1, 0, 0), half = Route.point(200, 200, 1),
	} } })
	eq(world.run(goal, 5).text, "Waiting: a barrier is in the way")
	eq(at.Y - world.at.Y < 2, true, "height " .. world.at.Y)
end)

test("sinking while it waits does not start the wait again", function()
	for _, sink in { 1, 2, 3.3 } do
		local world = newWorld()
		world.floor, world.sink = nil, sink
		local result, seconds = world.run(pointGoal(100), 40, is("failed"))
		eq(result.reason, "not_loaded")
		eq(seconds < 14, true, "seconds " .. seconds)

		world = newWorld()
		world.sink = sink
		result, seconds = world.run(pointGoal(100, {
			kind = "prompt", height = 8, timeout = 5, find = function() return nil end,
		}), 60, is("failed"))
		eq(result.reason, "target_absent")
		eq(seconds < 11, true, "seconds " .. seconds)
	end
end)

test("the game moving the character while it is held is not undone", function()
	local world = newWorld()
	world.run(pointGoal(300), 2)
	world.view.typing = "a menu is open"
	world.run(pointGoal(300), 1)
	world.at = Route.point(-500, 3, 0)
	world.run(pointGoal(300), 1)
	eq(world.at.X, -500)
end)

test("flies to the stored place of an entity before it counts as gone", function()
	local world = newWorld()
	local goal = {
		kind = "entity", label = "the car", reach = 3, height = 2, at = Route.point(600, 1, 0),
		find = function()
			return if world.at.X > 500 then { position = Route.point(600, 1, 0) } else nil
		end,
	}
	eq(world.run(goal, 30, is("arrived")).status, "arrived")
	world = newWorld()
	goal.find = function() return nil end
	local result, seconds = world.run(goal, 40, is("failed"))
	eq(result.reason, "target_lost")
	eq(world.at.X > 500, true, "went there")
	eq(seconds < 16, true, "seconds " .. seconds)
end)

test("one long frame is not a stuck trip", function()
	local world = newWorld()
	world.run(pointGoal(600), 1)
	world.now += 17
	world.nav:step(17)
	eq(world.run(pointGoal(600), 30, is("arrived")).status, "arrived")
end)

test("a target that keeps jumping away ends the trip in the end", function()
	local world = newWorld()
	local result, seconds = world.run(pointGoal(300, {
		kind = "prompt",
		find = function()
			return { position = Route.point(if world.now % 4 < 2 then 1000 else -1000, 1, 0) }
		end,
	}), 300, is("failed"))
	eq(result.reason, "stuck")
	eq(seconds < 200, true, "seconds " .. seconds)
end)

test("stuck under a roof tries a path on foot", function()
	local world = newWorld()
	world.ceiling, world.frozen = true, true
	world.pathPoints = { Route.point(0, 0, 50), Route.point(100, 0, 50), Route.point(100, 0, 0) }
	world.run(pointGoal(100), 11)
	world.frozen = false
	local side = 0
	eq(world.run(pointGoal(100), 20, is("arrived"), function()
		side = math.max(side, world.at.Z)
	end).status, "arrived")
	eq(side > 40, true, "took the path")
end)

test("texts: no distance before it is known, and a capital to start with", function()
	local world = newWorld()
	local goal = pointGoal(300)
	eq(world.nav:poll(world.nav:go(world.claim(), goal)).text, "Going to the shop")
	goal = { kind = "prompt", label = "the noticeboard", reach = 3, find = function() return nil end }
	eq(world.run(goal, 10, is("failed")).text, "The noticeboard is not on the map right now")
end)

local function newErrand(world)
	return Errand.new({
		clock = world.clock, arbiter = world.arbiter, navigation = world.nav, owner = "Farm", rung = 8,
		reason = "the farm is moving",
	})
end

test("going back and forth between two goals keeps the tries of each", function()
	local world = newWorld()
	local errand = newErrand(world)
	world.safe = true
	local status = ""
	for _ = 1, 40 do
		status = runErrand(world, errand, pointGoal(100, { key = "one" }), 0.5)
		runErrand(world, errand, pointGoal(100, { key = "two" }), 0.5)
	end
	eq(status, "aside")
	eq(runErrand(world, errand, pointGoal(500, { label = "a shop" }), 1), "waiting")
	world.safe = false
	eq(runErrand(world, errand, pointGoal(100, { label = "a shop" }), 10), "arrived", "same name, another place")
end)

test("a goal set aside says so until the two minutes are over", function()
	local world = newWorld()
	local errand = newErrand(world)
	world.safe = true
	runErrand(world, errand, pointGoal(100), 30)
	world.safe = false
	for _ = 1, 11 do
		eq(runErrand(world, errand, pointGoal(100), 9), "aside")
	end
	eq(runErrand(world, errand, pointGoal(100), 30), "arrived")
end)

test("an errand held by typing reads as paused, with the reason", function()
	local world = newWorld()
	local errand = newErrand(world)
	world.view.typing = "you are typing"
	local status, text = runErrand(world, errand, pointGoal(100), 1)
	eq(status, "paused")
	eq(text, "Waiting: you are typing")
end)

test("waiting for the ground looks for it four times a second", function()
	local world = newWorld()
	world.floor = nil
	world.run(pointGoal(100), 5)
	local rays = world.rays
	world.run(pointGoal(100), 2)
	eq(world.rays - rays <= 20, true, "rays " .. world.rays - rays)
end)

print(("navigation_spec: %d passed, %d failed"):format(passed, failed))
if failed > 0 then
	error("navigation_spec failed")
end
