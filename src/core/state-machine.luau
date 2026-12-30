--!strict
-- Runs one long activity as a declared table of states (standards FSM-1 to FSM-8).
--
-- Each step, in this order: claim what the state needs, enter it if new, `step`, ask
-- `next`, then check the timeout and progress. If the claim is refused the machine is
-- paused: no `enter` or `step` runs and no timer counts. After a pause it asks `derive`
-- where it stands, so it never continues from an old position (ARB-11). While another owner
-- is in the way it goes on asking, so the state can still change and `exit` run; while the
-- gate is closed nothing is asked.
--
-- A pause ends the lease, and with it everything a state began with that lease. So `enter`
-- runs again in the same state whenever it goes on with another lease; its time goes on.
-- Write `enter` so that it can run twice without an `exit` in between.
--
-- A machine may work for another one, as combat does for a raid. The caller passes its own
-- lease to `step`; the machine then claims and releases nothing. In the caller's state:
-- `enter` starts it, `step` steps it, `exit` stops it; the caller's `onLost` calls `lose`.
--
-- Callbacks that throw are not caught here: run `step` through the error log's `run`, and
-- call `stop` when the log says the feature has stopped.

local Arbiter = require("./arbiter")

local RETRY = "Retry" -- destination: this try failed, wait and start over
local RETRY_WAITS = table.freeze({ 2, 5, 15 }) -- seconds before each retry (FSM-3, design)
local SET_ASIDE_SECONDS = 120 -- (FSM-3, design)
local STALL_STEPS = table.freeze({ 5.5, 10.5 }) -- re-path, change approach (FSM-4)
local STALL_FAIL = 15.5 -- one more interval, then the try fails (design)

export type Text = string | (snapshot: any, ctx: any) -> string

export type State = {
	text: Text, -- what it does: "Fighting Sukuna"
	why: Text?, -- what it waits for
	-- Ending states (Done, SetAside) have only `terminal` and `text`.
	terminal: ("done" | "setAside")?,
	timeout: number?, -- seconds, required unless terminal
	-- A state or Machine.RETRY, required unless terminal. Only RETRY counts as a failure, so
	-- states that time out into each other never end.
	onTimeout: string?,
	need: { string }?, -- resources; none means it only watches
	want: { string }?,
	rung: number?, -- when it differs from the machine's, e.g. a raid in progress
	checkpoint: boolean?, -- reaching it through `next` is progress: forget earlier failures
	enter: ((ctx: any, snapshot: any, lease: Arbiter.Lease?) -> ())?,
	step: ((ctx: any, snapshot: any, dt: number, lease: Arbiter.Lease?) -> ())?,
	exit: ((ctx: any, why: string) -> ())?, -- release keys and prompts; must not yield
	progress: ((snapshot: any) -> number?)?, -- distance, enemy HP, wave
	-- Which way is better: "down" for a distance or HP, "up" for a wave. Then only a new best
	-- counts. Default "any": every change counts, so standing back and forth is never stuck.
	progressTo: ("down" | "up" | "any")?,
	progressStep: number?, -- smallest change that counts, default 1
	onStall: ((ctx: any, snapshot: any, level: number) -> ())?, -- 1 re-path, 2 change approach
}

export type Definition = {
	name: string, -- the arbiter owner, shown to the player; two machines need two names
	rung: number,
	initial: string,
	setAside: string, -- the terminal state used when retries run out
	states: { [string]: State },
	-- Pure. Return a state, Machine.RETRY, or nil to stay; and the reason.
	next: (state: string, snapshot: any, elapsed: number) -> (string?, string?),
	-- Pure. The state the game says we are in, on start and after a pause; nil keeps it.
	derive: ((state: string, snapshot: any) -> string?)?,
	onLost: ((ctx: any, lost: Arbiter.Lost) -> ())?, -- let go of keys; must not yield
	cooldown: ((snapshot: any) -> number?)?, -- a known game cooldown replaces the retries
}

export type Phase = "off" | "running" | "paused" | "retrying" | "done" | "setAside"

export type Status = {
	phase: Phase,
	state: string,
	text: string, -- a full sentence, never empty
	why: string?,
	secondsLeft: number?,
}

type MachineData = {
	_def: Definition,
	_arbiter: Arbiter.Arbiter,
	_ctx: any,
	_phase: Phase,
	_state: string,
	_entered: boolean, -- `enter` has begun, so `exit` is owed
	_ready: boolean, -- `enter` ran with `_readyLease`, and that lease was not lost since
	_readyLease: Arbiter.Lease?,
	_derive: boolean, -- ask `derive` before going on
	_elapsed: number,
	_wait: number, -- seconds left before a retry, or of being set aside
	_failures: number,
	_reason: string,
	_lease: Arbiter.Lease?,
	_borrowed: Arbiter.Lease?, -- the caller's, while it works for another machine
	_mark: number?, -- last progress that counted; the best one when it has a direction
	_remark: boolean, -- the first reading after a pause may be worse than the best one
	_stalled: number,
	_stallLevel: number,
	_run: number, -- changes on start and stop, so a step notices a callback stopped it
	_status: Status,
}

