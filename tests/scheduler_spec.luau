-- Run with `luau tests/scheduler_spec.luau` from the repo root.
local ErrorLog = require("../src/core/error-log")
local Scheduler = require("../src/core/scheduler")
local Scope = require("../src/core/scope")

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

local function setup(budget)
	local world = { now = 100, connected = true, ran = {}, labels = {} }
	local function clock()
		return world.now
	end
	world.log = ErrorLog.new({ clock = clock })
	world.scheduler = Scheduler.new({
		clock = clock,
		budget = budget,
		log = world.log,
		connect = function(step)
			world.step = step
			return {
				Disconnect = function()
					world.connected = false
				end,
			}
		end,
		profileBegin = function(label)
			table.insert(world.labels, label)
		end,
		profileEnd = function()
			table.insert(world.labels, "end")
		end,
	})
	function world.add(name, rate, cost)
		world.ran[name] = 0
		return world.scheduler:add({
			name = name,
			rate = rate,
			run = function(dt)
				world.ran[name] += 1
				world.dt = dt
				world.now += cost or 0
			end,
		})
	end
	function world.frames(count, length)
		for _ = 1, count do
			world.now += length or 1 / 60
			world.step()
		end
	end
	return world
end

local function near(actual, expected, margin, what)
	if math.abs(actual - expected) > margin then
		error(`{what}: expected about {expected}, got {actual}`, 2)
	end
end

test("each job keeps its own rate, and one without a rate runs every frame", function()
	local world = setup()
	world.add("frame")
	world.add("fast", 10)
	world.add("slow", 1)
	world.frames(600)
	eq(world.ran.frame, 600)
	near(world.ran.fast, 100, 1, "fast")
	near(world.ran.slow, 10, 1, "slow")
end)

test("a job is told how long it has been since its last run", function()
	local world = setup()
	world.add("a", 2)
	world.frames(1)
	near(world.dt, 0.5, 0.02, "first")
	world.frames(30)
	near(world.dt, 0.5, 0.02, "second")
end)

test("a long freeze causes one run, not a burst", function()
	local world = setup()
	world.add("a", 10)
	world.frames(1)
	world.now += 60
	world.frames(3)
	eq(world.ran.a, 2)
end)

test("a frame stops at its budget, and the rest runs in the next ones", function()
	local world = setup(0.002)
	for _, name in { "a", "b", "c", "d" } do
		world.add(name, 1, 0.0015)
	end
	world.frames(1)
	eq(world.ran.a + world.ran.b + world.ran.c + world.ran.d, 2)
	world.frames(1)
	for _, name in { "a", "b", "c", "d" } do
		eq(world.ran[name], 1, name)
	end
end)

test("no job starves when the work never fits", function()
	local world = setup(0.002)
	for _, name in { "a", "b", "c" } do
		world.add(name, 60, 0.01)
	end
	world.add("slow", 5, 0.01)
	world.frames(300)
	for name, count in world.ran do
		assert(count > 20, name .. " ran " .. count)
	end
end)

test("a failing job does not stop the others, and stops itself after five errors", function()
	local world = setup()
	local calls = 0
	world.scheduler:add({
		name = "bad",
		rate = 10,
		run = function()
			calls += 1
			error("boom")
		end,
	})
	world.add("good", 10)
	world.frames(120)
	eq(calls, 5)
	near(world.ran.good, 20, 1, "good")
	assert(string.find(world.log:stoppedText("bad"), "boom"))
	eq(world.log:stoppedText("good"), nil)
	world.log:reset("bad")
	world.frames(10)
	assert(calls > 5, "it runs again after a reset")
end)

