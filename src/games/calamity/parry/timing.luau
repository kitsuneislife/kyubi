-- Ping compensation, guard timing and range.
return function(ctx)
	local parry = ctx.parry
	local AC_LIMITS = ctx.AC_LIMITS
	local S = ctx.S
	local ParryEngine = parry.ParryEngine

	-- ========================================================================
	-- PURE TIMING & DECISION FUNCTIONS (DIRECTLY UNIT-TESTABLE)
	-- ========================================================================
	function ParryEngine.computeTriggerWindows(effParryWin, pingMs, cfg, hasPerfectParry, lagDt)
		cfg = cfg or S.parry
		local pWin = tonumber(effParryWin) or AC_LIMITS.guard.baseParryWindowSec
		local pingSec = (math.clamp(tonumber(pingMs) or 55, 0, 650)) / 1000
		local pingCompSec = (cfg.pingComp ~= false) and (pingSec * (tonumber(cfg.pingWeight) or 0.92)) or 0
		local leadSec = (tonumber(cfg.leadMs) or 18) / 1000
		-- Zero extra pad at 45-60+ FPS; smooth EMA absorbs up to +45ms sustained low-FPS without GC-spike feint baits!
		local dtPad = math.clamp(math.max(0, (tonumber(lagDt) or 0) - 0.022) * 0.90, 0, 0.045)

		-- Perfect Parry is first 0.100s (Guard.Knobs.PerfectWindow) ONLY when player owns `def_perfect`.
		-- Target 0.068s so core(68ms) + lead(18ms) - avgFlush(8ms) lands cleanly at ~78ms inside 100ms!
		-- Without `def_perfect`, target 0.085s (not 0.165s!) so 350ms M1 feints abort BEFORE we raise Block
		-- while Block still lands ~95ms before server impact inside the 250ms base Parry window.
		local coreParrySec
		if (cfg.aimPerfectParry ~= false) and (hasPerfectParry ~= false) then
			coreParrySec = math.min(0.068, pWin * 0.68)
		else
			coreParrySec = math.min(0.085, pWin * 0.34)
		end
		-- Perfect Dodge is first 0.14s of dash on server; total dodge i-frames = 0.40s.
		-- Aim the hit at the middle of that: 65 ms for the dash to start on the server, 70 ms into it.
		local coreDodgeSec = 0.070

		local parryTriggerSec = math.clamp(coreParrySec + leadSec + pingCompSec + dtPad, 0.050, 0.52)
		local dodgeTriggerSec = math.clamp(coreDodgeSec + leadSec + pingCompSec + dtPad, 0.075, 0.55)
		return parryTriggerSec, dodgeTriggerSec, pingCompSec
	end

	function ParryEngine.chooseAction(threat, defState, cfg, eta, effParryWin)
		cfg = cfg or S.parry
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
					local effWin = tonumber(effParryWin) or AC_LIMITS.guard.baseParryWindowSec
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

	-- Compute wall-clock remaining time for an AnimationTrack, accounting for piecewise speed curves
	-- (e.g. Katana:Critical_Classic slows to 0.7x inside [0.1, 0.317))
	local function computeTrackRemainingSec(tPos, hitAtTrack, curSpd, slowFrom, slowTo, slowRate)
		if tPos >= hitAtTrack then
			return (hitAtTrack - tPos) / curSpd
		end
		if slowFrom and slowTo and slowRate and slowRate > 0 and slowRate < 0.99 and tPos < slowTo and hitAtTrack > slowFrom then
			local segStart = math.max(tPos, slowFrom)
			local segEnd   = math.min(hitAtTrack, slowTo)
			if segEnd > segStart then
				local pre    = math.max(0, segStart - tPos) / curSpd
				local slowed = (segEnd - segStart) / (curSpd * slowRate)
				local post   = math.max(0, hitAtTrack - segEnd) / curSpd
				return pre + slowed + post
			end
		end
		return (hitAtTrack - tPos) / curSpd
	end

	parry.computeTrackRemainingSec = computeTrackRemainingSec
end
