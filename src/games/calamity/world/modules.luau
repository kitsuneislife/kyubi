-- The Guards and Movement records, and the game modules the world code reads.
return function(ctx)
	local scene = {}
	ctx.scene = scene
	local ReplicatedStorage = game:GetService("ReplicatedStorage")

	-- ============================================================================
	-- FLUFFY (CALAMITY) — 08 STAFF PROTECTION, MOVEMENT/TWEEN, QUEST ARROW & ESP
	-- All visual layers live strictly inside gethui()/CoreGui (zero Workspace/PlayerGui edits).
	-- ============================================================================
	local Guards = {
		hopping = false,
	}
	ctx.Guards = Guards

	local Movement = {
		tweenActive      = false,
		farmDriving      = false,
		permaEvading     = false,
		tweenLabel       = "",
		tweenStatus      = "Idle",
		bossSummary      = "Scanning bosses...",
		bossDetailLines  = "Checking boss timers...",
		destinationNames = { "[Quest] Current Objective" },
		destinationMap   = {},
	}
	ctx.Movement = Movement

	ctx.QuestState = {
		summary = "No active objective",
		count   = 0,
	}

	local Lighting    = game:GetService("Lighting")
	local GameAdapter = ctx.GameAdapter
	local ParryEngine = ctx.ParryEngine
	local Minigames   = ctx.Minigames

	scene.MissionMarkersMod = nil
	scene.MissionPickupMod = nil
	scene.StoryMod = nil
	scene.WallSweepMod = nil
	scene.FoodMod = nil
	scene.WeaponShopMod = nil
	scene.JournalMod = nil
	scene.BossWhereMod = nil
	pcall(function()
		local vis = ReplicatedStorage:FindFirstChild("Utilities")
			and ReplicatedStorage.Utilities:FindFirstChild("Visuals")
		if vis then
			if vis:FindFirstChild("MissionMarkers") then
				scene.MissionMarkersMod = require(vis.MissionMarkers)
			end
			if vis:FindFirstChild("MissionPickup") then
				scene.MissionPickupMod = require(vis.MissionPickup)
			end
		end
	end)
	pcall(function()
		local com = ReplicatedStorage:FindFirstChild("Utilities")
			and ReplicatedStorage.Utilities:FindFirstChild("Common")
		if com and com:FindFirstChild("WallSweep") then
			scene.WallSweepMod = require(com.WallSweep)
		end
	end)
	pcall(function()
		local titan = ReplicatedStorage:FindFirstChild("Titan")
		if titan then
			if titan:FindFirstChild("Story") then scene.StoryMod = require(titan.Story) end
			if titan:FindFirstChild("Food") then scene.FoodMod = require(titan.Food) end
			if titan:FindFirstChild("WeaponShop") then scene.WeaponShopMod = require(titan.WeaponShop) end
			if titan:FindFirstChild("Journal") then scene.JournalMod = require(titan.Journal) end
			if titan:FindFirstChild("BossWhere") then scene.BossWhereMod = require(titan.BossWhere) end
		end
	end)

	scene.Guards = Guards
	scene.Movement = Movement
end
