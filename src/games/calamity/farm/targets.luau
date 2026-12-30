-- Picks and attacks enemies.
return function(ctx)
	local farm = ctx.farm
	local Players = game:GetService("Players")
	local Workspace = game:GetService("Workspace")
	local CollectionService = game:GetService("CollectionService")
	local LocalPlayer = ctx.LocalPlayer
	local AC_LIMITS = ctx.AC_LIMITS
	local GameAdapter = ctx.GameAdapter
	local myMissionRunId = farm.myMissionRunId
	local targetBlacklist = farm.targetBlacklist
	local ikPending = farm.ikPending
	local missionState = farm.missionState

	-- ========================================================================
	-- TARGET FILTERING, COMBAT POSITIONING & OFFENSIVES (EC-031..EC-042)
	-- ========================================================================
	local function getEntityHealth(model)
		local hum = model:FindFirstChildOfClass("Humanoid")
		if hum then
			local cur = hum.Health
			local rec = ikPending[model]
			if cur <= 0 and rec and (rec.tries or 0) > 0 and model:GetAttribute("Died") ~= true and (tonumber(rec.beforeHp) or 0) > 0 then
				cur = rec.beforeHp
			end
			return cur, math.max(hum.MaxHealth, 1), hum
		end
		local cur = tonumber(model:GetAttribute("Health"))
		local mx  = tonumber(model:GetAttribute("MaxHealth")) or 100
		return cur, math.max(mx, 1), nil
	end

	local EXECUTE_REACH = 5.2 -- GripPrompt.luau

	local function isDownedExecuteTarget(model, curHp)
		if not curHp or curHp <= 0 or model:GetAttribute("Died") == true then
			return false
		end
		-- All the game's own Grip prompt checks. Limp is only the ragdoll of a heavy hit, on healthy enemies too
		return model:GetAttribute("KnockedDown") == true
	end

	-- onlyBosses: true = bosses only, "none" = no world bosses, false = anything hostile
	local function isHostilePvETargetRaw(model, myChar, onlyBosses, now)
		if not model or model == myChar or not model:IsA("Model") or not model.Parent then
			return false
		end
		local exp = targetBlacklist[model]
		if exp and now < exp then return false end
		local questOf = model:GetAttribute("StoryQuestFoe")
		if questOf ~= nil and questOf ~= LocalPlayer.UserId then return false end -- someone else's quest, pays us nothing
		if Players:GetPlayerFromCharacter(model) ~= nil then return false end -- PvE farm never attacks players (EC-034)
		if model:GetAttribute("SpawnProtected") == true
			or model:GetAttribute("Died") == true
			or model:GetAttribute("Dead") == true
		then
			return false
		end

		-- Strict Mission Civilian / Witness / Escort Ally / Assessor / Peaceful Kaisen / Story NPC protection (live verified v1304)
		local faction = tostring(model:GetAttribute("Faction") or "")
		if faction == "Ally"
			or faction == "Civilian"
			or faction == "Friendly"
			or model:GetAttribute("Civilian") == true
			or model:GetAttribute("Witness") == true
			or model:GetAttribute("Ally") == true
			or model:GetAttribute("Escort") == true
			or model:GetAttribute("EscortAlly") == true
			or model:GetAttribute("EscortOf") ~= nil
			or model:GetAttribute("MissionEscort") ~= nil
			or model:GetAttribute("EscortKind") ~= nil
			or model:GetAttribute("Assessor") ~= nil
			or model:GetAttribute("Friendly") == true
			or model:GetAttribute("StoryPerson") ~= nil
			or model:GetAttribute("Disguised") == true
			or missionState.friendlyModels[model] == true
		then
			return false
		end

		local ownerId = model:GetAttribute("SummonOf") or model:GetAttribute("OwnerId") or model:GetAttribute("OwnerUserId")
		if ownerId == LocalPlayer.UserId or ownerId == myMissionRunId() then return false end -- EC-032

		if CollectionService:HasTag(model, "WeaponShop_Keeper")
			or CollectionService:HasTag(model, "FoodShop_Keeper")
			or CollectionService:HasTag(model, "Tailor_Keeper")
			or CollectionService:HasTag(model, "BM_Vendor")
		then
			return false
		end

		local isRaidFoe = (model:GetAttribute("RaidFoe") ~= nil)
		local isBoss = CollectionService:HasTag(model, "Boss")
			or model:GetAttribute("Boss") ~= nil
			or model:GetAttribute("BossId") ~= nil
			or model:GetAttribute("MissionBoss") == true
			or model:GetAttribute("ChallengeBoss") ~= nil
			or model:GetAttribute("Mammoth") ~= nil
			or ((tonumber(model:GetAttribute("KaisenGrade")) or 0) >= 6 and (tonumber(model:GetAttribute("KaisenAggro") or 0) > 0))

		if onlyBosses == "none" and model:GetAttribute("ChallengeBoss") ~= nil then return false end
		if onlyBosses == true and not isBoss then return false end

		-- Peaceful townsfolk, Jujutsu Tech Instructors & passive Kaisen NPCs (EC-033 + live v1304 Kaisen/Assessor fix)
		-- Note: RaidFoe enemies (Kukuru Unit, Warehouse Intruders, Raid Curses) carry NoReward=true and are always hostile!
		if not isBoss and not isRaidFoe then
			if model:GetAttribute("KaisenFolk") == true and (tonumber(model:GetAttribute("KaisenAggro") or 0) == 0) then
				return false
			end
			if (faction == "Kaisen" or model:GetAttribute("Kaisen") ~= nil)
				and (tonumber(model:GetAttribute("KaisenAggro") or 0) == 0 or tostring(model:GetAttribute("KaisenState") or "") == "escort")
			then
				return false
			end
			if model:GetAttribute("NoReward") == true
				and faction ~= "Curse"
				and faction ~= "CurseUser"
				and model:GetAttribute("Curse") ~= true
				and model:GetAttribute("CurseUser") ~= true
			then
				return false
			end
		end

		local hrp = GameAdapter.getModelRoot(model)
		if not hrp or hrp.Position.Y < AC_LIMITS.automation.voidFloorY then return false end -- EC-029

		local curHp, maxHp = getEntityHealth(model)
		if not curHp or (curHp <= 0 and not isBoss) then return false end
		if curHp <= 0 then return false end

		return true, hrp, curHp, maxHp, isBoss
	end

	local function isBlockedByMissionVeil(fromPos, toPos)
		if typeof(fromPos) ~= "Vector3" or typeof(toPos) ~= "Vector3" then return false end
		local world = Workspace:FindFirstChild("World")
		local missions = world and world:FindFirstChild("Missions")
		if not missions then return false end
		local callId = tostring(LocalPlayer:GetAttribute("MissionCallId") or "")
		for _, mFolder in ipairs(missions:GetChildren()) do
			if callId == "" or mFolder.Name:find(callId, 1, true) then
				local veils = mFolder:FindFirstChild("Veils")
				if veils then
					for _, wall in ipairs(veils:GetChildren()) do
						if wall:IsA("BasePart") and wall.CanCollide then
							local hs = wall.Size * 0.5
							local p1 = wall.CFrame:PointToObjectSpace(fromPos)
							local p2 = wall.CFrame:PointToObjectSpace(toPos)
							local crossesZ = (p1.Z * p2.Z < 0)
								or (math.abs(p1.Z) <= hs.Z + 2.0 and math.abs(p2.Z) > hs.Z + 4.0 and (p1.Z == 0 or (p1.Z > 0) ~= (p2.Z > 0)))
							if crossesZ then
								local t = (p1.Z ~= p2.Z) and math.clamp(p1.Z / (p1.Z - p2.Z), 0, 1) or 0.5
								local hitX = p1.X + (p2.X - p1.X) * t
								local hitY = p1.Y + (p2.Y - p1.Y) * t
								if math.abs(hitX) <= hs.X + 4.0 and math.abs(hitY) <= hs.Y + 4.0 then
									return true
								end
							end
						end
					end
				end
			end
		end
		return false
	end

	-- Most candidates (civilians, allies, the dead, other people's quest foes) are rejected, and rejecting costs about thirty attribute reads each.
	-- A rejection is remembered for 0.3 s so the per-frame scans stop repeating it.
	local hostileNoUntil = setmetatable({}, { __mode = "k" })
	local function isHostilePvETarget(model, myChar, onlyBosses, now)
		local memo = hostileNoUntil[model]
		local key = onlyBosses and 2 or 1
		if memo and memo[key] and now < memo[key] then return false end
		local ok, hrp, curHp, maxHp, isBoss = isHostilePvETargetRaw(model, myChar, onlyBosses, now)
		if not ok and model and model.Parent then
			if not memo then
				memo = {}
				hostileNoUntil[model] = memo
			end
			memo[key] = now + 0.3
		end
		return ok, hrp, curHp, maxHp, isBoss
	end

	-- enemy list for the scans below: rebuilt at most every 0.25 s instead of on every call
	local entityCandCache = { at = -1, list = {} }
	local function getEntityCandidates(now)
		if now - entityCandCache.at < 0.25 then return entityCandCache.list end
		local list = {}
		local world = Workspace:FindFirstChild("World")
		local entities = world and world:FindFirstChild("Entities")
		if entities then
			for _, m in ipairs(entities:GetChildren()) do
				list[#list + 1] = m
			end
		end
		for _, b in ipairs(CollectionService:GetTagged("Boss")) do
			if b:IsA("Model") then
				list[#list + 1] = b
			elseif b.Parent and b.Parent:IsA("Model") then
				list[#list + 1] = b.Parent
			end
		end
		entityCandCache.list = list
		entityCandCache.at = now
		return list
	end

	local function scanNearestEnemy(myChar, refPos, maxRadius, onlyBosses, now)
		local bestModel, bestHrp, bestHp, bestMaxHp, bestDist = nil, nil, 0, 100, maxRadius or 900
		local candidates = getEntityCandidates(os.clock())

		local checkVeil = (LocalPlayer:GetAttribute("MissionCallId") ~= nil and tostring(LocalPlayer:GetAttribute("MissionCallId")) ~= "")
		for _, m in ipairs(candidates) do
			local ok, hrp, curHp, maxHp, isBoss = isHostilePvETarget(m, myChar, onlyBosses, now)
			if ok and hrp then
				if checkVeil and isBlockedByMissionVeil(refPos, hrp.Position) then
					continue
				end
				local d = (hrp.Position - refPos).Magnitude
				local scoreDist = isBoss and (d * 0.65) or d
				-- Finish one before starting the next. In a group the others stand closer to us than the one we knocked back
				if m == farm.engagedTarget then scoreDist = d <= 45 and 0 or scoreDist * 0.45 end
				if scoreDist < bestDist then
					bestDist = scoreDist
					bestModel = m
					bestHrp = hrp
					bestHp = curHp
					bestMaxHp = maxHp
				end
			end
		end
		return bestModel, bestHrp, bestHp, bestMaxHp
	end

	local function getPrettyEnemyName(model)
		local raw = tostring(model:GetAttribute("CurseName") or model:GetAttribute("CurseUserName") or model:GetAttribute("Boss") or model:GetAttribute("KaisenName") or model:GetAttribute("CursePersona") or model.Name)
		if raw:match("^%x+%-%x+%-%x+") then
			return (model:GetAttribute("Curse") or model:GetAttribute("CursePersona")) and "Curse Spirit" or "Sorcerer"
		end
		return raw
	end

	farm.EXECUTE_REACH = EXECUTE_REACH
	farm.isDownedExecuteTarget = isDownedExecuteTarget
	farm.isHostilePvETarget = isHostilePvETarget
	farm.getEntityCandidates = getEntityCandidates
	farm.scanNearestEnemy = scanNearestEnemy
	farm.getPrettyEnemyName = getPrettyEnemyName
end
