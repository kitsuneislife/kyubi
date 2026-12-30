--!strict
-- What the server has said about our job, folded from MissionEvent and PickupEvent into one
-- record. Pure: the adapter feeds it events and what it can see, with the time.
--
-- Events get lost and arrive late, so `reconcile` compares the record with the attributes
-- and the game's own markers, and corrects it. Those rules come from 3.4 (v1301).

local ALREADY_HERE = 12 -- a late outbound drive this soon after arriving is ignored
local MARKERS_ON = 1.2 -- seconds of our markers showing that end the ride there
local RIDE_MAX = 2.2 -- seconds without the cover screen that end any ride
local COMPLETE_MIN, COMPLETE_MAX = 2.5, 18 -- how long the end screen may hold us
local GONE_AFTER = 4 -- seconds after arriving without any sign of a job
local DOOR_FADE, DOOR_EXTRA = 0.22, 0.65

export type Outcome = "won" | "lost" | "ended"

export type Talk = { ask: string?, choices: { any }, name: string, at: number }

export type Car = { id: any, plan: any, boardAt: number? }

export type Stream = {
	active: boolean,
	travel: ("out" | "back")?,
	travelAt: number,
	arrivedAt: number,
	completeAt: number?,
	serial: number, -- one per job; outcomes are counted by it
	outcome: Outcome?, -- of job `serial`
	jobId: any,
	place: string?,
	phase: string,
	stage: number,
	list: { any },
	pins: { any },
	route: { [string]: any }?,
	doorUntil: number,
	talk: Talk?,
	car: Car?,
	changes: number, -- goes up when the game moves the job on: this is progress
}

export type Signs = {
	cover: boolean, -- MissionCover
	hasRun: boolean, -- MissionWith
	markers: boolean, -- the game's markers are on and not quiet
	ownMarker: boolean, -- one of them is ours
	car: boolean, -- a car of ours is waiting
}

local JobStream = {}

function JobStream.new(): Stream
	return {
		active = false,
		travel = nil,
		travelAt = 0,
		arrivedAt = -math.huge,
		completeAt = nil,
		serial = 0,
		outcome = nil,
		jobId = nil,
		place = nil,
		phase = "",
		stage = 0,
		list = {},
		pins = {},
		route = nil,
		doorUntil = 0,
		talk = nil,
		car = nil,
		changes = 0,
	}
end

local function asList(value: any): { any }
	return if type(value) == "table" then value else {}
end

local function clear(s: Stream)
	s.active = false
	s.travel = nil
	s.completeAt = nil
	s.pins = {}
	s.list = {}
	s.route = nil
	s.talk = nil
end

-- The first outcome wins: Home after Complete is still a won job.
local function finish(s: Stream, outcome: Outcome)
	if s.serial > 0 and s.outcome == nil then
		s.outcome = outcome
	end
end

local function begin(s: Stream)
	s.serial += 1
	s.outcome = nil
	s.stage = 1
	s.phase = ""
end

local handlers: { [string]: (s: Stream, event: any, now: number, cover: boolean) -> () } = {}

local function drive(s: Stream, event: any, now: number, cover: boolean)
	local kind = event.Kind
	local back = kind == "Return" or (kind == "Drive" and event.Back == true)
	s.talk = nil
	s.route = nil
	if back then
		s.active = false
		s.travel = "back"
		s.travelAt = now
		s.pins = {}
		return
	end
	if not (s.active and not cover and now - s.arrivedAt < ALREADY_HERE) then
		s.travel = "out"
		s.travelAt = now
	end
	if kind == "Depart" then
		s.pins = {}
	end
end
handlers.Drive = drive
handlers.Depart = drive
handlers.Return = drive

function handlers.Arrive(s, event, now)
	begin(s)
	s.active = true
	s.travel = nil
	s.completeAt = nil
	s.arrivedAt = now
	s.jobId = event.Id or s.jobId
	s.place = event.Place or s.place
	s.phase = tostring(event.Stage or "investigate")
	s.list = asList(event.List)
	s.pins = asList(event.Pins)
	s.route = nil
	s.talk = nil
	s.car = nil
end

