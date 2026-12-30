-- The farm's heartbeat: what stops it, what keeps the character well (healing, loot, energy, food), then the goal.
return function(ctx)
	local Moves = require("../decide/moves")
	local farm = ctx.farm
	local RunService = game:GetService("RunService")
	local UserInputService = game:GetService("UserInputService")
	local LocalPlayer = ctx.LocalPlayer
	local AC_LIMITS = ctx.AC_LIMITS
	local S = ctx.S
	local isAliveEpoch = ctx.isAliveEpoch
	local regConn = ctx.regConn
	local Automation = farm.Automation
	local InstaKill = farm.InstaKill
	local GameAdapter = ctx.GameAdapter
	local Movement = ctx.Movement
	local tapKeyCodeSafe = farm.tapKeyCodeSafe
	local getRemote = farm.getRemote
	local ikPending = farm.ikPending
	local isFarmRunning = farm.isFarmRunning
	local RaidHelper = farm.RaidHelper
	local sustainState = farm.sustainState
	local releaseActivePromptHold = farm.releaseActivePromptHold
	local dismountUnderneathIfNeeded = farm.dismountUnderneathIfNeeded
	local stopChargingCe = farm.stopChargingCe
	local leaveShrineIfOwned = farm.leaveShrineIfOwned
	local haltAllAutomation = farm.haltAllAutomation
	local checkAutoSimpleDomain = farm.checkAutoSimpleDomain
	local triggerPromptSafe = farm.triggerPromptSafe
	local findNearestClaimableLoot = farm.findNearestClaimableLoot
	local runShrineStatSession = farm.runShrineStatSession
	local stepInstaKill = farm.stepInstaKill
	local GoalLoop = ctx.GoalLoop
	local goals = ctx.goals
	local LOOT_AGAIN = 10 -- seconds before a trip to loot that failed is tried again (design)
	local lootAfter = 0

	-- ========================================================================
	-- MAIN AUTOMATION HEARTBEAT COORDINATOR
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
			local mine = goals:running() and goals:status().activity == "raid"
			if not mine then RaidHelper.stepAutoSkip(now) end -- the raid activity votes by itself
		end

		-- Auto Simple Domain runs whenever Auto Parry or any Auto Farm is active
		GoalLoop.watch()
		local farmOn = isFarmRunning()
		local job = GoalLoop.see(now)
		local inJob = job.inJob or job.travel ~= nil or job.complete or job.car ~= nil
		local inRaid = RaidHelper.isActive()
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
			farm.stopRecovery()
			farm.underneathActive = false
			Automation.status = "Waiting for character respawn..."
			return
		end

		-- Respect manual typing, dialogue, cutscenes, MissionCover car rides & manual Fly/Fast Travel
		-- Aina talks whenever there's news at a shrine. Points can be spent meanwhile, and standing up ends her scene
		local ainaTalking = LocalPlayer:GetAttribute("Kneeling") ~= nil and LocalPlayer:GetAttribute("StoryScene") == "aina"
		local taken = nil -- what has the character instead of the farm
		if UserInputService:GetFocusedTextBox() ~= nil then
			taken = "you are typing"
		elseif LocalPlayer:GetAttribute("StoryScene") ~= nil and not ainaTalking then
			taken = "a story scene"
		elseif LocalPlayer:GetAttribute("InCutscene") == true then
			taken = "a cutscene"
		elseif myChar:GetAttribute("HeldAt") ~= nil and LocalPlayer:GetAttribute("Kneeling") == nil then -- a shrine holds us too
			taken = "something holds you"
		elseif Movement.isManualOverrideActive() then
			taken = if S.move.flyEnabled then "you are flying"
				elseif Movement.tweenActive then "you are travelling"
				else "protecting your character"
		end
		if taken then
			Movement.setFarmDriving(false)
			stopChargingCe()
			Automation.status = "Paused: " .. taken
			return
		end

		if LocalPlayer:GetAttribute("InDialogue") == true and not ainaTalking then
			Movement.setFarmDriving(false)
			stopChargingCe()
			if farmOn and not ctx.SideQuests.holdDialogue then
				if job.inJob then
					GoalLoop.frame(myChar, myHrp, myHum, dt, now) -- the job knows what to answer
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

		if LocalPlayer:GetAttribute("MissionCover") == true then
			releaseActivePromptHold()
			dismountUnderneathIfNeeded(myChar, myHrp)
			Movement.setFarmDriving(false)
			stopChargingCe()
			if farmOn then GoalLoop.frame(myChar, myHrp, myHum, dt, now) end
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

		-- 1. Safe Retreat: leave the fight when health is low, heal, come back (activities/recover)
		if farmOn and S.farm.lowHpSafe == true and myHum.Health > 0 then
			local canRest = not inRaid and not inJob
			if farm.stepRecovery(myChar, myHrp, myHum, canRest, dt, now) then
				stopChargingCe()
				return
			end
		else
			farm.stopRecovery()
		end

		-- 2. Post-Kill / Nearby Loot, Cursed Orb & Yen Sweep (skipped if carrying mission item/body!)
		local carryingNow = (myChar:GetAttribute("CarryBox") ~= nil)
			or (myChar:GetAttribute("MissionItem") ~= nil)
			or (myChar:GetAttribute("Carrying") ~= nil)
		-- A ringing phone does not wait for loot, energy or food
		local calling = goals:wants("jobs") and ctx.Phone.call() ~= nil
		local free = farmOn and not carryingNow and job.car == nil and not inRaid and not calling -- raids pick up their own
		if free and Automation.stepCore(myChar, myHrp, dt, now) then
			stopChargingCe()
			return
		end
		if free and now >= lootAfter then
			local radius = now < farm.postKillLootUntil and 110 or 26
			local prompt, at, label, distance = findNearestClaimableLoot(myHrp.Position, radius)
			if prompt and at then
				stopChargingCe()
				dismountUnderneathIfNeeded(myChar, myHrp)
				local reach = math.max(math.min((tonumber(prompt.MaxActivationDistance) or 10) - 1.5, 7.5), 3.5) -- EC-046
				local trip = "arrived"
				if distance > reach then
					trip = Movement.farmTravel({
						kind = "point", key = "loot", label = tostring(label), at = at, reach = reach, height = 2.4,
						lift = 0, speed = S.move.tweenSpeed,
					})
				else
					Movement.setFarmDriving(false)
				end
				if trip == "waiting" or trip == "aside" then
					lootAfter = now + LOOT_AGAIN -- out of reach: go on with the goal
				else
					if trip == "arrived" and triggerPromptSafe(prompt, now) then
						Automation.stats.loots = Automation.stats.loots + 1
					end
					Automation.status = ("Claiming %s (%dm)"):format(tostring(label), math.floor(distance + 0.5))
					return
				end
			end
		end

		-- 3. Shrine Auto-Stats when out of combat & threshold met (EC-071..EC-080)
		if S.farm.autoStats and not inRaid and not inJob and not calling then
			if runShrineStatSession(myChar, myHrp, dt, now) then
				stopChargingCe()
				return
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
		-- Only moves spend it; quests that need a veil charge on their own. No cursed energy: never
		local profile = ctx.Character.profile()
		local charge
		charge, sustainState.chargeWhy, sustainState.charge = Moves.shouldCharge(profile, {
			now = now,
			wantsEnergy = Moves.wantsEnergy(profile, ctx.Character.moveSettings()),
			unpaid = now - (farm.moveUnpaidAt or -math.huge) < 10, -- the last fight ran out for some move
			busy = job.car ~= nil or inRaid or calling or Movement.isLocalInCombat(myChar) or Automation.shouldYieldToDefense(now),
		}, sustainState.charge or {})
		if charge then
			farm.chargingCeNow = true
			dismountUnderneathIfNeeded(myChar, myHrp)
			Movement.setFarmDriving(false)
			GameAdapter.setHoldAction("Charge", true)
			Automation.status = if profile.energyMax
				then ("Charging cursed energy (%d%%)"):format(math.floor(profile.energyNow / profile.energyMax * 100))
				else "Charging cursed energy"
			return
		end
		stopChargingCe()

		if not calling and ctx.SideQuests.stepFood(myChar, myHrp, dt, now, not inRaid and not inJob) then
			return
		end
		if not inRaid and not inJob and not calling and ctx.RerollFarm.errand(myChar, myHrp, dt, now) then
			return
		end

		-- 5. The goal
		GoalLoop.frame(myChar, myHrp, myHum, dt, now)
	end))
end
