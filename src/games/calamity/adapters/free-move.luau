-- Fly and Speed Boost: one frame of each. Who may move is decided in activities/movement-loop.
return function(ctx)
	local scene = ctx.scene
	local Workspace = game:GetService("Workspace")
	local UserInputService = game:GetService("UserInputService")
	local S = ctx.S
	local limits = ctx.AC_LIMITS.movement
	local mover = ctx.mover
	local Movement = scene.Movement
	local GameAdapter = ctx.GameAdapter

	-- Camera-guided, no body movers (<= 95 studs/s, Nue fast flight ceiling 96.2)
	function mover.stepFly(ch, hrp, hum, stepDt)
		if Movement.isBlueFloatWindow(ch) then return end
		local cam = Workspace.CurrentCamera
		if not cam then return end

		local fwd, right, up = 0, 0, 0
		local typing = (UserInputService:GetFocusedTextBox() ~= nil) or GameAdapter.isMenuBlocked()
		if not typing then
			if UserInputService:IsKeyDown(Enum.KeyCode.W) then fwd = fwd + 1 end
			if UserInputService:IsKeyDown(Enum.KeyCode.S) then fwd = fwd - 1 end
			if UserInputService:IsKeyDown(Enum.KeyCode.D) then right = right + 1 end
			if UserInputService:IsKeyDown(Enum.KeyCode.A) then right = right - 1 end
			if UserInputService:IsKeyDown(Enum.KeyCode.Space) then up = up + 1 end
			if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) or UserInputService:IsKeyDown(Enum.KeyCode.LeftAlt) then
				up = up - 1
			end
		end

		local camCF = cam.CFrame
		local moveVec = (camCF.LookVector * fwd) + (camCF.RightVector * right) + Vector3.new(0, up, 0)
		if moveVec.Magnitude < 0.05 and not typing and hum.MoveDirection.Magnitude > 0.05 then
			-- Mobile / gamepad thumbstick fallback
			moveVec = hum.MoveDirection + Vector3.new(0, camCF.LookVector.Y * hum.MoveDirection.Magnitude, 0)
		end

		local flySpeed = math.clamp(tonumber(S.move.flySpeed) or 72, 20, limits.safeFlyMaxSpeed)
		local curPos = hrp.Position
		local nextPos = curPos
		if moveVec.Magnitude > 0.05 then
			nextPos = curPos + (moveVec.Unit * (flySpeed * stepDt))
			if not S.move.noclipEnabled and scene.WallSweepMod and type(scene.WallSweepMod.Clear) == "function" then
				local okCl, cleared = pcall(scene.WallSweepMod.Clear, ch, hrp, curPos, nextPos)
				if okCl and typeof(cleared) == "Vector3" then
					nextPos = cleared
				end
			end
		end

		local flatLook = Vector3.new(camCF.LookVector.X, 0, camCF.LookVector.Z)
		if flatLook.Magnitude > 0.01 then
			hrp.CFrame = CFrame.lookAt(nextPos, nextPos + flatLook.Unit)
		else
			hrp.CFrame = hrp.CFrame.Rotation + nextPos
		end
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.AssemblyAngularVelocity = Vector3.zero
		mover.softLand(0.45)
	end

	-- On the ground (<= 65 studs/s; the game's controller resets WalkSpeed on PreRender)
	function mover.stepSpeedBoost(ch, hrp, hum, stepDt)
		if S.move.speedEnabled and hum.MoveDirection.Magnitude > 0.05 then
			if not GameAdapter.isMenuBlocked()
				and not GameAdapter.ourBlockHeld
				and ch:GetAttribute("Limp") ~= true
				and ch:GetAttribute("Kneeling") ~= true
			then
				local wantSpeed = math.clamp(tonumber(S.move.walkSpeed) or 42, 20, limits.safeWalkBoostMax)
				local curWalk = math.max(tonumber(hum.WalkSpeed) or 16, 0)
				local extra = wantSpeed - curWalk
				if extra > 0.5 then
					local flatDir = Vector3.new(hum.MoveDirection.X, 0, hum.MoveDirection.Z)
					if flatDir.Magnitude > 0.05 then
						local curPos = hrp.Position
						local nextPos = curPos + (flatDir.Unit * (extra * stepDt))
						if not S.move.noclipEnabled and scene.WallSweepMod and type(scene.WallSweepMod.Clear) == "function" then
							local okCl, cleared = pcall(scene.WallSweepMod.Clear, ch, hrp, curPos, nextPos)
							if okCl and typeof(cleared) == "Vector3" then
								nextPos = cleared
							end
						end
						hrp.CFrame = hrp.CFrame.Rotation + nextPos
					end
				end
			end
		end
	end
end
