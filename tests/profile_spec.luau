-- Run with `luau tests/profile_spec.luau` from the repo root.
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

local function build(facts, overrides, learned)
	return Profile.build(facts, overrides, learned)
end
local function line(facts, overrides, learned)
	return (Profile.describe(build(facts, overrides, learned)))
end
local function move(name, extra)
	local raw = { name = name, bar = 1, slot = 1, onLitBar = true, ready = true, cost = 10 }
	for key, value in extra or {} do
		raw[key] = value
	end
	return raw
end

test("energy: none, low, full and unknown", function()
	eq(build({ energyAttr = "none", energyMax = 100 }).energy, "none")
	eq(build({ energyNow = 10, energyMax = 20, reservesCap = 25 }).energy, "low")
	eq(build({ energyMax = 100 }).energy, "full")
	eq(build({}).energy, "unknown")
end)

test("the user can override, but not against the game", function()
	eq(build({}, { energy = "yes" }).energy, "full")
	eq(build({ energyMax = 100 }, { energy = "no" }).energy, "none")
	local profile = build({ energyAttr = "none" }, { energy = "yes" })
	eq(profile.energy, "none")
	local _, notes = Profile.describe(profile)
	eq(notes[1], "The game says you have no cursed energy")
end)

test("a missing maximum stays missing", function()
	eq(build({ energyNow = 10 }).energyMax, nil)
end)

test("technique: name, none and unknown", function()
	eq(build({ technique = "Shrine" }).technique, "Shrine")
	eq(build({ technique = "" }).technique, "none")
	eq(build({ technique = "None" }).technique, "none")
	eq(build({}).technique, "unknown")
end)

test("weapons: fists by default, bows are ranged", function()
	eq(build({}).weaponKind, "fist")
	eq(build({ weapon = "Katana" }).weaponKind, "melee")
	eq(build({ weapon = "Bow" }).weaponKind, "ranged")
end)

test("Infinity guards from level 14, unless it was refused", function()
	local facts = { energyMax = 100, moves = { move("Infinity") }, level = 13 }
	eq(build(facts).guard, "normal")
	facts.level = 14
	eq(build(facts).guard, "infinity")
	eq(build(facts, nil, { guardRefused = true }).guard, "refused")
	eq(build(facts, nil, { guardRefused = true }).canGuard, false)
end)

test("fragile and last life", function()
	eq(build({ defenseCap = 25 }).fragile, true)
	eq(build({ defenseCap = 100 }).fragile, false)
	eq(build({}).fragile, false)
	eq(build({ lives = 1, perma = true }).lastLife, true, "only perma loses the slot")
	eq(build({ lives = 2, perma = true }).lastLife, false)
	eq(build({ lives = 1 }).lastLife, false)
	eq(build({}).lastLife, false)
end)

test("moves are sorted, named by rule and keep why they wait", function()
	local profile = build({
		moves = {
			move("Newest Technique", { slot = 3, holdKey = true }),
			move("Cleave", { slot = 2, ready = false, why = "cooldown" }),
			move("Dismantle", { bar = 2, onLitBar = false }),
			move("Big One", { slot = 4, zoneNeed = 1 }),
		},
	})
	local moves = profile.moves
	eq(moves[1].name, "Cleave")
	eq(moves[1].kind, "area")
	eq(moves[1].why, "cooldown")
	eq(moves[2].kind, "damage")
	eq(moves[2].press, "hold")
	eq(moves[3].kind, "ultimate")
	eq(moves[4].why, "otherBar")
	eq(moves[4].ready, false)
end)

test("statuses are found by their word, however they are spelled", function()
	for _, name in { "St_BurntOut", "St_Burnt Out", "Burnout", "burnt_out" } do
		eq(build({ statuses = { [name] = true } }).status.burntOut, true, name)
	end
	local profile = build({ statuses = { St_Dizzy = true, St_Sealed = false, St_Poisoned = 2 } })
	eq(profile.status.sealed, nil)
	eq(profile.status.poisoned, true)
	eq(profile.unknownStatuses[1], "St_Dizzy")
	eq(#profile.unknownStatuses, 1)
end)

test("a locked technique stops moves, and sealed leaves the arts", function()
	local moves = { move("Cleave"), move("Simple Domain", { slot = 2 }) }
	local sealed = build({ moves = moves, statuses = { St_Sealed = true } })
	eq(sealed.moves[1].ready, false)
	eq(sealed.moves[1].why, "locked")
	eq(sealed.moves[2].ready, true)
	local confiscated = build({ moves = moves, statuses = { St_Confiscated = true } })
	eq(confiscated.moves[2].ready, false)
end)

test("a broken arm stops attack and guard", function()
	local profile = build({ energyMax = 100, statuses = { St_BrokenArm = true } })
	eq(profile.canAttack, false)
	eq(profile.canGuard, false)
	eq((Profile.describe(profile)), "Fists. Broken arm. Staying away until it heals.")
end)

test("the line the player sees", function()
	eq(line({ alive = false }), "Reading your character")
	eq(line({ energyAttr = "none" }), "Fists, no cursed energy. Fighting up close, never charging.")
	eq(line({}), "Can't read your cursed energy. Fists. Fighting without charging.")
	eq(
		line({ energyMax = 100, weapon = "Katana", technique = "Shrine", moves = { move("Cleave"), move("Dismantle", { slot = 2 }) } }),
		"Katana, Shrine, 2 moves. Guard and dodge."
	)
	eq(
		line({ energyMax = 100, technique = "Limitless", level = 20, moves = { move("Infinity") } }),
		"Fists, Limitless, Infinity guard. Moves first."
	)
	eq(line({ energyMax = 100, weapon = "Bow" }), "Bow. Fighting up close until its range is known.")
end)

test("notes appear only when true", function()
	local _, none = Profile.describe(build({ energyMax = 100 }))
	eq(#none, 0)
	local _, notes = Profile.describe(build({
		energyMax = 100,
		moves = { move("Cleave", { bar = 2, onLitBar = false }) },
		statuses = { St_Sealed = true },
	}, nil, { guardRefused = true }))
	eq(notes[1], "1 move is on another bar. Press T to use it")
	eq(notes[2], "Guard has no effect here. Dodging instead")
	eq(notes[3], "Your technique is locked. Fighting without it")
end)

print(string.format("profile_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("profile_spec failed", 0)
end
