-- Domain expansions.
return function(ctx)
	local parry = ctx.parry
	local Workspace = game:GetService("Workspace")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S
	local isAliveEpoch = ctx.isAliveEpoch
	local regConn = ctx.regConn
	local ParryEngine = parry.ParryEngine
	local GameAdapter = ctx.GameAdapter
	local newThreatId = parry.newThreatId
	local sampleJitterSec = parry.sampleJitterSec

	-- ========================================================================
	-- DOMAIN RADIUS LOOKUP & HOLLOW NUKE REMOTE LISTENER
	-- ========================================================================
	local function getLiveDomainRadius(attacker, fallbackRadius)
		local world = Workspace:FindFirstChild("World")
		local domains = world and world:FindFirstChild("Domains")
		if not domains then return fallbackRadius end
		local attRoot = attacker and GameAdapter.getModelRoot(attacker)
		local attPos = attRoot and attRoot.Position
		for _, dom in ipairs(domains:GetChildren()) do
			local r = tonumber(dom:GetAttribute("Radius"))
			if r and r > 10 then
				local center = dom:GetAttribute("Center")
				if (not attPos) or (typeof(center) == "Vector3" and (center - attPos).Magnitude <= 35) then
					return r
				end
			end
		end
		return fallbackRadius
	end

	local function bindHollowNukeRemote()
		local rem = ReplicatedStorage:FindFirstChild("HollowNukeFX")
		if not rem or not rem:IsA("RemoteEvent") then return end
		regConn(rem.OnClientEvent:Connect(function(action, payload)
			if not isAliveEpoch() or (not S.parry.enabled and not S.parry.showHitboxes) then return end
			ctx.elevateThread()
			if action == "Stop" then
				ParryEngine.activeThreats["HOLLOW_NUKE"] = nil
				return
			end
			if action ~= "Cast" or type(payload) ~= "table" or not S.parry.parryAoE then return end
			local myChar = LocalPlayer.Character
			local caster = payload.Caster or payload.Character
			if caster == myChar or payload.Character == myChar then return end
			local category = "unknown"
			if typeof(caster) == "Instance" then
				if caster:IsA("Player") then caster = caster.Character end
				local allowed
				category, allowed = ParryEngine.classifyEntity(caster, true)
				if not allowed then return end
			end
			local center = payload.Center or payload.Origin
			if typeof(center) ~= "Vector3" then return end
			local timing = type(payload.Timing) == "table" and payload.Timing or nil
			local boomAt = timing and tonumber(timing.BoomAt) or 2.2
			local radius = tonumber(payload.Radius) or 65.0
			local now = os.clock()
			ParryEngine.activeThreats["HOLLOW_NUKE"] = {
				id                 = newThreatId(),
				key                = "HOLLOW_NUKE",
				replKey            = "HollowNukeFX",
				channel            = "REPL_AOE",
				attacker           = caster,
				attName            = typeof(caster) == "Instance" and caster.Name or "Limitless",
				entityCat          = category,
				origin             = center,
				dir                = Vector3.new(0, 0, -1),
				hitTime            = now + math.clamp(boomAt, 0.25, 6.0),
				bornAt             = now,
				hitTimeLockedByRepl = true,
				src                = "Limitless:HollowNuke",
				reach              = radius,
				width              = radius,
				shape              = "circle",
				resp               = "dodge",
				unparryable        = true,
				blockBypass        = true,
				preferLateral      = true,
				jitterSec          = sampleJitterSec(),
			}
		end))
	end

	parry.getLiveDomainRadius = getLiveDomainRadius
	parry.bindHollowNukeRemote = bindHollowNukeRemote
end
