--!strict
-- What the Reroll goal does at each point of a life, and what the queue runs for it. Pure.
-- The route is a player's video, step by step: see reroll.luau.

local GoalArguments = require("./goal-arguments")

export type State = {
	level: number,
	perma: boolean, -- a perma death slot
	lives: number,
	reborn: boolean?, -- this is the second life; nil when the game does not say
	yen: number,
	mayEnd: boolean, -- the player's consent to end this life
	feathers: number, -- Mei Mei's, for her axe
}
export type Action = "quests" | "boss" | "raid" | "pit" | "done" | "end"

local MAX_LEVEL = 60
local LEVELS_PER_ROLL = 20 -- Specials.Config.RollsPerCurse
local RAID_FROM, RAID_TO = 40, 50 -- the stretch where raids beat quests
local MEI_FROM = 55

local RUNS: { [Action]: { order: { string }, arena: string? } } = {
	quests = { order = { "quests" } },
	boss = { order = { "boss", "quests" } },
	raid = { order = { "raid" }, arena = "ton" },
	pit = { order = { "raid" }, arena = "pit" },
	done = { order = {} },
	["end"] = { order = {} },
}

local RerollPlan = {
	BOOST_PRICE = 250000, -- Double EXP, 30 minutes, read live on v1328
	FEATHERS = 3,
}

function RerollPlan.decide(state: State): (Action, string)
	if state.level >= MAX_LEVEL then
		if not state.perma then
			return "done", "Curse 60. Infinite lives can't be reborn"
		elseif state.reborn == nil then
			return "done", "Can't tell if you were reborn, so no life is ended"
		elseif state.reborn then
			return "done", "Second life finished. Start a new perma death slot in the menu"
		elseif state.yen < RerollPlan.BOOST_PRICE then
			return "pit", `Saving yen for Double EXP ({math.floor(state.yen / RerollPlan.BOOST_PRICE * 100)}%)`
		elseif not state.mayEnd then
			return "done", "Curse 60. Turn on Reincarnate at 60 to go on"
		end
		return "end", "Ready to be reborn"
	end
	local nextRoll = (math.floor(state.level / LEVELS_PER_ROLL) + 1) * LEVELS_PER_ROLL
	local text = `Curse {state.level}, next reroll at {nextRoll}`
	-- raids and bosses are risky on the last life
	local lastLife = state.perma and state.lives < 2
	if state.level >= RAID_FROM and state.level < RAID_TO and not lastLife then
		return "raid", text
	elseif state.level >= MEI_FROM and state.feathers < RerollPlan.FEATHERS and not lastLife then
		return "boss", text
	end
	return "quests", text
end

-- The order for the queue, and the arguments that replace the player's raid settings.
function RerollPlan.runs(action: Action): ({ string }, { [string]: GoalArguments.Arguments }?)
	local run = RUNS[action]
	return table.clone(run.order), if run.arena then { raid = { runs = 0, arena = run.arena } } else nil
end

return table.freeze(RerollPlan)
