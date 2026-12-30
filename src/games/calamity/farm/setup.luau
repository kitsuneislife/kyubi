-- The Automation and InstaKill records, and the game modules farming reads.
return function(ctx)
	local farm = {}
	ctx.farm = farm
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local LocalPlayer = ctx.LocalPlayer

	-- ============================================================================
	-- FLUFFY (CALAMITY) — 09 UNIFIED PROGRESSION & AUTOMATION ENGINE
	-- Defense-first state machine: yields 100% priority to Auto Parry & Auto QTE,
	-- reuses zero-BodyMover speed-capped flight (<= 92 st/s), and enforces all
	-- verified server preconditions (Shrine Kneeling, RaidZone, SafeZone, Networker).
	-- ============================================================================
	local Automation = {
		status          = "Idle",
		activeTask      = "None",
		queueNote       = "Queue idle",
		jobSummary      = "No active job",
		raidSummary     = "Outside raid",
		unlockingShrine = false,
		stats = {
			kills       = 0,
			loots       = 0,
			missions    = 0,
			raidWaves   = 0,
			statsSpent  = 0,
		},
	}
	ctx.Automation = Automation

	local InstaKill = {
		status      = "Off",
		ownedNearby = 0,
		totalNearby = 0,
		kills       = 0,
		attempts    = 0,
	}
	ctx.InstaKill = InstaKill

	local GameAdapter = ctx.GameAdapter
	local ParryEngine = ctx.ParryEngine
	local Minigames   = ctx.Minigames
	local Movement    = ctx.Movement
	local rng         = Random.new()
	local okVim, VIM  = pcall(function() return game:GetService("VirtualInputManager") end)
	if not okVim then VIM = nil end

	local function tapKeyCodeSafe(kc)
		if not VIM or not kc then return false end
		local ok = pcall(function()
			VIM:SendKeyEvent(true, kc, false, game)
			task.delay(0.05, function()
				pcall(function() VIM:SendKeyEvent(false, kc, false, game) end)
			end)
		end)
		return ok
	end

	farm.ShrineMod        = nil
	farm.RaidsMod         = nil
	farm.MissionsMod      = nil
	farm.MissionMarkers   = nil
	farm.MissionPickupMod = nil

	pcall(function()
		local titan = ReplicatedStorage:FindFirstChild("Titan")
		if titan then
			if titan:FindFirstChild("Shrine") then farm.ShrineMod = require(titan.Shrine) end
			if titan:FindFirstChild("Raids") then farm.RaidsMod = require(titan.Raids) end
			if titan:FindFirstChild("Missions") then farm.MissionsMod = require(titan.Missions) end
		end
	end)
	pcall(function()
		local vis = ReplicatedStorage:FindFirstChild("Utilities")
			and ReplicatedStorage.Utilities:FindFirstChild("Visuals")
		if vis then
			if vis:FindFirstChild("MissionMarkers") then farm.MissionMarkers = require(vis.MissionMarkers) end
			if vis:FindFirstChild("MissionPickup") then farm.MissionPickupMod = require(vis.MissionPickup) end
		end
	end)

	-- List without the missing entries; ipairs would stop at the first one
	local function present(...)
		local list = {}
		for i = 1, select("#", ...) do
			local value = select(i, ...)
			if value then list[#list + 1] = value end
		end
		return list
	end

	local function getRemotes()
		return GameAdapter.Remotes
			or (ReplicatedStorage:FindFirstChild("Titan") and ReplicatedStorage.Titan:FindFirstChild("Remotes"))
	end

	local function getRemote(name, className)
		local remFolder = getRemotes()
		local r = remFolder and remFolder:FindFirstChild(name)
		if r and (not className or r:IsA(className)) then
			return r
		end
		return nil
	end

	local function myMissionRunId()
		local mw = LocalPlayer:GetAttribute("MissionWith")
		return (type(mw) == "number") and mw or LocalPlayer.UserId
	end

	farm.Automation = Automation
	farm.InstaKill = InstaKill
	farm.rng = rng
	farm.VIM = VIM
	farm.tapKeyCodeSafe = tapKeyCodeSafe
	farm.present = present
	farm.getRemote = getRemote
	farm.myMissionRunId = myMissionRunId
end