local Machine = {}
Machine.__index = Machine
Machine.RETRY = RETRY

export type Machine = typeof(setmetatable({} :: MachineData, Machine))

local function checkState(def: Definition, name: string, state: State)
	local where = `{def.name}.{name}`
	if state.text == nil or state.text == "" then
		error(where .. " has no text", 4)
	end
	if state.terminal then
		return
	end
	local direction = state.progressTo
	if direction ~= nil and direction ~= "down" and direction ~= "up" and direction ~= "any" then
		error(where .. " has an unknown progressTo", 4)
	end
	local timeout = state.timeout
	if not timeout or not (timeout > 0 and timeout < math.huge) then
		error(where .. " has no timeout", 4)
	end
	local target = state.onTimeout
	if not target or not (target == RETRY or def.states[target]) then
		error(where .. " has no valid onTimeout", 4)
	end
end

-- Throws when a state lacks a timeout, a destination or text. Specs call it too (FSM-2).
function Machine.check(def: Definition)
	for name, state in def.states do
		if name == RETRY then
			error("Retry is reserved: " .. def.name, 3)
		end
		checkState(def, name, state)
	end
	local initial, aside = def.states[def.initial], def.states[def.setAside]
	if not initial or initial.terminal then
		error("initial state is missing or terminal: " .. def.name, 3)
	end
	if not aside or aside.terminal ~= "setAside" then
		error("setAside must name a state with terminal = 'setAside': " .. def.name, 3)
	end
end

function Machine.new(def: Definition, arbiter: Arbiter.Arbiter, ctx: any): Machine
	Machine.check(def)
	local data: MachineData = {
		_def = def,
		_arbiter = arbiter,
		_ctx = ctx,
		_phase = "off",
		_state = def.initial,
		_entered = false,
		_ready = false,
		_readyLease = nil,
		_derive = true,
		_elapsed = 0,
		_wait = 0,
		_failures = 0,
		_reason = "",
		_lease = nil,
		_borrowed = nil,
		_mark = nil,
		_remark = false,
		_stalled = 0,
		_stallLevel = 0,
		_run = 0,
		_status = { phase = "off", state = def.initial, text = "Off", why = nil, secondsLeft = nil },
	}
	return setmetatable(data, Machine)
end

function Machine._resolve(self: Machine, text: Text?, snapshot: any): string?
	local value = if type(text) == "function" then text(snapshot, self._ctx) else text
	return if value ~= "" then value else nil
end

function Machine._report(self: Machine, text: string, why: string?, secondsLeft: number?): Status
	self._status = { phase = self._phase, state = self._state, text = text, why = why, secondsLeft = secondsLeft }
	return self._status
end

function Machine._setState(self: Machine, name: string)
	self._state = name
	self._entered = false
	self._ready = false
	self._readyLease = nil
	self._elapsed = 0
	self._mark = nil
	self._remark = false
	self._stalled = 0
	self._stallLevel = 0
end

-- Runs the old state's `exit`, once the books show the new state: an exit that throws, or
-- calls `stop`, cannot trap the machine. The caller finishes its work, then rethrows.
function Machine._leave(self: Machine, name: string, wasEntered: boolean, why: string, release: boolean): (boolean, any)
	local exit = self._def.states[name].exit
	local ok: boolean, err: any = true, nil
	if wasEntered and exit then
		ok, err = pcall(exit, self._ctx, why) -- it touches the game and may fail
	end
	if release then
		self._lease = nil
		self._arbiter:release(self._def.name)
	end
	return ok, err
end

