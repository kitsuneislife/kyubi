-- Version guard, place check, thread identity, limits and the staff list.
return function(ctx)
	local hub = ctx.hub
	local warn = hub.warn

	-- ============================================================================
	-- FLUFFY (CALAMITY) — 01 CORE STATE, VERSION GUARD, LIMITS & LIFECYCLE
	-- Verified live on GameId = 10771959469, PlaceId = 92364864530407 (PlaceVersion 1325)
	-- ============================================================================
	if not game:IsLoaded() then
		pcall(function() game.Loaded:Wait() end)
	end

	-- Unload previous instance cleanly on re-execute
	do
		local e = type(getgenv) == "function" and getgenv() or _G
		local seenPrev = {}
		for _, envTbl in ipairs({ e, _G, shared }) do
			if type(envTbl) == "table" then
				local prev = rawget(envTbl, "__FluffyCalamityCtx")
				if type(prev) == "table" and not seenPrev[prev] then
					seenPrev[prev] = true
					local unloadFn = prev.Unload or prev.unload
					if type(unloadFn) == "function" and prev.Unloaded ~= true then
						pcall(unloadFn, { isReexec = true })
						task.wait(0.05)
					end
					if prev.Unloaded ~= true then
						prev.Unloading = true
						prev.Unloaded = true
						for _, th in ipairs(prev.Threads or {}) do pcall(task.cancel, th) end
						for _, fn in ipairs(prev.Cleanups or {}) do pcall(fn) end
						for _, conn in ipairs(prev.Connections or {}) do
							if type(conn) == "function" then
								pcall(conn)
							elseif conn then
								pcall(function() conn:Disconnect() end)
							end
						end
					end
					local prevLib = prev.Library
					if type(prevLib) == "table" then
						if prevLib.Unloaded ~= true and type(prevLib.Unload) == "function" then
							pcall(prevLib.Unload, prevLib)
						end
						if type(prevLib.Signals) == "table" then
							for i = #prevLib.Signals, 1, -1 do
								local c = prevLib.Signals[i]
								prevLib.Signals[i] = nil
								if c then pcall(function() c:Disconnect() end) end
							end
						end
					end
				end
			end
		end
	end

	local ENV = (type(getgenv) == "function" and getgenv()) or _G
	local EPOCH = (tonumber(ENV.__FluffyCalamityEpoch) or 0) + 1
	ENV.__FluffyCalamityEpoch = EPOCH
	local setIdentityFn = (type(setthreadidentity) == "function" and setthreadidentity)
		or (syn and type(syn.set_thread_identity) == "function" and syn.set_thread_identity)
		or nil
	local function elevateThread()
		if setIdentityFn then
			pcall(setIdentityFn, 8)
		end
	end
	elevateThread()

	local Players               = game:GetService("Players")
	local RunService            = game:GetService("RunService")
	local Workspace             = game:GetService("Workspace")
	local ReplicatedStorage     = game:GetService("ReplicatedStorage")
	local UserInputService      = game:GetService("UserInputService")
	local HttpService           = game:GetService("HttpService")
	local CollectionService     = game:GetService("CollectionService")
	local TeleportService       = game:GetService("TeleportService")
	local Stats                 = game:GetService("Stats")
	local CoreGui               = game:GetService("CoreGui")

	local LocalPlayer = Players.LocalPlayer
	while not LocalPlayer do
		Players:GetPropertyChangedSignal("LocalPlayer"):Wait()
		LocalPlayer = Players.LocalPlayer
	end
	if not LocalPlayer:FindFirstChild("PlayerGui") then
		pcall(function() LocalPlayer:WaitForChild("PlayerGui", 5) end)
	end

	-- Helper to obtain safe 2D ScreenGui root (strictly gethui() or CoreGui — NEVER PlayerGui,
	-- respecting PlayerScripts/InputWatchdog.luau's 60s PlayerGui opaque cover check).
	-- Always elevates thread identity first because Heartbeat/RenderStepped run at identity 2!
	local function getOverlayParent()
		elevateThread()
		if type(gethui) == "function" then
			local ok, hui = pcall(gethui)
			if ok and hui then return hui end
		end
		return CoreGui
	end

	-- Helper for 3D HandleAdornments & Highlights: MUST be CoreGui directly (NOT gethui(),
	-- because gethui() is a 2D ScreenGui container which suppresses 3D HandleAdornments).
	local function get3dOverlayParent()
		elevateThread()
		return CoreGui
	end

	-- Clean orphaned Fluffy / UI overlays across gethui(), CoreGui & PlayerGui
	do
		local names = {
			CalamityThreatHud = true,
			CalamityThreatHud_ESP = true,
			CalamityEspOverlay = true,
			CalamityChamsFolder = true,
			CalamityInstaKillChams = true,
			CalamityQuestOverlay = true,
			CalamityQuestWorld = true,
			CalamityHitboxViz = true,
			CalamityCursorOverlay = true,
			CalamityLowPowerOverlay = true,
			FluffyVersionWarning = true,
		}
		local roots = {}
		if type(gethui) == "function" then
			local okH, hui = pcall(gethui)
			if okH and hui then roots[#roots + 1] = hui end
		end
		roots[#roots + 1] = CoreGui
		local pg = LocalPlayer:FindFirstChild("PlayerGui")
		if pg then roots[#roots + 1] = pg end
		for _, root in ipairs(roots) do
			if root then
				pcall(function()
					for _, ch in ipairs(root:GetChildren()) do
						pcall(function()
							if names[ch.Name] then
								ch:Destroy()
							elseif (ch:IsA("ScreenGui") or ch:IsA("Folder")) and (
								ch:GetAttribute("FluffyOwner") == "Calamity"
								or ch.Name == "BeverlyLib"
								or ch.Name == "Obsidian"
								or ch.Name == "ObsidianOverlay"
								or ch.Name == "ObsidianLoading"
							) then
								ch:Destroy()
							end
						end)
					end
				end)
			end
		end
	end

	-- ============================================================================
	-- VERSION & UNIVERSE GUARD (VERIFIED BUILD PlaceVersion 1328)
	-- Provenance: CALAMITY Universe 10771959469 (2026-12-22, Live MCP + ArenaLab v7 Verified v1328)
	-- ============================================================================
	local SUPPORTED_PLACES = {
		[92364864530407]  = { name = "CALAMITY (Game)",   gameId = 10771959469, minVersion = 1295, version = 1328, role = "gameplay" },
		[106602008843053] = { name = "CALAMITY (Ranked)", gameId = 10771959469, version = nil,  role = "ranked" },
		[113191753203169] = { name = "CALAMITY (Menu)",   gameId = 10771959469, version = 2404, role = "menu" },
	}

	local PLACE_ENTRY = SUPPORTED_PLACES[game.PlaceId]
	local UNIVERSE_VERIFIED = (game.GameId == 10771959469)
	local BUILD_VERIFIED = false
	do
		if PLACE_ENTRY then
			if PLACE_ENTRY.version == nil then
				BUILD_VERIFIED = true
			elseif PLACE_ENTRY.minVersion then
				BUILD_VERIFIED = (game.PlaceVersion >= PLACE_ENTRY.minVersion) and (game.PlaceVersion <= PLACE_ENTRY.version)
			else
				BUILD_VERIFIED = (game.PlaceVersion == PLACE_ENTRY.version)
			end
		end
		if not UNIVERSE_VERIFIED then
			warn(("[Fluffy Calamity] Universe mismatch: GameId=%s PlaceId=%s (expected GameId=10771959469)"):format(
				tostring(game.GameId), tostring(game.PlaceId)
			))
		elseif not BUILD_VERIFIED then
			warn(("[Fluffy Calamity] PlaceVersion notice: PlaceId=%s PlaceVersion=%s (verified baseline v%s)"):format(
				tostring(game.PlaceId), tostring(game.PlaceVersion), tostring(PLACE_ENTRY and PLACE_ENTRY.version)
			))
		end
	end

	-- ============================================================================
	-- VERIFIED SERVER LIMITS & STAFF METADATA (PlaceVersion 1321)
	-- Provenance:
	--   ReplicatedStorage.Networking.Networker (init.luau:408-441)
	--   ReplicatedStorage.Titan.Config (SwordClash:1226-1264, Veil:463-472, Cooldowns:2153-2177)
	--   ReplicatedStorage.Titan.Guard (Knobs:7-98) & Titan.PerfectDodge (4-16)
	--   ReplicatedStorage.EarlyAccess.Team & GroupService(819859458)
	-- ============================================================================
	local AC_LIMITS = {
		gameId = 10771959469,
		gameplayPlaceId = 92364864530407,
		verifiedPlaceVersion = 1328,
		networker = {
			maxFrameVirtualBytes = 8000,
			minCallVirtualBytes  = 800, -- >10 raw FireServer calls/frame triggers "Flood"
			safeActionsPerSec    = 28,
			minToggleGapSec      = 0.025,
		},
		guard = {
			baseParryWindowSec    = 0.25,  -- Verified live v1308 Parry.LifeTime=0.25s & v1328 live bracket (0.093s < w < 0.356s)
			longestHoldSec        = 2,     -- ours: a guard that is extended again and again is still let go, then pressed anew
			perfectParryWindowSec = 0.10,  -- Guard.Knobs.PerfectWindow (first 100ms = guardbreak)
			inputModel            = "hold_block_early_parry", -- Verified live v1328 (F holds 130008976858836; early hit -> parry 82976539199649)
			hitAuthority          = "server_hit",             -- Verified live v1328 (guard pose replicates ~1x RTT; late press hits unguarded)
			facingRule            = "front_cone",             -- Verified live v1328 (holding F while facing away takes full unblocked damage)
			facingConeCos         = math.cos(math.rad(65)),   -- 130 deg front guard cone; outside -> route to Dodge when available
			defReadScale          = 1.40,  -- SkillTree def_read (+40% parry window)
			chainReadScale        = 2.00,  -- Guard.Knobs.Chain (next parry within 10s after Perfect Parry)
			riposteMissScale      = 1.50,  -- Keystones ks_counter (50% longer miss lockout)
			parryMissCooldownSec  = 0.55,  -- Conservative post-drop/miss guard cooldown estimate
			minHoldSec            = 0.14,  -- Minimum block hold to cover server tick + HitLength (0.08s)
			shakenParryScale      = 0.60,  -- BlackFlashTree.K.Shaken.Parry (-40% parry window for 3s), PvP 0.75
		},
		dodge = {
			perfectWindowSec = 0.14, -- PerfectDodge.Window
			perfectAgainSec  = 1.20, -- PerfectDodge.Again
			perfectReach     = 16.0, -- PerfectDodge.Reach
			safeIFramesSec   = 0.40, -- Config Dodge IFrames (PerfectDodge.Safe = 0.45)
			combatCooldown   = 2.00, -- Config.InCombat.Dash (min 1.40s, 0.5x with def_slip.side)
		},
		qte = {
			clashServerMinSec  = 0.11,  -- Config.SwordClash.Least = 110ms (NEVER react faster!)
			clashSafeMinMs     = 135,   -- Safe human floor above 110ms
			clashSafeMaxMs     = 215,
			clashKeyWindowSec  = 0.80,  -- Config.SwordClash.KeyWindow
			veilKeyWindowSec   = 0.90,  -- Config.Veil.Window
			veilSafeMinMs      = 135,
			veilSafeMaxMs      = 210,
			momentumEarlySec   = 0.05,  -- MomentumQTE.Early
			momentumDefaultFor = 0.35,  -- MomentumQTE default MomentumFor
			momentumSafeMinMs  = 55,
			momentumSafeMaxMs  = 110,
		},
		unusedGuardedRemotes = {
			GiveYen = true,
			SetLevel = true,
			AdminCommand = true,
			AdminPanel = true,
		},
		-- Verified PlaceVersion 1295/1297 Movement & Physics Ceilings:
		--   Entity/Managers/Controller/init.luau:698,770,837 (Walk=16, Sprint=30, Traversal=40+)
		--   DynamicMovement/Configuration/Ground.luau:12-25 (BaseRun=27, FastRun=42, Slide=70..90)
		--   Titan/FlashStep.luau:28 (Dash=55)
		--   Abilities/Ten-Shadows/Nue/Fly.luau:5-6 (Sustained Fly=74, Fast=74*1.3=96.2 studs/s)
		--   Utilities/Common/WallSweep.luau:9 (MaxStep=60/frame)
		--   PlayerScripts/FallDamage.luau:73 (Arms fall impact when Velocity.Y < -40)
		--   PlayerScripts/SafeZoneBarrier.luau:92 (InCombat bounce within <= 300 studs)
		movement = {
			baseWalkSpeed        = 16.0,
			baseSprintSpeed      = 30.0,
			traversalSprintSpeed = 42.0,
			flashStepDashSpeed   = 55.0,
			nueNormalFlySpeed    = 74.0,
			nueFastFlyCeiling    = 96.2,
			safeFlyMaxSpeed      = 95.0,
			safeTweenMaxSpeed    = 92.0,
			safeWalkBoostMax     = 65.0,
			wallSweepMaxStep     = 60.0,
			fallDamageVelYFloor  = -40.0,
			safeZoneBounceRange  = 300.0,
			-- Measured live on v1328: single jumps of 61, 183 and 1926 studs were kept, and the server let us kneel at the far shrine
			teleportMinDist      = 40.0,  -- shorter trips are flown, so fights keep smooth positioning
			teleportGapSec       = 0.60,
			teleportPinMinSec    = 0.35,  -- hold in place at least this long
			teleportPinMaxSec    = 4.00,  -- give up waiting for the ground to stream in
			teleportRetrySec     = 60.0,  -- fly for this long after the server refused two jumps in a row
		},
		automation = {
			maxPacketsPerFrame   = 2,
			attackCadenceSec     = 0.16,
			heavyCooldownSec     = 1.65,
			skillGapSec          = 0.28,
			promptCooldownSec    = 0.25,
			phoneAnswerMinSec    = 0.45,
			phoneAnswerMaxSec    = 0.75,
			shrineReach          = 9.0,
			stuckTimeoutSec      = 12.0,
			blacklistDurationSec = 20.0,
			postKillLootHoldSec  = 1.80,
			parryYieldEtaSec     = 0.36,
			dodgeYieldSec        = 0.36,
			voidFloorY           = -180.0,
		},
	}

	local STAFF_META = {
		groupId = 819859458, -- Sushi Deluxe Studios
		minStaffRank = 100,  -- Tester=100, Staff=199, Asset Dev/Calamity=249, TC Dev=250, Admin/Co-Owner=254, Owner=255
		knownDevs = {
			[1931322923] = "celestialclozy (Owner & Scripter)",
			[1738633046] = "Imnotgonnalikethis (Lead Scripter)",
			[955206640]  = "dragonmaster3906ALT (Project Manager)",
			[1043063009] = "DonHydraPlayz (Modeler)",
			[1782643]    = "irix (VFX Artist)",
			[3207108852] = "kixanimates (Animator)",
			[2679510600] = "AM9FT (Clothing Artist)",
			[3251335368] = "Javnaww (Building Contributor)",
			[1509653611] = "Kckylan (Sound Design)",
			[93430296]   = "jittabug (Map Design)",
		},
	}

	ctx.ENV = ENV
	ctx.EPOCH = EPOCH
	ctx.LocalPlayer = LocalPlayer
	ctx.PLACE_ENTRY = PLACE_ENTRY
	ctx.UNIVERSE_VERIFIED = UNIVERSE_VERIFIED
	ctx.BUILD_VERIFIED = BUILD_VERIFIED
	ctx.AC_LIMITS = AC_LIMITS
	ctx.STAFF_META = STAFF_META
	ctx.elevateThread = elevateThread
	ctx.getOverlayParent = getOverlayParent
	ctx.get3dOverlayParent = get3dOverlayParent
end
