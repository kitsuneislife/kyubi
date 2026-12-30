-- The only place that writes the character's position for travel: collision, soft landing, the
-- teleport pin, one step per frame. The numbers come from ctx.AC_LIMITS and were not changed.
--
-- `ctx.mover.body` is what activities/navigation asks for. Movement.stepTowardPoint,
-- setFarmDriving, armSoftLanding, snapAboveFloor and tryTeleport stay for the farm code that
-- does not use the service yet; they hold the owner "Farm" on the arbiter.
local Ladder = require("../../../core/ladder")
local Route = require("../decide/route")

return function(ctx)
	local scene = ctx.scene
	local Workspace = game:GetService("Workspace")
	local UserInputService = game:GetService("UserInputService")
	local PathfindingService = game:GetService("PathfindingService")
	local LocalPlayer = ctx.LocalPlayer
	local AC_LIMITS = ctx.AC_LIMITS
	local S = ctx.S
	local regConn = ctx.regConn
	local regTask = ctx.regTask
	local arbiter = ctx.arbiter
	local Movement = scene.Movement
	local GameAdapter = ctx.GameAdapter
	local ParryEngine = ctx.ParryEngine
	local isLocalInCombat = Movement.isLocalInCombat

	local FARM = "Farm"
	local TURN_SEC = 0.15 -- a turn on a trip takes about this long
	local CEILING_FROM = 150 -- studs; longer legs always cruise high
	local PATH = { AgentRadius = 2.5, AgentHeight = 5.0, AgentCanJump = true, WaypointSpacing = 10 } -- farm/missions.luau

	local softLandUntil = 0
	local function softLand(seconds)
		softLandUntil = math.max(softLandUntil, os.clock() + seconds)
	end

	-- Noclip & WallSweep state management (restores 100% cleanly on toggle-off / respawn / unload)
	local savedCanCollide = setmetatable({}, { __mode = "k" })
	local cachedChar = nil
	local cachedCharParts = {}
	local cachedCharConns = {}
	local noclipActiveNow = false
	local wallSweepOverridden = false
	local wallSweepOrigOn = true

	local function bindCachedCharParts(ch)
		if cachedChar == ch then return end
		for _, c in ipairs(cachedCharConns) do pcall(function() c:Disconnect() end) end
		table.clear(cachedCharConns)
		table.clear(cachedCharParts)
		cachedChar = ch
		if not ch then return end
		for _, d in ipairs(ch:GetDescendants()) do
			if d:IsA("BasePart") then
				cachedCharParts[#cachedCharParts + 1] = d
			end
		end
		local cAdd = regConn(ch.DescendantAdded:Connect(function(d)
			if cachedChar == ch and d:IsA("BasePart") then
				cachedCharParts[#cachedCharParts + 1] = d
			end
		end))
		local cRem = regConn(ch.DescendantRemoving:Connect(function(d)
			if cachedChar == ch and d:IsA("BasePart") then
				local idx = table.find(cachedCharParts, d)
				if idx then table.remove(cachedCharParts, idx) end
				savedCanCollide[d] = nil
			end
		end))
		cachedCharConns[1] = cAdd
		cachedCharConns[2] = cRem
	end

	local function restoreCharacterCollision()
		for part, orig in pairs(savedCanCollide) do
			if typeof(part) == "Instance" and part.Parent then
				pcall(function() part.CanCollide = orig end)
			end
		end
		table.clear(savedCanCollide)
		if wallSweepOverridden and scene.WallSweepMod and type(scene.WallSweepMod.K) == "table" then
			scene.WallSweepMod.K.On = wallSweepOrigOn
			wallSweepOverridden = false
		end
		noclipActiveNow = false
	end

	-- Safely lifts character back above terrain/floor after dismounting "Stay Below"
	function Movement.snapAboveFloor(ch, hrp, liftStuds)
		if not ch or not hrp then return end
		local rp = RaycastParams.new()
		rp.FilterType = Enum.RaycastFilterType.Exclude
		rp.FilterDescendantsInstances = { ch }
		rp.RespectCanCollide = true
		local cur = hrp.Position
		local lift = math.max(tonumber(liftStuds) or 10, 8)
		local probeTop = cur + Vector3.new(0, lift + 4, 0)
		local res = Workspace:Raycast(probeTop, Vector3.new(0, -(lift + 10), 0), rp)
		-- Only snap upward when a solid floor/ceiling is actually above/around the player; never float upward in open air
		if res and (res.Position.Y + 3.4) > cur.Y then
			hrp.CFrame = CFrame.new(cur.X, res.Position.Y + 3.4, cur.Z) * (hrp.CFrame - hrp.CFrame.Position)
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero
		end
		softLand(0.65)
	end

	local function isBlueFloatWindow(ch)
		local blueAt = ch and ch:GetAttribute("BlueLetAt")
		if type(blueAt) == "number" then
			local okT, srvNow = pcall(Workspace.GetServerTimeNow, Workspace)
			if okT and (srvNow - blueAt) >= -1 and (srvNow - blueAt) <= 15 then
				return true
			end
		end
		return false
	end

	local function isForbidden(ch, goalPos)
		if isLocalInCombat(ch) and GameAdapter.SafeZone and type(GameAdapter.SafeZone.At) == "function" then
			local okSz, inSz = pcall(GameAdapter.SafeZone.At, goalPos)
			return okSz and inSz == true
		end
		return false
	end

	-- Teleport travel: jump once, then hold still until the ground has streamed in under us
	local teleport = { pin = nil, from = nil, startedAt = 0, checkUntil = 0, refused = 0, blockedUntil = 0 }
	Movement.teleport = teleport
	local teleportRay = RaycastParams.new()
	teleportRay.FilterType = Enum.RaycastFilterType.Exclude

	-- The conditions a jump always had: apart in time, far enough, above the void, not in a raid,
	-- not into a safe zone while in combat.
	local function canJump(ch, hrp, goalPos)
		local limits = AC_LIMITS.movement
		local now = os.clock()
		if now < teleport.blockedUntil
			or (now - teleport.startedAt) < limits.teleportGapSec
			or (goalPos - hrp.Position).Magnitude < limits.teleportMinDist
			or goalPos.Y < AC_LIMITS.automation.voidFloorY
			or LocalPlayer:GetAttribute("InRaid") ~= nil
		then
			return false
		end
		return not isForbidden(ch, goalPos)
	end

	local function stream(goalPos)
		regTask(task.spawn(function()
			pcall(LocalPlayer.RequestStreamAroundAsync, LocalPlayer, goalPos, 3)
		end))
	end

	local function jump(hrp, goalPos)
		teleport.from = hrp.Position
		teleport.pin = goalPos
		teleport.startedAt = os.clock()
		stream(goalPos)
		hrp.CFrame = hrp.CFrame.Rotation + goalPos
	end

	function Movement.tryTeleport(ch, hrp, goalPos, walkOnly)
		if teleport.pin then return true end
		if walkOnly or S.move.travelMode ~= "Teleport" or not canJump(ch, hrp, goalPos) then return false end
		jump(hrp, goalPos)
		return true
	end

	-- Returns true while the jump still owns the character
	local function stepTeleportPin(ch, hrp, now)
		local limits = AC_LIMITS.movement
		if teleport.pin then
			local held = now - teleport.startedAt
			teleportRay.FilterDescendantsInstances = { ch }
			local grounded = Workspace:Raycast(teleport.pin + Vector3.new(0, 3, 0), Vector3.new(0, -150, 0), teleportRay) ~= nil
			if held >= limits.teleportPinMaxSec or (held >= limits.teleportPinMinSec and grounded) then
				teleport.landed = teleport.pin
				teleport.pin = nil
				teleport.checkUntil = now + 1.5
			else
				hrp.CFrame = hrp.CFrame.Rotation + teleport.pin
			end
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero
			softLand(0.65)
			return true
		end
		if teleport.checkUntil > 0 then
			-- Back where we jumped from means the server refused it
			if (hrp.Position - teleport.from).Magnitude < 20 and (hrp.Position - teleport.landed).Magnitude > 25 then
				teleport.checkUntil = 0
				teleport.refused = teleport.refused + 1
				if teleport.refused >= 2 then
					teleport.refused = 0
					teleport.blockedUntil = now + limits.teleportRetrySec
					ctx.notify("Teleport Refused", "The server sent us back twice. Flying for a minute.", 4)
				end
			elseif now >= teleport.checkUntil then
				teleport.checkUntil = 0
				teleport.refused = 0
			end
		end
		return false
	end

	local function still(hrp)
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.AssemblyAngularVelocity = Vector3.zero
	end

	-- One speed-capped step on the way to `waypoint`, never under the void floor.
	local function nextPosition(hrp, waypoint, reqSpeed, dt)
		local speed = math.clamp(tonumber(reqSpeed) or 74, 25, AC_LIMITS.movement.safeTweenMaxSpeed)
		local stepDt = math.clamp(tonumber(dt) or 0.016, 0.001, 0.05)
		local at = Route.step(hrp.Position, waypoint, speed * stepDt)
		return Vector3.new(at.X, at.Y, at.Z)
	end

	-- For code that is not on the travel service yet. walkOnly keeps the trip on foot speed, for
	-- leading an ally who has to follow.
	function Movement.stepTowardPoint(ch, hrp, goalPos, reqSpeed, dt, liftClearance, lookTarget, walkOnly)
		lookTarget = ParryEngine.getFacePoint() or lookTarget
		if not ch or not hrp or typeof(goalPos) ~= "Vector3" then return false, 999 end
		if isBlueFloatWindow(ch) or ch:GetAttribute("HeldAt") ~= nil then return false, 999 end
		local curPos = hrp.Position
		local safeGoal = Vector3.new(goalPos.X, math.max(goalPos.Y, AC_LIMITS.automation.voidFloorY), goalPos.Z)
		local totalDist = (safeGoal - curPos).Magnitude
		ctx.navigation:stop(FARM)
		local lease = arbiter:claim({
			owner = FARM, rung = Ladder.ACTIVITY, need = { "move" }, want = { "face", "collide" }, reason = "the farm is moving",
		})
		if not lease then return false, totalDist end
		if Movement.tryTeleport(ch, hrp, goalPos, walkOnly) then
			return false, (goalPos - curPos).Magnitude
		end

		local nextPos = nextPosition(hrp, Route.nextWaypoint(curPos, safeGoal, tonumber(liftClearance) or 0), reqSpeed, dt)
		if typeof(lookTarget) == "Vector3" and (lookTarget - nextPos).Magnitude > 0.25 then
			hrp.CFrame = CFrame.lookAt(nextPos, lookTarget)
		else
			local flatVec = Vector3.new(safeGoal.X - curPos.X, 0, safeGoal.Z - curPos.Z)
			local look = hrp.CFrame.LookVector
			local lookFlat = (flatVec.Magnitude > 0.5) and flatVec.Unit or Vector3.new(look.X, 0, look.Z)
			if lookFlat.Magnitude > 0.01 then
				hrp.CFrame = CFrame.lookAt(nextPos, nextPos + lookFlat.Unit)
			else
				hrp.CFrame = hrp.CFrame.Rotation + nextPos
			end
		end
		still(hrp)
		softLand(0.45)
		return (totalDist <= 3.4), totalDist
	end

	function Movement.armSoftLanding(durationSec)
		softLand(tonumber(durationSec) or 0.45)
	end

	function Movement.setFarmDriving(active)
		if active ~= true then
			ctx.navigation:stop(FARM)
			arbiter:release(FARM)
		end
		if Movement.farmDriving == (active == true) then return end
		Movement.farmDriving = (active == true)
		if not Movement.farmDriving then
			softLand(0.45)
			if not S.move.noclipEnabled and not Movement.tweenActive and not Movement.permaEvading then
				restoreCharacterCollision()
			end
		end
	end

	-- ------------------------------------------------------------ for the travel service

	local body = {}

	local function vector(at)
		return Vector3.new(at.X, at.Y, at.Z)
	end

	local function busyWith(ch)
		if LocalPlayer:GetAttribute("InRaid") ~= nil then return "a raid" end
		if tostring(LocalPlayer:GetAttribute("MissionCallId") or "") ~= "" then return "a job" end
		return isLocalInCombat(ch) and "a fight" or nil
	end

	function body.view()
		local ch, hrp = GameAdapter.getLocalCharacter()
		if not ch or not hrp or ch:GetAttribute("Died") then return nil end
		local held, typing = nil, nil
		if ch:GetAttribute("HeldAt") ~= nil then
			held = "something holds you"
		elseif LocalPlayer:GetAttribute("InCutscene") == true then
			held = "a cutscene"
		elseif isBlueFloatWindow(ch) then
			held = "you are being pulled"
		end
		if UserInputService:GetFocusedTextBox() ~= nil then
			typing = "you are typing"
		elseif LocalPlayer:GetAttribute("InMenu") == true then
			typing = "a menu is open"
		end
		local wantTeleport = S.move.travelMode == "Teleport"
		return {
			position = hrp.Position,
			held = held,
			typing = typing,
			busy = wantTeleport and busyWith(ch) or nil,
			wantTeleport = wantTeleport,
		}
	end

	-- straight: look right at `face` now, up or down too, as a fight needs; else turn flat and gradually
	function body.move(to, speed, dt, face, straight)
		local ch, hrp = GameAdapter.getLocalCharacter()
		if not ch or not hrp then return to end
		local goal = Vector3.new(to.X, math.max(to.Y, AC_LIMITS.automation.voidFloorY), to.Z)
		local nextPos = nextPosition(hrp, goal, speed, dt)
		local threat = ParryEngine.getFacePoint()
		local rotation = hrp.CFrame.Rotation
		if threat and (threat - nextPos).Magnitude > 0.25 then
			rotation = CFrame.lookAt(nextPos, threat).Rotation
		elseif straight and (face - nextPos).Magnitude > 0.25 then
			rotation = CFrame.lookAt(nextPos, face).Rotation
		elseif face then
			local flat = Vector3.new(face.X - nextPos.X, 0, face.Z - nextPos.Z)
			if flat.Magnitude > 0.25 then
				rotation = rotation:Lerp(CFrame.lookAt(Vector3.zero, flat), math.min(1, dt / TURN_SEC))
			end
		end
		hrp.CFrame = rotation + nextPos
		still(hrp)
		softLand(0.45)
		return nextPos
	end

	function body.hold(at)
		local _, hrp = GameAdapter.getLocalCharacter()
		if hrp then
			if not teleport.pin then hrp.CFrame = hrp.CFrame.Rotation + vector(at) end
			still(hrp)
			softLand(0.45)
		end
	end

	function body.release()
		softLand(0.5)
	end

	-- Only solid parts of the map: people and enemies are not floor.
	local function mapRay(from, direction)
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.RespectCanCollide = true
		params.FilterDescendantsInstances = { (GameAdapter.getLocalCharacter()) }
		for _ = 1, 4 do
			local hit = Workspace:Raycast(from, direction, params)
			local model = hit and hit.Instance:FindFirstAncestorOfClass("Model")
			if not hit or not model or not model:FindFirstChildOfClass("Humanoid") then return hit end
			params:AddToFilter(model)
		end
		return nil
	end

	function body.floorBelow(at)
		local hit = mapRay(vector(at) + Vector3.new(0, 3, 0), Vector3.new(0, -150, 0))
		return hit and hit.Position.Y or nil
	end

	function body.ceiling(from, stand, lift)
		if lift <= 0 or Route.flatDistance(from, stand) > CEILING_FROM then return false end
		local up = Vector3.new(0, lift, 0)
		return mapRay(vector(from), up) ~= nil or mapRay(vector(stand), up) ~= nil
	end

	function body.forbidden(at)
		local ch = GameAdapter.getLocalCharacter()
		return ch ~= nil and isForbidden(ch, vector(at))
	end

	function body.canTeleport(to)
		local ch, hrp = GameAdapter.getLocalCharacter()
		return ch ~= nil and hrp ~= nil and teleport.pin == nil and canJump(ch, hrp, vector(to))
	end

	function body.teleport(to)
		local _, hrp = GameAdapter.getLocalCharacter()
		if hrp then jump(hrp, vector(to)) end
	end

	function body.stream(at)
		stream(vector(at))
	end

	-- The table fills itself in; without a path `points` stays nil.
	function body.path(from, to)
		local result = { done = false, points = nil }
		regTask(task.spawn(function()
			local path = PathfindingService:CreatePath(PATH)
			local ok = pcall(path.ComputeAsync, path, vector(from), vector(to))
			if ok and path.Status == Enum.PathStatus.Success then
				local points = {}
				for _, waypoint in ipairs(path:GetWaypoints()) do
					points[#points + 1] = waypoint.Position
				end
				result.points = points
			end
			result.done = true
		end))
		return result
	end

	-- ------------------------------------------------------------ for the frame loop

	-- Before physics: nothing touches the character while `off`.
	local function applyCollision(ch, off)
		if off and ch then
			noclipActiveNow = true
			if not wallSweepOverridden and scene.WallSweepMod and type(scene.WallSweepMod.K) == "table" then
				wallSweepOrigOn = (scene.WallSweepMod.K.On ~= false)
				scene.WallSweepMod.K.On = false
				wallSweepOverridden = true
			end
			bindCachedCharParts(ch)
			for i = 1, #cachedCharParts do
				local part = cachedCharParts[i]
				if part and part.Parent then
					if savedCanCollide[part] == nil then
						savedCanCollide[part] = part.CanCollide
					end
					if part.CanCollide then
						part.CanCollide = false
					end
				end
			end
		elseif noclipActiveNow or wallSweepOverridden then
			restoreCharacterCollision()
		end
	end

	-- Before physics: no fall speed builds up while something moves the character, and a soft end after.
	local function cushionFall(ch, hrp, moving)
		if not (moving or os.clock() < softLandUntil) then return end
		if ch:GetAttribute("HeldAt") ~= nil or isBlueFloatWindow(ch) then return end
		if moving then
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero
		elseif hrp.AssemblyLinearVelocity.Y < -18 then
			-- Soft-landing cushion so FallDamage.luau (Y < -40) never triggers after dismount
			local v = hrp.AssemblyLinearVelocity
			hrp.AssemblyLinearVelocity = Vector3.new(v.X * 0.5, -12, v.Z * 0.5)
		end
	end

	local function cancelJump(forget)
		teleport.pin = nil
		if forget then teleport.checkUntil = 0 end
	end

	Movement.isBlueFloatWindow = isBlueFloatWindow
	scene.restoreCharacterCollision = restoreCharacterCollision
	ctx.mover = {
		body = body,
		softLand = softLand,
		isForbidden = isForbidden,
		applyCollision = applyCollision,
		cushionFall = cushionFall,
		stepTeleportPin = stepTeleportPin,
		cancelJump = cancelJump,
		isJumping = function() return teleport.pin ~= nil end,
	}
end
