--!strict
-- Which defense to use, whether one will really come, and whether guarding works for this character.
local Guard = {}

-- The decision table was tuned on live v1328; change its input, not the table.
function Guard.chooseAction(threat: any, defState: any, cfg: any, eta: number?, effParryWin: number): (string?, string?)
	if not defState or not defState.ok then
		return nil, (defState and defState.reason) or "incapacitated"
	end

	local mode = cfg.mode or "Smart (Parry+Dodge)"
	-- blockBypass is intentionally NOT in mustDodge: timed Parry succeeds on parryable_block_bypass moves
	-- (FrameRush, FrameBarrage, AfterimageRing, ChainsOfHeaven, LapseBlue, Supernova, Aftershock, SplitSoul),
	-- while pressBlock forbids stale extended_fresh reuse!
	local mustDodge = (threat.unparryable == true)
		or (threat.isGrab == true)
		or (threat.resp == "dodge")

	local canGuardBlock = (defState.canBlock == true)
		and (not threat.unparryable)
		and (not threat.isGrab)
		and (not threat.blockBypass)
		and (not threat.guardbreak)
		and ((tonumber(defState.posture) or 0) < 82)

	if mode == "Dodge Only" then
		if defState.canDodge then
			return "Dodge", "Dodge Only mode"
		end
		return nil, "Dodge unavailable"
	elseif mode == "Parry Only" then
		if threat.unparryable then
			return nil, "Unparryable (Parry Only)"
		end
		if defState.canParry then
			return "Parry", nil
		elseif canGuardBlock then
			return "Block", "Parry CD guard fallback"
		end
		return nil, "Parry unavailable"
	else
		if mustDodge then
			if defState.canDodge then
				return "Dodge", threat.unparryable and "Unparryable" or "Dodge preferred"
			elseif (not threat.unparryable) and defState.canParry then
				return "Parry", "Dodge CD fallback"
			elseif canGuardBlock then
				return "Block", "Dodge CD guard fallback"
			end
			return nil, "Dodge unavailable for unparryable"
		else
			-- If our own Block is already held and still covers this parryable hit inside our live Parry window
			-- (even after server Block/Parry cooldown replicates), extend smoothly — NEVER drop Block to burn Dash!
			if defState.ourBlockHeld == true and (threat.blockBypass ~= true) then
				local effWin = effParryWin
				local heldAge = tonumber(defState.ourBlockAge) or 999
				local hitEta = math.max(tonumber(eta) or 0, 0)
				if (heldAge + hitEta) < (effWin - 0.045) then
					return "Parry", "held_cover"
				end
				if (not defState.canParry) and canGuardBlock then
					return "Block", "guard_hold_extend"
				end
				if (not defState.canParry) and (not threat.guardbreak) and heldAge < effWin then
					return nil, "already_blocking"
				end
			end
			if defState.canParry then
				return "Parry", nil
			elseif canGuardBlock then
				-- a dash costs about 3 s, so keep it for hits that break guard
				return "Block", "Parry CD guard fallback"
			elseif defState.canDodge then
				return "Dodge", "Block unavailable"
			elseif defState.canBlock and not threat.blockBypass then
				-- 142 recorded blocks, 1 broken guard: even a flagged heavy is better blocked than eaten
				return "Block", "Last resort guard"
			end
			return nil, "All defenses on cooldown"
		end
	end
end

-- What the character changes in the input of chooseAction. guardMode: normal, infinity or refused.
function Guard.adapt(threat: any, defState: any, guardMode: string, canGuard: boolean): (any, any)
	if guardMode == "infinity" and threat.resp ~= "dodge" then
		threat = table.clone(threat)
		threat.resp = "dodge"
	end
	if not canGuard and defState then
		defState = table.clone(defState)
		defState.canParry = false
		defState.canBlock = false
	end
	return threat, defState
end

