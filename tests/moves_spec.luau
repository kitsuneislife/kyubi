-- Run with `luau tests/moves_spec.luau` from the repo root.
local Moves = require("../src/games/calamity/decide/moves")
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

local AUTO = { mode = "auto" }
local function profileWith(names, extra, overrides)
	local moves = {}
	for slot, entry in names do
		local raw = if type(entry) == "table" then entry else { name = entry }
		moves[slot] = {
			name = raw.name,
			bar = 1,
			slot = slot,
			onLitBar = raw.onLitBar ~= false,
			ready = raw.ready ~= false,
			why = raw.why,
			cost = if raw.cost == "unknown" then nil else raw.cost or 10,
		}
	end
	local facts = { energyNow = 100, energyMax = 100, moves = moves }
	for key, value in extra or {} do
		facts[key] = value
	end
	return Profile.build(facts, overrides)
end
local function pick(profile, context, settings, memory)
	context = context or {}
	context.now = context.now or 0
	local move, why, unpaid = Moves.pickMove(profile, context, settings or AUTO, memory or Moves.missMemory())
	return move and move.name, why, unpaid
end

test("no cursed energy never charges, whatever else is true", function()
	for _, override in { "auto", "yes", "no" } do
		for mask = 0, 31 do
			local function bit(index)
				return bit32.btest(mask, bit32.lshift(1, index))
			end
			local profile = Profile.build(
				{ energyAttr = "none", energyNow = 0, energyMax = if bit(0) then 100 else nil },
				{ energy = override }
			)
			local charge = Moves.shouldCharge(profile, {
				now = 100,
				wantsEnergy = bit(1),
				unpaid = bit(2),
				busy = bit(3),
			}, if bit(4) then { since = 99, startEnergy = 0 } else {})
			eq(charge, false, `override {override}, case {mask}`)
		end
	end
end)

test("energy that can't be read never charges without the override", function()
	local input = { now = 0, wantsEnergy = true, unpaid = true }
	eq((Moves.shouldCharge(Profile.build({}), input, {})), false)
	eq((Moves.shouldCharge(Profile.build({}, { energy = "yes" }), input, {})), false, "nothing to measure")
end)

test("charging runs from 22% to 78%", function()
	local function charge(now, state, energyNow)
		local profile = Profile.build({ energyNow = energyNow, energyMax = 100 })
		return Moves.shouldCharge(profile, { now = now, wantsEnergy = true }, state)
	end
	eq((charge(0, {}, 23)), false)
	local on, _, state = charge(0, {}, 21)
	eq(on, true)
	eq((charge(1, state, 77)), true)
	eq((charge(2, state, 78)), false)
end)

test("without a known maximum it charges for an unpaid move until nothing comes", function()
	local function charge(now, state, energyNow, unpaid)
		return Moves.shouldCharge(Profile.build({ energyNow = energyNow }), { now = now, wantsEnergy = true, unpaid = unpaid }, state)
	end
	eq((charge(0, {}, 5, false)), false)
	local on, _, state = charge(0, {}, 5, true)
	eq(on, true)
	eq((charge(3.6, state, 30, false)), true)
	eq((charge(3.6, state, 6, false)), false)
	eq((charge(7, state, 90, false)), false)
end)

test("ready moves of a kind", function()
	local settings = { mode = "auto" }
	local area = { name = "A", kind = "area", ready = true }
	eq(Moves.hasReady({ moves = { area } } :: any, settings), true)
	eq(Moves.hasReady({ moves = { area } } :: any, settings, "area"), true)
	eq(Moves.hasReady({ moves = { area } } :: any, settings, "damage"), false)
	eq(Moves.hasReady({ moves = { { name = "A", kind = "area", ready = false } } } :: any, settings), false)
end)

test("charging that gains nothing stops and rests", function()
	local profile = Profile.build({ energyNow = 10, energyMax = 100 })
	local input = { now = 0, wantsEnergy = true }
	local _, _, state = Moves.shouldCharge(profile, input, {})
	input.now = 3.5
	local on, why
	on, why, state = Moves.shouldCharge(profile, input, state)
	eq(on, false)
	eq(why, "not gaining")
	input.now = 20
	on, _, state = Moves.shouldCharge(profile, input, state)
	eq(on, false, "resting")
	input.now = 25.6
	eq((Moves.shouldCharge(profile, input, state)), true, "after the rest")
end)

test("charging waits for a reason and for peace", function()
	local profile = Profile.build({ energyNow = 10, energyMax = 100 })
	eq((Moves.shouldCharge(profile, { now = 0, wantsEnergy = false }, {})), false)
	eq((Moves.shouldCharge(profile, { now = 0, wantsEnergy = true, busy = true }, {})), false)
	eq((Moves.shouldCharge(profile, { now = 0, wantsEnergy = true, infinityUp = true }, {})), false)
	local low = Profile.build({ energyNow = 2, energyMax = 20, reservesCap = 25 })
	eq((Moves.shouldCharge(low, { now = 0, wantsEnergy = true }, {})), false, "low energy waits for a move")
	eq((Moves.shouldCharge(low, { now = 0, wantsEnergy = true, unpaid = true }, {})), true)
end)

test("which moves want energy", function()
	eq(Moves.wantsEnergy(profileWith({ "Cleave" }), AUTO), true)
	eq(Moves.wantsEnergy(profileWith({ { name = "Kick", cost = 0 } }), AUTO), false)
	eq(Moves.wantsEnergy(profileWith({ "Veil", "Burst" }), AUTO), false)
	eq(Moves.wantsEnergy(profileWith({ "Cleave" }), { mode = "none" }), false)
	eq(Moves.wantsEnergy(profileWith({ "Cleave" }), { mode = "picks", picks = { Dismantle = true } }), false)
end)

