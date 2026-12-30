-- resume spec: run with `luau tests/resume_spec.luau` from the repo root.
local Resume = require("../src/games/calamity/resume-record")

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
local function eq(got, want)
	if got ~= want then
		error(string.format("expected %s, got %s", tostring(want), tostring(got)), 2)
	end
end

local function on(...)
	local set = {}
	for _, id in { ... } do
		set[id] = true
	end
	return function(id)
		return set[id] == true
	end
end
local function resumed(record, jobId, now)
	return table.concat(Resume.accept(record, jobId, now), ",")
end

test("what was running carries on in the next server", function()
	local record = Resume.build(on("FarmAutoRaid", "ParryEnabled", "MoveFly"), "a", 100)
	eq(resumed(record, "b", 130), "FarmAutoRaid,ParryEnabled")
end)

test("nothing is recorded when no farm runs", function()
	eq(Resume.build(on("ParryEnabled", "InstaKillEnabled", "FarmAutoStats"), "a", 100), nil)
end)

test("the reroll farm carries on alone, without the reincarnate consent", function()
	local record = Resume.build(on("FarmReroll", "FarmRerollReincarnate", "FarmAutoRaid", "ParryEnabled"), "a", 100)
	eq(resumed(record, "b", 130), "FarmReroll")
end)

test("same server, old or future records do nothing", function()
	local record = Resume.build(on("FarmGoal"), "a", 100)
	eq(resumed(record, "b", 130), "FarmGoal")
	record = Resume.build(on("FarmAutoRaid"), "a", 100)
	eq(resumed(record, "a", 130), "")
	eq(resumed(record, "b", 1000), "")
	eq(resumed(record, "b", 50), "")
end)

test("a damaged record does nothing and cannot switch other toggles", function()
	eq(resumed(nil, "b", 130), "")
	eq(resumed({ at = "x", activities = {} }, "b", 130), "")
	eq(resumed({ jobId = "a", at = 100, activities = "FarmAutoRaid" }, "b", 130), "")
	eq(resumed({ jobId = "a", at = 0 / 0, activities = { "FarmAutoRaid" } }, "b", 130), "")
	eq(resumed({ jobId = "a", at = 100, activities = { "FarmRerollReincarnate", 3 } }, "b", 130), "")
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("resume spec failed")
end
