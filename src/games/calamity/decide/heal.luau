--!strict
-- When to retreat or rest, and what to heal with. Food is not here: it can't heal in a fight.
local Profile = require("./profile")
type Profile = Profile.Profile

local Heal = {}

local CAREFUL_RETREAT = 45 -- fragile, or on the last life
local RETURN_GAP = 20
local REST_DONE = 85
local QUIET_SEC = 2
local MAX_BLIND_TRIES = 2

export type Limits = { retreat: number, rest: number, back: number, restDone: number }

-- settings in percent of health, as the user set them
function Heal.limits(profile: Profile, settings: { retreat: number?, rest: number?, back: number? }): Limits
	local retreat = settings.retreat or 35
	if profile.fragile or profile.lastLife then
		retreat = math.max(retreat, CAREFUL_RETREAT)
	end
	return {
		retreat = retreat,
		rest = math.max(settings.rest or 45, retreat),
		back = math.min(math.max(settings.back or 70, retreat + RETURN_GAP), 100),
		restDone = REST_DONE,
	}
end

-- Smallest first, in percent of maximum health (notes: items). Only the bandage has a known way to
-- be used; the others wait for capture C9.
local ITEMS = {
	{ name = "Bandage", heals = 12, usable = true },
	{ name = "Salve", heals = 30, usable = false },
	{ name = "First Aid Kit", heals = 40, usable = false },
}

export type Context = {
	missing: number, -- percent of maximum health
	quietFor: number, -- seconds since the last hit
	canUseBathhouse: boolean?, -- out of combat and out of a job
	blindTries: number?, -- bandages tried with no readable count and no health gained
}
export type Choice = { kind: string, name: string?, move: Profile.Move? }

local function ownedHealMove(profile: Profile, name: string): Profile.Move?
	if profile.energy == "none" or profile.energy == "unknown" then
		return nil
	end
	for _, move in profile.moves do
		if move.name == name and move.ready then
			local payable = move.cost == nil or profile.energyNow == nil or profile.energyNow >= move.cost
			return if payable then move else nil
		end
	end
	return nil
end

local function pickItem(profile: Profile, context: Context): Choice?
	local items = profile.items
	if items == nil then
		-- Counts can't be read: try, and stop once it clearly does nothing
		return if (context.blindTries or 0) < MAX_BLIND_TRIES then { kind = "item", name = "Bandage" } else nil
	end
	local best: string? = nil
	for _, item in ITEMS do
		if item.usable and (items[item.name] or 0) > 0 then
			best = item.name
			if item.heals >= context.missing then
				break
			end
		end
	end
	return if best then { kind = "item", name = best } else nil
end

-- One heal at a time. "wait" means nothing to use.
function Heal.pickHeal(profile: Profile, context: Context): Choice
	if context.missing <= 0 then
		return { kind = "none" }
	end
	local quiet = context.quietFor >= QUIET_SEC
	local item = if quiet then pickItem(profile, context) else nil
	if profile.bleeding and item then
		return item
	end
	local mend = ownedHealMove(profile, "Burst Mend")
	if mend and context.missing >= (mend.rule.heals or 22) and 100 - context.missing < (mend.rule.belowHealth or 70) then
		return { kind = "move", name = mend.name, move = mend }
	end
	local reversed = ownedHealMove(profile, "Reversed Cursed Technique")
	if reversed and quiet and profile.energy ~= "low" then
		return { kind = "move", name = reversed.name, move = reversed }
	end
	if item then
		return item
	end
	if reversed and quiet then
		return { kind = "move", name = reversed.name, move = reversed }
	end
	return { kind = if context.canUseBathhouse then "bathhouse" else "wait" }
end

return Heal
