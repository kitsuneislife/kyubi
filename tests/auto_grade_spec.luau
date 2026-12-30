-- Run with `luau tests/auto_grade_spec.luau` from the repo root.
local Arbiter = require("../src/core/arbiter")
local Machine = require("../src/core/state-machine")
local AutoGrade = require("../src/games/calamity/activities/auto-grade")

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

local function setup()
	local world = { now = 100, did = {}, travel = "moving", settings = {}, note = "", foes = {}, busy = nil, spend = true }
	world.promo = { Route = "school", Full = true, Ready = false, Have = 0, Count = 1, Min = "Grade 1" }
	world.progress = { grade = "Grade 3", exp = 100, expNeed = 100, points = 0, level = 30, trial = nil }
	world.person = { id = "gojo", name = "Gojo", at = 5 }
	world.me = { at = 0, health = 100, inCombat = false }
	local function did(name)
		world.did[name] = (world.did[name] or 0) + 1
	end
	world.grade = AutoGrade.new({
		arbiter = Arbiter.new({
			clock = function()
				return world.now
			end,
			gate = function()
				return true
			end,
		}),
		promotion = {
			record = function()
				did("record")
				return world.promo
			end,
			progress = function()
				return world.progress
			end,
			person = function()
				return world.person
			end,
			passOver = function(id)
				did("passOver")
				world.passed = id
				world.person = world.other
			end,
			askForVouch = function(id, _now, done)
				did("ask")
				world.asked, world.answer = id, done
				return world.closed ~= true
			end,
		},
		phone = {
			note = function()
				return world.note
			end,
			clearNote = function()
				did("clearNote")
				world.note = ""
			end,
		},
		hands = {
			me = function()
				return world.me
			end,
			between = function(a, b)
				return math.abs(a - b)
			end,
			go = function(goal)
				world.went = goal
				return world.travel, "Going to " .. goal.label
			end,
			stay = function()
				did("stay")
			end,
			fight = function(foe)
				world.fought = foe.key
				return true, "Fighting " .. foe.key
			end,
		},
		foes = function()
			return world.foes
		end,
		spendPoints = function()
			did("spend")
			return world.spend
		end,
		setting = function(id)
			return world.settings[id]
		end,
		busy = function()
			return world.busy
		end,
	})
	function world.run(id, seconds)
		local activity = world.grade[id]
		for _ = 1, math.max(1, math.floor(seconds / TICK + 0.5)) do
			world.now += TICK
			activity:refresh(world.now, TICK)
			world.status = activity:step(TICK)
		end
		return world.status.text
	end
	function world.ready(id)
		world.now += TICK
		world.grade[id]:refresh(world.now, TICK)
		return world.grade[id]:ready()
	end
	return world
end

test("the vouch machine is well formed", function()
	Machine.check(setup().grade.vouch.definition)
end)

test("asks for the record only when it matters", function()
	local world = setup()
	world.progress.exp = 10
	eq((world.ready("vouch")), false)
	eq(world.did.record, nil)
	world.progress.exp = 100
	eq((world.ready("vouch")), true)
	eq(world.did.record, 1)
end)

test("walks up, stands a moment, asks once, and is done", function()
	local world = setup()
	world.ready("vouch")
	world.grade.vouch:start()
	eq(world.run("vouch", 1), "Going to Gojo")
	world.travel = "arrived"
	world.run("vouch", 0.4)
	eq(world.did.ask, nil, "too soon")
	world.run("vouch", 0.6)
	eq(world.asked, "gojo")
	eq(world.grade.vouch:busy(), true)
	world.answer(true)
	world.run("vouch", 0.2)
	eq(world.status.phase, "done")
	eq(world.did.ask, 1)
end)

test("a refusal counts, and three stop it", function()
	local world = setup()
	world.travel = "arrived"
	for _ = 1, 3 do
		eq((world.ready("vouch")), true)
		world.grade.vouch:start()
		world.run("vouch", 1.2)
		world.answer(false)
		world.run("vouch", 0.2)
		world.grade.vouch:stop("done")
	end
	local ok, reason = world.ready("vouch")
	eq(ok, false)
	eq(reason, "Nobody vouched. They may want more from you first")
	world.promo = table.clone(world.promo)
	world.promo.Have, world.promo.Count = 1, 2
	eq((world.ready("vouch")), true, "a vouch from elsewhere opens it again")
end)

