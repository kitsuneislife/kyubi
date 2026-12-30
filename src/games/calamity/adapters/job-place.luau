-- The place of our phone job: its kit of doors, spots and zones, the prompts that belong to the job, and its veils.
return function(ctx)
	local Workspace = game:GetService("Workspace")
	local farm = ctx.farm
	local LocalPlayer = ctx.LocalPlayer
	local KIT_FOR = 1 -- seconds a found kit is trusted
	local LOOK_EVERY = 0.25 -- seconds between two scans for the same prompt
	local DOOR_AGAIN = 18 -- seconds before the same door may be used again (3.4)
	local TAGGED = 0.45 -- a prompt marked for jobs counts as this much closer (3.4)
	local DOOR_ACTIONS = { "enter", "open", "ride", "lift", "elevator" }
	local DOOR_OBJECTS = { "door", "elevator", "lift" }

	local JobPlace = {}
	ctx.JobPlace = JobPlace

	local cached = { at = -math.huge }
	local usedUntil = setmetatable({}, { __mode = "k" }) -- door prompt to the time it may be used again
	local looks = {} -- last result per question

	local function child(parent, name)
		return parent and parent:FindFirstChild(name) or nil
	end

	local function missionsFolder()
		return child(Workspace:FindFirstChild("World"), "Missions")
	end

	local function findJob(jobId)
		local mod = farm.MissionsMod
		if not mod or type(mod.Find) ~= "function" then return nil end
		if type(jobId) == "string" and jobId ~= "" then
			local ok, job = pcall(mod.Find, jobId)
			if ok and type(job) == "table" then return job end
		end
		-- the folder of a job is named <job>_<run>
		local suffix = "_" .. tostring(farm.myMissionRunId())
		local folder = missionsFolder()
		for _, entry in ipairs(folder and folder:GetChildren() or {}) do
			if string.sub(entry.Name, -#suffix) == suffix then
				local ok, job = pcall(mod.Find, string.sub(entry.Name, 1, #entry.Name - #suffix))
				if ok and type(job) == "table" then return job end
			end
		end
		return nil
	end

	-- { kit?, place?, job? }
	function JobPlace.get(jobId, now)
		local broken = cached.kit and not cached.kit.Parent
		if cached.jobId == jobId and now - cached.at < KIT_FOR and not broken then return cached end
		local job = findJob(jobId)
		local found = { at = now, jobId = jobId, job = job }
		if job and type(farm.MissionsMod.PlaceOf) == "function" then
			local ok, place = pcall(farm.MissionsMod.PlaceOf, job)
			if ok and type(place) == "table" and type(place.Path) == "table" then
				local at = Workspace
				for _, segment in ipairs(place.Path) do
					at = child(at, segment)
				end
				found.place = at
				found.kit = child(at, place.Kit or "MissionKit")
			end
		end
		cached = found
		return found
	end

	function JobPlace.name(jobId, now)
		local job = JobPlace.get(jobId, now).job
		return job and tostring(job.Name or job.Title or jobId) or nil
	end

	function JobPlace.bossRoom(info)
		local spots = child(info.kit, "BossSpots")
		for _, part in ipairs(spots and spots:GetDescendants() or {}) do
			if part:IsA("BasePart") then return part.Position end
		end
		-- the boss is always in the last zone
		local areas, best, position = child(info.kit, "Areas"), -1, nil
		for _, part in ipairs(areas and areas:GetDescendants() or {}) do
			local zone = part:IsA("BasePart") and (tonumber(part:GetAttribute("Zone")) or 0) or -1
			if zone > best then
				best, position = zone, part.Position
			end
		end
		return position
	end

	-- Where the way to the next zone starts: a point, a door by its name, or the end of the drawn path
	function JobPlace.routePoint(info, route)
		if typeof(route.via) == "Vector3" then return route.via end
		local door = type(route.via) == "string" and child(child(info.kit, "Doors"), route.via)
		local at = door and ctx.Movement.getModelPos(door)
		if at then return at end
		local points = type(route.points) == "table" and route.points or {}
		return typeof(points[#points]) == "Vector3" and points[#points] or nil
	end

	-- Is this point inside the job's own zones?
	function JobPlace.contains(info, position)
		local areas = child(info.kit, "Areas")
		for _, part in ipairs(areas and areas:GetDescendants() or {}) do
			if part:IsA("BasePart") then
				local point, half = part.CFrame:PointToObjectSpace(position), part.Size / 2
				if math.abs(point.X) <= half.X and math.abs(point.Y) <= half.Y + 8 and math.abs(point.Z) <= half.Z then
					return true
				end
			end
		end
		return false
	end

	-- The next spot to search, nearest first, boss spots last. `seen` is the caller's: part to true.
	function JobPlace.nextSpot(info, stage, from, seen)
		local stages = info.job and info.job.Stages
		local zones = type(stages) == "table" and type(stages[stage]) == "table" and stages[stage].Zones or nil
		local wanted = nil
		if type(zones) == "table" and #zones > 0 then
			wanted = {}
			for _, zone in ipairs(zones) do wanted[zone] = true end
		end
		local best, bestScore, total = nil, math.huge, 0
		for _, name in ipairs({ "Spots", "BossSpots" }) do
			local folder = child(info.kit, name)
			for _, part in ipairs(folder and folder:GetDescendants() or {}) do
				local zone = part:IsA("BasePart") and part:GetAttribute("Zone")
				if part:IsA("BasePart") and (not wanted or zone == nil or wanted[zone] or wanted[tonumber(zone)]) then
					total = total + 1
					local score = (part.Position - from).Magnitude + (name == "BossSpots" and 1e5 or 0)
					if not seen[part] and score < bestScore then
						best, bestScore = part, score
					end
				end
			end
		end
		return best, total
	end

	-- The walls that split the zones of our job, for the route planner
	function JobPlace.veils()
		local list = {}
		local id = LocalPlayer:GetAttribute("MissionCallId")
		if id == nil or tostring(id) == "" then return list end
		local folder = missionsFolder()
		for _, entry in ipairs(folder and folder:GetChildren() or {}) do
			local veils = string.find(entry.Name, tostring(id), 1, true) and entry:FindFirstChild("Veils")
			for _, part in ipairs(veils and veils:GetDescendants() or {}) do
				if part:IsA("BasePart") and part.CanCollide then
					local frame = part.CFrame
					table.insert(list, { center = frame.Position, right = frame.RightVector, up = frame.UpVector,
						look = frame.LookVector, half = part.Size / 2 })
				end
			end
		end
		return list
	end

	local function hasWord(text, words)
		local low = string.lower(tostring(text or ""))
		for _, word in ipairs(words) do
			if string.find(low, word, 1, true) then return true end
		end
		return false
	end

	local function mayUse(prompt, now)
		if not prompt.Enabled or now < (usedUntil[prompt] or 0) or not ctx.Prompts.usable(prompt, now) then
			return false
		end
		local mark = prompt:GetAttribute("For")
		return mark == nil or mark == farm.myMissionRunId()
			or (prompt.Name == "Door" and LocalPlayer:GetAttribute("ContractRun") == mark)
	end

	local function isForwardDoor(prompt)
		local part = prompt.Parent
		for _, mark in ipairs({ "Back", "OneWay" }) do
			if prompt:GetAttribute(mark) == true or (part and part:GetAttribute(mark) == true) then return false end
		end
		return prompt.Name == "Door" or (prompt:GetAttribute("MissionPrompt") == true
			and (hasWord(prompt.ActionText, DOOR_ACTIONS) or hasWord(prompt.ObjectText, DOOR_OBJECTS)))
	end

	-- The nearest forward door to `near`, as { id, at, label, wait, prompt }, or nil
	function JobPlace.door(info, near, tried, now)
		for _, folder in ipairs(ctx.farm.present(child(info.kit, "Doors"), info.place, missionsFolder())) do
			local best, bestDistance = nil, math.huge
			for _, prompt in ipairs(folder:GetDescendants()) do
				if prompt:IsA("ProximityPrompt") and mayUse(prompt, now) and isForwardDoor(prompt) then
					local at = ctx.Movement.getModelPos(prompt.Parent)
					local id = prompt:GetFullName()
					local distance = at and (at - near).Magnitude or math.huge
					if distance < bestDistance and not (tried and tried[id]) then
						local lift = hasWord(prompt.ActionText, { "ride", "lift", "elevator" })
							or hasWord(prompt.ObjectText, { "lift", "elevator" })
						best = { id = id, at = at, label = lift and "the lift" or "the door",
							wait = lift and 18 or nil, prompt = prompt }
						bestDistance = distance
					end
				end
			end
			if best then return best end
		end
		return nil
	end

	function JobPlace.usedDoor(prompt, now)
		usedUntil[prompt] = now + DOOR_AGAIN
	end

	local function search(info, model, at, radius, now)
		local folder = missionsFolder()
		local run = farm.myMissionRunId()
		local best, bestDistance = nil, radius
		local function consider(prompt)
			if not prompt:IsA("ProximityPrompt") or not mayUse(prompt, now) then return end
			local tagged = prompt:GetAttribute("MissionPrompt") == true or prompt.Name == "Door"
			-- loose pickups on the map are never touched
			local ours = tagged or prompt:GetAttribute("For") == run
				or (model and prompt:IsDescendantOf(model))
				or (folder and prompt:IsDescendantOf(folder))
				or (info.place and prompt:IsDescendantOf(info.place))
			local position = ours and ctx.Movement.getModelPos(prompt.Parent)
			local distance = position and (position - at).Magnitude or math.huge
			if distance <= radius and distance * (tagged and TAGGED or 1) < bestDistance then
				best, bestDistance = prompt, distance * (tagged and TAGGED or 1)
			end
		end
		local world = Workspace:FindFirstChild("World")
		for _, container in ipairs(farm.present(model, folder, child(info.kit, "Doors"), info.place,
			child(world, "Entities"), child(world, "Interactables"), Workspace:FindFirstChild("Locations"),
			Workspace:FindFirstChild("Map"))) do
			for _, prompt in ipairs(container:GetDescendants()) do consider(prompt) end
			if best then return best end
		end
		return nil
	end

	function JobPlace.promptAt(prompt)
		return ctx.Movement.getModelPos(prompt.Parent)
	end

	-- A prompt of this job near a point; the target's own first
	function JobPlace.promptNear(info, model, at, radius, now)
		local key = tostring(radius)
		local last = looks[key]
		if last and last.model == model and now - last.time < LOOK_EVERY and (last.at - at).Magnitude < 2
			and (last.prompt == nil or mayUse(last.prompt, now)) then
			return last.prompt
		end
		local prompt = search(info, model, at, radius, now)
		looks[key] = { model = model, at = at, time = now, prompt = prompt }
		return prompt
	end
end
