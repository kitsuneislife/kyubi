--!strict
-- Turns the chosen goal into a plan: which activities, in what order, with what arguments.
-- The plan is built at run time and never written to the settings (SET-6, CFL-24).

export type Goal =
	"Off"
	| "Level Up"
	| "Auto Job"
	| "Auto Grade Up"
	| "Auto Raid"
	| "Farm Bosses"
	| "Reroll"
	| "Custom"

export type Arguments = {
	jobs: number?, -- jobs to do; 0 has no limit
	runs: number?, -- raids to run; 0 has no limit
	turn: boolean?, -- the limit is a turn: the next entry works, then this one again
}

export type Plan = {
	order: { string }, -- activity ids, first runs first
	arguments: { [string]: Arguments },
	reason: string?, -- why the plan is empty
}

export type Options = {
	filler: string, -- what to do while waiting: a name from FILLERS
	queue: { { id: string, on: boolean } }, -- the player's own order, for Custom
	raidRuns: number,
	reroll: (() -> { string })?, -- what Reroll Farm wants now
}

local GOALS: { Goal } = {
	"Off",
	"Level Up",
	"Auto Job",
	"Auto Grade Up",
	"Auto Raid",
	"Farm Bosses",
	"Reroll",
	"Custom",
}
local FILLERS = table.freeze({
	["Side Quests"] = "quests",
	["Phone Jobs"] = "job",
	["Nearby Enemies"] = "nearby",
} :: { [string]: string })
local ACTIVITIES = table.freeze({
	boss = "Boss Farm",
	raid = "Raids",
	job = "Phone Jobs",
	quests = "Side Quests",
	grounds = "Cursed Grounds",
	bounties = "Wanted Bounties",
	nearby = "Nearby Enemies",
	grade = "Auto Grade Up",
} :: { [string]: string })
local FIXED = table.freeze({
	["Level Up"] = { "quests", "job", "nearby" },
	["Auto Job"] = { "job" },
	["Auto Grade Up"] = { "grade" },
	["Auto Raid"] = { "raid" },
	["Farm Bosses"] = { "boss" },
} :: { [string]: { string } })
local FILLED = table.freeze({ ["Auto Job"] = true, ["Auto Raid"] = true, ["Farm Bosses"] = true } :: { [string]: boolean })

local GoalPlan = { GOALS = GOALS, ACTIVITIES = ACTIVITIES }

function GoalPlan.resolve(goal: string, options: Options): Plan
	if goal == "Off" then
		return { order = {}, arguments = {}, reason = "Off" }
	end
	local order: { string } = {}
	local function add(id: string?)
		if id and ACTIVITIES[id] and not table.find(order, id) then
			table.insert(order, id)
		end
	end

	local reason: string? = nil
	local turn = false
	if goal == "Custom" then
		turn = true
		for _, entry in options.queue do
			if entry.on then
				add(entry.id)
			end
		end
		reason = "Your queue is empty. Turn on an activity in it"
	elseif goal == "Reroll" then
		for _, id in if options.reroll then options.reroll() else {} do
			add(id)
		end
		reason = "Reroll Farm has nothing to do now"
	else
		for _, id in FIXED[goal] or {} do
			add(id)
		end
		if FILLED[goal] then
			add(FILLERS[options.filler])
		end
		reason = `There is no goal called {goal}`
	end

	local arguments: { [string]: Arguments } = {}
	for _, id in order do
		if id == "raid" then
			arguments.raid = { runs = options.raidRuns, turn = turn and #order > 1 }
		elseif id == "job" then
			arguments.job = { jobs = 0 }
		end
	end
	return { order = order, arguments = arguments, reason = if #order == 0 then reason else nil }
end

-- "Raids, then Side Quests": shown before and while the plan runs.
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
