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

return RaidList
