--!strict
-- Fixed spots of the main map. The live source is tried first, the stored position second,
-- and a place with neither is shown as unavailable. Dynamic targets (bosses, jobs, quests,
-- shop pins, shrines) are found by the code that uses them and are not listed here.

export type Position = { X: number, Y: number, Z: number }

export type Finder =
	{ kind: "tag", tag: string } -- first tagged instance
	| { kind: "path", path: { string } } -- under Workspace
	| { kind: "person", person: string } -- story person id
	| { kind: "raid", raid: string } -- RaidZone tag with this raid id

export type Place = {
	id: string,
	label: string,
	group: "travel" | "errand" | "raid",
	finders: { Finder }, -- tried in order
	fallback: Position?,
	fallbackSource: string?, -- where the stored position comes from
	reach: number, -- studs
	suspect: boolean?, -- stored before the 2026-12-28 patch rebuilt that area
}

local function at(x: number, y: number, z: number): Position
	return { X = x, Y = y, Z = z }
end

local PORTED = "ported script, checked 2026-12-22"
local SEEN = "seen live on v1328"

local Places = {}

Places.LIST = {
	{
		id = "broker",
		label = "Kagemura",
		group = "errand",
		finders = { { kind = "tag", tag = "BM_Vendor" }, { kind = "person", person = "kagemura" } },
		fallback = at(415, 16.5, -2495.5), -- in front of his table
		fallbackSource = SEEN,
		reach = 5,
		suspect = true,
	},
	{
		id = "noticeboard-kagenuma",
		label = "the noticeboard",
		group = "errand",
		finders = {},
		fallback = at(134.5, 0.2, 1177.5),
		fallbackSource = SEEN,
		reach = 8,
	},
	{
		id = "clan-seat-zenin",
		label = "the Zen'in seat",
		group = "errand",
		finders = {},
		fallback = at(942, 103, -665),
		fallbackSource = SEEN,
		reach = 6,
	},
	{
		id = "fight-club",
		label = "Oda",
		group = "travel",
		finders = { { kind = "path", path = { "Map", "Setup", "CarPark", "Crowd", "Oda", "Head" } } },
		fallback = at(786.8, 3.8, 1174.7),
		fallbackSource = PORTED,
		reach = 3.2,
	},
	{
		id = "tailor-kagenuma",
		label = "Tsumugi",
		group = "travel",
		finders = {
			{ kind = "path", path = { "Map", "Setup", "Tailor", "Markers", "EntranceSouth" } },
			{ kind = "tag", tag = "Tailor_Keeper" },
		},
		fallback = at(242.9, 0.25, 1204.7),
		fallbackSource = PORTED,
		reach = 3.2,
	},
	{
		id = "bathhouse-kagenuma",
		label = "Bathhouse (Kagenuma)",
		group = "travel",
		finders = {},
		fallback = at(84.2, 0.8, 798.4),
		fallbackSource = PORTED,
		reach = 3.2,
	},
	{
		id = "bathhouse-shimonuma",
		label = "Bathhouse (Shimonuma)",
		group = "travel",
		finders = {},
		fallback = at(796, 23.6, -1663.8),
		fallbackSource = PORTED,
		reach = 3.2,
	},
	-- The stored raid positions only make the area load; the lobby is the tagged zone.
	{
		id = "raid-pit",
		label = "the Pit lobby",
		group = "raid",
		finders = { { kind = "raid", raid = "pit" } },
		fallback = at(1170, 140, -646),
		fallbackSource = "farm/raids.luau, the Zen'in Estate",
		reach = 7,
	},
	{
		id = "raid-ton",
		label = "the Ton Room lobby",
		group = "raid",
		finders = { { kind = "raid", raid = "ton" } },
		fallback = at(1170, 140, -646),
		fallbackSource = "farm/raids.luau, the Zen'in Estate",
		reach = 7,
	},
	{
		id = "raid-vault",
		label = "the Vault lobby",
		group = "raid",
		finders = { { kind = "raid", raid = "vault" } },
		fallback = at(-1540, 30, 660),
		fallbackSource = "farm/raids.luau, Jujutsu High main hall",
		reach = 7,
	},
} :: { Place }

local byId: { [string]: Place } = {}
for _, place in Places.LIST do
	byId[place.id] = place
end

function Places.get(id: string): Place?
	return byId[id]
end

return Places
