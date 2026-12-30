-- Boss farm.
return function(ctx)
	local farm = ctx.farm
	local Workspace = game:GetService("Workspace")
	local CollectionService = game:GetService("CollectionService")
	local BossNames = require("./boss-names")
	local S = ctx.S
	local Automation = farm.Automation
	local Movement = ctx.Movement
	local sustainState = farm.sustainState
	local dismountUnderneathIfNeeded = farm.dismountUnderneathIfNeeded
	local triggerPromptSafe = farm.triggerPromptSafe
	local findFirstEnabledPrompt = farm.findFirstEnabledPrompt
	local isHostilePvETarget = farm.isHostilePvETarget
	local engageEnemy = farm.engageEnemy

	-- ========================================================================
	-- BOSS FARM (PER-BOSS FILTER + REWARD COOLDOWN CHECK + WORLD/MIST GATES)
	-- ========================================================================
	local function journalBosses()
		local journal = ctx.scene.JournalMod
		return journal and type(journal.Bosses) == "table" and journal.Bosses or {}
	end

	local function isBossTargetEnabled(nameOrKey)
		local bt = type(S.farm.bossTargets) == "table" and S.farm.bossTargets or nil
		if not bt then return true end
		return BossNames.isSelected(journalBosses(), bt, nameOrKey)
	end

	local function findLiveSelectedBoss(myChar, refPos, now)
		local bestModel, bestHrp, bestHp, bestMaxHp, bestDist = nil, nil, 0, 100, 2600
		local candidates = {}
		local world = Workspace:FindFirstChild("World")
		local entities = world and world:FindFirstChild("Entities")
		if entities then
			for _, m in ipairs(entities:GetChildren()) do candidates[#candidates + 1] = m end
		end
		for _, b in ipairs(CollectionService:GetTagged("Boss")) do
			local bm = b:IsA("Model") and b or (b.Parent and b.Parent:IsA("Model") and b.Parent or nil)
			if bm then candidates[#candidates + 1] = bm end
		end
		for _, m in ipairs(candidates) do
			local ok, hrp, curHp, maxHp, isBoss = isHostilePvETarget(m, myChar, true, now)
			if ok and hrp and isBoss then
				local tag = tostring(m:GetAttribute("Boss") or m:GetAttribute("BossId") or m:GetAttribute("ChallengeBoss") or m.Name)
				local isMammoth = (m:GetAttribute("Mammoth") ~= nil)
				if isMammoth or isBossTargetEnabled(tag) then
					local d = (hrp.Position - refPos).Magnitude
					if d < bestDist then
						bestDist = d
						bestModel = m
						bestHrp = hrp
						bestHp = curHp
						bestMaxHp = maxHp
					end
				end
			end
		end
		return bestModel, bestHrp, bestHp, bestMaxHp
	end

	local ASIDE_SEC = 120 -- a boss that could not be reached (FSM-3)
	local skipUntil = {} -- [boss key] = clock

	local function stepBossFarm(myChar, myHrp, dt, now)
		-- 1. Live spawned matching Boss entity in Workspace
		local liveBoss, bHrp, bHp, bMax = findLiveSelectedBoss(myChar, myHrp.Position, now)
		if liveBoss and bHrp then
			Automation.activeTask = "Boss Farm"
			return engageEnemy(myChar, myHrp, liveBoss, bHrp, bHp, bMax, dt, now)
		end

		-- 2. Global BossTimers check filtered by S.farm.bossTargets & S.farm.bossSkipRewardCd
		local bosses = Movement.getBossStatuses(false)
		local skipRewardCd = (S.farm.bossSkipRewardCd == true)
		local bestEntry, bestDist = nil, math.huge
		local anySelected = false
		for _, b in ipairs(bosses) do
			if isBossTargetEnabled(b.name) or isBossTargetEnabled(b.key) then
				anySelected = true
				local rewardOk = (not skipRewardCd) or b.fullReward
				if b.isUp and rewardOk and now >= (skipUntil[b.key] or 0) and typeof(b.pos) == "Vector3" and b.pos.Magnitude >= 25 then
					local d = (b.pos - myHrp.Position).Magnitude
					if d < bestDist then
						bestDist = d
						bestEntry = b
					end
				end
			end
		end
		if not bestEntry then
			return false, anySelected and "Bosses on cooldown" or "No bosses selected"
		end

		Automation.activeTask = "Boss Farm"
		if bestDist > 9.5 then
			sustainState.bossArrivedAt = nil
			dismountUnderneathIfNeeded(myChar, myHrp)
			local travel, text = Movement.farmTravel({
				kind = "point", key = "boss:" .. bestEntry.key, label = bestEntry.name, at = bestEntry.pos,
				reach = 8, height = 3, lift = 26, speed = S.move.tweenSpeed,
			})
			if travel == "aside" then
				skipUntil[bestEntry.key] = now + ASIDE_SEC
				Movement.setFarmDriving(false)
				return false, text
			end
			Automation.status = text
			return true
		end

		farm.atChosenBossAt = now -- lets events accept this boss's room invitation
		dismountUnderneathIfNeeded(myChar, myHrp)
		Movement.setFarmDriving(false)
		-- Check Veil MistGate prompt OR WorldBoss challenge NPC prompt (Naoya / Toji / Yuta)
		local pr = bestEntry.gate and findFirstEnabledPrompt(bestEntry.gate, nil) or nil
		if not pr then
			local world = Workspace:FindFirstChild("World")
			local ents = world and world:FindFirstChild("Entities")
			if ents then
				for _, m in ipairs(ents:GetChildren()) do
					local cb = tostring(m:GetAttribute("ChallengeBoss") or ""):lower()
					if cb ~= "" and cb == bestEntry.key then
						pr = findFirstEnabledPrompt(m, nil)
						if pr then break end
					end
				end
			end
		end
		if pr then
			triggerPromptSafe(pr, now)
			Automation.status = "Challenging " .. bestEntry.name .. "..."
			return true
		end
		sustainState.bossArrivedAt = sustainState.bossArrivedAt or now
		if now - sustainState.bossArrivedAt < 6 then -- the gate or the challenger loads in after we arrive
			Automation.status = "Waiting for " .. bestEntry.name
			return true
		end
		return false, bestEntry.name .. " gate not ready"
	end

	farm.stepBossFarm = stepBossFarm
end
