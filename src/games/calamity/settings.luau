--!strict
-- Every setting of the Calamity script, once (standards SET-1 to SET-10): type, limits, safe
-- default, words, what it needs and what beats it. ui-layout says where it is shown. Data only;
-- settings-migration reads the files of older versions.
--
-- To add a setting, add one entry beside its kin and give it a place in ui-layout. To rename an option, change
-- its label and put the old text in `was`; ids and keys never change.
-- FarmGoal is the only setting that starts automation. It is remembered, but the runtime
-- must wait for the player's Start, or a resume after a teleport, before it acts.

local Schema = require("../../core/settings-schema")
local Migration = require("./settings-migration")

type Entry = Schema.Entry
type Option = Schema.Option
type Condition = Schema.Condition

local SERVER_RISK = "The server can notice this. Your account may be punished."

local entries: { Entry } = {}

local function add(list: { Entry })
	table.move(list, 1, #list, #entries + 1, entries)
end

local function option(key: string, label: string, was: string?, about: string?): Option
	return { key = key, label = label, was = if was then { was } else nil, about = about }
end

-- What the queue can hold, in the default order. The UI makes its cards from the same list.
local ACTIVITIES: { Option } = {
	option("boss", "Bosses", "Boss Farm", "Fights the bosses you chose."),
	option("raid", "Raids", nil, "Enters the raid you chose and fights every wave."),
	option("jobs", "Phone jobs", "Phone Jobs", "Clocks in, answers calls and does each job."),
	option("quests", "Side quests", "Side Quests", "Does story, clan and other side quests."),
	option("bounties", "Wanted bounties", "Wanted Bounties", "Takes bounties from the wanted board."),
	option("grounds", "Cursed grounds", "Cursed Grounds", "Fights in the cursed grounds."),
	option("nearby", "Nearby enemies", "Nearby Enemies", "Fights enemies close to you."),
}
ACTIVITIES[4].was = { "Side Quests", "Clan & Quests" }

local QUEUE_DEFAULT = { "boss", "raid", "jobs", "quests", "bounties", "grounds", "nearby" }
local QUEUE_ON_DEFAULT = { "boss", "raid", "jobs", "quests", "grounds", "nearby" }

local function goal(...: string): Condition
	return { id = "FarmGoal", is = { ... } }
end

local function queued(activity: string): Condition
	return { id = "FarmQueueOn", is = { activity } }
end

local ANY_GOAL = { goal("level", "job", "grade", "raid", "boss", "reroll", "custom") }
local FOR_BOSSES = { goal("boss", "grade"), queued("boss") }
local FOR_RAIDS = { goal("raid"), queued("raid") }
local FOR_JOBS = { goal("level", "job", "grade"), queued("jobs"), { id = "FarmFiller", is = { "jobs" } } }

-- ---------------------------------------------------------------- Farm

add({
	{
		id = "FarmGoal",
		type = "choice",
		default = Schema.OFF,
		label = "Goal",
		desc = "What your character works on. Press Start to begin.",
		options = {
			option(Schema.OFF, "Off", nil, "You play. Nothing runs by itself."),
			option("level", "Level up", nil, "Side quests, phone jobs and nearby enemies."),
			option("job", "Auto job", nil, "Answers calls and does each job to the end."),
			option("grade", "Auto grade up", nil, "Finds what your next grade needs and does it."),
			option("raid", "Auto raid", nil, "Enters the raid you chose and fights every wave."),
			option("boss", "Farm bosses", nil, "Fights the bosses you chose as they come back."),
			option("reroll", "Reroll", nil, "Quests and raids up to level 60, for new spins. Spends your stat points, Curse Points and yen on its own build."),
			option("custom", "Custom", nil, "Your own list, in your own order."),
		},
	},
	{
		id = "FarmFiller",
		type = "choice",
		default = "quests",
		label = "While waiting",
		desc = "What to do while the goal has nothing ready.",
		options = {
			option("none", "Nothing"),
			option("quests", "Side quests"),
			option("jobs", "Phone jobs"),
			option("nearby", "Nearby enemies"),
		},
		shownFor = { goal("boss", "raid") },
	},
	{
		id = "FarmQueue",
		type = "order",
		default = QUEUE_DEFAULT,
		label = "Your order",
		desc = "The first one that is ready runs. Move them up or down.",
		options = ACTIVITIES,
		shownFor = { goal("custom") },
	},
	{
		id = "FarmQueueOn",
		type = "set",
		default = QUEUE_ON_DEFAULT,
		label = "Used in your order",
		desc = "Only these run. The others keep their place in the order.",
		options = ACTIVITIES,
		shownFor = { goal("custom") },
	},
})

add({
	{
		id = "FarmBossTargets",
		type = "set",
		default = { "choso", "naoya", "jogo", "hanami", "toji", "yuta" },
		label = "Bosses to fight",
		desc = "Levels are advice from the guide, not a limit.",
		options = {
			option("choso", "Choso", nil, "Level 40"),
			option("naoya", "Naoya Zenin", nil, "Level 42"),
			option("jogo", "Jogo", nil, "Level 50"),
			option("hanami", "Hanami", nil, "Level 45"),
			option("toji", "Toji Fushiguro", nil, "Level 50"),
			option("yuta", "Yuta Okkotsu", nil, "Level 55"),
			option("mei", "Mei Mei", nil, "Level 50"),
			option("maki", "Maki Zen'in", nil, "Level 50"),
			option("higuruma", "Higuruma", nil, "Level 50"),
			option("sukuna", "Sukuna", nil, "Level 60"),
			option("gojo", "Gojo", nil, "Level 60"),
			option("yaga", "Yaga", "Yago", "Level 45"),
			option("megumi", "Megumi", nil, "Level 50"),
		},
		dynamic = true,
		shownFor = FOR_BOSSES,
	},
	{
		id = "FarmBossSkipRewardCd",
		type = "toggle",
		default = true,
		label = "Only with full reward",
		desc = "Skips a boss while its reward is on cooldown for you.",
		shownFor = FOR_BOSSES,
	},
	{
		id = "FarmBossAboveLevel",
		type = "toggle",
		default = false,
		label = "Fight above my level",
		desc = "Also fights bosses that the guide advises for a higher level. You may die more.",
		shownFor = FOR_BOSSES,
	},
	{
		id = "FarmMammoths",
		type = "toggle",
		default = false,
		label = "Mammoths",
		desc = "Also fights the mammoths. The guide advises level 30 to 40.",
		shownFor = FOR_BOSSES,
	},
})

add({
	{
		id = "FarmJobWaitEnemies",
		type = "toggle",
		default = false,
		label = "Fight while waiting",
		desc = "Fights nearby enemies until a call comes.",
		shownFor = { goal("job") },
	},
	{
		id = "FarmJobMaxFails",
		type = "number",
		default = 3,
		min = 1,
		max = 10,
		step = 1,
		label = "Stop after failed jobs",
		desc = "Stops taking jobs when this many fail in a row.",
		shownFor = FOR_JOBS,
	},
})

add({
	{
		id = "FarmAutoVouch",
		type = "toggle",
		default = true,
		label = "Get vouched",
		desc = "Asks for a vouch when your grade EXP is full.",
		shownFor = { goal("level", "job", "grade"), queued("jobs") },
	},
	{
		id = "FarmAutoAssess",
		type = "toggle",
		default = false,
		label = "Take the assessment",
		desc = "Starts the assessment once you are ready. One try per grade.",
		shownFor = { goal("grade") },
		risk = "Can't be undone. You fail it by dying or by hitting a civilian.",
		hook = "assessment",
	},
})

add({
	{
		id = "FarmRaidArena",
		type = "choice",
		default = "pit",
		label = "Raid",
		desc = "The raid to run. One you can't enter says why.",
		options = {
			option("pit", "Disciplinary Pit", "Disciplinary Pit (Endless)", "Endless waves."),
			option("vault", "Cursed Warehouse"),
			option("ton", "Ton Room", nil, "Needs level 40."),
		},
		shownFor = FOR_RAIDS,
	},
	{
		id = "FarmRaidGrade",
		type = "choice",
		default = "auto",
		label = "Difficulty",
		desc = "The grade the raid starts at. Automatic picks one that fits your stats.",
		options = {
			option("auto", "Automatic", "Auto Match My Power"),
			option("grade4", "Grade 4"),
			option("grade3", "Grade 3"),
			option("grade2", "Grade 2"),
			option("semi1", "Semi-Grade 1"),
			option("grade1", "Grade 1"),
			option("special", "Special Grade"),
		},
		shownFor = FOR_RAIDS,
	},
	{
		id = "FarmRaidRuns",
		type = "number",
		default = 0,
		min = 0,
		max = 20,
		step = 1,
		label = "Raids to run",
		desc = "Stops after this many raids. 0 means no limit. In your own order with others, it is raids per turn, and 0 runs one.",
		shownFor = FOR_RAIDS,
	},
	{
		id = "FarmRaidAutoSkip",
		type = "toggle",
		default = false,
		label = "Vote to skip breaks",
		desc = "Votes to start the next wave after collecting and healing.",
		shownFor = FOR_RAIDS,
	},
})

add({
	{
		id = "FarmRerollReincarnate",
		type = "toggle",
		default = false,
		label = "Reincarnate at 60",
		desc = "At Curse 60 with 250,000 yen saved, Reroll ends every life left and starts over at level 1. "
			.. "It turns off when Reroll stops, the goal changes or the script starts.",
		shownFor = { goal("reroll") },
		risk = "Can't be undone. It uses up every life, and you lose your level and skill tree. You keep yen and items.",
	},
})

add({
	{
		id = "FarmAutoStats",
		type = "toggle",
		default = false,
		label = "Spend stat points",
		desc = "Spends points at the nearest shrine, out of combat. Spent points stay spent until a respec.",
		shownFor = ANY_GOAL,
	},
	{
		id = "FarmFocusStat",
		type = "choice",
		default = "strength",
		label = "Fill first",
		desc = "This stat gets points until it reaches its limit. Then the others follow.",
		options = {
			option("strength", "Strength"),
			option("defense", "Defense"),
			option("agility", "Agility"),
			option("intelligence", "Intelligence"),
			option("barrier", "Barrier"),
		},
		dynamic = true,
		needs = { "FarmAutoStats" },
		shownFor = ANY_GOAL,
	},
	{
		id = "FarmStatBatch",
		type = "number",
		default = 3,
		min = 1,
		max = 15,
		step = 1,
		unit = " points",
		label = "Go to shrine with",
		desc = "Waits for this many points before it goes to a shrine.",
		needs = { "FarmAutoStats" },
		shownFor = ANY_GOAL,
	},
})

-- Output and Reserves: their names in the game are not verified, so they wait for a hook.
for _, stat in {
	{ name = "Strength" },
	{ name = "Defense" },
	{ name = "Agility" },
	{ name = "Intelligence" },
	{ name = "Barrier" },
	{ name = "Output", hook = "stat-output" },
	{ name = "Reserves", hook = "stat-reserves" },
} :: { { name: string, hook: string? } } do
	add({
		{
			id = "FarmStatMax_" .. stat.name,
			type = "number",
			default = 300,
			min = 0,
			max = 300,
			step = 1,
			label = "Stop " .. stat.name .. " at",
			desc = "No more points after this value. 0 means never, 300 means no stop.",
			needs = { "FarmAutoStats" },
			shownFor = ANY_GOAL,
			hook = stat.hook,
		},
	})
end

add({
	{
		id = "FarmAutoCore",
		type = "toggle",
		default = true,
		label = "Collect boss core",
		desc = "Picks up the core a boss leaves behind.",
		shownFor = ANY_GOAL,
	},
	{
		id = "FarmAutoFood",
		type = "toggle",
		default = false,
		label = "Buy food",
		desc = "Buys rice balls, 50 yen each, when you are hungry and carry no food. Food you carry is eaten either way.",
		shownFor = ANY_GOAL,
	},
})

add({
	{
		id = "FarmStopLevel",
		type = "number",
		default = 0,
		min = 0,
		max = 60,
		step = 1,
		label = "Stop at level",
		desc = "Ends the farm at this level, after the raid or job in progress. 0 means no limit.",
		shownFor = ANY_GOAL,
	},
	{
		id = "FarmStopMinutes",
		type = "number",
		default = 0,
		min = 0,
		max = 720,
		step = 15,
		unit = " min",
		label = "Stop after",
		desc = "Ends the farm after this time, once the raid or job in progress is over. 0 means no limit.",
		shownFor = ANY_GOAL,
	},
})

-- ---------------------------------------------------------------- Fight

add({
	{
		id = "BuildEnergy",
		type = "choice",
		default = "auto",
		label = "Cursed energy",
		desc = "Whether your character has cursed energy. Automatic reads it from the game.",
		options = { option("auto", "Automatic"), option("yes", "I have it"), option("no", "I have none") },
	},
	{
		id = "BuildFight",
		type = "choice",
		default = "auto",
		label = "Fight with",
		desc = "What your character relies on. Automatic decides from your weapon, stats and moves.",
		options = {
			option("auto", "Automatic"),
			option("weapon", "Weapon first"),
			option("moves", "Moves first"),
		},
	},
})

add({
	{
		id = "FarmCombatStyle",
		type = "choice",
		default = "below",
		label = "Where to stand",
		desc = "Your place next to the target while the farm fights.",
		options = {
			option("behind", "Behind", "Stay Behind"),
			option("below", "Below", "Stay Below"),
			option("above", "Above", "Hover Above"),
			option("circle", "Circle around", "Circle Around"),
		},
	},
	{
		id = "FarmDistance",
		type = "number",
		default = 5,
		min = 3,
		max = 14,
		step = 1,
		unit = " studs",
		label = "Distance",
		desc = "How far from the target you stand. A character with little health stays at 8 or more.",
	},
	{
		id = "FarmMoves",
		type = "choice",
		default = "auto",
		label = "Moves to use",
		desc = "The moves the farm mixes with your attacks. Automatic uses those that fit the fight.",
		options = { option("auto", "Automatic"), option("picks", "My picks"), option("none", "None") },
	},
	{
		id = "FarmMovePicks",
		type = "set",
		default = {},
		label = "My picks",
		desc = "Only these moves are used. A move you no longer have stays in the list.",
		dynamic = true,
		shownFor = { { id = "FarmMoves", is = { "picks" } } },
	},
	{
		id = "FarmCamera",
		type = "toggle",
		default = false,
		label = "Farm camera",
		desc = "Turns the camera to the target while the farm fights.",
	},
})

add({
	{
		id = "FarmLowHpSafe",
		type = "toggle",
		default = true,
		label = "Stay alive",
		desc = "The farm leaves a fight when your health is low and heals first.",
	},
	{
		id = "FarmRetreatHp",
		type = "number",
		default = 35,
		min = 10,
		max = 60,
		step = 1,
		unit = "%",
		label = "Retreat below",
		desc = "Leaves the fight under this health. A character with little health leaves at 45% or more.",
		needs = { "FarmLowHpSafe" },
	},
	{
		id = "FarmRestHp",
		type = "number",
		default = 45,
		min = 10,
		max = 80,
		step = 1,
		unit = "%",
		label = "Rest below",
		desc = "Heals between fights under this health. Never lower than the retreat.",
		needs = { "FarmLowHpSafe" },
		atLeast = { id = "FarmRetreatHp", plus = 0 },
	},
	{
		id = "FarmReturnHp",
		type = "number",
		default = 70,
		min = 40,
		max = 100,
		step = 1,
		unit = "%",
		label = "Return above",
		desc = "Goes back to the fight over this health. Always at least 20% over the retreat.",
		needs = { "FarmLowHpSafe" },
		atLeast = { id = "FarmRetreatHp", plus = 20 },
	},
	{
		id = "CombatSimpleDomain",
		type = "toggle",
		default = true,
		label = "Answer domains",
		desc = "The farm uses Simple Domain when an enemy opens a domain, if you have it.",
	},
})

local function needsParry(entry: Entry): Entry
	entry.needs = { "ParryEnabled" }
	return entry
end

add({
	{
		id = "ParryKey",
		type = "key",
		default = Schema.NO_KEY,
		label = "Auto Parry key",
		desc = "Turns Auto Parry on and off.",
	},
	{
		id = "ParryEnabled",
		type = "toggle",
		default = false,
		label = "Auto Parry",
		desc = "Blocks, parries and dodges enemy attacks for you.",
		key = "ParryKey",
	},
	needsParry({
		id = "ParryMode",
		type = "choice",
		default = "smart",
		label = "Defense style",
		desc = "Smart parries normal attacks and dodges the ones you can't block.",
		options = {
			option("smart", "Smart", "Smart (Parry+Dodge)"),
			option("parry", "Parry only", "Parry Only"),
			option("dodge", "Dodge only", "Dodge Only"),
		},
	}),
	needsParry({
		id = "ParryChance",
		type = "number",
		default = 100,
		min = 1,
		max = 100,
		step = 1,
		unit = "%",
		label = "Parry chance",
		desc = "How many of the attacks it tries to parry.",
	}),
	needsParry({
		id = "ParryLeadMs",
		type = "number",
		default = 18,
		min = -25,
		max = 60,
		step = 1,
		unit = " ms",
		label = "Timing",
		desc = "How early it reacts. Raise it a little if parries come late.",
	}),
	needsParry({
		id = "ParryTargets",
		type = "set",
		default = { "sorcerers", "curses", "projectiles" },
		label = "Defend against",
		desc = "The attackers and attacks that Auto Parry answers.",
		options = {
			option("sorcerers", "Sorcerers and bosses", "Sorcerers & Bosses"),
			option("curses", "Curses and summons", "Curses & Summons"),
			option("projectiles", "Projectiles and skills", "Projectiles & Skills"),
		},
	}),
	needsParry({
		id = "ParryPlayers",
		type = "toggle",
		default = false,
		label = "Also defend against players",
		desc = "Auto Parry also answers attacks from other players.",
	}),
	needsParry({
		id = "ParryAutoFace",
		type = "toggle",
		default = true,
		label = "Face the attacker",
		desc = "Turns you to the attacker, because a block only works from the front.",
	}),
	needsParry({
		id = "ParryComboBreaker",
		type = "toggle",
		default = true,
		label = "Break combos",
		desc = "Uses Burst to leave an enemy combo. You need the Burst skill.",
	}),
	needsParry({
		id = "ParryShowHitboxes",
		type = "toggle",
		default = false,
		label = "Show attack ranges",
		desc = "Draws how far enemy attacks reach.",
	}),
	needsParry({
		id = "ParryThreatHud",
		type = "toggle",
		default = false,
		label = "Show defense bar",
		desc = "Shows a small defense bar on screen. You can drag it.",
	}),
})

add({
	{
		id = "InstaKillKey",
		type = "key",
		default = Schema.NO_KEY,
		label = "Insta Kill key",
		desc = "Turns Insta Kill on and off.",
	},
	{
		id = "InstaKillEnabled",
		type = "toggle",
		default = false,
		label = "Insta Kill",
		desc = "Finishes weakened enemies at once. Bosses need one hit first.",
		key = "InstaKillKey",
		risk = SERVER_RISK,
	},
	{
		id = "InstaKillThreshold",
		type = "number",
		default = 85,
		min = 5,
		max = 100,
		step = 1,
		unit = "%",
		label = "Finish below",
		desc = "Only enemies under this health are finished.",
		needs = { "InstaKillEnabled" },
	},
	{
		id = "InstaKillRange",
		type = "number",
		default = 120,
		min = 15,
		max = 250,
		step = 1,
		unit = " studs",
		label = "Range",
		desc = "Only enemies this close are finished.",
		needs = { "InstaKillEnabled" },
	},
})

add({
	{
		id = "QteAutoClash",
		type = "toggle",
		default = false,
		label = "Win clashes",
		desc = "Presses the keys of a clash for you.",
	},
	{
		id = "QteAutoVeil",
		type = "toggle",
		default = false,
		label = "Chant barriers",
		desc = "Presses the chant keys when you raise a barrier.",
	},
	{
		id = "QteAutoMomentum",
		type = "toggle",
		default = false,
		label = "Hit combo rings",
		desc = "Hits the timed rings of skill combos for you.",
	},
})

-- ---------------------------------------------------------------- Travel

add({
	{
		id = "MoveTravelTarget",
		type = "choice",
		default = "objective",
		label = "Destination",
		desc = "Where the Go There button takes you.",
		options = { option("objective", "Current objective", "[Quest] Current Objective") },
		dynamic = true,
	},
	{
		id = "MoveTravelMode",
		type = "choice",
		default = "fly",
		label = "Travel by",
		desc = "How you get to a destination. The farm uses this too.",
		options = {
			option("fly", "Fly"),
			{ key = "teleport", label = "Teleport", about = SERVER_RISK, risk = SERVER_RISK },
		},
	},
	{
		id = "MoveTravelSpeed",
		type = "number",
		default = 74,
		min = 30,
		max = 92,
		step = 1,
		unit = " studs/s",
		label = "Travel speed",
		desc = "Used when you travel by flying, and for short trips.",
	},
})

add({
	{
		id = "MoveFlyKey",
		type = "key",
		default = Schema.NO_KEY,
		label = "Fly key",
		desc = "Turns Fly on and off.",
	},
	{
		id = "MoveFly",
		type = "toggle",
		default = false,
		label = "Fly",
		desc = "You fly with your movement keys. The farm waits meanwhile.",
		key = "MoveFlyKey",
		conflicts = {
			{ id = "FarmGoal", winner = "MoveFly", text = "Paused: you are flying", rule = "CFL-9" },
		},
	},
	{
		id = "MoveFlySpeed",
		type = "number",
		default = 72,
		min = 20,
		max = 95,
		step = 1,
		unit = " studs/s",
		label = "Fly speed",
		desc = "How fast you fly.",
		needs = { "MoveFly" },
	},
	{
		id = "MoveNoclipKey",
		type = "key",
		default = Schema.NO_KEY,
		label = "Noclip key",
		desc = "Turns Noclip on and off.",
	},
	{
		id = "MoveNoclip",
		type = "toggle",
		default = false,
		label = "Noclip",
		desc = "You walk through walls.",
		key = "MoveNoclipKey",
	},
	{
		id = "MoveSpeedKey",
		type = "key",
		default = Schema.NO_KEY,
		label = "Speed Boost key",
		desc = "Turns Speed Boost on and off.",
	},
	{
		id = "MoveSpeedBoost",
		type = "toggle",
		default = false,
		label = "Speed Boost",
		desc = "You walk faster. It waits while the farm or Fly moves you.",
		key = "MoveSpeedKey",
		conflicts = {
			{
				id = "FarmGoal",
				winner = "FarmGoal",
				text = "Speed Boost waits while the farm moves you",
				rule = "CFL-10",
			},
			{ id = "MoveFly", winner = "MoveFly", text = "Speed Boost waits while you fly", rule = "CFL-10" },
		},
	},
	{
		id = "MoveWalkSpeed",
		type = "number",
		default = 42,
		min = 24,
		max = 65,
		step = 1,
		unit = " studs/s",
		label = "Boost speed",
		desc = "How fast you walk with Speed Boost.",
		needs = { "MoveSpeedBoost" },
	},
})

-- ---------------------------------------------------------------- See

add({
	{
		id = "QuestArrowKey",
		type = "key",
		default = Schema.NO_KEY,
		label = "Quest arrow key",
		desc = "Turns Quest arrow on and off.",
	},
	{
		id = "QuestArrowEnabled",
		type = "toggle",
		default = false,
		label = "Quest arrow",
		desc = "Shows the way to your objective.",
		key = "QuestArrowKey",
	},
	{
		id = "QuestTrackMode",
		type = "choice",
		default = "active",
		label = "Point to",
		desc = "The objectives the arrow follows.",
		options = {
			option("active", "Active quest and mission", "Active Quest & Mission"),
			option("tracked", "Tracked quest only", "Tracked Quest Only"),
			option("all", "All active quests", "All Active Quests"),
			option("givers", "Nearby quest givers", "Nearby Quest Givers"),
		},
		needs = { "QuestArrowEnabled" },
	},
	{
		id = "QuestDisplay",
		type = "set",
		default = { "trail", "beacon" },
		label = "Markers",
		desc = "How the way is shown in the world.",
		options = {
			option("trail", "Footprint trail", "Footprint Trail"),
			option("beacon", "Goal beacon", "Goal Beacon"),
		},
		needs = { "QuestArrowEnabled" },
	},
})

add({
	{
		id = "EspKey",
		type = "key",
		default = Schema.NO_KEY,
		label = "Labels key",
		desc = "Turns Labels on and off.",
	},
	{
		id = "EspEnabled",
		type = "toggle",
		default = false,
		label = "Labels through walls",
		desc = "Shows characters and items behind walls.",
		key = "EspKey",
	},
	{
		id = "EspCategories",
		type = "set",
		default = { "players", "bosses", "curses", "npcs", "loot" },
		label = "Show",
		desc = "The characters and items that get a label.",
		options = {
			option("players", "Players"),
			option("bosses", "Bosses and sorcerers", "Bosses & Sorcerers"),
			option("curses", "Curse spirits", "Curse Spirits"),
			option("npcs", "Shops and story NPCs", "Shops & Story NPCs"),
			option("loot", "Loot and drops", "Loot & Drops"),
			option("shrines", "Shrines"),
		},
		needs = { "EspEnabled" },
	},
	{
		id = "EspDetails",
		type = "set",
		default = { "box", "bars", "weapon", "alerts" },
		label = "Details",
		desc = "What each label contains.",
		options = {
			option("box", "Corner box", "Corner Box"),
			option("bars", "Health and posture bars", "Health & Posture Bars"),
			option("weapon", "Weapon, grade and clan", "Weapon, Grade & Clan"),
			option("alerts", "Counter and hidden alerts", "Counter & Hidden Alerts"),
			option("glow", "Character glow", "Character Glow"),
		},
		needs = { "EspEnabled" },
	},
	{
		id = "EspMaxDist",
		type = "number",
		default = 650,
		min = 100,
		max = 1500,
		step = 1,
		unit = " studs",
		label = "View distance",
		desc = "Nothing farther than this gets a label.",
		needs = { "EspEnabled" },
	},
})

add({
	{
		id = "WorldFullbright",
		type = "toggle",
		default = false,
		label = "Full brightness",
		desc = "Lights up dark places.",
	},
	{
		id = "WorldNoFog",
		type = "toggle",
		default = false,
		label = "No fog",
		desc = "Removes fog, mist and snow haze.",
	},
	{
		id = "WorldDisablePostFx",
		type = "toggle",
		default = false,
		label = "No screen effects",
		desc = "Removes shadows, blur and glare. This can raise your FPS.",
	},
})

-- ---------------------------------------------------------------- Setup

add({
	{
		id = "GuardStaff",
		type = "toggle",
		default = false,
		label = "Mod protection",
		desc = "Reacts when a game mod joins your server.",
	},
	{
		id = "GuardStaffAction",
		type = "choice",
		default = "pause",
		label = "If a mod joins",
		desc = "Pause stops everything, Notify only tells you, Hop changes server.",
		options = { option("pause", "Pause"), option("notify", "Notify"), option("hop", "Hop") },
		needs = { "GuardStaff" },
	},
	{
		id = "GuardPermaProtect",
		type = "toggle",
		default = false,
		label = "Protect perma-death slot",
		desc = "On low health it moves you into the sky and changes server. Only for perma-death slots.",
	},
	{
		id = "GuardAntiAfk",
		type = "toggle",
		default = false,
		label = "Stay connected",
		desc = "Roblox does not disconnect you for being idle.",
	},
	{
		id = "UiAutoReexec",
		type = "toggle",
		default = false,
		label = "Resume after server switch",
		desc = "Your farm carries on in the new server. Raids always do.",
	},
})

add({
	{
		id = "PerfLowPower",
		type = "toggle",
		default = false,
		label = "Save power",
		desc = "Runs the game at 25 FPS, whatever the FPS limit says.",
		hook = "fps-cap",
	},
	{
		id = "PerfFpsCap",
		type = "number",
		default = 0,
		min = 0,
		max = 240,
		step = 1,
		unit = " FPS",
		label = "FPS limit",
		desc = "The most frames per second. 0 means no limit.",
		hook = "fps-cap",
	},
	{
		id = "PerfHidePlayers",
		type = "toggle",
		default = false,
		label = "Hide players",
		desc = "Other players are not drawn, only on your screen. They stay visible in a spar and while Auto Parry defends against players.",
	},
	{
		id = "PerfBlackScreen",
		type = "toggle",
		default = false,
		label = "Black screen",
		desc = "For long runs: the game is not drawn, only what the script does. Everything goes on. Show the game on that screen turns it off.",
	},
})

add({
	{
		id = "UiHideKey",
		type = "key",
		default = "RightShift",
		label = "Show or hide menu",
		desc = "Features keep running while it is hidden.",
	},
	{
		id = "UiPauseKey",
		type = "key",
		default = Schema.NO_KEY,
		label = "Pause or resume",
		desc = "Presses the large button from anywhere.",
	},
	{
		id = "UiScale",
		type = "number",
		default = 100,
		min = 80,
		max = 130,
		step = 5,
		unit = "%",
		label = "Menu size",
		desc = "Makes the whole menu smaller or larger.",
	},
	{
		id = "UiReduceMotion",
		type = "toggle",
		default = false,
		label = "No animations",
		desc = "Colours change at once.",
	},
	{
		id = "LogRecord",
		type = "choice",
		default = "normal",
		label = "What to record",
		desc = "Stays on this computer. Helps to find out why something went wrong.",
		options = {
			option(Schema.OFF, "Off"),
			option("errors", "Problems only"),
			option("normal", "Normal", nil, "Every decision in memory, the main ones on disk."),
			option("everything", "Everything", nil, "Every decision on disk too."),
		},
	},
	{
		id = "LogShow",
		type = "choice",
		default = "all",
		label = "Lines to show",
		desc = "Which lines you see here. The export has all of them.",
		options = {
			option("all", "All lines"),
			option("problems", "Problems"),
			option("goal", "Goal"),
			option("combat", "Combat"),
			option("move", "Movement"),
			option("job", "Jobs"),
			option("raid", "Raids"),
			option("grade", "Grade"),
			option("settings", "Settings"),
			option("ui", "Messages"),
			option("script", "Script"),
		},
	},
})

local schema = Schema.new(entries)

return table.freeze({
	schema = schema,
	version = 1,
	migrations = { [0] = Migration.fromOldHub(schema, ACTIVITIES) },
	activities = ACTIVITIES,
})
