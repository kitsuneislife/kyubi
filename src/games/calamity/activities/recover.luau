--!strict
-- Leaves the fight when health is low, heals, and hands the character back.
--
-- It touches the game only through `hands`. The trip is asked for every tick with the lease held
-- now, so it goes on by itself after a pause.

local Arbiter = require("../../../core/arbiter")
local Ladder = require("../../../core/ladder")
local Machine = require("../../../core/state-machine")
local Heal = require("../decide/heal")
local Profile = require("../decide/profile")

local RETREAT_TIMEOUT = 45
local HEAL_TIMEOUT = 90
local FLAT_SEC = 20 -- without gaining health
local STUCK_TIMEOUT = 120
local STUCK_SPARE = 5 -- percent over the retreat limit that is enough to go on
local REST_AGAIN_SEC = 60 -- after nothing helped, before resting once more
local ARRIVED = "out of reach"
local FLAT = "nothing helps"
local STAY = { [ARRIVED] = true, [FLAT] = true } -- the next state keeps the same trip

export type Facts = {
	health: number, -- percent of the maximum
	inCombat: boolean,
	profile: Profile.Profile,
	settings: { retreat: number?, rest: number?, back: number? },
	canRest: boolean?, -- false in a place where standing still makes no sense
	knocked: boolean?, -- on the ground, where no heal works
}

export type Hands = {
	-- The safe point near the fight, as a Navigation goal; nil when there is none
	refuge: () -> any?,
	go: (lease: Arbiter.Lease, goal: any) -> any, -- Navigation.go
	poll: (trip: any) -> { status: string }, -- Navigation.poll
	stop: (owner: string, reason: string) -> (), -- Navigation.stop
	useItem: (name: string) -> (),
	useMove: (move: Profile.Move) -> boolean,
}

type Snapshot = Facts & {
	limits: Heal.Limits,
	target: number, -- health that ends the recovery
	flatFor: number,
	travel: string?, -- status of the trip
	now: number,
}

local Recover = {}
Recover.__index = Recover
Recover.OWNER = "Recovery"

local function percent(value: number): string
	return `{math.floor(value + 0.5)}%`
end

-- Why to recover now: "retreat", "rest" or nil
function Recover.reason(facts: Facts): string?
	local limits = Heal.limits(facts.profile, facts.settings)
	if facts.health <= 0 then
		return nil
	elseif facts.health < limits.retreat then
		return if facts.inCombat then "retreat" else "rest"
	elseif not facts.inCombat and facts.canRest ~= false and facts.health < limits.rest then
		return "rest"
	end
	return nil
end

local function travel(ctx: any, lease: Arbiter.Lease?)
	local goal = if ctx.mode == "retreat" then ctx.hands.refuge() else nil
	if goal and lease then
		ctx.trip = ctx.hands.go(lease, goal)
	end
end

local function endTrip(ctx: any, why: string)
	if ctx.trip and not STAY[why] then
		ctx.trip = nil
		ctx.hands.stop(Recover.OWNER, why)
	end
end

local function heal(ctx: any, snapshot: Snapshot, lease: Arbiter.Lease?)
	if not lease or snapshot.knocked then
		return
	end
	local choice = ctx.healer:pick(snapshot.profile, snapshot.now)
	if not choice then
		return
	elseif choice.kind == "item" then
		ctx.hands.useItem(choice.name)
	elseif choice.kind == "move" and lease.held.skill then
		ctx.hands.useMove(choice.move)
	end
end

local function next(state: string, snapshot: Snapshot, _elapsed: number): (string?, string?)
	if snapshot.health >= snapshot.target then
		return "Returning", "healed"
	end
	if state == "Retreating" then
		if snapshot.travel == nil then
			return "Healing", "nowhere to go"
		elseif snapshot.travel == "arrived" then
			return "Healing", ARRIVED
		elseif snapshot.travel == "failed" then
			return "Healing", "could not get away"
		end
	elseif state == "Healing" then
		if snapshot.flatFor >= FLAT_SEC then
			return "StuckLow", FLAT
		end
	elseif state == "StuckLow" and snapshot.health >= snapshot.limits.retreat + STUCK_SPARE then
		return "GoingOn", "good enough"
	end
	return nil, nil
end

local HOLD, CARE = { "move" }, { "skill", "face", "collide" }