test("someone out of reach, or who never answers, is passed over", function()
	local world = setup()
	world.other = { id = "nanami", name = "Nanami", at = 9 }
	world.ready("vouch")
	world.grade.vouch:start()
	world.travel = "aside"
	world.run("vouch", 0.1)
	eq(world.passed, "gojo")
	world.other, world.travel = nil, "arrived"
	world.run("vouch", 1.2)
	eq(world.asked, "nanami")
	world.run("vouch", 33)
	eq(world.passed, "nanami")
	world.run("vouch", 5)
	eq(world.status.phase, "done")
	eq(world.did.ask, 1)
end)

test("a new run asks again after three refusals", function()
	local world = setup()
	world.grade.gate.asked = 3
	world.grade.gate.have = 0
	eq((world.ready("vouch")), false)
	world.grade.vouch:newRun()
	eq((world.ready("vouch")), true)
end)

test("an assessment that never begins does not hold the turn", function()
	local world = setup()
	world.promo.Assessing, world.note = true, ""
	eq((world.ready("assess")), true)
	world.grade.assess:start()
	world.run("assess", 50)
	eq(world.status.phase, "running")
	world.run("assess", 15)
	eq(world.status.phase, "setAside")
	eq(world.status.why, "the assessment has not begun")
end)

test("another route is said, never guessed", function()
	local world = setup()
	world.promo.Route = "freelance"
	local ok, reason = world.ready("vouch")
	eq(ok, false)
	eq(string.find(reason, "not automatic", 1, true) ~= nil, true)
end)

test("points come before the assessment, only when allowed", function()
	local world = setup()
	world.promo.Ready = true
	world.progress.points = 4
	eq((world.ready("stats")), false)
	world.settings.FarmAutoStats = true
	eq((world.ready("stats")), true)
	world.spend = false
	world.run("stats", 0.1)
	eq((world.ready("stats")), false, "a shrine that does not work is left alone for a while")
end)

test("a shrine that takes no points is left after 60 s", function()
	local world = setup()
	world.promo.Ready = true
	world.progress.points = 4
	world.settings.FarmAutoStats = true
	world.run("stats", 50)
	world.progress.points = 3
	world.run("stats", 50)
	eq((world.ready("stats")), true, "points were spent meanwhile")
	world.me.at = 500
	world.run("stats", 50)
	eq((world.ready("stats")), true, "it was still on the way")
	world.run("stats", 15)
	eq((world.ready("stats")), false)
end)

test("says what only the player can solve", function()
	local world = setup()
	local function needs(change)
		for key, value in change do
			world[key] = value
		end
		world.ready("vouch")
		local need = world.grade.vouch:needs()
		return need and need.kind
	end
	eq(needs({}), nil, "it asks by itself")
	world.settings.FarmAutoVouch = false
	eq(needs({}), "vouch")
	world.promo.Ready = true
	eq(needs({}), "assessment")
	world.promo.Ready, world.promo.Have, world.progress.level = false, 1, 12
	eq(needs({}), "level")
end)

test("never starts an assessment, fights in one that runs", function()
	local world = setup()
	world.promo.Ready = true
	world.settings.FarmAutoAssess = true
	local ok, reason = world.ready("assess")
	eq(ok, false)
	eq(reason, "Assessment ready. Take it from the phone (N)")
	world.progress.trial = { data = {}, at = 9 }
	world.foes = { { key = "examiner" } }
	eq((world.ready("assess")), true)
	eq(world.run("assess", 0.1), "Fighting examiner")
	world.foes = {}
	eq(world.run("assess", 0.1), "Going to the assessment")
end)

print(`{passed} passed, {failed} failed`)
if failed > 0 then
	error("specs failed", 0)
end
