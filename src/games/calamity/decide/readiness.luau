--!strict
-- What to put right before a job, a raid or an assessment: health, food, unspent points.
-- Each thing is tried once per run and has a time limit, so a missing shop or a slow heal
-- never blocks the farm: the run goes on and the note says what is still wrong.

local HUNGER_LOW = 50 -- below this the hunger flaw starts (docs: game/for-the-script, G28)
local LIMITS = table.freeze({ rest = 90, eat = 20, buy = 90, points = 20 } :: { [string]: number }) -- seconds (design)

export type Action = "go" | "wait" | "rest" | "eat" | "buy" | "points"

export type Facts = {
	health: number, -- percent
	hunger: number?, -- percent; nil when the game does not say
	hasFood: boolean,
	canBuyFood: boolean, -- a shop is known and the yen reserve allows it
	points: number, -- unspent
	inCombat: boolean,
}

export type Rules = {
	returnHealth: number, -- FarmReturnHp
	retreatHealth: number, -- FarmRetreatHp
	buyFood: boolean, -- FarmAutoFood
	pointsBatch: number, -- 0 leaves points alone (FarmAutoStats off)
}

export type Memory = { spent: { [string]: number }, current: string?, best: number? }

export type Check = { action: Action, text: string, note: string? }

local Readiness = {}

function Readiness.new(): Memory
	return { spent = {}, current = nil }
end

-- Call it each step until it answers "go". `memory` lasts for one job, raid or assessment.
function Readiness.step(memory: Memory, facts: Facts, rules: Rules, dt: number): Check
	if facts.inCombat then
		memory.current = nil
		return { action = "wait", text = "Waiting: combat to end" }
	end

	local current = memory.current
	if current then
		memory.spent[current] = (memory.spent[current] or 0) + dt
	end
	local function open(action: string): boolean
		return (memory.spent[action] or 0) < LIMITS[action]
	end
	local function doing(action: Action, text: string): Check
		memory.current = action
		return { action = action, text = text }
	end

	local health = math.floor(facts.health + 0.5)
	if facts.health <= rules.retreatHealth and facts.health >= (memory.best or -math.huge) + 1 then
		memory.best, memory.spent.rest = facts.health, 0 -- too hurt to go on, and it does heal
	end
	if facts.health < rules.returnHealth and open("rest") then
		return doing("rest", `Healing before going on, {health}%`)
	end

	local note: string? = if facts.health <= rules.retreatHealth then "Still hurt, and nothing heals" else nil
	if facts.hunger and facts.hunger < HUNGER_LOW then
		if facts.hasFood and open("eat") then
			return doing("eat", "Eating")
		elseif not facts.hasFood and rules.buyFood and facts.canBuyFood and open("buy") then
			return doing("buy", "Buying food")
		end
		note = note or if facts.hasFood
			then "Hungry, and eating did not work"
			elseif rules.buyFood then "Hungry, and food can't be bought now"
			else "Hungry. Turn on Buy food"
	end

	if rules.pointsBatch > 0 and facts.points >= rules.pointsBatch and open("points") then
		return doing("points", `Spending {facts.points} points`)
	end

	memory.current = nil
	return { action = "go", text = "Ready", note = note }
end

return Readiness