-- The game ignores a guard raised during the character's own cast: behaviors named "...State", and
-- PunchCharge (docs: game-automation C2, one author's log). An unknown name must never cost us the
-- guard, so one that stays longer than a cast does not count. CriticalState can outlast its swing
-- and nothing tells when it is done.
local GUARD_IN_STATE = { SprintState = true, ReversedCursedState = true, CriticalState = true }
local CAST_MAX_SEC = 3 -- chosen here; no cast in our notes is longer

-- behaviors: by name, of our character. seen: kept by the caller, when each cast was first there.
function Guard.isCasting(behaviors: { [string]: any }, seen: { [string]: number }, now: number): boolean
	for name in seen do
		if behaviors[name] == nil then
			seen[name] = nil
		end
	end
	local casting = false
	for name in behaviors do
		if name == "PunchCharge" or (string.match(name, "State$") and not GUARD_IN_STATE[name]) then
			local since = seen[name] or now
			seen[name] = since
			casting = casting or now - since < CAST_MAX_SEC
		end
	end
	return casting
end

export type DefenseContext = {
	parryOn: boolean,
	chanceFailed: boolean?, -- the Parry Chance roll of this threat already failed
	canGuard: boolean,
	canDodge: boolean,
	covered: boolean?, -- the user's target groups include this attacker
}

-- Whether attacking should wait for a defense. Without one coming, waiting only gets us hit (ARB-13).
function Guard.willDefend(context: DefenseContext): (boolean, string?)
	if not context.parryOn then
		return false, "Auto Parry is off"
	elseif context.covered == false then
		return false, "not defending against this attacker"
	elseif context.chanceFailed then
		return false, "Parry Chance skipped it"
	elseif not context.canGuard and not context.canDodge then
		return false, "no guard and no dodge left"
	end
	return true, nil
end

export type WindowInput = {
	base: number, -- constant of v1328
	perfect: number, -- constant of v1328
	perfectKnob: any, -- Guard.Knobs.PerfectWindow
	noEnergy: boolean,
	heavenlyKnob: any, -- Config.Heavenly.Passives.Parry
}

-- The windows before skill nodes. The patch of 2026-12-22 cut the bonus of characters without cursed
-- energy, so it is used only when the game's own value can be read: a window believed too long makes
-- every guard late (G13).
function Guard.baseWindows(input: WindowInput): (number, number, string)
	local perfect, base, from = input.perfect, input.base, "built-in"
	local knob = tonumber(input.perfectKnob)
	if knob and knob >= 0.05 and knob <= 1 then
		perfect, from = knob, "game"
	end
	if input.noEnergy then
		local bonus = tonumber(input.heavenlyKnob)
		if bonus and bonus >= 0 and bonus <= 1 then
			base *= 1 + bonus
			from ..= ", restriction bonus from the game"
		else
			from ..= ", no restriction bonus"
		end
	end
	return base, perfect, from
end

-- Learns from results whether guarding works, because no attribute for a vow against it is known (G15)
local FAILURES_TO_REFUSE = 3
local REFUSED_SEC = 60
local BLOCK_SEEN_WITHIN_SEC = 0.5
local LOSS_WITHIN_SEC = 0.6

local Memory = {}
Memory.__index = Memory

function Guard.guardMemory(): any
	return setmetatable({ hits = 0, unseen = 0, refusedUntil = nil, attempt = nil }, Memory)
end

-- valid: accepted by the adapter, facing the attack, parryable, not late and not stunned. Lag and
-- bad angles must not look like a vow. impactAt: when the hit is due.
function Memory.pressed(self: any, valid: boolean, impactAt: number, now: number)
	self.attempt = if valid then { at = now, impactAt = impactAt, seen = false } else nil
end

local function refuse(self: any, now: number)
	self.refusedUntil = now + REFUSED_SEC
	self.hits, self.unseen, self.attempt = 0, 0, nil
end

-- After a refusal has run out, one more failure is enough
local function countFailure(self: any, field: string, now: number)
	self[field] += 1
	if self.refusedUntil or self[field] >= FAILURES_TO_REFUSE then
		refuse(self, now)
	end
end

-- The game reported a parry, a block or a broken guard
function Memory.worked(self: any)
	self.hits, self.unseen, self.refusedUntil, self.attempt = 0, 0, nil, nil
end

function Memory.healthLost(self: any, now: number)
	local attempt = self.attempt
	if attempt and now >= attempt.impactAt - 0.1 and now <= attempt.impactAt + LOSS_WITHIN_SEC then
		self.attempt = nil
		countFailure(self, "hits", now)
	end
end

-- Call every tick with whether the character shows a guard pose
function Memory.step(self: any, blocking: boolean, now: number)
	local attempt = self.attempt
	if not attempt then
		return
	end
	if blocking then
		attempt.seen = true
		self.unseen = 0
	elseif not attempt.seen and now - attempt.at >= BLOCK_SEEN_WITHIN_SEC then
		self.attempt = nil
		countFailure(self, "unseen", now)
		return
	end
	if now > attempt.impactAt + LOSS_WITHIN_SEC then
		self.attempt = nil
	end
end

-- "works", "refused", or "testing" once a refusal has run out
function Memory.state(self: any, now: number): string
	if not self.refusedUntil then
		return "works"
	end
	return if now < self.refusedUntil then "refused" else "testing"
end

return Guard
