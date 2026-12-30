--!strict
-- Runs the chosen goal: asks goal-arguments for the plan, lets the core queue pick, and starts,
-- steps and stops the activity. It never writes a setting. Nothing runs before start(): a goal
-- read from a file waits for the player, or for the resume after a teleport.
-- A raid or job the plan did not ask for is only defended (ARB-8); one that was running when
-- the goal changed, or when a limit was reached, is finished first.

local GoalArguments = require("../decide/goal-arguments")
local Queue = require("../../../core/queue")

local LEGACY_AGAIN = 5 -- seconds before an activity that had nothing to do is asked again (design)
local DONE_AGAIN = 5
local HELPERS: { [string]: boolean } = { vouch = true, stats = true, assess = true } -- run beside the goal itself
local MAX_TURN = 300 -- seconds another entry may keep the raids waiting for their turn (design)

-- Every method takes the activity itself first.
export type Activity = {
	id: string,
	name: string,
	refresh: ((self: any, now: number, dt: number) -> ())?,
	ready: ((self: any) -> (boolean, string?))?,
	busy: ((self: any) -> boolean)?,
	start: ((self: any) -> ())?,
	step: (self: any, dt: number) -> any, -- a machine status
	-- Old loops only know by trying: false and why when there was nothing to do.
	try: ((self: any, dt: number) -> (boolean, string?))?,
	stop: ((self: any, why: string?) -> ())?,
}

export type Services = {
	clock: () -> number,
	get: GoalArguments.Get,
	reroll: GoalArguments.Reroll?,
	activities: { any },
	hands: any,
	level: () -> number,
	questNeedsRaid: (() -> boolean)?, -- a side quest waits for a raid
	onError: ((id: string, err: any) -> ())?,
}

-- What only the player can solve; the farm may go on with something else meanwhile.
export type Need = { kind: "vouch" | "assessment" | "level", text: string }
export type Status = { state: string, text: string, activity: string?, note: string, shown: boolean, needs: Need? }

local Goals = {}
Goals.__index = Goals

type Data = {
	_s: Services,
	_byId: { [string]: any },
	_queue: Queue.Queue,
	_plan: GoalArguments.Plan,
	_enabled: { [string]: boolean },
	_active: string?,
	_running: boolean,
	_startedAt: number,
	_goal: any,
	_finish: string?, -- the activity to end before the new plan counts
	_finished: string?, -- why the farm stopped by itself
	_turnSince: number?,
	_wasBusy: boolean,
	_status: Status,
}
export type Goals = typeof(setmetatable({} :: Data, Goals))

-- Calls a method an activity may not have.
local function ask(activity: any, name: string, ...: any): ...any
	local method = if activity then activity[name] else nil
	if method then
		return method(activity, ...)
	end
	return nil
end

local function off(text: string): Status
	return { state = "off", text = text, activity = nil, note = "", shown = true }
end

function Goals.new(services: Services): Goals
	local self: Goals = setmetatable({
		_s = services,
		_byId = {},
		_queue = nil :: any,
		_plan = { order = {}, arguments = {}, reason = "Off" },
		_enabled = {},
		_active = nil,
		_running = false,
		_startedAt = 0,
		_goal = nil,
		_finish = nil,
		_finished = nil,
		_turnSince = nil,
		_wasBusy = false,
		_status = off("Off"),
	} :: Data, Goals)
	local entries: { Queue.Entry } = {}
	for _, activity in services.activities do
		self._byId[activity.id] = activity
		table.insert(entries, {
			id = activity.id,
			name = activity.name,
			helper = HELPERS[activity.id],
			enabled = function()
				return self._enabled[activity.id] == true
			end,
			ready = function(): (boolean, string?)
				if activity.ready then
					return activity:ready()
				end
				return true, nil
			end,
			busy = function(): boolean
				if activity.busy then
					return activity:busy()
				end
				-- no switch in the middle of a fight, unless the phone or a raid has us
				return services.hands.fighting() and not self:_committed()
			end,
		})
	end
	self._queue = Queue.new({
		clock = services.clock,
		order = function()
			return self._plan.order
		end,
		entries = entries,
		onError = services.onError,
	})
	return self
end

