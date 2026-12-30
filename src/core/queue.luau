--!strict
-- Picks which activity runs on rung 8, in the player's order (standards ARB-7), and says
-- why every other entry was skipped. It starts nothing: the caller stops `previous` and
-- steps `current`. Order and on/off are read through functions, so a goal or Reroll Farm
-- can supply its own plan without editing the player's settings.

local MIN_DWELL = 1 -- seconds before a new pick may replace the last one (ARB-12)

export type Entry = {
	id: string,
	name: string, -- shown to the player
	enabled: () -> boolean,
	ready: (snapshot: any) -> (boolean, string?), -- could it start now, and if not, why
	busy: ((snapshot: any) -> boolean)?, -- true while it must not be switched away from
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
}

type Aside = { untilTime: number, reason: string }

type QueueData = {
	_options: Options,
	_byId: { [string]: Entry },
	_aside: { [string]: Aside },
	_current: string?,
	_switchedAt: number,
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
	}
	return setmetatable(data, Queue)
end

function Queue._ordered(self: Queue): { Entry }
	local list: { Entry }, seen: { [string]: boolean } = {}, {}
	for _, id in self._options.order() do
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

function Queue._skipReason(self: Queue, entry: Entry, snapshot: any): string?
	if not entry.enabled() then
		self._aside[entry.id] = nil -- turning it off and on again is a fresh start
		return "Off"
	end
	local aside = self:_isAside(entry.id)
	if aside then
		local left = math.ceil(aside.untilTime - self._options.clock())
		return `Set aside for {left} s: {aside.reason}`
	end
	local ready, reason = entry.ready(snapshot)
	if ready then
		return nil
	end
	return if reason and reason ~= "" then reason else "Not ready yet"
end

-- Call once per frame, after the snapshot is taken.
function Queue.step(self: Queue, snapshot: any): Pick
	local now = self._options.clock()
	local previous = self._current
	local best: string? = nil
	local skipped: { Skipped } = {}
	local currentStays = false

	for _, entry in self:_ordered() do
		local reason = self:_skipReason(entry, snapshot)
		if entry.id == previous and entry.enabled() and not self:_isAside(entry.id) then
			currentStays = now - self._switchedAt < MIN_DWELL
				or (entry.busy ~= nil and entry.busy(snapshot))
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

	local text = "Off"
	for index = #skipped, 1, -1 do
		if skipped[index].id == current then
			table.remove(skipped, index)
		elseif skipped[index].reason ~= "Off" then
			text = `Waiting: {skipped[index].name}. {skipped[index].reason}`
		end
	end
	return { current = current, previous = previous, changed = changed, skipped = skipped, text = text }
end

-- Skips an entry for a while, for example after a state machine gave up (FSM-3).
function Queue.setAside(self: Queue, id: string, seconds: number, reason: string)
	if not self._byId[id] then
		error("unknown queue entry: " .. tostring(id), 2)
	end
	self._aside[id] = { untilTime = self._options.clock() + seconds, reason = reason }
end

return Queue
