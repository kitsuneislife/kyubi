-- Builds the activities of the goals and hands them the frame. The queue calls ctx.GoalLoop.frame once it knows nothing
-- else needs the character. Boss, quest and grounds loops are still the old ones, wrapped.
return function(ctx)
	local Workspace = game:GetService("Workspace")
	local AutoGrade = require("../activities/auto-grade")
	local AutoJob = require("../activities/auto-job")
	local AutoRaid = require("../activities/auto-raid")
	local Goals = require("../activities/goals")
	local farm = ctx.farm
	local Automation = farm.Automation
	local Hands, Movement = ctx.Hands, ctx.Movement
	local NEARBY_RANGE = 750 -- studs (3.4)
	-- Names the menu and the status box know
	local TASK = {
		raid = "Raids", jobs = "Phone Jobs", boss = "Boss Farm", quests = "Side Quests", bounties = "Wanted Bounties",
		grounds = "Cursed Grounds", nearby = "Nearby Enemies", vouch = "Grade", stats = "Grade", assess = "Grade",
	}

	local frame = { dt = 0, now = 0 } -- char, hrp and hum of this frame

	local function onError(id, err)
		ctx.logEvent("Farm error", tostring(id) .. ": " .. tostring(err))
	end

	-- An old loop knows if it has work only by running
	local function oldLoop(id, name, run)
		return {
			id = id,
			name = name,
			try = function(_, dt)
				Automation.activeTask = TASK[id]
				return run(frame.char, frame.hrp, frame.hum, dt, frame.now)
			end,
			step = function()
				return { phase = "running", state = id, text = Automation.status }
			end,
		}
	end

	local jobs = AutoJob.new({
		arbiter = ctx.arbiter,
		phone = ctx.Phone,
		mission = ctx.Mission,
		place = ctx.JobPlace,
		hands = Hands,
		prompts = ctx.Prompts,
		raidId = ctx.Raid.id,
		route = ctx.Promotion.route,
		setting = ctx.setting,
		serverNow = function()
			return Workspace:GetServerTimeNow()
		end,
	})
	local raid = AutoRaid.new({
		arbiter = ctx.arbiter,
		raid = ctx.Raid,
		hands = Hands,
		prompts = ctx.Prompts,
		inJob = farm.isInActiveMission,
		calling = function()
			return ctx.Phone.call() ~= nil
		end,
		setting = ctx.setting,
	})
	local grade = AutoGrade.new({
		arbiter = ctx.arbiter,
		promotion = ctx.Promotion,
		phone = ctx.Phone,
		hands = Hands,
		foes = function(radius)
			return ctx.Mission.foes(frame.char, frame.hrp.Position, radius, nil, frame.now)
		end,
		spendPoints = function()
			return farm.runShrineStatSession(frame.char, frame.hrp, frame.dt, frame.now)
		end,
		setting = ctx.setting,
		busy = function()
			if ctx.Raid.id() then return "Waiting: the raid to end" end
			if farm.isInActiveMission() or farm.getActivePickupCar() or ctx.Phone.call() then
				return "Waiting: the job to end"
			end
			return Movement.isLocalInCombat(frame.char) and "Waiting: the fight to end" or nil
		end,
	})

	local goals = Goals.new({
		clock = os.clock,
		get = ctx.setting,
		activities = {
			jobs,
			raid,
			grade.vouch,
			grade.stats,
			grade.assess,
			oldLoop("boss", "Boss farm", function(char, hrp, _, dt, now)
				return farm.stepBossFarm(char, hrp, dt, now)
			end),
			oldLoop("quests", "Side quests", function(char, hrp, hum, dt, now)
				farm.questNeedsRaid = false -- the quest says so again while it does
				return ctx.SideQuests.step(char, hrp, hum, dt, now)
			end),
			oldLoop("bounties", "Wanted bounties", function(char, hrp, hum, dt, now)
				return ctx.SideQuests.stepBounty(char, hrp, hum, dt, now)
			end),
			oldLoop("grounds", "Cursed grounds", function(char, hrp, _, dt, now)
				return farm.stepCursedGrounds(char, hrp, dt, now)
			end),
			oldLoop("nearby", "Nearby enemies", function(char, hrp, _, _, now)
				local foe = farm.scanNearestEnemy(char, hrp.Position, NEARBY_RANGE, "none", now)
				if not foe then return false, "No enemies nearby" end
				return Hands.fight({ model = foe }), "The enemy is gone"
			end),
		},
		hands = Hands,
		level = function()
			return tonumber(ctx.LocalPlayer:GetAttribute("Level")) or 0
		end,
		questNeedsRaid = function()
			return farm.questNeedsRaid == true
		end,
		onError = onError,
	})

	ctx.goals = goals -- :start(), :stop(why), :running(), :status()
	local loop = {}
	ctx.GoalLoop = loop

	-- The old menu has no Start: its switches start and stop the goal. With the store, the menu calls ctx.goals.
	local known = ctx.setting("FarmGoal")
	function loop.watch()
		if ctx.store then return end
		local goal = ctx.setting("FarmGoal")
		if goal == known then return end
		known = goal
		if goal == "off" then goals:stop("Off") else goals:start() end
	end

	-- Our job, for the parts that only ask if there is one
	function loop.see(now)
		local stream = ctx.Mission.stream
		local job = ctx.Mission.read(now)
		farm.missionState.active = stream.active
		if loop.pins ~= stream.pins then
			loop.pins = stream.pins
			local friendly = farm.missionState.friendlyModels
			table.clear(friendly)
			for _, pin in ipairs(stream.pins) do
				local kind = type(pin) == "table" and tostring(pin.Kind or "")
				if (kind == "talk" or kind == "ally" or kind == "help" or kind == "body")
					and typeof(pin.Model) == "Instance" and pin.Model:IsA("Model") then
					friendly[pin.Model] = true -- never swing at them
				end
			end
		end
		return job
	end

	function loop.frame(char, hrp, hum, dt, now)
		frame.char, frame.hrp, frame.hum, frame.dt, frame.now = char, hrp, hum, dt, now
		Hands.update(char, hrp, hum, dt, now)
		goals:step(dt)
		local status = goals:status()
		Automation.status = status.text
		local id = status.activity
		Automation.activeTask = id and TASK[id] or (Hands.fighting() and "Self-Defense") or "Idle"
		Automation.queueNote = status.note ~= "" and status.note or (id and TASK[id]) or status.text
		Automation.jobSummary = id == "jobs" and status.text or jobs:status().text
	end

	ctx.regCleanup(function()
		goals:stop("Unloaded")
	end)
end