-- The raid or job going on, asked for or not.
function Goals._committed(self: Goals): string?
	for _, id in { "raid", "jobs" } do
		local activity = self._byId[id]
		if activity and activity:committed() then
			return id
		end
	end
	return nil
end

function Goals._stopActive(self: Goals, why: string)
	local active = self._active
	self._active = nil
	if active then
		ask(self._byId[active], "stop", why)
	end
end

-- The player pressed Start, or a teleport resumed the farm.
function Goals.start(self: Goals)
	if self._running then
		return
	end
	self._running = true
	self._finished = nil
	self._startedAt = self._s.clock()
	self._goal = self._s.get("FarmGoal")
	for _, activity in self._s.activities do
		ask(activity, "newRun")
	end
end

-- Stops by itself, and keeps saying why.
function Goals.finish(self: Goals, why: string)
	self._finished = why
	self:stop(why)
end

function Goals.stop(self: Goals, why: string?)
	if self._running then
		self:_stopActive(why or "the farm stopped")
		self._s.hands.stay()
	end
	self._running = false
	self._finish = nil
	self._status = off(self._finished or why or "Off")
end

-- A limit of the player that was reached, or nil.
function Goals._limit(self: Goals): string?
	local minutes = tonumber(self._s.get("FarmStopMinutes")) or 0
	if minutes > 0 and self._s.clock() - self._startedAt >= minutes * 60 then
		return `Finished: {minutes} minutes are over`
	end
	local level = tonumber(self._s.get("FarmStopLevel")) or 0
	if level > 0 and self._s.level() >= level then
		return `Finished: level {level} reached`
	end
	return nil
end

function Goals._replan(self: Goals)
	local goal = self._s.get("FarmGoal")
	if goal ~= self._goal then -- a goal chosen midway starts with clean records, as Start does
		self._goal = goal
		self._startedAt = self._s.clock()
		for _, activity in self._s.activities do
			ask(activity, "newRun")
		end
	end
	local active = self._active
	local wanted = active ~= nil and self._enabled[active] == true
	local plan = GoalArguments.resolve(self._s.get, self._s.reroll)
	local quests = table.find(plan.order, "quests")
	if quests and self._s.questNeedsRaid and self._s.questNeedsRaid() and not table.find(plan.order, "raid") then
		plan.order = table.clone(plan.order)
		table.insert(plan.order, quests, "raid")
		plan.arguments.raid = { runs = 1, turn = true }
	end
	self._plan = plan
	table.clear(self._enabled)
	for _, id in plan.order do
		self._enabled[id] = true
	end
	-- a raid or job the plan no longer has is finished first
	if self._goal == "off" then
		self._finish = nil
	elseif wanted and active and not self._enabled[active] and active == self:_committed() then
		self._finish = active
	end
end

-- Only fights back. Used in a raid or job nobody asked for, and when nothing can run.
function Goals._defend(self: Goals, state: string, text: string, note: string)
	local fought, words = self._s.hands.defend()
	if not fought then
		self._s.hands.stay()
	end
	self._status = { state = state, text = if fought then words or "Fighting back" else text, activity = nil,
		note = note, shown = true }
end

function Goals._runAlone(self: Goals, id: string, dt: number, state: string, note: string)
	if self._active ~= id then
		self:_stopActive("finishing what was begun")
		self._active = id
		self._byId[id]:start()
	end
	local status = self._byId[id]:step(dt)
	if status.phase == "done" or status.phase == "setAside" then
		self._byId[id]:start()
	end
	self._status = { state = state, text = status.text, activity = id, note = note, shown = true }
end

local function skippedNote(skipped: { Queue.Skipped }): string
	local notes: { string } = {}
	for _, entry in skipped do
		if entry.reason ~= "Off" then
			table.insert(notes, `{entry.name}: {entry.reason}`)
		end
	end
	return table.concat(notes, ". ")
end

-- Raids that had their turn get the next one once another entry finished something.
function Goals._turn(self: Goals, id: string?, now: number)
	local raid = self._byId.raid
	if not raid or id == "raid" or id == nil then
		self._turnSince = nil
		return
	end
	local activity: any = self._byId[id]
	local since = self._turnSince or now
	self._turnSince = since
	local busy = self._s.hands.fighting()
	if activity.busy then
		busy = ask(activity, "busy") == true
	end
	if (self._wasBusy and not busy) or now - since >= MAX_TURN then
		self._turnSince = nil
		raid:newTurn()
	end
	self._wasBusy = busy
