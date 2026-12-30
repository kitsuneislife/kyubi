--!strict
-- Turns the raw facts of the player's character into one profile that every system asks.
-- A fact that could not be read stays nil or "unknown"; it is never guessed.
local MoveRules = require("./move-rules")

local Profile = {}

export type Move = {
	name: string,
	bar: number,
	slot: number?,
	kind: string,
	press: string,
	art: boolean,
	cost: number?,
	ready: boolean,
	why: string?,
	rule: MoveRules.Rule,
	tool: any,
}
export type RawMove = {
	name: string,
	bar: number?,
	slot: number?,
	onLitBar: boolean?,
	holdKey: boolean?,
	zoneNeed: number?,
	cost: number?,
	ready: boolean?,
	why: string?,
	tool: any,
}
export type Facts = {
	alive: boolean?,
	energyAttr: any,
	energyNow: number?,
	energyMax: number?,
	reservesCap: number?,
	defenseCap: number?,
	technique: any,
	weapon: any,
	level: number?,
	grade: string?,
	nodes: { [string]: boolean }?,
	moves: { RawMove }?,
	items: { [string]: number }?,
	statuses: { [string]: any }?,
	lives: number?,
	perma: boolean?,
	bleeding: boolean?,
}
-- The option keys of BuildEnergy (auto, yes, no) and BuildFight (auto, weapon, moves)
export type Overrides = { energy: string?, fight: string? }
export type Learned = { guardRefused: boolean? }
export type Profile = {
	ready: boolean,
	energy: string,
	energyFrom: string,
	energyNow: number?,
	energyMax: number?,
	technique: string,
	weapon: string,
	weaponKind: string,
	moves: { Move },
	guard: string,
	fight: string,
	fragile: boolean,
	lastLife: boolean,
	level: number?,
	grade: string?,
	nodes: { [string]: boolean },
	items: { [string]: number }?,
	bleeding: boolean,
	status: { [string]: boolean },
	unknownStatuses: { string },
	canAttack: boolean,
	canGuard: boolean,
	contradicted: boolean,
}

local LOW_CAP = 25 -- stat cap of the weak-energy and Overwhelming paths (notes: heavenly-restriction)
local INFINITY_LEVEL = 14 -- notes: limitless

-- Status effects that change the fight (G39). Only St_Shaken, St_Frozen and St_TraitWinded are known
-- attribute names; the others are matched by their word, so a name spelled another way still counts
-- and an unknown one only goes to the log.
local STATUS_WORDS = {
	{ word = "sealed", id = "sealed" },
	{ word = "confiscat", id = "confiscated" },
	{ word = "burntout", id = "burntOut" },
	{ word = "burnout", id = "burntOut" },
	{ word = "brokenarm", id = "brokenArm" },
	{ word = "armbroken", id = "brokenArm" },
	{ word = "poison", id = "poisoned" },
	{ word = "shaken", id = "shaken" },
	{ word = "frozen", id = "frozen" },
	{ word = "winded", id = "winded" },
}

local function isOn(value: any): boolean
	return value ~= nil and value ~= false and value ~= 0 and value ~= ""
end

-- raw: attribute name to value, for the attributes that look like a status
function Profile.readStatuses(raw: { [string]: any }?): ({ [string]: boolean }, { string })
	local status: { [string]: boolean } = {}
	local unknown: { string } = {}
	for name, value in raw or {} do
		if isOn(value) then
			local plain = string.gsub(string.lower(name), "[^%a]", "")
			local known = false
			for _, entry in STATUS_WORDS do
				if string.find(plain, entry.word, 1, true) then
					status[entry.id] = true
					known = true
					break
				end
			end
			if not known then
				table.insert(unknown, name)
			end
		end
	end
	table.sort(unknown)
	return status, unknown
end

local function readEnergy(facts: Facts, override: string?): (string, string, boolean)
	-- The one signal the game gives for "no cursed energy"
	if facts.energyAttr == "none" then
		return "none", "game", override == "yes"
	end
	if override == "no" then
		return "none", "you", false
	end
	if facts.energyNow or facts.energyMax then
		local low = facts.reservesCap ~= nil and facts.reservesCap <= LOW_CAP
		return if low then "low" else "full", "game", false
	end
	if override == "yes" then
		return "full", "you", false
	end
	return "unknown", "game", false
end

local function readName(value: any): string
	if value == nil then
		return "unknown"
	end
	local text = tostring(value)
	return if text == "" or string.lower(text) == "none" then "none" else text
end

local function buildMove(raw: RawMove, status: { [string]: boolean }): Move
	local rule = MoveRules.ruleFor(raw.name, raw.zoneNeed)
	local ready, why = raw.ready ~= false, raw.why
	if raw.onLitBar == false then
		ready, why = false, "otherBar"
	elseif rule.armNeeded and status.brokenArm then
		ready, why = false, "brokenArm"
	elseif status.confiscated or status.burntOut or (status.sealed and not rule.art) then
		ready, why = false, "locked"
	end
	return {
		name = raw.name,
		bar = raw.bar or 1,
		slot = raw.slot,
		kind = rule.kind,
		press = rule.press or (if raw.holdKey then "hold" else "tap"),
		art = rule.art == true,
		cost = raw.cost,
		ready = ready,
		why = if ready then nil else why,
		rule = rule,
		tool = raw.tool,
	}
