--!strict
-- The one travel service. A caller holds a lease on `move`, gives a goal and reads a result.
-- It takes no lease, presses no prompt and touches the game only through `body`.
--
-- - Call `go` every tick with the lease held now: the trip goes on and takes the new numbers.
-- - A failed trip stays failed until `stop` or another goal; the caller decides when to retry.
-- - A lost lease pauses the trip. It looks everything up again when `go` brings a valid one.

local Arbiter = require("../../../core/arbiter")
local Ladder = require("../../../core/ladder")
local Progress = require("../decide/progress")
local Route = require("../decide/route")
local TravelState = require("../decide/travel-state")

type Point = Route.Point

export type Target = {
	position: Point,
	velocity: Point?,
	look: Point?,
	aim: Point?, -- what to look straight at, height included; needs face = "target"
	inside: boolean?, -- zone goals: the character is inside it
	alive: boolean?, -- false ends the trip
}

export type Goal = {
	kind: "point" | "moving" | "prompt" | "zone" | "entity" | "near",
	label: string, -- shown to the player: "the Ton Room door"
	key: string?, -- tells two goals with the same label apart
	at: Point?, -- point goals; stored position for the others
	find: (() -> Target?)?,
	reach: number, -- studs that count as arrived
	height: number?, -- stand this far above the target; nil looks for the floor
	offset: Point?, -- in the target's space: X right, Y up, Z behind
	face: ("target" | "path" | "keep")?, -- path
	settle: number?, -- seconds still before "arrived" (0)
	mode: ("auto" | "fly" | "walk")?, -- auto
	speed: number?, -- a request; the body clamps it (74)
	lift: number?, -- cruise height on long legs (24)
	bounds: Route.Bounds?,
	veils: { Route.Veil }?,
	doors: ((tried: { [string]: boolean }) -> Route.Door?)?,
	timeout: number?, -- seconds to wait for an absent target (30)
}

export type Status = "travelling" | "waiting" | "arrived" | "paused" | "failed"

export type Result = {
	status: Status,
	reason: TravelState.Reason,
	text: string,
	distance: number,
	eta: number?,
	seconds: number,
}

export type View = {
	position: Point,
	held: string?, -- why nobody may move the character
	typing: string?, -- why automation waits while the user's own trips go on
	busy: string?, -- "a job", "a raid" or "a fight"
	wantTeleport: boolean,
}

export type Path = { done: boolean, points: { Point }? }

-- adapters/movement.luau in the game, a table in tests.
export type Body = {
	view: () -> View?, -- nil without a living character
	move: (to: Point, speed: number, dt: number, face: Point?, straight: boolean?) -> Point, -- where it put us
	hold: (at: Point) -> (), -- keeps the character there, against gravity
	release: () -> (), -- soft landing
	floorBelow: (at: Point) -> number?,
	ceiling: (from: Point, stand: Point, lift: number) -> boolean,
	forbidden: (at: Point) -> boolean, -- safe zone while in combat
	canTeleport: (to: Point) -> boolean,
	teleport: (to: Point) -> (),
	stream: (at: Point) -> (),
	path: (from: Point, to: Point) -> Path,
}

export type Trip = {
	owner: string,
	lease: Arbiter.Lease,
	goal: Goal,
	key: string,
	state: TravelState.State,
	reason: TravelState.Reason,
	startedAt: number,
	since: number, -- start of this state
	polledAt: number,
	lookAt: number, -- next target lookup
	seenAt: number, -- last time the target itself was seen, or the start
	target: Target?,
	stand: Point?,
	aim: Point?, -- target position when the leg was measured
	present: boolean,
	loaded: boolean,
	groundAt: number, -- when to look for the ground again
	choice: Route.Choice?,
	progress: Progress.Progress,
	tried: { [string]: boolean }, -- doors that did not open
	extraLift: number,
	mirrored: boolean,
	onFoot: boolean, -- flying level did not work: follow a path
	moved: boolean,
	failure: TravelState.Reason?,
	path: Path?,
	pathIndex: number,
	movingSince: number,
	legTimeout: number,
	distance: number,
	heldBy: string?,
	underWay: number, -- seconds spent moving since the start or the last arrival
	hanging: boolean, -- the wait began off the ground, so the service keeps holding the character
	holdAt: Point?, -- where the current hold began
}

