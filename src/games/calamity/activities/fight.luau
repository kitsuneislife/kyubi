--!strict
-- One enemy, from the first step towards it to its end. The caller chooses the enemy and calls
-- `step` every tick; the game is touched only through `hands`.
--
-- It is the farm, so it shares the owner "Farm" with the farm's own movement and never waits for it.

local Arbiter = require("../../../core/arbiter")
local Ladder = require("../../../core/ladder")
local Machine = require("../../../core/state-machine")

local APPROACH_TIMEOUT = 45
local FIGHT_TIMEOUT = 900 -- a long boss fight; it looks at everything again after this
local STEP_OUT_TIMEOUT = 3
local FINISH_TIMEOUT = 10

local FIGHT_REACH, FIGHT_LEAVE = 26, 34 -- studs; moves reach 26
local NEAR = 18 -- no damage from here means the enemy cannot be hurt
local DRAW_REACH, DRAW_GAP, DRAW_MAX = 45, 1.4, 8 -- a second press within 1.4 s sheathes it again
local CRITICAL_REACH, MELEE_REACH = 10.5, 11.5

export type Hands = {
	approach: (Snapshot) -> (string, string), -- one step of the trip: its status and text
	stand: (Snapshot) -> (), -- one step to the place next to the enemy
	stepOut: (Snapshot) -> (),
	letGo: () -> (), -- stop driving the character
	draw: () -> (),
	execute: () -> (),
	critical: () -> (),
	move: (Snapshot) -> boolean,
	punch: () -> (),
}

export type Snapshot = {
	enemy: any,
	name: string,
	distance: number,
	health: number, -- percent
	now: number,
	inDanger: boolean, -- inside a burst or burning ground around the enemy
	dangerLasts: boolean, -- it is still there, wherever we stand
	rolling: boolean, -- a dodge roll moves the character
	defending: boolean,
	countering: boolean, -- the enemy would answer a hit
	downed: boolean,
	canAct: boolean, -- alive, not stunned and readable
	drawn: boolean,
	staggered: boolean, -- by our parry
	feintReady: boolean,
	noDamageFor: number, -- seconds of fighting, so without travel, retreats and defending
	-- limits from AC_LIMITS.automation and the game
	stuckAfter: number,
	criticalGap: number,
	punchGap: number,
	executeGap: number,
	executeReach: number,
}

local Fight = {}
Fight.__index = Fight
Fight.OWNER = "Farm"

local function due(ctx: any, action: string, gap: number, now: number): boolean
	if now - (ctx.at[action] or -math.huge) < gap then
		return false
	end
	ctx.at[action] = now
	return true
end

-- True once the weapon is out, or when it will not come out at all, which holds for the whole life
local function drawn(ctx: any, s: Snapshot): boolean
	if s.drawn then
		ctx.drawSince, ctx.neverDraws = nil, false
		return true
	elseif ctx.neverDraws then
		return true
	elseif s.defending or not s.canAct then
		return false
	end
	ctx.drawSince = ctx.drawSince or s.now
	if s.now - ctx.drawSince >= DRAW_MAX then
		ctx.neverDraws = true
		return true
	end
	if due(ctx, "draw", DRAW_GAP, s.now) then
		ctx.hands.draw()
	end
	return false
end

local function mayAttack(s: Snapshot, lease: Arbiter.Lease?): boolean
	return lease ~= nil and lease.held.attack == true and s.canAct and not s.defending
end

local function attack(ctx: any, s: Snapshot, lease: Arbiter.Lease?)
	if not mayAttack(s, lease) or s.countering or not drawn(ctx, s) then
		return
	end
	if s.staggered and s.distance <= CRITICAL_REACH and due(ctx, "critical", s.criticalGap, s.now) then
		ctx.hands.critical()
	elseif s.distance <= FIGHT_REACH and ctx.hands.move(s) then
		return
	elseif
		-- Without Feint a punch can't be cancelled into a block
		(s.staggered or s.feintReady)
		and s.distance <= MELEE_REACH
		and due(ctx, "punch", s.punchGap, s.now)
	then
		ctx.hands.punch()
	end
end

local function hold(ctx: any, s: Snapshot)
	if s.rolling then
		ctx.hands.letGo()
	else
		ctx.hands.stand(s)
	end
end

local function stateFor(state: string, s: Snapshot): string
	if (s.inDanger or (state == "SteppingOut" and s.dangerLasts)) and not s.rolling then
		return "SteppingOut"
	elseif s.distance > (if state == "Approaching" then FIGHT_REACH else FIGHT_LEAVE) then
		return "Approaching"
	end
	return if s.downed then "Finishing" else "Fighting"
end

