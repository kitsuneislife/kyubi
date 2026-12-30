-- The state table S: every option with its default.
return function(ctx)
	local ENV = ctx.ENV
	local EPOCH = ctx.EPOCH
	local PLACE_ENTRY = ctx.PLACE_ENTRY
	local UNIVERSE_VERIFIED = ctx.UNIVERSE_VERIFIED
	local BUILD_VERIFIED = ctx.BUILD_VERIFIED

	-- ============================================================================
	-- SHARED CLIENT CONTEXT & CONFIGURATION TABLE
	-- ============================================================================
	ctx.Version = "3.9"
	ctx.UniverseVerified = UNIVERSE_VERIFIED
	ctx.BuildVerified = BUILD_VERIFIED
	ctx.PlaceRole = PLACE_ENTRY and PLACE_ENTRY.role or "unknown"
	ctx.Epoch = EPOCH
	ctx.Unloading = false
	ctx.Unloaded = false
	ctx.StaffPaused = false
	ctx.ActiveStaff = {}
	ctx.Connections = {}
	ctx.Threads = {}
	ctx.Cleanups = {}
	ctx.Toggles = {}

	local S = {
		version = ctx.Version,
		parry = {
			enabled           = false,
			mode              = "Smart (Parry+Dodge)", -- "Smart (Parry+Dodge)" | "Parry Only" | "Dodge Only"
			parryChance       = 100,                   -- 1..100% activation chance
			leadMs            = 18,                    -- Timing offset (-25..+60ms)
			-- Built-in automatic combat intelligence (always enforced, no UI bloat)
			aimPerfectParry   = true,
			humanizerJitterMs = 10,
			feintOwnSwing     = true,
			directionalRoll   = true,
			cancelOnFeint     = true,
			comboBreaker      = true,                  -- Burst out of a hit chain when the skill is owned and ready
			autoFace          = true,                  -- guard only covers the front, so turn to the attacker
			respectCounters   = true,
			pingComp          = true,
			pingWeight        = 0.92,
			holdMs            = 195,
			extraRange        = 2.2,
			range             = 52,
			-- Clean buyer-friendly target groups
			parryPlayers      = false, -- PvE script: the user turns it on
			parryNpcs         = true,
			parryCurses       = true,
			parryShikigami    = true,
			parryProjectiles  = true,
			parryAoE          = true,
			showHitboxes      = false,
			threatHud         = false,
			notifyResponse    = false,
		},
		qte = {
			autoClash        = false,
			clashMinMs       = 145,
			clashMaxMs       = 205,
			autoVeilChant    = false,
			veilMinMs        = 140,
			veilMaxMs        = 200,
			autoMomentum     = false,
			momentumOffsetMs = 68,
		},
		quest = {
			enabled      = false,                      -- Master Quest Arrow & Waypoint toggle
			mode         = "Active Quest & Mission",   -- "Active Quest & Mission" | "Tracked Quest Only" | "All Active Quests" | "Nearby Quest Givers"
			showTrail    = true,                       -- Renders 3D trail path steps & end goal for residue/footprint quests
			showBeacon   = true,                       -- Renders 3D world waypoint pillar at destination
		},
		move = {
			flyEnabled    = false,
			flySpeed      = 72,                        -- Capped <= 95 (Nue sustained flight ceiling 96.2)
			noclipEnabled = false,
			speedEnabled  = false,
			walkSpeed     = 42,                        -- Capped <= 65 (Ground FastRunSpeed=42, Sprint+Agility)
			tweenSpeed    = 74,                        -- Capped <= 92 (Nue sustained flight speed 74..96.2)
			travelMode    = "Fly",                     -- "Teleport" | "Fly"
			tweenTarget   = "[Quest] Current Objective",
		},
		farm = {
			enabled            = false, -- Priority Queue Auto Farm (runs Priority 1..5 in order)
			autoBoss           = false, -- Dedicated Boss Farm toggle (standalone without Priority Queue)
			autoRaid           = false, -- Dedicated Auto Raid toggle (standalone without Priority Queue)
			autoPhoneJobs      = false, -- Dedicated Auto Phone Jobs toggle (standalone without Priority Queue)
			autoClanQuests     = false, -- Dedicated Auto Side Quests toggle (standalone without Priority Queue)
			lowHpSafe          = false, -- Aerial safe retreat on <25% HP + Bandage (OFF by default, toggleable)
			autoCore           = true,  -- pick up the boss core after a kill (runs inside every auto farm)
			instaKill          = false,
			instaKillThreshold = 85,  -- 5..100% HP threshold (capped <=92% on Bosses to guarantee drop credit)
			instaKillRange     = 120, -- 15..250m scan radius
			priority = {
				"Side Quests",
				"Phone Jobs",
				"Boss Farm",
				"Raids",
				"Nearby Enemies",
			},
			bossTargets = {
				["Choso"]          = true,
				["Naoya Zenin"]    = true,
				["Jogo"]           = true,
				["Hanami"]         = true,
				["Toji Fushiguro"] = true,
				["Yuta Okkotsu"]   = true,
				["Mei Mei"]        = false,
				["Maki Zen'in"]    = false,
			},
			bossSkipRewardCd = false, -- Optional: skip bosses still on BossPaid reward cooldown
			rerollFarm        = false, -- One click: levels a character for special rerolls (09c)
			rerollReincarnate = false, -- Consent for the part that can't be undone: ending the life at Curse 60
			autoFood         = false, -- Optional: spend yen on food when hungry with nothing left to eat
			jobWaitEnemies   = false, -- Optional: clear nearby enemies while waiting for Ijichi's next call
			style            = "Stay Below", -- "Stay Behind" | "Stay Below" | "Hover Above" | "Circle Around"
			distance         = 5,             -- 3..14 studs. Fist damage per second below a target on v1328: 4 = 3.9, 5 = 9.9, 6 = 5.0, 7 = 2.1, 8 = 1.9
			skills           = {
				["Slot 1"] = false,
				["Slot 2"] = false,
				["Slot 3"] = false,
				["Slot 4"] = false,
				["Slot 5"] = false,
				["Slot 6"] = false,
			},
			raidArena    = "Disciplinary Pit (Endless)", -- "Disciplinary Pit (Endless)" | "Cursed Warehouse" | "Ton Room"
			raidGrade    = "Auto Match My Power",
			raidAutoSkip = false,                      -- Optional: auto-vote Skip Wave during Raid rest phases
			autoStats  = false,
			focusStat  = "Strength",                   -- "Strength" | "Defense" | "Agility" | "Intelligence" | "Barrier"
			statBatch  = 3,                            -- 1..15 pts
		},
		guard = {
			staffGuard   = false,
			staffAction  = "Pause", -- "Pause" | "Notify" | "Hop"
			permaProtect = false,   -- OFF by default: emergency Sky-Evade + hop only for non-infinite Perma-life slots when opted in
			antiAfk      = false,
		},
		esp = {
			enabled      = false,
			maxDistance  = 650,
			showPlayers  = true,
			showBosses   = true, -- Bosses, Sorcerers & Curse Users
			showCurses   = true, -- Curse Spirits & Summons
			showNpcs     = true, -- Shopkeepers, Black Market Broker, Tailor, Bathhouse & Story NPCs
			showLoot     = true, -- Loot Bags, Dropped Items/Yen, Cursed Tools, Domain Shards
			showShrines  = false,
			showBars     = true, -- Visual Health & Posture bars
			showWeapon   = true, -- Equipped Weapon + Grade, Technique & Clan metadata
			showAlerts   = true, -- [COUNTER] & [STEALTH] warnings
			showBoxes    = true, -- Crisp 2D bounding boxes
			showChams    = false, -- Subtle character Highlight chams
		},
		world = {
			fullbright    = false,
			noFog         = false,
			disablePostFx = false,
		},
		perf = {
			lowPower  = false,
			fpsCap    = 0,
			disable3d = false,
		},
		ui = {
			hideName   = false,
			showIsland = true,
			autoReexec = false,
		},
	}
	ctx.S = S
	if ENV.__FluffyCalamityEpoch == EPOCH then
		ENV.__FluffyCalamityCtx = ctx
	end
end
