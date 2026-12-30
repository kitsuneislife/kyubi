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
	local S = { farm = { bossTargets = {} } }
	for _, group in { "parry", "qte", "quest", "move", "world", "esp", "guard", "ui", "perf" } do
		S[group] = {}
	end
	return S
end

test("every setting can be written", function()
	local store, S = open(), newS()
	for _, entry in schema.entries do
		Legacy.write(S, store, schema, entry.id)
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
end)

test("the tables of ctx.S stay the same tables", function()
	local store, S = open(), newS()
	local targets = S.farm.bossTargets
	Legacy.write(S, store, schema, "FarmBossTargets")
	eq(S.farm.bossTargets, targets)
end)

print(string.format("legacy-settings: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("legacy-settings failed", 0)
end
