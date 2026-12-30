-- Decides each frame: parry, block, dodge or wait.
return function(ctx)
	local Guard = require("../decide/guard")
	local parry = ctx.parry
	local AC_LIMITS = ctx.AC_LIMITS
	local S = ctx.S
	local ParryEngine = parry.ParryEngine
	local GameAdapter = ctx.GameAdapter
	local AnimCatalog = ctx.AnimCatalog
	local HitboxMath = ctx.HitboxMath
	local Telemetry = parry.Telemetry
	local rng = parry.rng
	local engineState = parry.engineState
	local round1 = parry.round1
	local roundMs = parry.roundMs
	local pushLog = parry.pushLog
	local recordSkip = parry.recordSkip
	local npcIsAfterMe = parry.npcIsAfterMe
	local isAttackerIncapacitated = parry.isAttackerIncapacitated
	local computeTrackRemainingSec = parry.computeTrackRemainingSec
	local ingestAnimationTrack = parry.ingestAnimationTrack
	local findAnimatorsInModel = parry.findAnimatorsInModel
	local detachEntity = parry.detachEntity

	-- ========================================================================
	-- PER-FRAME EVALUATION & EXECUTION LOOP
	-- ========================================================================
	local function isFromNpc(attacker)
		if not attacker then return false end
		local kind = ParryEngine.classifyEntity(attacker)
		return kind == "curse" or kind == "npc" or kind == "shikigami"
	end

	local function executeDefense(action, candidate, defState, fallbackNote, pingCompSec, windowSec, effParryWin, now)
		local ref = candidate.ref
		if not ref.chanceChecked then
			ref.chanceChecked = true
			local pct = math.clamp(tonumber(S.parry.parryChance) or 100, 1, 100)
			ref.chancePassed = (pct >= 100) or (rng:NextInteger(1, 100) <= pct)
			if not ref.chancePassed then
				recordSkip("ParryChance roll skipped", {
					threatId = ref.id,
					att      = ref.attName,
					src      = ref.src,
					dist     = round1(candidate.dist),
					etaMs    = roundMs(candidate.eta),
				})
				return false, "chance_skip"
			end
		elseif not ref.chancePassed then
			return false, "chance_skip"
		end

		local fired, status = false, nil
		local needFeint = (defState.swinging == true) and ((now - (GameAdapter.lastFeintFireAt or 0)) >= 0.24)
		if action == "Parry" or action == "Block" then
			local isGuardOnly = (action == "Block")
			-- Hold guard across server-remaining ETA + HitLength (0.08s) + tick margin (avoid high-ping over-holding!)
			local adjPing = math.max(0, (pingCompSec or 0) - math.min(ref.t0CompSec or 0, (pingCompSec or 0) * 0.55))
			local serverRem = math.max(0, (tonumber(candidate.eta) or 0) - adjPing * 0.5)
			local dynHold = serverRem + (isGuardOnly and 0.185 or 0.160)
			local maxCap = isGuardOnly and 0.50 or math.clamp((effParryWin or 0.25) + 0.09, 0.34, 0.46)
			local holdSec = math.clamp(math.max(dynHold, (tonumber(S.parry.holdMs) or 195) / 1000), 0.16, maxCap)
			-- These land over a long span (charged punch 0.10 to 0.40 s, sprint slash 0.20 to 0.49 s): keep guarding
			local longHit = ref.src == "Combat:ChargedPunch:Ready" or tostring(ref.src):find(":RunAttack$") ~= nil
			if longHit then holdSec = 0.46 end
			fired, status = GameAdapter.pressBlock(holdSec, needFeint, {
				blockBypass = ref.blockBypass == true,
				guardOnly   = isGuardOnly,
				maxHold     = longHit and holdSec or nil,
				wasSwinging = defState.swinging == true,
				hitEta      = candidate.eta,
				effParryWin = effParryWin,
			})
			-- Only a clean guard can prove that guarding does nothing: lag and bad angles look the same
			if fired and (status == "raised" or status == "guard_raised") then
				local clean = candidate.facing ~= false and not ref.blockBypass and not ref.guardbreak
					and not defState.stunned and candidate.eta >= pingCompSec and ctx.getPingMs() < 250
				ctx.Character.guardMemory:pressed(clean, now + candidate.eta, now)
			end
			if fired then
				ref.triggered = true
				ref.triggeredAt = now
				if ref.track and not ref.looped then
					local tm = engineState.triggeredTracks[ref.track]
					if not tm then tm = {}; engineState.triggeredTracks[ref.track] = tm end
					tm[ref.hitIndex or 1] = true
				end
				if ref.attacker then
					engineState.lastTriggeredBy[ref.attacker] = {
						at      = now,
						hitTime = ref.hitTime or now,
						replKey = ref.replKey,
						src     = ref.src,
					}
				end
				Telemetry.stats.defBlock = Telemetry.stats.defBlock + 1
				local seq = pushLog({
					kind          = "DEF_BLK",
					ev            = "DEF_BLK",
					stage         = "requested",
					sample        = "beforeAction",
					plannedAction = "Block",
					note          = fallbackNote or status or "Parry",
					threatId      = ref.id,
					att           = ref.attName,
					src           = ref.src,
					hb            = ref.channel or "ANIM",
					animId        = ref.animId or "-",
					hitIndex      = ref.hitIndex or 1,
					dist          = round1(candidate.dist),
					facingDeg     = math.floor((candidate.facingDeg or 0) + 0.5),
					etaMs         = roundMs(candidate.eta),
					windowMs      = roundMs(windowSec),
					pingCompMs    = roundMs(pingCompSec),
					leadMs        = tonumber(S.parry.leadMs) or 18,
					range         = round1(ref.reach or ref.maxRange or 0),
					width         = round1(ref.width or ((ref.radius or 0) * 2)),
					shape         = ref.shape or "projectile",
					unblockable   = ref.unparryable or nil,
					state         = {
						hpPct     = defState.hpPct,
						posture   = defState.posture,
						weapon    = defState.weapon,
						moveSpeed = defState.moveSpeed,
						swinging  = defState.swinging,
					},
				})
				ParryEngine.lastAction = {
					seq      = seq,
					kind     = "DEF_BLK",
					threatId = ref.id,
					attName  = ref.attName,
					src      = ref.src,
					clk      = now,
				}
				ParryEngine.lastHudSummary = ("PARRY -> %s (%dms)"):format(tostring(ref.src), roundMs(candidate.eta))
				if S.parry.notifyResponse then
					ctx.notify("Auto Parry", ("Parrying %s (%s)"):format(tostring(ref.src), tostring(ref.attName)), 1.4)
				end
			end
		elseif action == "Dodge" then
			local rollDirArg = (ref.shape == "circle") and nil or candidate.dir
			local dirKey = GameAdapter.solveRollDirection(candidate.origin, rollDirArg, ref.preferLateral)
			fired, status = GameAdapter.fireDodge(dirKey, needFeint, { hitEta = candidate.eta, wasSwinging = defState.swinging == true })
			if fired then
				ref.triggered = true
				ref.triggeredAt = now
				if ref.track and not ref.looped then
					local tm = engineState.triggeredTracks[ref.track]
					if not tm then tm = {}; engineState.triggeredTracks[ref.track] = tm end
					tm[ref.hitIndex or 1] = true
				end
				if ref.attacker then
					engineState.lastTriggeredBy[ref.attacker] = {
						at      = now,
						hitTime = ref.hitTime or now,
						replKey = ref.replKey,
						src     = ref.src,
					}
				end
				if candidate.origin and (ref.animId == "79138643787628"
					or (ref.replKey == "Abilities/Ten-Shadows/Shadows" and ref.src and ref.src:find("Erupt", 1, true)))
				then
					engineState.lastSerpentErupt = { pos = candidate.origin, at = now, hitTime = ref.hitTime or now }
				end
				Telemetry.stats.defDodge = Telemetry.stats.defDodge + 1
				local seq = pushLog({
					kind          = "DEF_DDG",
					ev            = "DEF_DDG",
					stage         = "requested",
					sample        = "beforeAction",
					plannedAction = "Dodge",
					rollDir       = tostring(status),
					fallback      = fallbackNote,
					note          = "Dodge (" .. tostring(status) .. ")",
					threatId      = ref.id,
					att           = ref.attName,
					src           = ref.src,
					hb            = ref.channel or "PROJECTILE",
					animId        = ref.animId or "-",
					hitIndex      = ref.hitIndex or 1,
					dist          = round1(candidate.dist),
					facingDeg     = math.floor((candidate.facingDeg or 0) + 0.5),
					etaMs         = roundMs(candidate.eta),
					windowMs      = roundMs(windowSec),
					pingCompMs    = roundMs(pingCompSec),
					leadMs        = tonumber(S.parry.leadMs) or 18,
					unblockable   = ref.unparryable or nil,
					state         = {
						hpPct     = defState.hpPct,
						posture   = defState.posture,
						weapon    = defState.weapon,
						moveSpeed = defState.moveSpeed,
						swinging  = defState.swinging,
					},
				})
				ParryEngine.lastAction = {
					seq      = seq,
					kind     = "DEF_DDG",
					threatId = ref.id,
					attName  = ref.attName,
					src      = ref.src,
					clk      = now,
				}
				ParryEngine.lastHudSummary = ("DODGE [%s] -> %s"):format(tostring(status), tostring(ref.src))
				if S.parry.notifyResponse then
					ctx.notify("Auto Dodge", ("Rolled [%s] vs %s"):format(tostring(status), tostring(ref.src)), 1.4)
				end
			end
		end
		return fired, status
	end

	-- Point we must look at right now for the guard to cover the next hit, or nil
	function ParryEngine.getFacePoint()
		local face = ParryEngine.face
		if not face or os.clock() > face.till then return nil end
		local root = face.attacker and GameAdapter.getModelRoot(face.attacker)
		return root and root.Position or face.origin
	end

	local function turnToThreat(myHrp)
		local point = ParryEngine.getFacePoint()
		local hum = myHrp.Parent:FindFirstChildOfClass("Humanoid")
		if not point then
			if engineState.heldRotation then
				engineState.heldRotation = nil
				if hum then hum.AutoRotate = true end
			end
			return
		end
		-- running turns the body back toward the move direction every frame
		if hum and hum.AutoRotate then
			hum.AutoRotate = false
			engineState.heldRotation = true
		end
		local flat = Vector3.new(point.X - myHrp.Position.X, 0, point.Z - myHrp.Position.Z)
		if flat.Magnitude < 0.5 or flat.Unit:Dot(myHrp.CFrame.LookVector) > 0.94 then return end
		myHrp.CFrame = CFrame.lookAt(myHrp.Position, myHrp.Position + flat)
	end

	local function stepEngine()
		local now = os.clock()
		local rawDt = math.clamp(now - engineState.lastStepClock, 0.001, 0.25)
		local frameDt = math.min(rawDt, 0.05)
		engineState.lastStepClock = now
		engineState.lagDt = (engineState.lagDt or 0.016) * 0.78 + math.min(rawDt, 0.085) * 0.22

		local effParryWin, _, hasPerfectParry = GameAdapter.getEffectiveParryWindows()

		-- Release expired virtual block cleanly ONLY if no safe parryable follow-up lands inside our parry window
		if GameAdapter.ourBlockHeld and now >= GameAdapter.ourBlockReleaseAt then
			local keepForFollowup = false
			if S.parry.enabled and not ctx.StaffPaused then
				local heldAge = now - GameAdapter.ourBlockDownAt
				for _, th in pairs(ParryEngine.activeThreats) do
					if not th.triggered and not th.canceled and th.lastInBox
						and (not th.unparryable) and (not th.blockBypass) and (not th.isGrab)
					then
						local rem = (th.hitTime or 999) - now
						if rem >= -0.02 and rem <= 0.12 and (heldAge + math.max(rem, 0)) < (effParryWin - 0.045) then
							keepForFollowup = true
							break
						end
					end
				end
			end
			if not keepForFollowup then
				GameAdapter.releaseBlock("hold_complete")
			end
		end

		local myChar, myHrp = GameAdapter.getLocalCharacter()
		if not myChar or not myHrp then
			if S.parry.showHitboxes then pcall(HitboxMath.clearVisualizer) end
			return
		end

		local myPos = myHrp.Position
		local myVel = myHrp.AssemblyLinearVelocity
		-- The server judges a hit by where it last heard we were, about 0.1 s behind our screen
		local trail = engineState.posTrail
		trail[#trail + 1] = { at = now, pos = myPos }
		while trail[2] and now - trail[2].at >= 0.10 do table.remove(trail, 1) end
		local serverPos = trail[1].pos

		if ctx.StaffPaused or (not S.parry.enabled and not S.parry.showHitboxes) then
			if S.parry.showHitboxes then pcall(HitboxMath.clearVisualizer) end
			if not S.parry.enabled then -- switched off while looking at an attack
				ParryEngine.face = nil
				turnToThreat(myHrp)
			end
			return
		end

		local scanRadius = math.max((tonumber(S.parry.range) or 52) + 35, 95)

		-- Periodic track sweep (30ms) + lazy multi-Animator rebind for late Beast children or replaced Animators
		if (now - engineState.lastTrackSweepAt) >= 0.030 then
			engineState.lastTrackSweepAt = now
			for model, rec in pairs(ParryEngine.watchedEntities) do
				if not model.Parent or model == myChar then
					detachEntity(model)
				else
					local beastChild = model:FindFirstChild("Beast")
					if beastChild and beastChild:IsA("Model") and rec.watchNestedBeast and not rec.watchedContainers[beastChild] then
						rec.watchNestedBeast(beastChild)
					end
					if (not rec.animator or not rec.animator.Parent) and rec.bindAnimator then
						for _, found in ipairs(findAnimatorsInModel(model)) do
							rec.bindAnimator(found)
						end
					end
					local hrp = GameAdapter.getModelRoot(model)
					if hrp and (hrp.Position - myPos).Magnitude <= scanRadius and not isAttackerIncapacitated(model) then
						for animator in pairs(rec.animators) do
							if not animator or not animator.Parent then
								rec.animators[animator] = nil
							else
								local okT, tracks = pcall(animator.GetPlayingAnimationTracks, animator)
								if okT and type(tracks) == "table" then
									for _, tr in ipairs(tracks) do
										ingestAnimationTrack(model, tr, now, false)
									end
								end
							end
						end
					end
				end
			end
		end

		local pingMs = ctx.getPingMs()
		local parryTrigSec, dodgeTrigSec, pingCompSec = ParryEngine.computeTriggerWindows(effParryWin, pingMs, S.parry, hasPerfectParry, engineState.lagDt)
		local extraPad = tonumber(S.parry.extraRange) or 2.2

		turnToThreat(myHrp)
		table.clear(ParryEngine.visualThreats)
		local candidates = engineState.candidates
		table.clear(candidates)

		-- 1. Evaluate active melee / lockon / AoE / beam threats
		for k, th in pairs(ParryEngine.activeThreats) do
			local att = th.attacker
			if th.canceled or (att and (att == myChar or isAttackerIncapacitated(att))) then
				ParryEngine.activeThreats[k] = nil
			else
				local skipPaused = false
				if th.track then
					local weightNow = tonumber(th.track.WeightCurrent) or 1
					local weightTgt = tonumber(th.track.WeightTarget) or 1
					local fadedOut = (weightNow <= 0.01) and (weightTgt <= 0.01) and ((now - th.bornAt) >= 0.08)
					if not th.track.IsPlaying or fadedOut then
						-- Only treat as feint if clip genuinely stopped BEFORE hitAtTrack (never on natural finish or Repl-locked threats!)
						if (not th.hitTimeLockedByRepl) and ((th.lastTrackPos or 0) < (th.hitAtTrack - 0.07)) and (((th.hitTime or now) - now) > 0.05) then
							ParryEngine.cancelAttackerThreats(att, nil, "Track stopped before hitAt", { onlyTrack = th.track })
						end
						ParryEngine.activeThreats[k] = nil
						th = nil
					else
						local rawSpd = math.abs(tonumber(th.track.Speed) or 1)
						local tPos = tonumber(th.track.TimePosition) or 0
						if rawSpd < 0.05 and (not th.hitTimeLockedByRepl) and (not th.lockedOnMe) then
							skipPaused = true
						elseif rawSpd >= 0.05 then
							-- Detect looped clip wrap so cycle 2+ re-arms cleanly
							if (th.looped or th.track.Looped) and tPos < ((th.lastTrackPos or 0) - 0.12) then
								th.triggered = false
								th.triggeredAt = nil
								th.chanceChecked = false
								th.chancePassed = nil
							end
							th.lastTrackPos = tPos
							if not th.hitTimeLockedByRepl then
								local rem = computeTrackRemainingSec(tPos, th.hitAtTrack, rawSpd, th.slowFrom, th.slowTo, th.slowRate)
								th.hitTime = now + rem
							end
						end
					end
				end

				if th and not skipPaused then
					local eta = (th.hitTime or now) - now
					if eta < -0.055 then
						if not th.triggered and not (th.chanceChecked and not th.chancePassed) then
							local closeEnough = (th.lastDist or 999) <= ((th.reach or 9) + 12)
							local skipReason = "Outside predicted hitbox"
							if th.lastInBox then
								skipReason = th.lastGateReason
									and ("Expired inside hitbox (" .. tostring(th.lastGateReason) .. ")")
									or "Expired inside hitbox"
							end
							recordSkip(skipReason, closeEnough and {
								threatId = th.id,
								att      = th.attName,
								src      = th.src,
								hb       = th.channel,
								dist     = round1(th.lastDist or 999),
								etaMs    = roundMs(eta),
								range    = round1(th.reach or 0),
								shape    = th.shape,
							} or nil)
						end
						ParryEngine.activeThreats[k] = nil
					else
						local attHrp = att and GameAdapter.getModelRoot(att)
						local origin = th.origin or (attHrp and attHrp.Position)
						local dir    = th.dir or (attHrp and attHrp.CFrame.LookVector) or Vector3.new(0, 0, -1)
						local attVel = attHrp and not th.origin and attHrp.AssemblyLinearVelocity or Vector3.zero
						th.turnsToMe = not th.origin and npcIsAfterMe(att)
						if att and now < (ParryEngine.burningBladeUntil[att] or 0) then th.blockBypass = true end

						if origin then
							local curDist = (myPos - origin).Magnitude
							local inBox, facingDeg = false, 0

							if th.lockedOnMe then
								inBox = curDist <= math.max((th.reach or 16) + extraPad + 4, 22)
							elseif th.shape == "lockon" then
								inBox = curDist <= (th.reach or 140) + extraPad
							elseif th.deferProjectile and curDist > 10 then
								inBox = false
							elseif th.deferFarProjectile and curDist > math.min(th.reach or 18, 22) then
								inBox = false
							elseif curDist <= math.max(tonumber(S.parry.range) or 52, (th.reach or 9) + 18) then
								inBox, curDist, facingDeg = HitboxMath.evaluateMeleeOrBeam(
									origin, dir, attVel, myPos, myVel, math.max(eta, 0), th, extraPad
								)
								if not inBox and (serverPos - myPos).Magnitude > 1.5 then
									inBox = HitboxMath.evaluateMeleeOrBeam(origin, dir, attVel, serverPos, Vector3.zero, 0, th, extraPad)
								end
							end

							th.lastDist = curDist
							th.lastInBox = inBox

							if S.parry.showHitboxes and curDist <= 95 then
								ParryEngine.visualThreats[#ParryEngine.visualThreats + 1] = {
									origin      = origin,
									dir         = dir,
									reach       = (th.reach or 9) + extraPad,
									width       = (th.width or 7) + extraPad * 0.75,
									shape       = th.shape,
									unparryable = th.unparryable,
									triggered   = th.triggered,
								}
							end

							if inBox and not th.triggered and not (th.chanceChecked and not th.chancePassed) and eta >= -0.042 then
								candidates[#candidates + 1] = {
									ref       = th,
									eta       = eta,
									effEta    = eta + (th.jitterSec or 0),
									dist      = curDist,
									facingDeg = facingDeg,
									origin    = origin,
									dir       = dir,
								}
							end
						end
					end
				end
			end
		end

		-- 2. Evaluate active 3D moving projectiles
		for pId, proj in pairs(ParryEngine.activeProjectiles) do
			if now > proj.expireAt or (proj.triggered and (now - (proj.triggeredAt or 0)) > 0.35) then
				ParryEngine.activeProjectiles[pId] = nil
			else
				-- dt-scaled homing steering with maxRange decrement (never infinite range!)
				if proj.homing and proj.homingTarget == myChar and now >= proj.bornAt then
					local el = math.max(0, now - proj.bornAt)
					local curP, tr = HitboxMath.getProjectilePos(proj, el)
					local toMe = myPos - curP
					if toMe.Magnitude > 1.0 then
						local alpha = math.clamp(frameDt * 6.5, 0.03, 0.35)
						proj.origin = curP
						proj.maxRange = math.max(2, proj.maxRange - tr)
						proj.dir = (proj.dir * (1 - alpha) + toMe.Unit * alpha).Unit
						proj.bornAt = now
					end
				end

				local willHit, tEnter, closestSep = HitboxMath.solveProjectileThreat(proj, myPos, myVel, now, extraPad * 0.6)
				local curPos = HitboxMath.getProjectilePos(proj, math.max(0, now - proj.bornAt))

				if S.parry.showHitboxes and (curPos - myPos).Magnitude <= 140 then
					ParryEngine.visualThreats[#ParryEngine.visualThreats + 1] = {
						curPos      = curPos,
						dir         = proj.dir,
						reach       = math.max((proj.radius or 4.5) * 2.2, 7),
						width       = (proj.radius or 4.5) * 2,
						shape       = "lane",
						keepPitch   = true,
						unparryable = proj.unparryable,
						triggered   = proj.triggered,
					}
				end

				if tEnter < 0 and not willHit then
					if not proj.triggered and closestSep <= 18 then
						recordSkip("Projectile passed outside radius", {
							threatId = proj.id,
							att      = proj.attName,
							src      = proj.src,
							hb       = "PROJECTILE",
							dist     = round1(closestSep),
						})
					end
					ParryEngine.activeProjectiles[pId] = nil
				elseif willHit and not proj.triggered and not (proj.chanceChecked and not proj.chancePassed) and tEnter >= -0.042 then
					candidates[#candidates + 1] = {
						ref       = proj,
						eta       = tEnter,
						effEta    = tEnter + (proj.jitterSec or 0),
						dist      = (curPos - myPos).Magnitude,
						facingDeg = 0,
						origin    = curPos,
						dir       = proj.dir,
					}
				end
			end
		end

		-- 3. Evaluate all eligible candidates sorted by earliest effEta (prevents starvation & ParryChance deadlock!)
		if #candidates > 1 then
			table.sort(candidates, function(a, b) return a.effEta < b.effEta end)
		end

		if S.parry.enabled and #candidates > 0 then
			local defState = GameAdapter.getDefenseState()
			local profile = ctx.Character.profile()
			local preFeintLead = math.clamp((pingMs / 1000) + 0.055, 0.115, 0.21)
			local feintWaitFloor = math.max(0.055, pingCompSec * 0.78)
			local turning = false
			for i = 1, #candidates do
				local bestCandidate = candidates[i]
				local ref = bestCandidate.ref
				-- During our own cast: dodge, or guard once it ends. Against players nothing changes
				local canGuard = profile.canGuard and not (defState.casting and isFromNpc(ref.attacker))
				local threat, usable = Guard.adapt(ref, defState, profile.guard, canGuard)
				local action, fallbackNote = ParryEngine.chooseAction(threat, usable, S.parry, bestCandidate.eta, effParryWin)
				-- Verified live v1328 (facingRule = "front_cone"): holding F while facing away takes full unblocked damage;
				-- if the threat origin is outside our front guard cone and Dodge is available, route cleanly to Dodge.
				if (action == "Parry" or action == "Block") and bestCandidate.origin and myHrp then
					local toThreat = Vector3.new(bestCandidate.origin.X - myPos.X, 0, bestCandidate.origin.Z - myPos.Z)
					local myFlatLook = Vector3.new(myHrp.CFrame.LookVector.X, 0, myHrp.CFrame.LookVector.Z)
					if toThreat.Magnitude > 1.5 and myFlatLook.Magnitude > 0.01 then
						local cosAngle = myFlatLook.Unit:Dot(toThreat.Unit)
						local minCos = (AC_LIMITS.guard and AC_LIMITS.guard.facingConeCos) or 0.4226
						if cosAngle < minCos then
							bestCandidate.facing = false
							if S.parry.autoFace then
								fallbackNote = fallbackNote or "turning"
							elseif defState.canDodge and (S.parry.mode or "Smart (Parry+Dodge)") ~= "Parry Only" then
								action = "Dodge"
								fallbackNote = "facing_away_dodge"
							end
						end
					end
				end
				if action then
					local baseWin = (action == "Dodge") and dodgeTrigSec or ((action == "Block") and (parryTrigSec + 0.045) or parryTrigSec)
					-- Subtract already-applied T0 downlink compensation so T0 threats never double-compensate!
					local t0Adj = math.min(ref.t0CompSec or 0, pingCompSec * 0.55)
					local winSec = math.max(0.045, baseWin - t0Adj)
					-- The turn needs one ping to reach the server, like the press, plus a few frames
					if action ~= "Dodge" and S.parry.autoFace and not turning and bestCandidate.eta <= winSec + 0.10 then
						turning = true
						ParryEngine.face = { attacker = ref.attacker, origin = bestCandidate.origin, till = now + bestCandidate.eta + 0.05 }
						turnToThreat(myHrp)
					end
					-- Layer A Proactive Pre-Feint: cancel own M1 swing ~115-210ms BEFORE trigger window so server clears Swing first!
					if defState.swinging and S.parry.feintOwnSwing and bestCandidate.effEta <= (winSec + preFeintLead) and bestCandidate.eta >= -0.02 then
						if (now - (GameAdapter.lastFeintFireAt or 0)) >= 0.24 then
							GameAdapter.tapFeint()
						end
					end
					-- ArenaLab v7 + live v1328 server_hit late-floor guard: do not burn whiff cooldown on an already-past hit
					-- when our block isn't held and ping makes server arrival impossible.
					if (action == "Parry" or action == "Block") and (not GameAdapter.ourBlockHeld) and bestCandidate.eta < -0.008 and pingMs >= 50 then
						ref.lastGateReason = "late_floor_skip"
					elseif bestCandidate.effEta <= winSec and bestCandidate.eta >= -0.042 then
						-- Wait briefly for in-flight Feint to replicate Swing=nil instead of burning a 0ms server-dropped Block/Dash
						if defState.swinging and S.parry.feintOwnSwing and (now - (GameAdapter.lastFeintFireAt or 0)) < 0.112 and bestCandidate.eta > feintWaitFloor then
							ref.lastGateReason = "feint_wait"
							break
						end
						local fired, reason = executeDefense(action, bestCandidate, defState, fallbackNote, pingCompSec, winSec, effParryWin, now)
						if fired then
							break
						elseif reason == "chance_skip" then
							ref.lastGateReason = "chance_skip"
						else
							ref.lastGateReason = reason or "adapter_busy"
							if reason == "refresh_drop" or reason == "dodge_drop_block" or reason == "flood_guard" then
								break
							end
						end
					end
				elseif ref then
					ref.lastGateReason = fallbackNote or (defState and defState.reason) or "gated"
					-- Never sit holding a stale static Block into a grab when Parry is on CD!
					if GameAdapter.ourBlockHeld and (ref.unparryable or ref.isGrab)
						and (not defState.canParry) and bestCandidate.eta <= (parryTrigSec + 0.04) and bestCandidate.eta >= -0.02
					then
						local heldAge = now - GameAdapter.ourBlockDownAt
						if heldAge >= (effParryWin - 0.045) then
							GameAdapter.releaseBlock("avoid_guardbreak")
						end
					end
				end
			end
		elseif (not S.parry.enabled) and #candidates > 0 then
			candidates[1].ref.lastGateReason = "ap_off"
		end

		local profile = ctx.Character.profile()
		local hitsToBreak = (profile.canGuard and not profile.fragile) and 2 or 1
		-- Burst works through stun and nothing lands during it (28.9 s cooldown, live v1328). Use it on the second
		-- hit of a chain, a broken guard, or when a parried punch left us stunned with another hit coming.
		-- The first hit is reason enough for a character that is fragile or can't guard
		if S.parry.enabled and S.parry.comboBreaker and now - (engineState.lastBurstAt or 0) > 0.5
			and GameAdapter.getDefenseState().stunned
			and ((engineState.comboHits or 0) >= hitsToBreak and now - engineState.lastHitAt < 0.6
				or candidates[1] and candidates[1].eta > 0.06 and candidates[1].eta < 0.6)
		then
			engineState.lastBurstAt = now
			if GameAdapter.fireHotbarMove("Burst") then
				engineState.comboHits = 0
				pushLog({ kind = "BURST", ev = "BURST", note = "Combo breaker" })
			end
		end

		-- 4. Render 3D Hitbox Visualizer inside pcall so visuals can NEVER disrupt combat defense
		if S.parry.showHitboxes then
			if #ParryEngine.visualThreats == 0 then
				for model in pairs(ParryEngine.watchedEntities) do
					if model and model.Parent and not isAttackerIncapacitated(model) then
						local _, allowed = ParryEngine.classifyEntity(model)
						if allowed then
							local root = GameAdapter.getModelRoot(model)
							if root and (root.Position - myPos).Magnitude <= 34 then
								local wName = tostring(model:GetAttribute("Weapon") or "Fist")
								local wReach = AnimCatalog.WEAPON_REACH[wName] or AnimCatalog.WEAPON_RANGE[wName] or 8.0
								ParryEngine.visualThreats[#ParryEngine.visualThreats + 1] = {
									origin      = root.Position,
									dir         = root.CFrame.LookVector,
									reach       = wReach + extraPad,
									width       = 6.8,
									shape       = "lane",
									idlePreview = true,
								}
								if #ParryEngine.visualThreats >= 5 then break end
							end
						end
					end
				end
			end
			pcall(HitboxMath.renderThreats, ParryEngine.visualThreats, myHrp)
		end
	end

	parry.stepEngine = stepEngine
end
