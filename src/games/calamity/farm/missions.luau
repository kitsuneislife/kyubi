-- Runs each kind of mission.
-- Over 800 lines: moved verbatim by the split (ARC-5 exception).
return function(ctx)
	local farm = ctx.farm
	local Workspace = game:GetService("Workspace")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S
	local regTask = ctx.regTask
	local Automation = farm.Automation
	local GameAdapter = ctx.GameAdapter
	local Movement = ctx.Movement
	local present = farm.present
	local getRemote = farm.getRemote
	local myMissionRunId = farm.myMissionRunId
	local isFarmRunning = farm.isFarmRunning
	local missionState = farm.missionState
	local sustainState = farm.sustainState
	local releaseActivePromptHold = farm.releaseActivePromptHold
	local dismountUnderneathIfNeeded = farm.dismountUnderneathIfNeeded
	local stopChargingCe = farm.stopChargingCe
	local triggerPromptSafe = farm.triggerPromptSafe
	local isHostilePvETarget = farm.isHostilePvETarget
	local scanNearestEnemy = farm.scanNearestEnemy
	local engageEnemy = farm.engageEnemy
	local stepWaveRaids = farm.stepWaveRaids
	local MISSION_KIND_PRIORITY = farm.MISSION_KIND_PRIORITY
	local getActivePickupCar = farm.getActivePickupCar
	local reconcileMissionTransitState = farm.reconcileMissionTransitState
	local isInActiveMission = farm.isInActiveMission
	local resolveActiveMissionKit = farm.resolveActiveMissionKit
	local findMissionBossRoomPos = farm.findMissionBossRoomPos
	local findMissionPromptNear = farm.findMissionPromptNear
	local findForwardMissionDoor = farm.findForwardMissionDoor

	-- ========================================================================
	-- UNIFIED MISSION NAVIGATOR, FSM & OBJECTIVE HANDLERS (v3.1 Rework)
	-- Single door cooldown (18s), unified carry safe-lift, explicit FSM states,
	-- and centralized objective progress watchdog.
	-- ========================================================================
	local MISSION_CFG = {
		DOOR_COOLDOWN_SEC   = 18.0,
		ROUTE_MAX_AGE_SEC   = 18.0,
		FLOOR_DY_MAX        = 22.0,
		CARRY_SAFE_LIFT     = 24.0,
		CARRY_LIFT_MIN_DIST = 36.0,
		STUCK_STAGE1_SEC    = 5.5,
		STUCK_STAGE2_SEC    = 10.5,
		PROGRESS_DIST_DELTA = 2.5,
	}

	local MissionNav = {}

	function MissionNav.resetFsm(stateName, now)
		local f = missionState.fsm
		f.state = stateName or "IDLE"
		f.objKind = nil
		f.objKey = nil
		f.since = now or os.clock()
		f.lastProgress = f.since
		f.bestDist = math.huge
		f.stuckStage = 0
	end

	function MissionNav.trackFsm(stateName, objKind, objKey, dist, now)
		local f = missionState.fsm
		local keyChanged = (f.state ~= stateName) or (f.objKind ~= objKind) or (f.objKey ~= objKey)
		if keyChanged then
			f.state = stateName
			f.objKind = objKind
			f.objKey = objKey
			f.since = now
			f.lastProgress = now
			f.bestDist = dist or math.huge
			f.stuckStage = 0
			return 0
		end
		if dist and dist + MISSION_CFG.PROGRESS_DIST_DELTA < (f.bestDist or math.huge) then
			f.bestDist = dist
			f.lastProgress = now
			f.stuckStage = 0
			return 0
		end
		local stalled = now - (f.lastProgress or now)
		if stalled >= MISSION_CFG.STUCK_STAGE2_SEC then
			f.stuckStage = 2
		elseif stalled >= MISSION_CFG.STUCK_STAGE1_SEC then
			f.stuckStage = 1
		end
		return f.stuckStage
	end

	function MissionNav.travelTo(myChar, myHrp, destPos, dt, opts)
		dismountUnderneathIfNeeded(myChar, myHrp)
		Movement.setFarmDriving(true)
		local spd = (opts and opts.speed) or S.move.tweenSpeed
		local lift = (opts and opts.lift) or 0
		local yOff = (opts and opts.yOffset) or 2.0
		-- phone jobs never use the teleport travel mode: the server sends the character back and it looked like teleporting in place
		Movement.stepTowardPoint(myChar, myHrp, destPos + Vector3.new(0, yOff, 0), spd, dt, lift, nil, true)
	end

	function MissionNav.stopAndLand(myChar, myHrp, softLand)
		dismountUnderneathIfNeeded(myChar, myHrp)
		Movement.setFarmDriving(false)
		if softLand then
			Movement.armSoftLanding(0.5)
		end
	end

	function MissionNav.activateDoor(myChar, myHrp, doorPr, doorPos, dt, now, statusPrefix, speedOverride)
		if not doorPr or not doorPos then return false end
		local dDoor = (doorPos - myHrp.Position).Magnitude
		if dDoor > 6.0 then
			MissionNav.travelTo(myChar, myHrp, doorPos, dt, {
				speed = speedOverride or S.move.tweenSpeed,
				walk = speedOverride ~= nil,
				lift = 0,
				yOffset = 2.0,
			})
			Automation.status = ("%s (%dm)"):format(statusPrefix or "Heading to lift / door", math.floor(dDoor + 0.5))
			Automation.jobSummary = ("Job: Taking door/lift (%dm)"):format(math.floor(dDoor + 0.5))
			return true
		end
		MissionNav.stopAndLand(myChar, myHrp, false)
		if triggerPromptSafe(doorPr, now) then
			missionState.doorUseCooldown[doorPr] = now + MISSION_CFG.DOOR_COOLDOWN_SEC
			missionState.route = nil
		end
		Automation.status = "Using lift / door to enter next room..."
		Automation.jobSummary = "Job: Riding lift / entering room..."
		return true
	end

	local INVASION_RANGE = 1500 -- raid rings and world bosses in town have boss pins too, thousands of studs away
	function MissionNav.findInvasionBossPin()
		local _, root = GameAdapter.getLocalCharacter()
		if not farm.MissionMarkers or type(farm.MissionMarkers.Extra) ~= "table" then return nil, nil end
		for kEx, vEx in pairs(farm.MissionMarkers.Extra) do
			if kEx ~= "story_quest" and type(vEx) == "table"
				and (kEx == "invasion" or vEx.kind == "boss")
				and typeof(vEx.anchor) == "Vector3" and vEx.anchor.Magnitude >= 25
				and root and (vEx.anchor - root.Position).Magnitude <= INVASION_RANGE
			then
				return vEx.anchor, tostring(vEx.name or "Mission Boss")
			end
		end
		return nil, nil
	end

	-- With teleport the doors don't matter. The place lists every spot something can hide in, and the job
	-- says which zones belong to this stage, so visit those one by one until something shows itself
	local SWEEP_STAY_SEC = 1.4
	local function sweepMissionSpots(myChar, myHrp, dt, now)
		local kit, _, job = resolveActiveMissionKit()
		if not kit then return false end
		local stage = job and type(job.Stages) == "table" and job.Stages[missionState.stage]
		local zones = stage and type(stage.Zones) == "table" and stage.Zones or nil

		local sweep = missionState.sweep
		local key = tostring(missionState.jobId) .. ":" .. tostring(missionState.stage)
		if not sweep or sweep.key ~= key then
			sweep = { key = key, visited = {}, at = nil }
			missionState.sweep = sweep
		end

		local best, bestScore, total = nil, math.huge, 0
		for _, folderName in ipairs({ "Spots", "BossSpots" }) do
			local folder = kit:FindFirstChild(folderName)
			for _, part in ipairs(folder and folder:GetDescendants() or {}) do
				if part:IsA("BasePart") and (not zones or table.find(zones, part:GetAttribute("Zone"))) then
					total = total + 1
					if not sweep.visited[part] then
						local score = (part.Position - myHrp.Position).Magnitude + (folderName == "BossSpots" and 1e5 or 0)
						if part == sweep.spot then score = -1 end
						if score < bestScore then best, bestScore = part, score end
					end
				end
			end
		end
		if total == 0 then return false end
		if not best then
			table.clear(sweep.visited)
			return true
		end
		if sweep.spot ~= best then sweep.spot, sweep.at = best, nil end

		local dist = (best.Position - myHrp.Position).Magnitude
		if dist > 8 then
			MissionNav.travelTo(myChar, myHrp, best.Position, dt, { lift = 0, yOffset = 2.5 })
		else
			MissionNav.stopAndLand(myChar, myHrp, true)
			sweep.at = sweep.at or now
			if (now - farm.lastSenseAt) >= 3.0 then
				farm.lastSenseAt = now
				GameAdapter.tapAction("CursedSense")
			end
			if now - sweep.at >= SWEEP_STAY_SEC then sweep.visited[best] = true end
		end
		Automation.activeTask = "Phone Jobs"
		Automation.status = "Searching hiding spots"
		Automation.jobSummary = "Job: Searching " .. tostring(stage and stage.Name or "the area")
		return true
	end

	-- Navigate to and activate a Mission Door / Freight Elevator when server Route.Via requires room transition
	local function stepMissionRouteDoor(myChar, myHrp, dt, now)
		if S.move.travelMode == "Teleport" then return false end
		-- Never abandon a live curse/boss on our current floor to ride a lift/door (prevents Main City/Undercity lift ping-pong)
		local floorFoe, floorHrp = scanNearestEnemy(myChar, myHrp.Position, 180, false, now)
		if floorFoe and floorHrp and math.abs(floorHrp.Position.Y - myHrp.Position.Y) <= MISSION_CFG.FLOOR_DY_MAX then
			return false
		end

		local route = missionState.route
		local viaFromMarkers = false
		if (not route or not route.ok or not route.via or (now - (route.at or 0)) > MISSION_CFG.ROUTE_MAX_AGE_SEC)
			and farm.MissionMarkers and type(farm.MissionMarkers.State) == "function"
		then
			local okS, st = pcall(farm.MissionMarkers.State)
			if okS and type(st) == "table" and type(st.route) == "table" and st.route.ok and st.route.via then
				route = { ok = true, via = st.route.via, points = nil, at = now }
				viaFromMarkers = true
			end
		end
		if not route or not route.ok or not route.via then return false end
		if not viaFromMarkers and (now - (route.at or 0)) > MISSION_CFG.ROUTE_MAX_AGE_SEC then return false end

		local doorPos = nil
		if typeof(route.via) == "Vector3" then
			doorPos = route.via
		else
			local kit, placeFolder = resolveActiveMissionKit()
			local doors = kit and kit:FindFirstChild("Doors")
			if doors and type(route.via) == "string" then
				local namedDoor = doors:FindFirstChild(route.via)
				if namedDoor then
					doorPos = Movement.getModelPos(namedDoor)
				end
			end
			if not doorPos and type(route.points) == "table" and #route.points > 0 then
				local lastPt = route.points[#route.points]
				if typeof(lastPt) == "Vector3" then
					doorPos = lastPt
				end
			end
			if not doorPos then
				local _, fwdPos = findForwardMissionDoor(kit, placeFolder, myHrp.Position, nil)
				doorPos = fwdPos
			end
		end
		if not doorPos then return false end

		local dist = (doorPos - myHrp.Position).Magnitude
		if dist > 6.0 then
			MissionNav.travelTo(myChar, myHrp, doorPos, dt, { lift = 0, yOffset = 2.0 })
			Automation.status = ("Heading to lift / door (%dm)"):format(math.floor(dist + 0.5))
			Automation.jobSummary = ("Job: Taking door/lift (%dm)"):format(math.floor(dist + 0.5))
			return true
		end

		local pr = findMissionPromptNear(nil, doorPos, 20)
		if not pr then
			local kit, placeFolder = resolveActiveMissionKit()
			pr = findForwardMissionDoor(kit, placeFolder, myHrp.Position, doorPos)
		end
		if pr then
			return MissionNav.activateDoor(myChar, myHrp, pr, doorPos, dt, now, "Heading to lift / door")
		end
		return false
	end

	local function collectMissionTargets(myPos)
		local merged = {}
		local function addEntry(kind, name, sub, pos, model, sense, tracked, own)
			if typeof(pos) ~= "Vector3" then return end
			-- Deduplicate entries pointing to the same spot & kind
			for _, ex in ipairs(merged) do
				if ex.kind == kind and (ex.pos - pos).Magnitude < 4.5 then
					if model and not ex.model then ex.model = model end
					if sense then ex.sense = true end
					if tracked then ex.tracked = true end
					return
				end
			end
			merged[#merged + 1] = {
				kind    = kind,
				name    = tostring(name or kind),
				sub     = tostring(sub or ""),
				pos     = pos,
				model   = model,
				sense   = (sense == true),
				tracked = (tracked == true),
				own     = (own ~= false),
				dist    = (pos - myPos).Magnitude,
			}
		end

		-- 1. Raw server pins from MissionEvent (includes hidden pin.Sense == true pins & live Model refs!)
		local okSrv, srvNow = pcall(Workspace.GetServerTimeNow, Workspace)
		if not okSrv then srvNow = os.time() end
		for _, pin in ipairs(missionState.rawPins or {}) do
			if type(pin) == "table" and type(pin.Kind) == "string" then
				local expired = (type(pin.Since) == "number" and type(pin.For) == "number" and (srvNow - pin.Since) > pin.For)
				if not expired then
					local mdl = (typeof(pin.Model) == "Instance" and pin.Model.Parent and pin.Model:IsA("Model")) and pin.Model or nil
					local pPos = (mdl and Movement.getModelPos(mdl)) or (typeof(pin.At) == "Vector3" and pin.At) or nil
					addEntry(pin.Kind, pin.Name, pin.Sub, pPos, mdl, pin.Sense == true, false, true)
				end
			end
		end

		-- 2. Live computed targets from MissionMarkers.State().targets (includes `onward` veil crossings & tracked pin!)
		if farm.MissionMarkers and type(farm.MissionMarkers.State) == "function" then
			local okSt, st = pcall(farm.MissionMarkers.State)
			if okSt and type(st) == "table" and st.on == true and type(st.targets) == "table" then
				missionState.active = true
				missionState.phase = tostring(st.phase or missionState.phase)
				missionState.stage = tonumber(st.stage) or missionState.stage
				for _, t in ipairs(st.targets) do
					if type(t) == "table" and t.own == true and typeof(t.at) == "Vector3" then
						addEntry(tostring(t.kind or "onward"), t.name, t.sub, t.at, nil, false, t.tracked == true, true)
					end
				end
			end
		end

		-- 3. CrowdFight disguised Curse User detection (Missions.luau:1214 -> Disguised == true in World.Entities)
		local world = Workspace:FindFirstChild("World")
		local ents = world and world:FindFirstChild("Entities")
		if ents and missionState.active then
			for _, m in ipairs(ents:GetChildren()) do
				if m:IsA("Model") and m:GetAttribute("Disguised") == true and m:GetAttribute("Died") ~= true then
					local p = Movement.getModelPos(m)
					if p then
						addEntry("presence", "Masked Curse User", "Sense (J) to expose", p, m, true, true, true)
					end
				end
			end
		end

		return merged
	end

	local function stepPickupCar(myChar, myHrp, dt, now)
		local car = getActivePickupCar()
		if not car then return false end

		Automation.activeTask = "Phone Jobs"
		dismountUnderneathIfNeeded(myChar, myHrp)

		if car.boardAt ~= nil then
			Movement.setFarmDriving(false)
			Automation.status = "Boarding ride to mission..."
			Automation.jobSummary = "Ride: Boarding & departing..."
			return true
		end

		local parkPos = (car.pin and typeof(car.pin.base) == "Vector3" and car.pin.base)
			or (car.plan and typeof(car.plan.Park) == "CFrame" and car.plan.Park.Position)
		if not parkPos then return false end

		local dist = (parkPos - myHrp.Position).Magnitude
		if dist > 4.8 then
			Movement.setFarmDriving(true)
			local lift = (dist > 36) and 20 or 0
			Movement.stepTowardPoint(myChar, myHrp, parkPos + Vector3.new(0, 2.2, 0), S.move.tweenSpeed, dt, lift)
			Automation.status = ("Walking to pickup car (%dm)"):format(math.floor(dist + 0.5))
			Automation.jobSummary = ("Pickup car %dm away"):format(math.floor(dist + 0.5))
			return true
		end

		-- Stand cleanly on the ground inside PickupZone so the server fires PickupEvent("Board") & teleports us!
		Movement.setFarmDriving(false)
		Movement.armSoftLanding(0.5)
		Automation.status = "Standing in pickup circle, departing"
		Automation.jobSummary = "Inside pickup circle, waiting"
		return true
	end

	-- Handler 0: No visible pins while inside an active mission -> floor combat -> roaming boss -> door/lift -> boss room -> sense
	local function handleMissionScanFallback(myChar, myHrp, dt, now)
		MissionNav.trackFsm("SCAN_FALLBACK", "NONE", "scan", nil, now)

		-- 1. Prioritize same-floor curse first (260st, |dy| <= 22), then wide Veil-filtered mission scan (1000st)
		local foe, fHrp, fHp, fMax = scanNearestEnemy(myChar, myHrp.Position, 260, false, now)
		if foe and fHrp and math.abs(fHrp.Position.Y - myHrp.Position.Y) > MISSION_CFG.FLOOR_DY_MAX then
			foe = nil
		end
		if not foe then
			foe, fHrp, fHp, fMax = scanNearestEnemy(myChar, myHrp.Position, 1000, false, now)
		end
		if foe and fHrp then
			Automation.activeTask = "Phone Jobs"
			Automation.jobSummary = "Job: Clearing area curses"
			return engageEnemy(myChar, myHrp, foe, fHrp, fHp, fMax, dt, now)
		end

		-- 2. Track roaming Curse User / Invasion boss pins in MissionMarkers.Extra (e.g. Natsu Ogura)
		local invPos, invName = MissionNav.findInvasionBossPin()
		if invPos then
			local dInv = (invPos - myHrp.Position).Magnitude
			if dInv > 8.0 then
				MissionNav.travelTo(myChar, myHrp, invPos, dt, { lift = 16, yOffset = 2.5 })
				Automation.activeTask = "Phone Jobs"
				Automation.status = ("Chasing %s (%dm)"):format(invName, math.floor(dInv + 0.5))
				Automation.jobSummary = ("Job: Chasing %s (%dm)"):format(invName, math.floor(dInv + 0.5))
				return true
			end
		end

		if S.move.travelMode == "Teleport" and sweepMissionSpots(myChar, myHrp, dt, now) then return true end

		-- 3. Forward MissionKit Door/Lift OR enter BossSpots room to wake the Final Boss
		local kit, placeFolder = resolveActiveMissionKit()
		local bossRoomPos = findMissionBossRoomPos(kit)
		local doorPr, doorPos = findForwardMissionDoor(kit, placeFolder, myHrp.Position, nil)
		if doorPr and doorPos and (not bossRoomPos or (bossRoomPos - myHrp.Position).Magnitude > 55) then
			Automation.activeTask = "Phone Jobs"
			return MissionNav.activateDoor(myChar, myHrp, doorPr, doorPos, dt, now, "Heading to lift / boss door")
		end

		if bossRoomPos then
			local dBoss = (bossRoomPos - myHrp.Position).Magnitude
			if dBoss > 5.0 then
				MissionNav.travelTo(myChar, myHrp, bossRoomPos, dt, { lift = 0, yOffset = 1.8 })
				Automation.activeTask = "Phone Jobs"
				Automation.status = ("Entering final boss room (%dm)"):format(math.floor(dBoss + 0.5))
				Automation.jobSummary = ("Job: Entering boss room (%dm)"):format(math.floor(dBoss + 0.5))
				return true
			end
			MissionNav.stopAndLand(myChar, myHrp, true)
			if (now - farm.lastSenseAt) >= 3.5 then
				farm.lastSenseAt = now
				GameAdapter.tapAction("CursedSense")
			end
			Automation.activeTask = "Phone Jobs"
			Automation.status = "Triggering final boss"
			Automation.jobSummary = "Triggering final boss"
			return true
		end

		if (now - farm.lastSenseAt) >= 4.0 then
			farm.lastSenseAt = now
			GameAdapter.tapAction("CursedSense")
		end
		MissionNav.stopAndLand(myChar, myHrp, false)
		Automation.activeTask = "Phone Jobs"
		Automation.status = "Scanning mission area (Cursed Sense)..."
		Automation.jobSummary = "Job: Scanning area for objective..."
		return true
	end

	-- Handler A: Carrying item/body -> fly cleanly over obstacles (lift=24 when >36st) straight to exit van
	local function handleMissionCarryExtract(myChar, myHrp, target, dist, dt, now)
		MissionNav.trackFsm("OBJECTIVE", "CARRY_EXTRACT", "exit:" .. target.name, dist, now)
		if dist > 5.2 then
			local lift = (dist > MISSION_CFG.CARRY_LIFT_MIN_DIST) and MISSION_CFG.CARRY_SAFE_LIFT or 0
			MissionNav.travelTo(myChar, myHrp, target.pos, dt, { lift = lift, yOffset = 2.2 })
			Automation.status = ("Delivering to van/exit (%dm)"):format(math.floor(dist + 0.5))
			return true
		end
		MissionNav.stopAndLand(myChar, myHrp, true)
		local pr = findMissionPromptNear(target.model, target.pos, 14) or findMissionPromptNear(target.model, target.pos, 32)
		if pr then triggerPromptSafe(pr, now) end
		Automation.status = "Delivering objective at exit..."
		return true
	end

	-- Handler B: Hidden / Masked / Presence target -> approach & tap CursedSense (J)
	local function handleMissionSenseHidden(myChar, myHrp, target, dist, dt, now)
		MissionNav.trackFsm("OBJECTIVE", "SENSE_HIDDEN", target.kind .. ":" .. target.name, dist, now)
		local foe, fHrp, fHp, fMax = scanNearestEnemy(myChar, target.pos, 60, false, now)
		if foe and fHrp then return engageEnemy(myChar, myHrp, foe, fHrp, fHp, fMax, dt, now) end
		if dist > 14.0 then
			MissionNav.travelTo(myChar, myHrp, target.pos, dt, { lift = 0, yOffset = 2.4 })
			Automation.status = ("Approaching signal: %s (%dm)"):format(target.name, math.floor(dist + 0.5))
			return true
		end
		MissionNav.stopAndLand(myChar, myHrp, false)
		if LocalPlayer:GetAttribute("CursedSensing") ~= true and (now - farm.lastSenseAt) >= 2.2 then
			farm.lastSenseAt = now
			GameAdapter.tapAction("CursedSense")
		end
		local pr = findMissionPromptNear(target.model, target.pos, 16)
		if pr then triggerPromptSafe(pr, now) end
		Automation.status = "Sensing hidden target: " .. target.name
		return true
	end

	-- Handler C: Combat & Boss Wake objectives (`boss`, `curse`, `vengeful`, `seen`)
	local function handleMissionCombatObjective(myChar, myHrp, target, dist, dt, now)
		local kind = target.kind
		local tPos = target.pos
		if target.model and target.model.Parent then
			local okT, tHrp, tHp, tMax = isHostilePvETarget(target.model, myChar, false, now)
			if okT and tHrp then
				missionState.bossSpotArrived = 0
				MissionNav.trackFsm("OBJECTIVE", "COMBAT", kind .. ":" .. target.name, (tHrp.Position - myHrp.Position).Magnitude, now)
				return engageEnemy(myChar, myHrp, target.model, tHrp, tHp, tMax, dt, now)
			end
		end
		local foe, fHrp, fHp, fMax = scanNearestEnemy(myChar, tPos, 110, false, now)
		if foe and fHrp then
			missionState.bossSpotArrived = 0
			MissionNav.trackFsm("OBJECTIVE", "COMBAT", kind .. ":" .. target.name, (fHrp.Position - myHrp.Position).Magnitude, now)
			return engageEnemy(myChar, myHrp, foe, fHrp, fHp, fMax, dt, now)
		end

		local stuckStage = MissionNav.trackFsm("OBJECTIVE", "BOSS_WAKE", kind .. ":" .. target.name, dist, now)
		if kind == "boss" then
			-- If stalled waking a boss, check roaming invasion pin before staying glued to static pin
			if stuckStage >= 1 then
				local invPos, invName = MissionNav.findInvasionBossPin()
				if invPos and (invPos - myHrp.Position).Magnitude > 10.0 then
					MissionNav.travelTo(myChar, myHrp, invPos, dt, { lift = 16, yOffset = 2.5 })
					Automation.status = ("Chasing %s (%dm)"):format(invName, math.floor((invPos - myHrp.Position).Magnitude + 0.5))
					return true
				end
			end
			if S.move.travelMode ~= "Teleport" and (dist > 40.0 or stuckStage >= 1) then
				local kit, placeFolder = resolveActiveMissionKit()
				local doorPr, doorPos = findForwardMissionDoor(kit, placeFolder, myHrp.Position, nil)
				if doorPr and doorPos and ((doorPos - myHrp.Position).Magnitude < dist or stuckStage >= 1) then
					return MissionNav.activateDoor(myChar, myHrp, doorPr, doorPos, dt, now, "Taking lift / door to boss")
				end
			end
		end

		local enterDist = (kind == "boss") and 4.5 or 7.5
		if dist > enterDist then
			MissionNav.travelTo(myChar, myHrp, tPos, dt, { lift = 0, yOffset = 1.8 })
			Automation.status = (kind == "boss")
				and ("Entering boss room (%dm)"):format(math.floor(dist + 0.5))
				or ("Hunting %s (%dm)"):format(target.name, math.floor(dist + 0.5))
			return true
		end

		-- Touch down on the Boss/Room floor so server room-entry trigger activates the Boss
		MissionNav.stopAndLand(myChar, myHrp, true)
		local nearDoor = findMissionPromptNear(target.model, tPos, 18)
		if nearDoor then
			if triggerPromptSafe(nearDoor, now) and nearDoor.Name == "Door" then
				missionState.doorUseCooldown[nearDoor] = now + MISSION_CFG.DOOR_COOLDOWN_SEC
				missionState.route = nil
			end
		end
		if (now - farm.lastSenseAt) >= 3.0 then
			farm.lastSenseAt = now
			GameAdapter.tapAction("CursedSense")
		end
		if kind == "boss" then
			if missionState.bossSpotArrived == 0 then
				missionState.bossSpotArrived = now
			elseif (now - missionState.bossSpotArrived) >= 2.8 then
				local kit = resolveActiveMissionKit()
				local spotPos = findMissionBossRoomPos(kit)
				if spotPos and (spotPos - myHrp.Position).Magnitude > 6.0 then
					MissionNav.travelTo(myChar, myHrp, spotPos, dt, { lift = 0, yOffset = 1.8 })
					Automation.status = "Stepping into boss arena center..."
					return true
				end
			end
		end
		Automation.status = (kind == "boss")
			and "Triggering final boss..."
			or ("Searching for " .. target.name .. "...")
		return true
	end

	-- Handler D1: Escort Ally detection, protection, revive (`EscortUp`), and PathfindingService guidance
	local function detectMissionEscort(myHrp, targets)
		local escortAlly, escortModel = nil, nil
		local myRun = myMissionRunId()
		local world = Workspace:FindFirstChild("World")
		local ents = world and world:FindFirstChild("Entities")
		if ents then
			for _, m in ipairs(ents:GetChildren()) do
				if m:IsA("Model") and (
					m:GetAttribute("MissionEscort") == myRun
					or m:GetAttribute("Faction") == "Ally"
					or m:GetAttribute("EscortKind") ~= nil
					or m:GetAttribute("Ally") == true
					or m:GetAttribute("Escort") == true
					or m:GetAttribute("EscortOf") == myRun
				) then
					escortModel = m
					local p = Movement.getModelPos(m)
					if p then
						escortAlly = { kind = "ally", pos = p, model = m, dist = (p - myHrp.Position).Magnitude }
					end
					break
				end
			end
		end
		if not escortAlly then
			for _, tOther in ipairs(targets) do
				if tOther.kind == "ally" or tOther.kind == "help" then
					escortAlly = tOther
					if tOther.model then escortModel = tOther.model end
					break
				end
			end
		end
		local escortUpPrompt = nil
		if escortModel and escortModel.Parent then
			for _, d in ipairs(escortModel:GetDescendants()) do
				if d:IsA("ProximityPrompt") and d.Enabled and (d.Name == "EscortUp" or d:GetAttribute("MissionPrompt") == true) then
					escortUpPrompt = d
					break
				end
			end
		end
		return escortAlly, escortUpPrompt
	end

	local ESCORT = {
		LEG         = 150, -- studs planned at once
		LEG_SEC     = 12,
		SPEED       = 38,  -- allies run at up to 46 (Escort.Follow.RunMost)
		GAP_WAIT    = 42,
		GAP_OK      = 22,
		GAP_FETCH   = 90,
		WAIT_SEC    = 8,
	}

	-- Ground point one leg closer to the exit; every failed path turns it a little
	local escortRay = RaycastParams.new()
	escortRay.FilterType = Enum.RaycastFilterType.Exclude
	local function escortLegGoal(myChar, from, exit, fails)
		local flat = (exit - from) * Vector3.new(1, 0, 1)
		if flat.Magnitude <= ESCORT.LEG then return exit end
		local turn = ({ 0, 30, -30, 60, -60 })[fails + 1]
		local goal = from + CFrame.Angles(0, math.rad(turn), 0):VectorToWorldSpace(flat.Unit) * ESCORT.LEG
		escortRay.FilterDescendantsInstances = { myChar, Workspace:FindFirstChild("World") }
		local hit = Workspace:Raycast(goal + Vector3.new(0, 200, 0), Vector3.new(0, -500, 0), escortRay)
		return hit and hit.Position or goal
	end

	local function handleMissionEscort(myChar, myHrp, target, dist, escortAlly, escortUpPrompt, dt, now)
		local kind = target.kind
		local tPos = target.pos
		MissionNav.trackFsm("OBJECTIVE", "ESCORT_ALLY", kind .. ":" .. target.name, dist, now)

		-- 1. Clear only enemies genuinely threatening the ally or blocking our floor (|dy| <= 14)
		local allyNeedsUp = (kind == "help" or escortUpPrompt ~= nil)
		local allyScanR = allyNeedsUp and 26 or 32
		local allyFoe, afHrp, afHp, afMax = scanNearestEnemy(myChar, escortAlly.pos, allyScanR, false, now)
		if allyFoe and afHrp and math.abs(afHrp.Position.Y - escortAlly.pos.Y) > 14 then
			allyFoe = nil
		end
		if not allyFoe and not allyNeedsUp then
			allyFoe, afHrp, afHp, afMax = scanNearestEnemy(myChar, myHrp.Position, 24, false, now)
			if allyFoe and afHrp and math.abs(afHrp.Position.Y - myHrp.Position.Y) > 14 then
				allyFoe = nil
			end
		end
		if allyFoe and afHrp then
			Automation.jobSummary = "Escort: clearing nearby threat"
			return true, engageEnemy(myChar, myHrp, allyFoe, afHrp, afHp, afMax, dt, now)
		end

		-- 2. Revive / get ally up (`EscortUp` / `HelpHold`)
		if escortUpPrompt then
			local upPos = Movement.getModelPos(escortUpPrompt.Parent) or escortAlly.pos
			local upDist = (upPos - myHrp.Position).Magnitude
			if upDist > 4.2 then
				MissionNav.travelTo(myChar, myHrp, upPos, dt, { lift = 0, yOffset = 2.0 })
				Automation.status = ("Helping ally get up (%dm)"):format(math.floor(upDist + 0.5))
				return true, true
			end
			MissionNav.stopAndLand(myChar, myHrp, true)
			triggerPromptSafe(escortUpPrompt, now)
			Automation.status = "Getting ally back up..."
			return true, true
		end

		-- 3. Smooth Ground Pathfinding Escort Guidance when leading ally to exit
		if kind ~= "exit" then
			return false, false
		end

		dismountUnderneathIfNeeded(myChar, myHrp)
		local ep = missionState.escortPath
		local gap = escortAlly.dist

		if dist <= 9.5 then
			MissionNav.stopAndLand(myChar, myHrp, true)
			Automation.status = ("At exit, waiting for ally (%dm)"):format(math.floor(gap + 0.5))
			Automation.jobSummary = "Escort: waiting at exit"
			return true, true
		end

		-- The ally runs after us but is never pulled along, so wait when they drop back and fetch them if that takes long
		ep.waiting = gap > (ep.waiting and ESCORT.GAP_OK or ESCORT.GAP_WAIT)
		if ep.waiting then
			ep.waitSince = ep.waitSince or now
			if gap > ESCORT.GAP_FETCH or now - ep.waitSince > ESCORT.WAIT_SEC then
				ep.wps = nil
				MissionNav.travelTo(myChar, myHrp, escortAlly.pos, dt, { lift = 0, yOffset = 2.2 })
				Automation.status = ("Going back for the ally (%dm)"):format(math.floor(gap + 0.5))
			else
				MissionNav.stopAndLand(myChar, myHrp, true)
				Automation.status = ("Waiting for the ally (%dm)"):format(math.floor(gap + 0.5))
			end
			Automation.jobSummary = ("Escort: ally %dm behind"):format(math.floor(gap + 0.5))
			return true, true
		end
		ep.waitSince = nil

		-- Plan one leg at a time: a path across the whole map fails
		if not ep.computing and (not ep.wps or ep.idx > #ep.wps or now - ep.at > ESCORT.LEG_SEC) then
			ep.computing = true
			ep.at = now
			local from, to = myHrp.Position, escortLegGoal(myChar, myHrp.Position, tPos, ep.fails or 0)
			regTask(task.spawn(function()
				local path = game:GetService("PathfindingService"):CreatePath({
					AgentRadius = 2.5, AgentHeight = 5.0, AgentCanJump = true, WaypointSpacing = 10,
				})
				local okP = pcall(path.ComputeAsync, path, from, to)
				if okP and path.Status == Enum.PathStatus.Success then
					ep.wps, ep.idx, ep.fails = path:GetWaypoints(), 2, 0
				else
					ep.wps, ep.idx = { { Position = from }, { Position = to } }, 2
					ep.fails = ((ep.fails or 0) + 1) % 5 -- try another direction next time
				end
				ep.computing = false
			end))
		end

		while ep.wps and ep.wps[ep.idx] and ((ep.wps[ep.idx].Position - myHrp.Position) * Vector3.new(1, 0, 1)).Magnitude <= 4.5 do
			ep.idx = ep.idx + 1
		end
		local waypoint = ep.wps and ep.wps[ep.idx]
		if waypoint then
			MissionNav.travelTo(myChar, myHrp, waypoint.Position, dt, { speed = ESCORT.SPEED, lift = 0, yOffset = 3.0, walk = true })
		else
			MissionNav.stopAndLand(myChar, myHrp, false)
		end
		Automation.status = ("Leading the ally to the exit (%dm)"):format(math.floor(dist + 0.5))
		Automation.jobSummary = ("Escort: %dm to go, ally %dm behind"):format(math.floor(dist + 0.5), math.floor(gap + 0.5))
		return true, true
	end

	-- Handler D2: Generic interactive objectives (`help`, `body`, `item`, `ally`, `clue`, `search`, `talk`, `onward`, `exit`)
	local function handleMissionInteract(myChar, myHrp, target, carrying, dt, now)
		local kind = target.kind
		local tPos = target.pos
		local pr = findMissionPromptNear(target.model, tPos, 24) or findMissionPromptNear(target.model, tPos, 55)
		local prPos = (pr and Movement.getModelPos(pr.Parent)) or tPos
		local prHold = (pr and tonumber(pr.HoldDuration)) or 0

		-- Clear close attackers before Hold-E interactions (`Seal it`, `BodyLift`, `ItemPrompt`)
		if not carrying and kind ~= "help" then
			local clearRadius = (prHold > 0.15 or kind == "item" or kind == "body") and 52 or 22
			local clearAnchor = (prHold > 0.15) and prPos or myHrp.Position
			local closeFoe, cfHrp, cfHp, cfMax = scanNearestEnemy(myChar, clearAnchor, clearRadius, false, now)
			if closeFoe and cfHrp then
				return engageEnemy(myChar, myHrp, closeFoe, cfHrp, cfHp, cfMax, dt, now)
			end
		end

		local goalPos = (pr and prPos) or tPos
		local goalDist = (goalPos - myHrp.Position).Magnitude
		local stuckStage = MissionNav.trackFsm("OBJECTIVE", "INTERACT", kind .. ":" .. target.name, goalDist, now)

		-- Stuck watchdog escalation: if no prompt & stalled >= 5.5s, re-sense & check forward door/lift
		if not pr and stuckStage >= 1 then
			if (now - farm.lastSenseAt) >= 3.0 then
				farm.lastSenseAt = now
				GameAdapter.tapAction("CursedSense")
			end
			if stuckStage >= 2 then
				local kit, placeFolder = resolveActiveMissionKit()
				local doorPr, doorPos = findForwardMissionDoor(kit, placeFolder, myHrp.Position, nil)
				if doorPr and doorPos then
					return MissionNav.activateDoor(myChar, myHrp, doorPr, doorPos, dt, now, "Stuck recovery: taking door")
				end
			end
		end

		local maxReach = pr and math.min((tonumber(pr.MaxActivationDistance) or 8) - 2.0, 4.2)
			or ((kind == "onward" or kind == "exit") and 4.5 or 5.5)
		local arriveDist = math.max(maxReach, 3.2)

		if goalDist > arriveDist then
			local travelSpd = (kind == "exit" and not carrying) and math.min(S.move.tweenSpeed, 44) or S.move.tweenSpeed
			local travelLift = (carrying and goalDist > MISSION_CFG.CARRY_LIFT_MIN_DIST) and MISSION_CFG.CARRY_SAFE_LIFT or 0
			MissionNav.travelTo(myChar, myHrp, goalPos, dt, { speed = travelSpd, lift = travelLift, yOffset = 2.0 })
			Automation.status = ("Mission: %s (%dm)"):format(target.name, math.floor(goalDist + 0.5))
			return true
		end

		MissionNav.stopAndLand(myChar, myHrp, kind == "onward" or kind == "exit" or prHold > 0.15)
		if not pr then
			pr = findMissionPromptNear(target.model, tPos, 24) or findMissionPromptNear(target.model, tPos, 55)
		end
		if pr then
			if triggerPromptSafe(pr, now) and pr.Name == "Door" then
				missionState.doorUseCooldown[pr] = now + MISSION_CFG.DOOR_COOLDOWN_SEC
				missionState.route = nil
			end
			Automation.status = (prHold > 0.15)
				and ("Holding %s (%ds)..."):format(tostring(pr.ActionText or target.name), math.ceil(prHold))
				or ("Interacting: " .. target.name)
			return true
		end

		if (kind == "body" or kind == "item" or kind == "ally") and not carrying then
			GameAdapter.tapAction("Carry")
		end
		Automation.status = "Completing objective: " .. target.name
		return true
	end

	-- Explicit FSM Dispatcher for Active Phone Missions
	local function stepActiveMission(myChar, myHrp, dt, now)
		reconcileMissionTransitState(now)

		-- Gate 1: Transit / MissionCover
		if LocalPlayer:GetAttribute("MissionCover") == true or missionState.traveling then
			MissionNav.trackFsm("TRANSIT", nil, missionState.returning and "return" or "depart", nil, now)
			releaseActivePromptHold()
			MissionNav.stopAndLand(myChar, myHrp, false)
			Automation.activeTask = "Phone Jobs"
			Automation.status = missionState.returning and "Returning from mission..." or "Riding to mission site..."
			Automation.jobSummary = missionState.returning and "In transit back to town..." or "In transit to mission..."
			return true
		end

		-- Gate 2: Job Complete Pending Return
		if missionState.completePending then
			MissionNav.trackFsm("COMPLETE", nil, "complete", nil, now)
			releaseActivePromptHold()
			MissionNav.stopAndLand(myChar, myHrp, false)
			Automation.activeTask = "Phone Jobs"
			Automation.status = "Job complete, riding back"
			Automation.jobSummary = "Job complete, returning"
			return true
		end

		-- Gate 3: Door / Elevator Fade Transition
		if now < (missionState.doorFadeUntil or 0) then
			MissionNav.trackFsm("DOOR_FADE", nil, "door_fade", nil, now)
			releaseActivePromptHold()
			MissionNav.stopAndLand(myChar, myHrp, false)
			Automation.activeTask = "Phone Jobs"
			Automation.status = "Using lift / door transition..."
			Automation.jobSummary = "Job: Entering next area..."
			return true
		end

		-- Gate 4: Active Hold-E Prompt Lock
		if now < farm.activePromptHoldTo then
			local hpPr = missionState.activeHoldPrompt
			if Automation.shouldYieldToDefense(now) or (hpPr and (not hpPr.Parent or not hpPr.Enabled)) then
				releaseActivePromptHold()
			else
				MissionNav.trackFsm("HOLD_PROMPT", nil, "hold", nil, now)
				Movement.setFarmDriving(false)
				Automation.activeTask = "Phone Jobs"
				Automation.status = "Holding mission interaction..."
				return true
			end
		end

		-- Gate 5: Server Route.Via Door / Freight Elevator
		if stepMissionRouteDoor(myChar, myHrp, dt, now) then
			MissionNav.trackFsm("ROUTE_DOOR", nil, "route_via", nil, now)
			Automation.activeTask = "Phone Jobs"
			return true
		end

		-- Gate 6: Collect & Prioritize Authoritative Mission Targets
		local targets = collectMissionTargets(myHrp.Position)
		if #targets == 0 then
			if not isInActiveMission() then
				MissionNav.resetFsm("IDLE", now)
				return false
			end
			return handleMissionScanFallback(myChar, myHrp, dt, now)
		end

		Automation.activeTask = "Phone Jobs"
		local carrying = (myChar:GetAttribute("CarryBox") ~= nil)
			or (myChar:GetAttribute("MissionItem") ~= nil)
			or (myChar:GetAttribute("Carrying") ~= nil)
		-- The van stays marked after the body was dropped on the way, so the body comes first again
		local bodyDropped = false
		for _, t in ipairs(targets) do
			if t.kind == "body" and t.own and not carrying then bodyDropped = true end
		end

		table.sort(targets, function(a, b)
			local pa = MISSION_KIND_PRIORITY[a.kind] or 10
			local pb = MISSION_KIND_PRIORITY[b.kind] or 10
			if carrying then
				if a.kind == "exit" then pa = 0 end
				if b.kind == "exit" then pb = 0 end
			elseif bodyDropped then
				if a.kind == "exit" then pa = 99 end
				if b.kind == "exit" then pb = 99 end
			end
			if pa ~= pb then return pa < pb end
			if a.tracked ~= b.tracked then return a.tracked end
			return a.dist < b.dist
		end)

		local target = targets[1]
		local kind = target.kind
		local dist = (target.pos - myHrp.Position).Magnitude
		Automation.jobSummary = ("%s (%dm)"):format(target.name, math.floor(dist + 0.5))

		if carrying and kind == "exit" then
			return handleMissionCarryExtract(myChar, myHrp, target, dist, dt, now)
		end
		if kind == "presence" or target.sense then
			return handleMissionSenseHidden(myChar, myHrp, target, dist, dt, now)
		end
		if kind == "boss" or kind == "curse" or kind == "vengeful" or kind == "seen" then
			return handleMissionCombatObjective(myChar, myHrp, target, dist, dt, now)
		end

		if not carrying then
			local escortAlly, escortUpPrompt = detectMissionEscort(myHrp, targets)
			if escortAlly then
				local handled, res = handleMissionEscort(myChar, myHrp, target, dist, escortAlly, escortUpPrompt, dt, now)
				if handled then return res end
			end
		end

		return handleMissionInteract(myChar, myHrp, target, carrying, dt, now)
	end

	local function stepPhoneJobs(myChar, myHrp, dt, now, allowWaitingFallback)
		-- 1. Waiting / boarding MissionPickup car takes absolute priority!
		if stepPickupCar(myChar, myHrp, dt, now) then
			MissionNav.trackFsm("PICKUP_CAR", nil, "pickup", nil, now)
			return true
		end

		-- 2. Active mission (transit, objectives, dialogue, extraction)
		if isInActiveMission() then
			return stepActiveMission(myChar, myHrp, dt, now)
		end

		-- 3. Phone ringing / talking right now -> yield briefly while CallAction answers
		local callState = LocalPlayer:GetAttribute("MissionCall")
		if callState == "ringing" or callState == "talking" then
			MissionNav.trackFsm("RINGING", nil, tostring(callState), nil, now)
			MissionNav.stopAndLand(myChar, myHrp, false)
			Automation.activeTask = "Phone Jobs"
			Automation.status = (callState == "ringing") and "Answering Ijichi's call..." or "Listening to job briefing..."
			Automation.jobSummary = "Phone: " .. tostring(callState)
			return true
		end

		-- 4. Clock in on Jujutsu Tech phone app so Ijichi dispatches a job (Phone.luau)
		local realPhoneState = tostring(LocalPlayer:GetAttribute("PhoneState") or missionState.phoneState or "off")
		local phoneNote = tostring(missionState.phoneNote or "")
		if realPhoneState == "off" and phoneNote:lower():find("vouch", 1, true) then
			MissionNav.resetFsm("IDLE", now)
			Automation.jobSummary = "Phone blocked: needs Grade vouch"
			return false, "Grade vouch required before Phone Jobs"
		end

		if realPhoneState ~= "waiting" and (now - farm.lastMissionDoneAt) >= 1.8 and (now - farm.lastPhoneClockAt) >= 8.5 then
			farm.lastPhoneClockAt = now
			local phoneRem = getRemote("Phone", "RemoteEvent")
			if phoneRem then
				pcall(function() phoneRem:FireServer("In") end)
			end
		end
		MissionNav.trackFsm("CLOCK_IN", nil, realPhoneState, nil, now)
		Automation.jobSummary = (realPhoneState == "waiting") and "Clocked in, waiting for call"
			or ((phoneNote ~= "") and ("Phone: " .. phoneNote:sub(1, 44)) or "Clocking in on phone...")

		if not allowWaitingFallback then
			return false, "Waiting for phone call"
		end

		if S.farm.jobWaitEnemies == true then
			local waitEnemy, wHrp, wHp, wMax = scanNearestEnemy(myChar, myHrp.Position, 160, false, now)
			if waitEnemy and wHrp then
				Automation.activeTask = "Phone Jobs"
				return engageEnemy(myChar, myHrp, waitEnemy, wHrp, wHp, wMax, dt, now)
			end
		end
		MissionNav.stopAndLand(myChar, myHrp, false)
		Automation.activeTask = "Phone Jobs"
		Automation.status = "Waiting for next call"
		return true
	end

	-- Boss lairs, which also count as heavy ground
	local LAIRS = {
		["The Depths"] = true, ["The Great Stair"] = true, ["The Throne"] = true, ["The Deep Seam"] = true,
		["The Cave"] = true, ["The Old Mine"] = true, ["The Black Market"] = true,
	}
	local GROUND_WAIT_SEC = 6.0 -- curses appear a few seconds after we arrive

	-- Highest negativity first. Low levels stay near 0.6, where Grade 4 to 3 curses live
	local function pickCursedGround(myPos, now)
		local titan = ReplicatedStorage:FindFirstChild("Titan")
		local negFolder = titan and titan:FindFirstChild("NegativityState")
		if not negFolder then return nil, nil end
		local lowLevel = (tonumber(LocalPlayer:GetAttribute("Level")) or 1) < 25
		local bestName, bestAnchor, bestScore = nil, nil, -math.huge
		for _, place in ipairs(negFolder:GetChildren()) do
			local anchor = place:GetAttribute("Anchor")
			local level = tonumber(place:GetAttribute("Level")) or 0
			if place:GetAttribute("Site") == "overworld" and level > 0.25 and typeof(anchor) == "Vector3"
				and math.abs(anchor.X) < 4000 and math.abs(anchor.Z) < 4000 and anchor.Y < 1500
				and not LAIRS[place.Name] and now >= (sustainState.emptyGrounds[place.Name] or 0)
			then
				local heat = lowLevel and -math.abs(level - 0.6) or level
				local score = heat - (anchor - myPos).Magnitude / 20000
				if score > bestScore then
					bestName, bestAnchor, bestScore = place.Name, anchor, score
				end
			end
		end
		return bestName, bestAnchor
	end

	local function stepCursedGrounds(myChar, myHrp, dt, now)
		-- Kill any live curse already close to us before moving on
		local foe, fHrp, fHp, fMax = scanNearestEnemy(myChar, myHrp.Position, 220, "none", now)
		if foe and fHrp then
			sustainState.groundSince = nil
			return engageEnemy(myChar, myHrp, foe, fHrp, fHp, fMax, dt, now)
		end

		local name, anchor = sustainState.groundName, sustainState.groundAnchor
		if not name or now < (sustainState.emptyGrounds[name] or 0) then
			name, anchor = pickCursedGround(myHrp.Position, now)
			sustainState.groundName, sustainState.groundAnchor, sustainState.groundSince = name, anchor, nil
		end
		if not name then return false, "No high-heat cursed ground" end

		local flat = Vector3.new(anchor.X - myHrp.Position.X, 0, anchor.Z - myHrp.Position.Z).Magnitude
		if flat > 60 then
			dismountUnderneathIfNeeded(myChar, myHrp)
			Movement.setFarmDriving(true)
			Movement.stepTowardPoint(myChar, myHrp, anchor + Vector3.new(0, 3.0, 0), S.move.tweenSpeed, dt, 24)
			Automation.status = ("Going to %s (%dm)"):format(name, math.floor(flat + 0.5))
			return true
		end
		MissionNav.stopAndLand(myChar, myHrp, true)
		sustainState.groundSince = sustainState.groundSince or now
		if now - sustainState.groundSince < GROUND_WAIT_SEC then
			Automation.status = "Looking for curses at " .. name
			return true
		end
		sustainState.emptyGrounds[name] = now + 90.0
		sustainState.groundName = nil
		return true
	end

	-- All 16 story quest step kinds and grade trials (Story/Quests.luau). Clan work and new offers live in 09b
	local function stepStoryQuest(myChar, myHrp, myHum, dt, now, questId)
		if now < farm.activePromptHoldTo then
			local hpPr = missionState.activeHoldPrompt
			if Automation.shouldYieldToDefense(now) or (hpPr and (not hpPr.Parent or not hpPr.Enabled)) then
				releaseActivePromptHold()
			else
				Movement.setFarmDriving(false)
				Automation.activeTask = "Side Quests"
				Automation.status = "Gathering / interacting..."
				return true
			end
		end

		-- 2. Active Story Quests & Grade Trials (ALL 16 step kinds: bring/gather, search, residue, talk, report, veil, lower, take, go, stay, curse, lurk, hold, boss, hunt, raid)
		-- Never the arrow's own mode setting, which can point at quest givers instead
		local pin = Movement.resolvePrimaryQuestPin(myHrp.Position, "Active Quest & Mission", questId)
		if not pin or typeof(pin.pos) ~= "Vector3" then
			return false, "No active quest pin"
		end

		local qKind = tostring(pin.kind or "onward")
		local qData = type(pin.qData) == "table" and pin.qData or nil
		local carrying = (myChar:GetAttribute("CarryBox") ~= nil) or (myChar:GetAttribute("StoryCarry") ~= nil)

		-- World bosses wander into quest areas; only fight one when the step asks for it
		local bossFilter = (qKind ~= "boss") and "none" or false

		-- 2A. Raid Quest Step
		if qKind == "raid" then
			return stepWaveRaids(myChar, myHrp, myHum, dt, now)
		end

		-- 2A2. Exorcise curses anywhere: the step has no place of its own
		if qKind == "hunt" then
			return stepCursedGrounds(myChar, myHrp, dt, now)
		end

		-- 2B. Gather / Bring Materials (Mushrooms, Herbs, Bamboo, Stone, Ice, Wood)
		if qKind == "gather" or qKind == "gather_stream" then
			local gPr = (pin.gatherPrompt and pin.gatherPrompt.Parent and pin.gatherPrompt.Enabled) and pin.gatherPrompt or nil
			local gPos = (gPr and Movement.getModelPos(gPr.Parent)) or pin.pos
			local distG = (gPos - myHrp.Position).Magnitude

			-- Self-defend only if an enemy is right on top of us
			local nearFoe, nfHrp, nfHp, nfMax = scanNearestEnemy(myChar, myHrp.Position, 22, bossFilter, now)
			if nearFoe and nfHrp then
				return engageEnemy(myChar, myHrp, nearFoe, nfHrp, nfHp, nfMax, dt, now)
			end

			local reachG = gPr and math.min((tonumber(gPr.MaxActivationDistance) or 10) - 2.0, 4.5) or 18.0
			if distG > math.max(reachG, 3.5) then
				dismountUnderneathIfNeeded(myChar, myHrp)
				Movement.setFarmDriving(true)
				Movement.stepTowardPoint(myChar, myHrp, gPos + Vector3.new(0, 2.2, 0), S.move.tweenSpeed, dt, distG > 40 and 20 or 0)
				Automation.status = ("%s (%dm)"):format(tostring(pin.sub or pin.title or "Gathering"), math.floor(distG + 0.5))
				return true
			end

			dismountUnderneathIfNeeded(myChar, myHrp)
			Movement.setFarmDriving(false)
			if gPr then
				triggerPromptSafe(gPr, now)
				Automation.status = "Gathering: " .. tostring(gPr.ActionText or pin.sub or "material")
				return true
			end
			Automation.status = "Scanning " .. tostring((qData and qData.w) or "woods") .. " for materials..."
			return true
		end

		-- 2C. Veil Raise / Lower Quest Steps (Story/Quests.luau:295-331)
		if qKind == "veil" or qKind == "lower" then
			local dV = (pin.pos - myHrp.Position).Magnitude
			if qKind == "veil" and dV > 12.0 then
				dismountUnderneathIfNeeded(myChar, myHrp)
				Movement.setFarmDriving(true)
				Movement.stepTowardPoint(myChar, myHrp, pin.pos + Vector3.new(0, 2.5, 0), S.move.tweenSpeed, dt, 20)
				Automation.status = ("Going to raise Veil (%dm)"):format(math.floor(dV + 0.5))
				return true
			end
			dismountUnderneathIfNeeded(myChar, myHrp)
			Movement.setFarmDriving(false)
			local curCe = tonumber(myChar:GetAttribute("CursedEnergy") or LocalPlayer:GetAttribute("CursedEnergy")) or 100
			if qKind == "veil" and LocalPlayer:GetAttribute("Energy") ~= "none" and curCe < 42 then
				farm.chargingCeNow = true
				GameAdapter.setHoldAction("Charge", true)
				Automation.status = ("Charging CE for Veil (%d/42)..."):format(math.floor(curCe))
				return true
			end
			stopChargingCe()
			if (now - (sustainState.lastVeilCastAt or 0)) >= 2.2 then
				sustainState.lastVeilCastAt = now
				GameAdapter.fireHotbarMove("Veil")
			end
			Automation.status = (qKind == "veil") and "Casting Veil..." or "Lowering Veil..."
			return true
		end

		-- 2D. Residue / Footprint Trail Step -> Keep CursedSense (J) active while following trail!
		if qKind == "trail" or qKind == "residue" then
			if LocalPlayer:GetAttribute("CursedSensing") ~= true and (now - farm.lastSenseAt) >= 2.5 then
				farm.lastSenseAt = now
				GameAdapter.tapAction("CursedSense")
			end
			-- Standing at the last mark finishes the step, seen live on v1328
			local last = S.move.travelMode == "Teleport" and qData and type(qData.tr) == "table" and qData.tr[#qData.tr]
			if last then pin.pos = Vector3.new(last[1], last[2], last[3]) end
		end

		-- 2E. Combat Quest Steps (`curse`, `lurk`, `hold`, `boss`, `hunt`)
		local isCombatStep = (qKind == "curse" or qKind == "lurk" or qKind == "hold" or qKind == "boss" or qKind == "hunt")
		local d = (pin.pos - myHrp.Position).Magnitude
		if not carrying then
			if isCombatStep then
				local scanR = (qKind == "hunt") and 160 or 95
				local foe, fHrp, fHp, fMax = scanNearestEnemy(myChar, (d <= 85) and pin.pos or myHrp.Position, (d <= 85) and scanR or 35, bossFilter, now)
				if foe and fHrp then
					return engageEnemy(myChar, myHrp, foe, fHrp, fHp, fMax, dt, now)
				end
			elseif d <= 45 or S.move.travelMode ~= "Teleport" then -- further away, leaving is quicker than fighting
				local closeR = (qKind == "go" or qKind == "stay") and 42 or 20
				local foe, fHrp, fHp, fMax = scanNearestEnemy(myChar, myHrp.Position, closeR, bossFilter, now)
				if foe and fHrp then
					return engageEnemy(myChar, myHrp, foe, fHrp, fHp, fMax, dt, now)
				end
			end
		end

		local arriveDist = (qKind == "talk" or qKind == "report" or qKind == "lead" or qKind == "search" or qKind == "take" or qKind == "item") and 5.2 or 8.0
		if d > arriveDist then
			dismountUnderneathIfNeeded(myChar, myHrp)
			Movement.setFarmDriving(true)
			Movement.stepTowardPoint(myChar, myHrp, pin.pos + Vector3.new(0, 2.4, 0), S.move.tweenSpeed, dt, d > 42 and 22 or 0)
			Automation.status = ("Quest: %s (%dm)"):format(tostring(pin.title or "Objective"), math.floor(d + 0.5))
			return true
		end

		dismountUnderneathIfNeeded(myChar, myHrp)
		Movement.setFarmDriving(false)
		Movement.armSoftLanding(0.5)

		if (qKind == "talk" or qKind == "report" or qKind == "lead") and pin.personId then
			Automation.status = "Talking to " .. tostring(pin.title or "quest target")
			ctx.SideQuests.talk(pin.personId)
			return true
		end

		-- 2F. Clues and quest items are both taken with "search"; an item lying around carries its id itself
		local searchId = qKind == "search" and qData and type(qData.pr) == "table" and qData.pr.sid or nil
		local items = Workspace:FindFirstChild("StoryCarry")
		for _, item in ipairs(items and items:GetChildren() or {}) do
			local itemPos = item:GetAttribute("StoryOwner") == LocalPlayer.UserId and Movement.getModelPos(item)
			if itemPos and (itemPos - pin.pos).Magnitude <= 16 then
				searchId = item:GetAttribute("StorySid") or searchId
			end
		end
		if type(searchId) == "string" then
			local stAct = getRemote("StoryAct", "RemoteFunction")
			if stAct and (now - farm.lastPromptAt) >= 1.2 then
				farm.lastPromptAt = now
				task.spawn(function()
					pcall(stAct.InvokeServer, stAct, "search", searchId)
				end)
				Automation.status = "Searching: " .. tostring(pin.title or "quest clue")
				return true
			end
		end

		-- 2G. Trigger StorySearch / StoryTalk / StoryQuestTalk / StoryCarry prompts
		for _, container in ipairs(present(Workspace:FindFirstChild("StoryCarry"), Workspace:FindFirstChild("StoryPeople"), Workspace:FindFirstChild("StoryClient"), Workspace:FindFirstChild("World"))) do
			if container then
				for _, desc in ipairs(container:GetDescendants()) do
					if desc:IsA("ProximityPrompt") and desc.Enabled
						and not desc:GetAttribute("ShopPrompt")
						and not desc:GetAttribute("ShrinePrompt")
					then
						local p = Movement.getModelPos(desc.Parent)
						if p and (p - pin.pos).Magnitude <= 16 then
							triggerPromptSafe(desc, now)
							Automation.status = "Interacting: " .. tostring(pin.title or "quest target")
							return true
						end
					end
				end
			end
		end

		if isCombatStep or qKind == "go" or qKind == "stay" then
			Automation.status = (qKind == "hold" or qKind == "stay")
				and ("Holding area: " .. tostring(pin.title or "Quest"))
				or ("Waiting for quest enemies: " .. tostring(pin.title or "Quest"))
			return true
		end
		return false, "Quest objective waiting"
	end

	-- What 09b needs from this file
	Automation.kit = {
		remote    = getRemote,
		running   = function() return isFarmRunning() and not ctx.StaffPaused end,
		dismount  = dismountUnderneathIfNeeded,
		engage    = engageEnemy,
		scan      = scanNearestEnemy,
		prompt    = triggerPromptSafe,
		stepStory = stepStoryQuest,
		setStatus = function(text) Automation.status = text end,
		setTask   = function(name) Automation.activeTask = name end,
		setSpare  = function(on) sustainState.spareDowned = on end,
		sense     = function(now)
			if LocalPlayer:GetAttribute("CursedSensing") ~= true and (now - farm.lastSenseAt) >= 3.0 then
				farm.lastSenseAt = now
				GameAdapter.tapAction("CursedSense")
			end
		end,
		holding   = function(now)
			if now >= farm.activePromptHoldTo then return false end
			local prompt = missionState.activeHoldPrompt
			if Automation.shouldYieldToDefense(now) or (prompt and (not prompt.Parent or not prompt.Enabled)) then
				releaseActivePromptHold()
				return false
			end
			return true
		end,
	}

	farm.stepPhoneJobs = stepPhoneJobs
	farm.stepCursedGrounds = stepCursedGrounds
end
