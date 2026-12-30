--!strict
-- The states of a trip and the only rules for leaving them. Every state has a timeout,
-- except the ones that wait for the caller or for the game to give the character back.

export type State =
	"Resolve"
	| "Stream"
	| "Leg"
	| "Door"
	| "Fade"
	| "WaitTarget"
	| "Settle"
	| "Arrived"
	| "Recover"
	| "Held"
	| "Paused"
	| "Failed"

export type Reason =
	"moving"
	| "door"
	| "loading"
	| "target_absent"
	| "held"
	| "paused"
	| "settling"
	| "arrived"
	| "no_position"
	| "not_loaded"
	| "stuck"
	| "sent_back"
	| "target_lost"
	| "veil"
	| "safe_zone"
	| "cancelled"

export type Snapshot = {
	elapsed: number, -- seconds in this state
	leased: boolean, -- the caller still owns the character's position
	held: boolean, -- the game or the user's typing holds the character
	failure: Reason?, -- found outside the state rules; ends the trip
	hasPosition: boolean,
	present: boolean, -- the target itself was seen, not only its stored position
	loaded: boolean, -- ground or target exists at the goal
	atGoal: boolean, -- wider while settled or arrived (hysteresis)
	atDoor: boolean,
	doorOpen: boolean,
	blocked: boolean, -- a veil is in the way and no door leads past it
	moved: boolean, -- a teleport, ours or the game's
	stuck: "retarget" | "around" | "failed" | nil,
	legTimeout: number,
	waitTimeout: number,
	doorTimeout: number,
	settle: number,
}

local RESOLVE_TIMEOUT = 3
local STREAM_TIMEOUT = 8
local FADE = 0.9 -- seconds the screen fades after a door (farm/missions.luau)

local TravelState = {}

-- States in which the service holds the character in the air and through walls.
local DRIVING: { [State]: boolean } =
	{ Resolve = true, Stream = true, Leg = true, Door = true, Fade = true, Recover = true }

function TravelState.isDriving(state: State): boolean
	return DRIVING[state] == true
end

type Rule = (s: Snapshot) -> (State, Reason)

local function destination(s: Snapshot): (State, Reason)
	if not s.loaded then
		return "Stream", "loading"
	elseif not s.present then
		return "WaitTarget", "target_absent"
	end
	return "Settle", "settling"
end

local RULES: { [State]: Rule } = {
	Resolve = function(s)
		if not s.hasPosition then
			if s.elapsed >= RESOLVE_TIMEOUT then
				return "Failed", "no_position"
			end
			return "Resolve", "loading"
		elseif s.atGoal then
			return destination(s)
		elseif s.blocked then
			return "WaitTarget", "veil"
		end
		return "Leg", "moving"
	end,
	Stream = function(s)
		if s.loaded or not s.atGoal then
			return "Resolve", "moving"
		elseif s.elapsed >= STREAM_TIMEOUT then
			return "Failed", "not_loaded"
		end
		return "Stream", "loading"
	end,
	Leg = function(s)
		if s.moved then
			return "Fade", "loading"
		elseif s.stuck or s.elapsed >= s.legTimeout then
			return "Recover", "stuck"
		elseif s.atGoal then
			return destination(s)
		elseif s.atDoor then
			return "Door", "door"
		elseif s.blocked then
			return "WaitTarget", "veil"
		end
		return "Leg", "moving"
	end,
	Door = function(s)
		if s.doorOpen or s.moved then
			return "Fade", "loading"
		elseif s.elapsed >= s.doorTimeout then
			return "Recover", "door"
		end
		return "Door", "door"
	end,
	Fade = function(s)
		if s.elapsed >= FADE then
			return "Resolve", "moving"
		end
		return "Fade", "loading"
	end,
	WaitTarget = function(s)
		if s.blocked then
			if s.elapsed >= s.waitTimeout then
				return "Failed", "veil"
			end
			return "WaitTarget", "veil"
		elseif s.present or not s.atGoal then
			return "Resolve", "moving"
		elseif s.elapsed >= s.waitTimeout then
			return "Failed", "target_absent"
		end
		return "WaitTarget", "target_absent"
	end,
	Settle = function(s)
		if not s.atGoal then
			return "Resolve", "moving"
		elseif s.elapsed >= s.settle then
			return "Arrived", "arrived"
		end
		return "Settle", "settling"
	end,
	Arrived = function(s)
		if not s.atGoal then
			return "Resolve", "moving"
		end
		return "Arrived", "arrived"
	end,
	Recover = function()
		return "Resolve", "moving"
	end,
	Held = function()
		return "Resolve", "moving"
	end,
	Paused = function()
		return "Resolve", "moving"
	end,
	Failed = function()
		return "Failed", "cancelled"
	end,
}

-- A failed trip keeps its first reason: pass it back in as `failure`.
function TravelState.next(state: State, s: Snapshot): (State, Reason)
	if state == "Failed" or s.failure then
		return "Failed", s.failure or "cancelled"
	elseif not s.leased then
		return "Paused", "paused"
	elseif s.held then
		return "Held", "held"
	elseif s.stuck == "failed" then
		return "Failed", "stuck"
	end
	return RULES[state](s)
end

return TravelState
