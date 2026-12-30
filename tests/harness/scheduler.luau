-- Clock, threads and signals for the offline harness. Time only moves in step().
local Types = require("./types")

local Scheduler = {}

-- First line of the bundle in the call stack, so a leak names its source.
local function site(co: thread?): string
	for level = 1, 12 do
		local source, line
		if co then
			source, line = debug.info(co, level - 1, "sl")
		else
			source, line = debug.info(level + 1, "sl")
		end
		if source == nil then
			break
		end
		if source == "calamity" or source == '[string "calamity"]' then
			return "dist/calamity.luau:" .. tostring(line)
		end
	end
	return "harness"
end
Scheduler.site = site

function Scheduler.new()
	local s = {
		now = 1000, -- os.clock at start; high enough that "never happened" (0) is long ago
		errors = {}, -- uncaught thread errors, as the Roblox console would show
		conns = {}, -- [connection] = site
		threads = {}, -- [thread] = site where it was started
	}
	local queue = {} -- { at, since, co }
	local deferred = {}
	local onCancel = {} -- [thread] = undo of whatever it waits on

	local function settle(co, ok, err)
		if not ok then
			table.insert(s.errors, { message = tostring(err), trace = debug.traceback(co) })
		end
		if coroutine.status(co) == "dead" then
			s.threads[co] = nil
			onCancel[co] = nil
		end
	end
	local function resume(co, ...)
		if coroutine.status(co) ~= "suspended" then
			return
		end
		onCancel[co] = nil
		settle(co, coroutine.resume(co, ...))
	end
	s.resume = resume

	local function toThread(fn)
		if type(fn) == "thread" then
			return fn
		end
		if type(fn) ~= "function" then
			error("task library expects a function or thread, got " .. typeof(fn), 3)
		end
		local co = coroutine.create(fn)
		s.threads[co] = site()
		return co
	end

	function s.spawn(fn, ...)
		local co = toThread(fn)
		resume(co, ...)
		return co
	end

	-- Parks the running thread until resume() is called on it.
	function s.park(undo)
		local co = coroutine.running()
		onCancel[co] = undo or function() end
		return coroutine.yield()
	end

	local task = {}
	s.task = task
	task.spawn = s.spawn
	function task.defer(fn, ...)
		local co = toThread(fn)
		table.insert(deferred, { co = co, args = table.pack(...) })
		return co
	end
	function task.delay(sec, fn, ...)
		local co = toThread(fn)
		table.insert(queue, { at = s.now + (tonumber(sec) or 0), since = s.now, co = co, args = table.pack(...) })
		return co
	end
	function task.wait(sec)
		table.insert(queue, { at = s.now + (tonumber(sec) or 0), since = s.now, co = coroutine.running() })
		return coroutine.yield()
	end
	function task.cancel(co)
		if type(co) ~= "thread" then
			error("task.cancel expects a thread, got " .. typeof(co), 2)
		end
		local status = coroutine.status(co)
		if status == "dead" then
			return
		elseif status ~= "suspended" then
			error("cannot cancel thread", 2)
		end
		if onCancel[co] then
			onCancel[co]()
			onCancel[co] = nil
		end
		for i = #queue, 1, -1 do
			if queue[i].co == co then
				table.remove(queue, i)
			end
		end
		coroutine.close(co)
		s.threads[co] = nil
	end
	setmetatable(task, {
		__index = function(_, key)
			return Types.unknown("task." .. tostring(key), 2)
		end,
	})

	function s.flush()
		local guard = 0
		while #deferred > 0 do
			guard += 1
			if guard > 80 then
				error("harness: task.defer re-entrancy exceeded 80 rounds")
			end
			local list = deferred
			deferred = {}
			for _, item in list do
				resume(item.co, table.unpack(item.args, 1, item.args.n))
			end
		end
	end

	-- Threads whose wait is over, oldest first.
	function s.runDue()
		local due, keep = {}, {}
		for _, item in queue do
			table.insert(if item.at <= s.now then due else keep, item)
		end
		queue = keep
		table.sort(due, function(a, b)
			return a.at < b.at
		end)
		for _, item in due do
			if item.args then
				resume(item.co, table.unpack(item.args, 1, item.args.n))
			else
				resume(item.co, s.now - item.since)
			end
		end
		s.flush()
	end

	-- Signals ------------------------------------------------------------------
	local connMt = Types.valueType("RBXScriptConnection", {
		Connected = function(self)
			return rawget(self, "_live") == true
		end,
	}, {
		Disconnect = function(self)
			if rawget(self, "_live") then
				rawset(self, "_live", false)
				s.conns[self] = nil
				local list = rawget(self, "_list")
				local at = table.find(list, self)
				if at then
					table.remove(list, at)
				end
			end
		end,
	})
	local function connect(signal, fn, once)
		if type(fn) ~= "function" then
			error("Attempt to connect failed: Passed value is not a function", 3)
		end
		local list = rawget(signal, "_list")
		local conn = setmetatable({ _live = true, _list = list, _fn = fn, _once = once }, connMt)
		table.insert(list, conn)
		s.conns[conn] = site() .. " on " .. rawget(signal, "_name")
		return conn
	end
	local signalMt = Types.valueType("RBXScriptSignal", {}, {
		Connect = function(self, fn)
			return connect(self, fn, false)
		end,
		Once = function(self, fn)
			return connect(self, fn, true)
		end,
		Wait = function(self)
			local co = coroutine.running()
			local conn
			conn = connect(self, function(...)
				resume(co, ...)
			end, true)
			return s.park(function()
				conn:Disconnect()
			end)
		end,
	})
	function s.signal(name: string)
		return setmetatable({ _name = name, _list = {} }, signalMt)
	end
	function s.fire(signal, ...)
		for _, conn in table.clone(rawget(signal, "_list")) do
			if rawget(conn, "_live") then
				if rawget(conn, "_once") then
					conn:Disconnect()
				end
				s.spawn(rawget(conn, "_fn"), ...)
			end
		end
	end
	function s.disconnectAll(signal)
		for _, conn in table.clone(rawget(signal, "_list")) do
			conn:Disconnect()
		end
	end

	-- What the bundle still has running, with the line it waits on.
	function s.liveThreads()
		local out = {}
		for co, start in s.threads do
			if coroutine.status(co) ~= "dead" then
				table.insert(out, { co = co, start = start, at = site(co) })
			end
		end
		return out
	end
	return s
end

return Scheduler
