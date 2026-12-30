-- Run with `luau tests/raid-flow_spec.luau` from the repo root.
local Flow = require("../src/games/calamity/decide/raid-flow")
local List = require("../src/games/calamity/decide/raid-list")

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

local function facts(change)
	local base = {
		chosen = "pit",
		grade = "Grade 2",
		chosenGrade = "Grade 2",
		level = 50,
		live = "",
		wave = 0,
		down = false,
		mateDown = false,
		foes = 0,
		loot = 0,
		health = 100,
		returnHealth = 70,
		inJob = false,
		call = false,
		inCombat = false,
		prepared = true,
		atZone = false,
		wanted = 0,
		record = Flow.newRecord(),
	}
	for key, value in change or {} do
		base[key] = value
	end
	return base
end
local function next_(state, change, elapsed)
	return (Flow.next(state, facts(change), elapsed or 0))
end

test("level 39 is told, level 40 may enter, and no raid is swapped in", function()
	eq(select(2, Flow.ready(facts({ chosen = "ton", level = 39 }))), "Ton Room needs level 40. You are 39")
	eq((Flow.ready(facts({ chosen = "ton", level = 40 }))), true)
	eq(List.byId("ton").name, "Ton Room")
end)

test("an entrance is the exact id, else the only similar one", function()
	eq(List.entrance("pit", { "Pit", "pit_event" }, true), "Pit")
	eq(List.entrance("pit", { "pit_event" }), nil, "exact first")
	eq(List.entrance("pit", { "pit_event", "vault" }, true), "pit_event")
	eq(List.entrance("pit", { "DisciplinaryPit" }, true), "DisciplinaryPit")
	eq(List.entrance("pit", { "pit_event", "pit2" }, true), nil, "two could be it")
	eq(List.entrance("pit", { "pit_ton" }, true), nil, "names another raid too")
	eq(List.entrance("pit", { "Hospital" }, true), nil)
	eq(List.entrance("ton", { "Stone Gate" }, true), nil)
end)

test("an unknown raid and a missing grade say why", function()
	eq(select(2, Flow.ready(facts({ chosen = "nothing" }))), "There is no raid called nothing")
	local missing = facts({ chosenGrade = "Grade 9" })
	missing.grade = nil
	eq(select(2, Flow.ready(missing)), "Disciplinary Pit does not offer Grade 9")
end)

test("the way in", function()
	eq(next_("Check", { inCombat = true }), nil)
	eq(next_("Check", { prepared = false }), nil)
	eq(next_("Check"), "Travel")
	eq(next_("Travel"), nil)
	eq(next_("Travel", { atZone = true }), "Start")
	eq(next_("Start", { atZone = true }), nil)
	eq(next_("Start", { inRaid = "pit" }), "WaitStart")
	eq(next_("Travel", { call = true }), "Done")
end)

test("a wave: fight, collect once, rest, fight again", function()
	local inside = { inRaid = "pit", live = "wave", foes = 3 }
	eq(next_("WaitStart", inside), "Fight")
	eq(next_("Fight", { inRaid = "pit", live = "wave", left = 2 }), nil, "foes not loaded yet")
	eq(next_("Fight", { inRaid = "pit", live = "rest", loot = 2 }), "Collect")
	eq(next_("Collect", { inRaid = "pit", live = "rest" }), "Rest")
	eq(next_("Rest", { inRaid = "pit", live = "rest", loot = 2 }), nil, "no second round")
	eq(next_("Rest", inside), "Fight")
end)

test("joining half way lands in the right state", function()
	eq(Flow.derive("Check", facts({ inRaid = "ton", live = "boss", foes = 1 })), "Fight")
	eq(Flow.derive("Check", facts({ inRaid = "ton", down = true, foes = 1 })), "Downed")
	eq(Flow.derive("Check", facts({ inRaid = "ton", live = "won" })), "Finished")
	eq(Flow.derive("Fight", facts()), "Check")
end)

test("after the end it waits a minute, then asks the player to leave", function()
	local over = { inRaid = "pit", live = "won" }
	eq(next_("Finished", over, 59), nil)
	local state, reason = Flow.next("Finished", facts(over), 60)
	eq(state, "SetAside")
	eq(reason, "raid over. Leave from the game's menu")
	eq(next_("Finished"), "Check")
end)

test("run limits 0, 1 and 3, and two losses in a row", function()
	local record = Flow.newRecord()
	Flow.count(record, "won", 15)
	eq((Flow.ready(facts({ record = record }))), true)
	eq(select(2, Flow.ready(facts({ record = record, wanted = 1 }))), "Raids done: 1 of 1")
	eq((Flow.ready(facts({ record = record, wanted = 3 }))), true)
	Flow.count(record, "lost", 4)
	eq((Flow.ready(facts({ record = record }))), true)
	Flow.count(record, "lost", 5)
	eq((Flow.ready(facts({ record = record }))), false)
	eq((Flow.ready(facts({ record = record, inRaid = "pit" }))), true, "a raid in progress is played")
	Flow.count(record, "won", 5)
	eq(record.lostInRow, 0)
end)

test("votes only when rested, healed and nobody is down, and repeats slowly", function()
	local rest = facts({ inRaid = "pit", live = "rest" })
	eq(Flow.shouldVote(rest, true, 1, 100), true)
	eq(Flow.shouldVote(rest, false, 1, 100), false)
	eq(Flow.shouldVote(rest, true, 0.2, 100), false)
	eq(Flow.shouldVote(rest, true, 5, 2), false)
	rest.health = 60
	eq(Flow.shouldVote(rest, true, 5, 100), false)
	rest.health, rest.mateDown = 100, true
	eq(Flow.shouldVote(rest, true, 5, 100), false)
end)

test("a raid that guards something judges foes by it", function()
	local foes = {
		{ key = "near", distance = 10, pointDistance = 100, health = 1, onUs = false, boss = false },
		{ key = "thief", distance = 30, pointDistance = 5, health = 1, onUs = false, boss = false },
		{ key = "hurt", distance = 60, pointDistance = 90, health = 0.4, onUs = false, boss = false },
		{ key = "onUs", distance = 70, pointDistance = 70, health = 1, onUs = true, boss = false },
	}
	eq(Flow.order(foes, true)[1].key, "onUs")
	eq(Flow.order(foes, true)[2].key, "thief")
	eq(Flow.order(foes, false)[2].key, "hurt")
	eq(Flow.order(foes, false)[3].key, "near")
	eq(foes[1].key, "near", "the list given is not changed")
	foes[1].current = true
	eq(Flow.order(foes, false)[1].key, "near", "the one being fought is kept")
	eq(Flow.order(foes, true)[1].key, "onUs", "but not while another attacks what we guard")
end)

test("the wave text says only what the game says", function()
	eq(Flow.waveText(facts({ wave = 6, of = 15, left = 1 })), "Wave 6 of 15, 1 enemy left")
	eq(Flow.waveText(facts({ wave = 6, foes = 4 })), "Wave 6, 4 enemies left")
end)

print(string.format("raid-flow_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("raid-flow_spec failed", 0)
end
