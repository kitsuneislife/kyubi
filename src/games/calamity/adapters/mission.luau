-- Our phone job as the game shows it: its events, signs, targets, foes and the ally to walk out. What to do about
-- them is decided elsewhere. The remotes and marks were read from 3.4 (v1301).
return function(ctx)
	local Workspace = game:GetService("Workspace")
	local JobStream = require("../decide/job-stream")
	local Targets = require("../decide/targets")
	local farm = ctx.farm
	local LocalPlayer = ctx.LocalPlayer
	local BOSS_PIN_RANGE = 1500 -- studs
	local SENSE_EVERY, CARRY_EVERY = 2.2, 0.8 -- seconds between two taps
	local PIN_SPOT = 4 -- studs: a pin without a model is known by the spot it is in

	local Mission = {}
	ctx.Mission = Mission

	local stream = JobStream.new()
	Mission.stream = stream
	local lastName, sensedAt, carriedAt = nil, -math.huge, -math.huge
	local ids, nextId = setmetatable({}, { __mode = "k" }), 0

	local function idOf(model)
		if not ids[model] then
			nextId = nextId + 1
			ids[model] = "m" .. nextId
		end
		return ids[model]
	end

	local function covered()
		return LocalPlayer:GetAttribute("MissionCover") == true
	end

	local function listen(name, handler)
		local remote = farm.getRemote(name, "RemoteEvent")
		if remote then ctx.regConn(remote.OnClientEvent:Connect(handler)) end
	end
	listen("MissionEvent", function(event)
		JobStream.apply(stream, event, os.clock(), covered())
	end)
	listen("PickupEvent", function(event)
		JobStream.applyPickup(stream, event, LocalPlayer.UserId, os.clock())
	end)
	listen("Completion", function(event)
		if stream.active or stream.completeAt or stream.travel then
			JobStream.completed(stream)
			if type(event) == "table" then lastName = event.Title or event.Name or lastName end
		end
	end)

	local function markers()
		local mod = farm.MissionMarkers
		if mod and type(mod.State) == "function" then
			local ok, state = pcall(mod.State)
			if ok and type(state) == "table" then return state end
		end
		return {}
	end

	function Mission.car()
		local mod = farm.MissionPickupMod
		for _, car in pairs(mod and type(mod._cars) == "table" and mod._cars or {}) do
			if type(car) == "table" and car.mine == true and not car.leaving and not car.gone then
				local base = type(car.pin) == "table" and car.pin.base
				local park = type(car.plan) == "table" and car.plan.Park
				local at = typeof(base) == "Vector3" and base or (typeof(park) == "CFrame" and park.Position) or nil
				if at then return { at = at, boarding = car.boardAt ~= nil } end
			end
		end
		local car = stream.car
		local park = car and car.plan.Park
		return typeof(park) == "CFrame" and { at = park.Position, boarding = car.boardAt ~= nil } or nil
	end

	-- Corrects the record from what can be seen, then says where the job stands
	function Mission.read(now)
		local state = markers()
		local own = false
		for _, target in ipairs(type(state.targets) == "table" and state.targets or {}) do
			own = own or target.own == true
		end
		local car = Mission.car()
		local signs = {
			cover = covered(),
			hasRun = LocalPlayer:GetAttribute("MissionWith") ~= nil,
			markers = state.on == true and state.quiet ~= true,
			ownMarker = own,
			car = car ~= nil,
		}
		JobStream.reconcile(stream, signs, now)
		local jobId = stream.jobId or state.job
		return {
			inJob = JobStream.inJob(stream, signs),
			travel = stream.travel or (signs.cover and "out") or nil,
			complete = stream.completeAt ~= nil,
			car = car,
			talk = stream.talk,
			window = LocalPlayer:GetAttribute("InDialogue") == true,
			fading = now < stream.doorUntil,
			serial = stream.serial,
			outcome = stream.outcome,
			changes = stream.changes,
			jobId = jobId,
			name = ctx.JobPlace.name(jobId, now) or lastName,
			stage = tonumber(state.stage) or stream.stage,
			route = stream.route or (type(state.route) == "table" and state.route) or nil,
			run = farm.myMissionRunId(),
			targets = state.targets,
		}
	end

	-- For the parts of the farm that only ask if we have a job or a ride
	function farm.isInActiveMission()
		local job = Mission.read(os.clock())
		return job.inJob or job.travel ~= nil or job.complete
	end
	farm.getActivePickupCar = Mission.car

	function Mission.carrying(character)
		return character:GetAttribute("CarryBox") ~= nil or character:GetAttribute("MissionItem") ~= nil
			or character:GetAttribute("Carrying") ~= nil
	end

	local function pin(kind, name, model, at, from)
		local loaded = typeof(model) == "Instance" and model.Parent and model or nil
		local position = loaded and ctx.Movement.getModelPos(loaded) or at
		if typeof(position) ~= "Vector3" then return nil end
		local spot = string.format("%d,%d,%d", math.floor(position.X / PIN_SPOT), math.floor(position.Y / PIN_SPOT),
			math.floor(position.Z / PIN_SPOT))
		return {
			key = kind .. ":" .. (loaded and idOf(loaded) or spot),
			kind = kind,
			name = tostring(name or kind),
			at = position,
			distance = (position - from).Magnitude,
			model = loaded,
		}
	end

	-- Everything the job marks. A server pin only reaches the players of its job, so it is ours; its For is how
	-- long it lasts, not whose it is.
	function Mission.pins(job, from)
		local list = {}
		for _, raw in ipairs(stream.pins) do
			local entry = type(raw) == "table" and pin(string.lower(tostring(raw.Kind or "clue")), raw.Name or raw.Sub,
				raw.Model, raw.At, from)
			if entry then
				entry.since, entry.lasts, entry.sense = tonumber(raw.Since), tonumber(raw.For), raw.Sense == true
				table.insert(list, entry)
			end
		end
		for _, target in ipairs(type(job.targets) == "table" and job.targets or {}) do
			local entry = target.own == true
				and pin(string.lower(tostring(target.kind or "clue")), target.name or target.sub, nil, target.at, from)
			if entry then
				entry.tracked = target.tracked == true
				table.insert(list, entry)
			end
		end
		return list
	end

	-- A boss the game marks outside the job's own list, such as an invading curse user
	function Mission.bossPin(from)
		local extra = farm.MissionMarkers and farm.MissionMarkers.Extra
		for key, mark in pairs(type(extra) == "table" and extra or {}) do
			if key ~= "story_quest" and type(mark) == "table" and (key == "invasion" or mark.kind == "boss")
				and typeof(mark.anchor) == "Vector3" and mark.anchor.Magnitude >= 25
				and (mark.anchor - from).Magnitude <= BOSS_PIN_RANGE
			then
				return { at = mark.anchor, name = tostring(mark.name or "the boss") }
			end
		end
		return nil
	end

	-- Hostile NPCs around a point, never players. Same shape for jobs and raids.
	function Mission.foes(character, from, radius, info, now)
		local list = {}
		for _, model in ipairs(farm.getEntityCandidates(now)) do
			local ok, root, health, most, boss = farm.isHostilePvETarget(model, character, false, now)
			local distance = ok and root and (root.Position - from).Magnitude
			if distance and distance <= radius then
				table.insert(list, {
					key = idOf(model),
					model = model,
					at = root.Position,
					name = farm.getPrettyEnemyName(model),
					distance = distance,
					health = math.clamp((tonumber(health) or 1) / math.max(tonumber(most) or 1, 1), 0, 1),
					disguised = model:GetAttribute("Disguised") == true,
					run = model:GetAttribute("For"),
					inZone = info ~= nil and ctx.JobPlace.contains(info, root.Position),
					boss = boss == true,
					current = model == farm.engagedTarget and distance <= Targets.KEEP_WITHIN,
				})
			end
		end
		return list
	end

	-- The ally proven to be ours, with the prompt that lifts it when it is down
	function Mission.ally(run)
		local world = Workspace:FindFirstChild("World")
		local entities = world and world:FindFirstChild("Entities")
		for _, model in ipairs(entities and entities:GetChildren() or {}) do
			if model:IsA("Model") and (model:GetAttribute("MissionEscort") == run or model:GetAttribute("EscortOf") == run)
			then
				local at = ctx.Movement.getModelPos(model)
				local humanoid = model:FindFirstChildOfClass("Humanoid")
				local lift = nil
				for _, prompt in ipairs(model:GetDescendants()) do
					if prompt:IsA("ProximityPrompt") and prompt.Enabled
						and (prompt.Name == "EscortUp" or prompt:GetAttribute("MissionPrompt") == true) then
						lift = prompt
					end
				end
				if at then
					return { model = model, at = at, lift = lift,
						alive = model:GetAttribute("Died") ~= true and (humanoid == nil or humanoid.Health > 0) }
				end
			end
		end
		return nil
	end

	function Mission.reply(ask, choiceId)
		local remote = farm.getRemote("MissionAction", "RemoteEvent")
		if remote then pcall(remote.FireServer, remote, "talk", ask, choiceId) end
	end

	-- Text without a question: Q skips the typing, E turns the page
	function Mission.advanceTalk(skip)
		if LocalPlayer:GetAttribute("InDialogue") == true then
			farm.tapKeyCodeSafe(skip and Enum.KeyCode.Q or Enum.KeyCode.E)
		end
	end

	function Mission.endTalk()
		stream.talk = nil
	end

	function Mission.sense(now)
		if LocalPlayer:GetAttribute("CursedSensing") ~= true and now - sensedAt >= SENSE_EVERY then
			sensedAt = now
			ctx.GameAdapter.tapAction("CursedSense")
		end
	end

	function Mission.carry(now)
		if now - carriedAt >= CARRY_EVERY then
			carriedAt = now
			ctx.GameAdapter.tapAction("Carry")
		end
	end
end
