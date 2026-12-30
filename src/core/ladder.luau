--!strict
-- The one table of what can be owned and who outranks whom (standards ARB-6). Lower
-- rung number wins. No other module writes a rung number or compares its own list.

export type Rung = { id: number, name: string }

local Ladder = {}

-- Rung 0 cannot be claimed: it is the gate checked before every grant.
Ladder.GATE = 0
Ladder.SURVIVAL = 1
Ladder.DEFENSE = 2
Ladder.MANUAL = 3
Ladder.MINIGAME = 4
Ladder.RETREAT = 5
Ladder.COMMITMENT = 6
Ladder.ERRAND = 7
Ladder.ACTIVITY = 8
Ladder.IDLE = 9

-- Highest priority first.
Ladder.RUNGS = table.freeze({
	{ id = Ladder.GATE, name = "Gate" },
	{ id = Ladder.SURVIVAL, name = "Survival" },
	{ id = Ladder.DEFENSE, name = "Defense" },
	{ id = Ladder.MANUAL, name = "Manual" },
	{ id = Ladder.MINIGAME, name = "Minigame" },
	{ id = Ladder.RETREAT, name = "Retreat" },
	{ id = Ladder.COMMITMENT, name = "Commitment" },
	{ id = Ladder.ERRAND, name = "Errand" },
	{ id = Ladder.ACTIVITY, name = "Activity" },
	{ id = Ladder.IDLE, name = "Idle" },
} :: { Rung })

-- What each resource means and its only writer: standards 3.1.
Ladder.RESOURCES = table.freeze({
	"move",
	"face",
	"attack",
	"block",
	"skill",
	"interact",
	"server",
	"collide",
	"camera",
})

function Ladder.isResource(name: string): boolean
	return table.find(Ladder.RESOURCES, name) ~= nil
end

function Ladder.nameOf(rung: number): string?
	for _, entry in Ladder.RUNGS do
		if entry.id == rung then
			return entry.name
		end
	end
	return nil
end

function Ladder.isClaimable(rung: number): boolean
	return rung ~= Ladder.GATE and Ladder.nameOf(rung) ~= nil
end

function Ladder.outranks(rung: number, other: number): boolean
	return rung < other
end

return Ladder
