-- Run with `luau tests/calamity-settings_spec.luau` from the repo root.
local Schema = require("../src/core/settings-schema")
local Store = require("../src/core/settings-store")
local Settings = require("../src/games/calamity/settings")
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
local RISK = "The server can notice this. Your account may be punished."

local function set(list)
	local out = {}
	for _, key in list do
		out[key] = true
	end
	return out
end

-- Opens a store on an old flat file, the way the script will.
local function open(values, live)
	local disk = values
	local store, report = Store.open({
		schema = schema,
		path = "x.json",
		version = Settings.version,
		migrations = Settings.migrations,
		files = {
			exists = function() return disk ~= nil end,
			read = function() return "saved" end,
			write = function() end,
		},
		json = { encode = function() return "" end, decode = function() return disk end },
		clock = function() return 0 end,
	})
	for id, options in live or {} do
		store:setLiveOptions(id, options)
	end
	return store, report
end

local function keys(value)
	local list = {}
	for key in value do
		table.insert(list, key)
	end
	table.sort(list)
	return table.concat(list, ",")
end

test("every setting is written for the player", function()
	local labels = {}
	for _, e in schema.entries do
		local _, words = string.gsub(e.label, "%S+", "")
		assert(words <= 4, e.id .. " has a long label")
		assert(string.find(e.desc, "%.$") and #e.desc <= 200, e.id .. " has an odd description")
		assert(not labels[e.label], e.id .. " repeats a label: " .. e.label)
		labels[e.label] = true
		local texts = { e.label, e.desc, e.unit or "", e.risk or "" }
		for _, o in e.options or {} do
			table.insert(texts, o.label)
			table.insert(texts, o.about or "")
		end
		for _, text in texts do
			assert(not string.find(text, "Fluffy") and not string.find(text, "\u{2014}"), e.id .. ": " .. text)
		end
		assert(e.unit ~= "m", e.id)
	end
end)

test("nothing starts, risks or harms by default", function()
	eq(schema.byId.FarmGoal.default, "off")
	for _, id in { "InstaKillEnabled", "ParryEnabled", "ParryPlayers", "FarmAutoAssess", "FarmRerollReincarnate", "FarmAutoStats", "MoveFly", "MoveNoclip", "MoveSpeedBoost", "GuardStaff", "GuardPermaProtect", "EspEnabled", "FarmCamera" } do
		eq(schema.byId[id].default, false, id)
	end
	eq(schema.byId.InstaKillEnabled.risk, RISK)
	eq(schema.byId.MoveTravelMode.default, "fly")
	eq(schema.byId.MoveTravelMode.options[2].risk, RISK)
	eq(schema.byId.BuildEnergy.default, "auto")
	eq(schema.byId.BuildFight.default, "auto")
	eq(schema.byId.FarmMoves.default, "auto")
	for _, e in schema.entries do
		if e.type == "toggle" and e.risk then
			eq(e.default, false, e.id)
		end
	end
	-- the menu shows both texts, so the risk is said once
	for _, id in { "FarmAutoAssess", "FarmRerollReincarnate" } do
		assert(string.find(schema.byId[id].risk, "^Can't be undone"), id)
		for _, word in { "undone", "fail", "lose", "lost" } do
			assert(not string.find(schema.byId[id].desc, word, 1, true), id .. " says its risk twice")
		end
	end
end)

test("the menu's own settings and the keys of the old hub exist", function()
	eq(schema.byId.UiHideKey.default, "RightShift")
	eq(schema.byId.UiPauseKey.default, "None")
	eq(schema.byId.UiScale.default, 100)
	eq(schema.byId.UiReduceMotion.default, false)
	eq(schema.byId.FarmBossTargets.label, "Bosses to fight")
	local store = open({ ParryKey = "P", EspKey = "None" })
	eq(store:get("ParryKey"), "P")
	for toggle, key in { ParryEnabled = "ParryKey", InstaKillEnabled = "InstaKillKey", QuestArrowEnabled = "QuestArrowKey", EspEnabled = "EspKey" } do
		eq(schema.byId[toggle].key, key)
		eq(schema.byId[key].default, "None", key)
	end
end)

test("a goal shows its own settings only", function()
	local store = open(nil)
	local function shown(goal, id)
		store:set("FarmGoal", goal)
		return store:status(id).shown
	end
	local cases = {
		{ "FarmRaidArena", "raid" },
		{ "FarmBossTargets", "boss grade" },
		{ "FarmJobMaxFails", "level job grade" },
		{ "FarmAutoAssess", "grade" },
		{ "FarmRerollReincarnate", "reroll" },
		{ "FarmQueue", "custom" },
		{ "FarmFiller", "raid boss" },
		{ "FarmStopLevel", "level job grade raid boss reroll custom" },
	}
	store:set("FarmQueueOn", { "nearby" })
	for _, case in cases do
		local wanted = set(string.split(case[2], " "))
		for _, goal in schema.byId.FarmGoal.options do
			eq(shown(goal.key, case[1]), wanted[goal.key] == true, case[1] .. " for " .. goal.key)
		end
	end
	store:set("FarmQueueOn", { "raid" })
	eq(shown("custom", "FarmRaidArena"), true)
	eq(shown("boss", "FarmRaidArena"), false, "the custom order does not count for another goal")
	store:set("FarmFiller", "jobs")
	eq(shown("boss", "FarmJobMaxFails"), true)
	eq(shown("custom", "FarmJobMaxFails"), false, "nor does the filler")
end)

test("flying pauses the goal, and Speed Boost waits for both", function()
	local store = open(nil)
	store:set("MoveSpeedBoost", true)
	eq(store:status("MoveSpeedBoost").effective, true)
	store:set("FarmGoal", "raid")
	eq(store:status("MoveSpeedBoost").text, "Speed Boost waits while the farm moves you")
	store:set("MoveFly", true)
	eq(store:status("FarmGoal").text, "Paused: you are flying")
	eq(store:status("MoveFly").effective, true)
end)

test("the health limits keep their distance", function()
	local store = open(nil)
	store:set("FarmRetreatHp", 60)
	eq(store:get("FarmRestHp"), 60)
	eq(store:get("FarmReturnHp"), 80)
end)

test("the assessment is off with a reason while its call is unknown", function()
	local store = open({ schema = 1, values = { FarmGoal = "grade", FarmAutoAssess = true } })
	store:setMissingHook("assessment", "Not available: the call that starts it is unknown")
	eq(store:status("FarmAutoAssess").enabled, false)
	eq(store:status("FarmAutoAssess").effective, false)
end)

test("old switches become one goal", function()
	local cases = {
		{ {}, "off" },
		{ { FarmAutoBoss = true }, "boss" },
		{ { FarmAutoRaid = true }, "raid" },
		{ { FarmAutoPhoneJobs = true }, "job" },
		{ { FarmAutoRaid = true, FarmAutoBoss = false }, "raid" },
		{ { FarmAutoClanQuests = true }, "custom", "quests" },
		{ { FarmAutoRaid = true, FarmAutoClanQuests = true, FarmPriority1 = "None" }, "custom", "quests,raid" },
		{ { FarmReroll = true, FarmAutoBoss = true }, "reroll" },
	}
	for index, case in cases do
		local store, report = open(case[1])
		eq(#report.adjusted, 0, "case " .. index)
		eq(store:get("FarmGoal"), case[2], "case " .. index)
		if case[3] then
			eq(keys(store:get("FarmQueueOn")), case[3], "case " .. index)
		end
	end
	eq(table.concat(open({ FarmAutoRaid = true, FarmAutoClanQuests = true }):get("FarmQueue"), ","), "raid,quests,boss,jobs,bounties,grounds,nearby")
end)

test("the old raid switch had no limit", function()
	eq(open({ FarmAutoRaid = true }):get("FarmRaidRuns"), 0)
	eq(open({ FarmAutoRaid = true, FarmAutoBoss = true }):get("FarmRaidRuns"), 1, "a turn in a queue")
end)

test("old priorities become the queue, without starting it", function()
	local store = open({ FarmPriority1 = "Raids", FarmPriority3 = "None" })
	eq(store:get("FarmGoal"), "off")
	eq(table.concat(store:get("FarmQueue"), ","), "raid,jobs,nearby,boss,quests,bounties,grounds")
	eq(keys(store:get("FarmQueueOn")), "jobs,nearby,raid")
	eq(table.concat(open({ FarmPriority1 = "Clan & Quests" }):get("FarmQueue"), ",", 1, 1), "quests")
	eq(table.concat(open({}):get("FarmQueue"), ","), table.concat(schema.byId.FarmQueue.default, ","))
end)

test("old choices are read by their label", function()
	local store, report = open({
		FarmRaidArena = "Disciplinary Pit (Endless)",
		FarmRaidGrade = "Semi-Grade 1",
		FarmCombatStyle = "Hover Above",
		FarmBossTargets = { "Yago", "Naoya Zenin", "Someone New" },
		MoveTravelMode = "Teleport",
		MoveTravelTarget = "[Shop] Tailor",
		ParryMode = "Dodge Only",
		ParryTargets = { "Players", "Curses & Summons" },
		QuestTrackMode = "All Active Quests",
		EspCategories = { "Shrines", "Loot & Drops" },
		EspDetails = { "Weapon, Grade & Clan" },
		GuardStaffAction = "Hop",
		FarmFocusStat = "Barrier",
		EspKey = "K",
	})
	eq(#report.adjusted, 0, table.concat(report.adjusted, ","))
	eq(store:get("FarmRaidArena"), "pit")
	eq(store:get("FarmRaidGrade"), "semi1")
	eq(store:get("FarmCombatStyle"), "above")
	eq(keys(store:get("FarmBossTargets")), "Someone New,naoya,yaga")
	eq(store:get("MoveTravelMode"), "teleport", "the player's own pick stays")
	eq(store:get("MoveTravelTarget"), "[Shop] Tailor")
	eq(store:get("ParryMode"), "dodge")
	eq(keys(store:get("ParryTargets")), "curses")
	eq(store:get("ParryPlayers"), false)
	eq(store:get("QuestTrackMode"), "all")
	eq(keys(store:get("EspCategories")), "loot,shrines")
	eq(keys(store:get("EspDetails")), "weapon")
	eq(store:get("GuardStaffAction"), "hop")
	eq(store:get("FarmFocusStat"), "barrier")
end)

test("old skill slots become picks, then moves by name", function()
	local store = open({ FarmSkills = { "Slot 1", "Slot 4" } }, {
		FarmMovePicks = { { key = "Divergent Fist", label = "Divergent Fist", was = { "Slot 1" } } },
	})
	eq(store:get("FarmMoves"), "picks")
	eq(keys(store:get("FarmMovePicks")), "Divergent Fist,Slot 4")
	eq(open({ FarmSkills = {} }):get("FarmMoves"), "auto")
end)

test("an old file switches on nothing that moves, spends or cannot be undone", function()
	local ids = { "FarmRerollReincarnate", "FarmAutoAssess", "FarmAutoStats", "FarmAutoFood", "MoveFly", "MoveNoclip", "MoveSpeedBoost", "ParryEnabled", "InstaKillEnabled" }
	local old: any = { FarmReroll = true, WorldNoFog = true, FarmAutoCore = false }
	for _, id in ids do
		old[id] = true
	end
	local store = open(old)
	for _, id in ids do
		eq(store:get(id), false, id)
	end
	eq(store:get("FarmGoal"), "reroll", "remembered, not started")
	eq(store:get("WorldNoFog"), true, "harmless choices stay")
	eq(store:get("FarmAutoCore"), false)
end)

test("several old switches keep the player's own order", function()
	local store = open({ FarmAutoBoss = true, FarmAutoRaid = true, FarmPriority1 = "Phone Jobs", FarmPriority2 = "Raids", FarmPriority3 = "Boss Farm", FarmPriority4 = "Side Quests" })
	eq(store:get("FarmGoal"), "custom")
	eq(table.concat(store:get("FarmQueue"), ",", 1, 4), "jobs,raid,boss,quests")
	eq(keys(store:get("FarmQueueOn")), "boss,raid", "only what was on")
	-- a switch that was not in the list comes after it
	store = open({ FarmAutoBoss = true, FarmAutoRaid = true, FarmPriority3 = "None", FarmPriority1 = "Raids", FarmPriority4 = "None" })
	eq(table.concat(store:get("FarmQueue"), ",", 1, 4), "raid,jobs,nearby,boss")
end)

test("a saved boss is found under the journal's name", function()
	local store, report = open({ FarmBossTargets = { "Toji", "Yuta Okkotsu", "CHOSO", "Someone New" } })
	eq(#report.adjusted, 0)
	eq(keys(store:get("FarmBossTargets")), "Someone New,choso,toji,yuta")
end)

test("the migration leaves its input alone and survives odd files", function()
	local old = { FarmAutoBoss = true, ParryTargets = { "Players" }, FarmPriority1 = "Raids" }
	Settings.migrations[0](old)
	eq(old.FarmAutoBoss, true)
	eq(old.ParryTargets[1], "Players")
	eq(old.FarmGoal, nil)
	local store = open({ FarmPriority1 = 5, FarmSkills = "x", ParryTargets = 3, FarmBossTargets = false, FarmGoal = {} })
	eq(store:get("FarmGoal"), "off")
	eq(store:get("ParryTargets").curses, true)
end)

print(string.format("calamity-settings_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("calamity-settings_spec failed", 0)
end
