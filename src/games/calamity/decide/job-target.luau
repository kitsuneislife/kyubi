--!strict
-- What to do next inside a job: which pin, which foe, how to walk an ally out, and what to
-- try when there is nothing to do. Pure: positions are read only through X, Y and Z.
-- The priorities and distances come from 3.4 (v1301) unless marked (design).

local PRIORITY = table.freeze({
	help = 1,
	exit = 2,
	presence = 3,
	body = 4,
	item = 4,
	ally = 4,
	clue = 5,
	search = 5,
	talk = 6,
	onward = 7,
	boss = 8,
	seen = 8,
	vengeful = 9,
	curse = 9,
} :: { [string]: number })
local UNKNOWN_PRIORITY = 10
local LAST_PRIORITY = 99
local SAME_SPOT = 4.5 -- studs: two pins of one kind this close are one
local STEP_SECONDS = 45 -- without progress, per ladder step (design)
local STEPS = table.freeze({ "look", "sweep", "door", "exit", "stuck" })

local GAP_WAIT, GAP_OK, GAP_FETCH = 42, 22, 90 -- studs to the ally
local WAIT_SECONDS = 8
local EXIT_REACH = 9.5
local GUARD_RADIUS, GUARD_RADIUS_DOWN, SELF_RADIUS = 32, 26, 24
local STILL_SECONDS = 20 -- (design)
local MAX_NUDGES = 3 -- (design)

export type Point = { X: number, Y: number, Z: number }

export type Pin = {
	key: string, -- stays the same while the pin does
	kind: string,
	name: string,
	at: Point,
	distance: number,
	run: any, -- the pin's For: whose job it is; nil means anyone's
	since: number?, -- server time it appeared
	lasts: number?, -- seconds it stays
	tracked: boolean?, -- the game's arrow points at it
	sense: boolean?, -- hidden until cursed sense is used
}

export type Facts = {
	run: number, -- our own run id
	serverNow: number,
	now: number,
	carrying: boolean,
	current: string?, -- key of the target being worked on
	aside: { [string]: number }, -- key to the time it may be tried again
}

export type Verb = "fight" | "boss" | "sense" | "talk" | "deliver" | "exit" | "interact"

export type Foe = {
	key: string,
	distance: number,
	health: number, -- 0 to 1
	disguised: boolean,
	run: any,
	inZone: boolean, -- inside our job's own zone
	current: boolean?, -- being fought and still close
}

export type EscortFacts = {
	found: boolean, -- an ally proven to be ours
	alive: boolean,
	down: boolean, -- its EscortUp prompt is open
	gap: number, -- studs from us to it
	foeNearAlly: number?, -- studs from the ally to its nearest foe
	foeNearSelf: number?,
	waited: number, -- seconds standing still for it
	still: number, -- seconds since it last moved
	nudges: number,
	exitDistance: number?,
}

export type EscortAction =
	"find"
	| "dead"
	| "guard"
	| "lift"
	| "fetch"
	| "wait"
	| "nudge"
	| "stuck"
	| "exit"
	| "lead"

local JobTarget = {}
JobTarget.STEP_SECONDS = STEP_SECONDS

-- Pins and prompts carry the run they belong to; no mark means they are for anyone.
function JobTarget.ownsRun(mark: any, run: number): boolean
	return mark == nil or mark == "" or mark == run
end

local function separation(a: Point, b: Point): number
	return math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2)
end

local function usable(pin: Pin, facts: Facts): boolean
	if not JobTarget.ownsRun(pin.run, facts.run) then
		return false
	elseif pin.since and pin.lasts and facts.serverNow - pin.since > pin.lasts then
		return false
	end
	local untilTime = facts.aside[pin.key]
	return untilTime == nil or facts.now >= untilTime
end

