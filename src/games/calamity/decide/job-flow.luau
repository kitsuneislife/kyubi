--!strict
-- The states of auto job, from the phone to the payout. The game says where we are: every
-- step derives the state from attributes and events, so a job found half done, a call that
-- rang while paused, or a job lost to a disconnect all land in the right state.

local AFTER_JOB = 1.8 -- seconds after a job before clocking in (3.4)
local CLOCK_IN_MAX = 28 -- seconds without an answer: the phone adapter sends four requests in that time

export type Record = {
	done: number, -- jobs finished this run, won or not
	won: number,
	lost: number,
	lostInRow: number,
	counted: number, -- serial of the last job counted
	last: string?, -- name of the last job lost
}

export type Facts = {
	inRaid: boolean,
	call: string?, -- MissionCall: "ringing", "talking" or nothing
	phone: string, -- "off", "waiting"
	note: string, -- the phone's own message
	route: string?, -- Promo.Route: "school" is the only value seen
	travel: ("out" | "back")?,
	complete: boolean,
	inJob: boolean,
	car: boolean,
	carAside: boolean?, -- there is no way to it: left alone for a while
	talking: boolean, -- a job talk is open
	verb: string?, -- from job-target, for the target in hand
	prepared: boolean, -- readiness said go
	sinceJob: number, -- seconds since the last job ended
	wanted: number, -- jobs to do; 0 has no limit
	maxLost: number, -- FarmJobMaxFails: lost in a row before stopping
	record: Record,
}

local IN_JOB = table.freeze({ Transit = true, Objective = true, Talk = true, Boss = true, Leave = true } :: { [string]: boolean })

local JobFlow = {}
JobFlow.IN_JOB = IN_JOB

function JobFlow.newRecord(): Record
	return { done = 0, won = 0, lost = 0, lostInRow = 0, counted = 0, last = nil }
end

-- Counts each job once, by its serial. "ended" is neither a win nor a loss: the game sent
-- us home and did not say how it went.
function JobFlow.count(record: Record, serial: number, outcome: string?, name: string?): boolean
	if outcome == nil or serial <= record.counted then
		return false
	end
	record.counted = serial
	record.done += 1
	if outcome == "won" then
		record.won += 1
		record.lostInRow = 0
	elseif outcome == "lost" then
		record.lost += 1
		record.lostInRow += 1
		record.last = name
	end
	return true
end

-- The state the game itself puts us in, or nil when nothing of a job is going on.
function JobFlow.position(facts: Facts): string?
	if facts.inRaid then
		return nil
	elseif facts.complete or facts.travel == "back" then
		return "Return"
	elseif facts.travel == "out" then
		return "Transit"
	elseif facts.inJob then
		if facts.talking then
			return "Talk"
		elseif facts.verb == "boss" then
			return "Boss"
		elseif facts.verb == "exit" or facts.verb == "deliver" then
			return "Leave"
		end
		return "Objective"
	elseif facts.car and not facts.carAside then
		return "Board"
	elseif facts.call == "ringing" or facts.call == "talking" then
		return "Answer"
	end
	return nil
end

function JobFlow.committed(facts: Facts): boolean
	return JobFlow.position(facts) ~= nil
end

local function plural(count: number, one: string): string
	return if count == 1 then `1 {one}` else `{count} {one}s`
end

-- Could auto job work now, and if not, why. A job already started is always played.
function JobFlow.ready(facts: Facts): (boolean, string?)
	local record = facts.record
	if JobFlow.committed(facts) then
		return true, nil
	elseif facts.inRaid then
		return false, "In a raid. Calls are ignored"
	elseif facts.carAside then
		return false, "The car for the job can't be reached"
	elseif facts.route and facts.route ~= "school" then
		-- Freelancers have no phone jobs, and a curse user's jobs come from Kagemura
		return false, `Phone jobs are automatic only for a school, and your route is {facts.route}`
	elseif facts.phone == "off" and string.find(string.lower(facts.note), "vouch", 1, true) then
		return false, "The phone is blocked: get a vouch first"
	elseif record.lostInRow >= facts.maxLost then
		local last = if record.last then `. Last: {record.last}` else ""
		return false, `Stopped: {plural(record.lostInRow, "job")} failed in a row{last}`
	elseif facts.wanted > 0 and record.done >= facts.wanted then
		return false, `Jobs done: {record.done} of {facts.wanted}`
	end
	return true, nil
end

function JobFlow.derive(state: string, facts: Facts): string?
	local position = JobFlow.position(facts)
	if position then
		return position
	end
	return if state == "WaitCall" and facts.phone == "waiting" then nil else "Check"
end

function JobFlow.next(state: string, facts: Facts, elapsed: number): (string?, string?)
	local position = JobFlow.position(facts)
	if position then
		return position, if position ~= state then "the game moved on" else nil
	end
	if IN_JOB[state] then
		return "Return", "the job ended"
	elseif state == "Answer" or state == "Board" then
		return "WaitCall", "the call is over"
	end

	local ready, reason = JobFlow.ready(facts)
	if not ready then
		return "Done", reason
	elseif state == "Return" then
		return "Check", "back home"
	elseif state == "Check" then
		if not facts.prepared then
			return nil, nil
		elseif facts.phone == "waiting" then
			return "WaitCall", "already clocked in"
		elseif facts.sinceJob >= AFTER_JOB then
			return "ClockIn", "ready"
		end
	elseif state == "ClockIn" then
		if facts.phone == "waiting" then
			return "WaitCall", "clocked in"
		elseif elapsed >= CLOCK_IN_MAX then
			return "Retry", if facts.note ~= "" then facts.note else "clocking in got no answer"
		end
	end
	return nil, nil
end

return JobFlow
