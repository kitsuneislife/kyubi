--!strict
-- The one loop for slow work: scans, prompts, boss timers (standards LIF-7). Each job has
-- its own rate, and a frame spends only its budget on them; what does not fit runs in the
-- next frame. A job that fails goes to the error log and never takes the others with it.

local BUDGET = 0.002 -- seconds per frame (LIF-7, design)
local STUCK_AFTER = 10 -- seconds a run may take before the error log names it (design)

export type Log = {
	run: (self: any, feature: string, fn: (...any) -> ...any, ...any) -> (boolean, ...any),
	report: (self: any, feature: string, err: any) -> (),
}

-- Times are in seconds from start to return, waits included. The error log has the messages.
export type Stats = {
	name: string,
	runs: number, -- started
	errors: number,
	average: number, -- of the runs that returned
	worst: number,
	waiting: number?, -- how long the current run has been waiting
}

export type Options = {
	clock: () -> number, -- os.clock: must be fine enough to measure one job
	connect: (step: () -> ()) -> any, -- Heartbeat; returns a connection
	log: Log, -- an error-log
	budget: number?,
	cancel: ((thread: thread) -> ())?, -- pass task.cancel in the game; default coroutine.close
	profileBegin: ((label: string) -> ())?, -- debug.profilebegin and debug.profileend
	profileEnd: (() -> ())?,
}

export type JobOptions = {
	name: string, -- also the feature in the error log
	rate: number?, -- runs per second; nil: every frame, before the others and outside the budget
	run: (dt: number) -> (), -- dt: seconds since its last run, without paused time
}

type SchedulerData = {
	_options: Options,
	_jobs: { any }, -- in the order they were added
	_paused: boolean,
	_closed: boolean,
	_connection: any,
}

type JobData = {
	name: string,
	_owner: any,
	_run: (dt: number) -> (),
	_period: number, -- 0: every frame
	_dueAt: number,
	_lastAt: number,
	_paused: boolean,
	_removed: boolean,
	_thread: thread?, -- set while a run is waiting for something
	_startedAt: number, -- of the last run
	_named: boolean, -- the last run was reported as stuck
	_runs: number,
	_errors: number,
	_returned: number,
	_total: number, -- seconds, of the runs that returned
	_worst: number,
}

local Job = {}
Job.__index = Job

local Scheduler = {}
Scheduler.__index = Scheduler

export type Job = typeof(setmetatable({} :: JobData, Job))
export type Scheduler = typeof(setmetatable({} :: SchedulerData, Scheduler))

-- Due at once, as if its last run was one period ago.
local function restart(job: Job, now: number)
	job._dueAt = now
	job._lastAt = now - job._period
end

function Job.pause(self: Job)
	self._paused = true
end

function Job.resume(self: Job)
	if self._paused then
		self._paused = false
		restart(self, self._owner._options.clock())
	end
end

-- Removes the job. `scope:add(scheduler:add({ ... }))` does it with the feature's cleanup.
function Job.destroy(self: Job)
	if self._removed then
		return
	end
	self._removed = true
	local jobs = self._owner._jobs
	local index = table.find(jobs, self)
	if index then
		table.remove(jobs, index)
	end
	local thread = self._thread
	self._thread = nil
	-- a job may remove itself; then its thread is not suspended and ends alone
	if thread and coroutine.status(thread) == "suspended" then
		local cancel: ((thread: thread) -> ())? = self._owner._options.cancel
		if cancel then
			cancel(thread)
		else
			coroutine.close(thread)
		end
	end
end

function Scheduler.new(options: Options): Scheduler
	local data: SchedulerData = {
		_options = options,
		_jobs = {},
		_paused = false,
		_closed = false,
		_connection = nil,
	}
	local scheduler = setmetatable(data, Scheduler)
	scheduler._connection = options.connect(function()
		scheduler:step()
	end)
	return scheduler
end

