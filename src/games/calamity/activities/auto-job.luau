--!strict
-- Auto job: clock in, answer, ride, do the objectives, come home, again. decide/job-flow says
-- which state; job-objectives plays the job itself. The machine claims nothing: the hands of
-- the farm hold the leases, so waiting for a call never blocks anything.

local Arbiter = require("../../../core/arbiter")
local Ladder = require("../../../core/ladder")
local Machine = require("../../../core/state-machine")
local JobFlow = require("../decide/job-flow")
local JobObjectives = require("./job-objectives")
local Readiness = require("../decide/readiness")

local FOREVER = 900 -- seconds: a job has no time of its own; its states start over in themselves
local CLOCK_AGAIN = 300 -- seconds to leave a phone that does not clock in, so that other goals get their turn
local CAR_AGAIN = 120 -- seconds before trying a car there was no way to once more (standard for things set aside)
local MIN_LOST, DEFAULT_RETURN, DEFAULT_RETREAT = 3, 70, 35

export type Services = {
	arbiter: Arbiter.Arbiter,
	phone: any,
	mission: any,
	place: any,
	hands: any,
	prompts: any,
	raidId: () -> string?,
	route: () -> string?, -- Promo.Route
	setting: (id: string) -> any,
	serverNow: () -> number,
}

local AutoJob = {}
AutoJob.__index = AutoJob

type Data = {
	id: string,
	name: string,
	record: JobFlow.Record,
	_s: Services,
	_objectives: JobObjectives.JobObjectives,
	_machine: Machine.Machine,
	_facts: JobFlow.Facts?,
	_job: any,
	_me: any,
	_now: number,
	_dt: number,
	_endedAt: number,
	_carUntil: number, -- the car is left alone until then
	_text: string,
	_ready: Readiness.Memory,
	_readyText: string,
	_whileWaiting: boolean,
	_begun: boolean, -- the last step was inside a job
}
export type AutoJob = typeof(setmetatable({} :: Data, AutoJob))

local function setting(self: AutoJob, id: string, default: number): number
	return tonumber(self._s.setting(id)) or default
end

-- Standing about: whoever hurts us comes first, also while waiting for a call
local function wait(self: AutoJob)
	if not self._s.hands.defend() then
		self._s.hands.stay()
	end
end

local function play(self: AutoJob, _snapshot: any, dt: number)
	self._text = self._objectives:step(self._job, self._me, dt, self._now)
end

local function said(_snapshot: any, self: any): string
	return self._text
end

local function objective(extra: { [string]: any }?): Machine.State
	local state: any = {
		text = said,
		timeout = FOREVER,
		onTimeout = "Objective",
		checkpoint = true,
		step = play,
		exit = function(self: AutoJob)
			self._s.prompts.release()
		end,
	}
	for key, value in extra or {} do
		state[key] = value
	end
	return state
end

local STATES: { [string]: Machine.State } = {
	Check = {
		text = function(_snapshot, self: AutoJob)
			return self._readyText
		end,
		timeout = 600,
		onTimeout = "Check",
		enter = function(self: AutoJob)
			self._ready = Readiness.new()
		end,
		step = wait,
	},
	ClockIn = {
		text = "Clocking in on the phone",
		timeout = 30,
		onTimeout = Machine.RETRY,
		step = function(self: AutoJob)
			wait(self)
			self._s.phone.clockIn(self._now)
		end,
	},
	WaitCall = { text = "Waiting: a call from the school", timeout = 600, onTimeout = "WaitCall", step = wait },
	Answer = {
		text = "Answering the call",
		timeout = 40, -- the briefing alone may take 20 s
		onTimeout = Machine.RETRY,
		step = wait,
	},
	Board = {
		text = "Going to the car",
		timeout = 60,
		onTimeout = Machine.RETRY,
		step = function(self: AutoJob)
			local car = self._job.car
			if car and not car.boarding then
				local status = self._s.hands.go({
					kind = "point", key = "car", label = "the car", at = car.at, reach = 4.8, height = 2.2, lift = 20,
				})
				if status ~= "arrived" then
					if status == "aside" then
						self._carUntil = self._now + CAR_AGAIN
					end
					return
				end
			end
			self._s.hands.stay()
		end,
	},
	Transit = {
		text = "Travelling to the job",
		timeout = 60,
		onTimeout = "Transit",
		checkpoint = true,
		step = function(self: AutoJob)
			self._s.hands.stay()
		end,
	},
	Objective = objective(),
	Talk = objective(),
	Boss = objective(),
	Leave = objective(),
	Return = {
		text = "Returning from the job",
		timeout = 40,
		onTimeout = Machine.RETRY,
		step = function(self: AutoJob)
			self._s.hands.stay()
		end,
	},
	Done = { terminal = "done", text = "Finished the jobs" },
	SetAside = { terminal = "setAside", text = "The phone does not answer" },
}

