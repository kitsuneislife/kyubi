--!strict
-- Rules for entering a raid: only the chosen one, and a limit on asking. Pure, so they are tested
-- without the game.
local RaidStart = {}

local RAID_IDS: { [string]: string } = {
	["Disciplinary Pit (Endless)"] = "pit",
	["Cursed Warehouse"] = "vault",
	["Ton Room"] = "ton",
}
local TON_ROOM_LEVEL = 40 -- EC-063

-- Returns the raid's id, or nil and the reason to show
function RaidStart.chosen(arena: any, level: number): (string?, string?)
	local id = RAID_IDS[tostring(arena)]
	if not id then
		return nil, "No raid chosen"
	elseif id == "ton" and level < TON_ROOM_LEVEL then
		return nil, "Ton Room needs level 40"
	end
	return id, nil
end

-- zoneName is the entrance's own raid attribute, or its instance name
function RaidStart.isEntranceOf(zoneName: any, id: string): boolean
	return string.find(string.lower(tostring(zoneName or "")), id, 1, true) ~= nil
end

return RaidStart