-- `earned`: `next` chose it from what happened, so a checkpoint counts as progress.
function Machine._goto(self: Machine, name: string, reason: string?, snapshot: any, earned: boolean?): Status
	local old, wasEntered, run = self._state, self._entered, self._run
	local why = if reason and reason ~= "" then reason else "moving on"
	local target = self._def.states[name]
	if name == RETRY then
		return self:_fail(why, snapshot)
	elseif not target then
		error(`{self._def.name}: unknown state {name}`, 0)
	end
	self:_setState(name)
	self._reason = why
	local terminal = target.terminal
	if terminal == "setAside" then
		self._arbiter:tell(self._def.name, "aside", old, why)
	else
		self._arbiter:tell(self._def.name, "state", name, why)
	end
	if terminal then
		self._phase = terminal
		self._wait = if terminal == "setAside" then SET_ASIDE_SECONDS else 0
		self._failures = 0
	elseif target.checkpoint and earned then
		self._failures = 0
	end
	-- stands when a text below fails: whoever steps the machine must still see it end
	self:_report(name, why, if terminal == "setAside" then self._wait else nil)
	local ok, err = self:_leave(old, wasEntered, why, terminal ~= nil)
	if self._run == run then
		local text = self:_resolve(target.text, snapshot) or name
		if terminal == "setAside" then
			self:_report(`{text}: {why}`, why, self._wait)
		else
			self:_report(text, self:_resolve(target.why, snapshot), target.timeout)
		end
	end
	if not ok then
		error(err, 0)
	end
	return self._status
end

function Machine._fail(self: Machine, why: string, snapshot: any): Status
	local cooldown = if self._def.cooldown then self._def.cooldown(snapshot) else nil
	if cooldown and not (cooldown > 0 and cooldown < math.huge) then
		cooldown = nil -- no wait at all would try again every frame
	end
	self._failures += 1
	local wait = RETRY_WAITS[self._failures]
	if cooldown or not wait then
		local status = self:_goto(self._def.setAside, why, snapshot)
		if cooldown then
			self._wait = cooldown
			status.secondsLeft = cooldown
		end
		return status
	end
	local old, wasEntered = self._state, self._entered
	self:_setState(self._def.initial)
	self._derive = true
	self._phase = "retrying"
	self._wait = wait
	self._arbiter:tell(self._def.name, "retry", old, why)
	self._reason = why
	self:_report("Waiting: trying again after a problem", why, wait)
	local ok, err = self:_leave(old, wasEntered, why, true)
	if not ok then
		error(err, 0)
	end
	return self._status
end

function Machine._lose(self: Machine)
	self._lease = nil
	self._ready = false
	self._derive = true
end

-- Tells a machine that works for another one what the caller's lease lost. Only a resource
-- its state needs concerns it.
function Machine.lose(self: Machine, lost: Arbiter.Lost)
	if not self._lease then
		return
	end
	local kept = lost.kept
	for _, resource in self._def.states[self._state].need or {} do
		kept = kept and not table.find(lost.resources, resource)
	end
	if not kept then
		self:_lose()
	end
	if self._def.onLost then
		self._def.onLost(self._ctx, { cause = lost.cause, resources = lost.resources, kept = kept, winner = lost.winner })
	end
end

-- The same as `_acquire` with the caller's lease.
function Machine._borrow(self: Machine, need: { string }, lease: Arbiter.Lease): string?
	for _, resource in need do
		if not self._arbiter:isValid(lease, resource) then
			self:_lose()
			local holder = self._arbiter:holderOf(resource)
			return if holder and holder.owner ~= lease.owner
				then holder.reason
				else `{lease.owner} does not hold {resource}`
		end
	end
	self._lease = lease
	return nil
end

-- Holds what the state needs. Returns the reason when it cannot.
function Machine._acquire(self: Machine, name: string, snapshot: any): string?
	local state = self._def.states[name]
	local need = state.need
	if self._borrowed then
		return self:_borrow(need or {}, self._borrowed)
	end
	if not need or #need == 0 then
		if self._lease then
			self._lease = nil
			self._arbiter:release(self._def.name)
		end
		local open, reason = self._arbiter:gate()
		return if open then nil else (reason or "waiting for the game")
	end
	local lease, holder = self._arbiter:claim({
		owner = self._def.name,
		rung = state.rung or self._def.rung,
		need = need,
		want = state.want,
		reason = self:_resolve(state.text, snapshot) or name,
		onLost = function(lost)
			if not lost.kept then
				self:_lose()
			end
			if self._def.onLost then
				self._def.onLost(self._ctx, lost)
			end
		end,
	})
	if lease then
		self._lease = lease
		return nil
	end
	-- A refused renewal leaves the old lease; a paused machine must hold nothing.
	if self._lease then
		self:_lose()
		self._arbiter:release(self._def.name)
	end
	return if holder then holder.reason else "waiting"
end

function Machine._checkProgress(self: Machine, state: State, snapshot: any, dt: number): boolean
	local value = if state.progress then state.progress(snapshot) else nil
	if value == nil or value ~= value then
		return false
	end
	local mark = self._mark
	local gain = 0
	if mark then
		local direction = state.progressTo
		gain = if direction == "down" then mark - value elseif direction == "up" then value - mark else math.abs(value - mark)
		if self._remark and gain < 0 then
			self._mark = value -- moved back during the pause: measure from here
		end
	end
	self._remark = false
	if mark == nil or gain >= (state.progressStep or 1) then
		self._mark = value
		self._stalled = 0
		self._stallLevel = 0
		return false
	end
	self._stalled += dt
	local nextStep = STALL_STEPS[self._stallLevel + 1]
	if nextStep and self._stalled >= nextStep then
		self._stallLevel += 1
		self._arbiter:tell(self._def.name, "stall", self._state, self._stallLevel)
		if state.onStall then
			state.onStall(self._ctx, snapshot, self._stallLevel)
		end
	end
	return self._stalled >= STALL_FAIL
