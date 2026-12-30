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

	local names, goals = {}, {}
	for _, option in ipairs(byId.FarmQueue.options) do names[option.key] = option.label end
	for _, step in ipairs(GoalPlan.activities) do names[step.key] = step.label end
	for _, option in ipairs(byId.FarmGoal.options) do goals[option.key] = option.label end

	local function plan()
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

	local function read()
		local status = ctx.goals:status()
		local running = ctx.goals:running()
		local goal = store:get("FarmGoal")
		if running or goal == "off" then paused = false end
		local mover = ctx.arbiter:holderOf("move")
		return {
			goal = goal ~= "off" and (goals[goal] or goal) or nil,
			running = running,
			paused = paused,
			state = status.state,
			text = status.text,
			note = status.note,
			activity = status.activity,
			names = names,
			plan = plan(),
			hold = hold(),
			manual = mover and mover.rung == Ladder.MANUAL and mover.reason or nil,
		}
	end

	local reporter = StatusReport.new(read, os.clock, function(err) ctx.errorLog:report("status", err) end)
	ctx.status = reporter

	-- The window's button. Returns false for an id it does not know.
	function reporter:press(id)
		if id == "start" or id == "resume" then
			ctx.goals:start()
		elseif id == "pause" then
			ctx.goals:stop("Paused")
			paused = true
		elseif id == "goal-changed" then
			if ctx.goals:running() then ctx.goals:stop("The goal was changed") end
			paused = false
		else
			return false
		end
		reporter:step()
		return true
	end

	ctx.scheduler:add({ name = "status", rate = 4, run = function() reporter:step() end })
end
