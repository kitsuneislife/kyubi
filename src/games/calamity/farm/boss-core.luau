-- Picks up the boss core.
return function(ctx)
	local farm = ctx.farm
	local Workspace = game:GetService("Workspace")
	local AC_LIMITS = ctx.AC_LIMITS
	local S = ctx.S
	local Automation = farm.Automation
	local Movement = ctx.Movement
	local dismountUnderneathIfNeeded = farm.dismountUnderneathIfNeeded

	-- ========================================================================
	-- AUTO PICK UP BOSS CORE
	-- Source: the user's CoreFinder report (PlaceVersion 1346): after a boss died a MeshPart named "Core" appeared at
	-- Workspace.World.BossRemnant.Core, and nothing else (no ProximityPrompt, ClickDetector or TouchTransmitter was recorded under it).
	-- So the core is collected by reaching it. The script moves onto it and also fires a touch if the executor has firetouchinterest.
	-- NOT verified in game: whether walking onto it is enough is the open point.
	-- ========================================================================
	Automation.core = {
		at = -1, parts = {}, lastTouch = 0, active = false, promptOf = {}, sealAt = -10, lastPrompt = 0,
		skipUntil = setmetatable({}, { __mode = "k" }),
		since     = setmetatable({}, { __mode = "k" }),
		radius = 130, giveUpSec = 14,
	}

	function Automation.coreParts(now)
		local c = Automation.core
		if now - c.at < 0.25 then return c.parts end
		c.at = now
		table.clear(c.parts)
		table.clear(c.promptOf)
		local world = Workspace:FindFirstChild("World")
		local anyRemnant = false
		if world then
			for _, rem in ipairs(world:GetChildren()) do
				if rem.Name == "BossRemnant" then
					anyRemnant = true
					local core = rem:FindFirstChild("Core", true)
					if core and core:IsA("BasePart") then
						c.parts[#c.parts + 1] = core
					end
					-- The video of another script shows an [E] "Break the seal" prompt on "<Boss>'s Remnant" that pays Curse EXP.
					-- Any prompt under the remnant counts; the text match below catches a prompt kept somewhere else.
					for _, d in ipairs(rem:GetDescendants()) do
						if d:IsA("ProximityPrompt") and d.Enabled then
							local pp = d.Parent
							if pp and pp:IsA("Attachment") then pp = pp.Parent end
							if pp and pp:IsA("BasePart") and not c.promptOf[pp] then
								c.promptOf[pp] = d
								c.parts[#c.parts + 1] = pp
							end
						end
					end
				end
			end
		end
		if anyRemnant and (now - c.sealAt) >= 2.5 then
			c.sealAt = now
			c.sealList = {}
			for _, d in ipairs(Workspace:GetDescendants()) do
				if d:IsA("ProximityPrompt") and d.Enabled then
					local txt = (tostring(d.ActionText) .. " " .. tostring(d.ObjectText)):lower()
					if txt:find("seal", 1, true) or txt:find("remnant", 1, true) then
						c.sealList[#c.sealList + 1] = d
					end
				end
			end
		end
		if anyRemnant and c.sealList then
			for _, d in ipairs(c.sealList) do
				if d.Parent and d.Enabled then
					local pp = d.Parent
					if pp:IsA("Attachment") then pp = pp.Parent end
					if pp and pp:IsA("BasePart") and not c.promptOf[pp] then
						c.promptOf[pp] = d
						c.parts[#c.parts + 1] = pp
					end
				end
			end
		end
		return c.parts
	end

	-- true while it is busy getting a core
	function Automation.stepCore(myChar, myHrp, dt, now)
		local c = Automation.core
		if S.farm.autoCore == false then return false end
		local best, bestPos, bestDist = nil, nil, c.radius
		for _, part in ipairs(Automation.coreParts(now)) do
			if part.Parent and (c.skipUntil[part] or 0) <= now then
				local p = part.Position
				if p.Y >= AC_LIMITS.automation.voidFloorY then
					local d = (p - myHrp.Position).Magnitude
					if d < bestDist then
						best, bestPos, bestDist = part, p, d
					end
				end
			end
		end
		if not best then
			if c.active then
				c.active = false
				Movement.setFarmDriving(false)
			end
			return false
		end
		c.since[best] = c.since[best] or now
		if now - c.since[best] > c.giveUpSec then
			c.skipUntil[best] = now + 60
			c.since[best] = nil
			c.active = false
			Movement.setFarmDriving(false)
			return false
		end
		c.active = true
		dismountUnderneathIfNeeded(myChar, myHrp)
		-- "near" stays on it until it is collected
		local travel, text = Movement.farmTravel({
			kind = "near", key = "boss core", label = "the boss core", at = bestPos, reach = 2, height = 1, lift = 0,
			speed = S.move.tweenSpeed,
			find = function() return if best.Parent then { position = best.Position } else nil end,
		})
		if travel == "paused" or travel == "waiting" then
			Automation.status = text
			return true
		elseif travel == "aside" then
			c.skipUntil[best] = now + 60
			c.active = false
			Movement.setFarmDriving(false)
			return false
		end
		local sealPrompt = c.promptOf[best]
		if sealPrompt then
			if bestDist <= math.min(tonumber(sealPrompt.MaxActivationDistance) or 10, 9) and (now - c.lastPrompt) >= 0.6 and type(fireproximityprompt) == "function" then
				c.lastPrompt = now
				pcall(function()
					sealPrompt.HoldDuration = 0
					fireproximityprompt(sealPrompt)
				end)
			end
			Automation.status = ("Breaking boss seal (%dm)"):format(math.floor(bestDist + 0.5))
			return true
		end
		if bestDist <= 7 and (now - c.lastTouch) >= 0.4 and type(firetouchinterest) == "function" then
			c.lastTouch = now
			pcall(function()
				firetouchinterest(myHrp, best, 0)
				firetouchinterest(myHrp, best, 1)
			end)
		end
		Automation.status = ("Picking up boss core (%dm)"):format(math.floor(bestDist + 0.5))
		return true
	end
end
