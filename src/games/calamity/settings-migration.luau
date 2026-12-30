--!strict
-- From the old hub's flat file (version 0) to settings version 1: several switches and five
-- priorities become one goal and one queue, skill slots become picks, labels become keys.
-- A goal is only remembered here; it never starts by itself.

local Schema = require("../../core/settings-schema")
local BossNames = require("./farm/boss-names")

type Values = { [string]: any }

-- The old hub wrote only what the player had changed, so a missing priority had this value.
local OLD_PRIORITIES = { "Side Quests", "Phone Jobs", "Boss Farm", "Raids", "Nearby Enemies" }

-- Old switches that each started a loop of their own, in the order they ran.
local OLD_SWITCHES = {
	{ id = "FarmAutoBoss", activity = "boss", goal = "boss" },
	{ id = "FarmAutoRaid", activity = "raid", goal = "raid" },
	{ id = "FarmAutoPhoneJobs", activity = "jobs", goal = "job" },
	{ id = "FarmAutoClanQuests", activity = "quests", goal = "custom" },
}

local function activityFor(activities: { Schema.Option }, label: any): string?
	for _, activity in activities do
		if activity.label == label or (activity.was and table.find(activity.was, label)) then
			return activity.key
		end
	end
	return nil
end

-- The queue the player had built. Nil when they never changed it.
local function oldQueue(activities: { Schema.Option }, values: Values): { string }?
	local list: { string } = {}
	local touched = false
	for index, default in OLD_PRIORITIES do
		local saved = values["FarmPriority" .. index]
		touched = touched or saved ~= nil
		local key = activityFor(activities, if saved == nil then default else saved)
		if key and not table.find(list, key) then
			table.insert(list, key)
		end
	end
	return if touched then list else nil
end

local function migrateGoal(activities: { Schema.Option }, values: Values)
	local queue = oldQueue(activities, values)
	local switches: { string } = {}
	local single: string? = nil
	for _, switch in OLD_SWITCHES do
		if values[switch.id] == true then
			table.insert(switches, switch.activity)
			single = switch.goal
		end
	end
	if values.FarmReroll == true then
		values.FarmGoal = "reroll"
	elseif #switches == 1 then
		values.FarmGoal = single
	elseif #switches > 1 then
		values.FarmGoal = "custom"
	end
	if values.FarmGoal == "raid" then
		values.FarmRaidRuns = 0 -- the old switch had no limit
	end
	local on = queue
	if #switches > 0 and values.FarmGoal == "custom" then
		-- only what was on runs, in the player's own order when there is one
		on = switches
		local order = queue or {}
		for _, key in switches do
			if not table.find(order, key) then
				table.insert(order, key)
			end
		end
		queue = order
	end
	if queue and on then
		values.FarmQueue = queue -- validation adds the others after these
		values.FarmQueueOn = table.clone(on)
	end
end

local function migrateMoves(values: Values)
	local saved: any = values.FarmSkills
	if type(saved) == "table" and #saved > 0 then
		values.FarmMoves = "picks"
		-- slots until the game's list arrives and names them (`was` of each live option)
		values.FarmMovePicks = table.clone(saved)
	end
end

local RETIRED = {
	"FarmEnabled",
	"FarmReroll",
	"FarmAutoBoss",
	"FarmAutoRaid",
	"FarmAutoPhoneJobs",
	"FarmAutoClanQuests",
	"FarmPriority1",
	"FarmPriority2",
	"FarmPriority3",
	"FarmPriority4",
	"FarmPriority5",
	"FarmSkills",
}

-- These move, spend, fight or cannot be undone, so the player switches them on again.
local NEVER_CARRIED = {
	"FarmRerollReincarnate",
	"FarmAutoAssess",
	"FarmAutoStats",
	"FarmAutoFood",
	"MoveFly",
	"MoveNoclip",
	"MoveSpeedBoost",
	"ParryEnabled",
	"InstaKillEnabled",
}

-- The old list showed the names of the game's journal, which may differ from the labels here.
local function migrateBosses(schema: Schema.Schema, values: Values)
	local saved: any = values.FarmBossTargets
	if type(saved) ~= "table" then
		return
	end
	local bosses = {}
	for _, option in schema.byId.FarmBossTargets.options or {} do
		table.insert(bosses, { Name = option.label, Key = option.key })
	end
	local names: { any } = {}
	for _, name: any in ipairs(saved :: { any }) do
		local boss = if type(name) == "string" then BossNames.fromLabel(bosses, name) else nil
		table.insert(names, if boss then boss.Key else name)
	end
	values.FarmBossTargets = names
end

local function dropPlayers(values: Values)
	local saved: any = values.ParryTargets
	if type(saved) ~= "table" then
		return
	end
	-- players have a switch of their own now, which starts off
	local kept: { any } = {}
	for _, label: any in ipairs(saved :: { any }) do
		if label ~= "Players" then
			table.insert(kept, label)
		end
	end
	values.ParryTargets = kept
end

local Migration = {}

-- `activities` are the options of the queue. The returned function leaves its input alone.
function Migration.fromOldHub(schema: Schema.Schema, activities: { Schema.Option }): (saved: Values) -> Values
	local migrateLabels = Schema.migrateLabels(schema)
	return function(saved)
		local values: Values = table.clone(saved)
		migrateGoal(activities, values)
		migrateMoves(values)
		for _, id in RETIRED do
			values[id] = nil
		end
		for _, id in NEVER_CARRIED do
			values[id] = nil
		end
		migrateBosses(schema, values)
		dropPlayers(values)
		return migrateLabels(values)
	end
end

return Migration
