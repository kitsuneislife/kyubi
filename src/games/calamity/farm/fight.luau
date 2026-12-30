-- Runs activities/fight for the farm: reads the enemy and the character, and presses the buttons.
return function(ctx)
	local Fight = require("../activities/fight")
	local Moves = require("../decide/moves")
	local Spacing = require("../decide/spacing")
	local farm = ctx.farm
	local Workspace = game:GetService("Workspace")
	local AC_LIMITS = ctx.AC_LIMITS
	local S = ctx.S
	local Automation = farm.Automation
	local GameAdapter = ctx.GameAdapter
	local ParryEngine = ctx.ParryEngine
	local Movement = ctx.Movement
	local RaidHelper = farm.RaidHelper
	local missionState = farm.missionState
	local sustainState = farm.sustainState
	local targetBlacklist = farm.targetBlacklist

	local EXECUTE_GAP = 0.65
	local ASIDE_SEC, SPARE_SEC = 8, 30
	local GAP_SEC = 0.5 -- something else had the character in between
	local REFILL = 0.1 -- of its health gained in one tick: a new phase, not slow healing
	local APPROACH_REACH = 20
	local SPOT_REACH = 1 -- the trip follows the place all the time, so this only says when we are there
	local CROWD_RADIUS, CROWD_EVERY = 14, 0.25
	-- Out of the crowd so that it strings out, then back: a crowd that follows as one must still be fought
	local CROWD_OUT_SEC, CROWD_CYCLE_SEC = 3, 8
	local STYLES = {
		["Stay Behind"] = "behind", ["Stay Below"] = "below", ["Hover Above"] = "above", ["Circle Around"] = "circle",
	}

	-- What this tick is about; the hands read it
	local at = { char = nil, hrp = nil, target = nil, root = nil, now = 0, defense = nil }
	local bestHealth, lastHealth, lastDropAt, lastTickAt = math.huge, 0, 0, 0
	local crowd, crowdAt = {}, 0
	local steppedOutAt = -math.huge

	local function setting(id)
		return ctx.store and ctx.store:get(id)
	end

	local function style()
		return setting("FarmCombatStyle") or STYLES[S.farm.style] or "below"
	end

	local function crowdNear(position)
		if at.now - crowdAt < CROWD_EVERY then return crowd end
		crowd, crowdAt = {}, at.now
		for _, model in ipairs(farm.getEntityCandidates(os.clock())) do
			local root = model ~= at.target and model ~= at.char and GameAdapter.getModelRoot(model)
			if root and (root.Position - position).Magnitude <= CROWD_RADIUS
				and farm.isHostilePvETarget(model, at.char, false, at.now)
			then
				crowd[#crowd + 1] = root.Position
			end
		end
		return crowd
	end

	local function driveTo(point)
		if RaidHelper.isActive() then point = RaidHelper.clampPos(point, at.now) end
		-- The game sends whoever enters a safe zone in combat back
		local zones = GameAdapter.SafeZone
		if Movement.isLocalInCombat(at.char) and zones and zones.At and zones.At(point) then return end
		local spot = { position = point, aim = at.root.Position }
		Movement.farmSpot({
			kind = "near", key = "fight", label = "the enemy", reach = SPOT_REACH, height = 0, lift = 0, mode = "fly",
			face = "target", speed = S.move.tweenSpeed,
			find = function() return spot end,
		})
	end

	local function aimCamera(where)
		local camera = Workspace.CurrentCamera
		if setting("FarmCamera") == false or (where ~= "below" and where ~= "above")
			or not camera or camera.CameraType ~= Enum.CameraType.Custom
		then
			return
		end
		pcall(function() camera.CFrame = CFrame.lookAt(camera.CFrame.Position, at.root.Position) end)
	end

	-- Whether to leave the crowd. Only for who can't guard or falls to a few hits
	local function leavesCrowd(profile, target)
		if not (profile.fragile or profile.guard == "refused") or not Spacing.crowdSide(target, crowdNear(target)) then
			return false
		end
		if at.now - steppedOutAt >= CROWD_CYCLE_SEC then steppedOutAt = at.now end
		return at.now - steppedOutAt < CROWD_OUT_SEC
	end

	local function stand(s)
		local where = style()
		local target = at.root.Position
		local profile = ctx.Character.profile()
		local point, below = Spacing.standPoint({
			style = where,
			distance = setting("FarmDistance") or tonumber(S.farm.distance) or 5,
			target = target,
			look = at.root.CFrame.LookVector,
			now = at.now,
			floorY = AC_LIMITS.automation.voidFloorY or -180,
			downed = s.downed,
			crowd = crowdNear(target),
			stepOut = leavesCrowd(profile, target),
			between = profile.fragile and not (s.feintReady or s.staggered)
				and not Moves.hasReady(profile, ctx.Character.moveSettings()),
		})
		if below then
			farm.underneathActive = true
		else
			farm.dismountUnderneathIfNeeded(at.char, at.hrp)
		end
		driveTo(Vector3.new(point.X, point.Y, point.Z))
		if s.distance <= 16 then aimCamera(where) end
	end

	local fight = Fight.new({
		arbiter = ctx.arbiter,
		hands = {
			approach = function(s)
				-- An arena is one room, and its walls are the limit
				if RaidHelper.isActive() then
					driveTo(at.root.Position)
					return "moving", nil
				end
				farm.dismountUnderneathIfNeeded(at.char, at.hrp)
				local root = at.root
				return Movement.farmTravel({
					kind = "moving", label = s.name, key = s.name .. s.id, reach = APPROACH_REACH, height = 2,
					speed = S.move.tweenSpeed, lift = if missionState.active then 0 else 22,
					find = function()
						if not root.Parent then return { position = root.Position, alive = false } end
						return { position = root.Position, velocity = root.AssemblyLinearVelocity }
					end,
				})
			end,
			stand = stand,
			stepOut = function()
				local zone = ParryEngine.dangerZones[at.target]
				if not zone then return end
				local away = (at.hrp.Position - at.root.Position) * Vector3.new(1, 0, 1)
				away = if away.Magnitude > 0.1 then away.Unit else -at.root.CFrame.LookVector
				driveTo(at.root.Position + away * (zone.radius + 3))
			end,
			letGo = function() Movement.setFarmDriving(false) end,
			draw = function() GameAdapter.tapAction("Weapon") end,
			execute = function() GameAdapter.tapAction("Execute") end,
			critical = function() GameAdapter.tapAction("Critical") end,
			move = function() return farm.useMove(at.target, at.root.Position, at.char, at.defense, at.now) end,
			punch = function()
				local look = at.root.Position - at.hrp.Position
				look = if look.Magnitude > 0.05 then look.Unit else at.hrp.CFrame.LookVector
				GameAdapter.tapAction("M1", "Default", look)
			end,
		},
	})

	ctx.regConn(ctx.LocalPlayer.CharacterAdded:Connect(function()
		fight:newLife()
	end))

	local ids, lastId = setmetatable({}, { __mode = "k" }), 0

	-- Attacks one enemy for this tick. Returns false when it is no longer worth it
	function farm.engageEnemy(myChar, myHrp, target, root, health, maxHealth, dt, now)
		local limits = AC_LIMITS.automation
		at.char, at.hrp, at.target, at.root, at.now = myChar, myHrp, target, root, now
		farm.stopChargingCe()

		if not ids[target] then
			lastId += 1
			ids[target] = lastId
		end
		local defending, reason = Automation.shouldYieldToDefense(now)
		if farm.engagedTarget ~= target then
			farm.engagedTarget = target
			bestHealth, lastDropAt = health, now
			crowdAt = 0
		elseif health < bestHealth - 0.5 or health > lastHealth + maxHealth * REFILL then
			bestHealth, lastDropAt = health, now
		elseif defending or now - lastTickAt > GAP_SEC or not fight:isFighting() then
			lastDropAt += now - lastTickAt -- only time spent hitting it counts
		end
		lastTickAt, lastHealth = now, health

		local downed = farm.isDownedExecuteTarget(target, health)
		if downed and sustainState.spareDowned then
			targetBlacklist[target] = now + SPARE_SEC
			farm.engagedTarget = nil
			return false
		end

		at.defense = GameAdapter.getDefenseState()
		local distance = (root.Position - myHrp.Position).Magnitude
		local zone = ParryEngine.dangerZones[target]
		local dangerLasts = zone ~= nil and now < zone.till
			and now - (GameAdapter.lastDashFireAt or 0) >= limits.dodgeYieldSec
		local keep, status = fight:step({
			enemy = target,
			id = ids[target],
			name = farm.getPrettyEnemyName(target),
			distance = distance,
			health = math.clamp(health / math.max(maxHealth, 1) * 100, 0, 100),
			now = now,
			inDanger = dangerLasts and distance < zone.radius + 1,
			dangerLasts = dangerLasts,
			rolling = reason == "rolling",
			defending = defending == true,
			countering = ParryEngine.isInCounterStance(target, now) == true,
			downed = downed,
			canAct = at.defense.ok == true and not at.defense.stunned,
			drawn = myChar:GetAttribute("HasWeapon") == true,
			staggered = now < (ParryEngine.staggeredUntil[target] or 0),
			feintReady = not at.defense.feintCd,
			noDamageFor = now - lastDropAt,
			stuckAfter = limits.stuckTimeoutSec,
			criticalGap = limits.heavyCooldownSec,
			punchGap = limits.attackCadenceSec,
			executeGap = EXECUTE_GAP,
			executeReach = farm.EXECUTE_REACH,
		}, dt)
		Automation.status = status.text
		if keep then return true end
		targetBlacklist[target] = now + ASIDE_SEC
		farm.engagedTarget = nil
		return false
	end

	function farm.stopFight()
		fight:stop()
	end
end
