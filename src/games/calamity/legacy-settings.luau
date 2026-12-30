--!strict
-- What the settings store means to the modules that still read ctx.S: which field a setting fills, and
-- the label its key has there. Deleted when nothing reads ctx.S any more.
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
	PerfLowPower = { "perf", "lowPower" },
	PerfFpsCap = { "perf", "fpsCap" },
	PerfHidePlayers = { "perf", "hidePlayers" },
	PerfBlackScreen = { "perf", "blackScreen" },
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

-- The old modules' name for a key: its first older label, else the label it has. Bosses, moves and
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
	elseif id == "FarmBossTargets" then
		table.clear(S.farm.bossTargets)
		for key in given do
			S.farm.bossTargets[LegacySettings.label(store, schema, id, key)] = true
		end
	end
end

return LegacySettings