test("no energy uses free and unknown moves only", function()
	local profile = profileWith({ "Cleave", { name = "Sweep", cost = 0 } }, { energyAttr = "none" })
	eq(pick(profile), "Sweep")
	eq(pick(profileWith({ "Cleave" }, { energyAttr = "none" })), nil)
	eq(pick(profileWith({ { name = "Odd", cost = "unknown" } }, { energyAttr = "none" })), "Odd")
end)

test("a job and a civilian hide the big moves", function()
	eq(pick(profileWith({ "Fuga" }), { isBoss = true }), "Fuga")
	eq(pick(profileWith({ "Fuga" }), { isBoss = true, inJob = true }), nil)
	eq(pick(profileWith({ "Fuga" }), { enemiesNear = 1 }), nil)
	eq(pick(profileWith({ "Fuga" }), { enemiesNear = 3 }), "Fuga")
	eq(pick(profileWith({ "Cleave" }), { enemiesNear = 2, civilianNear = true }), nil)
end)

test("guards, heals and utilities are never picked", function()
	eq(pick(profileWith({ "Veil", "Simple Domain", "Burst", "Burst Mend", "Domain Expansion", "Infinity" })), nil)
end)

test("energy for Burst is kept back", function()
	local moves = { { name = "Dismantle", cost = 30 }, { name = "Burst", cost = 25 } }
	local profile = profileWith(moves, { energyNow = 50 })
	local name, _, unpaid = pick(profile, { keepBurst = true })
	eq(name, nil)
	eq(unpaid, true)
	eq(pick(profile, { keepBurst = false }), "Dismantle")
	eq(pick(profileWith(moves, { energyNow = 55 }), { keepBurst = true }), "Dismantle")
end)

test("a reserve bigger than the pool does not block a move for ever", function()
	local moves = { { name = "Dismantle", cost = 90 }, { name = "Burst", cost = 25 } }
	eq(pick(profileWith(moves), { keepBurst = true }), "Dismantle")
end)

test("moves take turns, also while the last one is on cooldown", function()
	local memory = Moves.missMemory()
	local function turn(readyA, readyB, readyC)
		local profile = profileWith({
			{ name = "A", ready = readyA },
			{ name = "B", ready = readyB },
			{ name = "C", ready = readyC },
		})
		local move = Moves.pickMove(profile, { now = 0 }, AUTO, memory)
		memory:fired(move, 0)
		memory:settle(true, 0)
		return move.name
	end
	eq(turn(true, true, true), "A")
	eq(turn(false, true, true), "B")
	eq(turn(true, false, true), "C")
	eq(turn(true, true, true), "A")
end)

test("a group gets an area move, and Red follows Blue", function()
	local memory = Moves.missMemory()
	local profile = profileWith({ "Dismantle", "Cleave", "Blue", "Red" })
	eq(pick(profile, { enemiesNear = 2 }, AUTO, memory), "Cleave")
	memory:fired(profile.moves[3], 0)
	memory:settle(true, 0.1)
	eq(pick(profile, { enemiesNear = 2, now = 1 }, AUTO, memory), "Red")
	eq(pick(profile, { enemiesNear = 1, now = 1 }, AUTO, memory), "Red", "next in turn")
	eq(pick(profile, { enemiesNear = 2, now = 9 }, AUTO, memory), "Cleave", "too late")
end)

test("low energy takes the cheapest move", function()
	local moves = { { name = "A", cost = 9 }, { name = "B", cost = 4 } }
	eq(pick(profileWith(moves, { energyNow = 20, energyMax = 20, reservesCap = 20 })), "B")
end)

test("three misses set a move aside for a minute", function()
	local memory = Moves.missMemory()
	local profile = profileWith({ "Dismantle" })
	local skipped
	for try = 1, 3 do
		memory:fired(profile.moves[1], try * 10)
		eq(memory:settle(false, try * 10 + 0.3), nil, "still waiting")
		skipped = memory:settle(false, try * 10 + 0.7)
		eq(skipped, if try == 3 then "Dismantle" else nil)
	end
	eq(pick(profile, { now = 31 }, AUTO, memory), nil)
	eq(pick(profile, { now = 91 }, AUTO, memory), "Dismantle")
end)

test("a move that lands clears its misses", function()
	local memory = Moves.missMemory()
	local move = profileWith({ "Dismantle" }).moves[1]
	for try = 1, 9 do
		memory:fired(move, try * 10)
		eq(memory:settle(try % 3 == 0, try * 10 + 1), nil)
	end
end)

test("settings choose the moves, and the unlit bar waits", function()
	local profile = profileWith({ "Dismantle", "Cleave" })
	eq(pick(profile, nil, { mode = "picks", picks = { Cleave = true } }), "Cleave")
	local name, why = pick(profile, nil, { mode = "none" })
	eq(name, nil)
	eq(why, "All moves are off")
	eq(pick(profileWith({ { name = "Dismantle", onLitBar = false } })), nil)
end)

test("weapon first saves moves for groups and staggered targets", function()
	local profile = profileWith({ "Dismantle" }, nil, { fight = "weapon" })
	eq(pick(profile), nil)
	eq(pick(profile, { targetStaggered = true }), "Dismantle")
	eq(pick(profile, { enemiesNear = 2 }), "Dismantle")
end)

print(string.format("moves_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("moves_spec failed", 0)
end
