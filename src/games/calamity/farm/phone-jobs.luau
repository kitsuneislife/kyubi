-- Takes jobs over the phone.
return function(ctx)
	local farm = ctx.farm
	local Workspace = game:GetService("Workspace")
	local LocalPlayer = ctx.LocalPlayer
	local Movement = ctx.Movement
	local present = farm.present
	local myMissionRunId = farm.myMissionRunId
	local promptBlacklist = farm.promptBlacklist
	local missionState = farm.missionState

	-- ========================================================================
	-- PHONE JOBS, PICKUP CAR BOARDING & FULL 6-KIND MISSION BRAIN (v1301)
	-- ========================================================================
	local MISSION_KIND_PRIORITY = {
		help     = 1,
		exit     = 2,
		presence = 3,
		body     = 4,
		item     = 4,
		ally     = 4,
		clue     = 5,
		search   = 5,
		talk     = 6,
		onward   = 7,
		boss     = 8,
		seen     = 8,
		vengeful = 9,
		curse    = 9,
	}

	local function getActivePickupCar()
		if farm.MissionPickupMod and type(farm.MissionPickupMod._cars) == "table" then
			for _, car in pairs(farm.MissionPickupMod._cars) do
				if type(car) == "table" and car.mine == true and not car.leaving and not car.gone then
					return car
				end
			end
		end
		if missionState.pickupCar and not missionState.pickupCar.leaving and not missionState.pickupCar.gone then
			return missionState.pickupCar
		end
		return nil
	end

	-- Reconcile client-side transit / completion flags against authoritative MissionCover, MissionMarkers & MissionWith
	-- so we NEVER remain stuck on "In transit" after arriving in a job OR after returning to town!
	local function reconcileMissionTransitState(now)
		local coverOn = (LocalPlayer:GetAttribute("MissionCover") == true)
		local hasRun = (LocalPlayer:GetAttribute("MissionWith") ~= nil)
		local mmOn, mmHasOwn = false, false
		if farm.MissionMarkers and type(farm.MissionMarkers.State) == "function" then
			local ok, st = pcall(farm.MissionMarkers.State)
			if ok and type(st) == "table" and st.on == true and not st.quiet then
				mmOn = true
				if type(st.targets) == "table" then
					for _, t in ipairs(st.targets) do
						if type(t) == "table" and t.own == true then
							mmHasOwn = true
							break
						end
					end
				end
			end
		end

		if missionState.traveling and not coverOn then
			local elapsed = now - (missionState.travelingSince or 0)
			if mmHasOwn or (not missionState.returning and mmOn and elapsed >= 1.2) or elapsed >= 2.2 then
				missionState.traveling = false
				missionState.travelingSince = 0
				if missionState.returning and not mmOn and not hasRun then
					missionState.returning = false
					missionState.active = false
					missionState.completePending = false
					missionState.completeSince = 0
					missionState.rawPins = {}
				end
			end
		end

		if missionState.completePending and not coverOn then
			local cElapsed = now - (missionState.completeSince or 0)
			if (not mmOn and not hasRun and cElapsed >= 2.5) or cElapsed >= 18.0 then
				missionState.completePending = false
				missionState.completeSince = 0
				missionState.traveling = false
				missionState.returning = false
				if not mmOn and not hasRun then
					missionState.active = false
					missionState.rawPins = {}
				end
			end
		end

		if missionState.active and not coverOn and not mmOn and not hasRun and getActivePickupCar() == nil then
			if (now - (missionState.arriveAt or 0)) >= 4.0 then
				missionState.active = false
				missionState.rawPins = {}
				missionState.route = nil
				table.clear(missionState.friendlyModels)
			end
		end
	end

	local function isInActiveMission()
		reconcileMissionTransitState(os.clock())
		if LocalPlayer:GetAttribute("MissionCover") == true or missionState.traveling or missionState.completePending then
			return true
		end
		if farm.MissionMarkers and type(farm.MissionMarkers.State) == "function" then
			local ok, st = pcall(farm.MissionMarkers.State)
			if ok and type(st) == "table" and st.on == true and not st.quiet then
				return true
			end
		end
		if missionState.active and LocalPlayer:GetAttribute("MissionWith") ~= nil then
			return true
		end
		return false
	end

	-- Resolve the active MissionKit folder inside Workspace.Locations.<Place> (verified 8/8 Places v1301)
	local function resolveActiveMissionKit()
		local job = nil
		if farm.MissionsMod then
			local jId = missionState.jobId
			if (type(jId) ~= "string" or jId == "") and farm.MissionMarkers and type(farm.MissionMarkers.State) == "function" then
				local okS, st = pcall(farm.MissionMarkers.State)
				if okS and type(st) == "table" and type(st.job) == "string" then
					jId = st.job
				end
			end
			if type(jId) == "string" and jId ~= "" and type(farm.MissionsMod.Find) == "function" then
				local okF, found = pcall(farm.MissionsMod.Find, jId)
				if okF and type(found) == "table" then job = found end
			end
			if not job then
				local world = Workspace:FindFirstChild("World")
				local missions = world and world:FindFirstChild("Missions")
				local suffix = "_" .. tostring(myMissionRunId())
				if missions and type(farm.MissionsMod.Find) == "function" then
					for _, ch in ipairs(missions:GetChildren()) do
						if ch.Name:sub(-#suffix) == suffix then
							local okF, found = pcall(farm.MissionsMod.Find, ch.Name:sub(1, #ch.Name - #suffix))
							if okF and type(found) == "table" then
								job = found
								break
							end
						end
					end
				end
			end
			if job and type(farm.MissionsMod.PlaceOf) == "function" then
				local okP, place = pcall(farm.MissionsMod.PlaceOf, job)
				if okP and type(place) == "table" and type(place.Path) == "table" then
					local cur = Workspace
					for _, seg in ipairs(place.Path) do
						cur = cur and cur:FindFirstChild(seg)
					end
					if cur then
						return cur:FindFirstChild(place.Kit or "MissionKit"), cur, job
					end
				end
			end
		end
		return nil, nil, job
	end

	local function findMissionBossRoomPos(kit)
		if not kit then return nil end
		local bossSpots = kit:FindFirstChild("BossSpots")
		if bossSpots then
			for _, d in ipairs(bossSpots:GetDescendants()) do
				if d:IsA("BasePart") then
					return d.Position
				end
			end
		end
		-- Fallback: highest Zone box inside MissionKit.Areas (boss arena is always the final zone)
		local areas = kit:FindFirstChild("Areas")
		if areas then
			local bestZone, bestPos = -1, nil
			for _, d in ipairs(areas:GetDescendants()) do
				if d:IsA("BasePart") then
					local z = tonumber(d:GetAttribute("Zone")) or 0
					if z > bestZone then
						bestZone = z
						bestPos = d.Position
					end
				end
			end
			if bestPos then return bestPos end
		end
		return nil
	end

	local function findMissionPromptNear(targetModel, targetPos, maxRadius)
		local runId = myMissionRunId()
		local contractRun = LocalPlayer:GetAttribute("ContractRun")
		local now = os.clock()
		local bestPrompt, bestDist = nil, maxRadius or 18
		-- only prompts that belong to this job count: loose pickups on the map (bags and the like) are never touched
		local kitX, placeX = resolveActiveMissionKit()
		local worldX = Workspace:FindFirstChild("World")
		local missionsX = worldX and worldX:FindFirstChild("Missions")

		local function considerPrompt(pr)
			if not pr or not pr:IsA("ProximityPrompt") or not pr.Enabled then return end
			if pr:GetAttribute("ShopPrompt") or pr:GetAttribute("ShrinePrompt") or pr:GetAttribute("BountyPrompt") then return end
			local exp = promptBlacklist[pr]
			if exp and now < exp then return end
			local doorExp = missionState.doorUseCooldown[pr]
			if doorExp and now < doorExp then return end
			local forAttr = pr:GetAttribute("For")
			if forAttr ~= nil and forAttr ~= runId and not (pr.Name == "Door" and contractRun == forAttr) then
				return
			end
			local belongsToJob = (pr:GetAttribute("MissionPrompt") == true) or (pr.Name == "Door")
				or (forAttr ~= nil and forAttr == runId)
				or (targetModel ~= nil and pr:IsDescendantOf(targetModel))
				or (missionsX ~= nil and pr:IsDescendantOf(missionsX))
				or (kitX ~= nil and pr:IsDescendantOf(kitX))
				or (placeX ~= nil and pr:IsDescendantOf(placeX))
			if not belongsToJob then return end
			local p = Movement.getModelPos(pr.Parent)
			if not p then return end
			local d = (p - targetPos).Magnitude
			local isMissionTagged = (pr:GetAttribute("MissionPrompt") == true) or (pr.Name == "Door")
			local effD = isMissionTagged and (d * 0.45) or d
			if d <= (maxRadius or 18) and effD < bestDist then
				bestDist = effD
				bestPrompt = pr
			end
		end

		if targetModel and targetModel.Parent then
			for _, d in ipairs(targetModel:GetDescendants()) do considerPrompt(d) end
			if bestPrompt then return bestPrompt end
		end

		local kit, placeFolder = resolveActiveMissionKit()
		local world = Workspace:FindFirstChild("World")
		for _, folder in ipairs(present(
			world and world:FindFirstChild("Missions"), -- items, bodies and people of this very job
			kit and kit:FindFirstChild("Doors"),
			kit,
			placeFolder,
			world and world:FindFirstChild("Entities"),
			world and world:FindFirstChild("Interactables"),
			Workspace:FindFirstChild("Locations"),
			Workspace:FindFirstChild("Map")
		)) do
			do
				for _, d in ipairs(folder:GetDescendants()) do
					if d:IsA("ProximityPrompt") then
						considerPrompt(d)
					end
				end
				if bestPrompt then return bestPrompt end
			end
		end
		return bestPrompt
	end

	-- Find an enabled forward Mission Door / Freight Elevator prompt in the active MissionKit or Locations
	local function findForwardMissionDoor(kit, placeFolder, myPos, preferNearPos)
		local runId = myMissionRunId()
		local contractRun = LocalPlayer:GetAttribute("ContractRun")
		local now = os.clock()
		local bestPr, bestPos, bestScore = nil, nil, math.huge

		local function scanContainer(container)
			if not container then return end
			for _, d in ipairs(container:GetDescendants()) do
				if d:IsA("ProximityPrompt") and d.Enabled then
					local isDoor = (d.Name == "Door")
						or (d:GetAttribute("MissionPrompt") == true and (
							tostring(d.ActionText or ""):lower():find("enter", 1, true)
							or tostring(d.ActionText or ""):lower():find("open", 1, true)
							or tostring(d.ActionText or ""):lower():find("ride", 1, true)
							or tostring(d.ActionText or ""):lower():find("lift", 1, true)
							or tostring(d.ActionText or ""):lower():find("elevator", 1, true)
							or tostring(d.ObjectText or ""):lower():find("door", 1, true)
							or tostring(d.ObjectText or ""):lower():find("elevator", 1, true)
							or tostring(d.ObjectText or ""):lower():find("lift", 1, true)
						))
					if isDoor then
						local parentPart = d.Parent
						local isBack = (parentPart and (parentPart:GetAttribute("Back") == true or parentPart:GetAttribute("OneWay") == true))
							or (d:GetAttribute("Back") == true) or (d:GetAttribute("OneWay") == true)
						local exp = promptBlacklist[d]
						local doorExp = missionState.doorUseCooldown[d]
						local forAttr = d:GetAttribute("For")
						local forOk = (forAttr == nil or forAttr == runId or (d.Name == "Door" and contractRun == forAttr))
						if not isBack and forOk and (not exp or now >= exp) and (not doorExp or now >= doorExp) then
							local p = Movement.getModelPos(parentPart)
							if p then
								local ref = preferNearPos or myPos
								local score = (p - ref).Magnitude
								if score < bestScore then
									bestScore = score
									bestPr = d
									bestPos = p
								end
							end
						end
					end
				end
			end
		end

		scanContainer(kit and kit:FindFirstChild("Doors"))
		if not bestPr then scanContainer(placeFolder) end
		if not bestPr then
			local world = Workspace:FindFirstChild("World")
			scanContainer(world and world:FindFirstChild("Missions"))
		end
		return bestPr, bestPos
	end

	farm.MISSION_KIND_PRIORITY = MISSION_KIND_PRIORITY
	farm.getActivePickupCar = getActivePickupCar
	farm.reconcileMissionTransitState = reconcileMissionTransitState
	farm.isInActiveMission = isInActiveMission
	farm.resolveActiveMissionKit = resolveActiveMissionKit
	farm.findMissionBossRoomPos = findMissionBossRoomPos
	farm.findMissionPromptNear = findMissionPromptNear
	farm.findForwardMissionDoor = findForwardMissionDoor
end
