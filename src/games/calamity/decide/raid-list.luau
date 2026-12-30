--!strict
-- The raids the game has, as the script knows them. A raid without an id is listed so the
-- player reads why it is missing. Wave counts are not here: sources disagree, and the game
-- says the number in RaidLive.Of. Sources: docs knowledge/game/raids.md.

export type Raid = {
	name: string, -- the choice shown to the player
	id: string?, -- InRaid and RaidZone value; nil until captured in game
	level: number?, -- the game's minimum, where known
	guards: string?, -- lost when this is lost: defend it
}

local list: { Raid } = {
	{ name = "Disciplinary Pit (Endless)", id = "pit" },
	{ name = "Cursed Warehouse", id = "vault", guards = "the cursed objects" },
	{ name = "Ton Room", id = "ton", level = 40 },
	{ name = "Finger Bearer", level = 50 },
	{ name = "Star Religious Group", guards = "the Star Plasma Vessel" },
}

local RaidList = { list = list }

function RaidList.byName(name: string): Raid?
	for _, raid in list do
		if raid.name == name then
			return raid
		end
	end
	return nil
end

function RaidList.byId(id: string): Raid?
	for _, raid in list do
		if raid.id == id then
			return raid
		end
	end
	return nil
end

return RaidList
