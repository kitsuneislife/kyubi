--!strict
-- Where every setting of the Calamity script is shown, what the goals run, and the rows and texts
-- that store nothing. The game's ui module fills the rows with win:info and win:onPress.
-- What each part means: src/ui/model.luau.

local GoalPlan = require("./goal-plan")

return table.freeze({
	goal = "FarmGoal",
	order = "FarmQueue",
	on = "FarmQueueOn",
	plan = GoalPlan.plan,
	activities = GoalPlan.activities,
	homes = {
		boss = "Bosses",
		raid = "Auto raid",
		jobs = "Auto job",
		vouch = "Auto grade up",
		assess = "Auto grade up",
		stats = "Stat points",
		nearby = "Combat",
	},
	explain = { "FarmFiller", "FarmMovePicks" },
	values = { "ServerVersion", "LastError" },

	tabs = {
		{
			group = "Farm",
			name = "Home",
			left = { { "Now", "*now" }, { "While it runs", "FarmFiller", "FarmAutoCore", "FarmAutoFood" } },
			right = {
				{ "Worth doing now", "*steps" },
				{ "What it will do", "*plan" },
				{ "When to stop", "FarmStopLevel", "FarmStopMinutes" },
			},
		},
		{
			group = "Farm",
			name = "Auto job",
			goal = "job",
			left = { { "Phone jobs", "JobNow", "FarmJobWaitEnemies", "FarmJobMaxFails" } },
			right = { { "What it does", "*plan:job" } },
		},
		{
			group = "Farm",
			name = "Auto grade up",
			goal = "grade",
			left = { { "Grade", "GradeNow", "FarmAutoVouch", "FarmAutoAssess" } },
			right = { { "What it does", "*plan:grade" } },
		},
		{
			group = "Farm",
			name = "Auto raid",
			goal = "raid",
			left = { { "Raid", "RaidNow", "FarmRaidArena", "FarmRaidGrade", "FarmRaidRuns", "FarmRaidAutoSkip" } },
			right = { { "What it does", "*plan:raid" } },
		},
		{
			group = "Farm",
			name = "Bosses",
			goal = "boss",
			left = {
				{ "Bosses", "BossBoard", "FarmBossTargets", "FarmBossSkipRewardCd", "FarmBossAboveLevel", "FarmMammoths" },
			},
			right = { { "What it does", "*plan:boss" } },
		},
		{
			group = "Farm",
			name = "Leveling",
			goal = "level",
			left = { { "What it does", "*plan:level" } },
			right = {},
		},
		{
			group = "Farm",
			name = "Reroll",
			goal = "reroll",
			left = { { "Reroll", "RerollNow", "FarmRerollReincarnate" } },
			right = { { "What it does", "*plan:reroll" } },
		},
		{
			group = "Farm",
			name = "Custom order",
			goal = "custom",
			left = { { "Your order", "*order" } },
			right = { { "How it works", "*orderhelp" } },
		},
		{
			group = "Farm",
			name = "Stat points",
			left = { { "Spending", "StatPoints", "FarmAutoStats", "FarmFocusStat", "FarmStatBatch" } },
			right = {
				{
					"Limits",
					"FarmStatMax_Strength",
					"FarmStatMax_Defense",
					"FarmStatMax_Agility",
					"FarmStatMax_Intelligence",
					"FarmStatMax_Barrier",
					"FarmStatMax_Output",
					"FarmStatMax_Reserves",
				},
			},
		},

		{
			group = "Fight",
			name = "Combat",
			left = {
				{ "Fighting", "FarmCombatStyle", "FarmDistance", "FarmMoves", "FarmMovePicks", "FarmCamera" },
				{ "Your build", "BuildSummary", "BuildEnergy", "BuildFight" },
			},
			right = {
				{ "Staying alive", "FarmLowHpSafe", "FarmRetreatHp", "FarmRestHp", "FarmReturnHp", "CombatSimpleDomain" },
			},
		},
		{
			group = "Fight",
			name = "Auto parry",
			left = { { "Parry", "ParryEnabled", "ParryMode", "ParryChance", "ParryLeadMs" } },
			right = {
				{ "What it answers", "ParryTargets", "ParryPlayers", "ParryAutoFace", "ParryComboBreaker" },
				{ "On screen", "ParryShowHitboxes", "ParryThreatHud" },
			},
		},
		{
			group = "Fight",
			name = "Fight extras",
			left = { { "Insta Kill", "InstaKillEnabled", "InstaKillThreshold", "InstaKillRange", "InstaKillNow" } },
			right = {
				{ "Timed keys", "QteAutoClash", "QteAutoVeil", "QteAutoMomentum" },
				{ "Fight log", "FightCounts", "FightLogCopy", "FightLogSave", "FightLogClear" },
			},
		},

		{
			group = "World",
			name = "Travel",
			left = { { "Go somewhere", "MoveTravelTarget", "TravelNow", "TravelGo", "TravelStop", "TravelRefresh" } },
			right = { { "How you travel", "MoveTravelMode", "MoveTravelSpeed" }, { "Shrines", "UnlockShrines" } },
		},
		{
			group = "World",
			name = "Movement",
			left = { { "Fly", "MoveFly", "MoveFlySpeed" }, { "Walls", "MoveNoclip" } },
			right = { { "Speed Boost", "MoveSpeedBoost", "MoveWalkSpeed" } },
		},
		{
			group = "World",
			name = "ESP",
			left = { { "Labels through walls", "EspEnabled", "EspMaxDist" } },
			right = { { "What you see", "EspCategories", "EspDetails" } },
		},
		{
			group = "World",
			name = "Visuals",
			left = { { "Quest arrow", "QuestArrowEnabled", "QuestTrackMode", "QuestDisplay", "QuestNow" } },
			right = { { "Light and effects", "WorldFullbright", "WorldNoFog", "WorldDisablePostFx" } },
		},

		{
			group = "Settings",
			name = "Safety",
			left = {
				{ "Mods", "GuardStaff", "GuardStaffAction", "StaffNow" },
				{ "Your character", "GuardPermaProtect" },
			},
			right = { { "Server", "GuardAntiAfk", "UiAutoReexec", "SwitchServer" } },
		},
		{
			group = "Settings",
			name = "Menu",
			left = { { "This menu", "UiHideKey", "UiPauseKey", "UiScale", "UiReduceMotion" } },
			right = { { "Performance", "PerfLowPower", "PerfFpsCap", "PerfHidePlayers", "PerfBlackScreen" } },
		},
		{
			group = "Settings",
			name = "Debug",
			left = { { "Live log", "LogShow", "LogLines" } },
			right = { { "Recorder", "LogRecord", "LogState" }, { "Share", "LogExport", "LogClear" } },
		},

		{
			name = "Info",
			pinned = true,
			left = { { "About", "*about" }, { "GitHub", "*github" }, { "Your settings", "*file" } },
			right = { { "What is new", "*news" }, { "Report a bug", "*report" }, { "Credits", "*credits" } },
		},
	},

	rows = {
		{ type = "info", id = "BossBoard", label = "Boss timers" },
		{ type = "info", id = "JobNow", label = "Current job" },
		{ type = "info", id = "GradeNow", label = "Your grade" },
		{ type = "info", id = "RaidNow", label = "Current raid" },
		{ type = "info", id = "RerollNow", label = "This life" },
		{ type = "info", id = "StatPoints", label = "Unspent points" },
		{ type = "info", id = "BuildSummary", label = "How you fight" },
		{ type = "info", id = "InstaKillNow", label = "Last use" },
		{ type = "info", id = "FightCounts", label = "This session" },
		{
			type = "action",
			id = "FightLogCopy",
			label = "Copy the log",
			desc = "Puts the fights of this session on your clipboard.",
			button = "Copy",
		},
		{
			type = "action",
			id = "FightLogSave",
			label = "Save the log",
			desc = "Writes it to a file in your executor's workspace folder.",
			button = "Save",
		},
		{
			type = "action",
			id = "FightLogClear",
			label = "Clear the log",
			desc = "Empties the log and sets the counts to zero.",
			button = "Clear",
			confirm = "Clear the fight log?",
		},
		{
			type = "action",
			id = "TravelGo",
			label = "Go there",
			desc = "Starts the trip to the destination above.",
			button = "Go There",
		},
		{
			type = "action",
			id = "TravelStop",
			label = "Stop the trip",
			desc = "Stops at once and gives you back control.",
			button = "Stop",
		},
		{
			type = "action",
			id = "TravelRefresh",
			label = "Update the list",
			desc = "Looks again for people, shops and shrines near you.",
			button = "Refresh List",
		},
		{
			type = "action",
			id = "UnlockShrines",
			label = "Unlock all shrines",
			desc = "Visits every shrine you have not found, so you can travel to them in the game. About 35 seconds each.",
			button = "Start",
		},
		{ type = "info", id = "TravelNow", label = "Current trip" },
		{ type = "info", id = "QuestNow", label = "Pointing to" },
		{ type = "info", id = "StaffNow", label = "Mods in this server" },
		{
			type = "action",
			id = "SwitchServer",
			label = "Switch server",
			desc = "Leaves this server and joins another public one.",
			button = "Switch",
			confirm = "Leave this server?",
		},
		{ type = "info", id = "LogLines", label = "Newest lines" },
		{ type = "info", id = "LogState", label = "Log status" },
		{
			type = "action",
			id = "LogExport",
			label = "Export the log",
			desc = "Saves one text file and copies it. Names and ids are removed, and nothing is sent.",
			button = "Export",
		},
		{
			type = "action",
			id = "LogClear",
			label = "Clear the log",
			desc = "Empties the memory and deletes every saved log and export.",
			button = "Clear",
			confirm = "Delete every debug log?",
		},
	},

	info = {
		-- Until this file is in the repo the name is text. Raise the number when the picture changes.
		logo = {
			url = "https://raw.githubusercontent.com/kitsuneislife/kyubi/refs/heads/main/assets/logo-128.png",
			file = "KyubiLogo-1.png",
		},
		checked = "1328",
		link = "github.com/kitsuneislife/kyubi",
		file = "KyubiCalamity.json",
		news = {
			date = "2026-12-29",
			title = "Boss cores are collected again",
			text = "After a boss dies, kyubi breaks the seal on what it leaves behind, so you get the Curse EXP and grade EXP.",
		},
		credits = { { "Made by", "kitsuneislife" }, { "Started from", "Fluffy, by bevankeren" } },
		origin = "The Calamity code began as a port of Fluffy (github.com/bevankeren/linkstart) and is being rewritten piece by piece.",
	},
})