function handlers.Objectives(s, event, now, cover)
	if s.serial == 0 or (not s.active and s.outcome ~= nil) then
		begin(s) -- the script started in the middle of a job
		s.arrivedAt = now
	end
	s.active = true
	if not cover then
		s.travel = nil
	end
	if type(event.List) == "table" then
		s.list = event.List
	end
	if type(event.Pins) == "table" then
		s.pins = event.Pins
	end
	if type(event.Stage) == "string" then
		s.phase = event.Stage
	end
end

function handlers.Stage(s, event)
	if type(event.Stage) == "number" then
		s.stage = event.Stage
	end
	s.route = nil
end

function handlers.Route(s, event, now)
	s.route = {
		key = event.Key,
		ok = event.Ok == true,
		via = event.Via,
		points = if type(event.Points) == "table" then event.Points else nil,
		walk = event.Walk,
		at = now,
	}
end

function handlers.Door(s, event, now)
	s.doorUntil = now + (tonumber(event.In) or DOOR_FADE) + DOOR_EXTRA
	s.route = nil
end

function handlers.Talk(s, event, now)
	s.talk = {
		ask = if type(event.Ask) == "string" and event.Ask ~= "" then event.Ask else nil,
		choices = asList(event.Choices),
		name = tostring(event.Name or "witness"),
		at = now,
	}
end

function handlers.Complete(s, _event, now)
	finish(s, "won")
	s.completeAt = now
	s.pins = {}
	s.route = nil
	s.talk = nil
end

function handlers.Failed(s)
	finish(s, "lost")
	clear(s)
	s.car = nil
end

function handlers.Home(s)
	finish(s, "ended")
	clear(s)
	s.car = nil
end

-- One MissionEvent. `cover` is MissionCover at the time it arrived.
function JobStream.apply(s: Stream, event: any, now: number, cover: boolean)
	local handler = if type(event) == "table" then handlers[tostring(event.Kind)] else nil
	if handler then
		handler(s, event, now, cover)
		if event.Kind ~= "Route" then
			s.changes += 1 -- a route is an answer to us, not progress
		end
	end
end

-- The Completion event: a paid job, whatever closed it first.
function JobStream.completed(s: Stream)
	if s.serial > 0 and s.outcome ~= "lost" then
		s.outcome = "won"
	end
end

-- One PickupEvent. Only the car sent for `me` counts; other players' cars are ignored.
function JobStream.applyPickup(s: Stream, event: any, me: number, now: number)
	if type(event) ~= "table" then
		return
	end
	local car = s.car
	if event.K == "Come" and type(event.Plan) == "table" and event.Plan.Lead == me then
		s.car = { id = event.Plan.Id, plan = event.Plan, boardAt = nil }
	elseif car and car.id == event.Id then
		if event.K == "Board" then
			car.boardAt = now
		elseif event.K == "Leave" or event.K == "Gone" then
			s.car = nil
		end
	end
end

-- Corrects the record from what can be seen. Call it before reading the record.
function JobStream.reconcile(s: Stream, signs: Signs, now: number)
	if signs.cover then
		return
	end
	local sign = signs.markers or signs.hasRun
	if s.travel then
		local ride = now - s.travelAt
		local out = s.travel == "out"
		if signs.ownMarker or (out and signs.markers and ride >= MARKERS_ON) or ride >= RIDE_MAX then
			s.travel = nil
			if not out and not sign then
				finish(s, "ended")
				clear(s)
			end
		end
	end
	if s.completeAt then
		local shown = now - s.completeAt
		if (not sign and shown >= COMPLETE_MIN) or shown >= COMPLETE_MAX then
			s.completeAt = nil
			s.travel = nil
			if not sign then
				clear(s)
			end
		end
	end
	if s.active and not s.completeAt and not sign and not signs.car and now - s.arrivedAt >= GONE_AFTER then
		finish(s, "ended")
		clear(s)
	end
end

-- Are we in a job now, by any sign the game gives?
function JobStream.inJob(s: Stream, signs: Signs): boolean
	return signs.cover
		or s.travel ~= nil
		or s.completeAt ~= nil
		or signs.markers
		or (s.active and signs.hasRun)
end

return JobStream
