-- Run with `luau tests/grade-gate_spec.luau` from the repo root.
local Gate = require("../src/games/calamity/decide/grade-gate")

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

local function facts(change, promo)
	local base = {
		promo = { Route = "school", Full = true, Ready = true, Assessing = false, Have = 1, Count = 1, Min = "Grade 1" },
		grade = "Semi-Grade 1",
		exp = 9660,
		expNeed = 9660,
		vouchNote = false,
		inTrial = false,
		level = 45,
		points = 0,
		spendPoints = true,
		prepared = true,
		prepareText = "Healing",
		vouch = true,
		asked = 0,
		hasPerson = true,
		assess = false,
		canStart = false,
		health = 100,
		hunger = 90,
		canFight = true,
	}
	for key, value in promo or {} do
		base.promo[key] = value
	end
	for key, value in change or {} do
		base[key] = value
	end
	return base
end
local function state(change, promo)
	local blocker = Gate.blocker(facts(change, promo))
	return blocker.state, blocker.text
end

test("each blocker alone", function()
	eq((state()), "Ready")
	eq((state({ inTrial = true })), "Assess")
	eq((state(nil, { Assessing = true })), "Assess")
	eq(select(2, state({ exp = 4120 }, { Full = false, Ready = false })), "Grade 1: 4,120 of 9,660 grade EXP. Doing a job")
	eq(select(2, state(nil, { Ready = false, Have = 0 })), "Vouches: 0 of 1. Asking for one")
	eq(select(2, state({ level = 36 }, { Ready = false })), "Level 36. Grade 1 usually needs 40")
	eq((state({ points = 12 })), "SpendPoints")
	eq((state({ prepared = false })), "Prepare")
end)

test("EXP comes before vouches, points before health", function()
	eq((state({ exp = 1, points = 5, level = 1 }, { Full = false, Ready = false, Have = 0 })), "FillExp")
	eq((state({ points = 5, prepared = false })), "SpendPoints")
	eq((state({ exp = 1, vouchNote = true }, { Full = false, Ready = false, Have = 0 })), "GetVouch")
end)

test("no promotion record yet: keep asking", function()
	local missing = facts()
	missing.promo = nil
	eq(Gate.blocker(missing).state, "Check")
end)

test("other routes are shown as not automatic, the top grade ends it", function()
	local where, text = state(nil, { Route = "somewhere" })
	eq(where, "Done")
	eq(string.find(text, "somewhere", 1, true) ~= nil, true)
	eq((state({ grade = "Special Grade" })), "Done")
end)

test("vouches: switch off, nobody here, three refusals", function()
	local none = { Ready = false, Have = 0 }
	eq((state({ vouch = false }, none)), "Done")
	eq(select(2, state({ hasPerson = false }, none)), "Needs a vouch from Grade 1 or higher. Looking for one")
	eq((state({ asked = 3 }, none)), "SetAside")
end)

test("an unknown need is set aside with the raw record", function()
	local where, text = state(nil, { Ready = false })
	eq(where, "SetAside")
	eq(string.find(text, "Full true", 1, true) ~= nil, true)
end)

test("unspent points without the stat switch are said, not spent", function()
	local where, text = state({ points = 12, spendPoints = false })
	eq(where, "Ready")
	eq(string.sub(text, 1, 17), "12 points unspent")
end)

test("the assessment is refused for each missing condition", function()
	local function can(change, promo)
		local base = { assess = true, canStart = true }
		for key, value in change or {} do
			base[key] = value
		end
		return (Gate.canAssess(facts(base, promo)))
	end
	eq(can(), true)
	eq(can({ assess = false }), false)
	eq(can({ canStart = false }), false)
	eq(can({ failedGrade = "Grade 1" }), false)
	eq(can({ failedGrade = "Semi-Grade 1" }), true, "an older failure")
	eq(can({ points = 1 }), false)
	eq(can({ health = 94 }), false)
	eq(can({ hunger = 49 }), false)
	eq(can({ busy = "a job is calling" }), false)
	eq(can({ canFight = false }), false)
	eq(can(nil, { Ready = false }), false)
end)

test("who to ask: the guide first, then the nearest of enough grade, not twice", function()
	local function person(id, grade, distance, change)
		local base = { id = id, grade = grade, distance = distance, state = "", name = id, guided = false }
		for key, value in change or {} do
			base[key] = value
		end
		return base
	end
	local people = {
		person("low", 3, 1),
		person("far", 5, 90),
		person("near", 4, 20),
		person("busy", 6, 2, { state = "fight" }),
		person("guide", 0, 500, { guided = true }),
	}
	eq(Gate.person(people, nil, {}, 0).id, "guide")
	eq(Gate.person(people, nil, { guide = 300 }, 0).id, "near")
	eq(Gate.person(people, "Grade 1", { guide = 300 }, 0).id, "far")
	eq(Gate.person(people, "Special Grade", { guide = 300 }, 0), nil)
	eq(Gate.person(people, nil, { guide = 300 }, 300).id, "guide")
end)

print(string.format("grade-gate_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("grade-gate_spec failed", 0)
end