end

function Profile.build(facts: Facts, overrides: Overrides?, learned: Learned?): Profile
	local over: Overrides = overrides or {}
	local energy, energyFrom, contradicted = readEnergy(facts, over.energy)
	local status, unknownStatuses = Profile.readStatuses(facts.statuses)
	local nodes = facts.nodes or {}

	local moves: { Move } = {}
	local ownsInfinity = nodes["Infinity"] == true
	for _, raw in facts.moves or {} do
		table.insert(moves, buildMove(raw, status))
		ownsInfinity = ownsInfinity or raw.name == "Infinity"
	end
	table.sort(moves, function(a: Move, b: Move)
		if a.bar ~= b.bar then
			return a.bar < b.bar
		end
		local slotA, slotB = a.slot or 99, b.slot or 99
		return if slotA ~= slotB then slotA < slotB else a.name < b.name
	end)

	local guard = "normal"
	if learned and learned.guardRefused then
		guard = "refused"
	elseif ownsInfinity and (facts.level or 0) >= INFINITY_LEVEL and energy ~= "none" then
		guard = "infinity"
	end

	local weapon = if facts.weapon == nil or facts.weapon == "" then "Fist" else tostring(facts.weapon)
	return {
		ready = facts.alive ~= false,
		energy = energy,
		energyFrom = energyFrom,
		energyNow = facts.energyNow,
		energyMax = facts.energyMax,
		technique = readName(facts.technique),
		weapon = weapon,
		weaponKind = if weapon == "Fist" then "fist" elseif MoveRules.RANGED[weapon] then "ranged" else "melee",
		moves = moves,
		guard = guard,
		fight = over.fight or "auto",
		fragile = facts.defenseCap ~= nil and facts.defenseCap <= LOW_CAP,
		lastLife = facts.perma ~= true and facts.lives ~= nil and facts.lives <= 1,
		level = facts.level,
		grade = facts.grade,
		nodes = nodes,
		items = facts.items,
		bleeding = facts.bleeding == true,
		status = status,
		unknownStatuses = unknownStatuses,
		canAttack = not status.brokenArm,
		canGuard = guard ~= "refused" and not status.brokenArm,
		contradicted = contradicted,
	}
end

local function howItFights(profile: Profile, attackMoves: number): string
	if not profile.canAttack then
		return "Broken arm. Staying away until it heals."
	elseif profile.energy == "unknown" then
		return "Fighting without charging."
	elseif profile.energy == "none" then
		return "Fighting up close, never charging."
	elseif profile.guard == "infinity" then
		return "Moves first."
	elseif profile.guard == "refused" then
		return "Dodging, no guard."
	elseif profile.weaponKind == "ranged" then
		return "Fighting up close until its range is known."
	end
	return if attackMoves > 0 then "Guard and dodge." else "Fighting up close."
end

-- The one line the player sees, and the notes under it (only what is true now)
function Profile.describe(profile: Profile): (string, { string })
	if not profile.ready then
		return "Reading your character", {}
	end
	local attackMoves, otherBar = 0, 0
	for _, move in profile.moves do
		if MoveRules.ATTACK_KINDS[move.kind] then
			if move.why == "otherBar" then
				otherBar += 1
			else
				attackMoves += 1
			end
		end
	end

	local parts = { if profile.weapon == "Fist" then "Fists" else profile.weapon }
	if profile.energy == "none" then
		table.insert(parts, "no cursed energy")
	elseif profile.technique ~= "none" and profile.technique ~= "unknown" then
		table.insert(parts, profile.technique)
	end
	if attackMoves > 0 then
		table.insert(parts, if attackMoves == 1 then "1 move" else `{attackMoves} moves`)
	end
	if profile.guard == "infinity" then
		table.insert(parts, "Infinity guard")
	end
	local line = table.concat(parts, ", ") .. ". " .. howItFights(profile, attackMoves)
	if profile.energy == "unknown" then
		line = "Can't read your cursed energy. " .. line
	end

	local notes: { string } = {}
	if profile.contradicted then
		table.insert(notes, "The game says you have no cursed energy")
	end
	if otherBar > 0 then
		table.insert(
			notes,
			if otherBar == 1 then "1 move is on another bar. Press T to use it" else `{otherBar} moves are on another bar. Press T to use them`
		)
	end
	if profile.guard == "refused" then
		table.insert(notes, "Guard has no effect here. Dodging instead")
	end
	if profile.status.confiscated or profile.status.burntOut or profile.status.sealed then
		table.insert(notes, "Your technique is locked. Fighting without it")
	end
	return line, notes
end

return Profile
