-- ctx.status: what the script does now, for whatever window there is, and the window's large button.
--   ctx.status:onChange(function(raw) ... end), ctx.status:report(), ctx.status:press(id)
local Ladder = require("../../core/ladder")
local GoalPlan = require("./goal-plan")
local Settings = require("./settings")
local StatusReport = require("./status-report")

return function(ctx)
	local store = ctx.store
	local byId = Settings.schema.byId
	local paused = false
	local ranGoal = nil -- what the last run was for: how it ended says nothing about another goal

	local names, goals = {}, {}
	for _, option in ipairs(byId.FarmQueue.options) do names[option.key] = option.label end
	for _, step in ipairs(GoalPlan.activities) do names[step.key] = step.label end
	for _, option in ipairs(byId.FarmGoal.options) do goals[option.key] = option.label end

	local function plan(reroll)
		if reroll then return reroll.order end
		local steps = GoalPlan.plan(function(id) return store:get(id) end)
		if steps then return steps end
		local own, on = {}, store:get("FarmQueueOn")
		for _, id in ipairs(store:get("FarmQueue")) do
			if on[id] then own[#own + 1] = id end
		end
		return own
	end

	local function hold()
		if ctx.StaffPaused then return "Paused: a moderator is in this server" end
		local open, reason = ctx.arbiter:gate()
		return not open and "Paused: " .. tostring(reason) or nil
	end

	-- What was done since the script started; nothing that is still 0
	local COUNTS = {
		{ "missions", "Jobs done" }, { "kills", "Curses exorcised" }, { "loots", "Drops taken" }, { "statsSpent", "Stat points spent" },
	}
	local function session()
		local list = {}
		for _, count in ipairs(COUNTS) do
			local number = ctx.Automation.stats[count[1]]
			if number > 0 then list[#list + 1] = { label = count[2], text = tostring(number) } end
		end
		return list
	end

	local function steps(held)
		local points = tonumber(ctx.LocalPlayer:GetAttribute("InvestmentPoints")) or 0
		if points < 1 or store:get("FarmAutoStats") or held.FarmAutoStats then return {} end
		return { {
			text = ("%d stat point%s to spend"):format(points, points == 1 and "" or "s"),
			why = "Spend stat points puts them where the Stat points page says, while a goal runs.",
			action = { id = "spend-stats", label = "Turn on" },
		} }
	end

	local function progress(level)
		local stop = store:get("FarmStopLevel")
		if stop <= 0 then return nil end
		return { label = "Until it stops", value = level, max = stop, text = ("Level %d of %d"):format(level, stop) }
	end

	local function read()
		local status = ctx.goals:status()
		local running = ctx.goals:running()
		local goal = store:get("FarmGoal")
		if running then ranGoal = goal end
		if ranGoal ~= goal then paused = false end
		local reroll = ctx.RerollFarm.report()
		local held = reroll and reroll.held or {}
		local order = plan(reroll)
		-- an empty order goes nowhere until the player changes it; between two lives Reroll's is empty too
		local needs = reroll and reroll.needs or (running and goal == "custom" and #order == 0 and status.text)
			or (status.needs and status.needs.text) or nil
		local mover = ctx.arbiter:holderOf("move")
		return {
			goal = goal ~= "off" and (goals[goal] or goal) or nil,
			running = running,
			paused = paused,
			state = status.state,
			text = ranGoal == goal and status.text or "",
			note = status.note,
			activity = status.activity,
			names = names,
			plan = order,
			needs = needs,
			progress = progress(tonumber(ctx.LocalPlayer:GetAttribute("Level")) or 0),
			session = session(),
			steps = steps(held),
			held = held,
			hold = hold(),
			manual = mover and mover.rung == Ladder.MANUAL and mover.reason or nil,
		}
	end

	local reporter = StatusReport.new(read, os.clock, function(err) ctx.errorLog:report("status", err) end)
	ctx.status = reporter

	-- The window's button. Returns false for an id it does not know.
	function reporter:press(id)
		ctx.RerollFarm.checkRun()
		if id == "start" or id == "resume" then
			ctx.goals:start()
		elseif id == "pause" then
			ctx.goals:stop("Paused")
			paused = true
		elseif id == "goal-changed" then
			if ctx.goals:running() then ctx.goals:stop("The goal was changed") end
			paused, ranGoal = false, nil
		elseif id == "spend-stats" then
			store:set("FarmAutoStats", true)
		else
			return false
		end
		ctx.RerollFarm.checkRun()
		reporter:step()
		return true
	end

	ctx.scheduler:add({ name = "status", rate = 4, run = function() reporter:step() end })
end
