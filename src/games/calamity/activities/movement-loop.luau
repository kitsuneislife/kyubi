-- Builds the travel service and runs the only frame loop that moves the character (LIF-7).
-- Order: arbiter, staff pause, no character, held by the game, teleport landing, slot
-- protection, trips, Fly, Speed Boost.
local Errand = require("./errand-travel")
local Ladder = require("../../../core/ladder")
local Navigation = require("./navigation")

return function(ctx)
	local scene = ctx.scene
	local RunService = game:GetService("RunService")
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S
	local isAliveEpoch = ctx.isAliveEpoch
	local arbiter = ctx.arbiter
	local mover = ctx.mover
	local Movement = scene.Movement
	local GameAdapter = ctx.GameAdapter

	local navigation = Navigation.new({ clock = os.clock, arbiter = arbiter, body = mover.body })
	ctx.navigation = navigation

	function ctx.newErrand(owner, rung, reason)
		return Errand.new({
			clock = os.clock, arbiter = arbiter, navigation = navigation, owner = owner, rung = rung, reason = reason,
		})
	end

	-- Unlock All Shrines looks at the staff pause between two shrines, so its trip goes on meanwhile.
	Movement.SHRINES = "Unlock All Shrines"

	-- Trips of the farm queue; the owner is the one Movement.stepTowardPoint uses.
	local farmErrand = ctx.newErrand("Farm", Ladder.ACTIVITY, "the farm is moving")
	function Movement.farmTravel(goal)
		local status, text = farmErrand:step(goal)
		Movement.farmDriving = status == "moving" or status == "arrived"
		return status, text
	end

	-- A place next to an enemy. A fight cannot wait out retries, so a failed trip starts again at once.
	function Movement.farmSpot(goal)
		local lease = arbiter:claim({
			owner = "Farm", rung = Ladder.ACTIVITY, need = { "move" }, want = { "face", "collide" }, reason = "the farm is moving",
		})
		if not lease then return end
		if navigation:poll(navigation:go(lease, goal)).status == "failed" then navigation:stop("Farm") end
		Movement.farmDriving = true
	end

	ctx.regConn(RunService.PreSimulation:Connect(function()
		if not isAliveEpoch() then return end
		local ch, hrp = GameAdapter.getLocalCharacter()
		local farmMoves = Movement.farmDriving or Movement.permaEvading
		mover.applyCollision(ch, (not ctx.StaffPaused)
			and (S.move.noclipEnabled or navigation:isDriving(nil, "collide") or farmMoves or mover.isJumping()))
		if not ctx.StaffPaused and ch and hrp then
			mover.cushionFall(ch, hrp, S.move.flyEnabled or navigation:isDriving() or farmMoves)
		end
	end))

	ctx.regConn(RunService.Heartbeat:Connect(function(dt)
		if not isAliveEpoch() then return end
		arbiter:step()
		if ctx.StaffPaused then
			if Movement.tweenActive then Movement.stopTween("Paused (Staff)") end
			navigation:step(dt, Movement.SHRINES)
			return
		end

		local ch, hrp, hum = GameAdapter.getLocalCharacter()
		if not ch or not hrp or not hum or ch:GetAttribute("Died") then
			mover.cancelJump(true)
			if Movement.tweenActive then Movement.stopTween("Stopped (Respawning)") end
			navigation:step(dt)
			return
		end
		local flying = mover.stepManual()
		if ch:GetAttribute("HeldAt") ~= nil or LocalPlayer:GetAttribute("InCutscene") == true then
			mover.cancelJump(false)
			navigation:step(dt)
			return
		end
		local stepDt = math.clamp(dt, 0.001, 0.05)
		if mover.stepTeleportPin(ch, hrp, os.clock()) then return end
		if mover.stepSlotProtection(ch, hrp, hum, stepDt) then return end
		navigation:step(dt)
		if flying then
			mover.stepFly(ch, hrp, hum, stepDt)
		elseif not Movement.farmDriving and not arbiter:holderOf("move") then
			mover.stepSpeedBoost(ch, hrp, hum, stepDt)
		end
	end))

	ctx.regCleanup(function() navigation:stopAll() end)
end
