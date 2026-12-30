-- Run with `luau tests/job-stream_spec.luau` from the repo root.
local Stream = require("../src/games/calamity/decide/job-stream")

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

local function signs(change)
	local base = { cover = false, hasRun = false, markers = false, ownMarker = false, car = false }
	for key, value in change or {} do
		base[key] = value
	end
	return base
end

test("a whole job, from the car to home", function()
	local s = Stream.new()
	Stream.applyPickup(s, { K = "Come", Plan = { Id = 7, Lead = 1 } }, 1, 0)
	eq(s.car.id, 7)
	Stream.applyPickup(s, { K = "Board", Id = 7 }, 1, 5)
	eq(s.car.boardAt, 5)
	Stream.apply(s, { Kind = "Drive" }, 6, true)
	eq(s.travel, "out")
	Stream.apply(s, { Kind = "Arrive", Id = "gym", Pins = { 1 } }, 20, false)
	eq(s.travel, nil)
	eq(s.active, true)
	eq(s.car, nil)
	eq(s.serial, 1)
	Stream.apply(s, { Kind = "Stage", Stage = 2 }, 40, false)
	eq(s.stage, 2)
	Stream.apply(s, { Kind = "Complete" }, 60, false)
	eq(s.outcome, "won")
	Stream.apply(s, { Kind = "Home" }, 70, false)
	eq(s.outcome, "won", "home after winning")
	eq(Stream.inJob(s, signs()), false)
end)

test("failed is lost, home alone is ended, and a payout proves a win", function()
	local s = Stream.new()
	Stream.apply(s, { Kind = "Arrive" }, 0, false)
	Stream.apply(s, { Kind = "Failed" }, 5, false)
	eq(s.outcome, "lost")
	Stream.completed(s)
	eq(s.outcome, "lost")
	Stream.apply(s, { Kind = "Arrive" }, 10, false)
	eq(s.serial, 2)
	Stream.apply(s, { Kind = "Home" }, 15, false)
	eq(s.outcome, "ended")
	Stream.completed(s)
	eq(s.outcome, "won")
end)

test("a late outbound drive after arriving is ignored", function()
	local s = Stream.new()
	Stream.apply(s, { Kind = "Arrive" }, 0, false)
	Stream.apply(s, { Kind = "Drive" }, 5, false)
	eq(s.travel, nil)
	Stream.apply(s, { Kind = "Drive" }, 13, false)
	eq(s.travel, "out")
end)

test("objectives heard first count as a job found half done", function()
	local s = Stream.new()
	Stream.apply(s, { Kind = "Objectives", Pins = { 1, 2 }, Stage = "clear" }, 5, false)
	eq(s.serial, 1)
	eq(s.active, true)
	eq(#s.pins, 2)
	eq(s.phase, "clear")
	Stream.apply(s, { Kind = "Objectives", Pins = {} }, 6, false)
	eq(s.serial, 1, "same job")
end)

test("other players' cars are not ours", function()
	local s = Stream.new()
	Stream.applyPickup(s, { K = "Come", Plan = { Id = 7, Lead = 2 } }, 1, 0)
	eq(s.car, nil)
	Stream.applyPickup(s, { K = "Come", Plan = { Id = 8, Lead = 1 } }, 1, 0)
	Stream.applyPickup(s, { K = "Gone", Id = 7 }, 1, 1)
	eq(s.car.id, 8)
	Stream.applyPickup(s, { K = "Leave", Id = 8 }, 1, 2)
	eq(s.car, nil)
end)

test("a ride ends by own markers, by markers, or by time, never under the cover", function()
	local function ride(event)
		local s = Stream.new()
		Stream.apply(s, event, 0, true)
		return s
	end
	local s = ride({ Kind = "Drive" })
	Stream.reconcile(s, signs({ cover = true, ownMarker = true }), 50)
	eq(s.travel, "out", "under the cover")
	Stream.reconcile(s, signs({ markers = true }), 1)
	eq(s.travel, "out")
	Stream.reconcile(s, signs({ markers = true }), 1.2)
	eq(s.travel, nil)
	s = ride({ Kind = "Drive" })
	Stream.reconcile(s, signs({ ownMarker = true, markers = true }), 0.1)
	eq(s.travel, nil)
	s = ride({ Kind = "Return" })
	Stream.reconcile(s, signs({ markers = true }), 1.5)
	eq(s.travel, "back")
	Stream.reconcile(s, signs(), 2.2)
	eq(s.travel, nil)
	eq(Stream.inJob(s, signs()), false)
end)

test("the end screen holds between 2.5 and 18 s", function()
	local s = Stream.new()
	Stream.apply(s, { Kind = "Arrive" }, 0, false)
	Stream.apply(s, { Kind = "Complete" }, 10, false)
	Stream.reconcile(s, signs(), 12)
	eq(s.completeAt, 10)
	Stream.reconcile(s, signs({ hasRun = true }), 27)
	eq(s.completeAt, 10)
	Stream.reconcile(s, signs({ hasRun = true }), 28)
	eq(s.completeAt, nil)
end)

test("a job with no sign of life 4 s after arriving has ended", function()
	local s = Stream.new()
	Stream.apply(s, { Kind = "Arrive" }, 0, false)
	Stream.reconcile(s, signs({ hasRun = true }), 100)
	eq(s.active, true)
	Stream.reconcile(s, signs(), 100)
	eq(s.active, false)
	eq(s.outcome, "ended")
end)

test("talks, routes and doors are read, and junk is not", function()
	local s = Stream.new()
	Stream.apply(s, { Kind = "Talk", Ask = "", Choices = { { Id = "a" } }, Name = "Mei" }, 3, false)
	eq(s.talk.ask, nil)
	eq(s.talk.name, "Mei")
	Stream.apply(s, { Kind = "Door", In = 1 }, 10, false)
	eq(s.doorUntil, 11.65)
	local before = s.changes
	Stream.apply(s, { Kind = "Route", Ok = true, Points = 5 }, 10, false)
	eq(s.route.points, nil)
	eq(s.changes, before, "a route is not progress")
	Stream.apply(s, { Kind = "Nonsense" }, 10, false)
	Stream.apply(s, "text", 10, false)
	eq(s.changes, before)
end)

print(string.format("job-stream_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("job-stream_spec failed", 0)
end
