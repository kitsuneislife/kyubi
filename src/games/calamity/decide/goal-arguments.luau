--!strict
-- What the queue runs for the chosen goal: the order of goal-plan.luau, the one plan the menu
-- shows too, and the arguments each activity gets. Pure: settings are read, never written.

local GoalPlan = require("../goal-plan")

export type Arguments = {
	runs: number?, -- raids to run; 0 has no limit and never comes with a turn
	arena: string?, -- raid id that replaces FarmRaidArena
	turn: boolean?, -- the limit is a turn: the next entry works, then this one again
	noBounties: boolean?, -- another entry does the bounties
	whileWaiting: boolean?, -- jobs: let the next entry work until the phone rings
}

export type Plan = {
	order: { string }, -- activity ids, first runs first
	arguments: { [string]: Arguments },
	reason: string?, -- why the plan is empty
}

export type Get = (id: string) -> any
-- What Reroll wants now: its order, and arguments that replace the usual ones.
export type Reroll = () -> ({ string }, { [string]: Arguments }?)

local GoalArguments = {}

local function customOrder(get: Get): { string }
	local order: { string } = {}
	local on = get("FarmQueueOn")
	if on.jobs and get("FarmAutoVouch") == true then
		table.insert(order, "vouch") -- the phone stops ringing until someone vouches
	end
	for _, id in get("FarmQueue") do
		if on[id] and not table.find(order, id) then
			table.insert(order, id)
		end
	end
	return order
end

local function arguments(custom: boolean, order: { string }, get: Get): { [string]: Arguments }
	local list: { [string]: Arguments } = {}
	for index, id in order do
		if id == "raid" then
			local runs, turn = get("FarmRaidRuns"), custom and #order > 1
			-- without a limit the entries below would never run
			list.raid = { runs = if turn and runs == 0 then 1 else runs, turn = turn }
		elseif id == "jobs" then
			local nearby = table.find(order, "nearby", index + 1) ~= nil
			list.jobs = { whileWaiting = nearby or (custom and index < #order) }
		elseif id == "quests" then
			list.quests = { noBounties = table.find(order, "bounties") ~= nil }
		end
	end
	return list
end

function GoalArguments.resolve(get: Get, reroll: Reroll?): Plan
	local goal = get("FarmGoal")
	local custom = goal == "custom"
	local own: { [string]: Arguments }? = nil
	local order: { string }
	local reason = "Off"
	if custom then
		order = customOrder(get)
		reason = "Your order is empty. Turn on an activity in it"
	elseif goal == "reroll" and reroll then
		order, own = reroll()
		reason = "Reroll has nothing to do now"
	else
		local plan = GoalPlan.plan(get)
		order = plan or {}
		if not plan then
			reason = `There is no goal called {goal}`
		end
	end
	local list = arguments(custom, order, get)
	for id, replaced in own or {} do
		list[id] = replaced
	end
	return { order = order, arguments = list, reason = if #order == 0 then reason else nil }
end

return table.freeze(GoalArguments)
