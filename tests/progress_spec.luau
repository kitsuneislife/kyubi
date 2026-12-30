-- Stuck detection and being sent back. Run: luau tests/progress_spec.luau
local Progress = require("../src/games/calamity/decide/progress")
local Route = require("../src/games/calamity/decide/route")

local passed, failed = 0, 0
local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end
local function eq(actual: any, expected: any, what: string?)
	if actual ~= expected then
		error((what or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
	end
end

local p = Route.point

-- Feeds a constant distance for some seconds and returns each step with its time.
local function stall(progress: Progress.Progress, seconds: number): { { at: number, step: string } }
	local steps = {}
	local dt = 0.25
	for frame = 1, math.floor(seconds / dt) do
		local step = Progress.watch(progress, dt, 100)
		if step then
			table.insert(steps, { at = frame * dt, step = step })
		end
	end
	return steps
end

test("stuck steps come at 5.5, 10.5 and 16 seconds", function()
	local steps = stall(Progress.new(), 16)
	eq(#steps, 3)
	eq(steps[1].step, "retarget")
	eq(steps[1].at, 5.5)
	eq(steps[2].step, "around")
	eq(steps[2].at, 10.5)
	eq(steps[3].step, "failed")
	eq(steps[3].at, 16)
end)

test("2.5 studs closer starts the count again", function()
	local progress = Progress.new()
	stall(progress, 5)
	eq(Progress.watch(progress, 0.25, 97.6), nil)
	eq(progress.idle > 5, true, "2.4 studs is not progress")
	Progress.watch(progress, 0.25, 97.5)
	eq(progress.idle, 0)
end)

test("steady flight is never stuck", function()
	local progress = Progress.new()
	for frame = 1, 600 do
		eq(Progress.watch(progress, 0.1, 1000 - frame), nil)
	end
end)

test("a target that moves away does not hide being stuck", function()
	local progress = Progress.new()
	local failed = false
	for frame = 1, 200 do
		if frame % 20 == 0 then
			Progress.rebase(progress)
		end
		failed = failed or Progress.watch(progress, 0.1, 100 + frame) == "failed"
	end
	eq(failed, true)
end)

local function push(progress: Progress.Progress, now: number, distance: number): string?
	Progress.wrote(progress, p(0, 0, 0))
	return Progress.seen(progress, now, p(distance, 0, 0))
end

test("three send-backs in ten seconds end the trip", function()
	local progress = Progress.new()
	eq(push(progress, 0, 14), nil)
	eq(push(progress, 4, 20), nil)
	eq(push(progress, 9, 30), "sent_back")
end)

test("send-backs spread over time do not", function()
	local progress = Progress.new()
	for i = 0, 5 do
		eq(push(progress, i * 6, 20), nil)
	end
end)

test("small corrections and one long jump are not send-backs", function()
	local progress = Progress.new()
	for i = 0, 5 do
		eq(push(progress, i, 13), nil)
	end
	eq(push(progress, 6, 300), "teleported")
	eq(push(progress, 7, 14), nil)
end)

test("without a write there is nothing to compare", function()
	local progress = Progress.new()
	Progress.wrote(progress, p(0, 0, 0))
	Progress.wrote(progress, nil)
	eq(Progress.seen(progress, 0, p(500, 0, 0)), nil)
end)

print(string.format("progress_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("progress_spec failed", 0)
end
