-- Picks and attacks enemies.
return function(ctx)
	local farm = ctx.farm
	local RejectionMemo = require("./rejection-memo")
	local Moves = require("../decide/moves")
	local Targets = require("../decide/targets")
	local Workspace = game:GetService("Workspace")
	local CollectionService = game:GetService("CollectionService")
	local LocalPlayer = ctx.LocalPlayer
	local AC_LIMITS = ctx.AC_LIMITS
	local GameAdapter = ctx.GameAdapter
	local targetBlacklist = farm.targetBlacklist
	local ikPending = farm.ikPending
	local ParryEngine = ctx.ParryEngine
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
		local hostile, isBoss = Targets.isHostile(
			GameAdapter.describeEntity(model, missionState.friendlyModels[model] == true), onlyBosses)
		if not hostile then return false end

		local hrp = GameAdapter.getModelRoot(model)
		if not hrp or hrp.Position.Y < AC_LIMITS.automation.voidFloorY then return false end -- EC-029

		local curHp, maxHp = getEntityHealth(model)
		if not curHp or curHp <= 0 then return false end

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
	local rejected = RejectionMemo.new(0.3)
	local function isHostilePvETarget(model, myChar, onlyBosses, now)
		if rejected:isRejected(model, onlyBosses, now) then return false end
		local ok, hrp, curHp, maxHp, isBoss = isHostilePvETargetRaw(model, myChar, onlyBosses, now)
		if not ok and model and model.Parent then
			rejected:reject(model, onlyBosses, now)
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

	-- Who attacked us: an attack about to land, or a hit nobody announced, charged to the closest enemy
	local HURT_US_SEC, HIT_MIN, HITTER_REACH = 8, 1.5, 30
	local hurtUsAt = setmetatable({}, { __mode = "k" })
	local lastHealth, lastHealthAt = nil, 0
	local function noteAttackers(myChar, hostiles, now)
		for _, threat in pairs(ParryEngine.activeThreats) do
			if threat.attacker and not threat.canceled and (threat.lastDist or math.huge) <= (threat.reach or 9) then
				hurtUsAt[threat.attacker] = now
			end
		end
		local hum = myChar:FindFirstChildOfClass("Humanoid")
		local health = hum and hum.Health
		-- An old reading says nothing about when the health was lost
		if health and lastHealth and now - lastHealthAt < 1 and lastHealth - health >= HIT_MIN then
			local root, closest, closestDist = GameAdapter.getModelRoot(myChar), nil, HITTER_REACH
			for _, foe in ipairs(hostiles) do
				local dist = root and (foe.hrp.Position - root.Position).Magnitude or math.huge
				if dist < closestDist then closest, closestDist = foe, dist end
			end
			if closest then hurtUsAt[closest.id] = now end
		end
		lastHealth, lastHealthAt = health, now
	end

	local function hasAreaMoveReady()
		local settings = ctx.Character.moveSettings()
		for _, move in ipairs(ctx.Character.profile().moves) do
			if move.kind == "area" and move.ready and Moves.isAllowed(move, settings) then return true end
		end
		return false
	end

	local GROUP_RADIUS = 10

	-- onlyHurtUs: self-defense, which leaves alone whoever did not attack
	local function scanNearestEnemy(myChar, refPos, maxRadius, onlyBosses, now, onlyHurtUs)
		local callId = LocalPlayer:GetAttribute("MissionCallId")
		local checkVeil = callId ~= nil and tostring(callId) ~= ""
		local radius = maxRadius or 900
		local hostiles = {}
		for _, m in ipairs(getEntityCandidates(os.clock())) do
			local ok, hrp, curHp, maxHp, isBoss = isHostilePvETarget(m, myChar, onlyBosses, now)
			if ok and hrp then
				local distance = (hrp.Position - refPos).Magnitude
				if distance <= radius and not (checkVeil and isBlockedByMissionVeil(refPos, hrp.Position)) then
					hostiles[#hostiles + 1] = {
						id = m, distance = distance, isBoss = isBoss, downed = isDownedExecuteTarget(m, curHp),
						hrp = hrp, hp = curHp, maxHp = maxHp, near = 0,
					}
				end
			end
		end

		noteAttackers(myChar, hostiles, now)
		local wantsGroups = #hostiles > 1 and hasAreaMoveReady()
		for _, foe in ipairs(hostiles) do
			foe.hurtUs = now - (hurtUsAt[foe.id] or -math.huge) <= HURT_US_SEC
			for _, other in ipairs(wantsGroups and hostiles or {}) do
				if other ~= foe and (other.hrp.Position - foe.hrp.Position).Magnitude <= GROUP_RADIUS then
					foe.near += 1
				end
			end
		end
		local best = Targets.pick(hostiles, {
			radius = radius, wantsGroups = wantsGroups, current = farm.engagedTarget, onlyHurtUs = onlyHurtUs,
		})
		if not best then return nil, nil, 0, 100 end
		return best.id, best.hrp, best.hp, best.maxHp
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
