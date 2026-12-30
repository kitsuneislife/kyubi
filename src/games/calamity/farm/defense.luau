-- When farming yields to parry, dodge or healing.
return function(ctx)
	local Guard = require("../decide/guard")
	local MoveRules = require("../decide/move-rules")
	local farm = ctx.farm
	local S = ctx.S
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
	local DODGE_ONLY, PARRY_ONLY = "Dodge Only", "Parry Only"

	-- Waiting is only worth it when a defense will come: without one it just gets us hit
	local function willDefend(threat)
		local mode = S.parry.mode
		return (Guard.willDefend({
			parryOn = S.parry.enabled == true,
			chanceFailed = threat ~= nil and threat.chanceChecked == true and not threat.chancePassed,
			canGuard = mode ~= DODGE_ONLY and ctx.Character.profile().canGuard
				and not (threat and (threat.unparryable or threat.isGrab)),
			canDodge = mode ~= PARRY_ONLY and GameAdapter.getDefenseState().canDodge == true,
		}))
	end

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
				if eta >= -0.06 and eta <= yieldWindow and (th.lastDist or 0) <= (th.reach or 9) + 14 and willDefend(th) then
					return true, (th.unparryable and "rolling" or "incoming_attack")
				end
			end
		end
		-- A charged hit can land any moment, and our own punch would leave us open for it
		local _, myHrp = GameAdapter.getLocalCharacter()
		for model, till in pairs(ParryEngine.chargingUntil) do
			local root = now < till and model.Parent and GameAdapter.getModelRoot(model)
			if root and myHrp and (root.Position - myHrp.Position).Magnitude <= 16 and willDefend(nil) then
				return true, "incoming_attack"
			end
		end
		return false, nil
	end

	-- Attributes the game puts on someone inside a domain. The spelling of DeadlySentencing is a guess
	-- from the others; its veil is found either way
	local DOMAIN_KEYWORDS = {
		"MalevolentShrine", "UnlimitedVoid", "ChimeraShadowGarden",
		"CoffinoftheIronMountain", "TimeCellMoonPalace", "AuthenticMutualLove", "DeadlySentencing",
	}
	local DOMAIN_NEAR_STUDS = 85
	local DOMAIN_ANSWER_GAP_SEC = 6
	local DOMAIN_WARNING_GAP_SEC = 60
	local warnedNoAnswerAt = -math.huge

	local function isInEnemyDomain(myChar, myPos)
		local world = Workspace:FindFirstChild("World")
		local veils = world and world:FindFirstChild("Veils")
		local ownOrPlayers = false
		for _, veil in ipairs(veils and veils:GetChildren() or {}) do
			local pos = veil:GetAttribute("Domain") == true and Movement.getModelPos(veil)
			if pos and (pos - myPos).Magnitude <= DOMAIN_NEAR_STUDS then
				local owner = tonumber(veil:GetAttribute("OwnerUserId"))
				local isPlayers = owner ~= nil and owner > 0
				if not isPlayers or (owner ~= LocalPlayer.UserId and S.parry.parryPlayers == true) then
					return true
				end
				ownOrPlayers = true
			end
		end
		-- The attributes don't say whose domain it is, so a veil that does goes first
		if ownOrPlayers then return false end
		for _, name in ipairs(DOMAIN_KEYWORDS) do
			if LocalPlayer:GetAttribute(name) ~= nil or myChar:GetAttribute(name) ~= nil then return true end
		end
		return false
	end

	local function checkAutoSimpleDomain(myChar, myPos, now)
		if ctx.store and ctx.store:get("CombatSimpleDomain") == false then return end
		if (now - farm.lastSimpleDomAt) < DOMAIN_ANSWER_GAP_SEC then return end
		if myChar:GetAttribute("SimpleDomain") == true or not isInEnemyDomain(myChar, myPos) then return end
		for _, name in ipairs(MoveRules.DOMAIN_GUARDS) do
			if GameAdapter.fireHotbarMove(name) then
				farm.lastSimpleDomAt = now
				return
			end
		end
		if now - warnedNoAnswerAt > DOMAIN_WARNING_GAP_SEC then
			warnedNoAnswerAt = now
			ctx.hub.print("[KyubiCalamity] in a domain with no answer ready")
		end
	end

	farm.checkAutoSimpleDomain = checkAutoSimpleDomain
end
