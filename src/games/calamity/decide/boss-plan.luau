--!strict
-- Which boss is worth fighting now, and why the others are not. Among chosen bosses that are up and
-- allowed: full reward first, then the nearest (docs: feature-plan N4). farm/bosses.luau reads the game.
local BossPlan = {}

-- Advised levels [notes, from guides], by the first word of the name. settings.luau shows them in its
-- option texts; tests/boss-plan_spec.luau keeps both equal. A name not here is never held back.
local LEVELS = table.freeze({
	choso = 40, ogi = 40, naoya = 42, hanami = 45, yaga = 45, jogo = 50, toji = 50, mei = 50, meimei = 50,
	maki = 50, higuruma = 50, megumi = 50, finger = 50, yuta = 55, sukuna = 60, gojo = 60, mahoraga = 60,
	centipede = 30, spider = 32, mantis = 36, serpent = 40,
} :: { [string]: number })
local MAMMOTHS = { "centipede", "spider", "mantis", "serpent" }

export type Boss = {
	key: string,
	name: string,
	level: number?, -- advised
	distance: number?, -- studs; nil: the place is not known
	isUp: boolean,
	sealed: boolean,
	waitSec: number, -- until it is back
	payWaitSec: number, -- until the full reward is back; 0: ready
	taken: boolean, -- another player's fight
	asideSec: number, -- we could not reach or start it
}

export type Rules = {
	level: number?, -- of the character; nil: not known
	fullRewardOnly: boolean,
	aboveLevel: boolean,
}

local function clock(seconds: number): string
	local whole = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", whole // 60, whole % 60)
end

function BossPlan.levelOf(key: string, name: string): number?
	local function first(text: string): string
		return (string.gsub(string.lower(string.match(text, "%S+") or ""), "[^%w]", ""))
	end
	return LEVELS[first(key)] or LEVELS[first(name)]
end

-- names: whatever texts the model carries, since its attribute is not known to hold the kind
function BossPlan.mammothLevel(names: { string }): number?
	for _, name in names do
		for _, kind in MAMMOTHS do
			if string.find(string.lower(name), kind, 1, true) then
				return LEVELS[kind]
			end
		end
	end
	return nil
end

-- The rules that also hold for a boss that already stands in the world. Returns why not, or nil.
function BossPlan.refusal(boss: { level: number?, payWaitSec: number, taken: boolean }, rules: Rules): string?
	if boss.taken then
		return "someone is fighting it"
	elseif boss.level and rules.level and rules.level < boss.level and not rules.aboveLevel then
		return `level {boss.level} advised, you are {rules.level}`
	elseif rules.fullRewardOnly and boss.payWaitSec > 0 then
		return `reward in {clock(boss.payWaitSec)}, skipped`
	end
	return nil
end

function BossPlan.reward(boss: Boss): string
	return if boss.payWaitSec > 0 then `reward in {clock(boss.payWaitSec)}` else "full reward"
end

-- Whether to go there now, and its state for the board
function BossPlan.judge(boss: Boss, rules: Rules): (boolean, string)
	local refusal = BossPlan.refusal(boss, rules)
	if refusal then
		return false, refusal
	elseif boss.sealed then
		return false, "someone is fighting it"
	elseif not boss.isUp then
		return false, `back in {clock(boss.waitSec)}`
	elseif not boss.distance then
		return false, "location unknown"
	elseif boss.asideSec > 0 then
		return false, `could not start it, again in {clock(boss.asideSec)}`
	end
	return true, "ready, " .. BossPlan.reward(boss) .. (if boss.level then "" else ", level unknown")
end

-- Seconds until a refused boss may be worth another look, or nil when time alone changes nothing
local function openIn(boss: Boss, rules: Rules): number?
	local levelHolds = boss.level ~= nil and rules.level ~= nil and rules.level < boss.level and not rules.aboveLevel
	if levelHolds or boss.taken or boss.sealed or not boss.distance then
		return nil
	end
	return math.max(boss.waitSec, boss.asideSec, if rules.fullRewardOnly then boss.payWaitSec else 0)
end

-- The boss to go to, or nil and what the farm waits for
function BossPlan.pick(bosses: { Boss }, rules: Rules): (Boss?, string)
	local best: Boss? = nil
	local soonest: Boss? = nil
	local soonestIn = math.huge
	for _, boss in bosses do
		if BossPlan.judge(boss, rules) then
			local full, bestFull = boss.payWaitSec <= 0, best ~= nil and best.payWaitSec <= 0
			if not best or (full and not bestFull)
				or (full == bestFull and (boss.distance or math.huge) < (best.distance or math.huge)) then
				best = boss
			end
		else
			local left = openIn(boss, rules) or math.huge
			if not soonest or left < soonestIn then
				soonest, soonestIn = boss, left
			end
		end
	end
	if best then
		return best, BossPlan.reward(best)
	elseif soonest then
		local _, why = BossPlan.judge(soonest, rules)
		return nil, `{soonest.name}: {why}`
	end
	return nil, "No bosses selected"
end

return BossPlan
