--!strict
-- The debug log's flight recorder: the last lines, always in memory, one line per decision.
-- A line below the current level returns before any text is built. A line that repeats is counted
-- on the first one. Every line goes through `clean` before it is kept, so nothing private stays
-- here. Writing to disk is log-files.luau's work; this module touches no file and no game object.

export type Level = "error" | "warn" | "info" | "debug"
export type Mode = "off" | "errors" | "normal" | "everything"
export type Entry = {
	at: number, -- by the option clock
	lastAt: number,
	level: Level,
	category: string,
	text: string,
	count: number,
	_raw: string, -- only to compare; cleared when the line can no longer repeat
	_queued: boolean,
	_queuedAt: number,
}
export type Filter = { category: string?, since: number?, level: Level?, limit: number? }

export type Options = {
	clock: () -> number,
	-- Wall time of `clock() == 0` in seconds, to print the time of a line.
	epoch: number,
	clean: (text: string) -> string,
	capacity: number?,
}

type RecorderData = {
	version: number, -- changes with every line, for whoever draws them
	_options: Options,
	_capacity: number,
	_ring: { Entry },
	_next: number,
	_recent: { Entry },
	_recentNext: number,
	_mode: Mode,
	_floor: number,
	_fileFloor: number,
	_queue: { Entry },
	_lost: number, -- lines the file never got
	_windowAt: number,
	_windowCount: number,
	_dropped: number,
	_flag: string?,
	_flagKind: string?,
}

local Recorder = {}
Recorder.__index = Recorder

export type Recorder = typeof(setmetatable({} :: RecorderData, Recorder))

Recorder.CATEGORIES = table.freeze({ "combat", "move", "job", "raid", "grade", "goal", "settings", "ui", "script" })
Recorder.MODES = table.freeze({ "off", "errors", "normal", "everything" })

local RANK: { [string]: number } = { error = 1, warn = 2, info = 3, debug = 4 }
-- What each mode keeps in memory and what it sends to the file.
local MEMORY: { [string]: number } = { off = 0, errors = 2, normal = 4, everything = 4 }
local TO_FILE: { [string]: number } = { off = 0, errors = 2, normal = 3, everything = 4 }

local CAPACITY = 1000
local RECENT = 8 -- lines a new one is compared with
local REPEAT_SECONDS = 30
local MAX_RAW = 2000 -- bytes looked at
local MAX_TEXT = 400 -- bytes kept
local WINDOW_SECONDS = 5
local WINDOW_LINES = 100 -- new lines per window; errors may use twice as many
local MAX_QUEUE = 500

function Recorder.new(options: Options): Recorder
	local data: RecorderData = {
		version = 0,
		_options = options,
		_capacity = options.capacity or CAPACITY,
		_ring = {},
		_next = 1,
		_recent = {},
		_recentNext = 1,
		_mode = "normal",
		_floor = MEMORY.normal,
		_fileFloor = TO_FILE.normal,
		_queue = {},
		_lost = 0,
		_windowAt = -math.huge,
		_windowCount = 0,
		_dropped = 0,
		_flag = nil,
		_flagKind = nil,
	}
	return setmetatable(data, Recorder)
end

function Recorder.setMode(self: Recorder, mode: Mode)
	if not MEMORY[mode] then
		error("unknown recording mode: " .. tostring(mode), 2)
	end
	self._mode = mode
	self._floor = MEMORY[mode]
	self._fileFloor = TO_FILE[mode]
	self.version += 1
end

function Recorder.mode(self: Recorder): Mode
	return self._mode
end

-- For callers whose arguments cost something to gather.
function Recorder.wants(self: Recorder, level: Level): boolean
	return RANK[level] <= self._floor
end

-- One line, no control characters, cut without leaving half a UTF-8 character.
local function shorten(text: string, limit: number): string
	text = string.gsub(text, "%c+", " ")
	if #text <= limit then
		return text
	end
	local cut = string.gsub(string.sub(text, 1, limit), "[\192-\247][\128-\191]*$", "")
	return cut .. "..."
end

function Recorder._enqueue(self: Recorder, entry: Entry, now: number)
	if entry._queued or RANK[entry.level] > self._fileFloor then
		return
	end
	if #self._queue >= MAX_QUEUE then
		self._lost += 1
		return
	end
	entry._queued = true
	entry._queuedAt = now
	table.insert(self._queue, entry)
end

function Recorder._push(self: Recorder, level: Level, category: string, raw: string, now: number)
	local entry: Entry = {
		at = now,
		lastAt = now,
		level = level,
		category = category,
		text = shorten(self._options.clean(raw), MAX_TEXT),
		count = 1,
		_raw = raw,
		_queued = false,
		_queuedAt = now,
	}
	self._ring[self._next] = entry
	self._next = self._next % self._capacity + 1
	local old = self._recent[self._recentNext]
	if old then
		old._raw = ""
	end
	self._recent[self._recentNext] = entry
	self._recentNext = self._recentNext % RECENT + 1
	self.version += 1
	self:_enqueue(entry, now)
	if level == "error" then
		self:flag("error", entry.text)
	end