local DEFINITION: Machine.Definition = {
	name = Recover.OWNER,
	rung = Ladder.RETREAT,
	initial = "Retreating",
	setAside = "GivingUp",
	states = {
		Retreating = {
			text = function(snapshot)
				return `Retreating, {percent(snapshot.health)} HP`
			end,
			timeout = RETREAT_TIMEOUT,
			onTimeout = "Healing",
			need = HOLD,
			want = CARE,
			step = function(ctx, _, _, lease)
				travel(ctx, lease)
			end,
			exit = endTrip,
		},
		Healing = {
			text = function(snapshot)
				return `Resting, {percent(snapshot.health)} of {percent(snapshot.target)}`
			end,
			timeout = HEAL_TIMEOUT,
			onTimeout = "StuckLow",
			need = HOLD,
			want = CARE,
			step = function(ctx, snapshot, _, lease)
				travel(ctx, lease) -- the pocket follows the fight
				heal(ctx, snapshot, lease)
			end,
			exit = endTrip,
		},
		StuckLow = {
			text = "Nothing left to heal with. Waiting for health",
			timeout = STUCK_TIMEOUT,
			onTimeout = "GivingUp",
			need = HOLD,
			want = CARE,
			step = function(ctx, snapshot, _, lease)
				travel(ctx, lease)
				heal(ctx, snapshot, lease) -- energy or a new bandage may have come
			end,
			exit = endTrip,
		},
		Returning = { terminal = "done", text = "Back to the fight" },
		GoingOn = { terminal = "done", text = "Going on with what health is left" },
		GivingUp = { terminal = "setAside", text = "Health is not coming back" },
	},
	next = next,
}
Recover.DEFINITION = DEFINITION

export type Options = { arbiter: Arbiter.Arbiter, hands: Hands, clock: () -> number }

function Recover.new(options: Options): any
	local context = { mode = nil, trip = nil, hands = options.hands, healer = Heal.healer() }
	return setmetatable({
		_clock = options.clock,
		_context = context,
		_machine = Machine.new(DEFINITION, options.arbiter, context),
		_restAt = -math.huge,
		_couldRest = true,
	}, Recover)
end

-- Call every tick while an activity runs. Returns "fine", "recovering" or "gaveUp", and the status.
-- On "gaveUp" the caller stops its activity.
function Recover.step(self: any, facts: Facts, dt: number): (string, Machine.Status?)
	local now = self._clock()
	local context = self._context
	local healer = context.healer
	healer:observe(facts.health, now)

	if not context.mode then
		local why = Recover.reason(facts)
		if not why or (why == "rest" and now < self._restAt) then
			return "fine", nil
		end
		context.mode = why
		self._couldRest = facts.canRest ~= false
		healer:begin(now)
		self._machine:start()
	elseif context.mode == "rest" and (facts.inCombat or (self._couldRest and facts.canRest == false)) then
		-- Attacked while resting, or the car of a job came: get away when it is bad enough, else go on
		local why = Recover.reason(facts)
		if not why then
			self:stop()
			return "fine", nil
		end
		context.mode = why
	end

	local limits = Heal.limits(facts.profile, facts.settings)
	local snapshot: any = table.clone(facts)
	snapshot.limits = limits
	snapshot.target = if context.mode == "rest" then limits.restDone else limits.back
	snapshot.flatFor = healer:flatFor(now)
	snapshot.now = now
	-- Before the first step there is no trip yet, which is not "nowhere to go"
	snapshot.travel = if context.trip
		then context.hands.poll(context.trip).status
		elseif context.mode == "retreat" and context.hands.refuge() then "travelling"
		else nil

	local status = self._machine:step(snapshot, dt)
	if status.phase == "done" or status.phase == "setAside" then
		context.mode = nil
		endTrip(context, "over")
		if status.state ~= "Returning" then
			self._restAt = now + REST_AGAIN_SEC
		end
		return if status.phase == "done" then "fine" else "gaveUp", status
	end
	return "recovering", status
end

-- Resting where it stands, as opposed to hiding from a fight
function Recover.isResting(self: any): boolean
	return self._context.mode == "rest"
end

-- The activity was turned off, or the character died
function Recover.stop(self: any)
	self._context.mode = nil
	self._machine:stop()
end

return Recover
