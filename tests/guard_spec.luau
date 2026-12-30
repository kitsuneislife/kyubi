-- Run with `luau tests/guard_spec.luau` from the repo root.
local Guard = require("../src/games/calamity/decide/guard")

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

local function defState(extra)
	local state = { ok = true, canParry = true, canBlock = true, canDodge = true, posture = 0 }
	for key, value in extra or {} do
		state[key] = value
	end
	return state
end
local function choose(threat, state, mode, eta)
	return Guard.chooseAction(threat, defState(state), { mode = mode }, eta or 0.1, 0.25)
end
local NO_PARRY = { canParry = false }
local NO_DODGE = { canDodge = false }

test("the decision table, as tuned on live v1328", function()
	for index, row in {
		{ {}, {}, nil, "Parry" },
		{ {}, NO_PARRY, nil, "Block" },
		{ {}, { canParry = false, posture = 82 }, nil, "Dodge" },
		{ {}, { canParry = false, posture = 82, canDodge = false }, nil, "Block" },
		{ {}, { canParry = false, canBlock = false, canDodge = false }, nil, nil },
		{ { unparryable = true }, {}, nil, "Dodge" },
		{ { unparryable = true }, NO_DODGE, nil, nil },
		{ { isGrab = true }, NO_DODGE, nil, "Parry" },
		{ { resp = "dodge" }, {}, nil, "Dodge" },
		{ { resp = "dodge" }, { canDodge = false, canParry = false }, nil, "Block" },
		{ { blockBypass = true }, NO_PARRY, nil, "Dodge" },
		{ { guardbreak = true }, NO_PARRY, nil, "Dodge" },
		{ {}, { ourBlockHeld = true, ourBlockAge = 0.05, canParry = false }, nil, "Parry" },
		{ {}, { ourBlockHeld = true, ourBlockAge = 0.3, canParry = false }, nil, "Block" },
		{ {}, {}, "Dodge Only", "Dodge" },
		{ {}, NO_DODGE, "Dodge Only", nil },
		{ {}, {}, "Parry Only", "Parry" },
		{ {}, NO_PARRY, "Parry Only", "Block" },
		{ { unparryable = true }, {}, "Parry Only", nil },
		{ {}, { ok = false }, nil, nil },
	} do
		eq((choose(row[1], row[2], row[3])), row[4], "row " .. index)
	end
end)

test("Infinity dodges first and still guards when it can't", function()
	local threat, state = Guard.adapt({}, defState(), "infinity", true)
	eq((Guard.chooseAction(threat, state, {}, 0.1, 0.25)), "Dodge")
	threat, state = Guard.adapt({}, defState(NO_DODGE), "infinity", true)
	eq((Guard.chooseAction(threat, state, {}, 0.1, 0.25)), "Parry")
end)

test("a refused guard only dodges, and the caller's tables are untouched", function()
	local threat, original = {}, defState()
	local adapted, state = Guard.adapt(threat, original, "refused", false)
	eq((Guard.chooseAction(adapted, state, {}, 0.1, 0.25)), "Dodge")
	eq(original.canParry, true)
	state.canDodge = false
	eq((Guard.chooseAction(adapted, state, {}, 0.1, 0.25)), nil)
	local same, sameState = Guard.adapt(threat, original, "normal", true)
	eq(same, threat)
	eq(sameState, original)
end)

test("our own cast refuses the guard, but no unknown behavior does so for long", function()
	local seen = {}
	eq(Guard.isCasting({ InCombat = {}, SprintState = {}, CriticalState = {}, Stated = {} }, seen, 0), false)
	eq(Guard.isCasting({ RushState = {} }, seen, 1), true)
	eq(Guard.isCasting({ RushState = {} }, seen, 3.9), true)
	eq(Guard.isCasting({ RushState = {} }, seen, 4), false, "not a cast")
	eq(Guard.isCasting({ RushState = {}, PunchCharge = {} }, seen, 4), true)
	eq(Guard.isCasting({}, seen, 5), false)
	eq(Guard.isCasting({ RushState = {} }, seen, 6), true, "the next cast")
end)

test("the farm waits only for a defense that will come", function()
	local function will(extra)
		local context = { parryOn = true, canGuard = true, canDodge = true }
		for key, value in extra or {} do
			context[key] = value
		end
		return (Guard.willDefend(context))
	end
	eq(will(), true)
	eq(will({ parryOn = false }), false)
	eq(will({ chanceFailed = true }), false)
	eq(will({ covered = false }), false)
	eq(will({ canGuard = false }), true)
	eq(will({ canGuard = false, canDodge = false }), false)
end)

test("windows: the restriction bonus only when the game says it", function()
	local function windows(noEnergy, heavenlyKnob, perfectKnob)
		return Guard.baseWindows({ base = 0.25, perfect = 0.1, noEnergy = noEnergy, heavenlyKnob = heavenlyKnob, perfectKnob = perfectKnob })
	end
	eq((windows(false, 0.25)), 0.25)
	eq((windows(true, nil)), 0.25)
	eq((windows(true, 0.2)), 0.3)
	eq((windows(true, 5)), 0.25, "nonsense")
	local _, perfect, from = windows(false, nil, 0.12)
	eq(perfect, 0.12)
	eq(from, "game")
	_, perfect = windows(false, nil, 9)
	eq(perfect, 0.1)
end)

local function fail(memory, now, valid)
	memory:pressed(valid ~= false, now + 0.1, now)
	memory:step(true, now + 0.05)
	memory:healthLost(now + 0.15)
end

test("three valid failures mean the guard is refused", function()
	local memory = Guard.guardMemory()
	fail(memory, 1)
	fail(memory, 2)
	eq(memory:state(2.5), "works")
	fail(memory, 3)
	eq(memory:state(4), "refused")
end)

test("a parry in between clears the count", function()
	local memory = Guard.guardMemory()
	fail(memory, 1)
	fail(memory, 2)
	memory:worked()
	fail(memory, 3)
	fail(memory, 4)
	eq(memory:state(5), "works")
end)

test("lag, bad facing and unrelated damage do not count", function()
	local memory = Guard.guardMemory()
	for now = 1, 9 do
		fail(memory, now, false)
	end
	for now = 11, 19 do
		memory:pressed(true, now + 0.1, now)
		memory:step(true, now + 0.05)
		memory:healthLost(now + 0.9)
	end
	for now = 21, 29 do
		memory:healthLost(now)
	end
	eq(memory:state(30), "works")
end)

test("a pose that never appears is a refusal too", function()
	local memory = Guard.guardMemory()
	for now = 1, 3 do
		memory:pressed(true, now + 0.1, now)
		memory:step(false, now + 0.3)
		memory:step(false, now + 0.5)
	end
	eq(memory:state(4), "refused")
end)

test("after a minute one attempt decides", function()
	local memory = Guard.guardMemory()
	for now = 1, 3 do
		fail(memory, now)
	end
	eq(memory:state(62), "refused")
	eq(memory:state(64), "testing")
	fail(memory, 64)
	eq(memory:state(65), "refused")
	eq(memory:state(125), "testing")
	memory:worked()
	eq(memory:state(125), "works")
end)

print(string.format("guard_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("guard_spec failed", 0)
end
