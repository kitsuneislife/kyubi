-- Uses hotbar moves in a fight: decide/moves picks one, and what the game does next tells whether it worked.
return function(ctx)
	local farm = ctx.farm
	local Players = game:GetService("Players")
	local Moves = require("../decide/moves")
	local Targets = require("../decide/targets")
	local LocalPlayer = ctx.LocalPlayer
	local AC_LIMITS = ctx.AC_LIMITS
	local S = ctx.S
	local GameAdapter = ctx.GameAdapter
	local ParryEngine = ctx.ParryEngine
	local missionState = farm.missionState

	local GROUP_REACH, BYSTANDER_REACH = 14, 20
	local ANSWER_SEC = 0.6 -- an accepted move shows its cooldown or its cost by then
	local STALE_SEC = 1.5 -- the fight stopped in between, so nothing can be told

	local memory = Moves.missMemory()
	local fired = nil -- { tool, name, at, energy, cost }
	local showsCooldown = {} -- [move name] = true once the game showed a cooldown for it

	ctx.regConn(LocalPlayer.CharacterAdded:Connect(function()
		memory, fired, showsCooldown = Moves.missMemory(), nil, {}
	end))

	-- Whether the last move worked. A free move that never showed a cooldown can't be told, and passes
	local function settleLast(defState, now)
		if not fired then return end
		local _, why = GameAdapter.isAbilityToolReady(fired.tool, false)
		if why == "cooldown" then showsCooldown[fired.name] = true end
		local energy = ctx.Character.profile().energyNow
		local paid = fired.cost > 0 and fired.energy ~= nil and energy ~= nil and energy < fired.energy
		local elapsed = now - fired.at
		if defState.stunned or elapsed >= STALE_SEC then fired.unclear = true end
		local canTell = not fired.unclear and (showsCooldown[fired.name] or (fired.cost > 0 and fired.energy ~= nil))
		local landed = why == "cooldown" or paid or (elapsed >= ANSWER_SEC and not canTell)
		local skipped = memory:settle(landed, now)
		if skipped then
			ctx.hub.print(("[KyubiCalamity] %s isn't responding. Skipped for a minute"):format(skipped))
		end
		if landed or elapsed >= ANSWER_SEC then fired = nil end
	end

	-- Hostiles close to the target, itself included, and whether someone who must not be hit is close too
	local function lookAround(target, targetPos, myChar, sharedFight, now)
		local enemies, bystander = 1, false
		for _, model in ipairs(farm.getEntityCandidates(os.clock())) do
			local root = model ~= target and model ~= myChar and GameAdapter.getModelRoot(model)
			local distance = root and (root.Position - targetPos).Magnitude or math.huge
			if distance <= GROUP_REACH and farm.isHostilePvETarget(model, myChar, false, now) then
				enemies += 1
			elseif distance <= BYSTANDER_REACH then
				local _, _, why = Targets.isHostile(
					GameAdapter.describeEntity(model, missionState.friendlyModels[model] == true), false)
				bystander = bystander or why == "friendly" or why == "peaceful"
			end
		end
		-- In a job or a raid the players close by are allies
		for _, player in ipairs(sharedFight and {} or Players:GetPlayers()) do
			local root = player ~= LocalPlayer and player.Character and GameAdapter.getModelRoot(player.Character)
			if root and (root.Position - targetPos).Magnitude <= BYSTANDER_REACH then bystander = true end
		end
		return enemies, bystander
	end

	-- Fires the best move on the target. Returns true when one was fired
	function farm.useMove(target, targetPos, myChar, defState, now)
		settleLast(defState, now)
		if fired or defState.inAction or defState.stunned or now - farm.lastSkillAt < AC_LIMITS.automation.skillGapSec then
			return false
		end
		local settings = ctx.Character.moveSettings()
		if settings.mode == "none" or (settings.mode == "picks" and next(settings.picks or {}) == nil) then return false end

		local profile = ctx.Character.profile()
		local inJob = missionState.active == true
		local enemies, bystander = 1, false
		if Moves.hasReady(profile, settings) then
			enemies, bystander = lookAround(target, targetPos, myChar, inJob or farm.RaidHelper.isActive(), now)
		end
		local move, _, unpaid = Moves.pickMove(profile, {
			now = now,
			inJob = inJob,
			isBoss = Targets.isBoss(GameAdapter.describeEntity(target, false)),
			civilianNear = bystander,
			enemiesNear = enemies,
			targetStaggered = now < (ParryEngine.staggeredUntil[target] or 0),
			keepBurst = S.parry.enabled and S.parry.comboBreaker,
		}, settings, memory)
		if unpaid then farm.moveUnpaidAt = now end
		if not move or not GameAdapter.pressMove(move, targetPos) then return false end

		farm.lastSkillAt = now
		fired = { tool = move.tool, name = move.name, at = now, energy = profile.energyNow, cost = move.cost or 0 }
		memory:fired(move, now)
		return true
	end
end
