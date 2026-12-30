--!strict
-- Which move to use now, which ones the game keeps refusing, and when to charge cursed energy.
local MoveRules = require("./move-rules")
local Profile = require("./profile")

type Profile = Profile.Profile
type Move = Profile.Move

local Moves = {}

-- mode: the option keys of FarmMoves (auto, picks, none)
export type Settings = { mode: string, picks: { [string]: boolean }? }
export type Context = {
	inJob: boolean?,
	isBoss: boolean?,
	civilianNear: boolean?,
	enemiesNear: number?, -- hostiles within 14 studs of the target, itself included
	targetStaggered: boolean?,
	keepBurst: boolean?, -- the combo breaker is on
	now: number,
}

local MISSES_TO_SKIP = 3
local SKIP_SEC = 60
local LANDED_WITHIN_SEC = 0.6
local FOLLOW_UP_SEC = 4

local CHARGE_BELOW, CHARGE_UNTIL = 0.22, 0.78
local CHARGE_STALL_SEC, CHARGE_STALL_GAIN = 3.5, 2
local CHARGE_MAX_SEC, CHARGE_BACKOFF_SEC = 7, 22

function Moves.isAllowed(move: Move, settings: Settings): boolean
	if not MoveRules.ATTACK_KINDS[move.kind] or settings.mode == "none" then
		return false
	end
	return settings.mode ~= "picks" or (settings.picks ~= nil and settings.picks[move.name] == true)
end

-- True when some allowed move spends energy, so energy is worth having. An unknown cost counts:
-- it is only unknown while the game's cost table can't be read.
function Moves.wantsEnergy(profile: Profile, settings: Settings): boolean
	for _, move in profile.moves do
		if move.why ~= "otherBar" and Moves.isAllowed(move, settings) and (move.cost == nil or move.cost > 0) then
			return true
		end
	end
	return false
end

-- Whether some allowed move can be used now, of one kind or of any.
function Moves.hasReady(profile: Profile, settings: Settings, kind: string?): boolean
	for _, move in profile.moves do
		if move.ready and (kind == nil or move.kind == kind) and Moves.isAllowed(move, settings) then
			return true
		end
	end
	return false
end

-- Energy kept for the combo breaker and the domain answer. nil cost adds nothing.
function Moves.reserve(profile: Profile, keepBurst: boolean?): number
	if profile.energy == "none" then
		return 0
	end
	local burst, domainGuard = 0, 0
	for _, move in profile.moves do
		if move.kind == "burst" and keepBurst then
			burst = move.cost or 0
		elseif move.kind == "domainGuard" and move.cost and (domainGuard == 0 or move.cost < domainGuard) then
			domainGuard = move.cost
		end
	end
	return burst + domainGuard
end

local function refusal(move: Move, profile: Profile, context: Context, reserve: number): string?
	if not move.ready then
		return move.why or "not ready"
	end
	local cost = move.cost
	if cost and cost > 0 then
		if profile.energy == "none" or profile.energy == "unknown" then
			return "energy"
		end
		-- A reserve that would never leave room for the move is no use
		local room = (profile.energyMax or math.huge) - reserve
		local keep = if cost <= room then reserve else 0
		if profile.energyNow and profile.energyNow < cost + keep then
			return "energy"
		end
	end
	local enemies = context.enemiesNear or 1
	if move.kind == "area" and context.civilianNear then
		return "civilian"
	end
	if move.kind == "ultimate" then
		if context.inJob or context.civilianNear then
			return "job"
		end
		if not context.isBoss and enemies < 3 then
			return "saved"
		end
	end
	if profile.fight == "weapon" and not context.targetStaggered and enemies < 2 then
		return "weapon first"
	end
	return nil
end

-- Returns the move, or nil and why. unpaid is true when only energy was missing for some move.
function Moves.pickMove(profile: Profile, context: Context, settings: Settings, memory: any): (Move?, string, boolean)
	if settings.mode == "none" then
		return nil, "All moves are off", false
	end
	local reserve = Moves.reserve(profile, context.keepBurst)
	local usable: { Move } = {}
	local unpaid = false
	for _, move in profile.moves do
		if Moves.isAllowed(move, settings) and not memory:isSkipped(move.name, context.now) then
			local why = refusal(move, profile, context, reserve)
			if why == nil then
				table.insert(usable, move)
			elseif why == "energy" then
				unpaid = true
			end
		end
	end
	if #usable == 0 then
		return nil, "No move ready", unpaid
	end

	local followUp = memory:followUp(context.now)
	local enemies = context.enemiesNear or 1
	for _, move in usable do
		if move.name == followUp and enemies >= 2 then
			return move, "follow-up", unpaid
		end
	end
	if enemies >= 2 then
		for _, move in usable do
			if move.kind == "area" then
				return move, "group", unpaid
			end
		end
	end
	for _, move in usable do
		if move.kind == "ultimate" then
			return move, "strong target", unpaid
		end
	end
	if profile.energy == "low" then
		table.sort(usable, function(a: Move, b: Move)
			local costA, costB = a.cost or 0, b.cost or 0
			return if costA ~= costB then costA < costB else a.name < b.name
		end)
		return usable[1], "cheapest", unpaid
	end
	return memory:nextInTurn(usable, profile.moves), "in turn", unpaid
