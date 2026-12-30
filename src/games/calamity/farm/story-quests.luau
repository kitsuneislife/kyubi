-- Runs one step of a story quest, and the cursed grounds. side-quests picks the quest and calls in through
-- Automation.kit. Moved out of the old missions.luau.
return function(ctx)
	local farm = ctx.farm
	local Workspace = game:GetService("Workspace")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S
	local Automation = farm.Automation
	local GameAdapter = ctx.GameAdapter
	local Movement = ctx.Movement
	local present = farm.present
	local getRemote = farm.getRemote
	local isFarmRunning = farm.isFarmRunning
	local missionState = farm.missionState
	local sustainState = farm.sustainState
	local releaseActivePromptHold = farm.releaseActivePromptHold
	local dismountUnderneathIfNeeded = farm.dismountUnderneathIfNeeded
	local stopChargingCe = farm.stopChargingCe
	local triggerPromptSafe = farm.triggerPromptSafe
	local scanNearestEnemy = farm.scanNearestEnemy
	local engageEnemy = farm.engageEnemy

	-- Boss lairs, which also count as heavy ground
	local LAIRS = {
		["The Depths"] = true, ["The Great Stair"] = true, ["The Throne"] = true, ["The Deep Seam"] = true,
		["The Cave"] = true, ["The Old Mine"] = true, ["The Black Market"] = true,
	}
	local VEIL_ENERGY = 42 -- what the veil costs (3.4)
	local VEIL_CHARGE_SEC, VEIL_TRY_SEC = 20, 10 -- seconds of charging, then of casting with what there is (design)
	local veilChargeAt = nil
	local GROUND_WAIT_SEC = 6.0 -- curses appear a few seconds after we arrive

	-- Highest negativity first. Low levels stay near 0.6, where Grade 4 to 3 curses live
	local function pickCursedGround(myPos, now)
		local titan = ReplicatedStorage:FindFirstChild("Titan")
		local negFolder = titan and titan:FindFirstChild("NegativityState")
		if not negFolder then return nil, nil end
		local lowLevel = (tonumber(LocalPlayer:GetAttribute("Level")) or 1) < 25
		local bestName, bestAnchor, bestScore = nil, nil, -math.huge
		for _, place in ipairs(negFolder:GetChildren()) do
			local anchor = place:GetAttribute("Anchor")
			local level = tonumber(place:GetAttribute("Level")) or 0
			if place:GetAttribute("Site") == "overworld" and level > 0.25 and typeof(anchor) == "Vector3"
				and math.abs(anchor.X) < 4000 and math.abs(anchor.Z) < 4000 and anchor.Y < 1500
				and not LAIRS[place.Name] and now >= (sustainState.emptyGrounds[place.Name] or 0)
			then
				local heat = lowLevel and -math.abs(level - 0.6) or level
				local score = heat - (anchor - myPos).Magnitude / 20000
				if score > bestScore then
					bestName, bestAnchor, bestScore = place.Name, anchor, score
				end
			end
		end
		return bestName, bestAnchor
	end

	local function stepCursedGrounds(myChar, myHrp, dt, now)
		-- Kill any live curse already close to us before moving on
		local foe, fHrp, fHp, fMax = scanNearestEnemy(myChar, myHrp.Position, 220, "none", now)
		if foe and fHrp then
			sustainState.groundSince = nil
			return engageEnemy(myChar, myHrp, foe, fHrp, fHp, fMax, dt, now)
		end

		local name, anchor = sustainState.groundName, sustainState.groundAnchor
		if not name or now < (sustainState.emptyGrounds[name] or 0) then
			name, anchor = pickCursedGround(myHrp.Position, now)
			sustainState.groundName, sustainState.groundAnchor, sustainState.groundSince = name, anchor, nil
		end
		if not name then return false, "No high-heat cursed ground" end

		local flat = Vector3.new(anchor.X - myHrp.Position.X, 0, anchor.Z - myHrp.Position.Z).Magnitude
		if flat > 60 then
			dismountUnderneathIfNeeded(myChar, myHrp)
			Movement.setFarmDriving(true)
			Movement.stepTowardPoint(myChar, myHrp, anchor + Vector3.new(0, 3.0, 0), S.move.tweenSpeed, dt, 24)
			Automation.status = ("Going to %s (%dm)"):format(name, math.floor(flat + 0.5))
			return true
		end
		dismountUnderneathIfNeeded(myChar, myHrp)
		Movement.setFarmDriving(false)
		Movement.armSoftLanding(0.5)
		sustainState.groundSince = sustainState.groundSince or now
		if now - sustainState.groundSince < GROUND_WAIT_SEC then
			Automation.status = "Looking for curses at " .. name
			return true
		end
		sustainState.emptyGrounds[name] = now + 90.0
		sustainState.groundName = nil
		return true
	end

	-- All 16 story quest step kinds and grade trials (Story/Quests.luau). Clan work and new offers live in 09b
	local function stepStoryQuest(myChar, myHrp, myHum, dt, now, questId)
		if now < farm.activePromptHoldTo then
			local hpPr = missionState.activeHoldPrompt
			if Automation.shouldYieldToDefense(now) or (hpPr and (not hpPr.Parent or not hpPr.Enabled)) then
				releaseActivePromptHold()
			else
				Movement.setFarmDriving(false)
				Automation.activeTask = "Side Quests"
				Automation.status = "Gathering / interacting..."
				return true
			end
		end

		-- 2. Active Story Quests & Grade Trials (ALL 16 step kinds: bring/gather, search, residue, talk, report, veil, lower, take, go, stay, curse, lurk, hold, boss, hunt, raid)
		-- Never the arrow's own mode setting, which can point at quest givers instead
		local pin = Movement.resolvePrimaryQuestPin(myHrp.Position, "Active Quest & Mission", questId)
		if not pin or typeof(pin.pos) ~= "Vector3" then
			return false, "No active quest pin"
		end

		local qKind = tostring(pin.kind or "onward")
		local qData = type(pin.qData) == "table" and pin.qData or nil
		local carrying = (myChar:GetAttribute("CarryBox") ~= nil) or (myChar:GetAttribute("StoryCarry") ~= nil)

		-- World bosses wander into quest areas; only fight one when the step asks for it
		local bossFilter = (qKind ~= "boss") and "none" or false

		-- 2A. Raid Quest Step
		if qKind == "raid" then
			farm.questNeedsRaid = true -- the queue puts the raid before the quests
			return false, "This quest needs a raid"
		end

		-- 2A2. Exorcise curses anywhere: the step has no place of its own
		if qKind == "hunt" then
			return stepCursedGrounds(myChar, myHrp, dt, now)
		end

		-- 2B. Gather / Bring Materials (Mushrooms, Herbs, Bamboo, Stone, Ice, Wood)
		if qKind == "gather" or qKind == "gather_stream" then
			local gPr = (pin.gatherPrompt and pin.gatherPrompt.Parent and pin.gatherPrompt.Enabled) and pin.gatherPrompt or nil
			local gPos = (gPr and Movement.getModelPos(gPr.Parent)) or pin.pos
			local distG = (gPos - myHrp.Position).Magnitude

			-- Self-defend only if an enemy is right on top of us
			local nearFoe, nfHrp, nfHp, nfMax = scanNearestEnemy(myChar, myHrp.Position, 22, bossFilter, now)
			if nearFoe and nfHrp then
				return engageEnemy(myChar, myHrp, nearFoe, nfHrp, nfHp, nfMax, dt, now)
			end

			local reachG = gPr and math.min((tonumber(gPr.MaxActivationDistance) or 10) - 2.0, 4.5) or 18.0
			if distG > math.max(reachG, 3.5) then
				dismountUnderneathIfNeeded(myChar, myHrp)
				Movement.setFarmDriving(true)
				Movement.stepTowardPoint(myChar, myHrp, gPos + Vector3.new(0, 2.2, 0), S.move.tweenSpeed, dt, distG > 40 and 20 or 0)
				Automation.status = ("%s (%dm)"):format(tostring(pin.sub or pin.title or "Gathering"), math.floor(distG + 0.5))
				return true
			end

			dismountUnderneathIfNeeded(myChar, myHrp)
			Movement.setFarmDriving(false)
			if gPr then
				triggerPromptSafe(gPr, now)
				Automation.status = "Gathering: " .. tostring(gPr.ActionText or pin.sub or "material")
				return true
			end
			Automation.status = "Scanning " .. tostring((qData and qData.w) or "woods") .. " for materials..."
			return true
		end

		-- 2C. Veil Raise / Lower Quest Steps (Story/Quests.luau:295-331)
		if qKind == "veil" or qKind == "lower" then
			local dV = (pin.pos - myHrp.Position).Magnitude
			if qKind == "veil" and dV > 12.0 then
				dismountUnderneathIfNeeded(myChar, myHrp)
				Movement.setFarmDriving(true)
				Movement.stepTowardPoint(myChar, myHrp, pin.pos + Vector3.new(0, 2.5, 0), S.move.tweenSpeed, dt, 20)
				Automation.status = ("Going to raise Veil (%dm)"):format(math.floor(dV + 0.5))
				return true
			end
			dismountUnderneathIfNeeded(myChar, myHrp)
			Movement.setFarmDriving(false)
			local profile = ctx.Character.profile()
			local curCe = profile.energyNow
			local need = math.min(VEIL_ENERGY, profile.energyMax or VEIL_ENERGY)
			if qKind == "veil" and profile.energy ~= "none" and curCe and curCe < need then
				local hurtBy, hRoot, hHp, hMax = scanNearestEnemy(myChar, myHrp.Position, 40, "none", now, true)
				if hurtBy and hRoot then
					return engageEnemy(myChar, myHrp, hurtBy, hRoot, hHp, hMax, dt, now)
				end
				veilChargeAt = veilChargeAt or now
				local charged = now - veilChargeAt
				if charged < VEIL_CHARGE_SEC then
					farm.chargingCeNow = true
					GameAdapter.setHoldAction("Charge", true)
					Automation.status = ("Charging cursed energy for the veil (%d of %d)"):format(math.floor(curCe), need)
					return true
				elseif charged > VEIL_CHARGE_SEC + VEIL_TRY_SEC then
					veilChargeAt = nil -- casting with what we had did not finish the step: charge again
				end
			else
				veilChargeAt = nil
			end
			stopChargingCe()
			if (now - (sustainState.lastVeilCastAt or 0)) >= 2.2 then
				sustainState.lastVeilCastAt = now
				GameAdapter.fireHotbarMove("Veil")
			end
			Automation.status = (qKind == "veil") and "Casting Veil..." or "Lowering Veil..."
			return true
		end

		-- 2D. Residue / Footprint Trail Step -> Keep CursedSense (J) active while following trail!
		if qKind == "trail" or qKind == "residue" then
			if LocalPlayer:GetAttribute("CursedSensing") ~= true and (now - farm.lastSenseAt) >= 2.5 then
				farm.lastSenseAt = now
				GameAdapter.tapAction("CursedSense")
			end
			-- Standing at the last mark finishes the step, seen live on v1328
			local last = S.move.travelMode == "Teleport" and qData and type(qData.tr) == "table" and qData.tr[#qData.tr]
			if last then pin.pos = Vector3.new(last[1], last[2], last[3]) end
		end

		-- 2E. Combat Quest Steps (`curse`, `lurk`, `hold`, `boss`, `hunt`)
		local isCombatStep = (qKind == "curse" or qKind == "lurk" or qKind == "hold" or qKind == "boss" or qKind == "hunt")
		local d = (pin.pos - myHrp.Position).Magnitude
		if not carrying then
			if isCombatStep then
				local scanR = (qKind == "hunt") and 160 or 95
				local foe, fHrp, fHp, fMax = scanNearestEnemy(myChar, (d <= 85) and pin.pos or myHrp.Position, (d <= 85) and scanR or 35, bossFilter, now)
				if foe and fHrp then
					return engageEnemy(myChar, myHrp, foe, fHrp, fHp, fMax, dt, now)
				end
			elseif d <= 45 or S.move.travelMode ~= "Teleport" then -- further away, leaving is quicker than fighting
				local closeR = (qKind == "go" or qKind == "stay") and 42 or 20
				local foe, fHrp, fHp, fMax = scanNearestEnemy(myChar, myHrp.Position, closeR, bossFilter, now)
				if foe and fHrp then
					return engageEnemy(myChar, myHrp, foe, fHrp, fHp, fMax, dt, now)
				end
			end
		end

		local arriveDist = (qKind == "talk" or qKind == "report" or qKind == "lead" or qKind == "search" or qKind == "take" or qKind == "item") and 5.2 or 8.0
		if d > arriveDist then
			dismountUnderneathIfNeeded(myChar, myHrp)
			Movement.setFarmDriving(true)
			Movement.stepTowardPoint(myChar, myHrp, pin.pos + Vector3.new(0, 2.4, 0), S.move.tweenSpeed, dt, d > 42 and 22 or 0)
			Automation.status = ("Quest: %s (%dm)"):format(tostring(pin.title or "Objective"), math.floor(d + 0.5))
			return true
		end

		dismountUnderneathIfNeeded(myChar, myHrp)
		Movement.setFarmDriving(false)
		Movement.armSoftLanding(0.5)

		if (qKind == "talk" or qKind == "report" or qKind == "lead") and pin.personId then
			Automation.status = "Talking to " .. tostring(pin.title or "quest target")
			ctx.SideQuests.talk(pin.personId)
			return true
		end

		-- 2F. Clues and quest items are both taken with "search"; an item lying around carries its id itself
		local searchId = qKind == "search" and qData and type(qData.pr) == "table" and qData.pr.sid or nil
		local items = Workspace:FindFirstChild("StoryCarry")
		for _, item in ipairs(items and items:GetChildren() or {}) do
			local itemPos = item:GetAttribute("StoryOwner") == LocalPlayer.UserId and Movement.getModelPos(item)
			if itemPos and (itemPos - pin.pos).Magnitude <= 16 then
				searchId = item:GetAttribute("StorySid") or searchId
			end
		end
		if type(searchId) == "string" then
			local stAct = getRemote("StoryAct", "RemoteFunction")
			if stAct and (now - farm.lastPromptAt) >= 1.2 then
				farm.lastPromptAt = now
				task.spawn(function()
					pcall(stAct.InvokeServer, stAct, "search", searchId)
				end)
				Automation.status = "Searching: " .. tostring(pin.title or "quest clue")
				return true
			end
		end

		-- 2G. Trigger StorySearch / StoryTalk / StoryQuestTalk / StoryCarry prompts
		for _, container in ipairs(present(Workspace:FindFirstChild("StoryCarry"), Workspace:FindFirstChild("StoryPeople"), Workspace:FindFirstChild("StoryClient"), Workspace:FindFirstChild("World"))) do
			if container then
				for _, desc in ipairs(container:GetDescendants()) do
					if desc:IsA("ProximityPrompt") and desc.Enabled
						and not desc:GetAttribute("ShopPrompt")
						and not desc:GetAttribute("ShrinePrompt")
					then
						local p = Movement.getModelPos(desc.Parent)
						if p and (p - pin.pos).Magnitude <= 16 then
							triggerPromptSafe(desc, now)
							Automation.status = "Interacting: " .. tostring(pin.title or "quest target")
							return true
						end
					end
				end
			end
		end

		if isCombatStep or qKind == "go" or qKind == "stay" then
			Automation.status = (qKind == "hold" or qKind == "stay")
				and ("Holding area: " .. tostring(pin.title or "Quest"))
				or ("Waiting for quest enemies: " .. tostring(pin.title or "Quest"))
			return true
		end
		return false, "Quest objective waiting"
	end

	-- What 09b needs from this file
	Automation.kit = {
		remote    = getRemote,
		running   = function() return isFarmRunning() and not ctx.StaffPaused end,
		dismount  = dismountUnderneathIfNeeded,
		engage    = engageEnemy,
		scan      = scanNearestEnemy,
		prompt    = triggerPromptSafe,
		stepStory = stepStoryQuest,
		setStatus = function(text) Automation.status = text end,
		setTask   = function(name) Automation.activeTask = name end,
		setSpare  = function(on) sustainState.spareDowned = on end,
		sense     = function(now)
			if LocalPlayer:GetAttribute("CursedSensing") ~= true and (now - farm.lastSenseAt) >= 3.0 then
				farm.lastSenseAt = now
				GameAdapter.tapAction("CursedSense")
			end
		end,
		holding   = function(now)
			if now >= farm.activePromptHoldTo then return false end
			local prompt = missionState.activeHoldPrompt
			if Automation.shouldYieldToDefense(now) or (prompt and (not prompt.Parent or not prompt.Enabled)) then
				releaseActivePromptHold()
				return false
			end
			return true
		end,
	}

	farm.stepCursedGrounds = stepCursedGrounds
end
