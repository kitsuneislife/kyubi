-- The goals of the whole built bundle in the fake Roblox of tests/harness: no goal may starve another.
-- Run: build/build.sh && tests/harness/pack.sh && luau tests/goal-scenarios_spec.luau
-- Positions and answers are scripted here; nothing says how the real game behaves.
local Scenario = require("./harness/scenario")

local Vector3 = Scenario.Vector3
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
local function booted()
	local s = Scenario.boot()
	local problem = s.bootProblem()
	if problem then
		error("did not boot: " .. problem, 2)
	end
	return s
end
local function clean(s)
	local e = s.world.sched.errors[1]
	if e then
		error(e.message .. "\n" .. e.trace, 2)
	end
end
-- Open quests to go somewhere, in this order
local function goQuests(s, places)
	local list = {}
	for index, at in places do
		table.insert(list, ('{"id":"q%d","s":1,"k":"go","ti":"Harness go %d","p":{"a":[%.1f,%.1f,%.1f],"n":"there"},"rows":[]}'):format(index, index, at.X, at.Y, at.Z))
	end
	s.attribute("QuestBook", ('{"q":[%s],"o":[],"t":"q1"}'):format(table.concat(list, ",")))
end
local function secondsTo(s, at, limit: number): number?
	local since = s.world.sched.now
	local there = s.advance(limit, function()
		return (s.position() - at).Magnitude < 12
	end)
	return if there then s.world.sched.now - since else nil
end

test("a phone that never clocks in leaves the turn to the quests, and is asked again later", function()
	local s = booted()
	local place = s.position() + Vector3.new(200, 0, 0)
	goQuests(s, { place })
	s.toggle("FarmEnabled", true)
	s.option("FarmQueueOn", { "jobs", "quests" })
	assert(secondsTo(s, place, 60), "the quests never got their turn: " .. s.status())
	assert(#s.called("Phone", "In") > 1, "one try is not enough")
	local since = s.world.sched.now
	s.advance(400)
	assert(#s.called("Phone", "In", since) > 0, "never tried again: " .. s.status())
	clean(s)
end)

test("a quest place that cannot be reached is set aside, and the next quest runs", function()
	local s = booted()
	local from = s.position()
	local place = from + Vector3.new(200, 0, 0)
	goQuests(s, { from + Vector3.new(-60, -400, 0), place })
	s.toggle("FarmAutoClanQuests", true)
	local took = secondsTo(s, place, 170)
	assert(took and took < 110, "the next quest waited " .. tostring(took) .. " s: " .. s.status())
	clean(s)
end)

test("while something else has the character, the status says what", function()
	local s = booted()
	s.toggle("FarmAutoPhoneJobs", true)
	s.advance(3)
	local function says(text: string)
		s.advance(1)
		assert(s.status() == text, ("expected %s, got %s"):format(text, s.status()))
	end
	s.toggle("MoveFly", true)
	says("Paused: you are flying")
	s.toggle("MoveFly", false)
	s.attribute("InCutscene", true)
	says("Paused: a cutscene")
	s.attribute("InCutscene", nil)
	s.attribute("StoryScene", "harness")
	says("Paused: a story scene")
	s.attribute("StoryScene", nil)
	s.tree.setAttr(s.world.character, "HeldAt", 1)
	says("Paused: something holds you")
	s.tree.setAttr(s.world.character, "HeldAt", nil)
	s.advance(1)
	assert(not s.status():find("^Paused"), "still paused: " .. s.status())
	clean(s)
end)

print(("goal-scenarios_spec: %d passed, %d failed"):format(passed, failed))
if failed > 0 then
	error("goal-scenarios_spec failed", 0)
end
