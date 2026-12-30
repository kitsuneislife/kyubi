-- Runs activities/recover for the farm: where the safe pocket is, how to get there and how to heal.
return function(ctx)
	local Arbiter = require("../../../core/arbiter")
	local Recover = require("../activities/recover")
	local farm = ctx.farm
	local AC_LIMITS = ctx.AC_LIMITS
	local GameAdapter = ctx.GameAdapter
	local Movement = ctx.Movement
	local RaidHelper = farm.RaidHelper
	local Automation = farm.Automation

	-- Underground and off to the side: out of reach of melee and area moves, yet inside the leash of
	-- a boss, so its health does not reset
	local POCKET_AWAY, POCKET_DOWN = 24, 14
	local POCKET_SPEED = 54
	local ANCHOR_DRIFT = 14 -- studs the target may walk before the pocket follows
	local ARRIVE = 2.5

	local anchor = nil
	local frame = { char = nil, hrp = nil, dt = 0, now = 0 }

	local function refuge()
		local at = frame.hrp.Position
		local target = farm.engagedTarget
		local live = target and target.Parent and Movement.getModelPos(target)
		if not anchor or (live and (live - anchor).Magnitude > ANCHOR_DRIFT) then
			anchor = live or at
		end
		local away = Vector3.new(at.X - anchor.X, 0, at.Z - anchor.Z)
		away = if away.Magnitude > 0.25 then away.Unit else Vector3.xAxis
		local lowest = (AC_LIMITS.automation.voidFloorY or -180) + POCKET_DOWN
		local spot = Vector3.new(
			anchor.X + away.X * POCKET_AWAY,
			math.max(anchor.Y - POCKET_DOWN, lowest),
			anchor.Z + away.Z * POCKET_AWAY
		)
		if RaidHelper.isActive() and RaidHelper.getArenaBounds(frame.now) then
			spot = RaidHelper.clampPos(spot, frame.now)
		end
		return {
			kind = "point", key = "pocket", label = "a safe spot", at = spot,
			reach = ARRIVE, height = 0, lift = 0, speed = POCKET_SPEED, mode = "fly", face = "keep",
		}
	end

	-- Until the travel service is in this build, the farm's own step does the same trip
	local direct = {}
	function direct:go(_, goal)
		local hrp = frame.hrp
		self.distance = (goal.at - hrp.Position).Magnitude
		Movement.setFarmDriving(true)
		if self.distance > goal.reach then
			Movement.stepTowardPoint(frame.char, hrp, goal.at, goal.speed, frame.dt, 0)
		else
			hrp.CFrame = hrp.CFrame.Rotation + goal.at
		end
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.AssemblyAngularVelocity = Vector3.zero
		Movement.armSoftLanding(0.5)
		return goal
	end
	function direct:poll(goal)
		return { status = if self.distance <= goal.reach then "arrived" else "travelling" }
	end
	function direct:stop()
		Movement.setFarmDriving(false)
	end

	local function travel()
		return ctx.navigation or direct
	end

	local recover = Recover.new({
		clock = os.clock,
		arbiter = ctx.arbiter or Arbiter.new({ clock = os.clock, gate = function() return true end }),
		hands = {
			refuge = refuge,
			go = function(lease, goal)
				farm.underneathActive = true
				return travel():go(lease, goal)
			end,
			poll = function(trip) return travel():poll(trip) end,
			stop = function(owner) travel():stop(owner) end,
			useItem = function() -- only bandages are known to heal
				local remote = farm.getRemote("Bandaging", "RemoteEvent")
				if remote then pcall(remote.FireServer, remote, "start") end
			end,
			useMove = function(move)
				return GameAdapter.pressMove(move, frame.hrp.Position, true)
			end,
		},
	})

	local function setting(id)
		return ctx.store and ctx.store:get(id)
	end

	function farm.stopRecovery()
		anchor = nil
		recover:stop()
	end

	-- Returns true while the character is getting away or healing, so nothing else may use it
	function farm.stepRecovery(myChar, myHrp, myHum, canRest, dt, now)
		frame.char, frame.hrp, frame.dt, frame.now = myChar, myHrp, dt, now
		local result, status = recover:step({
			health = myHum.Health / math.max(myHum.MaxHealth, 1) * 100,
			inCombat = Movement.isLocalInCombat(myChar),
			knocked = myChar:GetAttribute("KnockedDown") == true,
			canRest = canRest,
			profile = ctx.Character.profile(),
			settings = {
				retreat = setting("FarmRetreatHp"), rest = setting("FarmRestHp"), back = setting("FarmReturnHp"),
			},
		}, dt)
		if status then Automation.status = status.text end
		if result == "fine" then
			anchor = nil
			return false
		elseif result == "gaveUp" then
			ctx.notify("Low Health", "Nothing is healing you. Get bandages, or turn the farm off for a while.", 6)
			return false -- still in a fight, it hides again on the next frame
		end
		if recover:isResting() then
			farm.dismountUnderneathIfNeeded(myChar, myHrp)
			Movement.setFarmDriving(false)
		end
		return true
	end
end
