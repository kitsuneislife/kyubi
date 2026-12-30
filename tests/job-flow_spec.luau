-- Run with `luau tests/job-flow_spec.luau` from the repo root.
local Flow = require("../src/games/calamity/decide/job-flow")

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

local function facts(change)
	local base = {
		inRaid = false,
		phone = "off",
		note = "",
		complete = false,
		inJob = false,
		car = false,
		talking = false,
		prepared = true,
		sinceJob = 100,
		wanted = 0,
		maxLost = 3,
		record = Flow.newRecord(),
	}
	for key, value in change or {} do
		base[key] = value
	end
	return base
end
local function next_(state, change)
	return (Flow.next(state, facts(change), 0))
end

test("the whole journey, in order", function()
	local steps = {
		{ {}, "ClockIn" },
		{ { phone = "waiting" }, "WaitCall" },
		{ { call = "ringing" }, "Answer" },
		{ { call = "talking" }, "Answer" },
		{ { car = true }, "Board" },
		{ { travel = "out" }, "Transit" },
		{ { inJob = true }, "Objective" },
		{ { inJob = true, talking = true }, "Talk" },
		{ { inJob = true, verb = "boss" }, "Boss" },
		{ { inJob = true, verb = "exit" }, "Leave" },
		{ { complete = true }, "Return" },
		{ { travel = "back" }, "Return" },
		{ { phone = "waiting" }, "Check" },
	}
	local state = "Check"
	for index, step in steps do
		state = next_(state, step[1]) or state
		eq(state, step[2], "step " .. index)
	end
end)

test("clocking in waits for readiness and for the last job to settle", function()
	eq(next_("Check", { prepared = false }), nil)
	eq(next_("Check", { sinceJob = 1 }), nil)
	eq(next_("Check", { phone = "waiting" }), "WaitCall")
end)

test("a call missed while paused is answered", function()
	eq(Flow.derive("WaitCall", facts({ call = "ringing" })), "Answer")
	eq(next_("WaitCall", { call = "ringing" }), "Answer")
end)

test("resume lands where the game is", function()
	eq(Flow.derive("Check", facts({ travel = "out", inJob = true })), "Transit")
	eq(Flow.derive("Check", facts({ inJob = true })), "Objective")
	eq(Flow.derive("Objective", facts()), "Check")
	eq(Flow.derive("WaitCall", facts({ phone = "waiting" })), nil)
	eq(Flow.derive("WaitCall", facts()), "Check")
end)

test("a job that vanishes goes through Return", function()
	eq(next_("Objective", {}), "Return")
	eq(next_("Board", {}), "WaitCall")
end)

test("calls in a raid are ignored, and say so", function()
	local ready, reason = Flow.ready(facts({ inRaid = true, call = "ringing" }))
	eq(ready, false)
	eq(reason, "In a raid. Calls are ignored")
end)

test("the phone's vouch block and another route are named", function()
	eq(select(2, Flow.ready(facts({ note = "Get a Vouch first" }))), "The phone is blocked: get a vouch first")
	eq((Flow.ready(facts({ note = "Get a Vouch first", phone = "waiting" }))), true)
	eq((Flow.ready(facts({ route = "other" }))), false)
	eq((Flow.ready(facts({ route = "school" }))), true)
	eq((Flow.ready(facts({ route = "other", inJob = true }))), true, "a started job is played")
end)

test("each job counts once; three losses stop, a win clears them", function()
	local record = Flow.newRecord()
	eq(Flow.count(record, 1, nil, "Gym"), false)
	eq(Flow.count(record, 1, "lost", "Gym"), true)
	eq(Flow.count(record, 1, "lost", "Gym"), false)
	Flow.count(record, 2, "won", "Gym")
	eq(record.lostInRow, 0)
	for serial = 3, 5 do
		Flow.count(record, serial, "lost", "Gym")
	end
	eq(select(2, Flow.ready(facts({ record = record }))), "Stopped: 3 jobs failed in a row. Last: Gym")
	eq(next_("Return", { record = record }), "Done")
	Flow.count(record, 6, "ended", "Gym")
	eq(record.done, 6)
	eq(record.lost, 4)
end)

test("the wanted number of jobs ends the run", function()
	local record = Flow.newRecord()
	Flow.count(record, 1, "won", "Gym")
	eq(select(2, Flow.ready(facts({ record = record, wanted = 1 }))), "Jobs done: 1 of 1")
	eq((Flow.ready(facts({ record = record, wanted = 2 }))), true)
end)

print(string.format("job-flow_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("job-flow_spec failed", 0)
end
