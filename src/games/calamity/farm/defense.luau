-- When farming yields to parry, dodge or healing.
return function(ctx)
	local farm = ctx.farm
	local Workspace = game:GetService("Workspace")
	local LocalPlayer = ctx.LocalPlayer
	local AC_LIMITS = ctx.AC_LIMITS
	local Automation = farm.Automation
	local GameAdapter = ctx.GameAdapter
	local ParryEngine = ctx.ParryEngine
	local Minigames = ctx.Minigames
	local Movement = ctx.Movement

	-- ========================================================================
	-- DEFENSE-FIRST YIELD & AUTO SIMPLE DOMAIN (EC-011..EC-020)
	-- ========================================================================
	function Automation.shouldYieldToDefense(now)
		if GameAdapter.ourBlockHeld then
			return true, "blocking"
		end
		if Minigames and Minigames.isBusy(now) then
			return true, "qte"
		end
		local lim = AC_LIMITS.automation
		if (now - (GameAdapter.lastDashFireAt or 0)) < lim.dodgeYieldSec then
			return true, "rolling"
		end
		local pingExtra = (ctx.getPingMs() * 0.001) + 0.12
		local yieldWindow = lim.parryYieldEtaSec + pingExtra
		for _, th in pairs(ParryEngine.activeThreats or {}) do
			if type(th) == "table" and not th.triggered and type(th.hitTime) == "number" then
				local eta = th.hitTime - now
				if eta >= -0.06 and eta <= yieldWindow and (th.lastDist or 0) <= (th.reach or 9) + 14 then
					return true, (th.unparryable and "rolling" or "incoming_attack")
				end
			end
		end
		-- A charged hit can land any moment, and our own punch would leave us open for it
		local _, myHrp = GameAdapter.getLocalCharacter()
		for model, till in pairs(ParryEngine.chargingUntil) do
			local root = now < till and model.Parent and GameAdapter.getModelRoot(model)
			if root and myHrp and (root.Position - myHrp.Position).Magnitude <= 16 then
				return true, "incoming_attack"
			end
		end
		return false, nil
	end

	local DOMAIN_KEYWORDS = {
		"MalevolentShrine", "UnlimitedVoid", "ChimeraShadowGarden",
		"CoffinoftheIronMountain", "TimeCellMoonPalace", "AuthenticMutualLove",
	}
	local function checkAutoSimpleDomain(myChar, myPos, now)
		if (now - farm.lastSimpleDomAt) < 6.0 then return end
		if myChar:GetAttribute("SimpleDomain") == true then return end
		local domainNear = false
		for _, kw in ipairs(DOMAIN_KEYWORDS) do
			if LocalPlayer:GetAttribute(kw) ~= nil or myChar:GetAttribute(kw) ~= nil then
				domainNear = true
				break
			end
		end
		if not domainNear then
			local world = Workspace:FindFirstChild("World")
			local veils = world and world:FindFirstChild("Veils")
			for _, v in ipairs(veils and veils:GetChildren() or {}) do
				if v:GetAttribute("Domain") == true and v:GetAttribute("OwnerUserId") ~= LocalPlayer.UserId then
					local p = Movement.getModelPos(v)
					if p and (p - myPos).Magnitude <= 85 then
						domainNear = true
						break
					end
				end
			end
		end
		if domainNear then
			for _, sdName in ipairs({ "Simple Domain", "Hollow Wicker Basket", "Falling Blossom Emotion" }) do
				local ok = GameAdapter.fireHotbarMove(sdName)
				if ok then
					farm.lastSimpleDomAt = now
					return
				end
			end
		end
	end

	farm.checkAutoSimpleDomain = checkAutoSimpleDomain
end
