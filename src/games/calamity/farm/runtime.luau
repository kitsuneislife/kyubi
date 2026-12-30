-- Runtime state, blacklists, stuck detection and cleanup.
return function(ctx)
	local farm = ctx.farm
	local Workspace = game:GetService("Workspace")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S
	local regCleanup = ctx.regCleanup
	local Automation = farm.Automation
	local InstaKill = farm.InstaKill
	local GameAdapter = ctx.GameAdapter
	local Movement = ctx.Movement
	local VIM = farm.VIM
	local getRemote = farm.getRemote

	-- ========================================================================
	-- RUNTIME STATE, ANTI-STUCK BLACKLIST & CLEANUP
	-- ========================================================================
	local targetBlacklist   = setmetatable({}, { __mode = "k" }) -- [Instance] = expireClock
	local promptAttempts    = setmetatable({}, { __mode = "k" }) -- [ProximityPrompt] = count
	local promptBlacklist   = setmetatable({}, { __mode = "k" }) -- [ProximityPrompt] = expireClock
	local ikPending         = setmetatable({}, { __mode = "k" }) -- [Model] = { hum, beforeHp, tries, nextTryAt, restoreAt, backoffUntil }
	farm.lastSimPulseAt    = 0

	-- Insta Kill Network-Ownership Glow (Green = owned by us, Red = not owned)
	local IK_COL_OWNED      = Color3.fromRGB(88, 232, 136)
	local IK_COL_UNOWNED    = Color3.fromRGB(238, 82, 82)
	local ikChamsFolder     = nil
	local ikChamsPool       = {}

	local function ensureIkChamsFolder()
		ctx.elevateThread()
		if ikChamsFolder and ikChamsFolder.Parent then return ikChamsFolder end
		ikChamsFolder = Instance.new("Folder")
		ikChamsFolder.Name = "CalamityInstaKillChams"
		ikChamsFolder:SetAttribute("FluffyOwner", "Calamity")
		ikChamsFolder.Parent = ctx.get3dOverlayParent()
		return ikChamsFolder
	end

	local function getIkChamSlot(idx)
		local hl = ikChamsPool[idx]
		if hl and hl.Parent then return hl end
		hl = Instance.new("Highlight")
		hl.Name = "IkOwnerGlow" .. idx
		hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		hl.FillTransparency = 0.72
		hl.OutlineTransparency = 0.12
		hl.Enabled = false
		hl.Parent = ensureIkChamsFolder()
		ikChamsPool[idx] = hl
		return hl
	end

	local function clearIkChams(destroyFolder)
		ctx.elevateThread()
		for i = 1, #ikChamsPool do
			local hl = ikChamsPool[i]
			if hl then
				pcall(function()
					hl.Enabled = false
					hl.Adornee = nil
				end)
			end
		end
		if destroyFolder then
			if ikChamsFolder then
				pcall(function() ikChamsFolder:Destroy() end)
				ikChamsFolder = nil
			end
			table.clear(ikChamsPool)
		end
	end

	local function resetInstaKillState()
		clearIkChams(false)
		for model, rec in pairs(ikPending) do
			if type(rec) == "table" and rec.hum and rec.hum.Parent
				and model and model.Parent and model:GetAttribute("Died") ~= true
				and rec.hum.Health <= 0 and (tonumber(rec.beforeHp) or 0) > 0
			then
				pcall(function() rec.hum.Health = rec.beforeHp end)
			end
			ikPending[model] = nil
		end
		InstaKill.ownedNearby = 0
		InstaKill.totalNearby = 0
		if not S.farm.instaKill then
			InstaKill.status = "Off"
		end
	end
	InstaKill.reset = resetInstaKillState

	-- Unified active-farm predicates supporting BOTH Priority Queue AND dedicated per-tab toggles
	local function isFarmRunning()
		return (S.farm.enabled == true)
			or (S.farm.autoBoss == true)
			or (S.farm.autoRaid == true)
			or (S.farm.autoPhoneJobs == true)
			or (S.farm.autoClanQuests == true)
	end
	Automation.isFarmRunning = isFarmRunning

	local function isPriorityActivityConfigured(name)
		local prio = type(S.farm.priority) == "table" and S.farm.priority or {}
		for i = 1, 6 do
			if prio[i] == name then return true end
		end
		return false
	end

	local function isPhoneJobsRequested()
		return (S.farm.autoPhoneJobs == true)
			or ((S.farm.enabled == true) and isPriorityActivityConfigured("Phone Jobs"))
	end

	farm.engagedTarget     = nil
	farm.engagedBestHp     = math.huge
	farm.engagedLastDropAt = 0

	farm.lastM1At          = 0
	farm.lastHeavyAt       = 0
	farm.lastSkillAt       = 0
	local slotCooldownUntil = {}
	farm.lastUnsheatheAt   = 0
	farm.lastExecuteAt     = 0
	farm.lastPromptAt      = 0
	farm.lastSenseAt       = 0
	farm.lastBandageAt     = 0
	farm.lastSimpleDomAt   = 0

	farm.postKillLootUntil  = 0
	farm.lowHpRetreating    = false
	farm.chargingCeNow      = false
	farm.underneathActive   = false
	farm.activePromptHoldTo = 0

	-- Phone / Pickup Car / Mission / Raid / Bounty / Shrine state
	farm.lastPhoneClockAt  = 0
	farm.lastPhoneAnswerAt = 0
	farm.phoneRingPending  = false
	farm.lastMissionDoneAt = 0
	farm.lastRaidStartAt   = 0
	local lastRaidSkipAt    = 0
	farm.shrineKneelOwned  = false
	farm.shrineBusy        = false
	farm.shrineBackoffTo   = 0
	farm.cappedAtStatCap   = -1

	-- Raid instance state & strict RaidArena bounds helper (InRaid attribute is a string: "pit" | "vault" | "ton")
	local RaidHelper = {
		restSince     = 0,
		votedWave     = nil,
		arenaCache    = nil,
		arenaCachedAt = 0,
	}

	function RaidHelper.getActiveId()
		local v = LocalPlayer:GetAttribute("InRaid")
		if type(v) == "string" and v ~= "" then return v end
		if v == true then return "raid" end
		return nil
	end

	function RaidHelper.isActive()
		return RaidHelper.getActiveId() ~= nil
	end

	function RaidHelper.getArenaBounds(now)
		local arena = Workspace:FindFirstChild("RaidArena")
		if not arena then
			RaidHelper.arenaCache = nil
			return nil
		end
		local cached = RaidHelper.arenaCache
		if cached and cached.arena == arena and (now - (RaidHelper.arenaCachedAt or 0)) < 0.75 then
			return cached
		end

		local markers = arena:FindFirstChild("Markers")
		local midPart = markers and markers:FindFirstChild("Middle")
		local floorM  = arena:FindFirstChild("Floor")
		local floorCf, floorSz = nil, nil
		if floorM and floorM:IsA("Model") then
			local okF, cf, sz = pcall(floorM.GetBoundingBox, floorM)
			if okF and cf and sz and sz.Magnitude > 1 then
				floorCf, floorSz = cf, sz
			end
		elseif floorM and floorM:IsA("BasePart") then
			floorCf, floorSz = floorM.CFrame, floorM.Size
		end

		local center = nil
		if midPart and midPart:IsA("BasePart") then
			center = midPart.Position
		elseif floorCf then
			center = floorCf.Position + Vector3.new(0, (floorSz.Y * 0.5) + 3, 0)
		else
			local okP, piv = pcall(function() return arena:GetPivot().Position end)
			if okP and piv then center = piv end
		end
		if not center then return nil end

		local floorY = floorCf and (floorCf.Position.Y + floorSz.Y * 0.5) or (center.Y - 3)
		local floorHalfX = floorSz and (floorSz.X * 0.5) or nil
		local floorHalfZ = floorSz and (floorSz.Z * 0.5) or nil
		local halfX = tonumber(arena:GetAttribute("HalfX")) or floorHalfX or 115
		local halfZ = tonumber(arena:GetAttribute("HalfZ")) or floorHalfZ or 115

		local bounds = {
			arena     = arena,
			center    = center,
			floorY    = floorY,
			halfX     = halfX,
			halfZ     = halfZ,
			scanHalfX = math.max(halfX + 60, (floorHalfX or halfX) + 35),
			scanHalfZ = math.max(halfZ + 75, (floorHalfZ or halfZ) + 45),
			moveHalfX = math.max(halfX + 18, (floorHalfX or halfX) - 2),
			moveHalfZ = math.max(halfZ + 18, (floorHalfZ or halfZ) - 2),
			minY      = floorY - 6.5,
			maxY      = floorY + 18.0,
		}
		RaidHelper.arenaCache = bounds
		RaidHelper.arenaCachedAt = now
		return bounds
	end

	function RaidHelper.isPointInArena(pos, forScan, now)
		if not pos then return false end
		local b = RaidHelper.getArenaBounds(now)
		if not b then return true end
		local limX = forScan and b.scanHalfX or (b.moveHalfX + 8)
		local limZ = forScan and b.scanHalfZ or (b.moveHalfZ + 8)
		return math.abs(pos.X - b.center.X) <= limX
			and math.abs(pos.Z - b.center.Z) <= limZ
			and pos.Y >= (b.floorY - 18)
			and pos.Y <= (b.floorY + 60)
	end

	function RaidHelper.clampPos(pos, now)
		if not pos then return pos end
		local b = RaidHelper.getArenaBounds(now)
		if not b then return pos end
		return Vector3.new(
			math.clamp(pos.X, b.center.X - b.moveHalfX, b.center.X + b.moveHalfX),
			math.clamp(pos.Y, b.minY, b.maxY),
			math.clamp(pos.Z, b.center.Z - b.moveHalfZ, b.center.Z + b.moveHalfZ)
		)
	end

	function RaidHelper.stepAutoSkip(now)
		if S.farm.raidAutoSkip ~= true or not RaidHelper.isActive() then
			RaidHelper.restSince = 0
			RaidHelper.votedWave = nil
			return false
		end
		local rl = ReplicatedStorage:FindFirstChild("RaidLive")
		local rState = (rl and tostring(rl:GetAttribute("State") or "")) or ""
		if rState ~= "rest" then
			RaidHelper.restSince = 0
			RaidHelper.votedWave = nil
			return false
		end
		if RaidHelper.restSince == 0 then
			RaidHelper.restSince = now
		end
		if (now - RaidHelper.restSince) < 0.35 then
			return false
		end
		local wave = tonumber(rl:GetAttribute("Wave")) or 0
		local votes = tonumber(rl:GetAttribute("Votes")) or 0
		local votesNeed = math.max(1, tonumber(rl:GetAttribute("VotesNeed")) or 1)
		if votes >= votesNeed then
			RaidHelper.votedWave = wave
			return true
		end
		if RaidHelper.votedWave ~= wave or (now - lastRaidSkipAt) >= 2.5 then
			local raidsRem = getRemote("Raids", "RemoteEvent")
			if raidsRem then
				RaidHelper.votedWave = wave
				lastRaidSkipAt = now
				pcall(function() raidsRem:FireServer("Skip") end)
				return true
			end
		end
		return false
	end

	function RaidHelper.formatSummary()
		local activeId = RaidHelper.getActiveId()
		if not activeId then
			return ("Ready · %s (%s)"):format(tostring(S.farm.raidArena or "Disciplinary Pit"), tostring(S.farm.raidGrade or "Auto"))
		end
		local prettyArena = (activeId == "vault" and "Cursed Warehouse")
			or (activeId == "ton" and "Ton Room")
			or (activeId == "pit" and "Disciplinary Pit")
			or tostring(S.farm.raidArena or activeId)
		local rl = ReplicatedStorage:FindFirstChild("RaidLive")
		if rl then
			local wave = tonumber(rl:GetAttribute("Wave")) or 1
			local ofW  = tonumber(rl:GetAttribute("Of"))
			local left = tonumber(rl:GetAttribute("Left")) or 0
			local st   = tostring(rl:GetAttribute("State") or "wave")
			local wStr = ofW and ("Wave %d/%d"):format(wave, ofW) or ("Wave %d"):format(wave)
			if st == "rest" then
				return ("%s · %s · Rest%s"):format(prettyArena, wStr, S.farm.raidAutoSkip == true and " (Auto Skip)" or "")
			elseif st == "won" or st == "lost" then
				return ("%s · %s · Finished (%s)"):format(prettyArena, wStr, st)
			elseif st == "boss" then
				return ("%s · %s · Boss Wave"):format(prettyArena, wStr)
			end
			return ("%s · %s · %d left"):format(prettyArena, wStr, left)
		end
		return ("Inside Raid (%s)"):format(prettyArena)
	end

	local missionState = {
		active           = false,
		traveling        = false,
		travelingSince   = 0,
		returning        = false,
		completePending  = false,
		completeSince    = 0,
		arriveAt         = 0,
		jobId            = nil,
		place            = nil,
		phase            = "investigate",
		stage            = 1,
		rows             = {},
		rawPins          = {},
		route            = nil, -- { key, ok, via, points, walk, at }
		doorFadeUntil    = 0,
		bossSpotArrived  = 0,
		friendlyModels   = setmetatable({}, { __mode = "k" }),
		doorUseCooldown  = setmetatable({}, { __mode = "k" }), -- [ProximityPrompt] = expireClock
		pendingTalk      = nil,
		askedTalks       = {},
		pickupCar        = nil,
		lastTalkAdvance  = 0,
		activeHoldPrompt = nil,
		activeHoldKey    = nil,
		escortPath       = { wps = nil, idx = 1, at = 0, computing = false, fails = 0 },
		phoneState       = nil,
		phoneNote        = nil,
		rbTrack          = nil,
		fsm              = {
			state        = "IDLE",
			objKind      = nil,
			objKey       = nil,
			since        = 0,
			lastProgress = 0,
			bestDist     = math.huge,
			stuckStage   = 0,
		},
	}
	Automation.missionFsm = missionState.fsm

	local sustainState = {
		kneelSeenAt     = 0,
		retreatAnchor   = nil,
		chargeStartedAt = 0,
		chargeStartCe   = 0,
		chargeBackoffTo = 0,
		emptyGrounds    = {},
		skillCursor     = 0,
		lastStoryDiagAt = 0,
		lastVeilCastAt  = 0,
	}

	local vouchState = {
		promoCache     = nil,
		promoCheckedAt = 0,
		promoFetching  = false,
		vouchTried     = {},
		arrivedAt      = nil,
	}

	local function releaseActivePromptHold()
		if missionState.activeHoldPrompt then
			local pr = missionState.activeHoldPrompt
			missionState.activeHoldPrompt = nil
			pcall(function()
				if pr and pr.Parent then pr:InputHoldEnd() end
			end)
		end
		if missionState.activeHoldKey and VIM then
			local kc = missionState.activeHoldKey
			missionState.activeHoldKey = nil
			pcall(function() VIM:SendKeyEvent(false, kc, false, game) end)
		end
		farm.activePromptHoldTo = 0
	end

	local function dismountUnderneathIfNeeded(myChar, myHrp)
		if farm.underneathActive then
			farm.underneathActive = false
			local ch, hrp = myChar, myHrp
			if not ch or not hrp then
				ch, hrp = GameAdapter.getLocalCharacter()
			end
			if ch and hrp and type(Movement.snapAboveFloor) == "function" then
				Movement.snapAboveFloor(ch, hrp, math.clamp(tonumber(S.farm.distance) or 7, 5, 10) + 3)
			end
		end
	end

	local function stopChargingCe()
		if farm.chargingCeNow then
			farm.chargingCeNow = false
			GameAdapter.setHoldAction("Charge", false)
		end
	end

	local function leaveShrineIfOwned()
		if farm.shrineKneelOwned or (farm.shrineBusy and LocalPlayer:GetAttribute("Kneeling") ~= nil) then
			farm.shrineKneelOwned = false
			farm.shrineBusy = false
			local ps = LocalPlayer:FindFirstChild("PlayerScripts")
			local cm = ps and ps:FindFirstChild("CursedMenu")
			local shEv = cm and cm:FindFirstChild("Shrine")
			if shEv and shEv:IsA("BindableEvent") then
				pcall(function() shEv:Fire("close") end)
			end
			local shRem = getRemote("Shrine", "RemoteEvent")
			if shRem then
				pcall(function() shRem:FireServer("leave") end)
			end
		end
	end

	local function haltAllAutomation(statusMsg)
		stopChargingCe()
		leaveShrineIfOwned()
		dismountUnderneathIfNeeded()
		releaseActivePromptHold()
		resetInstaKillState()
		Movement.setFarmDriving(false)
		farm.lowHpRetreating = false
		farm.engagedTarget = nil
		farm.activePromptHoldTo = 0
		if statusMsg then
			Automation.status = statusMsg
		end
	end

	function Automation.onStaffPause()
		haltAllAutomation("Paused (Moderator in server)")
	end

	regCleanup(function()
		Automation.unlockingShrine = false
		haltAllAutomation("Unloaded")
		clearIkChams(true)
	end)

	farm.targetBlacklist = targetBlacklist
	farm.promptAttempts = promptAttempts
	farm.promptBlacklist = promptBlacklist
	farm.ikPending = ikPending
	farm.IK_COL_OWNED = IK_COL_OWNED
	farm.IK_COL_UNOWNED = IK_COL_UNOWNED
	farm.ikChamsPool = ikChamsPool
	farm.getIkChamSlot = getIkChamSlot
	farm.clearIkChams = clearIkChams
	farm.resetInstaKillState = resetInstaKillState
	farm.isFarmRunning = isFarmRunning
	farm.isPhoneJobsRequested = isPhoneJobsRequested
	farm.slotCooldownUntil = slotCooldownUntil
	farm.RaidHelper = RaidHelper
	farm.missionState = missionState
	farm.sustainState = sustainState
	farm.vouchState = vouchState
	farm.releaseActivePromptHold = releaseActivePromptHold
	farm.dismountUnderneathIfNeeded = dismountUnderneathIfNeeded
	farm.stopChargingCe = stopChargingCe
	farm.leaveShrineIfOwned = leaveShrineIfOwned
	farm.haltAllAutomation = haltAllAutomation
end