function AutoJob.new(services: Services): AutoJob
	local self: AutoJob = setmetatable({
		id = "jobs",
		name = "Phone jobs",
		record = JobFlow.newRecord(),
		_s = services,
		_objectives = JobObjectives.new(services),
		_machine = nil :: any,
		_facts = nil,
		_job = nil,
		_me = nil,
		_now = 0,
		_dt = 0,
		_endedAt = -math.huge,
		_carUntil = 0,
		_text = "Looking at the job",
		_ready = Readiness.new(),
		_readyText = "Getting ready for a job",
		_whileWaiting = false,
		_begun = false,
	} :: Data, AutoJob)
	self._machine = Machine.new({
		name = "Auto job",
		rung = Ladder.ACTIVITY,
		initial = "Check",
		setAside = "SetAside",
		states = STATES,
		next = JobFlow.next,
		derive = JobFlow.derive,
		cooldown = function()
			return if self._machine:status().state == "ClockIn" then CLOCK_AGAIN else nil
		end,
	}, services.arbiter, self)
	return self
end

-- For the spec: the table itself must stay valid.
AutoJob.states = STATES

-- A new run of the farm: old losses no longer count.
function AutoJob.newRun(self: AutoJob)
	local counted = self.record.counted
	self.record = JobFlow.newRecord()
	self.record.counted = counted
end

-- Looks at the game. Every frame, also while another activity works: a job must be counted
-- and a call must be answered then too.
function AutoJob.refresh(self: AutoJob, now: number, dt: number)
	local s = self._s
	self._now, self._dt = now, dt
	local job, me = s.mission.read(now), s.hands.me()
	self._job, self._me = job, me
	if JobFlow.count(self.record, job.serial, job.outcome, job.name) then
		self._endedAt = now
		if job.outcome == "lost" then
			self._objectives:lost()
		end
		self._objectives:reset()
	end
	if not job.car or job.car.boarding then
		self._carUntil = 0 -- the next one may be reachable
	end
	local verb: string? = nil
	if job.inJob then
		verb = self._objectives:look(job, me, now, s.serverNow())
	end
	local ready = Readiness.step(self._ready, {
		health = me.health, hunger = nil, hasFood = false, canBuyFood = false, points = 0, inCombat = me.inCombat,
	}, {
		returnHealth = setting(self, "FarmReturnHp", DEFAULT_RETURN),
		retreatHealth = setting(self, "FarmRetreatHp", DEFAULT_RETREAT),
		buyFood = false,
		pointsBatch = 0,
	}, dt)
	self._readyText = if ready.action == "go" then "Getting ready for a job" else ready.text
	self._facts = {
		inRaid = s.raidId() ~= nil,
		call = s.phone.call(),
		phone = s.phone.state(),
		note = s.phone.note(),
		route = s.route(),
		travel = job.travel,
		complete = job.complete,
		inJob = job.inJob,
		car = job.car ~= nil,
		carAside = now < self._carUntil,
		talking = job.talk ~= nil or (job.window and job.inJob),
		verb = verb,
		prepared = ready.action == "go",
		sinceJob = now - self._endedAt,
		wanted = 0,
		maxLost = setting(self, "FarmJobMaxFails", MIN_LOST),
		record = self.record,
	}
end

-- Answers the phone. Needs no hands, so a fight elsewhere does not lose the call.
function AutoJob.answer(self: AutoJob)
	self._s.phone.answer(self._now)
end

-- A call or a job is going on, whatever the plan says.
function AutoJob.committed(self: AutoJob): boolean
	local facts = self._facts
	return facts ~= nil and JobFlow.committed(facts)
end

function AutoJob.playing(self: AutoJob): boolean
	local job = self._job
	return job ~= nil and (job.inJob or job.travel ~= nil or job.complete)
end

function AutoJob.setArguments(self: AutoJob, arguments: any)
	self._whileWaiting = arguments ~= nil and arguments.whileWaiting == true
end

function AutoJob.ready(self: AutoJob): (boolean, string?)
	local facts = self._facts
	if not facts then
		return false, "Looking at the phone"
	end
	local ok, reason = JobFlow.ready(facts)
	if ok and self._whileWaiting and facts.phone == "waiting" and not JobFlow.committed(facts) then
		return false, "Waiting for a call"
	end
	return ok, reason
end

function AutoJob.busy(self: AutoJob): boolean
	return self:committed()
end

function AutoJob.start(self: AutoJob)
	self._machine:start()
end

function AutoJob.step(self: AutoJob, dt: number): Machine.Status
	local committed = self:committed()
	if committed and not self._begun and self._machine:status().phase == "retrying" then
		self._machine:stop("it began meanwhile") -- no waiting out a retry with enemies around
		self._machine:start()
	end
	self._begun = committed
	return self._machine:step(self._facts, dt)
end

function AutoJob.stop(self: AutoJob, why: string?)
	self._machine:stop(why)
end

function AutoJob.status(self: AutoJob): Machine.Status
	return self._machine:status()
end

return AutoJob
