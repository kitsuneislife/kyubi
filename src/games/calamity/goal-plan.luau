--!strict
-- What each goal does, most important first. Pure, and read by both the queue that runs it and the
-- menu that shows it, so the player never reads one plan while another runs.
-- Ids are activities of settings.luau, plus the ones below that only a plan can start.

local GoalPlan = {}

GoalPlan.activities = {
	{ key = "vouch", label = "Get vouched", about = "Asks for a vouch when your grade EXP is full." },
	{ key = "stats", label = "Stat points", about = "Spends your points before the assessment." },
	{ key = "assess", label = "Assessment", about = "Starts it once everything else is ready." },
}

-- An activity that has nothing to do passes its turn on, so these lists hold no conditions of the game.
-- A player with a phone always has jobs, so what is short and rarely due comes before them.
local PLANS: { [string]: { string } } = {
	off = {},
	level = { "vouch", "quests", "jobs", "nearby" },
	job = { "vouch", "jobs", "nearby" },
	grade = { "vouch", "stats", "assess", "jobs", "boss" },
	raid = { "raid" },
	boss = { "boss" },
	reroll = { "quests", "raid", "boss" }, -- by level: decide/reroll-plan.luau
}
-- Steps with a switch of their own.
local SWITCHES: { [string]: { [string]: string } } = {
	level = { vouch = "FarmAutoVouch" },
	job = { vouch = "FarmAutoVouch", nearby = "FarmJobWaitEnemies" },
	grade = { vouch = "FarmAutoVouch", stats = "FarmAutoStats", assess = "FarmAutoAssess" },
}
local WITH_FILLER = { raid = true, boss = true }

-- Nil when the goal is Custom: then the player's own order runs.
function GoalPlan.plan(get: (id: string) -> any): { string }?
	local goal = get("FarmGoal")
	local steps = PLANS[goal]
	if not steps then
		return nil
	end
	local plan = {}
	local switches = SWITCHES[goal] or {}
	for _, id in steps do
		if not switches[id] or get(switches[id]) then
			table.insert(plan, id)
		end
	end
	local filler = get("FarmFiller")
	if WITH_FILLER[goal] and filler ~= "none" and not table.find(plan, filler) then
		table.insert(plan, filler)
	end
	return plan
end

return table.freeze(GoalPlan)