end

function Goals._pick(self: Goals, dt: number, now: number)
	local pick = self._queue:step(nil)
	for _ = 1, #self._s.activities do
		local id = pick.current
		local activity: any = if id then self._byId[id] else nil
		local try = if activity then activity.try else nil
		if not id or not try then
			break
		end
		local ran, reason = ask(activity, "try", dt)
		if ran then
			break
		end
		self._queue:setAside(id, LEGACY_AGAIN, reason or "Nothing to do")
		pick = self._queue:step(nil)
	end

	local id, note = pick.current, skippedNote(pick.skipped)
	self:_turn(id, now)
	if id ~= self._active then
		self:_stopActive("another activity is first")
		self._active = id
		if id then
			ask(self._byId[id], "start")
		end
	end
	if not id then
		self:_defend("waiting", if #pick.skipped > 0 then pick.text else "Waiting: something to do", note)
		return
	end
	local activity = self._byId[id]
	local status = activity:step(dt)
	if status.phase == "setAside" then
		self._queue:setAside(id, status.secondsLeft or 120, status.why or status.text)
		ask(activity, "stop", "set aside")
	elseif status.phase == "done" then
		self._queue:setAside(id, DONE_AGAIN, status.text)
		ask(activity, "stop", "done")
	end
	self._status = { state = "running", text = status.text, activity = id, note = note, shown = true }
end

-- Once per frame, after hands.update.
function Goals.step(self: Goals, dt: number)
	if self._running then
		self:_run(dt)
	end
	if self._running then
		self._status.needs = self:_needs()
	end
end

function Goals._run(self: Goals, dt: number)
	local now = self._s.clock()
	for _, activity in self._s.activities do
		ask(activity, "refresh", now, dt)
	end
	self:_replan()

	local limit = self:_limit()
	local committed = self:_committed()
	if limit then
		if committed and (committed == self._active or self._enabled[committed]) then
			self:_runAlone(committed, dt, "finishing", limit)
			return
		end
		self:finish(limit)
		return
	elseif self._goal == "off" then
		self:stop("Off")
		return
	end

	local jobs = self._byId.jobs
	if jobs then
		jobs:setArguments(self._plan.arguments.jobs)
		if self._enabled.jobs and committed ~= "raid" then
			jobs:answer()
		end
	end
	if self._byId.raid then
		self._byId.raid:setArguments(self._plan.arguments.raid)
	end

	-- a call nobody asked for may ring: only the job itself takes the character
	if committed == "jobs" and not self._enabled.jobs and self._finish ~= "jobs" and not jobs:playing() then
		committed = nil
	end
	if committed then
		if self._finish == committed or self._enabled[committed] then
			self:_runAlone(committed, dt, if self._enabled[committed] then "running" else "finishing", "")
		else
			self:_stopActive("in a " .. committed)
			local what = if committed == "raid" then "raid" else "job"
			self:_defend("blocked", `Only defending: this {what} is not in the plan`, "")
		end
		return
	end
	self._finish = nil
	if #self._plan.order == 0 then
		self:_stopActive("the plan is empty")
		self:_defend("blocked", self._plan.reason or "Nothing to do", "")
		return
	end
	self:_pick(dt, now)
end

-- Is this activity in the plan that runs now?
function Goals.wants(self: Goals, id: string): boolean
	return self._running and self._enabled[id] == true
end

function Goals.running(self: Goals): boolean
	return self._running
end

function Goals.status(self: Goals): Status
	return self._status
end

-- The vouch activity speaks for the promotion, also with its own switch off.
function Goals._needs(self: Goals): Need?
	local promotion: Need? = ask(self._byId.vouch, "needs")
	if promotion and (self._goal == "grade" or (promotion.kind == "vouch" and self._enabled.jobs)) then
		return promotion
	end
	return if self._enabled.raid then ask(self._byId.raid, "needs") else nil
end

return Goals