end

-- Begins from the state the game is in. Does nothing while already on.
function Machine.start(self: Machine)
	if self._phase == "running" or self._phase == "paused" or self._phase == "retrying" then
		return
	end
	self._run += 1
	self:_setState(self._def.initial)
	self._derive = true
	self._failures = 0
	self._phase = "running"
	self:_report("Starting", nil, nil)
	self._arbiter:tell(self._def.name, "start", nil, nil)
end

-- Stops now, through `exit`, and holds nothing. Safe to call any number of times.
function Machine.stop(self: Machine, why: string?)
	if self._phase == "off" then
		return
	end
	local old, wasEntered = self._state, self._entered
	self._run += 1
	self._phase = "off"
	self:_setState(self._def.initial)
	self:_report("Off", why, nil)
	self._arbiter:tell(self._def.name, "stop", why or "turned off", nil)
	local ok, err = self:_leave(old, wasEntered, why or "turned off", true)
	if not ok then
		error(err, 0)
	end
end

function Machine._pause(self: Machine, reason: string): Status
	self._phase = "paused"
	self._derive = true
	return self:_report("Paused: " .. reason, nil, nil)
end

-- Call every frame while the activity is the queue's current one. `dt` is the frame time.
-- `lease` is the caller's, for a machine that works for another one.
function Machine.step(self: Machine, snapshot: any, dt: number, lease: Arbiter.Lease?): Status
	self._borrowed = lease
	if not (dt > 0 and dt < math.huge) then
		dt = 0
	end
	if self._phase == "off" or self._phase == "done" or self._phase == "setAside" then
		return self._status
	end
	if self._phase == "retrying" then
		local open, reason = self._arbiter:gate()
		if not open then
			return self:_report("Paused: " .. (reason or "waiting for the game"), nil, nil)
		end
		self._wait -= dt
		if self._wait > 0 then
			return self:_report("Waiting: trying again after a problem", self._reason, self._wait)
		end
	end

	local def, run = self._def, self._run
	self._arbiter:step() -- a lease that ran out in a long frame is a pause: derive first
	if self._run ~= run then
		return self._status
	end
	local open, closed = self._arbiter:gate()
	if not open then
		return self:_pause(closed or "waiting for the game") -- there may be no character to read
	elseif self._derive then
		local name = (if def.derive then def.derive(self._state, snapshot) else nil) or self._state
		self._derive = false -- a loss during the claim below sets it again
		if name ~= self._state then
			local status = self:_goto(name, "the game moved on", snapshot)
			if def.states[name] == nil or def.states[name].terminal or self._run ~= run then
				return status
			end
		end
	end

	local blocked = self:_acquire(self._state, snapshot)
	if self._run ~= run then
		return self._status
	elseif blocked then
		return self:_pause(blocked)
	end
	self._phase = "running"

	local state, held = def.states[self._state], self._lease
	if self._entered then
		self._elapsed += dt
	end
	if not self._ready or self._readyLease ~= held then
		self._entered = true -- before the call: a failed `enter` may have pressed a key
		if state.enter then
			state.enter(self._ctx, snapshot, held)
		end
		if self._run == run then
			self._ready = self._lease == held
			self._readyLease = held
			self._remark = true
		end
	end
	-- `enter` may have cost the lease by claiming something itself
	if self._run == run and self._lease == held and state.step then
		state.step(self._ctx, snapshot, dt, held)
	end
	if self._run ~= run then
		return self._status
	end

	local target, reason = def.next(self._state, snapshot, self._elapsed)
	if target and target ~= self._state then
		return self:_goto(target, reason, snapshot, true)
	end
	local timeout = state.timeout or 0
	if self._elapsed >= timeout then
		return self:_goto(state.onTimeout or RETRY, "it took too long", snapshot)
	end
	local stuck = self:_checkProgress(state, snapshot, dt)
	if self._run ~= run then
		return self._status
	elseif stuck then
		return self:_fail("no progress", snapshot)
	end
	return self:_report(
		self:_resolve(state.text, snapshot) or self._state,
		self:_resolve(state.why, snapshot),
		timeout - self._elapsed
	)
end

function Machine.status(self: Machine): Status
	return self._status
end

return Machine
