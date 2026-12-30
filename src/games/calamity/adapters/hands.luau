-- What the activities do with the character: go somewhere, stand still, fight one foe, press a prompt. The
-- activities stay free of Roblox so their specs run without it; the queue calls update once per frame.
return function(ctx)
	local farm = ctx.farm
	local LocalPlayer = ctx.LocalPlayer
	local Movement = ctx.Movement
	local DEFEND_RANGE = 85 -- studs, 3.4's self-defense
	local FIGHT_FRESH = 1 -- seconds after the last blow that still count as fighting

	local Hands = {}
	ctx.Hands = Hands
	local char, root, tickDt, tickNow = nil, nil, 0, 0
	local foughtAt = -math.huge
	local me = nil

	function Hands.update(character, hrp, humanoid, dt, now)
		char, root, tickDt, tickNow = character, hrp, dt, now
		me = {
			life = character,
			character = character,
			at = hrp.Position,
			health = humanoid.Health / math.max(humanoid.MaxHealth, 1) * 100,
			level = tonumber(LocalPlayer:GetAttribute("Level")) or 1,
			inCombat = Movement.isLocalInCombat(character) == true,
		}
	end

	function Hands.me()
		return me
	end

	function Hands.gap(at)
		return (at - root.Position).Magnitude
	end

	function Hands.between(a, b)
		return (a - b).Magnitude
	end

	function Hands.go(goal)
		farm.dismountUnderneathIfNeeded(char, root)
		goal.speed = math.min(goal.speed or math.huge, ctx.S.move.tweenSpeed)
		return Movement.farmTravel(goal)
	end

	function Hands.stay()
		farm.dismountUnderneathIfNeeded(char, root)
		Movement.setFarmDriving(false)
	end

	-- One tick of fighting it. False when it is gone or no longer worth it.
	function Hands.fight(foe)
		local ok, foeRoot, health, most = farm.isHostilePvETarget(foe.model, char, false, tickNow)
		if not ok then return false end
		foughtAt = tickNow
		local keep = farm.engageEnemy(char, root, foe.model, foeRoot, health, most, tickDt, tickNow)
		return keep, farm.Automation.status
	end

	function Hands.fighting()
		return tickNow - foughtAt < FIGHT_FRESH and farm.engagedTarget ~= nil
	end

	-- Fights back against what hurt us. Every state that waits calls this first.
	function Hands.defend()
		local model = farm.scanNearestEnemy(char, root.Position, DEFEND_RANGE, "none", tickNow, true)
		if not model then return false end
		return Hands.fight({ model = model })
	end

	function Hands.press(prompt)
		return ctx.Prompts.trigger(prompt, tickNow)
	end
end
