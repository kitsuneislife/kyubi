--!strict
-- Turns the chosen goal into a plan: which activities, in what order, with what arguments.
-- Goals, fillers and activities are the keys of FarmGoal, FarmFiller and FarmQueue in
-- settings.luau. The plan is built at run time and never written to the settings (SET-6).

export type Arguments = {
	jobs: number?, -- jobs to do; 0 has no limit
	runs: number?, -- raids to run; 0 has no limit
	turn: boolean?, -- the limit is a turn: the next entry works, then this one again
	noBounties: boolean?, -- another entry does the bounties
}

export type Plan = {
	order: { string }, -- activity ids, first runs first
	arguments: { [string]: Arguments },
	reason: string?, -- why the plan is empty
}

export type Options = {
	filler: string, -- FarmFiller
	queue: { { id: string, on: boolean } }, -- FarmQueue and FarmQueueOn, for Custom
	raidRuns: number, -- FarmRaidRuns
	waitEnemies: boolean, -- FarmJobWaitEnemies: fight nearby enemies until the phone rings
	reroll: (() -> { string })?, -- what Reroll wants now
}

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
-- The grade goal does its own errands (vouch, points, assessment); jobs earn it the grade
-- experience between them.
local FIXED = table.freeze({
	level = { "quests", "jobs", "nearby" },
	job = { "jobs" },
	grade = { "grade", "jobs" },
	raid = { "raid" },
	boss = { "boss" },
} :: { [string]: { string } })
local FILLED = table.freeze({ raid = true, boss = true } :: { [string]: boolean })

local GoalPlan = { OFF = OFF, ACTIVITIES = ACTIVITIES }

function GoalPlan.resolve(goal: string, options: Options): Plan
	if goal == OFF then
		return { order = {}, arguments = {}, reason = "Off" }
	end
	local order: { string } = {}
	local function add(id: string?)
		if id and ACTIVITIES[id] and not table.find(order, id) then
			table.insert(order, id)
		end
	end

	local reason = `There is no goal called {goal}`
	if goal == "custom" then
		for _, entry in options.queue do
			if entry.on then
				add(entry.id)
			end
		end
		reason = "Your queue is empty. Turn on an activity in it"
	elseif goal == "reroll" then
		for _, id in if options.reroll then options.reroll() else {} do
			add(id)
		end
		reason = "Reroll has nothing to do now"
	else
		for _, id in FIXED[goal] or {} do
			add(id)
		end
		if FILLED[goal] then
			add(options.filler) -- "none" is not an activity
		end
	end

	local jobs = table.find(order, "jobs")
	if jobs and options.waitEnemies and not table.find(order, "nearby") then
		table.insert(order, jobs + 1, "nearby")
	end

	local arguments: { [string]: Arguments } = {}
	for _, id in order do
		if id == "raid" then
			arguments.raid = { runs = options.raidRuns, turn = goal == "custom" and #order > 1 }
		elseif id == "jobs" then
			arguments.jobs = { jobs = 0 }
		elseif id == "quests" then
			arguments.quests = { noBounties = table.find(order, "bounties") ~= nil }
		end
	end
	return { order = order, arguments = arguments, reason = if #order == 0 then reason else nil }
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

return GoalPlan
