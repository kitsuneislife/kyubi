--!strict
-- Who may be attacked, and who first. The one hostility rule of the script (CMB-2): it never says yes
-- to a player, nor to a summon that belongs to a player or whose owner can't be found.
local Targets = {}

export type Entity = {
	attr: (name: string) -> any, -- reads one attribute, so a rejection costs few reads
	hasTag: (name: string) -> boolean,
	isPlayer: boolean,
	owner: string?, -- resolveOwner
	friendly: boolean?, -- the mission marked it as an ally
	userId: number, -- of the local player
}

local SHOP_TAGS = { "WeaponShop_Keeper", "FoodShop_Keeper", "Tailor_Keeper", "BM_Vendor" }
local FRIENDLY_FACTIONS = { Ally = true, Civilian = true, Friendly = true } :: { [string]: boolean }
local TRUE_MEANS_FRIENDLY = { "Civilian", "Witness", "Ally", "Escort", "EscortAlly", "Friendly", "Disguised" }
local SET_MEANS_FRIENDLY = { "EscortOf", "MissionEscort", "EscortKind", "Assessor", "StoryPerson" }

-- ownerValue: the owner attribute of a summon. players: the ids and names of everyone here.
-- isNpc: tells whether an enemy in the world answers to that id or name.
-- Returns nil (not a summon), "mine", "player", "npc" or "unknown".
function Targets.resolveOwner(ownerValue: any, me: { [any]: boolean }, players: { [any]: boolean }, isNpc: (any) -> boolean): string?
	if ownerValue == nil or ownerValue == "" or ownerValue == false then
		return nil
	end
	-- Ids come as numbers or as text
	local other: any = if type(ownerValue) == "number" then tostring(ownerValue) else tonumber(ownerValue)
	if me[ownerValue] or (other ~= nil and me[other]) then
		return "mine"
	elseif players[ownerValue] or (other ~= nil and players[other]) then
		return "player"
	elseif isNpc(ownerValue) then
		return "npc"
	end
	return "unknown"
end

function Targets.isBoss(entity: Entity): boolean
	local attr = entity.attr
	return entity.hasTag("Boss")
		or attr("Boss") ~= nil
		or attr("BossId") ~= nil
		or attr("MissionBoss") == true
		or attr("ChallengeBoss") ~= nil
		or attr("Mammoth") ~= nil
		or ((tonumber(attr("KaisenGrade")) or 0) >= 6 and (tonumber(attr("KaisenAggro")) or 0) > 0)
end

local function isFriendly(entity: Entity, faction: string): boolean
	if FRIENDLY_FACTIONS[faction] or entity.friendly then
		return true
	end
	for _, name in TRUE_MEANS_FRIENDLY do
		if entity.attr(name) == true then
			return true
		end
	end
	for _, name in SET_MEANS_FRIENDLY do
		if entity.attr(name) ~= nil then
			return true
		end
	end
	for _, tag in SHOP_TAGS do
		if entity.hasTag(tag) then
			return true
		end
	end
	return false
end

-- Townsfolk and instructors that fight only once provoked
local function isPeaceful(entity: Entity, faction: string): boolean
	local attr = entity.attr
	local calm = (tonumber(attr("KaisenAggro")) or 0) == 0
	if attr("KaisenFolk") == true and calm then
		return true
	end
	if (faction == "Kaisen" or attr("Kaisen") ~= nil) and (calm or tostring(attr("KaisenState") or "") == "escort") then
		return true
	end
	return attr("NoReward") == true
		and faction ~= "Curse"
		and faction ~= "CurseUser"
		and attr("Curse") ~= true
		and attr("CurseUser") ~= true
end

-- mode: true (bosses only), "none" (no challenge bosses), or false (anything hostile)
-- Returns whether it may be attacked, whether it is a boss, and why not.
function Targets.isHostile(entity: Entity, mode: any): (boolean, boolean, string?)
	local attr = entity.attr
	if entity.isPlayer then
		return false, false, "player"
	end
	local questOf = attr("StoryQuestFoe")
	if questOf ~= nil and questOf ~= entity.userId then
		return false, false, "someone else's quest"
	end
	if attr("SpawnProtected") == true or attr("Died") == true or attr("Dead") == true then
		return false, false, "protected or dead"
	end
	-- A raid enemy may carry the raid's own id as owner
	local ownerIsFine = entity.owner == nil or entity.owner == "npc" or (entity.owner == "unknown" and attr("RaidFoe") ~= nil)
	if not ownerIsFine then
		return false, false, "a player's summon"
	end
	local faction = tostring(attr("Faction") or "")
	if isFriendly(entity, faction) then
		return false, false, "friendly"
	end
	local boss = Targets.isBoss(entity)
	if (mode == "none" and attr("ChallengeBoss") ~= nil) or (mode == true and not boss) then
		return false, boss, "other kind"
	end
	-- Raid enemies carry NoReward and are always hostile
	if not boss and attr("RaidFoe") == nil and isPeaceful(entity, faction) then
		return false, false, "peaceful"
	end
	return true, boss, nil
end

export type Candidate = {
	id: any,
	distance: number,
	isBoss: boolean?,
	hurtUs: boolean?, -- hit us in the last 8 s, or an attack of theirs is about to
	downed: boolean?,
	near: number?, -- other hostiles within 10 studs of it
	unreachable: boolean?,
}

local BOSS_FACTOR = 0.65 -- as before the split
local HURT_US_FACTOR, DOWNED_FACTOR, GROUP_FACTOR = 0.75, 0.8, 0.85
local DOWNED_REACH = 20
local UNREACHABLE_PENALTY = 40
Targets.KEEP_WITHIN = 45 -- studs: how far the current target may go before another is considered
local SWITCH_FACTOR = 0.75 -- another must be 25% better (ARB-12)

-- Lower is better. wantsGroups: an area move is ready.
function Targets.score(candidate: Candidate, wantsGroups: boolean?): number
	local score = candidate.distance
	if candidate.isBoss then
		score *= BOSS_FACTOR
	end
	if candidate.hurtUs then
		score *= HURT_US_FACTOR
	end
	if candidate.downed and candidate.distance <= DOWNED_REACH then
		score *= DOWNED_FACTOR
	end
	if wantsGroups then
		score *= GROUP_FACTOR ^ math.min(candidate.near or 0, 2)
	end
	return score + (if candidate.unreachable then UNREACHABLE_PENALTY else 0)
end

export type PickOptions = { radius: number, wantsGroups: boolean?, current: any?, onlyHurtUs: boolean? }

-- The best candidate. The current target is kept within 45 studs, and beyond that until another is
-- 25% better. onlyHurtUs is self-defense: being the closest player proves nothing (G18). It still
-- finishes the current one, which may not have landed a hit for a while.
function Targets.pick(candidates: { Candidate }, options: PickOptions): Candidate?
	local best: Candidate?, bestScore = nil, math.huge
	local current: Candidate?, currentScore = nil, math.huge
	for _, candidate in candidates do
		local isCurrent = options.current ~= nil and candidate.id == options.current
		if candidate.distance <= options.radius and (not options.onlyHurtUs or candidate.hurtUs or isCurrent) then
			local score = Targets.score(candidate, options.wantsGroups)
			if isCurrent then
				current, currentScore = candidate, score
			end
			if score < bestScore then
				best, bestScore = candidate, score
			end
		end
	end
	if current and ((current.distance <= Targets.KEEP_WITHIN and not current.unreachable) or bestScore > currentScore * SWITCH_FACTOR) then
		return current
	end
	return best
end

return Targets
