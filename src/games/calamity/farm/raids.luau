-- Joins and runs raids.
return function(ctx)
	local farm = ctx.farm
	local Targets = require("../decide/targets")
	local RaidStart = require("./raid-start")
	local Workspace = game:GetService("Workspace")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local CollectionService = game:GetService("CollectionService")
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S
	local isAliveEpoch = ctx.isAliveEpoch
	local Automation = farm.Automation
	local GameAdapter = ctx.GameAdapter
	local Movement = ctx.Movement
	local getRemote = farm.getRemote
	local isFarmRunning = farm.isFarmRunning
	local RaidHelper = farm.RaidHelper
	local dismountUnderneathIfNeeded = farm.dismountUnderneathIfNeeded
	local triggerPromptSafe = farm.triggerPromptSafe
	local findNearestClaimableLoot = farm.findNearestClaimableLoot
	local isHostilePvETarget = farm.isHostilePvETarget
	local getEntityCandidates = farm.getEntityCandidates
	local scanNearestEnemy = farm.scanNearestEnemy
	local engageEnemy = farm.engageEnemy

	-- ========================================================================
	-- ACTIVITY SOLVERS (BOSSES, RAIDS, PHONE JOBS, BOUNTIES, VEILS, QUESTS)
	-- ========================================================================
	-- Verified overworld compound anchors (PlaceVersion 1299 NegativityState) so StreamingEnabled
	-- streams Workspace.Map.Setup.RaidZones in when approaching from across the map:
	local RAID_STREAM_ANCHORS = {
		pit   = Vector3.new(1170, 140, -646), -- The Zen'in Estate
		ton   = Vector3.new(1170, 140, -646), -- The Zen'in Estate
		vault = Vector3.new(-1540, 30, 660),  -- Jujutsu High Main Hall
	}

	local function scanRaidEnemy(myChar, activeRaidId, myPos, now)
		local bounds = RaidHelper.getArenaBounds(now)
		local refCenter = (bounds and bounds.center) or myPos
		local foes = {}
		for _, m in ipairs(getEntityCandidates(os.clock())) do
			local ok, hrp, curHp, maxHp, isBoss = isHostilePvETarget(m, myChar, false, now)
			if ok and hrp and RaidHelper.isPointInArena(hrp.Position, true, now) then
				local rf = m:GetAttribute("RaidFoe")
				local isOurRaidFoe = (rf ~= nil and (type(rf) ~= "string" or rf == activeRaidId))
				-- If no RaidFoe tag, require strictly inside tight inner arena so we never lock onto outside/other-room NPCs
				if isOurRaidFoe or rf ~= nil or (bounds and math.abs(hrp.Position.X - bounds.center.X) <= bounds.halfX and math.abs(hrp.Position.Z - bounds.center.Z) <= bounds.halfZ) then
					local dSelf = (hrp.Position - myPos).Magnitude
					local dCenter = (hrp.Position - refCenter).Magnitude
					-- In Cursed Warehouse ("vault"), blend proximity to center vault so thieves near cursed objects are prioritized
					local score = (activeRaidId == "vault") and (dSelf * 0.65 + dCenter * 0.35) or dSelf
					if not isOurRaidFoe then score = score + (rf ~= nil and 80 or 350) end
					foes[#foes + 1] = { id = m, distance = score, isBoss = isBoss, hrp = hrp, hp = curHp, maxHp = maxHp }
				end
			end
		end
		-- Finish one before starting the next, as everywhere else
		local best = Targets.pick(foes, { radius = math.huge, current = farm.engagedTarget })
		if not best then return nil, nil, 0, 100 end
		return best.id, best.hrp, best.hp, best.maxHp
	end

	local attempts = RaidStart.newAttempts(nil)

	-- Returns true while it is acting, or false and why it can't
	local function stepWaveRaids(myChar, myHrp, myHum, dt, now)
		local raidsRem = getRemote("Raids", "RemoteEvent")
		if not raidsRem then return false end

		-- Inside active Raid Arena (InRaid is a string: "pit" | "vault" | "ton"; live verified v1304)
		local activeRaidId = RaidHelper.getActiveId()
		if activeRaidId ~= nil then
			attempts = RaidStart.newAttempts(nil)
			if LocalPlayer:GetAttribute("RaidDown") == true then -- EC-068
				dismountUnderneathIfNeeded(myChar, myHrp)
				Movement.setFarmDriving(false)
				Automation.status = "Downed in raid, waiting for revive"
				return true
			end

			local rl = ReplicatedStorage:FindFirstChild("RaidLive")
			local rState = (rl and tostring(rl:GetAttribute("State") or "")) or ""
			if rState == "won" or rState == "lost" then
				dismountUnderneathIfNeeded(myChar, myHrp)
				Movement.setFarmDriving(false)
				Automation.status = ("Raid finished (%s)"):format(rState)
				return true
			end

			-- Immediately draw weapon / combat stance (Z) upon entering Raid so first wave starts fighting instantly
			if myChar:GetAttribute("HasWeapon") ~= true and (now - farm.lastUnsheatheAt) >= 0.85 then
				farm.lastUnsheatheAt = now
				GameAdapter.tapAction("Weapon")
			end

			-- Strictly scan enemies INSIDE the current RaidArena bounds only (never tween to another room!)
			local enemy, eHrp, eHp, eMax = scanRaidEnemy(myChar, activeRaidId, myHrp.Position, now)
			if enemy and eHrp then
				return engageEnemy(myChar, myHrp, enemy, eHrp, eHp, eMax, dt, now)
			end

			-- Between waves: sweep loot strictly inside RaidArena bounds
			local lPr, lPos, lName, lDist = findNearestClaimableLoot(myHrp.Position, 95)
			if lPr and lPos and RaidHelper.isPointInArena(lPos, false, now) then
				dismountUnderneathIfNeeded(myChar, myHrp)
				if lDist > 7.5 then
					Movement.setFarmDriving(true)
					local targetLootPos = RaidHelper.clampPos(lPos + Vector3.new(0, 2.5, 0), now)
					Movement.stepTowardPoint(myChar, myHrp, targetLootPos, S.move.tweenSpeed, dt, 0)
				else
					Movement.setFarmDriving(false)
					if triggerPromptSafe(lPr, now) then Automation.stats.loots = Automation.stats.loots + 1 end
				end
				Automation.status = "Collecting Raid " .. tostring(lName)
				return true
			end

			-- Auto Skip Wave during rest phase (if enabled)
			if rState == "rest" then
				RaidHelper.stepAutoSkip(now)
			end

			-- Stay anchored inside current RaidArena center if we drifted near walls/breaches; never leave room
			local bounds = RaidHelper.getArenaBounds(now)
			if bounds then
				local homePos = Vector3.new(bounds.center.X, bounds.floorY + 3.0, bounds.center.Z)
				local driftDist = (homePos - myHrp.Position).Magnitude
				if driftDist > 36 or not RaidHelper.isPointInArena(myHrp.Position, false, now) then
					dismountUnderneathIfNeeded(myChar, myHrp)
					Movement.setFarmDriving(true)
					Movement.stepTowardPoint(myChar, myHrp, homePos, S.move.tweenSpeed, dt, 0)
					Automation.status = "Returning to Raid arena center..."
					return true
				end
			end

			dismountUnderneathIfNeeded(myChar, myHrp)
			Movement.setFarmDriving(false)
			if rState == "rest" then
				Automation.status = (S.farm.raidAutoSkip == true) and "Wave cleared, skipping wait" or "Wave cleared"
			else
				Automation.status = "Waiting for next wave"
			end
			return true
		end

		local wantId, refusal = RaidStart.chosen(S.farm.raidArena, tonumber(LocalPlayer:GetAttribute("Level")) or 1)
		if not wantId then return false, refusal end
		local choice = wantId .. "|" .. tostring(S.farm.raidGrade)
		if attempts.choice ~= choice then attempts = RaidStart.newAttempts(choice) end
		local asideReason = RaidStart.asideReason(attempts, now)
		if asideReason then return false, asideReason end

		-- Outside Raid: cannot enter lobby while InCombat (EC-061)
		if Movement.isLocalInCombat(myChar) then
			local nearFoe, fHrp, fHp, fMax = scanNearestEnemy(myChar, myHrp.Position, 55, false, now)
			if nearFoe and fHrp then
				return engageEnemy(myChar, myHrp, nearFoe, fHrp, fHp, fMax, dt, now)
			end
			Automation.status = "Waiting to leave combat before entering Raid..."
			return true
		end

		local bestZonePos, bestDist = nil, math.huge
		for _, z in ipairs(CollectionService:GetTagged("RaidZone")) do
			if z:IsDescendantOf(Workspace) then
				if RaidStart.isEntranceOf(z:GetAttribute("Raid") or z:GetAttribute("RaidId") or z.Name, wantId) then
					local p = Movement.getModelPos(z)
					local d = p and (p - myHrp.Position).Magnitude or math.huge
					if d < bestDist then
						bestDist = d
						bestZonePos = p
					end
				end
			end
		end
		if not bestZonePos then
			local streamAnchor = RAID_STREAM_ANCHORS[wantId]
			if not streamAnchor then return false end
			local streamDist = (streamAnchor - myHrp.Position).Magnitude
			if streamDist > 18.0 then
				Movement.setFarmDriving(true)
				Movement.stepTowardPoint(myChar, myHrp, streamAnchor + Vector3.new(0, 4.0, 0), S.move.tweenSpeed, dt, 26)
				Automation.status = ("Heading to Raid compound (%dm)"):format(math.floor(streamDist + 0.5))
				return true
			end
			Movement.setFarmDriving(false)
			Automation.status = "Waiting for the Raid entrance to load"
			return RaidStart.waitForEntrance(attempts, now), RaidStart.asideReason(attempts, now)
		end
		attempts.arrivedAt = nil

		local rawDist = (bestZonePos - myHrp.Position).Magnitude
		if rawDist > 7.0 then
			Movement.setFarmDriving(true)
			Movement.stepTowardPoint(myChar, myHrp, bestZonePos + Vector3.new(0, 2.5, 0), S.move.tweenSpeed, dt, 24)
			Automation.status = ("Heading to Raid (%dm)"):format(math.floor(rawDist + 0.5))
			return true
		end

		Movement.setFarmDriving(false)
		if RaidStart.mayAsk(attempts, now) then
			farm.lastRaidStartAt = now
			local pickIdx = 1
			if farm.RaidsMod and type(farm.RaidsMod.Power) == "function" and type(farm.RaidsMod.Recommend) == "function" then
				local gChoice = tostring(S.farm.raidGrade or "Auto Match My Power")
				local explicitIdx = farm.RaidsMod.Grades and table.find(farm.RaidsMod.Grades, gChoice)
				if explicitIdx then
					pickIdx = explicitIdx
				else
					local okP, pwr = pcall(farm.RaidsMod.Power, LocalPlayer)
					if okP and type(pwr) == "number" then
						local okR, rec = pcall(farm.RaidsMod.Recommend, pwr)
						if okR and type(rec) == "number" then pickIdx = rec end
					end
				end
			end
			pcall(function()
				raidsRem:FireServer("Grade", pickIdx)
				task.delay(0.35, function()
					if isAliveEpoch() and isFarmRunning() and not RaidHelper.isActive() then
						pcall(function() raidsRem:FireServer("Start") end)
					end
				end)
			end)
			Automation.status = ("Starting Raid (try %d of 3)"):format(attempts.tries)
		end
		asideReason = RaidStart.asideReason(attempts, now)
		return asideReason == nil, asideReason
	end

	Automation.dismountUnderneath = dismountUnderneathIfNeeded

	farm.stepWaveRaids = stepWaveRaids
end