local NEED, WANT = { "move" }, { "attack", "face", "collide" }

local DEFINITION: Machine.Definition = {
	name = Fight.OWNER,
	rung = Ladder.ACTIVITY,
	initial = "Approaching",
	setAside = "SettingAside",
	states = {
		Approaching = {
			text = function(s, ctx)
				return ctx.travelText or `Going to {s.name}, {math.floor(s.distance + 0.5)} m`
			end,
			timeout = APPROACH_TIMEOUT,
			onTimeout = "SettingAside",
			need = NEED,
			want = WANT,
			progress = function(s)
				return s.distance
			end,
			progressTo = "down",
			step = function(ctx, s, _, lease)
				-- The movement renews this lease without the attack, so the attack goes first
				if s.distance <= DRAW_REACH and mayAttack(s, lease) then
					drawn(ctx, s)
				end
				ctx.travel, ctx.travelText = ctx.hands.approach(s)
			end,
			exit = function(ctx)
				ctx.travel, ctx.travelText = nil, nil
			end,
		},
		Fighting = {
			text = function(s)
				if s.rolling then
					return "Dodging an attack"
				elseif s.defending then
					return "Defending against " .. s.name
				elseif s.countering then
					return `Waiting out {s.name}'s counter`
				end
				return `Fighting {s.name}, {math.floor(s.health + 0.5)}% HP`
			end,
			timeout = FIGHT_TIMEOUT,
			onTimeout = "Approaching",
			need = NEED,
			want = WANT,
			-- Time spent defending or waiting is not time without progress
			progress = function(s)
				return if s.defending or s.countering then nil else s.health
			end,
			progressTo = "down",
			progressStep = 0.02, -- percent: a raid boss loses little per hit
			step = function(ctx, s, _, lease)
				attack(ctx, s, lease)
				hold(ctx, s)
			end,
		},
		SteppingOut = {
			text = "Stepping out of danger",
			timeout = STEP_OUT_TIMEOUT,
			onTimeout = "SteppingOut", -- the danger has its own end
			need = NEED,
			want = WANT,
			step = function(ctx, s, _, lease)
				if not s.inDanger then
					attack(ctx, s, lease) -- moves reach the enemy from the edge
				end
				ctx.hands.stepOut(s)
			end,
		},
		Finishing = {
			text = function(s)
				return "Finishing " .. s.name
			end,
			timeout = FINISH_TIMEOUT,
			onTimeout = "SettingAside",
			need = NEED,
			want = WANT,
			step = function(ctx, s, _, lease)
				if
					mayAttack(s, lease)
					and s.distance <= s.executeReach
					and drawn(ctx, s)
					and due(ctx, "execute", s.executeGap, s.now)
				then
					ctx.hands.execute()
				end
				hold(ctx, s)
			end,
		},
		SettingAside = {
			terminal = "setAside",
			text = function(s)
				return `Can't get at {s.name}. Trying another`
			end,
		},
	},
	derive = stateFor,
	next = function(state, s)
		if state == "Fighting" and s.noDamageFor >= s.stuckAfter and s.distance <= NEAR then
			return "SettingAside", "it takes no damage"
		elseif state == "Approaching" and s.unreachable then
			return "SettingAside", "no way there"
		end
		local name = stateFor(state, s)
		return if name ~= state then name else nil, nil
	end,
}
Fight.DEFINITION = DEFINITION

export type Options = { arbiter: Arbiter.Arbiter, hands: Hands }

function Fight.new(options: Options): any
	local context = { hands = options.hands, at = {}, drawSince = nil, neverDraws = false, travel = nil, travelText = nil }
	return setmetatable({
		_context = context,
		_machine = Machine.new(DEFINITION, options.arbiter, context),
		_enemy = nil,
	}, Fight)
end

-- Returns false when this enemy should be left alone for a while, and the status
function Fight.step(self: any, snapshot: Snapshot, dt: number): (boolean, Machine.Status)
	if self._enemy ~= snapshot.enemy then
		self:stop()
		self._enemy = snapshot.enemy
	end
	self._machine:start()
	local s: any = table.clone(snapshot)
	local travel = self._context.travel -- of the last tick
	s.unreachable = travel == "waiting" or travel == "aside"
	local status = self._machine:step(s, dt)
	if status.phase == "setAside" then
		self._enemy = nil
		return false, status
	end
	return true, status
end

function Fight.isFighting(self: any): boolean
	return self._machine:status().state == "Fighting"
end

function Fight.newLife(self: any)
	self._context.neverDraws = false
end

function Fight.stop(self: any)
	self._enemy = nil
	self._context.drawSince = nil
	self._machine:stop()
end

return Fight