end

-- Remembers what was fired and whether the game accepted it
local Memory = {}
Memory.__index = Memory

function Moves.missMemory(): any
	return setmetatable({ misses = {}, skippedUntil = {}, last = nil, pending = nil, followUpName = nil, followUpUntil = 0 }, Memory)
end

function Memory.fired(self: any, move: Move, now: number)
	self.last = move.name
	self.pending = { name = move.name, at = now, followUp = move.rule.followUp }
end

-- landed: a cooldown started or energy was spent. Call every tick while a move is pending.
-- Returns the name of a move that has just been set aside.
function Memory.settle(self: any, landed: boolean, now: number): string?
	local pending = self.pending
	if not pending then
		return nil
	end
	if landed then
		self.misses[pending.name] = 0
		self.pending = nil
		if pending.followUp then
			self.followUpName, self.followUpUntil = pending.followUp, now + FOLLOW_UP_SEC
		end
		return nil
	end
	if now - pending.at < LANDED_WITHIN_SEC then
		return nil
	end
	self.pending = nil
	local count = (self.misses[pending.name] or 0) + 1
	self.misses[pending.name] = count
	if count < MISSES_TO_SKIP then
		return nil
	end
	self.misses[pending.name] = 0
	self.skippedUntil[pending.name] = now + SKIP_SEC
	return pending.name
end

function Memory.isSkipped(self: any, name: string, now: number): boolean
	local till = self.skippedUntil[name]
	return till ~= nil and now < till
end

function Memory.followUp(self: any, now: number): string?
	return if self.followUpName and self.last ~= self.followUpName and now < self.followUpUntil
		then self.followUpName
		else nil
end

-- The first usable move after the last one used, in bar order. Counted over all moves, because the
-- last one is usually on cooldown and so not in usable.
function Memory.nextInTurn(self: any, usable: { Move }, all: { Move }): Move
	local passedLast = false
	for _, move in all do
		if passedLast and table.find(usable, move) then
			return move
		end
		passedLast = passedLast or move.name == self.last
	end
	return usable[1]
end

export type ChargeState = { since: number?, startEnergy: number?, restUntil: number? }
export type ChargeInput = {
	now: number,
	wantsEnergy: boolean, -- Moves.wantsEnergy
	unpaid: boolean?, -- a wanted move could not be paid
	busy: boolean?, -- in combat, defending, driving, in a raid wave or a call ringing
	infinityUp: boolean?,
}

-- Whether to hold Charge now. No energy, or energy that can't be read, never charges.
function Moves.shouldCharge(profile: Profile, input: ChargeInput, state: ChargeState): (boolean, string, ChargeState)
	local function stop(why: string, restUntil: number?): (boolean, string, ChargeState)
		return false, why, { restUntil = restUntil or state.restUntil }
	end
	if profile.energy == "none" then
		return stop("no cursed energy")
	end
	-- A missing maximum is 100 only when the user said there is energy
	local energyMax = profile.energyMax or (if profile.energyFrom == "you" then 100 else nil)
	local energyNow = profile.energyNow
	if profile.energy == "unknown" or not energyNow or (energyMax and energyMax <= 0) then
		return stop("can't read your cursed energy")
	end
	if not input.wantsEnergy then
		return stop("no move needs it")
	end
	if input.busy or input.infinityUp then
		return stop("busy")
	end
	-- Without a maximum only an unpaid move asks for energy, and the stall below ends it
	local share = if energyMax then energyNow / energyMax else nil
	if share and share >= CHARGE_UNTIL then
		return stop("charged")
	end
	local since = state.since
	if not since then
		local low = profile.energy ~= "low" and share ~= nil and share < CHARGE_BELOW
		if (not low and not input.unpaid) or input.now < (state.restUntil or 0) then
			return stop("enough")
		end
		return true, "charging", { since = input.now, startEnergy = energyNow }
	end
	local elapsed = input.now - since
	local stalled = elapsed >= CHARGE_STALL_SEC and energyNow <= (state.startEnergy or 0) + CHARGE_STALL_GAIN
	if stalled or elapsed >= CHARGE_MAX_SEC then
		return stop("not gaining", input.now + CHARGE_BACKOFF_SEC)
	end
	return true, "charging", state
end

return Moves
