-- The list of incoming threats: add, update, cancel.
return function(ctx)
	local parry = ctx.parry
	local Workspace = game:GetService("Workspace")
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S
	local isAliveEpoch = ctx.isAliveEpoch
	local regConn = ctx.regConn
	local ParryEngine = parry.ParryEngine
	local GameAdapter = ctx.GameAdapter
	local AnimCatalog = ctx.AnimCatalog
	local HitboxMath = ctx.HitboxMath
	local HitLearn = ctx.HitLearn
	local Telemetry = parry.Telemetry
	local rng = parry.rng
	local engineState = parry.engineState
	local instUid = parry.instUid
	local pushLog = parry.pushLog
	local getModelScaleFactor = parry.getModelScaleFactor
	local hasRuntimeUnparryable = parry.hasRuntimeUnparryable
	local computeTrackRemainingSec = parry.computeTrackRemainingSec

	-- ========================================================================
	-- THREAT CREATION, DEDUPLICATION & CANCELLATION
	-- ========================================================================
	local function newThreatId()
		ParryEngine.nextThreatId = ParryEngine.nextThreatId + 1
		return ParryEngine.nextThreatId
	end

	local function sampleJitterSec()
		local maxJ = math.clamp(tonumber(S.parry.humanizerJitterMs) or 0, 0, 45)
		if maxJ <= 0 then return 0 end
		return (rng:NextNumber(0, maxJ)) / 1000
	end

	local function computeT0PreElapsed(props)
		if type(props) ~= "table" then return 0 end
		local ts = props.T0 or props.T or props.Start or props.Now
		if type(ts) ~= "number" or ts < 1e6 then return 0 end
		local okSrv, srvNow = pcall(Workspace.GetServerTimeNow, Workspace)
		if okSrv and type(srvNow) == "number" then
			return math.clamp(srvNow - ts, 0, 0.30)
		end
		return 0
	end

	-- Find best-matching active ANIM threat by minimum |existingEta - targetDelay| (supports attacker OR body model!)
	local function findMatchingAnimThreat(attacker, bodyModel, targetDelay, withinSec, now)
		if not attacker and not bodyModel then return nil end
		local best, bestDiff = nil, withinSec or 1.35
		for _, th in pairs(ParryEngine.activeThreats) do
			if not th.triggered and not th.canceled
				and (th.attacker == attacker or (bodyModel and th.attacker == bodyModel))
			then
				local rem = (th.hitTime or now) - now
				local diff = targetDelay and math.abs(rem - targetDelay) or math.abs(rem)
				if diff <= bestDiff then
					best = th
					bestDiff = diff
				end
			end
		end
		return best
	end

	local function hasOtherImminentThreat(now, myPos, myVel)
		for _, th in pairs(ParryEngine.activeThreats) do
			if not th.canceled and not th.triggered and th.lastInBox then
				local eta = (th.hitTime or 999) - now
				if eta >= -0.02 and eta <= 0.24 then
					return true
				end
			end
		end
		if myPos then
			for _, proj in pairs(ParryEngine.activeProjectiles) do
				if not proj.triggered then
					local willHit, tEnter = HitboxMath.solveProjectileThreat(proj, myPos, myVel or Vector3.zero, now, 1.5)
					if willHit and tEnter <= 0.24 then
						return true
					end
				end
			end
		end
		return false
	end

	-- opts: { replId?, cancelByIdOnly?, cancelWindupOnly?, onlyTrack?, cancelTrackFollowups? }
	function ParryEngine.cancelAttackerThreats(attacker, replKey, reason, opts)
		local now = os.clock()
		local replId = opts and opts.replId
		local byIdOnly = opts and opts.cancelByIdOnly == true
		local windupOnly = opts and opts.cancelWindupOnly == true
		local onlyTrack = opts and opts.onlyTrack
		local cancelFollowups = opts and opts.cancelTrackFollowups == true

		if byIdOnly and replId == nil and not attacker then
			return
		end

		local canceledOurTarget = false
		for k, th in pairs(ParryEngine.activeThreats) do
			local match = false
			if onlyTrack then
				match = (th.track == onlyTrack)
			elseif byIdOnly and replId ~= nil then
				match = (th.replId == replId) and (replKey == nil or th.replKey == replKey)
			elseif windupOnly then
				match = (th.attacker == attacker) and (th.channel == "REPL_WINDUP") and (replKey == nil or th.replKey == replKey)
			elseif cancelFollowups then
				match = (th.attacker == attacker) and ((th.replKey == replKey) or (th.condFollowup == true and (th.hitIndex or 1) > 1))
			else
				match = (attacker ~= nil and th.attacker == attacker) and (replKey == nil or th.replKey == replKey)
				if (not match) and replId ~= nil and th.replId == replId and (replKey == nil or th.replKey == replKey) then
					match = true
				end
			end
			-- a swing that started together with the feint packet is the next one, not the feinted one
			if match and not (opts and opts.bornBefore and th.bornAt > opts.bornBefore) then
				if th.triggered and (now - (th.triggeredAt or 0)) <= 0.26 then
					canceledOurTarget = true
				end
				th.canceled = true
				ParryEngine.activeThreats[k] = nil
			end
		end

		if (not onlyTrack) and (not windupOnly) then
			for pk, proj in pairs(ParryEngine.activeProjectiles) do
				local match = false
				if replId ~= nil and proj.replId ~= nil then
					match = (proj.replId == replId) and (replKey == nil or proj.replKey == replKey)
				elseif byIdOnly then
					match = (replId ~= nil and proj.replId == replId)
				elseif replKey and attacker then
					match = (proj.attacker == attacker and proj.replKey == replKey)
				end
				if match then
					ParryEngine.activeProjectiles[pk] = nil
				end
			end
		end

		if canceledOurTarget and S.parry.cancelOnFeint and GameAdapter.ourBlockHeld then
			local _, myHrp = GameAdapter.getLocalCharacter()
			local myPos = myHrp and myHrp.Position or nil
			local myVel = myHrp and myHrp.AssemblyLinearVelocity or nil
			if not hasOtherImminentThreat(now, myPos, myVel) then
				GameAdapter.releaseBlock("feint_cancel")
				Telemetry.stats.feintCancel = Telemetry.stats.feintCancel + 1
				ParryEngine.lastHudSummary = ("Feint Cancel (%s)"):format(attacker and attacker.Name or "Enemy")
				pushLog({
					kind   = "FEINT_CANCEL",
					ev     = "FEINT_CANCEL",
					sample = "event",
					att    = attacker and attacker.Name or "?",
					src    = replKey or "Combat/Feint",
					note   = reason or "Attacker feinted; dropped guard",
				})
			end
		end
	end

	-- Cancel conditional follow-up hits (e.g. DivergentFist Hit #2) when Hit #1 is parried/blocked/whiffed
	local function cancelConditionalFollowups(attacker)
		if not attacker then return end
		for k, th in pairs(ParryEngine.activeThreats) do
			if th.attacker == attacker and th.condFollowup and (th.hitIndex or 1) > 1 then
				th.canceled = true
				ParryEngine.activeThreats[k] = nil
			end
		end
	end

	-- Register tracks from an Animator
	local function ingestAnimationTrack(model, track, now, forceReingest)
		if not track or not model or model == LocalPlayer.Character then return end
		local anim = track.Animation
		local rawId = anim and anim.AnimationId
		local numId = AnimCatalog.extractId(rawId)
		if not numId then return end

		-- 1. Counter-stance check: record active enemy counter & NEVER false-parry it
		local counterSpec = AnimCatalog.getCounterStance(numId)
		if counterSpec then
			ParryEngine.activeCounters[model] = now + (counterSpec.duration or 0.9)
			return
		end

		-- 2. Explicit non-threat filter
		if AnimCatalog.isNonThreat(numId) then
			return
		end

		local spec = AnimCatalog.getAttack(numId)
		-- Shots and beams land when they arrive, not at a point of the animation
		if not spec or not (spec.looped or spec.cat == "weapon_ranged" or spec.cat == "skill_ranged" or spec.cat == "skill_beam") then
			HitLearn.watch(model, track, numId)
		end
		local entityCat, allowed = ParryEngine.classifyEntity(model, spec ~= nil)
		if not allowed then return end

		if not spec then
			-- Suppress unknown animations triggered right alongside Bosses/Toji:Swap weapon draws
			local swapAt = engineState.lastTojiSwap[model]
			if swapAt and (now - swapAt) <= 0.30 then
				return
			end
			local prio = track.Priority
			local isAction = (prio == Enum.AnimationPriority.Action)
				or (prio == Enum.AnimationPriority.Action2)
				or (prio == Enum.AnimationPriority.Action3)
				or (prio == Enum.AnimationPriority.Action4)
			local clipLen = tonumber(track.Length) or 0
			local seen = HitLearn.hitTimes(numId)
			if not seen and (not isAction or clipLen < 0.26 or clipLen > 2.40) then
				return
			end
			local wName = tostring(model:GetAttribute("Weapon") or "Fist")
			-- Never pull 72-140st firearm range for unmapped animations (prevents weapon swaps triggering from 70st!)
			local wReach = AnimCatalog.WEAPON_REACH[wName] or 8.5
			spec = {
				src    = ("Dynamic:%s(%s)"):format(wName, numId),
				cat    = "dynamic_action",
				hitAt  = seen and seen[1] or math.clamp(clipLen * 0.42, 0.22, 0.54),
				len    = clipLen,
				reach  = wReach + 1.5,
				width  = 7.0,
				shape  = "lane",
				resp   = "parry",
			}
		end

		-- New real attack clip clears any expired/interrupted counter stance (so ripostes are NEVER deleted!)
		if ParryEngine.activeCounters[model] then
			ParryEngine.activeCounters[model] = nil
		end

		if (spec.cat == "skill_aoe" or spec.cat == "domain") and not S.parry.parryAoE then return end
		if (spec.cat == "weapon_ranged" or spec.cat == "skill_ranged" or spec.cat == "skill_beam") and not S.parry.parryProjectiles then
			return
		end

		local rawSpeed = math.abs(tonumber(track.Speed) or 1)
		local tPos     = tonumber(track.TimePosition) or 0
		-- Guard paused stance holds (e.g. NewShadow ShadowStance, or Glock/DualPistols paused while aiming for Weapons/Glock/Target)
		if rawSpeed < 0.05 then
			if spec.ignorePaused or spec.cat == "weapon_ranged" or track.Priority == Enum.AnimationPriority.Movement then
				return
			end
		end
		-- If a live Weapons/Glock/Target or Bow/Target LOCKON already owns this attacker's shot, skip duplicate ranged ANIM
		if spec.cat == "weapon_ranged" then
			local lockAt = engineState.lastLockonBy[model]
			if lockAt and (now - lockAt) <= 0.45 then
				return
			end
		end
		local speed = (rawSpeed >= 0.05) and rawSpeed or 1.0
		local runtimeUnparry = hasRuntimeUnparryable(model, nil)
		local scaleMult = getModelScaleFactor(model)

		-- Bind DidLoop once for looping attacks (e.g. FistStorm) so cycle 2+ re-arms immediately
		local isLooped = (spec.looped == true) or (track.Looped == true)
		if isLooped and not engineState.didLoopTracks[track] then
			engineState.didLoopTracks[track] = true
			pcall(function()
				regConn(track.DidLoop:Connect(function()
					if not isAliveEpoch() then return end
					local tNow = os.clock()
					engineState.triggeredTracks[track] = nil
					for _, th in pairs(ParryEngine.activeThreats) do
						if th.track == track then
							th.triggered = false
							th.triggeredAt = nil
							th.chanceChecked = false
							th.chancePassed = nil
							th.lastTrackPos = 0
						end
					end
					ingestAnimationTrack(model, track, tNow, true)
				end))
			end)
		end

		-- Spatial dedup: TenShadows_GreatSerpent:Emerge (79138643787628) vs attackerless Shadows:Erupt
		if numId == "79138643787628" then
			local serpRoot = GameAdapter.getModelRoot(model)
			local serpPos = serpRoot and serpRoot.Position or nil
			if serpPos then
				local lastE = engineState.lastSerpentErupt
				if lastE and (now - lastE.at) <= 0.48 and (lastE.pos - serpPos).Magnitude <= 14.0 then
					return
				end
				for _, th in pairs(ParryEngine.activeThreats) do
					if not th.canceled and th.replKey == "Abilities/Ten-Shadows/Shadows"
						and th.src and th.src:find("Erupt", 1, true)
						and th.origin and (th.origin - serpPos).Magnitude <= 14.0
					then
						if th.triggered and (now - (th.triggeredAt or 0)) <= 0.48 then
							return
						end
						-- Merge into single unified grab threat (prefer tighter ETA)
						local remE = computeTrackRemainingSec(tPos, spec.hitAt, speed, spec.slowFrom, spec.slowTo, spec.slowRate)
						if remE > 0 then
							th.hitTime = math.min(th.hitTime or (now + remE), now + remE)
						end
						th.attacker = model
						th.attName = model.Name
						th.animId = numId
						return
					end
				end
			end
		end

		local hitTimes = { spec.hitAt }
		if type(spec.multiHits) == "table" then
			for _, mh in ipairs(spec.multiHits) do
				hitTimes[#hitTimes + 1] = mh
			end
		end
		hitTimes = HitLearn.hitTimes(numId, hitTimes)

		local trigMap = (not isLooped) and engineState.triggeredTracks[track] or nil
		local trackUid = instUid(track)
		for hitIdx, hitAtPos in ipairs(hitTimes) do
			local key = "ANIM:" .. trackUid .. "#" .. tostring(hitIdx)
			if (not forceReingest) and trigMap and trigMap[hitIdx] then
				-- Never re-spawn an already-triggered non-looped track hit during 30ms track sweeps (fixes AirKick double-trigger!)
			elseif forceReingest or not ParryEngine.activeThreats[key] then
				local remSec = computeTrackRemainingSec(tPos, hitAtPos, speed, spec.slowFrom, spec.slowTo, spec.slowRate)
				if remSec >= -0.03 then
					local isGb = (spec.guardbreak == true) or (spec.gbHitIndex ~= nil and spec.gbHitIndex == hitIdx)
					ParryEngine.activeThreats[key] = {
						id                 = newThreatId(),
						key                = key,
						channel            = "ANIM",
						attacker           = model,
						attName            = model.Name,
						entityCat          = entityCat,
						track              = track,
						animId             = numId,
						hitIndex           = hitIdx,
						hitAtTrack         = hitAtPos,
						lastTrackPos       = tPos,
						slowFrom           = spec.slowFrom,
						slowTo             = spec.slowTo,
						slowRate           = spec.slowRate,
						looped             = (spec.looped == true) or (track.Looped == true),
						condFollowup       = spec.condFollowup == true,
						aerialDive         = spec.aerialDive == true,
						hitTime            = now + remSec,
						bornAt             = now,
						src                = hitIdx > 1 and (spec.src .. "#H" .. hitIdx) or spec.src,
						cat                = spec.cat,
						reach              = HitLearn.reach(numId, (spec.reach or 8.5) * scaleMult),
						width              = (spec.width or 7.0) * math.max(1.0, scaleMult * 0.85),
						maxDy              = (scaleMult > 1.2) and (14.0 * scaleMult) or nil,
						shape              = spec.shape or "lane",
						resp               = runtimeUnparry and "dodge" or (spec.resp or "parry"),
						unparryable        = (spec.unparryable == true) or runtimeUnparry,
						blockBypass        = (spec.blockBypass == true) or runtimeUnparry,
						guardbreak         = isGb,
						isGrab             = spec.isGrab == true,
						preferLateral      = spec.preferLateral == true,
						deferProjectile    = spec.deferProjectile == true,
						deferFarProjectile = spec.deferFarProjectile == true,
						jitterSec          = sampleJitterSec(),
					}
				end
			end
		end
	end

	parry.newThreatId = newThreatId
	parry.sampleJitterSec = sampleJitterSec
	parry.computeT0PreElapsed = computeT0PreElapsed
	parry.findMatchingAnimThreat = findMatchingAnimThreat
	parry.cancelConditionalFollowups = cancelConditionalFollowups
	parry.ingestAnimationTrack = ingestAnimationTrack
end
