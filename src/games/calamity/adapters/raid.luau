-- Raids as the game shows them: entrances, the start request, the arena, the waves and the vote to go on.
return function(ctx)
	local CollectionService = game:GetService("CollectionService")
	local Players = game:GetService("Players")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local Workspace = game:GetService("Workspace")
	local RaidList = require("../decide/raid-list")
	local farm = ctx.farm
	local LocalPlayer = ctx.LocalPlayer
	local START_AFTER = 0.35 -- seconds from choosing the grade to starting (3.4)
	local FOREIGN, UNTAGGED = 80, 350 -- studs added to foes that may not be ours (3.4)
	local ON_US = 14 -- studs (design): the game does not say who a foe is after
	local LOOT_RADIUS = 95
	-- The compounds load only when we are near (3.4)
	local ANCHORS = {
		pit = Vector3.new(1170, 140, -646),
		ton = Vector3.new(1170, 140, -646),
		vault = Vector3.new(-1540, 30, 660),
	}
	local GRADES = {
		grade4 = "Grade 4", grade3 = "Grade 3", grade2 = "Grade 2",
		semi1 = "Semi-Grade 1", grade1 = "Grade 1", special = "Special Grade",
	}

	local Raid = {}
	ctx.Raid = Raid
	Raid.anchors = ANCHORS
	Raid.gradeLabels = GRADES

	local request = nil -- { at, started }
	local similarLogged = {}

	function Raid.id()
		local id = LocalPlayer:GetAttribute("InRaid")
		if type(id) == "string" and id ~= "" then return id end
		return id == true and "raid" or nil
	end

	-- RaidLive as numbers; empty outside a raid
	function Raid.live()
		local live = ReplicatedStorage:FindFirstChild("RaidLive")
		local function number(name)
			return live and tonumber(live:GetAttribute(name)) or nil
		end
		return {
			state = live and tostring(live:GetAttribute("State") or "") or "",
			wave = number("Wave") or 0,
			of = number("Of"),
			left = number("Left"),
			votes = number("Votes") or 0,
			votesNeed = math.max(1, number("VotesNeed") or 1),
		}
	end

	function Raid.down()
		return LocalPlayer:GetAttribute("RaidDown") == true
	end

	-- A player of our own raid who is down and may need a hand
	function Raid.mateDown()
		local id = LocalPlayer:GetAttribute("InRaid")
		for _, player in ipairs(id and Players:GetPlayers() or {}) do
			if player ~= LocalPlayer and player:GetAttribute("InRaid") == id
				and player:GetAttribute("RaidDown") == true then
				return true
			end
		end
		return false
	end

	-- The nearest loaded entrance of a raid and its distance, then the ids of all entrances here.
	-- `loose` also takes a similar id, see RaidList.entrance.
	function Raid.zone(id, from, loose)
		local near, names = {}, {}
		for _, zone in ipairs(CollectionService:GetTagged("RaidZone")) do
			local at = zone:IsDescendantOf(Workspace) and ctx.Movement.getModelPos(zone)
			if at then
				local name = tostring(zone:GetAttribute("Raid") or zone:GetAttribute("RaidId") or zone.Name)
				local distance = (at - from).Magnitude
				if not near[name] then table.insert(names, name) end
				if not near[name] or distance < near[name].distance then
					near[name] = { at = at, distance = distance }
				end
			end
		end
		table.sort(names)
		local name = RaidList.entrance(id, names, loose)
		if not name then return nil, math.huge, names end
		if string.lower(name) ~= id and not similarLogged[name] then
			similarLogged[name] = true
			ctx.logEvent("Raid entrance", ("No entrance is called %s. Using %s"):format(id, name))
		end
		return near[name].at, near[name].distance, names
	end

	-- What to ask the server for: the label and its place in the game's list. Nil when it is not offered.
	function Raid.grade(choice)
		local mod = farm.RaidsMod
		local offered = mod and type(mod.Grades) == "table" and mod.Grades or nil
		if choice ~= "auto" then
			local label = GRADES[choice]
			local index = offered and label and table.find(offered, label)
			return index and label or nil, index or nil
		end
		local index = 1
		if mod and type(mod.Power) == "function" and type(mod.Recommend) == "function" then
			local okPower, power = pcall(mod.Power, LocalPlayer)
			local okIndex, value = pcall(mod.Recommend, okPower and power or 0)
			if okPower and okIndex and type(value) == "number" then index = value end
		end
		return offered and tostring(offered[index] or offered[1]) or GRADES.grade4, index
	end

	local function send(...)
		local remote = farm.getRemote("Raids", "RemoteEvent")
		if remote then pcall(remote.FireServer, remote, ...) end
	end

	-- One start request: the grade, then the start. Call stepStart until we are in.
	function Raid.beginStart(index, now)
		request = { at = now, started = false }
		send("Grade", index)
	end

	function Raid.stepStart(now)
		if request and not request.started and now - request.at >= START_AFTER then
			request.started = true
			if not Raid.id() then
				farm.lastRaidStartAt = os.clock() -- the teleport that follows is ours (lifecycle)
				send("Start")
			end
		end
	end

	function Raid.endStart()
		request = nil
	end

	function Raid.vote()
		send("Skip")
	end

	local arenaCache = { at = -math.huge }

	-- { center, floorY, scanX, scanZ, moveX, moveZ }, or nil outside an arena
	function Raid.arena(now)
		local arena = Workspace:FindFirstChild("RaidArena")
		if not arena then return nil end
		if arenaCache.arena == arena and now - arenaCache.at < 0.75 then return arenaCache end

		local frame, size = nil, nil
		local floor = arena:FindFirstChild("Floor")
		if floor and floor:IsA("Model") then
			local ok, cf, extents = pcall(floor.GetBoundingBox, floor)
			if ok and extents.Magnitude > 1 then frame, size = cf, extents end
		elseif floor and floor:IsA("BasePart") then
			frame, size = floor.CFrame, floor.Size
		end
		local marks = arena:FindFirstChild("Markers")
		local middle = marks and marks:FindFirstChild("Middle")
		local center = (middle and middle:IsA("BasePart") and middle.Position)
			or (frame and frame.Position + Vector3.new(0, size.Y / 2 + 3, 0))
			or arena:GetPivot().Position
		local floorX, floorZ = size and size.X / 2, size and size.Z / 2
		local halfX = tonumber(arena:GetAttribute("HalfX")) or floorX or 115
		local halfZ = tonumber(arena:GetAttribute("HalfZ")) or floorZ or 115
		arenaCache = {
			arena = arena,
			at = now,
			center = center,
			floorY = frame and frame.Position.Y + size.Y / 2 or center.Y - 3,
			halfX = halfX,
			halfZ = halfZ,
			scanX = math.max(halfX + 60, (floorX or halfX) + 35),
			scanZ = math.max(halfZ + 75, (floorZ or halfZ) + 45),
			moveX = math.max(halfX + 18, (floorX or halfX) - 2),
			moveZ = math.max(halfZ + 18, (floorZ or halfZ) - 2),
		}
		return arenaCache
	end

	-- Which part of the arena a point is in: "inner", "scan", or nothing
	function Raid.inside(arena, position)
		if not arena then return "scan" end
		local x, z = math.abs(position.X - arena.center.X), math.abs(position.Z - arena.center.Z)
		if x > arena.scanX or z > arena.scanZ
			or position.Y < arena.floorY - 18 or position.Y > arena.floorY + 60 then
			return nil
		end
		return x <= arena.halfX and z <= arena.halfZ and "inner" or "scan"
	end

	-- The foes of this wave, with what decides who comes first. `guard` is the point to defend.
	function Raid.foes(character, from, guard, now)
		local arena, id = Raid.arena(now), Raid.id()
		local list = {}
		for _, foe in ipairs(ctx.Mission.foes(character, from, math.huge, nil, now)) do
			local part = Raid.inside(arena, foe.at)
			local mark = foe.model:GetAttribute("RaidFoe")
			local extra = 0
			if mark == nil then
				extra = UNTAGGED
				part = part == "inner" and part or nil
			elseif type(mark) == "string" and mark ~= id then
				extra = FOREIGN
			end
			if part then
				foe.pointDistance = guard and (foe.at - guard).Magnitude or foe.distance
				foe.onUs = foe.distance <= ON_US or (guard ~= nil and foe.pointDistance <= ON_US)
				foe.distance = foe.distance + extra
				table.insert(list, foe)
			end
		end
		return list
	end

	-- The nearest thing to pick up in the arena, as { prompt, at, name }
	function Raid.loot(from, now)
		local prompt, at, name = farm.findNearestClaimableLoot(from, LOOT_RADIUS)
		if prompt and at and Raid.inside(Raid.arena(now), at) then
			return { prompt = prompt, at = at, name = name }
		end
		return nil
	end
end
