--!strict
-- What the settings store means to the modules that still read ctx.S and to the old menu: which field
-- a setting fills, and the label its key had there. Deleted when nothing reads ctx.S any more.
-- Pure, so it is tested without the game.

local Schema = require("../../core/settings-schema")
local SettingsStore = require("../../core/settings-store")

type Store = SettingsStore.Store

local LegacySettings = {}

-- Setting to its field in ctx.S
local FIELDS: { [string]: { string } } = {
	ParryEnabled = { "parry", "enabled" },
	ParryMode = { "parry", "mode" },
	ParryChance = { "parry", "parryChance" },
	ParryLeadMs = { "parry", "leadMs" },
	ParryPlayers = { "parry", "parryPlayers" },
	ParryAutoFace = { "parry", "autoFace" },
	ParryComboBreaker = { "parry", "comboBreaker" },
	ParryShowHitboxes = { "parry", "showHitboxes" },
	ParryThreatHud = { "parry", "threatHud" },
	InstaKillEnabled = { "farm", "instaKill" },
	InstaKillThreshold = { "farm", "instaKillThreshold" },
	InstaKillRange = { "farm", "instaKillRange" },
	QteAutoClash = { "qte", "autoClash" },
	QteAutoVeil = { "qte", "autoVeilChant" },
	QteAutoMomentum = { "qte", "autoMomentum" },
	FarmCombatStyle = { "farm", "style" },
	FarmDistance = { "farm", "distance" },
	FarmLowHpSafe = { "farm", "lowHpSafe" },
	FarmAutoCore = { "farm", "autoCore" },
	FarmBossSkipRewardCd = { "farm", "bossSkipRewardCd" },
	FarmRaidAutoSkip = { "farm", "raidAutoSkip" },
	FarmRaidArena = { "farm", "raidArena" },
	FarmRaidGrade = { "farm", "raidGrade" },
	FarmAutoFood = { "farm", "autoFood" },
	FarmJobWaitEnemies = { "farm", "jobWaitEnemies" },
	FarmRerollReincarnate = { "farm", "rerollReincarnate" },
	FarmAutoStats = { "farm", "autoStats" },
	FarmFocusStat = { "farm", "focusStat" },
	FarmStatBatch = { "farm", "statBatch" },
	MoveFly = { "move", "flyEnabled" },
	MoveFlySpeed = { "move", "flySpeed" },
	MoveNoclip = { "move", "noclipEnabled" },
	MoveSpeedBoost = { "move", "speedEnabled" },
	MoveWalkSpeed = { "move", "walkSpeed" },
	MoveTravelTarget = { "move", "tweenTarget" },
	MoveTravelMode = { "move", "travelMode" },
	MoveTravelSpeed = { "move", "tweenSpeed" },
	QuestArrowEnabled = { "quest", "enabled" },
	QuestTrackMode = { "quest", "mode" },
	WorldFullbright = { "world", "fullbright" },
	WorldNoFog = { "world", "noFog" },
	WorldDisablePostFx = { "world", "disablePostFx" },
	EspEnabled = { "esp", "enabled" },
	EspMaxDist = { "esp", "maxDistance" },
	GuardStaff = { "guard", "staffGuard" },
	GuardStaffAction = { "guard", "staffAction" },
	GuardPermaProtect = { "guard", "permaProtect" },
	GuardAntiAfk = { "guard", "antiAfk" },
	UiAutoReexec = { "ui", "autoReexec" },
	UiHideName = { "ui", "hideName" },
	PerfLowPower = { "perf", "lowPower" },
	PerfFpsCap = { "perf", "fpsCap" },
}

-- Sets that were one flag per key
local FLAGS: { [string]: { group: string, keys: { [string]: { string } } } } = {
	ParryTargets = {
		group = "parry",
		keys = {
			sorcerers = { "parryNpcs" },
			curses = { "parryCurses", "parryShikigami" },
			projectiles = { "parryProjectiles", "parryAoE" },
		},
	},
	QuestDisplay = { group = "quest", keys = { trail = { "showTrail" }, beacon = { "showBeacon" } } },
	EspCategories = {
		group = "esp",
		keys = {
			players = { "showPlayers" },
			bosses = { "showBosses" },
			curses = { "showCurses" },
			npcs = { "showNpcs" },
			loot = { "showLoot" },
			shrines = { "showShrines" },
		},
	},
	EspDetails = {
		group = "esp",
		keys = {
			box = { "showBoxes" },
			bars = { "showBars" },
			weapon = { "showWeapon" },
			alerts = { "showAlerts" },
			glow = { "showChams" },
		},
	},
}

local function declared(entry: Schema.Entry, key: string): Schema.Option?
	for _, option in entry.options or {} do
		if option.key == key then
			return option
		end
	end
	return nil
end

-- The old menu's name for a key: its first older label, else the label it has. Bosses, moves and
-- stats go by the name the game gives them, because the game code compares with it.
function LegacySettings.label(store: Store, schema: Schema.Schema, id: string, key: string): string
	local entry = schema.byId[id]
	if entry.dynamic and id ~= "MoveTravelTarget" then
		for _, offer in store:optionsFor(id) do
			if offer.key == key then
				return offer.label
			end
		end
	end
	local option = declared(entry, key)
	if not option then
		return key -- a destination goes by its label
	end
	return if option.was then option.was[1] else option.label
