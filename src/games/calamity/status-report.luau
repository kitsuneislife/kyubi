--!strict
-- What the script is doing, in the shape the window's status panel takes (ui/status.luau). `build` turns the
-- states of the goals and the arbiter into it; `new` reports it at once on a change and at least every
-- BEAT seconds. Pure: it knows neither the game nor a window.
local StatusReport = {}
StatusReport.__index = StatusReport

StatusReport.BEAT = 5 -- the panel calls a report old after 10 s

export type Progress = { label: string, value: number, max: number, text: string? }
export type Line = { label: string, text: string }
export type Step = { text: string, why: string?, action: { id: string, label: string }? }
export type Input = {
	goal: string?, -- the label of the chosen goal, nil when it is Off
	running: boolean,
	paused: boolean, -- the player pressed Pause
	state: string, -- of the goals: off, running, finishing, waiting or blocked
	text: string,
	note: string, -- why the activities before this one were passed over
	activity: string?,
	names: { [string]: string }, -- activity id to label
	plan: { string }, -- activity ids, first first
	hold: string?, -- why nothing may act now: a pause, death
	manual: string?, -- what the player does by hand
	needs: string?, -- what only the player can solve: the headline when nothing else runs, else the first step
	progress: Progress?,
	session: { Line }?,
	steps: { Step }?, -- worth doing now
	held: { [string]: string }?, -- setting id to why it has no effect now
}
export type Raw = {
	state: string,
	headline: string?,
	why: string?,
	nextUp: string?,
	activities: { [string]: { text: string, running: boolean } }?,
	action: { id: string, label: string }?,
	progress: Progress?,
	session: { Line }?,
	steps: { Step }?,
	held: { [string]: string }?,
}

local PAUSE = { id = "pause", label = "Pause" } -- the goal still runs, so there is nothing to resume

local function sentence(text: string): string
	return string.upper(string.sub(text, 1, 1)) .. string.sub(text, 2)
end

local function build(input: Input): Raw
	if not input.goal then
		return { state = "off" }
	elseif not input.running then
		if input.paused then
			return { state = "paused", headline = input.goal, why = "You paused it." }
		end
		-- what ended the last run, when it ended by itself
		local ended = if input.text ~= "" and input.text ~= "Off" then input.text .. "." else nil
		return {
			state = "ready",
			headline = input.goal,
			why = ended,
			nextUp = "press Start when the settings look right.",
		}
	elseif input.hold or input.manual then
		return {
			state = "paused",
			headline = sentence(input.hold or input.manual or ""),
			why = "The goal goes on after that.",
			action = PAUSE,
		}
	end

	local id = input.activity
	local working = id ~= nil and (input.state == "running" or input.state == "finishing")
	if not working and input.needs then
		return { state = "attention", headline = input.needs, why = if input.note ~= "" then input.note else input.text, action = PAUSE }
	elseif not id or not working then
		return { state = "waiting", headline = input.text, why = input.note }
	end
	local nextUp = nil
	local note = input.note
	if input.state == "finishing" then
		note = "This is finished first."
	else
		local place = table.find(input.plan, id)
		local after = if place then input.plan[place + 1] else nil
		nextUp = if after then (input.names[after] or after) .. "." else nil
	end
	local name = input.names[id] or id
	return {
		state = "working",
		headline = input.text,
		why = if note ~= "" then `{name}. {note}` else name,
		nextUp = nextUp,
		activities = { [id] = { text = input.text, running = true } },
	}
end

function StatusReport.build(input: Input): Raw
	local raw = build(input)
	raw.progress, raw.session, raw.steps, raw.held = input.progress, input.session, input.steps, input.held
	if input.running and input.needs and raw.state ~= "attention" then
		raw.steps = table.move(input.steps or {}, 1, #(input.steps or {}), 2, { { text = input.needs } })
	end
	return raw
end

-- The same text for the same report
local function mark(value: any): string
	if type(value) ~= "table" then
		return tostring(value)
	end
	local parts: { string } = {}
	for key, item in value do
		table.insert(parts, tostring(key) .. "=" .. mark(item))
	end
	table.sort(parts)
	return "{" .. table.concat(parts, "\0") .. "}"
end

type Data = {
	_read: () -> Input,
	_clock: () -> number,
	_onError: ((err: any) -> ())?,
	_listeners: { (raw: Raw) -> () },
	_last: Raw?,
	_mark: string,
	_sentAt: number,
}
export type Reporter = typeof(setmetatable({} :: Data, StatusReport))

function StatusReport.new(read: () -> Input, clock: () -> number, onError: ((err: any) -> ())?): Reporter
	return setmetatable({
		_read = read,
		_clock = clock,
		_onError = onError,
		_listeners = {},
		_last = nil,
		_mark = "",
		_sentAt = -math.huge,
	} :: Data, StatusReport)
end

function StatusReport.report(self: Reporter): Raw
	return StatusReport.build(self._read())
end

-- Calls `listener(raw)` now, on every change and at least every BEAT seconds. Returns a function that stops it.
function StatusReport.onChange(self: Reporter, listener: (raw: Raw) -> ()): () -> ()
	table.insert(self._listeners, listener)
	self._sentAt = -math.huge
	self:step()
	return function()
		local index = table.find(self._listeners, listener)
		if index then
			table.remove(self._listeners, index)
		end
	end
end

-- A few times per second
function StatusReport.step(self: Reporter)
	local raw = self:report()
	local new = mark(raw)
	local now = self._clock()
	if new == self._mark and now - self._sentAt < StatusReport.BEAT then
		return
	end
	self._mark, self._sentAt = new, now
	for _, listener in table.clone(self._listeners) do
		local ok, err = pcall(listener, raw)
		if not ok and self._onError then
			self._onError(err)
		end
	end
end

return StatusReport
