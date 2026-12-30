-- Insta Kill. Risky, off by default.
return function(ctx)
	local farm = ctx.farm
	local Workspace = game:GetService("Workspace")
	local CollectionService = game:GetService("CollectionService")
	local LocalPlayer = ctx.LocalPlayer
	local AC_LIMITS = ctx.AC_LIMITS
	local S = ctx.S
	local Automation = farm.Automation
	local InstaKill = farm.InstaKill
	local GameAdapter = ctx.GameAdapter
	local ParryEngine = ctx.ParryEngine
	local Movement = ctx.Movement
	local present = farm.present
	local targetBlacklist = farm.targetBlacklist
	local ikPending = farm.ikPending
	local IK_COL_OWNED = farm.IK_COL_OWNED
	local IK_COL_UNOWNED = farm.IK_COL_UNOWNED
	local ikChamsPool = farm.ikChamsPool
	local getIkChamSlot = farm.getIkChamSlot
	local clearIkChams = farm.clearIkChams
	local resetInstaKillState = farm.resetInstaKillState
	local slotCooldownUntil = farm.slotCooldownUntil
	local RaidHelper = farm.RaidHelper
	local missionState = farm.missionState
	local sustainState = farm.sustainState
	local dismountUnderneathIfNeeded = farm.dismountUnderneathIfNeeded
	local stopChargingCe = farm.stopChargingCe
	local EXECUTE_REACH = farm.EXECUTE_REACH
	local isDownedExecuteTarget = farm.isDownedExecuteTarget
	local isHostilePvETarget = farm.isHostilePvETarget
	local getPrettyEnemyName = farm.getPrettyEnemyName

	-- ========================================================================
	-- NETWORK-OWNERSHIP INSTA KILL ENGINE (ANTI-POISONING & RECOVERY-AWARE)
	-- ========================================================================
	local hasIsNetOwner    = (type(isnetworkowner) == "function")
	local hasSetSimRadius  = (type(setsimulationradius) == "function")
	local hasSetHiddenProp = (type(sethiddenproperty) == "function")

	local function isEntityNetworkOwned(hrp)
		if not hrp or not hrp.Parent or hrp.Anchored then
			return false
		end
		-- isnetworkowner alone also says yes to other players; a body we really simulate is never received
		local okAge, recAge = pcall(function() return hrp.ReceiveAge end)
		if not okAge or recAge ~= 0 then return false end
		if hasIsNetOwner then
			local ok, owned = pcall(isnetworkowner, hrp)
			return ok and owned == true
		end
		return true
	end
	InstaKill.isEntityNetworkOwned = isEntityNetworkOwned

	local function claimSimulationRadius(now)
		if (now - farm.lastSimPulseAt) < 0.15 then return end
		farm.lastSimPulseAt = now
		if hasSetHiddenProp then
			pcall(sethiddenproperty, LocalPlayer, "MaximumSimulationRadius", 1000)
			pcall(sethiddenproperty, LocalPlayer, "SimulationRadius", 1000)
		end
		if hasSetSimRadius then
			pcall(setsimulationradius, 1000, 1000)
		end
	end

	local function stepInstaKill(myChar, myHrp, now)
		-- 1. Poll pending kill confirmations & restore local HP if server rejected after 0.95s
		for model, rec in pairs(ikPending) do
			local attrHp = model and model.Parent and tonumber(model:GetAttribute("Health")) or nil
			if not model or not model.Parent or model:GetAttribute("Died") == true or (attrHp ~= nil and attrHp <= 0) then
				if (rec.tries or 0) > 0 then
					InstaKill.kills = InstaKill.kills + 1
					farm.postKillLootUntil = math.max(farm.postKillLootUntil, now + AC_LIMITS.automation.postKillLootHoldSec)
				end
				ikPending[model] = nil
			elseif (rec.tries or 0) > 0 and now >= (rec.restoreAt or 0) then
				if rec.hum and rec.hum.Parent and rec.hum.Health <= 0 and (tonumber(rec.beforeHp) or 0) > 0 then
					pcall(function() rec.hum.Health = rec.beforeHp end)
				end
				rec.tries = 0
				rec.refused = (rec.refused or 0) + 1
				rec.backoffUntil = rec.refused >= 3 and math.huge or now + 0.35 -- three refusals: leave this enemy to Execute
			end
		end

		if not S.farm.instaKill then
			if next(ikPending) ~= nil then
				resetInstaKillState()
			else
				clearIkChams(false)
				InstaKill.status = "Off"
				InstaKill.ownedNearby = 0
				InstaKill.totalNearby = 0
			end
			return
		end

		if not myChar or not myHrp then
			clearIkChams(false)
			InstaKill.status = "Waiting for character..."
			return
		end

		claimSimulationRadius(now)

		local myPos = myHrp.Position
		local maxRange = math.clamp(tonumber(S.farm.instaKillRange) or 120, 15, 250)
		local rawThreshold = math.clamp(tonumber(S.farm.instaKillThreshold) or 85, 5, 100)

		local seen = {}
		local pool = {}
		local world = Workspace:FindFirstChild("World")
		for _, folder in ipairs(present(world and world:FindFirstChild("Entities"), world and world:FindFirstChild("Missions"))) do
			if folder then
				for _, m in ipairs(folder:GetChildren()) do
					if m:IsA("Model") and not seen[m] then
						seen[m] = true
						pool[#pool + 1] = m
					end
				end
			end
		end
		for _, b in ipairs(CollectionService:GetTagged("Boss")) do
			local bm = b:IsA("Model") and b or (b.Parent and b.Parent:IsA("Model") and b.Parent or nil)
			if bm and not seen[bm] then
				seen[bm] = true
				pool[#pool + 1] = bm
			end
		end

		local totalNear, ownedNear = 0, 0
		local activeActionLabel = nil
		local waitingLabel = nil
		local closestWaitDist = math.huge
		local glowCandidates = {}

		for _, m in ipairs(pool) do
			local okT, hrp, curHp, maxHp, isBoss = isHostilePvETarget(m, myChar, false, now)
			local hum = okT and m:FindFirstChildOfClass("Humanoid") or nil
			if okT and hrp and hum then
				local dist = (hrp.Position - myPos).Magnitude
				if dist <= maxRange then
					totalNear = totalNear + 1
					local owned = isEntityNetworkOwned(hrp)
					if owned then
						ownedNear = ownedNear + 1
					end
					glowCandidates[#glowCandidates + 1] = { model = m, owned = owned, dist = dist }

					local effThreshold = isBoss and math.min(rawThreshold, 92) or rawThreshold
					local hpPct = (curHp / math.max(maxHp, 1)) * 100
					local damaged = (curHp < maxHp - 0.5)
					local thresholdMet = (not isBoss and rawThreshold >= 100) or (damaged and hpPct <= effThreshold)
					local labelName = getPrettyEnemyName(m)

					-- Auto-finish downed Curse Users / Sorcerers when within Execute reach
					if isDownedExecuteTarget(m, curHp) and dist <= EXECUTE_REACH and (now - farm.lastExecuteAt) >= 0.65 then
						if not Automation.shouldYieldToDefense(now) then
							farm.lastExecuteAt = now
							GameAdapter.tapAction("Execute")
							activeActionLabel = ("Finishing %s..."):format(labelName)
						end
					end

					if thresholdMet and owned then
						local rec = ikPending[m]
						if not rec then
							rec = { hum = hum, beforeHp = curHp, tries = 0, nextTryAt = 0, restoreAt = 0, backoffUntil = 0 }
							ikPending[m] = rec
						else
							rec.hum = hum
						end

						if now >= (rec.backoffUntil or 0) then
							if rec.tries < 8 and now >= (rec.nextTryAt or 0) then
								if rec.tries == 0 and hum.Health > 0 then
									rec.beforeHp = hum.Health
									rec.restoreAt = now + 0.95
								end
								rec.tries = rec.tries + 1
								rec.nextTryAt = now + 0.08
								InstaKill.attempts = InstaKill.attempts + 1
								pcall(function()
									hum:ChangeState(Enum.HumanoidStateType.Dead)
									hum.Health = 0
								end)
							end
							activeActionLabel = ("Killing %s (%d%% HP)"):format(labelName, math.clamp(math.floor(hpPct + 0.5), 0, 100))
						elseif rec.refused and rec.refused >= 3 then
							waitingLabel = ("Skipped %s, the server refused 3 times"):format(labelName)
						end
					elseif dist < closestWaitDist then
						closestWaitDist = dist
						if not thresholdMet then
							waitingLabel = ("Waiting %s <= %d%% (now %d%%)"):format(
								labelName, math.floor(effThreshold + 0.5), math.clamp(math.floor(hpPct + 0.5), 0, 100)
							)
						else
							waitingLabel = ("The server runs %s, finishing it once it's down"):format(labelName)
						end
					end
				end
			end
		end

		-- Render ownership Highlight chams on nearest 12 hostile enemies (Green = ours, Red = not ours)
		if #glowCandidates > 1 then
			table.sort(glowCandidates, function(a, b) return a.dist < b.dist end)
		end
		local glowUsed = math.min(#glowCandidates, 12)
		for i = 1, glowUsed do
			local g = glowCandidates[i]
			local hl = getIkChamSlot(i)
			local col = g.owned and IK_COL_OWNED or IK_COL_UNOWNED
			hl.Adornee = g.model
			hl.FillColor = col
			hl.OutlineColor = col
			hl.Enabled = true
		end
		for j = glowUsed + 1, #ikChamsPool do
			local hl = ikChamsPool[j]
			if hl then
				hl.Enabled = false
				hl.Adornee = nil
			end
		end

		InstaKill.totalNearby = totalNear
		InstaKill.ownedNearby = ownedNear
		InstaKill.status = activeActionLabel
			or waitingLabel
			or (("Ready · %d/%d owned · %d kills"):format(ownedNear, totalNear, InstaKill.kills))
	end

	local function engageEnemy(myChar, myHrp, targetModel, targetHrp, curHp, maxHp, dt, now)
		local lim = AC_LIMITS.automation

		-- 12-second zero-damage anti-stuck watchdog (QoL #4, EC-039). Time spent defending doesn't count
		local yieldDef, yieldReason = Automation.shouldYieldToDefense(now)
		if yieldDef then farm.engagedLastDropAt = farm.engagedLastDropAt + dt end
		if farm.engagedTarget ~= targetModel then
			farm.engagedTarget = targetModel
			farm.engagedBestHp = curHp
			farm.engagedLastDropAt = now
		elseif curHp < farm.engagedBestHp - 0.5 then
			farm.engagedBestHp = curHp
			farm.engagedLastDropAt = now
		elseif (now - farm.engagedLastDropAt) >= (lim.stuckTimeoutSec * 0.5) and (now - farm.lastUnsheatheAt) >= 4.0 and (targetHrp.Position - myHrp.Position).Magnitude <= 18 then
			farm.lastUnsheatheAt = now
			GameAdapter.tapAction("Weapon")
		elseif (now - farm.engagedLastDropAt) >= lim.stuckTimeoutSec and (targetHrp.Position - myHrp.Position).Magnitude <= 18 then
			targetBlacklist[targetModel] = now + math.min(lim.blacklistDurationSec, 8.0)
			farm.engagedTarget = nil
			return false
		end

		stopChargingCe()

		-- Step out of a burst or burning ground; guard and dash keep working on the way
		local zone = ParryEngine.dangerZones[targetModel]
		if zone and now < zone.till and (now - (GameAdapter.lastDashFireAt or 0)) >= lim.dodgeYieldSec then
			local away = (myHrp.Position - targetHrp.Position) * Vector3.new(1, 0, 1)
			away = (away.Magnitude > 0.1) and away.Unit or -targetHrp.CFrame.LookVector
			local out = targetHrp.Position + away * (zone.radius + 3)
			if RaidHelper.isActive() then out = RaidHelper.clampPos(out, now) end
			Movement.setFarmDriving(true)
			Movement.stepTowardPoint(myChar, myHrp, out, S.move.tweenSpeed, dt, 0, targetHrp.Position)
			Automation.status = "Stepping out of danger..."
			return true
		end

		-- Yield CFrame lock during directional dodge roll so we evade unblockables cleanly (EC-016)
		if yieldReason == "rolling" then
			Movement.setFarmDriving(false)
			Automation.status = "Evading unblockable attack..."
			return true
		end

		-- Downed enemy -> approach within 4.2st & Execute (B) (EC-041)
		local downed = isDownedExecuteTarget(targetModel, curHp)
		if downed and sustainState.spareDowned then
			targetBlacklist[targetModel] = now + 30.0
			farm.engagedTarget = nil
			return false
		end
		local distSetting = math.clamp(tonumber(S.farm.distance) or 6, 3, 14)
		local style = tostring(S.farm.style or "Stay Below")
		local tCF = targetHrp.CFrame
		local tPos = tCF.Position

		local desiredPos
		if downed then
			dismountUnderneathIfNeeded(myChar, myHrp)
			desiredPos = tPos - (tCF.LookVector * 3.2) + Vector3.new(0, 0.5, 0)
		elseif style == "Stay Below" then
			local backFlat = Vector3.new(tCF.LookVector.X, 0, tCF.LookVector.Z)
			backFlat = (backFlat.Magnitude > 0.01) and backFlat.Unit or Vector3.new(0, 0, -1)
			local yOff = math.clamp(distSetting, 3.0, 8.0)
			local floorMin = (AC_LIMITS.automation.voidFloorY or -180) + 6
			-- Tiny 0.45-stud horizontal offset prevents CFrame.lookAt vertical singularity while keeping us directly beneath target
			desiredPos = Vector3.new(
				tPos.X - backFlat.X * 0.45,
				math.max(tPos.Y - yOff, floorMin),
				tPos.Z - backFlat.Z * 0.45
			)
			farm.underneathActive = ((tPos - myHrp.Position).Magnitude <= distSetting + 10)
		elseif style == "Hover Above" then
			dismountUnderneathIfNeeded(myChar, myHrp)
			desiredPos = tPos + Vector3.new(0, math.clamp(distSetting, 5.0, 7.5), 0) -- EC-040
		elseif style == "Circle Around" then
			dismountUnderneathIfNeeded(myChar, myHrp)
			local ang = now * 1.85
			desiredPos = tPos + Vector3.new(math.cos(ang) * distSetting, 0.6, math.sin(ang) * distSetting)
		else
			dismountUnderneathIfNeeded(myChar, myHrp)
			desiredPos = (tCF * CFrame.new(0, 0.4, distSetting)).Position
		end

		local inRaidNow = RaidHelper.isActive()
		if inRaidNow then
			desiredPos = RaidHelper.clampPos(desiredPos, now)
		end

		local rawDist = (tPos - myHrp.Position).Magnitude
		-- Server rubberband guard: if moving toward target snaps us backward >=14 studs repeatedly, blacklist target
		local rb = missionState.rbTrack
		if not rb or rb.target ~= targetModel or (now - (rb.at or 0)) > 4.0 then
			rb = { target = targetModel, lastDist = rawDist, count = 0, at = now }
			missionState.rbTrack = rb
		else
			if Movement.farmDriving and rawDist > 18 and (rawDist - rb.lastDist) >= 14.0 then
				rb.count = rb.count + 1
				rb.at = now
				if rb.count >= 3 then
					targetBlacklist[targetModel] = now + 20.0
					missionState.rbTrack = nil
					Movement.setFarmDriving(false)
					Automation.status = "Skipping unreachable target..."
					return false
				end
			end
			rb.lastDist = rawDist
		end
		if not Movement.isLocalInCombat(myChar) or not (GameAdapter.SafeZone and GameAdapter.SafeZone.At and GameAdapter.SafeZone.At(desiredPos)) then
			Movement.setFarmDriving(true)
			local lift = (rawDist > 38 and style ~= "Stay Below" and not missionState.active and not inRaidNow) and 22 or 0
			Movement.stepTowardPoint(myChar, myHrp, desiredPos, S.move.tweenSpeed, dt, lift, tPos)
		end

		-- Aim camera toward target when Hover Above or Stay Below so vertical M1 & skill raycasts connect cleanly
		local cam = Workspace.CurrentCamera
		if (style == "Hover Above" or style == "Stay Below") and rawDist <= 16 and cam and cam.CameraType == Enum.CameraType.Custom then
			pcall(function()
				cam.CFrame = CFrame.lookAt(cam.CFrame.Position, tPos)
			end)
		end

		local enemyLabel = getPrettyEnemyName(targetModel)
		local hpPct = math.clamp(math.floor((curHp / math.max(maxHp, 1)) * 100 + 0.5), 0, 100)
		Automation.status = downed
			and ("Finishing %s..."):format(enemyLabel)
			or ("Fighting %s (%d%% HP)"):format(enemyLabel, hpPct)

		-- Auto-equip combat stance / unsheathe weapon (Z) early on approach — applies to ALL weapons including Fist & Feral (EC-036, ChargedPunch:166)
		if rawDist <= 45 and myChar:GetAttribute("HasWeapon") ~= true and not yieldDef then
			if (now - farm.lastUnsheatheAt) >= 0.85 then
				farm.lastUnsheatheAt = now
				GameAdapter.tapAction("Weapon")
			end
		end

		-- Offensive actions (skills up to 26st, melee M1/Critical inside close range; clear of defense-yield and counter-stance)
		if rawDist > 26 then return true end
		if yieldDef then return true end
		if ParryEngine.isInCounterStance(targetModel, now) then -- EC-014
			Automation.status = ("Waiting out %s's counter..."):format(enemyLabel)
			return true
		end

		local defState = GameAdapter.getDefenseState()
		if not defState.ok then return true end

		-- Ensure combat stance / weapon (Z) is drawn before swinging
		if myChar:GetAttribute("HasWeapon") ~= true then
			if (now - farm.lastUnsheatheAt) >= 0.85 then
				farm.lastUnsheatheAt = now
				GameAdapter.tapAction("Weapon")
			end
			return true
		end

		if downed then
			if (now - farm.lastExecuteAt) >= 0.65 and rawDist <= EXECUTE_REACH then
				farm.lastExecuteAt = now
				GameAdapter.tapAction("Execute")
			end
			return true
		end

		-- Critical (R) only on an enemy we just parried: it can't be cancelled, and otherwise 8 of 43 got parried back (EC-037)
		local staggered = now < (ParryEngine.staggeredUntil[targetModel] or 0)
		if staggered and (now - farm.lastHeavyAt) >= lim.heavyCooldownSec and rawDist <= 10.5 then
			farm.lastHeavyAt = now
			GameAdapter.tapAction("Critical")
			return true
		end

		-- Optimized round-robin Hotbar Skill Rotation (Slot 1..Slot 8, real CD/CE check & target Aim lock) (EC-038)
		if type(S.farm.skills) == "table" and not defState.inAction and (now - farm.lastSkillAt) >= lim.skillGapSec then
			local startIdx = ((sustainState.skillCursor or 0) % 8) + 1
			for offset = 0, 7 do
				local slotIdx = ((startIdx + offset - 1) % 8) + 1
				if S.farm.skills["Slot " .. slotIdx] == true and now >= (slotCooldownUntil[slotIdx] or 0) then
					local fired = GameAdapter.fireHotbarSlot(slotIdx, tPos)
					if fired then
						slotCooldownUntil[slotIdx] = now + 0.85
						sustainState.skillCursor = slotIdx
						farm.lastSkillAt = now
						return true
					end
				end
			end
		end

		-- Standard M1 Combo String. Without Feint (1.48 s cooldown) a punch can't be cancelled into a block, so wait for it
		if (staggered or not defState.feintCd) and (now - farm.lastM1At) >= lim.attackCadenceSec and rawDist <= 11.5 then
			farm.lastM1At = now
			local lookDir = (tPos - myHrp.Position)
			lookDir = (lookDir.Magnitude > 0.05) and lookDir.Unit or myHrp.CFrame.LookVector
			GameAdapter.tapAction("M1", "Default", lookDir)
		end

		return true
	end

	farm.stepInstaKill = stepInstaKill
	farm.engageEnemy = engageEnemy
end