end

-- What runs, in order: the keys of the queue that are switched on.
function LegacySettings.activeQueue(store: Store): { string }
	local on = store:get("FarmQueueOn")
	local active: { string } = {}
	for _, key in store:get("FarmQueue") do
		if on[key] then
			table.insert(active, key)
		end
	end
	return active
end

-- The five priorities of the old menu, "None" where the queue ends.
function LegacySettings.priorities(store: Store, schema: Schema.Schema): { string }
	local out: { string } = {}
	local active = LegacySettings.activeQueue(store)
	for index = 1, math.max(5, #active) do
		out[index] = if active[index] then LegacySettings.label(store, schema, "FarmQueue", active[index]) else "None"
	end
	return out
end

-- The queue after the player picks `label` as priority `index`. An activity that already had a place
-- changes places with it. Returns the order and what is on.
function LegacySettings.withPriority(
	store: Store,
	schema: Schema.Schema,
	index: number,
	label: string
): ({ string }, { string })
	local active: { [number]: string } = table.clone(LegacySettings.activeQueue(store)) :: any
	local length = math.max(5, #active)
	local picked: string? = nil
	for _, option in schema.byId.FarmQueue.options or {} do
		if option.label == label or (option.was and table.find(option.was, label)) then
			picked = option.key
		end
	end
	for other = 1, length do
		if picked and active[other] == picked then
			active[other] = active[index]
		end
	end
	active[index] = picked :: any
	local on: { string } = {}
	for place = 1, length do
		if active[place] then
			table.insert(on, active[place])
		end
	end
	local order = table.clone(on)
	for _, key in store:get("FarmQueue") do
		if not table.find(order, key) then
			table.insert(order, key)
		end
	end
	return order, on
end

-- Puts a setting into the tables the old modules read. Those keep references, so the tables stay.
-- `value`: what to put there instead of the saved value, for a choice of the script and not of the player.
function LegacySettings.write(S: any, store: Store, schema: Schema.Schema, id: string, value: any)
	local given = if value == nil then store:get(id) else value
	local field, flags = FIELDS[id], FLAGS[id]
	if field then
		S[field[1]][field[2]] = if schema.byId[id].type == "choice"
			then LegacySettings.label(store, schema, id, given)
			else given
	elseif flags then
		for key, names in flags.keys do
			for _, name in names do
				S[flags.group][name] = given[key] == true
			end
		end
	elseif id == "FarmQueue" or id == "FarmQueueOn" then
		local priority = S.farm.priority
		table.clear(priority)
		for index, label in LegacySettings.priorities(store, schema) do
			priority[index] = label
		end
	elseif id == "FarmBossTargets" then
		table.clear(S.farm.bossTargets)
		for key in given do
			S.farm.bossTargets[LegacySettings.label(store, schema, id, key)] = true
		end
	end
end

-- The value the old menu's control of the same id shows.
function LegacySettings.controlValue(store: Store, schema: Schema.Schema, id: string): any
	local value = store:get(id)
	local kind = schema.byId[id].type
	if kind == "choice" then
		return LegacySettings.label(store, schema, id, value)
	elseif kind == "set" then
		local labels: { [string]: boolean } = {}
		for key in value do
			labels[LegacySettings.label(store, schema, id, key)] = true
		end
		return labels
	end
	return value
end

-- The other way: what the control gave, with keys for labels. Values that are not labels stay.
function LegacySettings.fromControl(store: Store, schema: Schema.Schema, id: string, value: any): any
	local kind = schema.byId[id].type
	if kind ~= "choice" and kind ~= "set" then
		return value
	end
	local keys: { [string]: string } = {}
	for _, offer in store:optionsFor(id) do
		keys[LegacySettings.label(store, schema, id, offer.key)] = offer.key
	end
	if kind == "choice" then
		return keys[value] or value
	end
	local out: { string } = {}
	for _, label in value do
		table.insert(out, keys[label] or label)
	end
	return out
end

-- The labels the old menu's list of a setting offers.
function LegacySettings.labels(store: Store, schema: Schema.Schema, id: string): { string }
	local out: { string } = {}
	for _, offer in store:optionsFor(id) do
		local label = LegacySettings.label(store, schema, id, offer.key)
		if not table.find(out, label) then
			table.insert(out, label)
		end
	end
	return out
end

-- What the old farm switches ask for as one goal, and which activities run when the goal is a queue of
-- its own. Nil: nothing is on. The same rules as the migration of an old file.
function LegacySettings.goalFor(isOn: (id: string) -> boolean): (string?, { string }?)
	if isOn("FarmReroll") then
		return "reroll", nil
	elseif isOn("FarmEnabled") then
		return "custom", nil
	end
	local activities: { string } = {}
	local goal: string? = nil
	for _, switch in
		{
			{ "FarmAutoBoss", "boss", "boss" },
			{ "FarmAutoRaid", "raid", "raid" },
			{ "FarmAutoPhoneJobs", "jobs", "job" },
			{ "FarmAutoClanQuests", "quests", "custom" },
		}
	do
		if isOn(switch[1]) then
			table.insert(activities, switch[2])
			goal = switch[3]
		end
	end
	if #activities > 1 then
		goal = "custom"
	end
	return goal, if goal == "custom" then activities else nil
end

return LegacySettings
