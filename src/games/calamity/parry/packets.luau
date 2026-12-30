-- Turns the game's visual packets into threats.
-- Over 800 lines: moved verbatim by the split (ARC-5 exception).
return function(ctx)
	local parry = ctx.parry
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S
	local ParryEngine = parry.ParryEngine
	local GameAdapter = ctx.GameAdapter
	local AnimCatalog = ctx.AnimCatalog
	local ReplicatorCatalog = ctx.ReplicatorCatalog
	local HitboxMath = ctx.HitboxMath
	local HitLearn = ctx.HitLearn
	local Telemetry = parry.Telemetry
	local engineState = parry.engineState
	local instUid = parry.instUid
	local round1 = parry.round1
	local roundMs = parry.roundMs
	local pushLog = parry.pushLog
	local npcIsAfterMe = parry.npcIsAfterMe
	local hasRuntimeUnparryable = parry.hasRuntimeUnparryable
	local newThreatId = parry.newThreatId
	local sampleJitterSec = parry.sampleJitterSec
	local computeT0PreElapsed = parry.computeT0PreElapsed
	local findMatchingAnimThreat = parry.findMatchingAnimThreat
	local cancelConditionalFollowups = parry.cancelConditionalFollowups
	local getLiveDomainRadius = parry.getLiveDomainRadius

	-- ========================================================================
	-- VISUALPACKET & COMBATFEEDBACK LISTENERS (Channel B + Outcomes)
	-- ========================================================================
	local function extractOriginAndDir(props, attacker, bodyModel, myPos)
		local attRoot = (bodyModel and GameAdapter.getModelRoot(bodyModel))
			or (attacker and GameAdapter.getModelRoot(attacker))
		-- If attacker has an active RikaSoloBody, prefer RikaSoloBody root for Rika packets
		if (not bodyModel) and attacker then
			local soloVal = attacker:FindFirstChild("RikaSoloBody")
			if soloVal and soloVal:IsA("ObjectValue") and soloVal.Value and soloVal.Value:IsA("Model") then
				-- caller passes useSoloRoot if needed via origin override
			end
		end

		local origin, live = nil, false
		for _, k in ipairs({ "Origin", "From", "Start", "Muzzle", "At", "Position", "Center", "Spot", "C" }) do
			local v = props[k]
			if typeof(v) == "Vector3" then
				origin = v
				break
			elseif typeof(v) == "CFrame" then
				origin = v.Position
				break
			elseif typeof(v) == "Instance" and v:IsA("BasePart") then
				origin = v.Position
				break
			end
		end
		if not origin and typeof(props.CFrame) == "CFrame" then
			origin = props.CFrame.Position
		end
		if not origin and attRoot then
			origin = attRoot.Position
			-- the packet names no place, so the attack starts wherever the attacker is by then
			live = attacker ~= nil and attRoot == GameAdapter.getModelRoot(attacker)
		end

		local dir = nil
		local inferredSpeed = nil
		for _, k in ipairs({ "Direction", "Dir", "Look", "Normal", "Way" }) do
			local v = props[k]
			if typeof(v) == "Vector3" and v.Magnitude > 1e-3 then
				dir = v.Unit
				break
			end
		end
		if not dir and typeof(props.Velocity) == "Vector3" and props.Velocity.Magnitude > 1e-3 then
			inferredSpeed = props.Velocity.Magnitude
			dir = props.Velocity.Unit
		end
		if not dir then
			for _, k in ipairs({ "To", "Strike", "Goal", "End", "HitPos", "Aim" }) do
				local v = props[k]
				if typeof(v) == "Vector3" and origin and (v - origin).Magnitude > 0.2 then
					dir = (v - origin).Unit
					break
				end
			end
		end
		if not dir then
			local targ = props.Victim or props.Target
			if typeof(targ) == "Vector3" and origin and (targ - origin).Magnitude > 0.2 then
				dir = (targ - origin).Unit
			elseif typeof(targ) == "Instance" then
				local part = GameAdapter.getModelRoot(targ)
				if part and origin and (part.Position - origin).Magnitude > 0.2 then
					dir = (part.Position - origin).Unit
				end
			end
		end
		if not dir and typeof(props.CFrame) == "CFrame" then
			dir = props.CFrame.LookVector
		end
		live = live and dir == nil
		if not dir and attRoot then
			dir = attRoot.CFrame.LookVector
		end
		if not dir and origin and myPos and (myPos - origin).Magnitude > 0.2 then
			dir = (myPos - origin).Unit
		end
		return origin, dir, inferredSpeed, live
	end

	local function captureForensicSnapshot(myPos)
		local snap = { nearbyAnims = {}, recentPackets = {} }
		if myPos then
			for model, rec in pairs(ParryEngine.watchedEntities) do
				if model and model.Parent and rec.animators then
					local root = GameAdapter.getModelRoot(model)
					local d = root and (root.Position - myPos).Magnitude or 999
					if d <= 58 then
						for animator in pairs(rec.animators) do
							if animator and animator.Parent then
								local okT, tracks = pcall(animator.GetPlayingAnimationTracks, animator)
								if okT and type(tracks) == "table" then
									for _, tr in ipairs(tracks) do
										local aid = AnimCatalog.extractId(tr.Animation and tr.Animation.AnimationId)
										if aid and not AnimCatalog.isNonThreat(aid) then
											local sp = AnimCatalog.getAttack(aid)
											local pName = tostring(tr.Priority and tr.Priority.Name or "")
											local isAmbient = (sp == nil) and (pName == "Idle" or pName == "Core" or pName == "Movement")
											if not isAmbient then
												snap.nearbyAnims[#snap.nearbyAnims + 1] = {
													att  = model.Name,
													dist = round1(d),
													id   = aid,
													src  = sp and sp.src or "unknown",
													tPos = math.floor((tonumber(tr.TimePosition) or 0) * 1000 + 0.5) / 1000,
													len  = math.floor((tonumber(tr.Length) or 0) * 1000 + 0.5) / 1000,
													spd  = round1(tonumber(tr.Speed) or 1),
													prio = pName,
												}
												if #snap.nearbyAnims >= 8 then break end
											end
										end
									end
								end
							end
							if #snap.nearbyAnims >= 8 then break end
						end
					end
				end
				if #snap.nearbyAnims >= 8 then break end
			end
		end
		local rp = Telemetry.recentPackets
		local now = os.clock()
		for i = math.max(1, #rp - 5), #rp do
			local p = rp[i]
			if p and (now - p.clk) <= 2.2 then
				snap.recentPackets[#snap.recentPackets + 1] = {
					key   = p.key,
					idx   = p.idx,
					att   = p.att,
					ageMs = roundMs(now - p.clk),
				}
			end
		end
		return snap
	end

	local function recordServerOutcome(kind, attName, note)
		local now = os.clock()
		engineState.lastOutcomeClock = now
		if kind == "HIT" then
			ctx.Character.guardMemory:healthLost(now)
		elseif kind ~= "PERFECT_DODGE" then
			ctx.Character.guardMemory:worked()
		end
		if kind == "PERFECT_PARRY" then
			Telemetry.stats.perfectParry = (Telemetry.stats.perfectParry or 0) + 1
			GameAdapter.markPerfectParry(now)
		elseif kind == "PARRY" then
			Telemetry.stats.parry = Telemetry.stats.parry + 1
			GameAdapter.onParryOutcome(now)
		elseif kind == "PERFECT_DODGE" then
			Telemetry.stats.perfectDodge = Telemetry.stats.perfectDodge + 1
			GameAdapter.onPerfectDodgeOutcome(now)
		elseif kind == "BLOCK" then
			Telemetry.stats.block = Telemetry.stats.block + 1
			GameAdapter.serverParryReadyAt = 0
		elseif kind == "GUARDBREAK" then
			Telemetry.stats.guardbreak = Telemetry.stats.guardbreak + 1
			engineState.comboHits, engineState.lastHitAt = 2, now
			GameAdapter.onHitOutcome(now)
		elseif kind == "HIT" then
			Telemetry.stats.hit = Telemetry.stats.hit + 1
			engineState.comboHits = (now - (engineState.lastHitAt or 0)) < 1.2 and (engineState.comboHits or 0) + 1 or 1
			engineState.lastHitAt = now
			GameAdapter.onHitOutcome(now)
		end

		local last = ParryEngine.lastAction
		local deltaMs, defSeq, matchedSrc = nil, nil, nil
		if last and (now - last.clk) <= 0.85 then
			deltaMs = roundMs(now - last.clk)
			defSeq = last.seq
			matchedSrc = last.src
			Telemetry.stats.deltaCount = Telemetry.stats.deltaCount + 1
			Telemetry.stats.deltaSumMs = Telemetry.stats.deltaSumMs + deltaMs
			if not attName or attName == "?" then
				attName = last.attName
			end
		end

		local isUnhandled = (kind == "HIT" or kind == "GUARDBREAK") and (deltaMs == nil or deltaMs > 480)
		local forensic = nil
		if kind == "HIT" or kind == "GUARDBREAK" then
			if isUnhandled then
				Telemetry.stats.unhandledHit = Telemetry.stats.unhandledHit + 1
				for _, th in pairs(ParryEngine.activeThreats) do
					if th.attName == attName then
						note = ("%s, %s: %s"):format(tostring(note), tostring(th.src), th.triggered and "triggered" or tostring(th.lastGateReason or "no candidate"))
					end
				end
			end
			local _, myHrp = GameAdapter.getLocalCharacter()
			forensic = captureForensicSnapshot(myHrp and myHrp.Position or nil)
		end

		ParryEngine.lastHudSummary = ("%s vs %s%s"):format(
			kind,
			tostring(attName or "Enemy"),
			deltaMs and (" (" .. deltaMs .. "ms)") or (isUnhandled and " [UNHANDLED]" or "")
		)

		pushLog({
			kind       = kind,
			ev         = isUnhandled and "UNHANDLED_HIT" or kind,
			stage      = "outcome",
			sample     = "event",
			att        = attName or "?",
			attack     = matchedSrc or "-",
			defenseSeq = defSeq,
			deltaMs    = deltaMs,
			unhandled  = isUnhandled or nil,
			note       = note,
			forensic   = forensic,
		})
	end

	-- Merge parent spec defaults with per-Index branch overrides cleanly
	local function resolveBranchSpec(baseSpec, props)
		local cur = baseSpec
		if cur.byKind then
			cur = props.Kind and cur.byKind[props.Kind] or nil
			if not cur then return nil end
		end
		if not cur.branches then
			return cur, false
		end
		local idx = props.Index
		local br = (idx ~= nil and cur.branches[idx]) or cur.branches._default
		if not br then
			return nil, true
		end
		if br.kind == "ignore" or br.kind == "cancel" or br.kind == "counter" then
			return br, true
		end
		local merged = {}
		for k, v in pairs(cur) do
			if k ~= "branches" and k ~= "byKind" then
				merged[k] = v
			end
		end
		for k, v in pairs(br) do
			merged[k] = v
		end
		return merged, true
	end

	local function spawnProjectileRecord(key, spec, props, attacker, entityCat, origin, dir, speed, maxRange, radius, preElapsed, now, replId, delayOffset)
		local pId = newThreatId()
		local runtimeUnparry = hasRuntimeUnparryable(attacker, props)
		local isUnparry = (spec.unparryable == true) or runtimeUnparry
		local isGb = (spec.guardbreak == true) or (props.Heavy == true) or (props.Power == true)
		local isBb = (spec.blockBypass == true) or isUnparry or (props.Chain == true) or (props.BlockBypass == true)
		local grav = tonumber(props.Gravity) or spec.gravity or 0
		local bornOffset = (tonumber(delayOffset) or 0) - preElapsed
		ParryEngine.activeProjectiles[pId] = {
			id            = pId,
			replKey       = key,
			replId        = replId,
			attacker      = attacker,
			attName       = attacker and attacker.Name or (spec.src or key),
			entityCat     = entityCat,
			src           = spec.src or key,
			origin        = origin,
			dir           = dir.Unit,
			speed         = math.max(tonumber(speed) or 145, 5),
			maxRange      = math.max(tonumber(maxRange) or 120, 4),
			radius        = math.max(tonumber(radius) or 4.5, 1.5),
			gravity       = grav,
			accel         = spec.accel,
			accelStart    = spec.accelStart,
			tallCylinder  = spec.tallCylinder == true,
			t0CompSec     = preElapsed,
			bornAt        = now + bornOffset,
			expireAt      = now + math.max(0, bornOffset) + math.clamp((maxRange / math.max(speed, 20)) + 0.55, 0.40, 5.0),
			resp          = isUnparry and "dodge" or (spec.resp or "parry"),
			unparryable   = isUnparry,
			blockBypass   = isBb,
			guardbreak    = isGb,
			preferLateral = (spec.preferLateral == true) or isUnparry,
			homing        = (spec.homing == true) or (props.Seek ~= nil),
			homingTarget  = props.Seek or props.Target or props.Victim or nil,
			jitterSec     = sampleJitterSec(),
		}
		return pId
	end

	local function spawnTimedThreat(key, spec, props, attacker, entityCat, origin, dir, delaySec, reach, width, shape, preElapsed, now, subKey, forceLockedOnMe)
		local runtimeUnparry = hasRuntimeUnparryable(attacker, props)
		local isUnparry = (spec.unparryable == true) or runtimeUnparry
		local isBb = (spec.blockBypass == true) or isUnparry or (props.BlockBypass == true)
		local replId = props.Id or props.Bud
		local idPart = (replId ~= nil) and (":" .. tostring(replId)) or ""
		local subStr = tostring(subKey or props.Index or "0")
		local tKey = ("REPL:%s:%s:%s%s"):format(instUid(attacker or origin or key), key, subStr, idPart)
		local adjDelay = math.max(0.01, (tonumber(delaySec) or 0.15) - preElapsed)
		local newHitTime = now + adjDelay

		-- One rush = one threat: Go refines Start unless Start is already being answered
		if spec.rushLead then
			tKey = ("REPL:%s:%s%s"):format(instUid(attacker or key), key, idPart)
			local old = ParryEngine.activeThreats[tKey]
			if old and old.triggered and (now - (old.triggeredAt or 0)) <= 0.38 then return end
		end

		-- Spatial dedup for attackerless Shadows:Erupt vs nearby GreatSerpent:Emerge ANIM threat
		if key == "Abilities/Ten-Shadows/Shadows" and subStr == "Erupt" and origin then
			local lastE = engineState.lastSerpentErupt
			if lastE and (now - lastE.at) <= 0.48 and (lastE.pos - origin).Magnitude <= 14.0 then
				return
			end
			for oldK, th in pairs(ParryEngine.activeThreats) do
				if not th.canceled and (th.animId == "79138643787628" or (th.attName and th.attName:find("GreatSerpent", 1, true))) then
					local thPos = th.origin
					if not thPos and th.attacker then
						local r = GameAdapter.getModelRoot(th.attacker)
						thPos = r and r.Position or nil
					end
					if thPos and (thPos - origin).Magnitude <= 14.0 then
						if th.triggered and (now - (th.triggeredAt or 0)) <= 0.48 then
							return
						end
						ParryEngine.activeThreats[oldK] = nil
					end
				end
			end
		end

		-- Multi-phase same-skill deduplication (e.g. Katana:Heavy Start -> Step, Axe:Heavy Start -> Glint -> Step)
		-- Preserve multi-object subKeys (B1..Bn, Root1..n, FR1..n, CR1..n, CL1..n) and distinct replId instances.
		local isMultiObjSub = (subStr:match("^[A-Z]+%d+$") ~= nil) or (subStr:match("^Root%d+$") ~= nil)
		if attacker ~= nil and replId == nil and not isMultiObjSub then
			local lastTr = engineState.lastTriggeredBy[attacker]
			if lastTr and (now - lastTr.at) <= 0.35 and math.abs((lastTr.hitTime or now) - newHitTime) <= 0.28 then
				if lastTr.replKey == key or (spec.kind == "melee_tele" and (not isUnparry) and (not spec.isGrab)) then
					return
				end
			end
			for oldK, th in pairs(ParryEngine.activeThreats) do
				if oldK ~= tKey and not th.canceled and th.attacker == attacker and th.replKey == key and th.replId == nil then
					if th.triggered and (now - (th.triggeredAt or 0)) <= 0.38 then
						return
					end
					ParryEngine.activeThreats[oldK] = nil
				end
			end
		end

		ParryEngine.activeThreats[tKey] = {
			id                  = newThreatId(),
			key                 = tKey,
			replKey             = key,
			replId              = replId,
			channel             = "REPL_" .. string.upper(spec.kind or "AOE"),
			attacker            = attacker,
			attName             = attacker and attacker.Name or (spec.src or key),
			entityCat           = entityCat,
			origin              = origin,
			dir                 = dir,
			-- Face is who a sprint slash steers at: it lands from up to 19 studs (80 recorded, live v1328)
			lockedOnMe          = (forceLockedOnMe == true) or spec.lockedOnMe or (props.Face ~= nil and props.Face == GameAdapter.getLocalCharacter()) or nil,
			hitTime             = newHitTime,
			bornAt              = now,
			t0CompSec           = preElapsed,
			hitTimeLockedByRepl = true,
			aerialDive          = spec.aerialDive == true,
			groundOnly          = spec.groundOnly == true,
			src                 = (subKey or props.Index) and ((spec.src or key) .. ":" .. tostring(subKey or props.Index)) or (spec.src or key),
			reach               = reach,
			width               = width,
			shape               = shape,
			resp                = isUnparry and "dodge" or (spec.resp or "parry"),
			unparryable         = isUnparry,
			blockBypass         = isBb,
			guardbreak          = (spec.guardbreak == true) or (props.Heavy == true),
			isGrab              = spec.isGrab == true,
			preferLateral       = (spec.preferLateral == true) or (spec.kind == "beam" and isUnparry),
			jitterSec           = sampleJitterSec(),
		}
	end

	-- Specialized handlers for multi-object / non-uniform Replicator branches
	-- Returns true if the packet was completely handled by the special handler.
	local function handleSpecialBranch(key, spec, props, attacker, bodyModel, entityCat, myChar, myHrp, now)
		local sp = spec.special
		if not sp then return false end
		local idx = props.Index
		local preElapsed = computeT0PreElapsed(props)

		if sp == "reversal_red" then
			-- Index=5 HomingRed Shift ({Id, S, V}): update dir at current pos, decrement maxRange (NEVER teleport to caster!)
			if idx == 5 then
				local v = props.V
				for _, proj in pairs(ParryEngine.activeProjectiles) do
					if proj.replKey == key and (props.Id == nil or proj.replId == props.Id) and (not attacker or proj.attacker == attacker) then
						local el = math.max(0, now - proj.bornAt)
						local curP, tr = HitboxMath.getProjectilePos(proj, el)
						proj.origin = curP
						proj.maxRange = math.max(4, proj.maxRange - tr)
						if typeof(v) == "Vector3" and v.Magnitude > 0.5 then
							proj.dir = v.Unit
							proj.speed = math.clamp(v.Magnitude, 30, 320)
						end
						proj.bornAt = now
					end
				end
				return true
			elseif idx == 3 then
				-- Index=3 Burst: if Through=true -> delayed HollowPurple Through pop (~0.52s); else cancel matching projectile
				if props.Through == true and S.parry.parryAoE then
					local pos = props.Position or props.At or props.Origin
					if typeof(pos) == "Vector3" then
						spawnTimedThreat(key, { kind = "aoe", src = "Limitless:HollowThrough", resp = "dodge", unparryable = true, preferLateral = true },
							props, attacker, entityCat, pos, Vector3.new(0, 0, -1), 0.52, 24.0, 24.0, "circle", preElapsed, now, "Through")
					end
				else
					ParryEngine.cancelAttackerThreats(attacker, key, "ReversalRed Burst", { replId = props.Id, cancelByIdOnly = (props.Id ~= nil) })
				end
				return true
			elseif idx == 2 and props.Blast == true then
				-- Point-blank / Blast instant line burst (NOT 190st/s orb)
				local origin, dir = extractOriginAndDir(props, attacker, bodyModel, myHrp.Position)
				if origin and dir then
					local sc = math.max(tonumber(props.Scale) or 1, 0.1)
					local reach = tonumber(props.Range) or (math.sqrt(sc) * 22)
					spawnTimedThreat(key, { kind = "beam", src = "Limitless:RedBlast", resp = "parry", guardbreak = true },
						props, attacker, entityCat, origin, dir, 0.06, reach, 9.0, "ray", preElapsed, now, "Blast")
				end
				return true
			end
			return false
		elseif sp == "hollow_purple" then
			if idx == 3 then
				if (props.Omni == true or props.Through == true) and S.parry.parryAoE then
					local pos = props.Position or props.At or props.Origin
					if typeof(pos) == "Vector3" then
						local rad = tonumber(props.Blast) or (tonumber(props.Radius) and tonumber(props.Radius) * 2) or 26.0
						local dly = (props.Through == true) and 0.52 or 0.08
						spawnTimedThreat(key, { kind = "aoe", src = "Limitless:HollowOmni", resp = "dodge", unparryable = true, preferLateral = true },
							props, attacker, entityCat, pos, Vector3.new(0, 0, -1), dly, rad, rad, "circle", preElapsed, now, "Omni")
					end
				else
					ParryEngine.cancelAttackerThreats(attacker, key, "HollowPurple Burst", { replId = props.Id, cancelByIdOnly = (props.Id ~= nil) })
				end
				return true
			end
			return false
		elseif sp == "volcanic_bombs" then
			if not S.parry.parryAoE or type(props.Bombs) ~= "table" then return true end
			for i, b in ipairs(props.Bombs) do
				if type(b) == "table" and typeof(b.To) == "Vector3" then
					local t = math.clamp(tonumber(b.T) or 1.2, 0.15, 3.0)
					local r = math.max((tonumber(b.B) or 4.6) * 1.9, 8.0)
					spawnTimedThreat(key, spec, props, attacker, entityCat, b.To, Vector3.new(0, 0, -1), t, r, r, "circle", preElapsed, now, "B" .. i)
				end
			end
			return true
		elseif sp == "meteor_ride" then
			if not S.parry.parryAoE then return true end
			local dest = typeof(props.To) == "Vector3" and props.To or nil
			if not dest then return true end
			local dly = math.clamp(tonumber(props.Time) or spec.delay or 0.85, 0.15, 3.0)
			local rad = tonumber(props.Wide) or ((tonumber(props.R) or 6) * 3)
			spawnTimedThreat(key, spec, props, attacker, entityCat, dest, Vector3.new(0, 0, -1), dly, rad, rad, "circle", preElapsed, now, idx)
			return true
		elseif sp == "plants_roots" then
			if not S.parry.parryAoE or type(props.Points) ~= "table" then return true end
			local tell = math.clamp(tonumber(props.Tell) or 0.40, 0.08, 1.8)
			local step = math.clamp(tonumber(props.Step) or 0.04, 0.01, 0.35)
			for i, pt in ipairs(props.Points) do
				local at = (typeof(pt) == "Vector3" and pt) or (type(pt) == "table" and typeof(pt.At) == "Vector3" and pt.At) or nil
				if at then
					spawnTimedThreat(key, spec, props, attacker, entityCat, at, Vector3.new(0, 0, -1), tell + (i - 1) * step, 8.5, 8.5, "circle", preElapsed, now, "Root" .. i)
				end
			end
			return true
		elseif sp == "plants_buds" then
			if not S.parry.parryProjectiles then return true end
			local from = typeof(props.From) == "Vector3" and props.From or (attacker and GameAdapter.getModelRoot(attacker) and GameAdapter.getModelRoot(attacker).Position)
			if not from or type(props.Dirs) ~= "table" then return true end
			local spd = tonumber(props.Speed) or 90
			local rngVal = tonumber(props.Range) or 70
			for bKey, bDir in pairs(props.Dirs) do
				if typeof(bDir) == "Vector3" and bDir.Magnitude > 1e-3 then
					spawnProjectileRecord(key, spec, props, attacker, entityCat, from, bDir.Unit, spd, rngVal, 5.5, preElapsed, now, bKey, 0)
				end
			end
			return true
		elseif sp == "web_strands" then
			if not S.parry.parryProjectiles then return true end
			local spd = tonumber(props.Speed) or 175
			local rngVal = tonumber(props.Range) or 120
			if type(props.Strands) == "table" and #props.Strands > 0 then
				for i, st in ipairs(props.Strands) do
					if type(st) == "table" and typeof(st.Origin) == "Vector3" and typeof(st.Direction) == "Vector3" and st.Direction.Magnitude > 1e-3 then
						spawnProjectileRecord(key, spec, props, attacker, entityCat, st.Origin, st.Direction.Unit, spd, rngVal, 8.5, preElapsed, now, props.Id or i, tonumber(st.Delay) or 0)
					end
				end
				return true
			end
			return false
		elseif sp == "fuga_rain" then
			if props.Stage ~= "fall" or not S.parry.parryAoE or type(props.Spots) ~= "table" then return true end
			local baseFall = tonumber(props.Fall) or 0.35
			for i, spot in ipairs(props.Spots) do
				local at = (typeof(spot) == "Vector3" and spot) or (type(spot) == "table" and typeof(spot.At or spot.Position) == "Vector3" and (spot.At or spot.Position)) or nil
				local extra = (type(spot) == "table" and tonumber(spot.Delay)) or 0
				if at then
					spawnTimedThreat(key, spec, props, attacker, entityCat, at, Vector3.new(0, 0, -1), baseFall + extra, 14.0, 14.0, "circle", preElapsed, now, "FR" .. i)
				end
			end
			return true
		elseif sp == "ced_ways" then
			if not S.parry.parryProjectiles or type(props.Ways) ~= "table" then return true end
			local origin = extractOriginAndDir(props, attacker, bodyModel, myHrp.Position)
			if not origin then return true end
			local spd = tonumber(props.Speed) or 230
			local rngVal = tonumber(props.Range) or 34
			local gap = tonumber(props.Gap) or 0.035
			for i, w in ipairs(props.Ways) do
				if typeof(w) == "Vector3" and w.Magnitude > 1e-3 then
					spawnProjectileRecord(key, spec, props, attacker, entityCat, origin, w.Unit, spd, rngVal, 3.5, preElapsed, now, props.Id, (i - 1) * gap)
				end
			end
			return true
		elseif sp == "ced_rain" then
			if not S.parry.parryAoE or type(props.Curves) ~= "table" then return true end
			local gap = tonumber(props.Gap) or 0.06
			local rad = tonumber(props.Radius) or 7.0
			local n = math.floor(#props.Curves / 3)
			for i = 1, n do
				local dest = props.Curves[i * 3]
				if typeof(dest) == "Vector3" then
					spawnTimedThreat(key, spec, props, attacker, entityCat, dest, Vector3.new(0, 0, -1), 0.30 + (i - 1) * gap, rad, rad, "circle", preElapsed, now, "CR" .. i)
				end
			end
			return true
		elseif sp == "ced_cluster" then
			if not S.parry.parryAoE or type(props.Spots) ~= "table" then return true end
			local rad = math.max(tonumber(props.Radius) or 2.6, 4.0)
			for i, pt in ipairs(props.Spots) do
				if typeof(pt) == "Vector3" then
					local dly = (type(props.Delays) == "table" and tonumber(props.Delays[i])) or 0.12
					spawnTimedThreat(key, spec, props, attacker, entityCat, pt, Vector3.new(0, 0, -1), dly, rad, rad, "circle", preElapsed, now, "CL" .. i)
				end
			end
			return true
		elseif sp == "crosses_rain" then
			if not S.parry.parryAoE then return true end
			local at = typeof(props.At) == "Vector3" and props.At or nil
			if not at then return true end
			local sky = tonumber(props.Sky) or 120
			local fall = math.max(tonumber(props.Fall) or 260, 40)
			local rad = tonumber(props.Radius) or 16.0
			spawnTimedThreat(key, spec, props, attacker, entityCat, at, Vector3.new(0, 0, -1), sky / fall, rad, rad, "circle", preElapsed, now, "Rain")
			return true
		elseif sp == "crosses_rain_steer" then
			if typeof(props.At) == "Vector3" then
				for _, th in pairs(ParryEngine.activeThreats) do
					if th.replKey == key and (props.Id == nil or th.replId == props.Id) then
						th.origin = props.At
					end
				end
			end
			return true
		elseif sp == "jacobs_ladder" then
			if props.Rain == true or not S.parry.parryAoE then return true end
			local at = typeof(props.At) == "Vector3" and props.At or nil
			if not at then return true end
			local dly = (tonumber(props.Gather) or 0.45) + (tonumber(props.Array) or 0.30) + (tonumber(props.Fall) or 0.25)
			local rad = tonumber(props.Radius) or 16.0
			spawnTimedThreat(key, spec, props, attacker, entityCat, at, Vector3.new(0, 0, -1), math.clamp(dly, 0.20, 3.0), rad, rad, "circle", preElapsed, now, "Ladder")
			return true
		elseif sp == "jacobs_ladder_steer" then
			if typeof(props.At) == "Vector3" then
				for _, th in pairs(ParryEngine.activeThreats) do
					if th.replKey == key and (not attacker or th.attacker == attacker) then
						th.origin = props.At
					end
				end
			end
			return true
		elseif sp == "pack_throw" then
			if not S.parry.parryProjectiles then return true end
			local from = typeof(props.Origin) == "Vector3" and props.Origin or (typeof(props.From) == "Vector3" and props.From)
			local targ = typeof(props.Target) == "Vector3" and props.Target or (typeof(props.To) == "Vector3" and props.To)
			if from and targ and (targ - from).Magnitude > 0.5 then
				local dur = math.clamp(tonumber(props.Time) or 0.40, 0.08, 1.5)
				local dist = (targ - from).Magnitude
				spawnProjectileRecord(key, spec, props, attacker, entityCat, from, (targ - from).Unit, dist / dur, dist + 2, 5.0, preElapsed, now, props.Id, 0)
				if props.Id ~= nil then engineState.bloodPackPos[props.Id] = targ end
			end
			return true
		elseif sp == "pack_land" then
			local pos = typeof(props.Position) == "Vector3" and props.Position or (typeof(props.At) == "Vector3" and props.At)
			if props.Id ~= nil and pos then engineState.bloodPackPos[props.Id] = pos end
			return true
		elseif sp == "pack_clench" then
			if not S.parry.parryAoE then return true end
			local pos = (props.Id ~= nil and engineState.bloodPackPos[props.Id]) or (typeof(props.Position) == "Vector3" and props.Position)
			if pos then
				local dly = math.clamp(tonumber(props.Time) or 0.09, 0.04, 0.8)
				local rad = tonumber(props.Radius) or 9.0
				spawnTimedThreat(key, spec, props, attacker, entityCat, pos, Vector3.new(0, 0, -1), dly, rad, rad, "circle", preElapsed, now, "Clench")
			end
			return true
		elseif sp == "supernova_burst" then
			if not S.parry.parryAoE then return true end
			local origin = extractOriginAndDir(props, attacker, bodyModel, myHrp.Position)
			if origin then
				local rad = tonumber(props.Reach or props.Radius) or 54.0
				local bb = (props.Inward == true) or (props.Wings == true)
				spawnTimedThreat(key, { kind = "aoe", src = "BloodManipulation:Supernova", resp = "parry", blockBypass = bb },
					props, attacker, entityCat, origin, Vector3.new(0, 0, -1), 0.06, rad, rad, "circle", preElapsed, now, "Burst")
			end
			return true
		elseif sp == "rika_roar" then
			local origin = extractOriginAndDir(props, attacker, bodyModel, myHrp.Position)
			if attacker then
				local solo = attacker:FindFirstChild("RikaSoloBody")
				local soloRoot = solo and solo:IsA("ObjectValue") and solo.Value and GameAdapter.getModelRoot(solo.Value)
				if soloRoot then origin = soloRoot.Position end
			end
			if not origin then return true end
			if props.Mimic ~= nil then
				if not S.parry.parryProjectiles then return true end
				local roarDly = math.clamp(tonumber(props.Roar) or 0.55, 0.2, 1.5)
				local _, dir = extractOriginAndDir(props, attacker, bodyModel, myHrp.Position)
				spawnTimedThreat(key, { kind = "beam", src = "Rika:Mimic", resp = "parry" }, props, attacker, entityCat, origin, dir or Vector3.new(0, 0, -1), roarDly, 55.0, 9.0, "ray", preElapsed, now, "Mimic")
			elseif S.parry.parryAoE then
				spawnTimedThreat(key, spec, props, attacker, entityCat, origin, Vector3.new(0, 0, -1), 0.28, 12.0, 12.0, "circle", preElapsed, now, "Roar")
			end
			return true
		elseif sp == "rika_megaphone" then
			if props.Phase ~= "Hand" then return true end
			local origin, dir = extractOriginAndDir(props, attacker, bodyModel, myHrp.Position)
			if origin and dir then
				local dly = math.clamp(tonumber(props.Time) or 0.55, 0.15, 1.8)
				spawnTimedThreat(key, spec, props, attacker, entityCat, origin, dir, dly, 42.0, 18.0, "cone", preElapsed, now, "Megaphone")
			end
			return true
		elseif sp == "sg_double" then
			if ReplicatorCatalog.victimOf(props) ~= myChar then return true end
			local origin = typeof(props.At) == "Vector3" and props.At or myHrp.Position
			local dly = math.clamp((tonumber(props.Lag) or 0) + (tonumber(props.Strike) or 0.42), 0.08, 2.5)
			spawnTimedThreat(key, spec, props, attacker, entityCat, origin, Vector3.new(0, 0, -1), dly, 14.0, 14.0, "circle", preElapsed, now, "Double")
			return true
		elseif sp == "toad_anim" then
			local mRoot = bodyModel and GameAdapter.getModelRoot(bodyModel)
			local origin = (mRoot and mRoot.Position) or (attacker and GameAdapter.getModelRoot(attacker) and GameAdapter.getModelRoot(attacker).Position)
			local _, dir = extractOriginAndDir(props, attacker, bodyModel, myHrp.Position)
			if origin and dir then
				local fromT = tonumber(props.From) or spec.defFrom or 0.16
				local spd = math.max(tonumber(props.Speed) or spec.defSpd or 1.2, 0.3)
				local dly = math.max(0.04, ((spec.animHit or 0.40) - fromT) / spd)
				local existing = findMatchingAnimThreat(attacker, bodyModel, dly, 1.0, now)
				if existing then
					existing.hitTime = now + math.max(0.01, dly - preElapsed)
					existing.hitTimeLockedByRepl = true
					return true
				end
				spawnTimedThreat(key, spec, props, attacker, entityCat, origin, dir, dly, spec.reach or 22.0, spec.width or 7.0, "ray", preElapsed, now, idx)
			end
			return true
		elseif sp == "newshadow_draw" then
			if attacker then ParryEngine.activeCounters[attacker] = nil end
			local origin = typeof(props.Center) == "Vector3" and props.Center or extractOriginAndDir(props, attacker, bodyModel, myHrp.Position)
			if origin then
				local fromT = tonumber(props.From) or 0.7
				local spd = math.max(tonumber(props.Speed) or 1.1, 0.3)
				local dly = math.max(0.05, (0.758 - fromT) / spd)
				local rad = tonumber(props.Radius) or spec.radius or 14.0
				spawnTimedThreat(key, spec, props, attacker, entityCat, origin, Vector3.new(0, 0, -1), dly, rad, rad, "circle", preElapsed, now, idx)
			end
			return true
		elseif sp == "katana_heavy" then
			local dly = (props.Variant == "Iai") and 0.600 or 0.510
			local width = (props.Variant == "Iai") and 13.0 or 11.0
			local reach = (props.Variant == "Iai") and 18.0 or 11.5
			local existing = findMatchingAnimThreat(attacker, bodyModel, dly, 1.0, now)
			if existing then
				existing.hitTime = now + math.max(0.01, dly - preElapsed)
				existing.t0CompSec = preElapsed
				existing.hitTimeLockedByRepl = true
				existing.replKey = key
				return true
			end
			local origin, dir = extractOriginAndDir(props, attacker, bodyModel, myHrp.Position)
			if origin then
				spawnTimedThreat(key, spec, props, attacker, entityCat, origin, dir, dly, reach, width, "lane", preElapsed, now, "Start")
			end
			return true
		elseif sp == "thrown_tool" then
			if idx == "Out" then
				if not S.parry.parryProjectiles then return true end
				local from = typeof(props.From) == "Vector3" and props.From or extractOriginAndDir(props, attacker, bodyModel, myHrp.Position)
				local toPos = typeof(props.To) == "Vector3" and props.To or nil
				if not from then return true end
				local dir = (toPos and (toPos - from).Magnitude > 0.2) and (toPos - from).Unit or select(2, extractOriginAndDir(props, attacker, bodyModel, myHrp.Position))
				if dir then
					local maxR = (toPos and (toPos - from).Magnitude) or tonumber(props.Range) or 46
					local spd = tonumber(props.Speed) or 150
					spawnProjectileRecord(key, spec, props, attacker, entityCat, from, dir, spd, maxR, 2.6, preElapsed, now, props.Id, 0)
					if props.Id ~= nil and toPos then engineState.thrownToolPos[props.Id] = toPos end
				end
				return true
			elseif idx == "Back" then
				if not S.parry.parryProjectiles then return true end
				local from = (typeof(props.From) == "Vector3" and props.From) or (props.Id ~= nil and engineState.thrownToolPos[props.Id])
				local attRoot = attacker and GameAdapter.getModelRoot(attacker)
				if from and attRoot and (attRoot.Position - from).Magnitude > 1.0 then
					local d = attRoot.Position - from
					spawnProjectileRecord(key, spec, props, attacker, entityCat, from, d.Unit, tonumber(props.Speed) or 190, d.Magnitude, 2.6, preElapsed, now, props.Id, 0)
				end
				return true
			end
			return false
		elseif sp == "divergent_land" then
			if props.Landed == false then
				cancelConditionalFollowups(attacker)
			end
			return true
		elseif sp == "from_to_proj" then
			if not S.parry.parryProjectiles then return true end
			local from = typeof(props.From) == "Vector3" and props.From or nil
			local toPos = typeof(props.To) == "Vector3" and props.To or nil
			if from and toPos and (toPos - from).Magnitude > 0.5 then
				local dist = (toPos - from).Magnitude
				local dur = math.clamp(tonumber(props.Time) or 0.40, 0.08, 2.5)
				spawnProjectileRecord(key, spec, props, attacker, entityCat, from, (toPos - from).Unit, dist / dur, dist + 2, spec.radius or 4.0, preElapsed, now, props.Id, 0)
			end
			return true
		elseif sp == "len_time_proj" then
			if not S.parry.parryProjectiles then return true end
			local from, dir = extractOriginAndDir(props, attacker, bodyModel, myHrp.Position)
			if from and dir then
				local len = tonumber(props.Len) or spec.range or 60
				local dur = math.max(tonumber(props.Time) or 0.8, 0.2)
				spawnProjectileRecord(key, spec, props, attacker, entityCat, from, dir, len / dur, len, spec.radius or 9.0, preElapsed, now, props.Id, 0)
			end
			return true
		elseif sp == "maho_ritual_begin" then
			local at = typeof(props.At) == "Vector3" and props.At or (attacker and GameAdapter.getModelRoot(attacker) and GameAdapter.getModelRoot(attacker).Position)
			if props.Id ~= nil and at then
				engineState.mahoRitualPos[props.Id] = { pos = at, radius = tonumber(props.Radius) or 34.0 }
			end
			return true
		elseif sp == "maho_ritual_break" then
			if not S.parry.parryAoE then return true end
			local saved = props.Id ~= nil and engineState.mahoRitualPos[props.Id]
			local pos = (saved and saved.pos) or extractOriginAndDir(props, attacker, bodyModel, myHrp.Position)
			local rad = (saved and saved.radius) or 34.0
			if pos then
				spawnTimedThreat(key, spec, props, attacker, entityCat, pos, Vector3.new(0, 0, -1), 0.18, rad, rad, "circle", preElapsed, now, "Break")
			end
			return true
		elseif sp == "shadows_zone" then
			if not S.parry.parryAoE then return true end
			local origin, dir = extractOriginAndDir(props, attacker, bodyModel, myHrp.Position)
			if origin then
				local dly = math.clamp(tonumber(props.Time) or 0.80, 0.12, 2.5)
				if props.Shape == "cone" then
					local len = tonumber(props.Length) or 40.0
					spawnTimedThreat(key, spec, props, attacker, entityCat, origin, dir, dly, len, math.max(len * 0.45, 12.0), "cone", preElapsed, now, "Zone")
				else
					local rad = tonumber(props.Radius) or 10.0
					spawnTimedThreat(key, spec, props, attacker, entityCat, origin, dir, dly, rad, rad, "circle", preElapsed, now, "Zone")
				end
			end
			return true
		elseif sp == "toji_swap" then
			if attacker then engineState.lastTojiSwap[attacker] = now end
			return true
		elseif sp == "thousand_miles_start" then
			local origin = extractOriginAndDir(props, attacker, bodyModel, myHrp.Position)
			if attacker then
				engineState.lastTmStart[attacker] = { at = now, pos = origin }
			end
			-- Cancel any duplicate short PiercingOx:Lane strip (Len<=30) emitted 0-150ms earlier by Toji's ThousandMiles:Heavy!
			for tk, th in pairs(ParryEngine.activeThreats) do
				if th.replKey == "Abilities/Ten-Shadows/PiercingOx"
					and (th.reach or 90) <= 30
					and (now - (th.bornAt or 0)) <= 0.18
					and ((not origin) or (not th.origin) or (th.origin - origin).Magnitude <= 14)
				then
					th.canceled = true
					ParryEngine.activeThreats[tk] = nil
				end
			end
			return true
		elseif sp == "piercing_ox_lane" then
			-- Suppress Toji's short ThousandMiles:Heavy red floor strip (Len=20) reused from PiercingOx:Lane
			local laneLen = tonumber(props.Len or props.Range) or 90
			if laneLen <= 30 then
				local fromPos = typeof(props.From) == "Vector3" and props.From or nil
				for _, rec in pairs(engineState.lastTmStart) do
					if (now - (rec.at or 0)) <= 0.30 and ((not fromPos) or (not rec.pos) or (rec.pos - fromPos).Magnitude <= 14) then
						return true
					end
				end
				for _, th in pairs(ParryEngine.activeThreats) do
					if not th.canceled and th.animId == "81118066680964" then
						local aRoot = th.attacker and GameAdapter.getModelRoot(th.attacker)
						if (not fromPos) or (not aRoot) or (aRoot.Position - fromPos).Magnitude <= 14 then
							return true
						end
					end
				end
			end
			return false
		elseif sp == "insects_step" then
			-- Update live swarm positions from Props.Points if present
			if type(props.Points) == "table" and #props.Points > 0 then
				local pt = props.Points[1]
				local pos = (typeof(pt) == "Vector3" and pt) or (type(pt) == "table" and typeof(pt.V) == "Vector3" and pt.V)
				if pos then
					for _, proj in pairs(ParryEngine.activeProjectiles) do
						if proj.replKey == key and (props.Id == nil or proj.replId == props.Id) then
							proj.origin = pos
							local toMe = myHrp.Position - pos
							if toMe.Magnitude > 0.5 then proj.dir = toMe.Unit end
							proj.bornAt = now
						end
					end
				end
			end
			return true
		end
		return false
	end

	function ParryEngine.handleVisualPacket(packet)
		if type(packet) ~= "table" then return end
		local visualMod = packet.Visual
		local props = type(packet.Props) == "table" and packet.Props or {}
		local key = ReplicatorCatalog.keyOf(visualMod)
		if not key then return end

		local myChar, myHrp = GameAdapter.getLocalCharacter()
		local baseSpec = ReplicatorCatalog.SPECS[key]
		if not baseSpec or baseSpec.kind == "ignore" then return end
		if props.Index == "Summon" and myChar and props.Caster == myChar and type(props.Skill) == "string" then
			ParryEngine.ownSummonUntil[props.Skill:gsub(" ", ""):sub(1, 6)] = os.clock() + 8
		end

		-- 1. Server combat outcomes (Parry, GuardFX Perfect, PerfectDodge, Hits/Block/Guardbreak)
		if baseSpec.kind == "outcome" then
			if key == "Combat/Hits" or key == "Combat/Parry" then
				HitLearn.hitLanded(props.Attacker or props.Enemy, props.Character, os.clock())
			end
			if not myChar then return end
			if key == "Combat/GuardFX" then
				if props.Character == myChar and props.Index == "Perfect" then
					local enemyName = (typeof(props.Enemy) == "Instance" and props.Enemy.Name) or "?"
					recordServerOutcome("PERFECT_PARRY", enemyName, "VisualPacket Combat/GuardFX Perfect")
				end
			elseif key == "Combat/Parry" then
				if props.Character == myChar then
					local enemyInst = (typeof(props.Enemy) == "Instance" and props.Enemy) or nil
					if enemyInst then cancelConditionalFollowups(enemyInst) end
					recordServerOutcome("PARRY", enemyInst and enemyInst.Name or "?", "VisualPacket Combat/Parry")
					if enemyInst then ParryEngine.staggeredUntil[enemyInst] = os.clock() + 0.4 end
				end
			elseif key == "Combat/PerfectDodge" then
				if props.Character == myChar then
					recordServerOutcome("PERFECT_DODGE", "?", "VisualPacket Combat/PerfectDodge")
				end
			elseif key == "Combat/Hits" then
				if props.Character == myChar then
					local attInst = (typeof(props.Attacker) == "Instance" and props.Attacker) or nil
					local attName = attInst and attInst.Name or "?"
					local hType = tostring(props.Type or "Blunt")
					if hType == "BluntBlock" or hType == "SlashBlock" then
						if attInst then cancelConditionalFollowups(attInst) end
						recordServerOutcome("BLOCK", attName, hType)
					elseif hType == "Guardbreak" then
						recordServerOutcome("GUARDBREAK", attName, "Guardbroken")
					else
						recordServerOutcome("HIT", attName, hType)
					end
				end
			end
			return
		end

		if (not S.parry.enabled and not S.parry.showHitboxes) or not myChar or not myHrp then return end
		if ReplicatorCatalog.isSelfAuthored(props, myChar, LocalPlayer.UserId) then return end

		local attacker = ReplicatorCatalog.attackerOf(props)
		local bodyModel = ReplicatorCatalog.bodyOf(props)
		if attacker == myChar then return end

		-- Rolling recent VisualPacket blackbox for unhandled-hit diagnostics
		do
			local rp = Telemetry.recentPackets
			rp[#rp + 1] = {
				key = key,
				idx = tostring(props.Index or "-"),
				att = attacker and attacker.Name or "-",
				clk = os.clock(),
			}
			if #rp > 16 then table.remove(rp, 1) end
		end

		local entityCat = "unknown"
		if attacker then
			local cat, allowed = ParryEngine.classifyEntity(attacker, true)
			if not allowed then return end
			entityCat = cat
		end

		-- 2. Feint handling
		if baseSpec.kind == "feint" or key == "Combat/Feint" then
			if attacker then
				ParryEngine.cancelAttackerThreats(attacker, nil, "Combat/Feint", { bornBefore = os.clock() - 0.06 })
			end
			return
		end

		-- Resolve per-Index branch or byKind spec
		local spec, fromBranch = resolveBranchSpec(baseSpec, props)
		local now = os.clock()
		local idx = props.Index

		-- Universal cancel / branch cancel / legacy endIdx
		if spec and spec.kind == "counter" then
			if attacker then
				if spec.clear then
					ParryEngine.activeCounters[attacker] = nil
				else
					ParryEngine.activeCounters[attacker] = now + (tonumber(props.Time) or spec.duration or 1.2)
				end
			end
			return
		end
		if spec and spec.clearCounter and attacker then
			ParryEngine.activeCounters[attacker] = nil
		end
		if key == "Combat/ChargedPunch" and attacker then
			ParryEngine.chargingUntil[attacker] = props.Index == "Charge" and now + 1.2 or nil
		end
		-- Ogi's first swing after Surge broke guard on every block (8 recorded, 0.4 to 3.7 s later), a parry works
		if key == "Bosses/Ogi" and attacker and (props.Index == "Surge" or props.Index == "SurgeHit") then
			ParryEngine.burningBladeUntil[attacker] = props.Index == "Surge" and now + 4.5 or nil
		end
		if spec and spec.kind == "ignore" then
			if spec.special then
				handleSpecialBranch(key, spec, props, attacker, bodyModel, entityCat, myChar, myHrp, now)
			end
			return
		end
		if spec and spec.kind == "cancel" then
			ParryEngine.cancelAttackerThreats(attacker, key, ("Branch Cancel=%s"):format(tostring(idx)), {
				replId = props.Id or props.Bud,
				cancelByIdOnly = spec.cancelByIdOnly == true,
				cancelWindupOnly = spec.cancelWindupOnly == true,
				cancelTrackFollowups = spec.cancelTrackFollowups == true,
			})
			return
		end
		if not fromBranch then
			if baseSpec.windupCancelIdx and idx ~= nil and baseSpec.windupCancelIdx[idx] == true then
				if attacker then
					ParryEngine.cancelAttackerThreats(attacker, key, ("WindupCancel=%s"):format(tostring(idx)), { cancelWindupOnly = true })
				end
				return
			end
			if ReplicatorCatalog.isUniversalCancel(props) or (baseSpec.endIdx and idx ~= nil and baseSpec.endIdx[idx] == true) then
				ParryEngine.cancelAttackerThreats(attacker, key, ("End/Cancel=%s"):format(tostring(idx)), {
					replId = props.Id or props.Bud,
					cancelByIdOnly = (props.Id ~= nil or props.Bud ~= nil) and (attacker == nil or key == "Weapons/Bow/Arrow" or key == "Weapons/ThrownTool"),
				})
				return
			end
		elseif ReplicatorCatalog.isUniversalCancel(props) then
			ParryEngine.cancelAttackerThreats(attacker, key, ("UniversalCancel=%s"):format(tostring(idx)), {
				replId = props.Id or props.Bud,
				cancelByIdOnly = (attacker == nil and (props.Id ~= nil or props.Bud ~= nil)),
			})
			return
		end

		if not spec then return end
		if spec.leave and attacker then
			ParryEngine.dangerZones[attacker] = { till = now + spec.leave, radius = spec.radius }
		end
		if spec.requirePropTrue and props[spec.requirePropTrue] ~= true then return end
		if spec.ignoreIfPropTrue and props[spec.ignoreIfPropTrue] == true then return end
		if spec.onlyIfVictim and ReplicatorCatalog.victimOf(props) ~= myChar then return end
		if spec.ignoreWallHit and props.Normal ~= nil and props.Body == nil and props.Victim ~= myChar then
			if spec.snapLockon and attacker then
				ParryEngine.activeThreats[("LOCK:%s:%s"):format(instUid(attacker), spec.snapLockon)] = nil
			end
			return
		end
		if spec.snapLockon and attacker then
			ParryEngine.activeThreats[("LOCK:%s:%s"):format(instUid(attacker), spec.snapLockon)] = nil
		end

		-- Special multi-object / custom prop dispatch
		if spec.special and handleSpecialBranch(key, spec, props, attacker, bodyModel, entityCat, myChar, myHrp, now) then
			return
		end

		local preElapsed = computeT0PreElapsed(props)
		local runtimeUnparry = hasRuntimeUnparryable(attacker, props)

		-- 3. Ranged Target Lock-On (Bow/Target, Glock/Target)
		if spec.kind == "lockon" then
			if not S.parry.parryProjectiles then return end
			local targetsMe = (props.Victim == myChar) or (props.Target == myChar)
			if not targetsMe then
				local atPos = (typeof(props.At) == "Vector3" and props.At) or (typeof(props.At) == "Instance" and props.At:IsA("BasePart") and props.At.Position) or nil
				if atPos then targetsMe = ((atPos - myHrp.Position).Magnitude <= 6.5) end
			end
			if not targetsMe then return end

			local lockDelay = math.clamp(tonumber(props.Time) or spec.defaultTime or 0.25, 0.06, 2.0)
			if spec.flightSpeed and attacker then
				local attRoot = GameAdapter.getModelRoot(attacker)
				if attRoot then
					local d = (myHrp.Position - attRoot.Position).Magnitude
					lockDelay = lockDelay + math.clamp(d / spec.flightSpeed, 0, 1.2)
				end
			end
			-- NEVER merge Weapons/Glock/Target into a paused Glock ANIM track (spd=0 freezes skipPaused until eta=-14ms!).
			-- Instead, cancel & suppress any competing ranged ANIM track for this attacker and own timing cleanly via LOCKON!
			if attacker then
				engineState.lastLockonBy[attacker] = now
				for ak, ath in pairs(ParryEngine.activeThreats) do
					if not ath.canceled and ath.attacker == attacker and ath.channel == "ANIM"
						and (ath.cat == "weapon_ranged" or ath.cat == "skill_ranged" or (ath.src and (ath.src:find("Glock", 1, true) or ath.src:find("DualPistols", 1, true) or ath.src:find("Bow", 1, true))))
					then
						if ath.track and not ath.looped then
							local tm = engineState.triggeredTracks[ath.track]
							if not tm then tm = {}; engineState.triggeredTracks[ath.track] = tm end
							tm[ath.hitIndex or 1] = true
						end
						ath.canceled = true
						ParryEngine.activeThreats[ak] = nil
					end
				end
			end

			local tKey = ("LOCK:%s:%s"):format(instUid(attacker or key), key)
			ParryEngine.activeThreats[tKey] = {
				id                  = newThreatId(),
				key                 = tKey,
				replKey             = key,
				channel             = "LOCKON",
				attacker            = attacker,
				attName             = attacker and attacker.Name or spec.src,
				entityCat           = entityCat,
				hitTime             = now + lockDelay,
				bornAt              = now,
				hitTimeLockedByRepl = true,
				lockedOnMe          = true,
				src                 = spec.src or key,
				reach               = spec.range or 120,
				width               = (spec.radius or 4.5) * 2,
				shape               = "lockon",
				resp                = runtimeUnparry and "dodge" or (spec.resp or "parry"),
				unparryable         = (spec.unparryable == true) or runtimeUnparry,
				guardbreak          = (props.Heavy == true) or (props.Power == true),
				jitterSec           = sampleJitterSec(),
			}
			return
		end

		-- 4. 3D Moving Projectiles
		if spec.kind == "projectile" then
			if not S.parry.parryProjectiles then return end
			local isWindup = (spec.isWindup == true) or (spec.windupIdx and idx ~= nil and spec.windupIdx[idx] ~= nil)
			local isSteer  = (spec.isSteer == true) or (spec.steerIdx and idx ~= nil and spec.steerIdx[idx] == true)
			local isLaunch = (spec.isLaunch == true)
				or (spec.launchIdx and idx ~= nil and spec.launchIdx[idx] == true)
				or (idx == nil and spec.defaultLaunch == true)

			local origin, dir, velSpeed, live = extractOriginAndDir(props, attacker, bodyModel, myHrp.Position)
			if not origin then return end

			if key == "Abilities/Technique-Extinguishment/Angel/Judgement" and idx == "Build" and attacker and tonumber(props.Scale) then
				engineState.judgementScale[attacker] = tonumber(props.Scale)
			end

			if isWindup and not isLaunch then
				local baseWindup = (spec.timeField and tonumber(props[spec.timeField]))
					or tonumber(props.Windup or props.Release or props.Blow or props.Charge or props.Build or props.Launch or props.Time)
					or (spec.windupIdx and idx ~= nil and tonumber(spec.windupIdx[idx]))
					or tonumber(spec.delay) or 0.40
				-- Flood Charge uses Clasp + Hold + Kick
				if props.Clasp or props.Hold or props.Kick then
					baseWindup = (tonumber(props.Clasp) or 0.36) + (tonumber(props.Hold) or 0.16) + (tonumber(props.Kick) or 0.06)
				end
				local wReach = tonumber(spec.windupReach) or 16
				local distNow = (origin - myHrp.Position).Magnitude
				if distNow <= wReach then
					local flightAdd = (distNow > 6) and (distNow / math.max(tonumber(spec.speed) or 165, 60)) or 0
					local wDelay = math.clamp(baseWindup + flightAdd - preElapsed, 0.05, 2.2)
					local tKey = ("PWIND:%s:%s"):format(instUid(attacker or origin), key)
					ParryEngine.activeThreats[tKey] = {
						id                  = newThreatId(),
						key                 = tKey,
						replKey             = key,
						channel             = "REPL_WINDUP",
						attacker            = attacker,
						attName             = attacker and attacker.Name or (spec.src or key),
						entityCat           = entityCat,
						origin              = not live and origin or nil,
						dir                 = not live and dir or nil,
						maxDy               = wReach > 24 and wReach or nil,
						hitTime             = now + wDelay,
						bornAt              = now,
						t0CompSec           = preElapsed,
						hitTimeLockedByRepl = true,
						-- casters turn to us while charging: two live hits began with their back to us
						lockedOnMe          = live and wReach > 24 and npcIsAfterMe(attacker),
						src                 = (spec.src or key) .. ":Charge",
						reach               = math.max(wReach, 14),
						width               = math.max((spec.radius or 4.5) * 2.2, 9.0),
						shape               = (wReach > 24) and "cone" or "ray",
						resp                = (spec.unparryable or runtimeUnparry) and "dodge" or (spec.resp or "parry"),
						unparryable         = (spec.unparryable == true) or runtimeUnparry,
						blockBypass         = (spec.blockBypass == true) or (spec.unparryable == true) or runtimeUnparry,
						guardbreak          = spec.guardbreak == true,
						preferLateral       = spec.preferLateral == true,
						jitterSec           = sampleJitterSec(),
					}
				end
				return
			end

			if isSteer then
				local updated = false
				for _, proj in pairs(ParryEngine.activeProjectiles) do
					if proj.replKey == key and (not attacker or proj.attacker == attacker)
						and (props.Id == nil or proj.replId == props.Id) and not proj.triggered
					then
						local el = math.max(0, now - proj.bornAt)
						local _, tr = HitboxMath.getProjectilePos(proj, el)
						if typeof(props.Origin) == "Vector3" then proj.origin = props.Origin end
						if typeof(props.Direction) == "Vector3" and props.Direction.Magnitude > 1e-3 then
							proj.dir = props.Direction.Unit
						elseif dir then
							proj.dir = dir
						end
						if tonumber(props.Range) then
							proj.maxRange = tonumber(props.Range)
						else
							proj.maxRange = math.max(4, proj.maxRange - tr)
						end
						if tonumber(props.Speed) and tonumber(props.Speed) > 1 then
							proj.speed = tonumber(props.Speed)
						end
						proj.bornAt = now
						updated = true
					end
				end
				if updated then return end
			end

			if (isLaunch or isSteer) and dir then
				if attacker then
					ParryEngine.activeThreats[("PWIND:%s:%s"):format(instUid(attacker), key)] = nil
				end
				local speed = tonumber(props.Speed) or velSpeed or spec.speed or 145
				local maxRange = tonumber(props.Range or props.Out or props.Distance or props.Len or props.Deep)
					or (typeof(props.To) == "Vector3" and (props.To - origin).Magnitude)
					or (tonumber(props.Life) and tonumber(props.Life) * speed)
					or spec.range or 140
				local radius = tonumber(props.Radius)
					or ((not spec.ignorePropSize) and tonumber(props.Size))
					or (tonumber(props.Width) and tonumber(props.Width) * 0.5)
					or (tonumber(props.Length) and tonumber(props.Length) * 0.5)
					or spec.radius or 4.5
				if key == "Abilities/Technique-Extinguishment/Angel/Judgement" and attacker and engineState.judgementScale[attacker] then
					local sc = engineState.judgementScale[attacker]
					if sc > 4.5 then radius = math.max(radius, 7.5) end
					engineState.judgementScale[attacker] = nil
				end
				spawnProjectileRecord(key, spec, props, attacker, entityCat, origin, dir, speed, maxRange, radius, preElapsed, now, props.Id or props.Bud, spec.delayOffset or 0)
			end
			return
		end

		-- 5. Combat/Indicator (Glint / Red Critical Flash)
		if spec.kind == "indicator" then
			if not attacker then return end
			local isCrit = (props.Spot == "Critical") or (props.Critical == true)
			local existing = findMatchingAnimThreat(attacker, nil, isCrit and 0.36 or 0.27, 0.75, now)
			if existing then
				if isCrit then existing.guardbreak = true end
				if runtimeUnparry then
					existing.unparryable = true
					existing.resp = "dodge"
				end
				return
			end
			-- If attacker ALREADY has a recently triggered threat (e.g. Tanto:M1_1 we just raised Block for!),
			-- do NOT spawn a phantom IND:* threat that would drop Block or burn Dash!
			if not runtimeUnparry then
				local lastTr = engineState.lastTriggeredBy[attacker]
				if lastTr and (now - lastTr.at) <= 0.48 then
					return
				end
				for _, th in pairs(ParryEngine.activeThreats) do
					if not th.canceled and th.attacker == attacker and th.triggered and (now - (th.triggeredAt or 0)) <= 0.48 then
						return
					end
				end
			end
			local delaySec = isCrit and (spec.critDelay or 0.36) or (spec.normalDelay or 0.27)
			local reach = isCrit and (spec.critReach or 12.0) or (spec.normalReach or 9.0)
			local tKey = ("IND:%s"):format(instUid(attacker))
			ParryEngine.activeThreats[tKey] = {
				id          = newThreatId(),
				key         = tKey,
				replKey     = key,
				channel     = "INDICATOR",
				attacker    = attacker,
				attName     = attacker.Name,
				entityCat   = entityCat,
				hitTime     = now + delaySec,
				bornAt      = now,
				src         = isCrit and "Indicator:Critical" or "Indicator:Glint",
				reach       = reach,
				width       = 8.0,
				shape       = "lane",
				resp        = runtimeUnparry and "dodge" or "parry",
				unparryable = runtimeUnparry,
				guardbreak  = isCrit,
				jitterSec   = sampleJitterSec(),
			}
			return
		end

		-- 6. Beams, AoEs & Phased Melee Telegraphs
		if spec.kind == "beam" or spec.kind == "aoe" or spec.kind == "melee_tele" then
			if spec.kind == "aoe" and not S.parry.parryAoE then return end
			if spec.kind == "beam" and not S.parry.parryProjectiles then return end

			local delaySec = nil
			if spec.paceBase then
				local pace = tonumber(props.Pace or props.Speed) or spec.defaultPace or 1.0
				delaySec = math.clamp(spec.paceBase / math.max(pace, 0.25), 0.04, 2.5)
			end
			if not delaySec and spec.usePropsTime then
				local rawT = (spec.timeField and tonumber(props[spec.timeField])) or tonumber(props.Time or props.In or props.Delay)
				if rawT then delaySec = math.clamp(rawT, 0.04, 2.5) end
			end
			if not delaySec then
				if spec.delay ~= nil then
					delaySec = tonumber(spec.delay)
				elseif spec.strikeIdx and idx ~= nil and spec.strikeIdx[idx] ~= nil then
					delaySec = tonumber(spec.strikeIdx[idx])
				elseif spec.windupIdx and idx ~= nil and spec.windupIdx[idx] ~= nil then
					delaySec = tonumber(spec.windupIdx[idx])
				elseif idx == nil or (not spec.strikeIdx and not spec.windupIdx) then
					delaySec = tonumber(props.Delay or props.Windup or props.Time) or spec.defaultStrike
				end
			end
			if not delaySec then return end

			local isUnparry = runtimeUnparry or (spec.unparryable == true)
			local isDirectVictim = (ReplicatorCatalog.victimOf(props) == myChar)
			local origin, dir, _, live = extractOriginAndDir(props, attacker, bodyModel, myHrp.Position)
			if spec.usePropsToAsCenter then
				local impactPt = props.To or props.Strike or props.At or props.Target
				if typeof(impactPt) == "Vector3" then
					origin = impactPt
				end
			end
			-- Dynamic dive ETA for AirKick / FistAerialDown (Movers/AirKick DiveSpeed = 82 st/s)
			if spec.diveSpeed and origin then
				local diveDist = (myHrp.Position - origin).Magnitude
				local maxFly = math.clamp(tonumber(props.Fly or props.Flight) or delaySec or 0.32, 0.04, 0.80)
				delaySec = math.clamp(diveDist / spec.diveSpeed, 0.04, maxFly)
			end

			-- An air kick hangs first: 35 recorded ones landed 0.55-0.62 s after Spin at any distance
			if spec.kickDelay and props.Kick == true then delaySec = spec.kickDelay end

			if spec.rushLead then
				delaySec = spec.rushLead + math.max(0.03, ((myHrp.Position - (origin or myHrp.Position)).Magnitude - 6) / 75)
			end

			local shape = spec.shape or (spec.kind == "aoe" and "circle") or (spec.kind == "beam" and "ray") or "lane"
			local reach = tonumber(props.Reach or props.Range or props.Length or props.Len or props.Half)
				or (spec.kind == "aoe" and tonumber(props.Radius))
				or spec.range or spec.reach or spec.radius or 12.0
			if spec.useToRange and typeof(props.To) == "Vector3" and origin then
				reach = math.clamp((props.To - origin).Magnitude, 3.0, math.max(reach, 40.0))
				if spec.backReach and dir then
					origin = origin - dir * spec.backReach
					reach = reach + spec.backReach + 4
				end
			end
			if spec.lockDir and tonumber(props.Speed) and tonumber(props.Time) then
				reach = props.Speed * props.Time + 4
			end
			if spec.isDomain then
				reach = math.max(reach, getLiveDomainRadius(attacker, reach))
			end
			-- Use explicit spec.width when provided (never double lane width by 2x!)
			local width = tonumber(props.Width)
				or spec.width
				or ((tonumber(props.Radius) or spec.radius or 5.0) * (shape == "circle" and 1 or 2))

			-- Deduplicate / sharpen existing ANIM threat from same attacker (or summon body)
			local existing = (attacker or bodyModel) and findMatchingAnimThreat(attacker, bodyModel, delaySec, 1.35, now) or nil
			if existing and math.abs(((existing.hitTime or now) - now) - delaySec) <= 0.30 then
				existing.hitTime = now + math.max(0.01, delaySec - preElapsed)
				existing.t0CompSec = preElapsed
				existing.hitTimeLockedByRepl = true
				existing.replKey = key
				if not live then
					existing.origin, existing.dir = origin or existing.origin, dir or existing.dir
				end
				if reach > (existing.reach or 0) then existing.reach = reach end
				if width > (existing.width or 0) then existing.width = width end
				if isDirectVictim then existing.lockedOnMe = true end
				if isUnparry then
					existing.unparryable = true
					existing.resp = "dodge"
				elseif spec.resp == "dodge" then
					existing.resp = "dodge"
				end
				if spec.blockBypass then existing.blockBypass = true end
				if spec.isGrab then existing.isGrab = true end
				if spec.preferLateral then existing.preferLateral = true end
				if spec.guardbreak then existing.guardbreak = true end
				return
			end

			if live and not spec.lockDir then origin, dir = nil, nil end
			spawnTimedThreat(key, spec, props, attacker, entityCat, origin, dir, delaySec, reach, width, shape, preElapsed, now, idx, isDirectVictim)
		end
	end

	parry.recordServerOutcome = recordServerOutcome
end
