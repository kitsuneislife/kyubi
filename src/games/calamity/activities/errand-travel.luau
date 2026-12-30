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

type ErrandData = {
	_options: Options,
	_key: string?,
	_tries: number,
	_until: number, -- no trip before this moment
	_why: string,
}

local RETRY_AFTER = { 2, 5, 15 } -- seconds (FSM-3)
local ASIDE = 120
local ASIDE_SENT_BACK = 20 -- navigation.md: no other way is looked for

local Errand = {}
Errand.__index = Errand

export type Errand = typeof(setmetatable({} :: ErrandData, Errand))

function Errand.new(options: Options): Errand
	local data: ErrandData = { _options = options, _key = nil, _tries = 0, _until = 0, _why = "" }
	return setmetatable(data, Errand)
end

function Errand.stop(self: Errand)
	self._options.navigation:stop(self._options.owner)
	self._options.arbiter:release(self._options.owner)
end

local function fail(self: Errand, result: Navigation.Result, now: number)
	self._tries += 1
	local delay = if result.reason == "sent_back" then ASIDE_SENT_BACK else RETRY_AFTER[self._tries] or ASIDE
	if delay == ASIDE then
		self._tries = 0
	end
	self._until = now + delay
	self._why = result.text
	self:stop()
end

function Errand.step(self: Errand, goal: Navigation.Goal): (Status, string)
	local options = self._options
	local now = options.clock()
	local key = goal.key or goal.label
	if self._key ~= key then
		self._key = key
		self._tries = 0
		self._until = 0
	end
	if now < self._until then
		local left = math.ceil(self._until - now)
		return if left > RETRY_AFTER[#RETRY_AFTER] then "aside" else "waiting",
			("%s. Trying again in %d s"):format(self._why, left)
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
		fail(self, result, now)
		return "waiting", result.text
	elseif result.status == "arrived" then
		self._tries = 0
		return "arrived", result.text
	end
	return if result.status == "paused" then "paused" else "moving", result.text
end

return Errand
