--!strict
-- Turns the chosen goal into a plan: which activities, in what order, with what arguments.
-- The queue that runs it and the menu that shows it read the same plan. Pure: it reads the
-- settings through `get` and never writes them (SET-6). An activity with nothing to do says
-- so itself and the next one runs, so no game condition is here.

export type Arguments = {
	jobs: number?, -- jobs to do; 0 has no limit
	runs: number?, -- raids to run; 0 has no limit
	arena: string?, -- raid id that replaces FarmRaidArena
	turn: boolean?, -- the limit is a turn: the next entry works, then this one again
	noBounties: boolean?, -- another entry does the bounties
	whileWaiting: boolean?, -- jobs: let the next entry work until the phone rings
	vouchOnly: boolean?, -- grade: nothing but the vouch
}

export type Plan = {
	order: { string }, -- activity ids, first runs first
	arguments: { [string]: Arguments },
	reason: string?, -- why the plan is empty
}

export type Get = (id: string) -> any
-- What Reroll wants now: its order, and arguments that replace the usual ones.
export type Reroll = () -> ({ string }, { [string]: Arguments }?)

local OFF = "off" -- Schema.OFF
local ACTIVITIES = table.freeze({
	boss = "Bosses",
	raid = "Raids",
	jobs = "Phone jobs",
	quests = "Side quests",
	bounties = "Wanted bounties",
	grounds = "Cursed grounds",
	nearby = "Nearby enemies",
	grade = "Grade up",
} :: { [string]: string })
-- grade comes first because it is short and only ready when something is due: a vouch, points
-- to spend, an assessment. Bosses are what is left to someone who has no phone jobs.
local FIXED = table.freeze({
	level = { "grade", "quests", "jobs", "nearby" },
	job = { "grade", "jobs" },
	grade = { "grade", "jobs", "boss" },
	raid = { "raid" },
	boss = { "boss" },
	reroll = { "quests", "raid" },
} :: { [string]: { string } })
local FILLED = table.freeze({ raid = true, boss = true } :: { [string]: boolean })

local GoalPlan = {
	ACTIVITIES = ACTIVITIES,
	-- For the menu: what a plan can name that is not in the player's own order.
	extra = table.freeze({
		{
			key = "grade",
			label = ACTIVITIES.grade,
			about = "Gets the vouch, spends points and starts the assessment, each when it is due.",
		},
	}),
}

local function arguments(goal: string, order: { string }, get: Get): { [string]: Arguments }
	local list: { [string]: Arguments } = {}
	for index, id in order do
		if id == "raid" then
			list.raid = { runs = get("FarmRaidRuns"), turn = goal == "custom" and #order > 1 }
		elseif id == "jobs" then
			local next_ = order[index + 1]
			list.jobs = { jobs = 0, whileWaiting = next_ == "nearby" or (goal == "custom" and next_ ~= nil) }
		elseif id == "quests" then
			list.quests = { noBounties = table.find(order, "bounties") ~= nil }
		elseif id == "grade" then
			list.grade = { vouchOnly = goal ~= "grade" }
		end
	end
	return list
end

function GoalPlan.resolve(get: Get, reroll: Reroll?): Plan
	local goal = get("FarmGoal")
	if goal == OFF then
		return { order = {}, arguments = {}, reason = "Off" }
	end
	local order: { string } = {}
	local function add(id: string)
		if ACTIVITIES[id] and not table.find(order, id) then
			table.insert(order, id)
		end
	end

	local own: { [string]: Arguments }? = nil
	local reason = `There is no goal called {goal}`
	if goal == "custom" then
		local on = get("FarmQueueOn")
		for _, id in get("FarmQueue") do
			if on[id] then
				add(id)
			end
		end
		reason = "Your order is empty. Turn on an activity in it"
	else
		local list = FIXED[goal] or {}
		if goal == "reroll" and reroll then
			list, own = reroll()
			reason = "Reroll has nothing to do now"
		end
		for _, id in list do
			if id ~= "grade" or goal == "grade" or get("FarmAutoVouch") then
				add(id)
			end
		end
		if FILLED[goal] then
			add(get("FarmFiller")) -- "none" is not an activity
		end
	end

	local jobs = table.find(order, "jobs")
	if jobs and goal ~= "custom" and get("FarmJobWaitEnemies") and not table.find(order, "nearby") then
		table.insert(order, jobs + 1, "nearby")
	end
	local list = arguments(goal, order, get)
	for id, replaced in own or {} do
		list[id] = replaced
	end
	return { order = order, arguments = list, reason = if #order == 0 then reason else nil }
end

-- For the menu: the ids the goal runs, or nil when the player's own order runs.
function GoalPlan.plan(get: Get): { string }?
	return if get("FarmGoal") == "custom" then nil else GoalPlan.resolve(get).order
end

-- "Raids, then Side quests": shown before and while the plan runs.
function GoalPlan.text(plan: Plan): string
	if #plan.order == 0 then
		return plan.reason or "Off"
	end
	local names: { string } = {}
	for _, id in plan.order do
		table.insert(names, ACTIVITIES[id])
	end
	return table.concat(names, ", then ")
end

return table.freeze(GoalPlan)
