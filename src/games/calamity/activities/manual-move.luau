-- The user's own trips: Go There and Fly, both on the manual rung, one at a time (CFL-8).
-- Movement.startTween, stopTween and the names built on them keep their old meaning.
local Ladder = require("../../../core/ladder")

return function(ctx)
	local scene = ctx.scene
	local S = ctx.S
	local arbiter = ctx.arbiter
	local mover = ctx.mover
	local Movement = scene.Movement
	local GameAdapter = ctx.GameAdapter

	local TRIP, FLY = "Go There", "Fly"
	local travel = nil -- the goal of the trip in progress
	local wasFlying = false

	local function goalFor(entry, key)
		local find = nil
		if type(entry.liveFn) == "function" then
			find = function()
				local pos = entry.liveFn() or entry.pos
				return pos and { position = pos } or nil
			end
		end
		return {
			kind = "entity", key = key, label = tostring(entry.short or key),
			at = entry.pos, find = find,
			reach = 3.2, height = 3, lift = 24, -- as Go There always did
		}
	end

	function Movement.stopTween(reason)
		local wasActive = Movement.tweenActive
		travel = nil
		Movement.tweenActive = false
		Movement.tweenStatus = tostring(reason or "Idle")
		if not wasActive then return end
		ctx.navigation:stop(TRIP)
		arbiter:release(TRIP)
		mover.softLand(0.45)
		if not S.move.noclipEnabled then
			scene.restoreCharacterCollision()
		end
		if reason and reason:find("Arrived", 1, true) then
			ctx.notify("Arrived", reason, 3)
		end
	end

	function Movement.startTween(targetKey)
		if ctx.StaffPaused then
			ctx.notify("Mod Protection", "Fast travel is paused while a moderator is in server.", 3.5)
			return false
		end
		local myChar, myHrp = GameAdapter.getLocalCharacter()
		if not myChar or not myHrp then
			ctx.notify("Cannot Travel", "Spawn your character before starting fast travel.", 3)
			return false
		end

		if not next(Movement.destinationMap) then
			Movement.refreshDestinations()
		end
		local key = tostring(targetKey or S.move.tweenTarget or "[Quest] Current Objective")
		local entry = Movement.destinationMap[key]
		if not entry then
			Movement.refreshDestinations()
			entry = Movement.destinationMap[key]
		end
		if not entry then
			ctx.notify("Destination Not Found", "Click Refresh Destinations and pick a valid target.", 3)
			return false
		end

		local destPos = (type(entry.liveFn) == "function" and entry.liveFn()) or entry.pos
		if typeof(destPos) ~= "Vector3" then
			ctx.notify("No Target Position", (key == "[Quest] Current Objective")
				and "No active quest pin found right now."
				or "Target NPC is currently unloaded or unavailable.", 3.5)
			return false
		end

		if mover.isForbidden(myChar, destPos) then
			Movement.tweenStatus = "Safe zones are closed during combat"
			ctx.notify("Safe Zone Blocked", "Leave combat first before entering safe zones.", 4)
			return false
		end

		-- The later press wins (CFL-8): Fly waits until the trip ends; its setting stays.
		arbiter:release(FLY)
		Movement.stopTween("Idle")
		travel = goalFor(entry, key)
		Movement.tweenLabel = key
		Movement.tweenActive = true
		Movement.tweenStatus = "Going to " .. travel.label
		return true
	end

	Movement.startTravel         = Movement.startTween
	Movement.stopTravel          = Movement.stopTween
	Movement.isTraveling         = function() return Movement.tweenActive == true end
	Movement.getTravelStatus     = function() return Movement.tweenStatus or "Idle" end
	Movement.getTravelSpeedLimit = function() return ctx.AC_LIMITS.movement.safeTweenMaxSpeed end
	Movement.getTravelSpeed      = function() return S.move.tweenSpeed end
	Movement.setTravelSpeed      = function(v) S.move.tweenSpeed = v end
	Movement.getTravelTarget     = function() return S.move.tweenTarget end
	Movement.setTravelTarget     = function(v) S.move.tweenTarget = v end

	function Movement.isManualOverrideActive()
		return (S.move.flyEnabled == true) or (Movement.tweenActive == true) or (Movement.permaEvading == true)
	end

	local function stepTravel()
		local lease, holder = arbiter:claim({
			owner = TRIP, rung = Ladder.MANUAL, need = { "move" }, want = { "face", "collide" }, reason = "you are travelling",
		})
		if not lease then
			Movement.tweenStatus = "Paused: " .. (holder and holder.reason or "waiting for a turn")
			return
		end
		travel.speed = math.max(tonumber(S.move.tweenSpeed) or 74, 30)
		local result = ctx.navigation:poll(ctx.navigation:go(lease, travel))
		if result.status == "arrived" then
			Movement.stopTween("Arrived at " .. travel.label)
		elseif result.status == "failed" then
			Movement.stopTween(result.text)
			ctx.notify("Travel Stopped", result.text, 4)
		else
			Movement.tweenStatus = result.text
		end
	end

	-- Renews who holds the character for the user. Returns true when Fly moves it this frame.
	function mover.stepManual()
		local flying = S.move.flyEnabled == true
		if flying and not wasFlying and travel then
			Movement.stopTween("Flying. Travel stopped")
		end
		wasFlying = flying
		if travel then
			stepTravel()
			return false
		elseif not flying then
			arbiter:release(FLY)
			return false
		end
		return arbiter:claim({
			owner = FLY, rung = Ladder.MANUAL, need = { "move" }, want = { "face" }, reason = "you are flying",
		}) ~= nil
	end
end
