-- Run with `luau tests/error-log_spec.luau` from the repo root.
local ErrorLog = require("../src/core/error-log")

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

local function setup()
	local world = { now = 100, new = {}, stops = {} }
	world.log = ErrorLog.new({
		clock = function()
			return world.now
		end,
		onNew = function(entry)
			table.insert(world.new, entry.message)
		end,
		onStop = function(feature, message)
			table.insert(world.stops, feature .. ": " .. message)
		end,
	})
	return world, world.log
end

test("a repeated error is kept once with a count", function()
	local world, log = setup()
	log:report("Raid", "no zone")
	world.now += 20
	log:report("Raid", "no zone")
	log:report("Boss farm", "no zone")
	local entries = log:entries()
	eq(#entries, 2)
	eq(entries[1].count, 2)
	eq(entries[1].firstAt, 100)
	eq(entries[1].lastAt, 120)
	eq(#world.new, 2)
end)

test("the fifth failure in ten seconds stops the feature, once", function()
	local world, log = setup()
	for _ = 1, 4 do
		log:report("Raid", "boom")
		world.now += 2.5
	end
	eq(log:stoppedText("Raid"), nil)
	log:report("Raid", "other")
	log:report("Raid", "other")
	eq(#world.stops, 1)
	eq(world.stops[1], "Raid: other")
	assert(string.find(log:stoppedText("Raid"), "other", 1, true))
	eq(log:stoppedText("Boss farm"), nil)
end)

test("failures spread over more than ten seconds do not stop it", function()
	local world, log = setup()
	for _ = 1, 50 do
		log:report("Raid", "boom")
		world.now += 2.625
	end
	eq(#world.stops, 0)
end)

test("run passes values, records errors, and skips a stopped feature until reset", function()
	local _, log = setup()
	local calls = 0
	local ok, a, b, c = log:run("Raid", function(x, y)
		return y, nil, x
	end, 1, 2)
	eq(ok, true)
	eq(a, 2)
	eq(b, nil)
	eq(c, 1)
	local function fail()
		calls += 1
		error("boom")
	end
	for _ = 1, 8 do
		eq(log:run("Raid", fail), false)
	end
	eq(calls, 5)
	log:reset("Raid")
	eq(log:stoppedText("Raid"), nil)
	eq(log:run("Raid", fail), false)
	eq(calls, 6)
end)

test("messages that always differ do not grow without limit", function()
	local world, log = setup()
	for index = 1, 500 do
		log:report("Raid", "bad " .. index)
	end
	local entries = log:entries()
	eq(#entries, 200)
	eq(entries[200].message, "bad 500")
	eq(#world.new, 500)
end)

test("a callback that fails neither escapes nor hides the failure", function()
	local now, stops = 100, 0
	local log = ErrorLog.new({
		clock = function()
			return now
		end,
		onNew = function()
			error("row is gone")
		end,
		onStop = function()
			stops += 1
			error("exit failed")
		end,
	})
	for index = 1, 6 do
		eq(log:run("Raid", error, "boom " .. index), false)
	end
	eq(stops, 1)
	assert(log:stoppedText("Raid"))
	local text = ""
	for _, entry in log:entries() do
		text ..= entry.message .. ";"
	end
	assert(string.find(text, "row is gone", 1, true), text)
	assert(string.find(text, "exit failed", 1, true), text)
end)

print(string.format("error-log_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("error-log_spec failed", 0)
end
