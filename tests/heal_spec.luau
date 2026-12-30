-- Run with `luau tests/heal_spec.luau` from the repo root.
local Heal = require("../src/games/calamity/decide/heal")
local Profile = require("../src/games/calamity/decide/profile")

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

local function profile(moves, extra)
	local facts = { energyNow = 100, energyMax = 100, moves = {} }
	for slot, name in moves do
		facts.moves[slot] = { name = name, slot = slot, cost = 20 }
	end
	for key, value in extra or {} do
		facts[key] = value
	end
	return Profile.build(facts)
end
local function heal(who, missing, quietFor, extra)
	local context = { missing = missing, quietFor = quietFor }
	for key, value in extra or {} do
		context[key] = value
	end
	local choice = Heal.pickHeal(who, context)
	return choice.name or choice.kind
end
local BOTH = { "Burst Mend", "Reversed Cursed Technique" }

test("no energy never heals with cursed energy", function()
	eq(heal(profile(BOTH, { energyAttr = "none", items = {} }), 60, 9), "wait")
	eq(heal(profile(BOTH, { energyAttr = "none", items = { Bandage = 2 } }), 60, 9), "Bandage")
end)

test("Burst Mend in the fight, the slower ones only in peace", function()
	eq(heal(profile(BOTH, { items = { Bandage = 1 } }), 60, 0), "Burst Mend")
	eq(heal(profile(BOTH, { items = {} }), 20, 9), "Reversed Cursed Technique")
	eq(heal(profile({ BOTH[2] }, { items = { Bandage = 1 } }), 60, 1), "wait")
	eq(heal(profile({ BOTH[2] }, { items = { Bandage = 1 } }), 60, 2), "Reversed Cursed Technique")
end)

test("what can't be paid is not picked", function()
	eq(heal(profile(BOTH, { energyNow = 5, items = {} }), 60, 9), "wait")
end)

test("low energy and bleeding put items first", function()
	eq(heal(profile({ BOTH[2] }, { reservesCap = 20, items = { Bandage = 1 } }), 60, 9), "Bandage")
	eq(heal(profile(BOTH, { bleeding = true, items = { Bandage = 1 } }), 60, 9), "Bandage")
end)

test("no item left differs from items that can't be read", function()
	eq(heal(profile({}, { items = {} }), 60, 9), "wait")
	eq(heal(profile({}, {}), 60, 9), "Bandage")
	eq(heal(profile({}, {}), 60, 9, { blindTries = 2 }), "wait")
	eq(heal(profile({}, { items = {} }), 60, 9, { canUseBathhouse = true }), "bathhouse")
	eq(heal(profile({}, {}), 0, 9), "none")
end)

test("items without a known way to use them are left alone", function()
	eq(heal(profile({}, { items = { Salve = 3 } }), 60, 9), "wait")
end)

test("limits: careful when fragile or on the last life", function()
	eq(Heal.limits(profile({}), {}).retreat, 35)
	eq(Heal.limits(profile({}, { defenseCap = 25 }), {}).retreat, 45)
	eq(Heal.limits(profile({}, { lives = 1, perma = true }), {}).retreat, 45)
	eq(Heal.limits(profile({}, { lives = 1, perma = true }), { retreat = 60 }).retreat, 60)
	eq(Heal.limits(profile({}), { retreat = 65, back = 70 }).back, 85)
	eq(Heal.limits(profile({}), {}).back, 70)
end)

print(string.format("heal_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("heal_spec failed", 0)
end
