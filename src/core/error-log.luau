--!strict
-- Keeps each distinct error once with a count, and stops a feature that keeps failing
-- (standards LIF-5). Nothing leaves the player's machine.

local STOP_FAILURES = 5 -- (LIF-5, design)
local STOP_WINDOW = 10 -- seconds (LIF-5, design)
local MAX_ENTRIES = 200 -- messages that differ every time must not fill the memory

export type Entry = { feature: string, message: string, count: number, firstAt: number, lastAt: number }

export type Options = {
	clock: () -> number,
	onNew: ((entry: Entry) -> ())?, -- a message seen for the first time
	onStop: ((feature: string, message: string) -> ())?, -- turn the feature off here
}

type ErrorLogData = {
	_options: Options,
	_entries: { Entry }, -- oldest first
	_byKey: { [string]: Entry },
	_failures: { [string]: { number } }, -- recent failure times by feature
	_stopped: { [string]: string },
}

local ErrorLog = {}
ErrorLog.__index = ErrorLog

export type ErrorLog = typeof(setmetatable({} :: ErrorLogData, ErrorLog))

local function keyOf(feature: string, message: string): string
	return feature .. "\0" .. message
end

function ErrorLog.new(options: Options): ErrorLog
	local data: ErrorLogData = {
		_options = options,
		_entries = {},
		_byKey = {},
		_failures = {},
		_stopped = {},
	}
	return setmetatable(data, ErrorLog)
end

-- Returns the entry when the message is new.
function ErrorLog._count(self: ErrorLog, feature: string, message: string, now: number): Entry?
	local known = self._byKey[keyOf(feature, message)]
	if known then
		known.count += 1
		known.lastAt = now
		return nil
	end
	if #self._entries >= MAX_ENTRIES then
		local oldest = table.remove(self._entries, 1) :: Entry
		self._byKey[keyOf(oldest.feature, oldest.message)] = nil
	end
	local entry: Entry = { feature = feature, message = message, count = 1, firstAt = now, lastAt = now }
	table.insert(self._entries, entry)
	self._byKey[keyOf(feature, message)] = entry
	return entry
end

-- The callbacks reach the UI and the game, which may be gone. Their failure is only listed:
-- calling them about it could fail for ever.
function ErrorLog._call(self: ErrorLog, feature: string, callback: any, ...: any)
	if not callback then
		return
	end
	local ok, err = pcall(callback, ...)
	if not ok then
		self:_count(feature, "While handling an error: " .. tostring(err), self._options.clock())
	end
end

-- Records a failure that was already handled. Five in ten seconds stop the feature.
function ErrorLog.report(self: ErrorLog, feature: string, err: any)
	local now = self._options.clock()
	local message = tostring(err)
	local new = self:_count(feature, message, now)

	local recent: { number } = {}
	for _, at in self._failures[feature] or {} do
		if now - at <= STOP_WINDOW then
			table.insert(recent, at)
		end
	end
	table.insert(recent, now)
	self._failures[feature] = recent
	local stops = #recent >= STOP_FAILURES and not self._stopped[feature]
	if stops then
		self._stopped[feature] = message
	end
	if new then
		self:_call(feature, self._options.onNew, new)
	end
	if stops then
		self:_call(feature, self._options.onStop, feature, message)
	end
end

-- Calls `fn` unless the feature has stopped. Returns ok, then what `fn` returned.
function ErrorLog.run(self: ErrorLog, feature: string, fn: (...any) -> ...any, ...: any): (boolean, ...any)
	if self._stopped[feature] then
		return false
	end
	local results = table.pack(pcall(fn, ...))
	if not results[1] then
		self:report(feature, results[2])
		return false
	end
	return true, table.unpack(results, 2, results.n)
end

-- The sentence for the feature's row, or nil while it may run.
function ErrorLog.stoppedText(self: ErrorLog, feature: string): string?
	local message = self._stopped[feature]
	return if message then "Stopped after repeated errors: " .. message else nil
end

-- Lets a stopped feature try again, when the player turns it on.
function ErrorLog.reset(self: ErrorLog, feature: string)
	self._failures[feature] = nil
	self._stopped[feature] = nil
end

function ErrorLog.entries(self: ErrorLog): { Entry }
	return table.clone(self._entries)
end

return ErrorLog