test("a job that waits does not overlap itself or block the others", function()
	local world = setup()
	local started, thread = 0, nil
	world.scheduler:add({
		name = "call",
		rate = 10,
		run = function()
			started += 1
			thread = coroutine.running()
			coroutine.yield()
			error("late")
		end,
	})
	world.add("other", 10)
	world.frames(60)
	eq(started, 1)
	near(world.ran.other, 10, 1, "other")
	coroutine.resume(thread)
	eq(#world.log:entries(), 1, "an error after the wait is logged")
	world.frames(1)
	eq(started, 2)
end)

test("a job that has not returned after 10 s is named once per run", function()
	local world = setup()
	local thread
	world.scheduler:add({
		name = "stuck",
		rate = 10,
		run = function()
			thread = coroutine.running()
			coroutine.yield()
		end,
	})
	world.add("other", 10)
	world.frames(9, 1)
	eq(#world.log:entries(), 0, "too early")
	world.frames(20, 1)
	local entries = world.log:entries()
	eq(#entries, 1)
	eq(entries[1].feature, "stuck")
	eq(entries[1].count, 1)
	assert(string.find(entries[1].message, "has not returned after 10 s", 1, true), entries[1].message)
	eq(world.log:stoppedText("stuck"), nil)
	coroutine.resume(thread)
	world.frames(20, 1)
	eq(entries[1].count, 2, "the next run is watched too")
end)

test("stats count runs, errors and time per job", function()
	local world = setup()
	local cost = 0.001
	world.scheduler:add({
		name = "scan",
		rate = 1,
		run = function()
			world.now += cost
			cost += 0.002
		end,
	})
	world.scheduler:add({ name = "bad", rate = 1, run = function()
		error("boom")
	end })
	world.scheduler:add({ name = "call", rate = 1, run = coroutine.yield })
	world.frames(2, 1)
	world.frames(1, 0.5)
	local by = {}
	for _, stat in world.scheduler:stats() do
		by[stat.name] = stat
	end
	eq(by.scan.runs, 2)
	eq(by.scan.errors, 0)
	near(by.scan.average, 0.002, 1e-6, "average")
	near(by.scan.worst, 0.003, 1e-6, "worst")
	eq(by.scan.waiting, nil)
	eq(by.bad.errors, 2)
	eq(by.call.runs, 1)
	near(by.call.waiting, 1.5, 0.1, "waiting")
end)

test("pausing one job or all of them leaves the paused time out of dt", function()
	local world = setup()
	local job = world.add("a", 10)
	world.add("b", 10)
	world.frames(1)
	job:pause()
	world.frames(60)
	eq(world.ran.a, 1)
	assert(world.ran.b > 5)
	job:resume()
	world.scheduler:pause()
	local before = world.ran.b
	world.frames(600)
	eq(world.ran.a + world.ran.b, 1 + before)
	world.scheduler:resume()
	world.frames(1)
	eq(world.ran.a, 2)
	near(world.dt, 0.1, 0.02, "dt")
end)

test("a job can remove itself or a later one while the frame runs", function()
	local world = setup()
	local later
	local first
	first = world.scheduler:add({
		name = "first",
		run = function()
			later:destroy()
			first:destroy()
		end,
	})
	later = world.add("later")
	world.frames(3)
	eq(world.ran.later, 0)
	first:destroy()
	world.add("first", 1)
end)

test("a feature's scope removes its job, the script's scope ends the loop", function()
	local world = setup()
	local script = Scope.new("kyubi")
	script:add(world.scheduler)
	local feature = script:child("esp")
	feature:add(world.scheduler:add({ name = "scan", rate = 1, run = coroutine.yield }))
	world.add("other", 10)
	world.frames(1)
	feature:clean()
	world.add("scan", 10)
	world.frames(1)
	eq(world.ran.scan, 1)
	script:clean()
	eq(world.connected, false)
	world.frames(60)
	eq(world.ran.scan, 1)
	eq(pcall(world.add, "late", 1), false)
	world.scheduler:destroy()
end)

test("each run is one balanced profiler label", function()
	local world = setup()
	world.add("scan", 1)
	world.frames(1)
	eq(table.concat(world.labels, ","), "scan,end")
end)

test("declaration mistakes are errors", function()
	local world = setup()
	world.add("a", 1)
	eq(pcall(world.add, "a", 1), false)
	eq(pcall(world.add, "b", 0), false)
	eq(pcall(world.add, "c", -1), false)
	eq(pcall(world.add, "d", math.huge), false)
end)

print(string.format("scheduler_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("scheduler_spec failed", 0)
end
