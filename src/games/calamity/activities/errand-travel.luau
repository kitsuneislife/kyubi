--!strict
-- One trip of an errand with its retries: claim, go, read, wait 2, 5 and 15 s after a failure,
-- then leave the goal aside for two minutes (standards FSM-3). Call `step` every tick while the
-- errand needs to be somewhere, and `stop` when it does not.

local Arbiter = require("../../../core/arbiter")
local Navigation = require("./navigation")

export type Options = {
	clock: () -> number,
	arbiter: Arbiter.Arbiter,
	navigation: Navigation.Navigation,
	owner: string,
	rung: number,
	reason: string, -- what others read while this errand moves: "the farm is moving"
}

export type Status = "moving" | "arrived" | "paused" | "waiting" | "aside"

-- What is remembered of a goal that failed.
type Record = {
	tries: number,
	waitUntil: number, -- no trip before this moment
	aside: boolean,
	why: string,
}

type ErrandData = { _options: Options, _failed: { [string]: Record } }

local RETRY_AFTER = { 2, 5, 15 } -- seconds (FSM-3)
local ASIDE = 120
local FORGET_AFTER = 120 -- seconds after the wait is over
local PLACE_GRID = 20 -- studs; the same name further away is another goal
local ASIDE_SENT_BACK = 20 -- navigation.md: no other way is looked for

local Errand = {}
Errand.__index = Errand

export type Errand = typeof(setmetatable({} :: ErrandData, Errand))

function Errand.new(options: Options): Errand
	local data: ErrandData = { _options = options, _failed = {} }
	return setmetatable(data, Errand)
end

function Errand.stop(self: Errand)
	self._options.navigation:stop(self._options.owner)
	self._options.arbiter:release(self._options.owner)
end

local function keyOf(goal: Navigation.Goal): string
	if goal.key then
		return goal.key
	end
	local at = goal.at
	if not at then
		return goal.label
	end
	local function cell(value: number): number
		return math.round(value / PLACE_GRID)
	end
	return ("%s@%d,%d,%d"):format(goal.label, cell(at.X), cell(at.Y), cell(at.Z))
end

-- Going back and forth between goals must not reset their tries, so each has its own record.
local function recordOf(self: Errand, key: string, now: number): Record?
	for other, record in self._failed do
		if now >= record.waitUntil + FORGET_AFTER or (record.aside and now >= record.waitUntil) then
			self._failed[other] = nil
		end
	end
	return self._failed[key]
end

local function fail(self: Errand, key: string, result: Navigation.Result, now: number): Record
	local old = self._failed[key]
	local tries = (if old then old.tries else 0) + 1
	local sentBack = result.reason == "sent_back"
	local delay = if sentBack then ASIDE_SENT_BACK else RETRY_AFTER[tries]
	local record = { tries = tries, waitUntil = now + (delay or ASIDE), aside = sentBack or not delay, why = result.text }
	self._failed[key] = record
	self:stop()
	return record
end

local function waitingFor(record: Record, now: number): (Status, string)
	return if record.aside then "aside" else "waiting",
		("%s. Trying again in %d s"):format(record.why, math.ceil(record.waitUntil - now))
end

function Errand.step(self: Errand, goal: Navigation.Goal): (Status, string)
	local options = self._options
	local now = options.clock()
	local key = keyOf(goal)
	local record = recordOf(self, key, now)
	if record and now < record.waitUntil then
		return waitingFor(record, now)
	end

	local lease, holder = options.arbiter:claim({
		owner = options.owner,
		rung = options.rung,
		need = { "move" },
		want = { "face", "collide" },
		reason = options.reason,
	})
	if not lease then
		local _, closed = options.arbiter:gate()
		return "paused", "Paused: " .. (closed or (if holder then holder.reason else "waiting for a turn"))
	end
	local navigation = options.navigation
	local result = navigation:poll(navigation:go(lease, goal))
	if result.status == "failed" then
		return waitingFor(fail(self, key, result, now), now)
	elseif result.status == "arrived" then
		self._failed[key] = nil
		return "arrived", result.text
	end
	-- Held by the game, typing or a menu: nothing the errand can do, the same as a lost lease
	return if result.status == "paused" or result.reason == "held" then "paused" else "moving", result.text
end

return Errand
