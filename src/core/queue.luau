--!strict
-- Picks which activity runs on rung 8, in the player's order (standards ARB-7), and says
-- why every other entry was skipped. It starts nothing: the caller stops `previous` and
-- steps `current`. Order and on/off are read through functions, so a goal or Reroll Farm
-- can supply its own plan without editing the player's settings.

local FAILED = "Its check failed, see the log"
local MIN_DWELL = 1 -- seconds before a new pick may replace the last one (ARB-12)

export type Entry = {
	id: string,
	name: string, -- shown to the player
	enabled: () -> boolean,
	ready: (snapshot: any) -> (boolean, string?), -- could it start now, and if not, why
	busy: ((snapshot: any) -> boolean)?, -- true while it must not be switched away from
	helper: boolean?, -- its reason is the text only when no other entry has one
}

export type Skipped = { id: string, name: string, reason: string }

export type Pick = {
	current: string?,
	previous: string?, -- what ran before this step
	changed: boolean,
	skipped: { Skipped },
	text: string, -- a status sentence for when nothing runs
}

export type Options = {
	clock: () -> number,
	order: () -> { string }, -- entry ids, first runs first; missing ones go last
	entries: { Entry },
	-- A callback of an entry that failed, or of `order` (id "order"). Once until it works.
	onError: ((id: string, err: any) -> ())?,
}

type Aside = { untilTime: number, reason: string }

type QueueData = {
	_options: Options,
	_byId: { [string]: Entry },
	_aside: { [string]: Aside },
	_current: string?,
	_switchedAt: number,
	_order: { string }, -- the last one that could be read
	_failing: { [string]: boolean }, -- callbacks that failed the last time
}

local Queue = {}
Queue.__index = Queue

export type Queue = typeof(setmetatable({} :: QueueData, Queue))

function Queue.new(options: Options): Queue
	local byId: { [string]: Entry } = {}
	for _, entry in options.entries do
		if byId[entry.id] then
			error("queue entry declared twice: " .. entry.id, 2)
		end
		byId[entry.id] = entry
	end
	local data: QueueData = {
		_options = options,
		_byId = byId,
		_aside = {},
		_current = nil,
		_switchedAt = -math.huge,
		_order = {},
		_failing = {},
	}
	return setmetatable(data, Queue)
end

-- Calls something of one entry. It reads the game and may fail, which must not cost the
-- other entries their turn. Returns ok, then what it returned.
function Queue._ask(self: Queue, id: string, what: string, fn: any, snapshot: any): (boolean, any, any)
	local key = id .. "." .. what
	local ok, value: any, extra: any = pcall(fn, snapshot)
	local onError = self._options.onError
	if not ok and not self._failing[key] and onError then
		pcall(onError, id, value)
	end
	self._failing[key] = not ok
	return ok, value, extra
end

function Queue._ordered(self: Queue): { Entry }
	local read, order = self:_ask("order", "order", self._options.order, nil)
	if read then
		self._order = order
	end
	local list: { Entry }, seen: { [string]: boolean } = {}, {}
	for _, id in self._order do
		local entry = self._byId[id]
		if entry and not seen[id] then
			seen[id] = true
			table.insert(list, entry)
		end
	end
	for _, entry in self._options.entries do
		if not seen[entry.id] then
			table.insert(list, entry)
		end
	end
	return list
end

function Queue._isAside(self: Queue, id: string): Aside?
	local aside = self._aside[id]
	if aside and self._options.clock() >= aside.untilTime then
		self._aside[id] = nil
		return nil
	end
	return aside
end

-- Why it cannot run, or nil; and whether it may go on if it is the current one.
function Queue._skipReason(self: Queue, entry: Entry, snapshot: any): (string?, boolean)
	local read, enabled = self:_ask(entry.id, "enabled", entry.enabled, nil)
	if not read then
		return FAILED, false
	elseif not enabled then
		self._aside[entry.id] = nil -- turning it off and on again is a fresh start
		return "Off", false
	end
	local aside = self:_isAside(entry.id)
	if aside then
		local left = math.ceil(aside.untilTime - self._options.clock())
		return `Set aside for {left} s: {aside.reason}`, false
	end
	local checked, ready, reason = self:_ask(entry.id, "ready", entry.ready, snapshot)
	if not checked then
		return FAILED, true
	elseif ready then
		return nil, true
	end
	return if reason and reason ~= "" then reason else "Not ready yet", true
end

-- Call once per frame, after the snapshot is taken.
function Queue.step(self: Queue, snapshot: any): Pick
	local now = self._options.clock()
	local previous = self._current
	local best: string? = nil
	local skipped: { Skipped } = {}
	local currentStays = false

	for _, entry in self:_ordered() do
		local reason, mayStay = self:_skipReason(entry, snapshot)
		if entry.id == previous and mayStay then
			currentStays = now - self._switchedAt < MIN_DWELL
			if not currentStays and entry.busy then
				local read, busy = self:_ask(entry.id, "busy", entry.busy, snapshot)
				currentStays = read and busy == true
			end
		end
		if reason then
			table.insert(skipped, { id = entry.id, name = entry.name, reason = reason })
		else
			best = best or entry.id
		end
	end

	local current = if currentStays then previous else best
	local changed = current ~= previous
	if changed then
		self._current = current
		self._switchedAt = now
	end

	local text, helperText = nil, nil
	for index = #skipped, 1, -1 do
		if skipped[index].id == current then
			table.remove(skipped, index)
		elseif skipped[index].reason ~= "Off" then
			local line = `Waiting: {skipped[index].name}. {skipped[index].reason}`
			if self._byId[skipped[index].id].helper then
				helperText = line
			else
				text = line
			end
		end
	end
	return { current = current, previous = previous, changed = changed, skipped = skipped, text = text or helperText or "Off" }
end

-- Skips an entry for a while, for example after a state machine gave up (FSM-3).
function Queue.setAside(self: Queue, id: string, seconds: number, reason: string)
	if not self._byId[id] then
		error("unknown queue entry: " .. tostring(id), 2)
	end
	if seconds ~= seconds then
		error("set aside for no number of seconds: " .. id, 2)
	end
	self._aside[id] = { untilTime = self._options.clock() + seconds, reason = reason }
end

return Queue
