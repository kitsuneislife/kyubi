-- Runs activities/recover for the farm: where the safe pocket is, how to get there and how to heal.
return function(ctx)
	local Recover = require("../activities/recover")
	local Heal = require("../decide/heal")
	local farm = ctx.farm
	local AC_LIMITS = ctx.AC_LIMITS
	local GameAdapter = ctx.GameAdapter
	local Movement = ctx.Movement
	local RaidHelper = farm.RaidHelper
	local Automation = farm.Automation

	-- Underground and off to the side: out of reach of melee and area moves, yet inside the leash of
	-- a boss, so its health does not reset
	local POCKET_AWAY, POCKET_DOWN = 24, 14
	local POCKET_SPEED = 54
	local ANCHOR_DRIFT = 14 -- studs the target may walk before the pocket follows
	local ARRIVE = 2.5

	local anchor = nil
	local frame = { char = nil, hrp = nil, dt = 0, now = 0 }

	local function refuge()
		local at = frame.hrp.Position
		local target = farm.engagedTarget
		local live = target and target.Parent and Movement.getModelPos(target)
		if not anchor or (live and (live - anchor).Magnitude > ANCHOR_DRIFT) then
			anchor = live or at
		end
		local away = Vector3.new(at.X - anchor.X, 0, at.Z - anchor.Z)
		away = if away.Magnitude > 0.25 then away.Unit else Vector3.xAxis
		local lowest = (AC_LIMITS.automation.voidFloorY or -180) + POCKET_DOWN
		local spot = Vector3.new(
			anchor.X + away.X * POCKET_AWAY,
			math.max(anchor.Y - POCKET_DOWN, lowest),
			anchor.Z + away.Z * POCKET_AWAY
		)
		if RaidHelper.isActive() and RaidHelper.getArenaBounds(frame.now) then
			spot = RaidHelper.clampPos(spot, frame.now)
		end
		return {
			-- "near" holds the position after arriving, and `find` says it is loaded: there is no ground here
			kind = "near", key = "pocket", label = "a safe spot", at = spot,
			find = function() return { position = spot } end,
			reach = ARRIVE, height = 0, lift = 0, speed = POCKET_SPEED, mode = "fly", face = "keep",
		}
	end

	local recover = Recover.new({
		clock = os.clock,
		arbiter = ctx.arbiter,
		hands = {
			refuge = refuge,
			go = function(lease, goal)
				farm.underneathActive = true
				return ctx.navigation:go(lease, goal)
			end,
			poll = function(trip) return ctx.navigation:poll(trip) end,
			stop = function(owner) ctx.navigation:stop(owner) end,
			useItem = function() -- only bandages are known to heal
				local remote = farm.getRemote("Bandaging", "RemoteEvent")
				if remote then pcall(remote.FireServer, remote, "start") end
			end,
			useMove = function(move)
				return GameAdapter.pressMove(move, frame.hrp.Position, true)
			end,
		},
	})

	local function setting(id)
		return ctx.store and ctx.store:get(id)
	end

	function farm.stopRecovery()
		anchor = nil
		recover:stop()
	end

	-- What there was when hiding healed nothing. Until that changes, fighting on beats hiding for ever,
	-- except on the last life
	local gaveUpWith = nil
	local HEALTH_CHANGED = 10 -- percent
	-- Each respawn brings full health, so fighting on could go on from death to death for ever
	local MAX_DEATHS = 3
	local deaths = 0 -- in a row while fighting on, with no recovery that worked in between
	ctx.regConn(ctx.LocalPlayer.CharacterAdded:Connect(function()
		if not gaveUpWith then return end
		gaveUpWith = nil
		if not farm.isFarmRunning() then return end
		deaths = deaths + 1
		if deaths >= MAX_DEATHS then
			deaths = 0
			ctx.goals:finish(`Stopped: died {MAX_DEATHS} times in a row with nothing to heal with`)
			ctx.notify("Farm Stopped", "You keep dying and nothing heals you. Get bandages, then press Start.", 8)
		end
	end))
	local function bandages(profile)
		return profile.items and profile.items.Bandage or 0
	end
	local function isHopeless(health, profile)
		if gaveUpWith and (health >= gaveUpWith.health + HEALTH_CHANGED or bandages(profile) > gaveUpWith.bandages) then
			gaveUpWith = nil
		end
		return gaveUpWith ~= nil and not profile.lastLife
	end

	-- Answering needs no hands and the car takes a while, so a call is taken while healing, except
	-- below the retreat limit: the job would start by hiding.
	local function takeCall(health, profile, limits, now)
		local call = ctx.goals:wants("jobs") and not RaidHelper.isActive() and ctx.Phone.call()
		if not call then return end
		if call == "talking" or health >= Heal.limits(profile, limits).retreat then
			ctx.Phone.answer(now)
		else
			Automation.status = Automation.status .. ". A job is calling, too hurt to take it"
		end
	end

	-- Returns true while the character is getting away or healing, so nothing else may use it
	function farm.stepRecovery(myChar, myHrp, myHum, canRest, dt, now)
		frame.char, frame.hrp, frame.dt, frame.now = myChar, myHrp, dt, now
		local health, profile = myHum.Health / math.max(myHum.MaxHealth, 1) * 100, ctx.Character.profile()
		if isHopeless(health, profile) then return false end
		local limits = {
			retreat = setting("FarmRetreatHp"), rest = setting("FarmRestHp"), back = setting("FarmReturnHp"),
		}
		local result, status = recover:step({
			health = health,
			inCombat = Movement.isLocalInCombat(myChar),
			knocked = myChar:GetAttribute("KnockedDown") == true,
			canRest = canRest,
			profile = profile,
			settings = limits,
		}, dt)
		if status then Automation.status = status.text end
		if result == "fine" then
			if status and status.state == "Returning" then deaths = 0 end
			anchor = nil
			return false
		elseif result == "gaveUp" then
			if not gaveUpWith then
				ctx.notify("Low Health", "Nothing is healing you. Get bandages, or turn the farm off for a while.", 6)
			end
			gaveUpWith = { health = health, bandages = bandages(profile) }
			return false
		end
		Movement.setFarmDriving(false) -- the travel service moves the character now, not the farm
		takeCall(health, profile, limits, now)
		if recover:isResting() then farm.dismountUnderneathIfNeeded(myChar, myHrp) end
		return true
	end
end
