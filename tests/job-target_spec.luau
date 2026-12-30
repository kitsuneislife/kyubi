-- Run with `luau tests/job-target_spec.luau` from the repo root.
local Target = require("../src/games/calamity/decide/job-target")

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

local function pin(kind, distance, change)
	local base = {
		key = kind .. distance,
		kind = kind,
		name = kind,
		at = { X = distance, Y = 0, Z = 0 },
		distance = distance,
	}
	for key, value in change or {} do
		base[key] = value
	end
	return base
end
local function facts(change)
	local base = { run = 1, serverNow = 100, now = 50, carrying = false, aside = {} }
	for key, value in change or {} do
		base[key] = value
	end
	return base
end
local function choose(pins, change)
	local best, reason = Target.choose(pins, facts(change))
	return best and best.kind, reason, best
end

test("priority first, then the game's arrow, then distance", function()
	eq((choose({ pin("curse", 5), pin("talk", 50), pin("clue", 90) })), "clue")
	eq((choose({ pin("mystery", 5), pin("curse", 90) })), "curse")
	local _, _, near = choose({ pin("clue", 90), pin("clue", 20) })
	eq(near.distance, 20)
	local _, _, tracked = choose({ pin("clue", 90, { tracked = true }), pin("clue", 20) })
	eq(tracked.distance, 90)
end)

test("the current target is kept until something matters more", function()
	local pins = { pin("clue", 20), pin("clue", 90) }
	local _, _, kept = choose(pins, { current = "clue90" })
	eq(kept.distance, 90)
	table.insert(pins, pin("help", 300))
	eq((choose(pins, { current = "clue90" })), "help")
end)

test("another player's pin, an old pin and a set-aside pin are refused", function()
	local kind, reason = choose({ pin("clue", 5, { run = 2 }) })
	eq(kind, nil)
	eq(reason, "every objective is set aside or not ours")
	eq((choose({ pin("clue", 5, { run = 1 }) })), "clue")
	eq((choose({ pin("clue", 5, { run = "" }) })), "clue")
	eq((choose({ pin("clue", 5, { since = 80, lasts = 10 }) })), nil)
	eq((choose({ pin("clue", 5, { since = 95, lasts = 10 }) })), "clue")
	eq((choose({ pin("clue", 5) }, { aside = { clue5 = 60 } })), nil)
	eq((choose({ pin("clue", 5) }, { aside = { clue5 = 50 } })), "clue")
	eq(select(2, choose({})), "no objective is marked")
end)

test("a carried thing goes to the exit; a body on the ground comes before it", function()
	local pins = { pin("exit", 80), pin("body", 10), pin("help", 5) }
	eq((choose(pins, { carrying = true })), "exit")
	eq((choose({ pin("exit", 80), pin("body", 10) })), "body")
	eq((choose({ pin("exit", 80), pin("body", 10, { run = 2 }) })), "exit", "not our body")
end)

test("two pins of one kind on one spot are one", function()
	local _, _, best = choose({ pin("clue", 10), pin("clue", 12, { tracked = true }) })
	eq(best.distance, 10)
end)

test("verbs", function()
	eq(Target.verb(pin("exit", 1), true), "deliver")
	eq(Target.verb(pin("exit", 1), false), "exit")
	eq(Target.verb(pin("clue", 1, { sense = true }), false), "sense")
	eq(Target.verb(pin("vengeful", 1), false), "fight")
	eq(Target.verb(pin("boss", 1), false), "boss")
	eq(Target.verb(pin("talk", 1), false), "talk")
	eq(Target.verb(pin("mystery", 1), false), "interact")
end)

test("foes: ours only, disguised must be proven, wounded first", function()
	local function foe(key, distance, change)
		local base = { key = key, distance = distance, health = 1, disguised = false, inZone = false }
		for name, value in change or {} do
			base[name] = value
		end
		return base
	end
	local list = Target.foes({
		foe("near", 5),
		foe("hurt", 40, { health = 0.5 }),
		foe("other", 1, { run = 2 }),
		foe("mask", 2, { disguised = true }),
		foe("ourMask", 3, { disguised = true, inZone = true }),
		foe("aside", 1),
	}, 1, { aside = 60 }, 50)
	local keys = {}
	for _, item in list do
		table.insert(keys, item.key)
	end
	eq(table.concat(keys, " "), "hurt ourMask near")
	list = Target.foes({ foe("hurt", 4, { health = 0.5 }), foe("fought", 9, { current = true }) }, 1, {}, 50)
	eq(list[1].key, "fought", "the one being fought is kept")
end)

test("the ladder visits each step once and ends saying it is stuck", function()
	local seen = {}
	for idle = 0, 400, 5 do
		local step = Target.ladder(idle)
		if seen[#seen] ~= step then
			table.insert(seen, step)
		end
	end
	eq(table.concat(seen, " "), "look sweep door exit stuck")
end)

local function escort(change)
	local base = { found = true, alive = true, down = false, gap = 10, waited = 0, still = 0, nudges = 0 }
	for key, value in change do
		base[key] = value
	end
	return Target.escort(base)
end

test("escort: the gap is judged before the exit", function()
	eq(escort({ gap = 60, exitDistance = 2 }), "wait")
	eq(escort({ gap = 100, exitDistance = 2 }), "fetch")
	eq(escort({ gap = 30, exitDistance = 2 }), "wait")
	eq(escort({ gap = 20, exitDistance = 2 }), "exit")
end)

test("escort: wait at 42, go on at 22, fetch after 8 s", function()
	eq(escort({ gap = 41 }), "lead")
	eq(escort({ gap = 43 }), "wait")
	eq(escort({ gap = 30, waited = 2 }), "wait")
	eq(escort({ gap = 21, waited = 2 }), "lead")
	eq(escort({ gap = 43, waited = 8 }), "fetch")
end)

test("escort: strangers refused, foes on the ally first, a fallen ally is lifted", function()
	eq(escort({ found = false }), "find")
	eq(escort({ alive = false }), "dead")
	eq(escort({ foeNearAlly = 30 }), "guard")
	eq(escort({ foeNearAlly = 30, down = true }), "lift")
	eq(escort({ foeNearAlly = 20, down = true }), "guard")
	eq(escort({ foeNearSelf = 20 }), "guard")
	eq(escort({ foeNearSelf = 30 }), "lead")
end)

test("escort: an ally that will not move is nudged 3 times, then we ask for help", function()
	eq(escort({ gap = 30, still = 20 }), "nudge")
	eq(escort({ gap = 30, still = 20, nudges = 3 }), "stuck")
	eq(escort({ gap = 5, still = 60 }), "lead")
end)

print(string.format("job-target_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("job-target_spec failed", 0)
end
