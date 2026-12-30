-- Spends stat points at a shrine, and unlocks every shrine.
local Ladder = require("../../../core/ladder")

return function(ctx)
	local farm = ctx.farm
	local Workspace = game:GetService("Workspace")
	local CollectionService = game:GetService("CollectionService")
	local LocalPlayer = ctx.LocalPlayer
	local AC_LIMITS = ctx.AC_LIMITS
	local S = ctx.S
	local isAliveEpoch = ctx.isAliveEpoch
	local regTask = ctx.regTask
	local Automation = farm.Automation
	local GameAdapter = ctx.GameAdapter
	local Movement = ctx.Movement
	local getRemote = farm.getRemote
	local RaidHelper = farm.RaidHelper
	local leaveShrineIfOwned = farm.leaveShrineIfOwned
	local triggerPromptSafe = farm.triggerPromptSafe
	local findFirstEnabledPrompt = farm.findFirstEnabledPrompt

	-- ========================================================================
	-- SHRINE AUTO-STATS & 1-CLICK SHRINE UNLOCKER (EC-071..EC-080)
	-- ========================================================================
	local SHRINE_ASIDE_SEC = 120 -- a shrine that could not be reached (FSM-3)
	local SHRINE_TRIP_SEC = 35 -- then the next shrine gets its turn
	local shrineRunActive = false
	local STAT_CASCADE_ORDER = { "Strength", "Defense", "Agility", "Intelligence", "Barrier" }

	local function pickSpendableStat()
		local pts = tonumber(LocalPlayer:GetAttribute("InvestmentPoints")) or 0
		if pts <= 0 then return nil, 0 end

		local globalCap = tonumber(LocalPlayer:GetAttribute("StatCap")) or 100
		local noCe = (LocalPlayer:GetAttribute("Energy") == "none")

		-- Intelligence adds 0.4% EXP per point (Stats.ExpGain), so the reroll farm fills it first
		local ordered = { S.farm.rerollFarm and "Intelligence" or tostring(S.farm.focusStat or "Strength") }
		for _, st in ipairs(STAT_CASCADE_ORDER) do
			if st ~= ordered[1] then
				ordered[#ordered + 1] = st
			end
		end

		for _, statName in ipairs(ordered) do
			if not (noCe and statName == "Barrier") then
				local curVal = tonumber(LocalPlayer:GetAttribute(statName)) or 0
				local thisCap = tonumber(LocalPlayer:GetAttribute(statName .. "Cap")) or globalCap
				local limit = tonumber(ctx.setting("FarmStatMax_" .. statName)) or 300
				if limit < 300 then thisCap = math.min(thisCap, limit) end -- 300 means no stop
				if thisCap > 0 and curVal < thisCap then
					local room = thisCap - curVal
					local chunk = (pts >= 10 and room >= 10) and 10 or 1
					return statName, chunk
				end
			end
		end

		return nil, 0
	end
	farm.pickSpendableStat = pickSpendableStat

	local function findNearestShrine(myPos)
		local bestModel, bestKneelPos, bestDist = nil, nil, math.huge
		for _, sh in ipairs(CollectionService:GetTagged("Shrine")) do
			if sh:IsDescendantOf(Workspace) then
				local kneelCF = (farm.ShrineMod and type(farm.ShrineMod.KneelOf) == "function" and farm.ShrineMod.KneelOf(sh)) or nil
				local p = (typeof(kneelCF) == "CFrame" and kneelCF.Position) or Movement.getModelPos(sh)
				if p then
					local d = (p - myPos).Magnitude
					if d < bestDist then
						bestDist = d
						bestModel = sh
						bestKneelPos = p
					end
				end
			end
		end
		return bestModel, bestKneelPos, bestDist
	end

	local function runShrineStatSession(myChar, myHrp, dt, now)
		if now < farm.shrineBackoffTo then return false end
		if Movement.isLocalInCombat(myChar) or RaidHelper.isActive() then
			if farm.shrineKneelOwned then leaveShrineIfOwned() end
			return false
		end

		local pts = tonumber(LocalPlayer:GetAttribute("InvestmentPoints")) or 0
		local minBatch = math.max(1, tonumber(S.farm.statBatch) or 3)
		local targetStat, chunk = pickSpendableStat()
		-- Map quests stay closed until Aina's first scene was seen to the end
		local meetAina = LocalPlayer:GetAttribute("AinaNext") == 1
		if meetAina then
			targetStat, minBatch = targetStat or "skills", 0
		end
		if not targetStat or (not farm.shrineKneelOwned and pts < minBatch) then
			if farm.shrineKneelOwned then leaveShrineIfOwned() end
			return false
		end

		local shrineModel, kneelPos, dist = findNearestShrine(myHrp.Position)
		if not shrineModel or not kneelPos then return false end

		-- Travel to exact Shrine.KneelOf position (EC-073)
		if dist > AC_LIMITS.automation.shrineReach then
			local travel, text = Movement.farmTravel({
				kind = "point", key = "stat shrine", label = "a shrine to upgrade " .. targetStat, at = kneelPos,
				reach = AC_LIMITS.automation.shrineReach, height = 2.5, lift = 22, speed = S.move.tweenSpeed,
			})
			if travel == "aside" or travel == "waiting" then
				-- Other work goes on; the points can wait
				farm.shrineBackoffTo = now + SHRINE_ASIDE_SEC
				Movement.setFarmDriving(false)
				return false
			end
			Automation.status = text
			return true
		end

		-- Trigger ShrinePrompt & wait for server Kneeling attribute (EC-071)
		if LocalPlayer:GetAttribute("Kneeling") == nil then
			Movement.setFarmDriving(false)
			local pr = findFirstEnabledPrompt(shrineModel, "ShrinePrompt") or findFirstEnabledPrompt(shrineModel, nil)
			if pr then
				farm.shrineKneelOwned = true
				triggerPromptSafe(pr, now)
				Automation.status = "Kneeling at Shrine..."
			else
				farm.shrineBackoffTo = now + 10.0
			end
			return true
		end

		-- Server confirmed Kneeling ~= nil -> safe to invoke InvestStat (EC-071, EC-075)
		if not farm.shrineBusy then
			farm.shrineBusy = true
			farm.shrineKneelOwned = true
			regTask(task.spawn(function()
				task.wait(0.35)
				local invRem = getRemote("InvestStat", "RemoteFunction")
				while isAliveEpoch() and S.farm.autoStats and not ctx.StaffPaused do
					local curCh = LocalPlayer.Character
					if not curCh or Movement.isLocalInCombat(curCh) or LocalPlayer:GetAttribute("Kneeling") == nil then
						break
					end
					local stName, amt = pickSpendableStat()
					if not stName or amt <= 0 or not invRem then break end
					Automation.status = ("Upgrading %s (+%d)..."):format(stName, amt)
					local beforeVal = tonumber(LocalPlayer:GetAttribute(stName)) or 0
					local okInv = pcall(function() invRem:InvokeServer(stName, amt) end)
					task.wait(0.28)
					local afterVal = tonumber(LocalPlayer:GetAttribute(stName)) or beforeVal
					if not okInv or afterVal <= beforeVal then
						farm.shrineBackoffTo = os.clock() + 15.0
						break
					end
					Automation.stats.statsSpent = Automation.stats.statsSpent + (afterVal - beforeVal)
				end
				if ctx.RerollFarm then ctx.RerollFarm.learn() end
				if meetAina and isAliveEpoch() then
					Automation.status = "Meeting Aina"
					local since = os.clock()
					while os.clock() - since < 7 and LocalPlayer:GetAttribute("Kneeling") ~= nil do task.wait(0.2) end
					local story = getRemote("StoryAct", "RemoteFunction")
					if story and LocalPlayer:GetAttribute("Kneeling") ~= nil then pcall(story.InvokeServer, story, "aina", "1") end
					farm.shrineBackoffTo = os.clock() + 15 -- the attribute needs a moment
				end
				leaveShrineIfOwned()
				farm.shrineBusy = false
			end))
		end
		return true
	end

	-- Flies to one shrine and kneels there; true when the game answered with Kneeling.
	local function unlockShrine(item, status)
		local errand = ctx.newErrand(Movement.SHRINES, Ladder.ERRAND, "you are unlocking shrines")
		local spent, last, arrived = 0, os.clock(), false
		while Automation.unlockingShrine and isAliveEpoch() and spent < SHRINE_TRIP_SEC do
			local ch = GameAdapter.getLocalCharacter()
			if not ch or Movement.isLocalInCombat(ch) then
				Automation.unlockingShrine = false
				break
			end
			local state, text = errand:step({
				kind = "point", label = item.title, at = item.pos, reach = 3.4, height = 2.5, lift = 24,
				speed = S.move.tweenSpeed,
			})
			local clock = os.clock()
			if state ~= "paused" then spent += clock - last end
			last = clock
			Automation.status = if state == "arrived" then status else ("%s. %s"):format(status, text)
			arrived = state == "arrived"
			if arrived or state == "aside" then break end
			task.wait(0.03)
		end
		errand:stop()
		if not arrived then return false end

		local pr = findFirstEnabledPrompt(item.model, "ShrinePrompt") or findFirstEnabledPrompt(item.model, nil)
		if not pr then return false end
		farm.shrineKneelOwned = true
		triggerPromptSafe(pr, os.clock())
		local waitK = os.clock()
		while isAliveEpoch() and LocalPlayer:GetAttribute("Kneeling") == nil and (os.clock() - waitK) < 2.6 do
			task.wait(0.1)
		end
		if LocalPlayer:GetAttribute("Kneeling") == nil then
			farm.shrineKneelOwned = false
			return false
		end
		task.wait(0.45)
		leaveShrineIfOwned()
		task.wait(0.7)
		return true
	end

	-- 1-Click Unlock All Shrines utility button action; pressed again, it stops
	function Automation.unlockAllShrines()
		if Automation.unlockingShrine then
			Automation.unlockingShrine = false
			return
		end
		if shrineRunActive then return end -- the last run is still leaving its shrine
		if ctx.StaffPaused then
			ctx.notify("Paused", "Paused while a moderator is in the server.", 3)
			return
		end
		local ch, hrp = GameAdapter.getLocalCharacter()
		if not ch or not hrp or Movement.isLocalInCombat(ch) then
			ctx.notify("Cannot Start", "Leave combat and spawn your character first.", 3.5)
			return
		end

		local shrines = {}
		local knownStr = tostring(LocalPlayer:GetAttribute("ShrinesKnown") or "")
		for _, sh in ipairs(CollectionService:GetTagged("Shrine")) do
			if sh:IsDescendantOf(Workspace) then
				local shId = (farm.ShrineMod and type(farm.ShrineMod.IdOf) == "function" and farm.ShrineMod.IdOf(sh)) or tostring(sh:GetAttribute("ShrineId") or "")
				if shId == "" or not knownStr:find(shId, 1, true) then
					local kcf = (farm.ShrineMod and type(farm.ShrineMod.KneelOf) == "function" and farm.ShrineMod.KneelOf(sh)) or nil
					local pos = (typeof(kcf) == "CFrame" and kcf.Position) or Movement.getModelPos(sh)
					if pos then
						shrines[#shrines + 1] = { model = sh, pos = pos, title = (farm.ShrineMod and farm.ShrineMod.TitleOf and farm.ShrineMod.TitleOf(sh)) or "Shrine" }
					end
				end
			end
		end
		if #shrines == 0 then
			ctx.notify("All Shrines Unlocked", "Every Shrine in this area is already unlocked!", 3.5)
			return
		end

		Automation.unlockingShrine = true
		shrineRunActive = true
		Movement.setFarmDriving(false) -- the queue waits until the shrines are done
		ctx.notify("Unlocking Shrines", ("Visiting %d undiscovered shrines. Press again to stop."):format(#shrines), 3.5)
		regTask(task.spawn(function()
			local unlocked = 0
			for idx, item in ipairs(shrines) do
				if not isAliveEpoch() or not Automation.unlockingShrine or ctx.StaffPaused then break end
				if unlockShrine(item, ("Unlocking shrines, %d of %d"):format(idx, #shrines)) then
					unlocked = unlocked + 1
				end
			end
			Automation.unlockingShrine = false
			shrineRunActive = false
			Automation.status = "Idle"
			ctx.notify("Shrines Unlocked", ("Unlocked %d of %d shrines for fast travel."):format(unlocked, #shrines), 4)
		end))
	end

	farm.runShrineStatSession = runShrineStatSession
end
