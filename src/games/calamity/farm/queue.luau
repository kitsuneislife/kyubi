-- The priority queue: one activity at a time.
return function(ctx)
	local farm = ctx.farm
	local RunService = game:GetService("RunService")
	local Workspace = game:GetService("Workspace")
	local UserInputService = game:GetService("UserInputService")
	local HttpService = game:GetService("HttpService")
	local LocalPlayer = ctx.LocalPlayer
	local AC_LIMITS = ctx.AC_LIMITS
	local S = ctx.S
	local isAliveEpoch = ctx.isAliveEpoch
	local regConn = ctx.regConn
	local regTask = ctx.regTask
	local Automation = farm.Automation
	local InstaKill = farm.InstaKill
	local GameAdapter = ctx.GameAdapter
	local Movement = ctx.Movement
	local tapKeyCodeSafe = farm.tapKeyCodeSafe
	local getRemote = farm.getRemote
	local ikPending = farm.ikPending
	local isFarmRunning = farm.isFarmRunning
	local RaidHelper = farm.RaidHelper
	local missionState = farm.missionState
	local sustainState = farm.sustainState
	local vouchState = farm.vouchState
	local releaseActivePromptHold = farm.releaseActivePromptHold
	local dismountUnderneathIfNeeded = farm.dismountUnderneathIfNeeded
	local stopChargingCe = farm.stopChargingCe
	local leaveShrineIfOwned = farm.leaveShrineIfOwned
	local haltAllAutomation = farm.haltAllAutomation
	local checkAutoSimpleDomain = farm.checkAutoSimpleDomain
	local triggerPromptSafe = farm.triggerPromptSafe
	local findNearestClaimableLoot = farm.findNearestClaimableLoot
	local runShrineStatSession = farm.runShrineStatSession
	local scanNearestEnemy = farm.scanNearestEnemy
	local stepInstaKill = farm.stepInstaKill
	local engageEnemy = farm.engageEnemy
	local stepWaveRaids = farm.stepWaveRaids
	local stepBossFarm = farm.stepBossFarm
	local getActivePickupCar = farm.getActivePickupCar
	local reconcileMissionTransitState = farm.reconcileMissionTransitState
	local isInActiveMission = farm.isInActiveMission
	local stepPhoneJobs = farm.stepPhoneJobs
	local stepCursedGrounds = farm.stepCursedGrounds

	-- ========================================================================
	-- MAIN AUTOMATION HEARTBEAT COORDINATOR (ORDERED COOLDOWN PRIORITY QUEUE)
	-- ========================================================================
	regConn(RunService.Heartbeat:Connect(function(dt)
		if not isAliveEpoch() then return end
		ctx.elevateThread() -- EC-001

		local now = os.clock()
		local myChar, myHrp, myHum = GameAdapter.getLocalCharacter()

		-- Keep Raid sub-tab status fresh & run independent Auto Skip Wave during Raid rest phases
		if now - (Automation.raidSummaryAt or 0) >= 0.25 then
			Automation.raidSummaryAt = now
			Automation.raidSummary = RaidHelper.formatSummary()
		end
		if not ctx.StaffPaused and ctx.PlaceRole ~= "menu" then
			RaidHelper.stepAutoSkip(now)
		end

		-- Auto Simple Domain runs whenever Auto Parry or any Auto Farm is active
		local farmOn = isFarmRunning()
		if myChar and myHrp and (S.parry.enabled or farmOn) and not ctx.StaffPaused then
			checkAutoSimpleDomain(myChar, myHrp.Position, now)
		end

		if Automation.unlockingShrine then
			return
		end

		if ctx.StaffPaused then -- EC-093
			haltAllAutomation("Paused (Moderator in server)")
			InstaKill.status = "Paused (Moderator in server)"
			return
		end
		if ctx.PlaceRole == "menu" then -- EC-007
			haltAllAutomation("Waiting to enter game...")
			InstaKill.status = "Waiting to enter game..."
			return
		end
		if ctx.PlaceRole == "ranked" then -- EC-008
			haltAllAutomation("Disabled in Ranked PvP")
			InstaKill.status = "Disabled in Ranked PvP"
			return
		end

		-- Standalone + Auto Farm Insta Kill runs every Heartbeat in PvE gameplay
		if S.farm.instaKill or next(ikPending) ~= nil then
			stepInstaKill(myChar, myHrp, now)
		end

		if not farmOn and not S.farm.autoStats then
			if Movement.farmDriving or farm.chargingCeNow or farm.shrineKneelOwned or farm.underneathActive then
				haltAllAutomation("Idle")
			end
			Automation.activeTask = "None"
			Automation.queueNote = "Auto Farm off"
			return
		end
		if not myChar or not myHrp or not myHum then -- EC-009, QoL #5
			Movement.setFarmDriving(false)
			stopChargingCe()
			farm.underneathActive = false
			Automation.status = "Waiting for character respawn..."
			return
		end

		-- Respect manual typing, dialogue, cutscenes, MissionCover car rides & manual Fly/Fast Travel
		-- Aina talks whenever there's news at a shrine. Points can be spent meanwhile, and standing up ends her scene
		local ainaTalking = LocalPlayer:GetAttribute("Kneeling") ~= nil and LocalPlayer:GetAttribute("StoryScene") == "aina"
		if UserInputService:GetFocusedTextBox() ~= nil
			or (LocalPlayer:GetAttribute("StoryScene") ~= nil and not ainaTalking)
			or LocalPlayer:GetAttribute("InCutscene") == true
			or (myChar:GetAttribute("HeldAt") ~= nil and LocalPlayer:GetAttribute("Kneeling") == nil) -- a shrine holds us too
			or Movement.isManualOverrideActive()
		then
			Movement.setFarmDriving(false)
			stopChargingCe()
			return
		end

		if LocalPlayer:GetAttribute("InDialogue") == true and not ainaTalking then
			Movement.setFarmDriving(false)
			stopChargingCe()
			if farmOn and not ctx.SideQuests.holdDialogue then
				if isInActiveMission() then
					Automation.status = "Answering mission witness..."
					if (now - missionState.lastTalkAdvance) >= 1.8 and (not missionState.pendingTalk or (now - missionState.pendingTalk.at) >= 1.8) then
						missionState.lastTalkAdvance = now
						tapKeyCodeSafe(Enum.KeyCode.E)
					end
				else
					-- Quests talk without this window, so whatever opened only needs closing.
					-- Q closes it, except on a menu where something has to be asked first
					Automation.status = "Closing dialogue..."
					if (now - (sustainState.lastStoryDiagAt or 0)) >= 0.45 then
						sustainState.lastStoryDiagAt = now
						sustainState.dialogTaps = (sustainState.dialogTaps or 0) + 1
						tapKeyCodeSafe((sustainState.dialogTaps % 3 == 0) and Enum.KeyCode.One or Enum.KeyCode.Q)
					end
				end
			end
			return
		end

		reconcileMissionTransitState(now)

		if LocalPlayer:GetAttribute("MissionCover") == true then
			releaseActivePromptHold()
			dismountUnderneathIfNeeded(myChar, myHrp)
			Movement.setFarmDriving(false)
			stopChargingCe()
			Automation.status = missionState.returning and "Returning from mission..." or "Traveling to mission..."
			Automation.jobSummary = "In transit (MissionCover active)"
			return
		end

		-- If attacked while kneeling at a Shrine, stand up immediately so Auto Parry can defend (EC-079).
		-- Also auto-exit Shrine if stuck kneeling after a "Kneel at a shrine" quest or stalled AutoStats session!
		if LocalPlayer:GetAttribute("Kneeling") ~= nil then
			if sustainState.kneelSeenAt == 0 then
				sustainState.kneelSeenAt = now
			end
			if Movement.isLocalInCombat(myChar) then
				leaveShrineIfOwned()
				local shRem = getRemote("Shrine", "RemoteEvent")
				if shRem then pcall(function() shRem:FireServer("leave") end) end
				sustainState.kneelSeenAt = 0
			elseif not farm.shrineBusy then
				local maxWait = S.farm.autoStats and 7.5 or 1.6
				if (now - sustainState.kneelSeenAt) >= maxWait then
					leaveShrineIfOwned()
					local shRem = getRemote("Shrine", "RemoteEvent")
					if shRem then pcall(function() shRem:FireServer("leave") end) end
					if S.farm.autoStats then farm.shrineBackoffTo = now + 12.0 end
					sustainState.kneelSeenAt = 0
				end
			end
		else
			sustainState.kneelSeenAt = 0
		end

		-- 1. Optional Low-HP Underground Breather (< 35% -> 70% HP) + Auto Bandage (S.farm.lowHpSafe)
		--    Stays ~14 studs underground and ~24 studs offset (~28st total): unreachable by melee/AoE/poison
		--    while remaining WELL INSIDE boss aggro/leash radius so boss HP never resets, and holds still
		--    at the pocket so Bandaging & natural HP regen are never interrupted!
		local hpPct = (myHum.Health / math.max(myHum.MaxHealth, 1)) * 100
		if farmOn and S.farm.lowHpSafe == true and myHum.Health > 0 then
			if hpPct < 35 then
				if not farm.lowHpRetreating then
					farm.lowHpRetreating = true
					local tAnchor = nil
					if farm.engagedTarget and farm.engagedTarget.Parent then
						tAnchor = Movement.getModelPos(farm.engagedTarget)
					end
					sustainState.retreatAnchor = tAnchor or myHrp.Position
				end
			elseif hpPct >= 70 then
				farm.lowHpRetreating = false
				sustainState.retreatAnchor = nil
			end
			if farm.lowHpRetreating then
				stopChargingCe()
				Movement.setFarmDriving(true)
				local anchor = sustainState.retreatAnchor or myHrp.Position
				if farm.engagedTarget and farm.engagedTarget.Parent then
					local liveAnchor = Movement.getModelPos(farm.engagedTarget)
					if liveAnchor and (liveAnchor - anchor).Magnitude > 14 then
						anchor = liveAnchor
						sustainState.retreatAnchor = liveAnchor
					end
				end
				local away = Vector3.new(myHrp.Position.X - anchor.X, 0, myHrp.Position.Z - anchor.Z)
				away = (away.Magnitude > 0.25) and away.Unit or Vector3.new(1, 0, 0)
				local floorMin = (AC_LIMITS.automation.voidFloorY or -180) + 14
				local raidBounds = RaidHelper.isActive() and RaidHelper.getArenaBounds(now) or nil
				local safePos = Vector3.new(
					anchor.X + away.X * 24,
					math.max(anchor.Y - 14, floorMin),
					anchor.Z + away.Z * 24
				)
				if raidBounds then safePos = RaidHelper.clampPos(safePos, now) end
				farm.underneathActive = true
				if (safePos - myHrp.Position).Magnitude > 2.5 then
					Movement.stepTowardPoint(myChar, myHrp, safePos, 54, dt, 0)
				else
					myHrp.CFrame = myHrp.CFrame.Rotation + safePos
				end
				myHrp.AssemblyLinearVelocity = Vector3.zero
				myHrp.AssemblyAngularVelocity = Vector3.zero
				Movement.armSoftLanding(0.5)

				local knocked = (myChar:GetAttribute("KnockedDown") == true)
				if not knocked and (now - farm.lastBandageAt) >= 8.0 then
					farm.lastBandageAt = now
					local bandRem = getRemote("Bandaging", "RemoteEvent")
					if bandRem then pcall(function() bandRem:FireServer("start") end) end
				end
				Automation.status = knocked
					and ("Knocked (%d%%), recovering underground"):format(math.floor(hpPct + 0.5))
					or ("Low HP (%d%%), healing underground"):format(math.floor(hpPct + 0.5))
				return
			end
		else
			farm.lowHpRetreating = false
			sustainState.retreatAnchor = nil
		end

		-- 2. Post-Kill / Nearby Loot, Cursed Orb & Yen Sweep (skipped if carrying mission item/body!)
		local carryingNow = (myChar:GetAttribute("CarryBox") ~= nil)
			or (myChar:GetAttribute("MissionItem") ~= nil)
			or (myChar:GetAttribute("Carrying") ~= nil)
		if farmOn and not carryingNow and getActivePickupCar() == nil and not RaidHelper.isActive() then
			if Automation.stepCore(myChar, myHrp, dt, now) then
				stopChargingCe()
				return
			end
		end
		if farmOn and not carryingNow and getActivePickupCar() == nil then
			local inRaidLoot = RaidHelper.isActive()
			local lootRadius = inRaidLoot and 85 or ((now < farm.postKillLootUntil) and 110 or 26)
			local lPrompt, lPos, lLabel, lDist = findNearestClaimableLoot(myHrp.Position, lootRadius)
			if lPrompt and lPos and (not inRaidLoot or RaidHelper.isPointInArena(lPos, false, now)) then
				stopChargingCe()
				dismountUnderneathIfNeeded(myChar, myHrp)
				local maxReach = math.min((tonumber(lPrompt.MaxActivationDistance) or 10) - 1.5, 7.5) -- EC-046
				if lDist > math.max(maxReach, 3.5) then
					Movement.setFarmDriving(true)
					local targetLootPos = lPos + Vector3.new(0, 2.4, 0)
					if inRaidLoot then targetLootPos = RaidHelper.clampPos(targetLootPos, now) end
					Movement.stepTowardPoint(myChar, myHrp, targetLootPos, S.move.tweenSpeed, dt, 0)
				else
					Movement.setFarmDriving(false)
					if triggerPromptSafe(lPrompt, now) then
						Automation.stats.loots = Automation.stats.loots + 1
					end
				end
				Automation.status = ("Claiming %s (%dm)"):format(tostring(lLabel), math.floor(lDist + 0.5))
				return
			end
		end

		-- 3. Shrine Auto-Stats when out of combat & threshold met (EC-071..EC-080)
		if S.farm.autoStats and not RaidHelper.isActive() and not isInActiveMission() and getActivePickupCar() == nil then
			if runShrineStatSession(myChar, myHrp, dt, now) then
				stopChargingCe()
				return
			end
		end

		-- 3B. Auto-Vouch for School-Route Grade Promotion when GradeExp is 100% full
		--     Uses GuideNext JSON pin first (works even when the marked Kaisen NPC is streamed out!),
		--     falling back to live Workspace.World.Entities scan.
		local phoneVouchBlocked = tostring(missionState.phoneNote or ""):lower():find("vouch", 1, true) ~= nil
		if farmOn and not RaidHelper.isActive() and not isInActiveMission() and getActivePickupCar() == nil
			and (phoneVouchBlocked or not Movement.isLocalInCombat(myChar))
		then
			local gExp = tonumber(LocalPlayer:GetAttribute("GradeExp")) or 0
			local gNext = tonumber(LocalPlayer:GetAttribute("GradeExpNext")) or 0
			if (gNext > 0 and gExp >= gNext) or phoneVouchBlocked then
				if (not vouchState.promoFetching) and ((now - vouchState.promoCheckedAt) >= 25.0 or not vouchState.promoCache) then
					vouchState.promoFetching = true
					vouchState.promoCheckedAt = now
					regTask(task.spawn(function()
						local jRem = getRemote("Job", "RemoteFunction")
						if jRem then
							local okJ, resJ = pcall(function() return jRem:InvokeServer("Info") end)
							if okJ and type(resJ) == "table" then
								vouchState.promoCache = resJ.Promo
							end
						end
						vouchState.promoFetching = false
					end))
				end
				local prm = vouchState.promoCache
				local needVouch = type(prm) == "table" and prm.Route == "school" and prm.Full and (not prm.Ready) and (not prm.Assessing)
					and (tonumber(prm.Have) or 0) < (tonumber(prm.Count) or 1)
				if type(prm) == "table" and not needVouch then missionState.phoneNote = nil end
				if needVouch then
					local bestId, bestPos, bestD, bestLabel = nil, nil, math.huge, "Sorcerer"
					-- Priority 1: GuideNext JSON pin (exact world Vector3 + kaisenId even when streamed out!)
					local rawGuide = LocalPlayer:GetAttribute("GuideNext")
					if type(rawGuide) == "string" and rawGuide ~= "" then
						local okG, decG = pcall(HttpService.JSONDecode, HttpService, rawGuide)
						if okG and type(decG) == "table" then
							for _, entry in ipairs(decG) do
								if type(entry) == "table" then
									local txt = (tostring(entry.Text or "") .. " " .. tostring(entry.Sub or "") .. " " .. tostring(entry.Id or "")):lower()
									local pm = tostring(entry.PinModel or "")
									if txt:find("vouch", 1, true) and type(entry.Pin) == "table" and #entry.Pin == 3 then
										local kId = (pm:sub(1, 7) == "kaisen:") and pm:sub(8) or nil
										local triedExp = kId and vouchState.vouchTried[kId]
										if not triedExp or now >= triedExp then
											local p = Vector3.new(tonumber(entry.Pin[1]) or 0, tonumber(entry.Pin[2]) or 0, tonumber(entry.Pin[3]) or 0)
											bestId = kId
											bestPos = p
											bestD = (p - myHrp.Position).Magnitude
											bestLabel = tostring(entry.PinName or entry.Text or "Grade Vouch NPC")
											break
										end
									end
								end
							end
						end
					end

					-- Priority 2: Streamed-in Kaisen NPC in Workspace.World.Entities
					local gradeNumMap = { ["Grade 4"] = 1, ["Grade 3"] = 2, ["Grade 2"] = 3, ["Semi-Grade 1"] = 4, ["Grade 1"] = 5, ["Special Grade"] = 6 }
					local minG = gradeNumMap[tostring(type(prm) == "table" and prm.Min or "")] or 4
					local world = Workspace:FindFirstChild("World")
					local ents = world and world:FindFirstChild("Entities")
					if ents then
						for _, m in ipairs(ents:GetChildren()) do
							if m:IsA("Model") and m:GetAttribute("Kaisen") ~= nil then
								local kId = tostring(m:GetAttribute("Kaisen"))
								local g = tonumber(m:GetAttribute("KaisenGrade")) or 0
								local st = tostring(m:GetAttribute("KaisenState") or "")
								local triedExp = vouchState.vouchTried[kId]
								if (bestId and kId == bestId) or (not bestPos and g >= minG and st ~= "dead" and st ~= "fight" and (not triedExp or now >= triedExp)) then
									local p = Movement.getModelPos(m)
									if p then
										local d = (p - myHrp.Position).Magnitude
										if (bestId and kId == bestId) or d < bestD then
											bestId, bestPos, bestD = kId, p, d
											bestLabel = tostring(m:GetAttribute("KaisenName") or bestLabel)
										end
									end
								end
							end
						end
					end

					if bestPos then
						dismountUnderneathIfNeeded(myChar, myHrp)
						if bestD > 9.5 then
							vouchState.arrivedAt = nil
							Movement.setFarmDriving(true)
							Movement.stepTowardPoint(myChar, myHrp, bestPos + Vector3.new(0, 2.0, 0), S.move.tweenSpeed, dt, 16)
							Automation.status = ("Seeking Grade vouch: %s (%dm)"):format(bestLabel, math.floor(bestD + 0.5))
							return
						elseif bestId then
							Movement.setFarmDriving(false)
							Automation.status = "Requesting Grade vouch..."
							vouchState.arrivedAt = vouchState.arrivedAt or now
							if now - vouchState.arrivedAt >= 0.6 then -- the server needs to see us standing there
								ctx.SideQuests.askKaisen(bestId, function(choices, picked)
									for _, choice in ipairs(choices) do
										if choice.Option == "vouch" and not picked.vouch then return "vouch" end
									end
								end, function(picked)
									vouchState.arrivedAt = nil
									vouchState.vouchTried[bestId] = os.clock() + (picked.vouch and 300 or 60)
									if picked.vouch then
										vouchState.promoCheckedAt = 0
										vouchState.promoCache = nil
										missionState.phoneNote = nil
									end
								end)
							end
							return
						end
					end
				end
			else
				vouchState.promoCache = nil
			end
		end

		if not farmOn then
			dismountUnderneathIfNeeded(myChar, myHrp)
			Movement.setFarmDriving(false)
			stopChargingCe()
			Automation.status = "Idle"
			Automation.activeTask = "None"
			Automation.queueNote = "Auto Farm off"
			return
		end

		-- 4. Out-of-combat Sustain: Auto Charge CE (with anti-stall timeout) & Auto Eat
		-- Only skills spend it; quests that need a veil charge on their own
		local usesCe = false
		for _, on in pairs(S.farm.skills) do usesCe = usesCe or on == true end
		if usesCe and LocalPlayer:GetAttribute("Energy") ~= "none" and getActivePickupCar() == nil then
			local curCe = tonumber(myChar:GetAttribute("CursedEnergy") or LocalPlayer:GetAttribute("CursedEnergy")) or 100
			local maxCe = math.max(tonumber(myChar:GetAttribute("MaxCursedEnergy") or LocalPlayer:GetAttribute("MaxCursedEnergy")) or 100, 1)
			local ceRatio = curCe / maxCe
			local yieldNow = Automation.shouldYieldToDefense(now)
			if yieldNow or ceRatio >= 0.78 then
				stopChargingCe()
				sustainState.chargeStartedAt = 0
			elseif (farm.chargingCeNow or ceRatio < 0.22) and not Movement.isLocalInCombat(myChar) and now >= (sustainState.chargeBackoffTo or 0) then
				if not farm.chargingCeNow or (sustainState.chargeStartedAt or 0) == 0 then
					sustainState.chargeStartedAt = now
					sustainState.chargeStartCe = curCe
				end
				local elapsed = now - sustainState.chargeStartedAt
				if (elapsed >= 3.5 and curCe <= (sustainState.chargeStartCe or 0) + 2) or elapsed >= 7.0 then
					stopChargingCe()
					sustainState.chargeStartedAt = 0
					sustainState.chargeBackoffTo = now + 22.0
				else
					farm.chargingCeNow = true
					dismountUnderneathIfNeeded(myChar, myHrp)
					Movement.setFarmDriving(false)
					GameAdapter.setHoldAction("Charge", true)
					Automation.status = ("Charging Cursed Energy (%d%%)..."):format(math.floor(ceRatio * 100))
					return
				end
			else
				if farm.chargingCeNow then
					stopChargingCe()
					sustainState.chargeStartedAt = 0
				end
			end
		end

		if ctx.SideQuests.stepFood(myChar, myHrp, dt, now, not RaidHelper.isActive() and not isInActiveMission() and getActivePickupCar() == nil) then
			return
		end
		if not RaidHelper.isActive() and not isInActiveMission() and ctx.RerollFarm.errand(myChar, myHrp, dt, now) then
			return
		end

		-- 5. Sticky Instance Commitment (never abandon an active Raid, Pickup Car, or Phone Mission!)
		if RaidHelper.isActive() then
			Automation.activeTask = "Raids"
			Automation.queueNote = "Sticky: Finishing active Raid"
			stepWaveRaids(myChar, myHrp, myHum, dt, now)
			return
		end
		if getActivePickupCar() ~= nil or isInActiveMission() then
			Automation.activeTask = "Phone Jobs"
			Automation.queueNote = "Sticky: Finishing active Phone Job"
			stepPhoneJobs(myChar, myHrp, dt, now, true)
			return
		end

		-- 6A. Dedicated Standalone Mode (when Priority Queue toggle is OFF, run dedicated tab toggles directly!)
		if not S.farm.enabled then
			local skippedDirect = {}
			if S.farm.autoBoss then
				local ranB, rsn = stepBossFarm(myChar, myHrp, dt, now)
				if ranB then
					Automation.queueNote = "Direct: Boss Farm"
					return
				elseif rsn then
					skippedDirect[#skippedDirect + 1] = rsn
				end
			end
			if S.farm.autoRaid then
				Automation.activeTask = "Raids"
				local ranR, rsn = stepWaveRaids(myChar, myHrp, myHum, dt, now)
				if ranR then
					Automation.queueNote = "Direct: Auto Raid"
					return
				elseif rsn then
					skippedDirect[#skippedDirect + 1] = rsn
				end
			end
			if S.farm.autoPhoneJobs then
				-- Stay clocked in and do side quests until the phone rings
				if stepPhoneJobs(myChar, myHrp, dt, now, not S.farm.autoClanQuests) then
					Automation.queueNote = "Direct: Phone Jobs"
					return
				end
			end
			if S.farm.autoClanQuests then
				local ranQ, rsn = ctx.SideQuests.step(myChar, myHrp, myHum, dt, now)
				if ranQ then
					Automation.queueNote = "Direct: Side Quests"
					return
				elseif rsn then
					skippedDirect[#skippedDirect + 1] = rsn
				end
			end

			local aggroFoe, aHrp, aHp, aMax = scanNearestEnemy(myChar, myHrp.Position, 85, "none", now)
			if aggroFoe and aHrp then
				Automation.activeTask = "Self-Defense"
				Automation.queueNote = (#skippedDirect > 0) and (skippedDirect[1] .. " -> Clearing nearby foe") or "Direct: Clearing nearby foe"
				engageEnemy(myChar, myHrp, aggroFoe, aHrp, aHp, aMax, dt, now)
				return
			end
			dismountUnderneathIfNeeded(myChar, myHrp)
			Movement.setFarmDriving(false)
			Automation.activeTask = "Idle"
			Automation.queueNote = (#skippedDirect > 0) and ("Direct: " .. table.concat(skippedDirect, " · ")) or "Direct farm waiting..."
			Automation.status = (#skippedDirect > 0) and ("Waiting (" .. skippedDirect[1] .. ")...") or "Waiting for next target..."
			return
		end

		-- 6B. Ordered Cooldown-Aware Priority Queue (Priority 1 -> Priority 5)
		local prioList = type(S.farm.priority) == "table" and S.farm.priority or { "Boss Farm", "Phone Jobs", "Raids" }
		local skippedNotes = {}
		local phoneFallbackIndex = nil

		for idx = 1, 5 do
			local taskName = tostring(prioList[idx] or "None")
			if taskName ~= "None" and taskName ~= "" then
				local ran, skipReason = false, nil
				if taskName == "Boss Farm" then
					ran, skipReason = stepBossFarm(myChar, myHrp, dt, now)
				elseif taskName == "Phone Jobs" then
					-- Pass allowWaitingFallback=false on first pass so lower-priority instant tasks can run while waiting for a call!
					ran, skipReason = stepPhoneJobs(myChar, myHrp, dt, now, false)
					if not ran then
						phoneFallbackIndex = phoneFallbackIndex or idx
					end
				elseif taskName == "Raids" then
					Automation.activeTask = "Raids"
					ran, skipReason = stepWaveRaids(myChar, myHrp, myHum, dt, now)
					if not ran then skipReason = skipReason or "Raid not ready" end
				elseif taskName == "Wanted Bounties" then
					ran, skipReason = ctx.SideQuests.stepBounty(myChar, myHrp, myHum, dt, now)
				elseif taskName == "Side Quests" or taskName == "Clan & Quests" then -- the old name lives on in saved configs
					ran, skipReason = ctx.SideQuests.step(myChar, myHrp, myHum, dt, now)
				elseif taskName == "Cursed Grounds" then
					Automation.activeTask = "Cursed Grounds"
					ran, skipReason = stepCursedGrounds(myChar, myHrp, dt, now)
				elseif taskName == "Nearby Enemies" then
					local foe, fHrp, fHp, fMax = scanNearestEnemy(myChar, myHrp.Position, 750, "none", now)
					if foe and fHrp then
						Automation.activeTask = "Nearby Enemies"
						ran = engageEnemy(myChar, myHrp, foe, fHrp, fHp, fMax, dt, now)
					else
						skipReason = "No enemies nearby"
					end
				end

				if ran then
					if #skippedNotes > 0 then
						Automation.queueNote = ("%s -> P%d: %s"):format(skippedNotes[1], idx, taskName)
					else
						Automation.queueNote = ("P%d: %s"):format(idx, taskName)
					end
					return
				elseif skipReason then
					skippedNotes[#skippedNotes + 1] = skipReason
				end
			end
		end

		-- If Phone Jobs is in the queue and clocked in, run its waiting-for-call loop cleanly
		if phoneFallbackIndex ~= nil then
			if stepPhoneJobs(myChar, myHrp, dt, now, true) then
				Automation.queueNote = (#skippedNotes > 0)
					and ("%s -> P%d: Phone Jobs (Waiting)"):format(skippedNotes[1], phoneFallbackIndex)
					or ("P%d: Phone Jobs (Waiting)"):format(phoneFallbackIndex)
				return
			end
		end

		-- Self-defense fallback: clear any aggroed enemy nearby while all queued tasks are on cooldown
		local aggroFoe, aHrp, aHp, aMax = scanNearestEnemy(myChar, myHrp.Position, 85, "none", now)
		if aggroFoe and aHrp then
			Automation.activeTask = "Self-Defense"
			Automation.queueNote = (#skippedNotes > 0) and (skippedNotes[1] .. " -> Clearing nearby foe") or "Clearing nearby foe"
			engageEnemy(myChar, myHrp, aggroFoe, aHrp, aHp, aMax, dt, now)
			return
		end

		dismountUnderneathIfNeeded(myChar, myHrp)
		Movement.setFarmDriving(false)
		Automation.activeTask = "Idle"
		Automation.queueNote = (#skippedNotes > 0) and table.concat(skippedNotes, " · ") or "Queue idle"
		Automation.status = (#skippedNotes > 0) and ("Waiting (" .. skippedNotes[1] .. ")...") or "Scanning for next activity target..."
	end))
end
