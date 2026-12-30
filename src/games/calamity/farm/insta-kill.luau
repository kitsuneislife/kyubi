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
	local present = farm.present
	local ikPending = farm.ikPending
	local IK_COL_OWNED = farm.IK_COL_OWNED
	local IK_COL_UNOWNED = farm.IK_COL_UNOWNED
	local ikChamsPool = farm.ikChamsPool
	local getIkChamSlot = farm.getIkChamSlot
	local clearIkChams = farm.clearIkChams
	local resetInstaKillState = farm.resetInstaKillState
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

	farm.stepInstaKill = stepInstaKill
end
