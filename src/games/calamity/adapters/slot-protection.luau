-- Perma-death slot protection (off by default; skipped on infinite slots and in raids).
-- Moved out of world/travel.luau as it was: behaviour unchanged, not to be extended.
return function(ctx)
	local scene = ctx.scene
	local Workspace = game:GetService("Workspace")
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S
	local mover = ctx.mover
	local Guards = scene.Guards
	local Movement = scene.Movement
	local GameAdapter = ctx.GameAdapter
	local isLocalInCombat = Movement.isLocalInCombat

	-- Returns true while it owns this frame
	function mover.stepSlotProtection(ch, hrp, hum, stepDt)
		local lifeMode = tostring(LocalPlayer:GetAttribute("LifeMode") or ""):lower()
		if S.guard.permaProtect and lifeMode ~= "infinite" and ctx.PlaceRole == "gameplay" and not Guards.hopping then
			local hpRatio = hum.Health / math.max(hum.MaxHealth, 1)
			local isDownedRisk = (ch:GetAttribute("Limp") == true and hpRatio <= 0.30) or (hpRatio > 0 and hpRatio <= 0.16)
			local inCombatNow = isLocalInCombat(ch)

			if Movement.permaEvading then
				if hpRatio >= 0.62 and not isDownedRisk then
					Movement.permaEvading = false
					mover.softLand(0.5)
				elseif not inCombatNow then
					Movement.permaEvading = false
					ctx.logEvent("Slot protected", "Combat cleared during evade, switching server.")
					ctx.notify("Slot Protected", "Out of combat, switching server.", 5)
					Guards.serverHop()
					return true
				else
					-- Hold safely above danger while keeping velocity 0 so nobody can Grip/Execute us
					local capSkyY = math.max(360, hrp.Position.Y + 60)
					local safeSkyPos = Vector3.new(hrp.Position.X, math.min(math.max(hrp.Position.Y, 40) + math.min(78 * stepDt, 3.5), capSkyY), hrp.Position.Z)
					hrp.CFrame = hrp.CFrame.Rotation + safeSkyPos
					hrp.AssemblyLinearVelocity = Vector3.zero
					hrp.AssemblyAngularVelocity = Vector3.zero
					mover.softLand(0.5)
					return true
				end
			elseif isDownedRisk and (LocalPlayer:GetAttribute("InRaid") == nil or LocalPlayer:GetAttribute("InRaid") == false) then
				-- Confirm an active threat exists within 65 studs before triggering emergency escape
				local nearThreat = inCombatNow
				if not nearThreat then
					local world = Workspace:FindFirstChild("World")
					local ents = world and world:FindFirstChild("Entities")
					for _, m in ipairs(ents and ents:GetChildren() or {}) do
						if m ~= ch and m:IsA("Model") then
							local r = GameAdapter.getModelRoot(m)
							if r and (r.Position - hrp.Position).Magnitude <= 65 then
								nearThreat = true
								break
							end
						end
					end
				end
				if nearThreat then
					if Movement.tweenActive then Movement.stopTween("Emergency Slot Save") end
					if not inCombatNow then
						ctx.logEvent("Slot protected", ("Critical HP (%d%%), switching server."):format(math.floor(hpRatio * 100)))
						ctx.notify("Slot Protected", "Critical HP, switching server.", 5)
						Guards.serverHop()
						return true
					else
						Movement.permaEvading = true
						ctx.notify("Slot Protection", "Critical HP in combat, evading upward.", 5)
						return true
					end
				end
			end
		elseif Movement.permaEvading then
			Movement.permaEvading = false
		end
		return false
	end
end
