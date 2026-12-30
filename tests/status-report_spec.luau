-- Run with `luau tests/status-report_spec.luau` from the repo root.
local Report = require("../src/games/calamity/status-report")
local Panel = require("../src/ui/status")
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

local function input(changes)
	local base = {
		goal = "Level up", running = true, paused = false, state = "running", text = "Fighting Jogo", note = "",
		activity = "boss", names = { boss = "Boss farm", raid = "Raids" }, plan = { "boss", "raid" },
	}
	for key, value in changes do
		base[key] = value
	end
	return base
end

test("each state of the goals has its state in the panel", function()
	local cases = {
		{ "off", { running = false } },
		{ "ready", { running = false, text = "Off", state = "off" } },
		{ "paused", { running = false, paused = true, text = "Paused" } },
		{ "working", {} },
		{ "working", { state = "finishing" } },
		{ "waiting", { state = "waiting", activity = nil, text = "Waiting: the raid to end" } },
		{ "waiting", { state = "blocked", text = "Only defending: this raid is not in the plan" } },
		{ "paused", { hold = "Paused: you are dead" } },
		{ "paused", { manual = "you are flying" } },
	}
	for index, case in cases do
		local given = input(case[2])
		if index == 1 then
			given.goal = nil
		end
		local raw = Report.build(given)
		eq(raw.state, case[1], index)
		eq(Panel.fill(raw).state, case[1], index)
	end
end)

test("the player is called only when nothing else can run", function()
	local raw = Report.build(input({ state = "blocked", needs = "Your order is empty" }))
	eq(raw.state, "attention")
	eq(raw.headline, "Your order is empty")
	eq(Report.build(input({ needs = "Curse 60" })).state, "working", "a raid is finished first")
	eq(Report.build(input({ needs = "Curse 60", running = false })).state, "ready")
end)

test("what only the player can solve is a step while something else runs", function()
	local given = input({ needs = "Needs a vouch", steps = { { text = "3 stat points to spend" } } })
	local steps = Report.build(given).steps
	eq(steps[1].text, "Needs a vouch")
	eq(steps[2].text, "3 stat points to spend")
	eq(#given.steps, 1, "the input is left alone")
	given.state, given.text = "waiting", "Waiting: Jogo is back in 2:00"
	local raw = Report.build(given)
	eq(raw.state, "attention")
	eq(raw.why, "Waiting: Jogo is back in 2:00")
	eq(#raw.steps, 1, "said twice")
end)

test("progress, counts, steps and held settings reach the panel, and a change in them is told", function()
	local given, told = input({ session = { { label = "Jobs done", text = "1" } } }), 0
	local reporter = Report.new(function()
		return given
	end, function()
		return 0
	end)
	reporter:onChange(function()
		told += 1
	end)
	reporter:step()
	eq(told, 1, "nothing new")
	given = input({
		session = { { label = "Jobs done", text = "2" } },
		progress = { label = "Until it stops", value = 30, max = 60, text = "Level 30 of 60" },
		steps = { { text = "3 stat points to spend" } },
		held = { FarmRaidArena = "Reroll sets this while it runs" },
	})
	reporter:step()
	eq(told, 2, "a count")
	local panel = Panel.fill(reporter:report())
	eq(panel.session[1].text, "2")
	eq(panel.progress.ratio, 0.5)
	eq(panel.steps[1].text, "3 stat points to spend")
	eq(panel.held.FarmRaidArena, "Reroll sets this while it runs")
end)

test("a report says what, why and what follows", function()
	local raw = Report.build(input({ note = "Raids: no key" }))
	eq(raw.headline, "Fighting Jogo")
	eq(raw.why, "Boss farm. Raids: no key")
	eq(raw.nextUp, "Raids.") -- the window writes "Next: " before it
	eq(raw.activities.boss.running, true)
	eq(Report.build(input({ activity = "raid" })).nextUp, nil)
	eq(Report.build(input({ state = "finishing" })).why, "Boss farm. This is finished first.")
	eq(Report.build(input({ running = false, text = "Finished: level 60 reached" })).why, "Finished: level 60 reached.")
end)

test("the button says Pause while the goal only waits for the player", function()
	eq(Panel.fill(Report.build(input({ manual = "you are flying" }))).action.id, "pause")
	eq(Panel.fill(Report.build(input({ running = false, paused = true }))).action.id, "resume")
end)

test("a change is told at once, the same thing every few seconds", function()
	local now, given, told = 0, input({}), 0
	local reporter = Report.new(function()
		return given
	end, function()
		return now
	end)
	local stop = reporter:onChange(function()
		told += 1
	end)
	eq(told, 1, "at the start")
	now = 1
	reporter:step()
	eq(told, 1, "nothing new")
	given = input({ text = "Resting" })
	reporter:step()
	eq(told, 2, "a change")
	now += Report.BEAT
	reporter:step()
	eq(told, 3, "the beat")
	stop()
	now += Report.BEAT
	reporter:step()
	eq(told, 3, "after stop")
end)

test("a broken listener costs only itself", function()
	local errors, told = 0, 0
	local reporter = Report.new(function()
		return input({})
	end, function()
		return 0
	end, function()
		errors += 1
	end)
	reporter:onChange(function()
		error("broken")
	end)
	reporter:onChange(function()
		told += 1
	end)
	eq(errors, 2)
	eq(told, 1)
end)

print(string.format("status-report: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("status-report failed", 0)
end