function Scheduler.add(self: Scheduler, options: JobOptions): Job
	local rate = options.rate
	if self._closed then
		error("the scheduler is closed: " .. options.name, 2)
	elseif rate and not (rate > 0 and rate < math.huge) then
		error("job rate must be above 0: " .. options.name, 2)
	end
	for _, other in self._jobs do
		if other.name == options.name then
			error("job added twice: " .. options.name, 2)
		end
	end
	local data: JobData = {
		name = options.name,
		_owner = self,
		_run = options.run,
		_startedAt = 0,
		_named = false,
		_runs = 0,
		_errors = 0,
		_returned = 0,
		_total = 0,
		_worst = 0,
		_period = if rate then 1 / rate else 0,
		_dueAt = 0,
		_lastAt = 0,
		_paused = false,
		_removed = false,
		_thread = nil,
	}
	local job = setmetatable(data, Job)
	restart(job, self._options.clock())
	table.insert(self._jobs, job)
	return job
end

-- A run that waits (a server call) keeps only its own job busy: it does not start again
-- until the first run returns.
function Scheduler._start(self: Scheduler, job: Job, now: number)
	local options = self._options
	local dt = now - job._lastAt
	job._lastAt = now
	job._dueAt += job._period
	if job._dueAt <= now then
		job._dueAt = now + job._period -- late: skip the missed runs instead of catching up
	end
	local thread = coroutine.create(function()
		local ran = false
		local ok = options.log:run(job.name, function()
			ran = true -- the log does not call a feature it has stopped
			job._runs += 1
			job._startedAt = options.clock()
			job._named = false
			job._run(dt)
		end)
		job._thread = nil
		if ran then
			local took = options.clock() - job._startedAt
			job._returned += 1
			job._total += took
			job._worst = math.max(job._worst, took)
			if not ok then
				job._errors += 1
			end
		end
	end)
	job._thread = thread
	local profileBegin, profileEnd = options.profileBegin, options.profileEnd
	if profileBegin then
		profileBegin(job.name)
	end
	coroutine.resume(thread)
	if profileEnd then
		profileEnd()
	end
end

-- A second copy is never started: the first may still wake up and act twice.
local function nameIfStuck(job: Job, log: Log, now: number)
	if job._thread and not job._named and now - job._startedAt >= STUCK_AFTER then
		job._named = true
		log:report(job.name, `{job.name} has not returned after {STUCK_AFTER} s`)
	end
end

function Scheduler.stats(self: Scheduler): { Stats }
	local now = self._options.clock()
	local out: { Stats } = {}
	for _, job: Job in self._jobs do
		table.insert(out, {
			name = job.name,
			runs = job._runs,
			errors = job._errors,
			average = if job._returned > 0 then job._total / job._returned else 0,
			worst = job._worst,
			waiting = if job._thread then now - job._startedAt else nil,
		})
	end
	return out
end

-- Runs one frame. The connection calls it.
function Scheduler.step(self: Scheduler)
	if self._paused or self._closed then
		return
	end
	local clock = self._options.clock
	local now = clock()
	local due: { Job } = {}
	for _, job: Job in table.clone(self._jobs) do
		nameIfStuck(job, self._options.log, now)
		if job._removed or job._paused or job._thread then
			continue
		elseif job._period == 0 then
			self:_start(job, now)
		elseif job._dueAt <= now then
			table.insert(due, job)
		end
	end
	-- the job due for the longest goes first, so none starves
	table.sort(due, function(a: Job, b: Job): boolean
		return a._dueAt < b._dueAt
	end)
	local budget = self._options.budget or BUDGET
	for index, job in due do
		if index > 1 and clock() - now >= budget then
			return
		end
		-- an earlier job of this frame may have paused or removed it, or everything
		if self._paused or self._closed then
			return
		elseif not job._removed and not job._paused then
			self:_start(job, now)
		end
	end
end

-- Stops every job until `resume`. Runs that already began are not interrupted.
function Scheduler.pause(self: Scheduler)
	self._paused = true
end

function Scheduler.resume(self: Scheduler)
	if self._paused then
		self._paused = false
		local now = self._options.clock()
		for _, job in self._jobs do
			restart(job, now)
		end
	end
end

-- Ends the loop and every job. `scope:add(scheduler)` calls it.
function Scheduler.destroy(self: Scheduler)
	if self._closed then
		return
	end
	self._closed = true
	for _, job in table.clone(self._jobs) do
		job:destroy()
	end
	self._connection:Disconnect()
end

return Scheduler