-- The pin to work on, or nil and why. The current one is kept until something matters more.
function JobTarget.choose(pins: { Pin }, facts: Facts): (Pin?, string?)
	local open: { Pin } = {}
	local bodyOnGround = false
	for _, pin in pins do
		if usable(pin, facts) then
			local double = false
			for _, other in open do
				if other.kind == pin.kind and separation(other.at, pin.at) < SAME_SPOT then
					double = true
					break
				end
			end
			if not double then
				table.insert(open, pin)
				bodyOnGround = bodyOnGround or (pin.kind == "body" and not facts.carrying)
			end
		end
	end

	local function rank(pin: Pin): number
		if pin.kind == "exit" then
			-- a carried thing goes to the van first; a body on the ground comes before it
			if facts.carrying then
				return 0
			elseif bodyOnGround then
				return LAST_PRIORITY
			end
		end
		return PRIORITY[pin.kind] or UNKNOWN_PRIORITY
	end

	local best: Pin? = nil
	for _, pin in open do
		if best == nil then
			best = pin
			continue
		end
		local a, b = rank(pin), rank(best)
		local better: boolean
		if a ~= b then
			better = a < b
		elseif (pin.key == facts.current) ~= (best.key == facts.current) then
			better = pin.key == facts.current
		elseif (pin.tracked == true) ~= (best.tracked == true) then
			better = pin.tracked == true
		else
			better = pin.distance < best.distance
		end
		if better then
			best = pin
		end
	end
	if best then
		return best, nil
	end
	return nil, if #pins > 0 then "every objective is set aside or not ours" else "no objective is marked"
end

function JobTarget.verb(pin: Pin, carrying: boolean): Verb
	local kind = pin.kind
	if kind == "exit" then
		return if carrying then "deliver" else "exit"
	elseif kind == "presence" or pin.sense then
		return "sense"
	elseif kind == "boss" then
		return "boss"
	elseif kind == "curse" or kind == "vengeful" or kind == "seen" then
		return "fight"
	elseif kind == "talk" then
		return "talk"
	end
	return "interact"
end

-- The job's foes, best first: the one being fought, then the wounded, then the nearest. A disguised curse must be proven ours,
-- because another player's job may have one in the same street.
function JobTarget.foes(foes: { Foe }, run: number, aside: { [string]: number }, now: number): { Foe }
	local list: { Foe } = {}
	for _, foe in foes do
		local untilTime = aside[foe.key]
		local ours = if foe.run ~= nil then foe.run == run else (foe.inZone or not foe.disguised)
		if ours and (untilTime == nil or now >= untilTime) then
			table.insert(list, foe)
		end
	end
	table.sort(list, function(a: Foe, b: Foe)
		if (a.current == true) ~= (b.current == true) then
			return a.current == true
		end
		local hurtA, hurtB = a.health < 1, b.health < 1
		if hurtA ~= hurtB then
			return hurtA
		end
		return a.distance < b.distance
	end)
	return list
end

-- What to try after `idle` seconds without progress. The last step only waits and says so:
-- no way to abandon a job is known.
function JobTarget.ladder(idle: number): string
	return STEPS[math.clamp(math.floor(idle / STEP_SECONDS) + 1, 1, #STEPS)]
end

-- The gap is judged before the exit: 3.4 did it after, and left lost allies behind.
function JobTarget.escort(facts: EscortFacts): EscortAction
	if not facts.found then
		return "find"
	elseif not facts.alive then
		return "dead"
	end
	local guard = if facts.down then GUARD_RADIUS_DOWN else GUARD_RADIUS
	if facts.foeNearAlly and facts.foeNearAlly <= guard then
		return "guard"
	elseif facts.down then
		return "lift"
	elseif facts.foeNearSelf and facts.foeNearSelf <= SELF_RADIUS then
		return "guard"
	elseif facts.gap > GAP_FETCH then
		return "fetch"
	elseif facts.still >= STILL_SECONDS and facts.gap > GAP_OK then
		return if facts.nudges < MAX_NUDGES then "nudge" else "stuck"
	elseif facts.gap > GAP_WAIT or (facts.waited > 0 and facts.gap > GAP_OK) then
		return if facts.waited >= WAIT_SECONDS then "fetch" else "wait"
	elseif facts.exitDistance and facts.exitDistance <= EXIT_REACH then
		return if facts.gap <= GAP_OK then "exit" else "wait"
	end
	return "lead"
end

return JobTarget