end

-- True when this line may still be added: a loop that writes a new text every frame must not
-- push the useful minutes out of the memory.
function Recorder._admit(self: Recorder, level: Level, now: number): boolean
	if now - self._windowAt >= WINDOW_SECONDS then
		local dropped = self._dropped
		self._windowAt, self._windowCount, self._dropped = now, 0, 0
		if dropped > 0 then
			self:_push("warn", "script", ("%d lines left out: too many at once"):format(dropped), now)
		end
	end
	self._windowCount += 1
	if self._windowCount > (if level == "error" then WINDOW_LINES * 2 else WINDOW_LINES) then
		self._dropped += 1
		return false
	end
	return true
end

function Recorder._write(self: Recorder, level: Level, category: string, text: any, ...: any)
	local raw = if select("#", ...) > 0 then string.format(text, ...) else tostring(text)
	raw = string.sub(raw, 1, MAX_RAW)
	local now = self._options.clock()
	for _, entry in self._recent do
		if entry._raw == raw and entry.level == level and entry.category == category and now - entry.lastAt < REPEAT_SECONDS then
			entry.count += 1
			entry.lastAt = now
			self.version += 1
			if now - entry._queuedAt >= REPEAT_SECONDS then
				self:_enqueue(entry, now)
			end
			return
		end
	end
	if self:_admit(level, now) then
		self:_push(level, category, raw, now)
	end
end

-- Adds a line. `text` is a format when arguments follow; use %* for a value of any type.
-- It never throws: a log line must not break the work it describes.
function Recorder.log(self: Recorder, level: Level, category: string, text: string, ...: any)
	if RANK[level] > self._floor then
		return
	end
	-- a wrong format, or a tostring or `clean` that throws
	local ok = pcall(self._write, self, level, category, text, ...)
	if not ok then
		pcall(self._write, self, "warn", "script", "a log line could not be written")
	end
end

-- Marks a moment worth a snapshot on disk; `kind` is "error" or "stuck".
function Recorder.flag(self: Recorder, kind: string, why: string)
	if self._floor == 0 or self._flag and self._flagKind == "error" then
		return
	end
	self._flag, self._flagKind = shorten(self._options.clean(why), MAX_TEXT), kind
end

function Recorder.takeFlag(self: Recorder): (string?, string?)
	local kind, why = self._flagKind, self._flag
	self._flagKind, self._flag = nil, nil
	return kind, why
end

function Recorder._time(self: Recorder, at: number): string
	return os.date("!%H:%M:%S", math.floor(self._options.epoch + at)) :: any
end

function Recorder.render(self: Recorder, entry: Entry): string
	local line = ("%s %-5s %-8s %s"):format(self:_time(entry.at), entry.level, entry.category, entry.text)
	if entry.count > 1 then
		line ..= (" (x%d, last %s)"):format(entry.count, self:_time(entry.lastAt))
	end
	return line
end

-- Rendered lines, oldest first; with a limit, the newest ones.
function Recorder.lines(self: Recorder, filter: Filter?): { string }
	local wanted: Filter = filter or {}
	local rank = if wanted.level then RANK[wanted.level] else 4
	local limit = wanted.limit or math.huge
	local found: { string } = {}
	local size = #self._ring
	for back = 1, size do
		local entry = self._ring[(self._next - 1 - back) % size + 1]
		if #found >= limit then
			break
		end
		if
			(not wanted.category or entry.category == wanted.category)
			and (not wanted.since or entry.lastAt >= wanted.since)
			and RANK[entry.level] <= rank
		then
			table.insert(found, self:render(entry))
		end
	end
	local size2 = #found
	for i = 1, size2 // 2 do
		found[i], found[size2 - i + 1] = found[size2 - i + 1], found[i]
	end
	return found
end

-- The lines the file still needs. They leave the queue: the caller writes or loses them.
function Recorder.drain(self: Recorder): { string }
	if #self._queue == 0 then
		return {}
	end
	local lines: { string } = {}
	for _, entry in self._queue do
		entry._queued = false
		table.insert(lines, self:render(entry))
	end
	table.clear(self._queue)
	if self._lost > 0 then
		table.insert(lines, ("(%d lines did not fit in this file)"):format(self._lost))
		self._lost = 0
	end
	return lines
end

function Recorder.size(self: Recorder): number
	return #self._ring
end

function Recorder.clear(self: Recorder)
	table.clear(self._ring)
	table.clear(self._recent)
	table.clear(self._queue)
	self._next, self._recentNext = 1, 1
	self._lost, self._dropped = 0, 0
	self._flag, self._flagKind = nil, nil
	self.version += 1
end

return Recorder