export type Options = { clock: () -> number, arbiter: Arbiter.Arbiter, body: Body }

type NavigationData = { _options: Options, _trips: { [string]: Trip } }

local LOOKUP_EVERY = 0.25 -- seconds between target lookups
local HYSTERESIS = 1.5 -- studs past the reach before "arrived" ends
local STAND_NEAR = 1 -- studs from the standing point that also count as arrived
local FLOOR_GAP = 3.4 -- studs from the floor to the root (adapters/movement.luau, snapAboveFloor)
local FLOOR_DROP_MAX = 12 -- studs; a floor further down belongs to something else
local DEFAULT_HEIGHT = 2
local DEFAULT_SPEED = 74 -- studs/s (Nue's normal flight, state.luau)
local DEFAULT_LIFT = 24
local DEFAULT_WAIT = 30
local DOOR_REACH = 6
local DOOR_WAIT = 6
local ENTITY_LOST = 3 -- seconds an entity may be unseen
local ENTITY_NEAR = 60 -- studs from its stored place where an entity should be seen
local FRAME_MAX = 0.25 -- seconds one frame counts for; a freeze is not a stuck trip
local TRIP_MAX = 180 -- seconds under way, for targets and doors that keep changing
local TARGET_MOVED = 12 -- studs before a leg is measured again
local LEG_SPARE = 10 -- seconds on top of twice the expected flight
local AROUND_LIFT = 12
local HOLD_SLIP = 8 -- studs off a held position that mean the game moved the character, not gravity
local PATH_REACH = 4.5 -- studs, flat (farm/missions.luau, escort)
local PATH_HEIGHT = 3 -- the root above a path point
local FORGET_AFTER = 5 -- seconds without a caller
local HELD_NOTICE = 60

local WHY: { [string]: string } = {
	not_loaded = "the area did not load",
	target_absent = "it did not show up",
	target_lost = "it is gone",
	stuck = "no way through",
	veil = "a barrier is in the way",
	safe_zone = "safe zones are closed during combat",
	cancelled = "the trip was stopped",
}

local STATUS: { [string]: Status } = {
	Failed = "failed",
	Paused = "paused",
	Arrived = "arrived",
	Held = "waiting",
	Stream = "waiting",
	WaitTarget = "waiting",
	Door = "waiting",
	Fade = "waiting",
}

local Navigation = {}
Navigation.__index = Navigation

export type Navigation = typeof(setmetatable({} :: NavigationData, Navigation))

function Navigation.new(options: Options): Navigation
	local data: NavigationData = { _options = options, _trips = {} }
	return setmetatable(data, Navigation)
end

-- Goals that may move every frame.
local function isMoving(goal: Goal): boolean
	return goal.kind == "near" or goal.kind == "moving"
end

local function isDriving(trip: Trip): boolean
	if trip.state == "Held" or trip.state == "WaitTarget" then
		return trip.hanging
	end
	return TravelState.isDriving(trip.state)
		or (trip.goal.kind == "near" and (trip.state == "Settle" or trip.state == "Arrived"))
end

local function isOffGround(self: Navigation, at: Point): boolean
	local floor = self._options.body.floorBelow(at)
	return floor == nil or at.Y - floor > FLOOR_GAP + HYSTERESIS
end

local function enter(self: Navigation, trip: Trip, state: TravelState.State, reason: TravelState.Reason, view: View?)
	trip.reason = reason
	if state == trip.state then
		return
	end
	local wasDriving, previous = isDriving(trip), trip.state
	trip.state = state
	trip.since = self._options.clock()
	trip.groundAt = 0
	trip.holdAt = nil
	trip.hanging = view ~= nil and (state == "Held" or state == "WaitTarget") and isOffGround(self, view.position)
	if state == "Fade" or previous == "Paused" or previous == "Held" then
		Progress.restart(trip.progress)
		trip.choice = nil
	end
	if state == "Resolve" then
		trip.lookAt = 0
		trip.path = nil
	elseif state == "Leg" then
		trip.movingSince = trip.since
		trip.legTimeout = trip.distance / (trip.goal.speed or DEFAULT_SPEED) * 2 + LEG_SPARE
	elseif state == "Stream" and trip.stand then
		self._options.body.stream(trip.stand)
	end
	if wasDriving and not isDriving(trip) then
		Progress.wrote(trip.progress, nil)
		self._options.body.release()
	end
end

local function newTrip(lease: Arbiter.Lease, goal: Goal, key: string, now: number): Trip
	return {
		owner = lease.owner,
		lease = lease,
		goal = goal,
		key = key,
		state = "Resolve",
		reason = "moving",
		startedAt = now,
		since = now,
		polledAt = now,
		lookAt = 0,
		seenAt = now,
		target = nil,
		stand = nil,
		aim = nil,
		present = false,
		loaded = false,
		groundAt = 0,
		choice = nil,
		progress = Progress.new(),
		tried = {},
		extraLift = 0,
		mirrored = false,
		onFoot = false,
		moved = false,
		failure = nil,
		path = nil,
		pathIndex = 1,
		movingSince = now,
		legTimeout = math.huge,
		distance = 0,
		heldBy = nil,
		underWay = 0,
		hanging = false,
		holdAt = nil,
	}
end

function Navigation.go(self: Navigation, lease: Arbiter.Lease, goal: Goal): Trip
	local now = self._options.clock()
	local key = goal.key or goal.kind .. ":" .. goal.label
	local trip = self._trips[lease.owner]
	if not trip or trip.key ~= key then
		trip = newTrip(lease, goal, key, now)
		self._trips[lease.owner] = trip
		return trip
	end
	local old, new = trip.goal.at, goal.at
	if new and (not old or Route.distance(old, new) > 0.01) then
		trip.lookAt = 0
	end
	trip.goal = goal
	trip.lease = lease
	trip.polledAt = now
	return trip
end

-- Safe to repeat. A caller that still holds the trip reads it as failed, `cancelled`.
function Navigation.stop(self: Navigation, owner: string)
	local trip = self._trips[owner]
	if not trip then
		return
	end
	self._trips[owner] = nil
	if trip.state ~= "Failed" then
		trip.failure = "cancelled"
		enter(self, trip, "Failed", "cancelled")
	end
end

function Navigation.stopAll(self: Navigation)
	for owner in table.clone(self._trips) do
		self:stop(owner)
	end
end

-- Whether a trip holds the character in the air now, for one owner or for any.
function Navigation.isDriving(self: Navigation, owner: string?, resource: string?): boolean
	for name, trip in self._trips do
		if (owner == nil or name == owner) and isDriving(trip) then
			if self._options.arbiter:isValid(trip.lease, resource or "move") then
				return true
			end
		end
	end
	return false
end

local function readTarget(goal: Goal): Target?
	if not goal.find then
		return if goal.at then { position = goal.at } else nil
	end
	local ok, target = pcall(goal.find)
	return if ok then target else nil
end

local function standFor(self: Navigation, trip: Trip, target: Target): Point
	local goal = trip.goal
	local base = target.position
	if goal.kind == "moving" then
		base = Route.lead(base, target.velocity)
	end
	local offset = goal.offset
	if offset and trip.mirrored then
		offset = Route.point(-offset.X, offset.Y, -offset.Z)
	end
	base = Route.offset(base, target.look, offset)
	if goal.height then
		return Route.clampTo(goal.bounds, Route.raise(base, goal.height))
	end
	local floor = self._options.body.floorBelow(base)
	if floor and base.Y - floor <= FLOOR_DROP_MAX then
		return Route.clampTo(goal.bounds, Route.point(base.X, floor + FLOOR_GAP, base.Z))
	end
	return Route.clampTo(goal.bounds, Route.raise(base, DEFAULT_HEIGHT))
end

-- Refreshes where the target is and where to stand for it.
local function lookUp(self: Navigation, trip: Trip, now: number, from: Point)
	local goal = trip.goal
	local found = readTarget(goal)
	trip.present = found ~= nil
	if found then
		trip.seenAt = now
		trip.target = found
	elseif goal.at and not trip.target then
		trip.target = { position = goal.at }
	end
	-- A stored place far away: it only counts as gone once it should be in sight.
	local known: Target? = trip.target
	if not found and goal.at and known and Route.distance(from, known.position) > ENTITY_NEAR then
		trip.seenAt = now
	end
	if (found and found.alive == false) or (goal.kind == "entity" and now - trip.seenAt >= ENTITY_LOST) then
		trip.failure = "target_lost"
		return
	end
	local target = trip.target
	if not target then
		return
	end
	local stand = standFor(self, trip, target)
	trip.stand = stand
	if trip.aim == nil or Route.distance(trip.aim, target.position) > TARGET_MOVED then
		trip.aim = target.position
		trip.path = nil
		Progress.rebase(trip.progress)
	end
	if self._options.body.forbidden(stand) then
		trip.failure = "safe_zone"
	end
end

-- States that began at the goal: sinking a little does not end them.
local AT_GOAL: { [string]: boolean } = { Settle = true, Arrived = true, Stream = true, WaitTarget = true }

local function isAtGoal(trip: Trip, at: Point): boolean
	local target, stand, goal = trip.target, trip.stand, trip.goal
	if not target or not stand then
		return false
	end
	local slack = if AT_GOAL[trip.state] then HYSTERESIS else 0
	if goal.kind == "near" then
		return Route.distance(at, stand) <= goal.reach + slack
	elseif goal.kind == "zone" and target.inside ~= nil then
		return target.inside
	end
	return Route.distance(at, target.position) <= goal.reach + slack
		or Route.distance(at, stand) <= STAND_NEAR + slack
end

local function nextDoor(trip: Trip): Route.Door?
	local doors = trip.goal.doors
	if not doors then
		return nil
	end
	local ok, door = pcall(doors, trip.tried)
	return if ok and door and not trip.tried[door.id] then door else nil
end

local function chooseLeg(self: Navigation, trip: Trip, view: View)
	local goal, body, stand = trip.goal, self._options.body, trip.stand
	if not stand then
		return
	end
	local old = trip.choice
	local lift = (goal.lift or DEFAULT_LIFT) + trip.extraLift
	local choice = Route.choose({
		from = view.position,
		stand = stand,
		mode = if trip.onFoot then "walk" else goal.mode or "auto",
		lift = lift,
		-- The answer is kept until the leg changes, or a roof's edge would switch it back and forth.
		ceiling = if old and old.kind == "fly" then old.lift == 0 else body.ceiling(view.position, stand, lift),
		door = nextDoor(trip),
		veils = goal.veils,
		bounds = goal.bounds,
		wantTeleport = view.wantTeleport,
		busy = view.busy,
		canTeleport = view.wantTeleport and body.canTeleport(stand),
	})
	if old and (old.kind ~= choice.kind or (old.door and old.door.id) ~= (choice.door and choice.door.id)) then
		Progress.rebase(trip.progress)
	end
	trip.choice = choice
end

-- The next path point; the goal itself without a path; nil while the path is worked out.
local function walkTo(self: Navigation, trip: Trip, at: Point, stand: Point): Point?
	local path = trip.path
	if not path then
		path = self._options.body.path(at, stand)
		trip.path = path
		trip.pathIndex = 1
	end
	local current = path :: Path
	if not current.done then
		return nil
	end
	local points = current.points
	if not points then
		return stand
	end
	while points[trip.pathIndex] and Route.flatDistance(points[trip.pathIndex], at) <= PATH_REACH do
		trip.pathIndex += 1
	end
	local point = points[trip.pathIndex]
	return if point then Route.raise(point, PATH_HEIGHT) else stand
end

local function facePoint(trip: Trip, at: Point, to: Point): Point?
	local face = trip.goal.face or "path"
	if face == "target" and trip.target then
		return trip.target.aim or trip.target.position
	elseif face == "path" and Route.flatDistance(at, to) > 0.5 then
		return to
	end
	return nil
end

-- Writes the position the hold began at: without a speed gravity still pulls the character down.
local function hold(self: Navigation, trip: Trip, view: View)
	local at = trip.holdAt
	if not at or Route.distance(at, view.position) > HOLD_SLIP then
		at = view.position
		trip.holdAt = at
	end
	self._options.body.hold(at :: Point)
end

-- Moves one frame along the current leg.
local function drive(self: Navigation, trip: Trip, view: View, now: number, dt: number)
	local choice, stand, body = trip.choice, trip.stand, self._options.body
	local to: Point? = nil
	local ending = stand
	if trip.state == "Settle" or trip.state == "Arrived" then
		to = stand
	elseif choice and stand then
		if choice.kind == "teleport" then
			body.teleport(choice.to)
			trip.moved = true
			trip.holdAt = nil
			return
		elseif choice.kind == "walk" then
			to = walkTo(self, trip, view.position, stand)
		elseif choice.kind == "door" then
			to = choice.to
			ending = choice.to
		else
			to = Route.nextWaypoint(view.position, choice.to, choice.lift)
		end
	end
	if not to or not ending then
		hold(self, trip, view)
		return
	end
	trip.holdAt = nil
	local target, final = to :: Point, ending :: Point
	local speed = trip.goal.speed or DEFAULT_SPEED
	if not isMoving(trip.goal) then
		speed = Route.ease(speed, now - trip.movingSince, Route.distance(view.position, final))
	end
	local canTurn = self._options.arbiter:isValid(trip.lease, "face")
	local face = if canTurn then facePoint(trip, view.position, final) else nil
	local straight = face ~= nil and trip.goal.face == "target" and trip.target ~= nil and trip.target.aim ~= nil
	Progress.wrote(trip.progress, body.move(target, speed, dt, face, straight))
end

local function snapshotOf(self: Navigation, trip: Trip, view: View, now: number, dt: number): TravelState.Snapshot
	local goal, choice = trip.goal, trip.choice
	local door = if choice then choice.door else nil
	local stuck: Progress.Step? = nil
	if trip.state == "Leg" and choice and not trip.heldBy then
		stuck = Progress.watch(trip.progress, math.min(dt, FRAME_MAX), Route.distance(view.position, choice.to))
	end
	local atGoal = isAtGoal(trip, view.position)
	if atGoal and trip.state ~= "Arrived" and trip.state ~= "Settle" and now >= trip.groundAt then
		trip.groundAt = now + LOOKUP_EVERY
		trip.loaded = (goal.find ~= nil and trip.present)
			or (trip.stand ~= nil and self._options.body.floorBelow(trip.stand) ~= nil)
	end
	local doorOpen = false
	if trip.state == "Door" then
		local current = nextDoor(trip)
		doorOpen = current == nil or door == nil or current.id ~= door.id
	end
	return {
		elapsed = now - trip.since,
		leased = true,
		held = trip.heldBy ~= nil,
		failure = trip.failure,
		hasPosition = trip.stand ~= nil,
		present = trip.present,
		loaded = trip.loaded,
		atGoal = atGoal,
		atDoor = door ~= nil and Route.distance(view.position, door.at) <= DOOR_REACH,
		doorOpen = doorOpen,
		blocked = choice ~= nil and choice.kind == "veil",
		moved = trip.moved,
		stuck = stuck,
		legTimeout = trip.legTimeout,
		waitTimeout = goal.timeout or DEFAULT_WAIT,
		doorTimeout = (door and door.wait) or DOOR_WAIT,
		settle = goal.settle or 0,
	}
end

-- What to change before the next try.
local function changeApproach(trip: Trip, stuck: Progress.Step?)
	local door = if trip.choice then trip.choice.door else nil
	if door and (trip.state == "Door" or stuck == "around") then
		trip.tried[door.id] = true
	elseif stuck == "around" then
		local choice = trip.choice
		trip.onFoot = choice ~= nil and choice.kind == "fly" and choice.lift == 0 and (trip.goal.mode or "auto") == "auto"
		trip.extraLift = AROUND_LIFT
		trip.mirrored = not trip.mirrored
	end
	trip.choice = nil
end

local function advance(self: Navigation, trip: Trip, view: View, now: number, dt: number)
	if trip.state == "Failed" then
		return
	elseif not self._options.arbiter:isValid(trip.lease, "move") then
		Progress.wrote(trip.progress, nil)
		enter(self, trip, "Paused", "paused")
		return
	end
	trip.heldBy = view.held or (if trip.lease.rung > Ladder.MANUAL then view.typing else nil)
	local seen = Progress.seen(trip.progress, now, view.position)
	trip.moved = trip.moved or seen == "teleported"
	if seen == "sent_back" then
		trip.failure = "sent_back"
	end
	if not trip.heldBy and trip.state ~= "Fade" then
		local due = now >= trip.lookAt
		if due or isMoving(trip.goal) then
			lookUp(self, trip, now, view.position)
		end
		if due then
			trip.lookAt = now + LOOKUP_EVERY
			if trip.state ~= "Door" then
				chooseLeg(self, trip, view)
			end
		end
	end
	if trip.target then
		trip.distance = Route.distance(view.position, trip.target.position)
	end

	if trip.state == "Arrived" then
		trip.underWay = 0
	elseif trip.state == "Leg" and not trip.heldBy and not isMoving(trip.goal) then
		trip.underWay += math.min(dt, FRAME_MAX)
		if trip.underWay >= TRIP_MAX then
			trip.failure = "stuck"
		end
	end

	local snapshot = snapshotOf(self, trip, view, now, dt)
	trip.moved = false
	local state, reason = TravelState.next(trip.state, snapshot)
	if state == "Failed" then
		trip.failure = reason
	elseif state == "Recover" then
		changeApproach(trip, snapshot.stuck)
	end
	enter(self, trip, state, reason, view)
	if view.held then
		trip.hanging = false -- the game has the character
	end
	if isDriving(trip) then
		if state == "Leg" or state == "Settle" or state == "Arrived" then
			drive(self, trip, view, now, dt)
		else
			hold(self, trip, view)
		end
	end
end

-- Once per frame, from the movement loop. `only` leaves the other trips where they are.
function Navigation.step(self: Navigation, dt: number, only: string?)
	if next(self._trips) == nil then
		return
	end
	local now = self._options.clock()
	local view = self._options.body.view()
	for owner, trip in table.clone(self._trips) do
		if not view or now - trip.polledAt > FORGET_AFTER then
			self:stop(owner)
		elseif only == nil or only == owner then
			advance(self, trip, view, now, dt)
		end
	end
end

local function pausedText(self: Navigation): string
	local arbiter = self._options.arbiter
	local open, reason = arbiter:gate()
	if not open then
		return "Paused: " .. (reason or "waiting for your character")
	end
	local holder = arbiter:holderOf("move")
	return "Paused: " .. (if holder then holder.reason else "waiting for a turn")
end

local function failedText(trip: Trip): string
	if trip.failure == "no_position" then
		local label = trip.goal.label
		return label:sub(1, 1):upper() .. label:sub(2) .. " is not on the map right now"
	elseif trip.failure == "sent_back" then
		return "The server moved you back"
	end
	local why = trip.failure or trip.reason
	return ("Could not reach %s: %s"):format(trip.goal.label, why and WHY[why] or "no way through")
end

local function waitingText(self: Navigation, trip: Trip): string
	local label = trip.goal.label
	if trip.state == "Held" then
		local text = "Waiting: " .. (trip.heldBy or "the game has your character")
		local seconds = self._options.clock() - trip.since
		return if seconds >= HELD_NOTICE then ("%s, %d s"):format(text, seconds) else text
	elseif trip.reason == "veil" then
		return "Waiting: a barrier is in the way"
	elseif trip.state == "Door" then
		local door = if trip.choice then trip.choice.door else nil
		return "Waiting: " .. (if door and door.label then door.label else "the door")
	elseif trip.state == "WaitTarget" then
		return "Waiting: " .. label
	end
	return "Waiting: the area to load"
end

local function textOf(self: Navigation, trip: Trip): string
	local label, studs = trip.goal.label, math.floor(trip.distance + 0.5)
	local status = STATUS[trip.state]
	if status == "failed" then
		return failedText(trip)
	elseif status == "paused" then
		return pausedText(self)
	elseif status == "waiting" then
		return waitingText(self, trip)
	elseif status == "arrived" or trip.state == "Settle" then
		return "At " .. label
	elseif trip.state == "Recover" or trip.progress.level > 0 then
		return "Finding another way to " .. label
	end
	if not trip.target then
		return "Going to " .. label
	end
	local note = if trip.choice then trip.choice.note else nil
	return ("Going to %s, %d studs"):format(label, studs) .. (if note then ". Flying: " .. note else "")
end

function Navigation.poll(self: Navigation, trip: Trip): Result
	local now = self._options.clock()
	trip.polledAt = now
	local status = STATUS[trip.state] or "travelling"
	return {
		status = status,
		reason = if trip.state == "Failed" then trip.failure or trip.reason else trip.reason,
		text = textOf(self, trip),
		distance = trip.distance,
		eta = if status == "travelling" then trip.distance / (trip.goal.speed or DEFAULT_SPEED) else nil,
		seconds = now - trip.startedAt,
	}
end

return Navigation
