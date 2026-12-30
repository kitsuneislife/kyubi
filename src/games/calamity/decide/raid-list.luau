--!strict
-- The raids the script can enter; the ids are the keys of FarmRaidArena. Wave counts are not
-- here: sources disagree, and the game says the number in RaidLive.Of. Finger Bearer and Star
-- Religious Group are missing because their ids were not captured yet.

export type Raid = {
	name: string, -- the choice shown to the player
	id: string, -- InRaid and RaidZone value
	level: number?, -- the game's minimum, where known
	guards: string?, -- lost when this is lost: defend it
}

local list: { Raid } = {
	{ name = "Disciplinary Pit", id = "pit" },
	{ name = "Cursed Warehouse", id = "vault", guards = "the cursed objects" },
	{ name = "Ton Room", id = "ton", level = 40 },
}

local RaidList = { list = list }

function RaidList.byId(id: string): Raid?
	for _, raid in list do
		if raid.id == id then
			return raid
		end
	end
	return nil
end

-- "PitRaid_2" as { pit = true, raid = true }
local function words(name: string): { [string]: boolean }
	local set = {}
	for word in string.gmatch((string.gsub(name, "(%l)(%u)", "%1 %2")), "%a+") do
		set[string.lower(word)] = true
	end
	return set
end

-- Which of the entrances here is the raid `id`. The ids of the entrances are not confirmed in game,
-- so `loose` also takes the only one that has the id as a whole word ("ton" is not in "Stone Gate").
-- Nil when there is none, or more than one could be it.
function RaidList.entrance(id: string, names: { string }, loose: boolean?): string?
	for _, name in names do
		if string.lower(name) == id then
			return name
		end
	end
	local found: string? = nil
	for _, name in if loose then names else {} do
		local has = words(name)
		local other = false
		for _, raid in list do
			other = other or (raid.id ~= id and has[raid.id] == true)
		end
		if has[id] and not other and name ~= found then
			if found then
				return nil
			end
			found = name
		end
	end
	return found
end

return RaidList
