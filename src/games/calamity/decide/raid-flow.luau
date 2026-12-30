--!strict
-- The states of auto raid: go to the chosen raid, start it, fight the waves, collect, rest,
-- vote, and count the result once. The chosen raid is never swapped for another one.
-- Which state we are in comes from InRaid, RaidLive and RaidDown, so joining half way works.

local RaidList = require("./raid-list")

local LOST_LIMIT = 2 -- in a row before stopping (design)
local VOTE_DELAY, VOTE_REPEAT = 0.35, 2.5 -- seconds (3.4)
local EXIT_SECONDS = 60 -- after the end, before asking the player to leave (design)
local GUARD_SELF, GUARD_POINT = 0.65, 0.35 -- 3.4's weights for the Warehouse
local BOSS_WEIGHT = 0.72

export type Record = { done: number, won: number, lost: number, lostInRow: number, last: string?, wave: number }

export type Facts = {
	chosen: string, -- FarmRaidArena: a raid id
	grade: string?, -- what will be asked for; nil when the chosen grade is not offered
	chosenGrade: string, -- its label
	level: number,
	inRaid: string?, -- raid id
	live: string, -- RaidLive.State: wave, rest, boss, won, lost
	wave: number,
	of: number?, -- waves in all, when the game says
	left: number?,
	down: boolean,
	mateDown: boolean,
	foes: number,
	loot: number,
	health: number, -- percent
	returnHealth: number,
	inJob: boolean,
	call: boolean,
	inCombat: boolean,
	prepared: boolean,
	atZone: boolean, -- standing in the chosen raid's ring
	wanted: number, -- raids to run; 0 has no limit
	record: Record,
}

export type Foe = {
	key: string,
	distance: number,
	pointDistance: number, -- to what is guarded, or the arena's middle
	health: number, -- 0 to 1
	onUs: boolean, -- it is attacking us or what we guard
	boss: boolean,
	current: boolean?, -- being fought and still close
}

local RaidFlow = {}
RaidFlow.EXIT_SECONDS = EXIT_SECONDS

function RaidFlow.newRecord(): Record
	return { done = 0, won = 0, lost = 0, lostInRow = 0, last = nil, wave = 0 }
end

-- Call on the change into won or lost, or when thrown out ("ended").
function RaidFlow.count(record: Record, outcome: string, wave: number)
	record.done += 1
	record.last = outcome
	record.wave = wave
	if outcome == "won" then
		record.won += 1
		record.lostInRow = 0
	elseif outcome == "lost" then
		record.lost += 1
		record.lostInRow += 1
	end
end

-- The state the game puts us in, or nil outside a raid.
function RaidFlow.position(state: string, facts: Facts): string?
	if not facts.inRaid then
		return nil
	elseif facts.live == "won" or facts.live == "lost" then
		return "Finished"
	elseif facts.down then
		return "Downed"
	elseif facts.foes > 0 then
		return "Fight"
	elseif facts.live == "rest" then
		-- one round of collecting per break: Rest never goes back to it
		return if facts.loot > 0 and state ~= "Rest" then "Collect" else "Rest"
	elseif state == "Fight" and (facts.left or 0) > 0 then
		return "Fight" -- they exist but are not loaded or not reachable yet
	end
	return "WaitStart"
end

-- Could auto raid work now, and if not, why.
function RaidFlow.ready(facts: Facts): (boolean, string?)
	local record = facts.record
	if facts.inRaid then
		return true, nil
	end
	local raid = RaidList.byId(facts.chosen)
	if not raid then
		return false, `There is no raid called {facts.chosen}`
	elseif raid.level and facts.level < raid.level then
		return false, `{raid.name} needs level {raid.level}. You are {facts.level}`
	elseif facts.wanted > 0 and record.done >= facts.wanted then
		return false, `Raids done: {record.done} of {facts.wanted}`
	elseif record.lostInRow >= LOST_LIMIT then
		return false, `Lost {raid.name} {record.lostInRow} times in a row. Try a lower grade or a party`
	elseif facts.grade == nil then
		return false, `{raid.name} does not offer {facts.chosenGrade}`
	elseif facts.inJob then
		return false, "Finishing the job first"
	elseif facts.call then
		return false, "A job is calling"
	end
	return true, nil
end

function RaidFlow.derive(state: string, facts: Facts): string?
	return RaidFlow.position(state, facts) or "Check"
end

function RaidFlow.next(state: string, facts: Facts, elapsed: number): (string?, string?)
	local position = RaidFlow.position(state, facts)
	if position then
		if state == "Finished" and position == "Finished" and elapsed >= EXIT_SECONDS then
			return "SetAside", "raid over. Leave from the game's menu"
		elseif position ~= state then
			return position, "the raid moved on"
		end
		return nil, nil
	end

	local ready, reason = RaidFlow.ready(facts)
	if not ready then
		return "Done", reason
	elseif state == "Check" then
		if not facts.inCombat and facts.prepared then
			return if facts.atZone then "Start" else "Travel", "ready"
		end
		return nil, nil
	elseif state == "Travel" then
		if facts.atZone then
			return "Start", "arrived"
		end
		return nil, nil
	elseif state == "Start" then
		return nil, nil -- until InRaid is set, or it times out
	end
	return "Check", "outside the raid"
end

-- One vote per wave, after collecting and healing, repeated until the game counts it.
function RaidFlow.shouldVote(facts: Facts, enabled: boolean, inRest: number, sinceVote: number): boolean
	return enabled
		and facts.live == "rest"
		and inRest >= VOTE_DELAY
		and sinceVote >= VOTE_REPEAT
		and facts.health >= facts.returnHealth
		and not facts.mateDown
end

-- Best foe first. In a raid that guards something, foes are judged by how close they are to
-- it; elsewhere the one on us comes first, then the wounded, then the nearest. The one being fought
-- is kept: foes in a crowd change places all the time.
function RaidFlow.order(foes: { Foe }, guards: boolean): { Foe }
	local function cost(foe: Foe): number
		local value = if guards
			then foe.distance * GUARD_SELF + foe.pointDistance * GUARD_POINT
			else foe.distance
		return if foe.boss then value * BOSS_WEIGHT else value
	end
	local list = table.clone(foes)
	table.sort(list, function(a: Foe, b: Foe)
		local currentA, currentB = a.current == true, b.current == true
		if not guards and currentA ~= currentB then
			return currentA
		elseif a.onUs ~= b.onUs then
			return a.onUs
		elseif currentA ~= currentB then
			return currentA
		end
		local hurtA, hurtB = a.health < 1, b.health < 1
		if not guards and hurtA ~= hurtB then
			return hurtA
		end
		return cost(a) < cost(b)
	end)
	return list
end

-- "Wave 6 of 15, 4 enemies left", with only what the game says.
function RaidFlow.waveText(facts: Facts): string
	local total = if facts.of and facts.of > 0 then ` of {facts.of}` else ""
	local left = facts.left or facts.foes
	local count = if left == 1 then "1 enemy left" else `{left} enemies left`
	return `Wave {facts.wave}{total}, {count}`
end

return RaidFlow
