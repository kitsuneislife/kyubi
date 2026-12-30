--!strict
-- What the script is doing, in the shape the window's status panel takes (ui/status.luau). `build` turns the
-- states of the goals and the arbiter into it; `new` reports it at once on a change and at least every
-- BEAT seconds. Pure: it knows neither the game nor a window.
local StatusReport = {}
StatusReport.__index = StatusReport

StatusReport.BEAT = 5 -- the panel calls a report old after 10 s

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
}
export type Raw = {
	state: string,
	headline: string?,
	why: string?,
	nextUp: string?,
	activities: { [string]: { text: string, running: boolean } }?,
	action: { id: string, label: string }?,
}

local PAUSE = { id = "pause", label = "Pause" } -- the goal still runs, so there is nothing to resume

local function sentence(text: string): string
	return string.upper(string.sub(text, 1, 1)) .. string.sub(text, 2)
end

function StatusReport.build(input: Input): Raw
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
			nextUp = "Press Start when the settings look right.",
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
	if not id or not working then
		return { state = "waiting", headline = input.text, why = input.note }
	end
	local nextUp = nil
	if input.state == "finishing" then
		nextUp = "This is finished first."
	else
		local place = table.find(input.plan, id)
		local after = if place then input.plan[place + 1] else nil
		nextUp = if after then "Next in line: " .. (input.names[after] or after) .. "." else nil
	end
	local name = input.names[id] or id
	return {
		state = "working",
		headline = input.text,
		why = if input.note ~= "" then `{name}. {input.note}` else name,
		nextUp = nextUp,
		activities = { [id] = { text = input.text, running = true } },
	}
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
	local action = raw.action
	local mark = table.concat({
		raw.state,
		raw.headline or "",
		raw.why or "",
		raw.nextUp or "",
		if action then action.id else "",
	}, "\0")
	local now = self._clock()
	if mark == self._mark and now - self._sentAt < StatusReport.BEAT then
		return
	end
	self._mark, self._sentAt = mark, now
	for _, listener in table.clone(self._listeners) do
		local ok, err = pcall(listener, raw)
		if not ok and self._onError then
			self._onError(err)
		end
	end
end

return StatusReport
