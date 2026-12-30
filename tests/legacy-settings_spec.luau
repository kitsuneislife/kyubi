-- Run with `luau tests/legacy-settings_spec.luau` from the repo root.
local Store = require("../src/core/settings-store")
local Settings = require("../src/games/calamity/settings")
local Legacy = require("../src/games/calamity/legacy-settings")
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

local schema = Settings.schema

local function open()
	return (Store.open({
		schema = schema,
		path = "x.json",
		version = Settings.version,
		migrations = Settings.migrations,
		json = { encode = tostring, decode = tostring },
		clock = function()
			return 0
		end,
	}))
end

local function newS()
	local S = { farm = { priority = {}, bossTargets = {} } }
	for _, group in { "parry", "qte", "quest", "move", "world", "esp", "guard", "ui", "perf" } do
		S[group] = {}
	end
	return S
end

local function pick(store, index, label)
	local order, on = Legacy.withPriority(store, schema, index, label)
	store:set("FarmQueue", order)
	store:set("FarmQueueOn", on)
	return table.concat(Legacy.priorities(store, schema), ", ")
end

test("every setting can be written, and labels lead back to their keys", function()
	local store, S = open(), newS()
	for _, entry in schema.entries do
		Legacy.write(S, store, schema, entry.id)
		local control = Legacy.controlValue(store, schema, entry.id)
		local raw = control
		if entry.type == "set" then
			raw = {}
			for label in control do
				table.insert(raw, label)
			end
		end
		local before = store:get(entry.id)
		local _, problem = store:set(entry.id, Legacy.fromControl(store, schema, entry.id, raw))
		eq(problem, nil, entry.id)
		eq(store:get(entry.id), before, entry.id)
	end
end)

test("the old modules get their own words", function()
	local store, S = open(), newS()
	store:set("GuardStaffAction", "hop")
	store:set("ParryTargets", { "curses" })
	for _, id in { "GuardStaffAction", "ParryTargets", "MoveTravelTarget", "MoveTravelMode", "FarmCombatStyle", "FarmBossTargets" } do
		Legacy.write(S, store, schema, id)
	end
	eq(S.guard.staffAction, "Hop")
	eq(S.parry.parryNpcs, false)
	eq(S.parry.parryShikigami, true)
	eq(S.move.tweenTarget, "[Quest] Current Objective")
	eq(S.move.travelMode, "Fly")
	eq(S.farm.style, "Stay Below")
	eq(S.farm.bossTargets["Naoya Zenin"], true)
	eq(S.farm.bossTargets["Mei Mei"], nil)
end)

test("a boss goes by the journal's name", function()
	local store, S = open(), newS()
	store:setLiveOptions("FarmBossTargets", { { key = "Toji", label = "Toji", was = { "Toji Fushiguro" } } })
	Legacy.write(S, store, schema, "FarmBossTargets")
	eq(S.farm.bossTargets.Toji, true)
	eq(S.farm.bossTargets["Toji Fushiguro"], nil)
	eq(Legacy.fromControl(store, schema, "FarmBossTargets", { "Toji" })[1], "Toji")
end)

test("the tables of ctx.S stay the same tables", function()
	local store, S = open(), newS()
	local priority = S.farm.priority
	Legacy.write(S, store, schema, "FarmQueue")
	eq(S.farm.priority, priority)
	eq(#priority, #Legacy.priorities(store, schema))
	eq(#priority >= 5, true)
end)

test("picking a priority changes places, and None closes the gap", function()
	local store = open()
	store:set("FarmQueueOn", { "boss", "raid", "jobs" })
	local before = Legacy.priorities(store, schema)
	eq(before[4], "None")
	local first, second = before[1], before[2]
	pick(store, 1, second)
	local after = Legacy.priorities(store, schema)
	eq(after[1], second)
	eq(after[2], first)
	pick(store, 1, "None")
	after = Legacy.priorities(store, schema)
	eq(after[1], first)
	eq(after[3], "None")
	pick(store, 5, "Wanted Bounties")
	eq(Legacy.priorities(store, schema)[3], "Wanted Bounties", "it joins at the end")
end)

test("the old switches become one goal", function()
	local function goal(...)
		local on = { ... }
		return Legacy.goalFor(function(id)
			return table.find(on, id) ~= nil
		end)
	end
	eq((goal()), nil)
	eq((goal("FarmAutoRaid")), "raid")
	eq((goal("FarmAutoPhoneJobs")), "job")
	eq((goal("FarmReroll", "FarmAutoRaid", "FarmEnabled")), "reroll")
	local custom, none = goal("FarmEnabled", "FarmAutoBoss")
	eq(custom, "custom")
	eq(none, nil, "the queue stays as it is")
	local several, activities = goal("FarmAutoBoss", "FarmAutoClanQuests")
	eq(several, "custom")
	eq(table.concat(activities, ","), "boss,quests")
end)

print(string.format("legacy-settings: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("legacy-settings failed", 0)
end
