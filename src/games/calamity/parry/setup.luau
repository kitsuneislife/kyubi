-- The ParryEngine record, telemetry and shared parry state.
return function(ctx)
	local parry = {}
	ctx.parry = parry
	local HttpService = game:GetService("HttpService")

	-- ============================================================================
	-- FLUFFY (CALAMITY) — 06 AUTO-PARRY, 3D PROJECTILE/SKILL DEFENSE & TELEMETRY v6
	-- Zero-hook dual-channel engine (audited across 50 weapon/mob/boss/skill tracks):
	--   Channel A: Animator.AnimationPlayed + PlayingTracks sync (paused/loop/curve aware)
	--   Channel B: VisualPacket (Replicator.* branches/byKind/Id) + HollowNukeFX + Domains
	-- ============================================================================
	local ParryEngine = {
		activeThreats     = {}, -- [threatKey] = threatRecord
		activeProjectiles = {}, -- [projId] = projRecord
		activeCounters    = {}, -- [Model] = expireClock
		ownSummonUntil    = {}, -- [first 6 letters of the shikigami] = expireClock; short summons carry no owner attribute
		staggeredUntil    = setmetatable({}, { __mode = "k" }), -- [Model] = expireClock after our parry stunned it
		chargingUntil     = setmetatable({}, { __mode = "k" }), -- [Model] = expireClock while it holds a charged hit
		burningBladeUntil = setmetatable({}, { __mode = "k" }), -- [Model] = expireClock while its next hit breaks any block
		dangerZones       = setmetatable({}, { __mode = "k" }), -- [Model] = { till, radius } around an enemy the farm should step out of
		watchedEntities   = {}, -- [Model] = { conns = {...}, animator = Animator? }
		visualThreats     = {}, -- array snapshot for 3D Hitbox Visualizer
		nextThreatId      = 0,
		lastAction        = nil, -- { seq, kind, threatId, attName, src, clk }
		lastHudSummary    = "Idle",
		Telemetry = {
			schemaVersion = 5,
			stats = {
				parry        = 0,
				perfectParry = 0,
				perfectDodge = 0,
				block        = 0,
				hit          = 0,
				guardbreak   = 0,
				defBlock     = 0,
				defDodge     = 0,
				feintCancel  = 0,
				unhandledHit = 0,
				skip         = 0,
				deltaCount   = 0,
				deltaSumMs   = 0,
			},
			skipReasons   = {},
			recentPackets = {},
			logs          = {},
			maxRetained   = 350,
			seq           = 0,
			dropped       = 0,
		},
	}
	ctx.ParryEngine = ParryEngine

	local GameAdapter       = ctx.GameAdapter
	local AnimCatalog       = ctx.AnimCatalog
	local ReplicatorCatalog = ctx.ReplicatorCatalog
	local HitboxMath        = ctx.HitboxMath
	local HitLearn          = ctx.HitLearn
	local Telemetry         = ParryEngine.Telemetry
	local rng               = Random.new()

	-- Consolidated mutable engine caches (keeps top-level lexical local count lean << 160)
	local engineState = {
		lastOutcomeClock = 0,
		lastTrackSweepAt = 0,
		lastStepClock    = os.clock(),
		lagDt            = 0.016,
		candidates       = {},
		posTrail         = {},
		bloodPackPos     = {}, -- [id] = Vector3
		mahoRitualPos    = {}, -- [id] = { pos = Vector3, radius = number }
		judgementScale   = {}, -- [attacker] = number
		thrownToolPos    = {}, -- [id] = Vector3
		didLoopTracks    = setmetatable({}, { __mode = "k" }),
		triggeredTracks  = setmetatable({}, { __mode = "k" }),
		lastTriggeredBy  = setmetatable({}, { __mode = "k" }),
		instanceIds      = setmetatable({}, { __mode = "k" }),
		lastTojiSwap     = setmetatable({}, { __mode = "k" }),
		lastTmStart      = setmetatable({}, { __mode = "k" }),
		lastLockonBy     = setmetatable({}, { __mode = "k" }),
		nextInstId       = 0,
		lastSerpentErupt = nil,
	}

	-- Roblox tostring(Instance) returns Instance.Name (e.g. "Animation" for EVERY AnimationTrack!),
	-- causing catastrophic key collisions in 2v1s, fast M1 chains, and same-name mobs. Use weak-key UIDs!
	local function instUid(obj)
		if obj == nil then return "nil" end
		if typeof(obj) == "Instance" then
			local uid = engineState.instanceIds[obj]
			if not uid then
				engineState.nextInstId = engineState.nextInstId + 1
				uid = "I" .. tostring(engineState.nextInstId)
				engineState.instanceIds[obj] = uid
			end
			return uid
		end
		return tostring(obj)
	end

	local FRIENDLY_TAGS = { "WeaponShop_Keeper", "FoodShop_Keeper", "Tailor_Keeper", "BM_Vendor" }
	local WATCH_TAGS    = { "Boss", "Entity", "Beast", "MahoragaBoss", "OgiBoss" }
	local SHIKIGAMI_PATTERNS = { "Nue", "Rika", "Shadow", "Mahoraga", "DivineDog", "GreatSerpent", "MaxElephant", "PiercingOx", "RoundDeer", "Toad", "Rabbit" }

	local function round1(n)
		return math.floor((tonumber(n) or 0) * 10 + 0.5) / 10
	end

	local function roundMs(sec)
		return math.floor((tonumber(sec) or 0) * 1000 + 0.5)
	end

	local function pushLog(entry)
		Telemetry.seq = Telemetry.seq + 1
		entry.seq  = Telemetry.seq
		entry.clk  = math.floor(os.clock() * 1000 + 0.5) / 1000
		entry.ts   = os.date("%H:%M:%S")
		entry.ping = ctx.getPingMs()
		local logs = Telemetry.logs
		logs[#logs + 1] = entry
		if #logs > Telemetry.maxRetained then
			table.remove(logs, 1)
			Telemetry.dropped = Telemetry.dropped + 1
		end
		return entry.seq
	end

	local function recordSkip(reason, detail)
		Telemetry.stats.skip = Telemetry.stats.skip + 1
		Telemetry.skipReasons[reason] = (Telemetry.skipReasons[reason] or 0) + 1
		if detail then
			detail.kind   = "SKIP"
			detail.ev     = "SKIP"
			detail.stage  = detail.stage or "expired"
			detail.sample = "event"
			detail.note   = reason
			pushLog(detail)
		end
	end

	function ParryEngine.resetTelemetry()
		for k in pairs(Telemetry.stats) do
			Telemetry.stats[k] = 0
		end
		table.clear(Telemetry.skipReasons)
		table.clear(Telemetry.recentPackets)
		table.clear(Telemetry.logs)
		Telemetry.seq = 0
		Telemetry.dropped = 0
	end

	function ParryEngine.exportTelemetryJson(writeToDisk)
		local logs = Telemetry.logs
		local firstSeq = logs[1] and logs[1].seq or 0
		local lastSeq  = logs[#logs] and logs[#logs].seq or 0
		local payload = {
			schemaVersion = Telemetry.schemaVersion,
			game          = "CALAMITY",
			placeId       = game.PlaceId,
			placeVersion  = game.PlaceVersion,
			exportedAt    = os.date("%Y-%m-%d %H:%M:%S"),
			pingMs        = ctx.getPingMs(),
			wireRttMs     = ctx.getWireRttMs and ctx.getWireRttMs() or ctx.getPingMs(),
			deltaBasis    = "same-actor or latest defense action to server outcome, max 850ms",
			statsBasis    = "session since reset; distant noise aggregated in skipReasons",
			retained      = #logs,
			dropped       = Telemetry.dropped,
			firstSeq      = firstSeq,
			lastSeq       = lastSeq,
			stats         = Telemetry.stats,
			skipReasons   = Telemetry.skipReasons,
			logs          = logs,
		}
		local ok, encoded = pcall(HttpService.JSONEncode, HttpService, payload)
		if not ok or type(encoded) ~= "string" then
			return nil, "json_encode_failed"
		end
		local clipFn = setclipboard or toclipboard or (Clipboard and Clipboard.set)
		local copied = false
		if type(clipFn) == "function" then
			copied = pcall(clipFn, encoded)
		end
		local savedFile = false
		if writeToDisk and type(writefile) == "function" then
			savedFile = pcall(writefile, "calamity_ap_telemetry.json", encoded)
		end
		return encoded, { copied = copied, savedFile = savedFile, count = #logs }
	end

	ParryEngine.CombatLog       = Telemetry
	ParryEngine.resetCombatLog  = ParryEngine.resetTelemetry
	ParryEngine.exportCombatLog = ParryEngine.exportTelemetryJson

	parry.ParryEngine = ParryEngine
	parry.Telemetry = Telemetry
	parry.rng = rng
	parry.engineState = engineState
	parry.instUid = instUid
	parry.FRIENDLY_TAGS = FRIENDLY_TAGS
	parry.WATCH_TAGS = WATCH_TAGS
	parry.SHIKIGAMI_PATTERNS = SHIKIGAMI_PATTERNS
	parry.round1 = round1
	parry.roundMs = roundMs
	parry.pushLog = pushLog
	parry.recordSkip = recordSkip
end
