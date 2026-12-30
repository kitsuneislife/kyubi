-- Boss farm: reads the bosses, lets decide/boss-plan choose, goes there, challenges and fights.
return function(ctx)
	local farm = ctx.farm
	local Workspace = game:GetService("Workspace")
	local CollectionService = game:GetService("CollectionService")
	local Players = game:GetService("Players")
	local LocalPlayer = ctx.LocalPlayer
	local BossPlan = require("../decide/boss-plan")
	local BossNames = require("./boss-names")
	local S = ctx.S
	local Automation = farm.Automation
	local Movement = ctx.Movement
	local sustainState = farm.sustainState
	local dismountUnderneathIfNeeded = farm.dismountUnderneathIfNeeded
	local triggerPromptSafe = farm.triggerPromptSafe
	local findFirstEnabledPrompt = farm.findFirstEnabledPrompt
	local isHostilePvETarget = farm.isHostilePvETarget
	local engageEnemy = farm.engageEnemy

	-- ========================================================================
	-- BOSS FARM
	-- ========================================================================
	local function journalBosses()
		local journal = ctx.scene.JournalMod
		return journal and type(journal.Bosses) == "table" and journal.Bosses or {}
	end

	local function isBossTargetEnabled(nameOrKey)
		local bt = type(S.farm.bossTargets) == "table" and S.farm.bossTargets or nil
		if not bt then return true end
		return BossNames.isSelected(journalBosses(), bt, nameOrKey)
	end

	local ASIDE_SEC = 120 -- a boss that could not be reached or started (FSM-3)
	local LIVE_RANGE = 2600 -- studs
	local CHALLENGE_SEC = 20 -- chosen here: the prompt, the room question and its loading take less
	local FIGHT_END_SEC = 12 -- [one author] docs: game-automation B2
	local skipUntil = {} -- [boss key] = clock
	local fighting = nil -- the live boss of the last step: a started fight is not left for a better one
	local challengedAt = nil
	local fightLostAt = nil -- since when our boss fight shows no boss

	local function rules()
		return {
			level = tonumber(LocalPlayer:GetAttribute("Level")),
			fullRewardOnly = ctx.setting("FarmBossSkipRewardCd") == true,
			-- Reroll chooses its boss by its own rules
			aboveLevel = ctx.setting("FarmBossAboveLevel") == true or S.farm.rerollFarm == true,
		}
	end

	-- Bosses other players are fighting now (docs: game-automation B3). A party's fight is ours too
	local function takenBosses(myChar)
		local mine = myChar:GetAttribute("InBossFight")
		local taken = {}
		for _, player in ipairs(Players:GetPlayers()) do
			local char = player ~= LocalPlayer and player.Character
			local fight = char and char:GetAttribute("InBossFight")
			if type(fight) == "string" and fight ~= mine then taken[fight:lower()] = true end
		end
		return taken
	end

	-- The chosen bosses, as decide/boss-plan reads them, and the statuses by key
	local function chosenBosses(myChar, refPos, now)
		local list, statusOf = {}, {}
		local taken = takenBosses(myChar)
		for _, b in ipairs(Movement.getBossStatuses(false)) do
			if isBossTargetEnabled(b.name) or isBossTargetEnabled(b.key) then
				statusOf[b.key] = b
				local placed = typeof(b.pos) == "Vector3" and b.pos.Magnitude >= 25
				list[#list + 1] = {
					key = b.key,
					name = b.name,
					level = BossPlan.levelOf(b.key, b.name),
					distance = placed and (b.pos - refPos).Magnitude or nil,
					isUp = b.isUp,
					sealed = b.sealed,
					waitSec = b.waitSec,
					payWaitSec = b.payWaitSec,
					taken = taken[b.key] == true or taken[b.name:lower()] == true,
					asideSec = math.max(0, (skipUntil[b.key] or 0) - now),
				}
			end
		end
		return list, statusOf
	end

	-- Every text that may name a live boss: which of them the game fills is not known
	local function namesOf(model)
		local names = {}
		for _, attr in ipairs({ "Boss", "BossId", "ChallengeBoss", "Mammoth" }) do
			local value = model:GetAttribute(attr)
			if type(value) == "string" and value ~= "" then names[#names + 1] = value end
		end
		names[#names + 1] = model.Name
		return names
	end

	-- A live boss obeys the same choice, level and reward as one on the timer. Self-defense is not decided here
	local function mayFightLive(model, myChar, chosen, rule)
		local names = namesOf(model)
		local fight = model:GetAttribute("InBossFight")
		local taken = fight ~= nil and fight ~= myChar:GetAttribute("InBossFight")
		if model:GetAttribute("Mammoth") ~= nil then
			return ctx.setting("FarmMammoths") == true and BossPlan.refusal({
				level = BossPlan.mammothLevel(names), payWaitSec = 0, taken = taken,
			}, rule) == nil
		end
		for _, name in ipairs(names) do
			if isBossTargetEnabled(name) then
				local known = BossNames.find(journalBosses(), name)
				local key = known and tostring(known.Key or ""):lower()
				for _, boss in ipairs(chosen) do
					if boss.key == key then
						return BossPlan.refusal({
							level = boss.level, payWaitSec = boss.payWaitSec, taken = taken or boss.taken,
						}, rule) == nil
					end
				end
				return BossPlan.refusal({ level = BossPlan.levelOf(name, name), payWaitSec = 0, taken = taken }, rule) == nil
			end
		end
		return false
	end

	local function findLiveBoss(myChar, refPos, chosen, rule, now)
		local best = nil
		local candidates = {}
		local world = Workspace:FindFirstChild("World")
		local entities = world and world:FindFirstChild("Entities")
		if entities then
			for _, m in ipairs(entities:GetChildren()) do candidates[#candidates + 1] = m end
		end
		for _, b in ipairs(CollectionService:GetTagged("Boss")) do
			local bm = b:IsA("Model") and b or (b.Parent and b.Parent:IsA("Model") and b.Parent or nil)
			if bm then candidates[#candidates + 1] = bm end
		end
		for _, m in ipairs(candidates) do
			local ok, hrp, curHp, maxHp, isBoss = isHostilePvETarget(m, myChar, true, now)
			if ok and hrp and isBoss then
				local d = (hrp.Position - refPos).Magnitude
				if d < LIVE_RANGE and (m == fighting or ((not best or d < best.dist) and mayFightLive(m, myChar, chosen, rule))) then
					best = { model = m, hrp = hrp, hp = curHp, maxHp = maxHp, dist = d }
					if m == fighting then break end
				end
			end
		end
		return best
	end

	local function setAside(key, now)
		skipUntil[key] = now + ASIDE_SEC
		sustainState.bossArrivedAt, challengedAt = nil, nil
		Movement.setFarmDriving(false)
	end

	local function stepBossFarm(myChar, myHrp, dt, now)
		local rule = rules()
		local chosen, statusOf = chosenBosses(myChar, myHrp.Position, now)

		-- 1. A boss that already stands in the world
		local live = findLiveBoss(myChar, myHrp.Position, chosen, rule, now)
		fighting = live and live.model
		if live then
			sustainState.bossArrivedAt, challengedAt, fightLostAt = nil, nil, nil
			Automation.activeTask = "Boss Farm"
			return engageEnemy(myChar, myHrp, live.model, live.hrp, live.hp, live.maxHp, dt, now)
		end

		-- Its next phase or our way out: going elsewhere now would leave a fight that still runs
		if myChar:GetAttribute("InBossFight") ~= nil then
			fightLostAt = fightLostAt or now
			if now - fightLostAt < FIGHT_END_SEC then
				Movement.setFarmDriving(false)
				Automation.activeTask = "Boss Farm"
				Automation.status = "Waiting: the boss fight to end"
				return true
			end
		else
			fightLostAt = nil
		end

		-- 2. The best one on the timers
		local best, why = BossPlan.pick(chosen, rule)
		if not best then
			sustainState.bossArrivedAt, challengedAt = nil, nil
			return false, why
		end
		local entry = statusOf[best.key]

		Automation.activeTask = "Boss Farm"
		if best.distance > 9.5 then
			sustainState.bossArrivedAt, challengedAt = nil, nil
			dismountUnderneathIfNeeded(myChar, myHrp)
			local travel, text = Movement.farmTravel({
				kind = "point", key = "boss:" .. best.key, label = best.name, at = entry.pos,
				reach = 8, height = 3, lift = 26, speed = S.move.tweenSpeed,
			})
			if travel == "aside" then
				setAside(best.key, now)
				return false, text
			end
			Automation.status = text .. ", " .. why
			return true
		end

		farm.atChosenBossAt = now -- lets events accept this boss's room invitation
		dismountUnderneathIfNeeded(myChar, myHrp)
		Movement.setFarmDriving(false)
		-- Check Veil MistGate prompt OR WorldBoss challenge NPC prompt (Naoya / Toji / Yuta)
		local pr = entry.gate and findFirstEnabledPrompt(entry.gate, nil) or nil
		if not pr then
			local world = Workspace:FindFirstChild("World")
			local ents = world and world:FindFirstChild("Entities")
			if ents then
				for _, m in ipairs(ents:GetChildren()) do
					local cb = tostring(m:GetAttribute("ChallengeBoss") or ""):lower()
					if cb ~= "" and cb == best.key then
						pr = findFirstEnabledPrompt(m, nil)
						if pr then break end
					end
				end
			end
		end
		if pr then
			challengedAt = challengedAt or now
			if now - challengedAt < CHALLENGE_SEC then
				triggerPromptSafe(pr, now)
				Automation.status = "Challenging " .. best.name .. ", " .. why
				return true
			end
			setAside(best.key, now)
			return false, best.name .. " did not accept the challenge"
		end
		sustainState.bossArrivedAt = sustainState.bossArrivedAt or now
		if now - sustainState.bossArrivedAt < 6 then -- the gate or the challenger loads in after we arrive
			Automation.status = "Waiting for " .. best.name
			return true
		end
		setAside(best.key, now)
		return false, best.name .. " gate not ready"
	end

	-- One row per chosen boss, for the window: "Choso: ready, full reward"
	function farm.bossBoard(myChar, refPos, now)
		local rule, rows = rules(), {}
		for _, boss in ipairs((chosenBosses(myChar, refPos, now))) do
			local _, state = BossPlan.judge(boss, rule)
			rows[#rows + 1] = boss.name .. ": " .. state
		end
		return rows
	end

	farm.stepBossFarm = stepBossFarm
end
