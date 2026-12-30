--!strict
-- What the menu needs beyond the settings: the order of the pages, the plan of the goal, and the
-- rows that store nothing. The game's ui module fills them with win:info and win:onPress.
-- Settings place themselves (page and section in settings.luau); rows here go next to them.

local GoalPlan = require("./goal-plan")

local LOG = "Fight log"

return table.freeze({
	pages = { "Fight", "Travel", "See", "Setup" },
	goal = "FarmGoal",
	order = "FarmQueue",
	on = "FarmQueueOn",
	plan = GoalPlan.plan,
	activities = GoalPlan.activities,
	rows = {
		{ type = "info", id = "BossBoard", label = "Boss timers", with = "FarmBossTargets" },
		{ type = "info", id = "JobNow", label = "Current job", with = "FarmJobWaitEnemies", before = true },
		{ type = "info", id = "GradeNow", label = "Your grade", with = "FarmAutoVouch", before = true },
		{ type = "info", id = "RaidNow", label = "Current raid", with = "FarmRaidArena", before = true },
		{ type = "info", id = "RerollNow", label = "This life", with = "FarmRerollReincarnate", before = true },
		{ type = "info", id = "StatPoints", label = "Unspent points", with = "FarmAutoStats", before = true },

		{ type = "info", id = "BuildSummary", label = "How you fight", with = "BuildEnergy", before = true },
		{ type = "info", id = "InstaKillNow", label = "Last use", with = "InstaKillRange" },
		{ type = "info", id = "FightCounts", label = "This session", page = "Fight", section = LOG },
		{
			type = "action",
			id = "FightLogCopy",
			label = "Copy the log",
			desc = "Puts the fights of this session on your clipboard.",
			button = "Copy",
			page = "Fight",
			section = LOG,
		},
		{
			type = "action",
			id = "FightLogSave",
			label = "Save the log",
			desc = "Writes it to a file in your executor's workspace folder.",
			button = "Save",
			page = "Fight",
			section = LOG,
		},
		{
			type = "action",
			id = "FightLogClear",
			label = "Clear the log",
			desc = "Empties the log and sets the counts to zero.",
			button = "Clear",
			confirm = "Clear the fight log?",
			page = "Fight",
			section = LOG,
		},

		{
			type = "action",
			id = "TravelGo",
			label = "Go there",
			desc = "Starts the trip to the destination above.",
			button = "Go There",
			with = "MoveTravelTarget",
		},
		{
			type = "action",
			id = "TravelStop",
			label = "Stop the trip",
			desc = "Stops at once and gives you back control.",
			button = "Stop",
			with = "MoveTravelTarget",
		},
		{
			type = "action",
			id = "TravelRefresh",
			label = "Update the list",
			desc = "Looks again for people, shops and shrines near you.",
			button = "Refresh List",
			with = "MoveTravelTarget",
		},
		{
			type = "action",
			id = "UnlockShrines",
			label = "Unlock all shrines",
			desc = "Visits every shrine you have not found, so you can travel to them in the game. About 35 seconds each.",
			button = "Start",
			page = "Travel",
			section = "Go somewhere",
		},

		{ type = "info", id = "QuestNow", label = "Pointing to", with = "QuestArrowEnabled" },
		{ type = "info", id = "StaffNow", label = "Mods in this server", with = "GuardStaffAction" },
		{
			type = "action",
			id = "SwitchServer",
			label = "Switch server",
			desc = "Leaves this server and joins another public one.",
			button = "Switch",
			confirm = "Leave this server?",
			page = "Setup",
			section = "Safety",
		},
	},
})
