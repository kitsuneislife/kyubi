--!strict
--[[
	What the game code reports from the arbiter and the queue, filled in so the window never shows a blank. Pure.

	raw = {
		state = "ready" | "working" | "waiting" | "paused" | "attention" | "off",
		headline, why, nextUp,                 -- "Fighting Jogo", why it has the turn, "Phone jobs, in 12 min"
		progress = { label, value, max, text },
		session = { { label, text } },
		activities = { [activity id] = { text, running } },
		steps = { { text, why, action = { id, label } } },  -- worth doing now, most urgent first
		held = { [setting id] = "why it has no effect now" },
		action = { id, label },                -- the large button, when the usual one does not fit
	}
]]
export type Action = { id: string, label: string }
export type Status = {
	state: string,
	word: string,
	headline: string,
	why: string,
	nextUp: string,
	progress: { label: string, ratio: number, text: string }?,
	session: { { label: string, text: string } },
	activities: { [string]: { text: string?, running: boolean? } },
	steps: { { text: string, why: string?, action: Action? } },
	held: { [string]: string },
	action: Action,
}

local PAUSE = { id = "pause", label = "Pause" }
local STATES: { [string]: { word: string, headline: string, action: Action } } = {
	ready = { word = "Ready", headline = "Ready to start", action = { id = "start", label = "Start" } },
	working = { word = "Running", headline = "Running", action = PAUSE },
	waiting = { word = "Waiting", headline = "Nothing to do yet", action = PAUSE },
	paused = { word = "Paused", headline = "Paused", action = { id = "resume", label = "Resume" } },
	attention = { word = "Needs you", headline = "Something needs you", action = PAUSE },
	off = { word = "Off", headline = "Nothing is running", action = { id = "start", label = "Start" } },
}
local MAX_STEPS = 3

local Status = {}
Status.STALE_AFTER = 10 -- seconds without a report before the window says so (TXT-5)

local function progress(p: any): { label: string, ratio: number, text: string }?
	if not (p and p.value and p.max and p.max > 0) then
		return nil
	end
	local ratio = math.clamp(p.value / p.max, 0, 1)
	return { label = p.label or "", ratio = ratio, text = p.text or math.round(ratio * 100) .. "%" }
end

function Status.fill(given: any): Status
	local raw = given or {}
	local state = if STATES[raw.state] then raw.state else "off"
	local usual = STATES[state]
	local steps = raw.steps or {}
	return {
		state = state,
		word = usual.word,
		headline = raw.headline or usual.headline,
		why = raw.why or "",
		nextUp = raw.nextUp or "",
		progress = progress(raw.progress),
		session = raw.session or {},
		activities = raw.activities or {},
		steps = (table.move(steps, 1, math.min(#steps, MAX_STEPS), 1, {}) :: any),
		held = raw.held or {},
		action = raw.action or usual.action,
	}
end

-- Only what claims to be going on can go stale: a pause or a problem holds until the player acts.
function Status.expires(status: Status): boolean
	return status.state == "working" or status.state == "waiting"
end

-- Shown instead of an old line that may no longer be true.
function Status.stale(old: Status): Status
	return Status.fill({
		state = "waiting",
		headline = "No news",
		why = "Nothing was reported for " .. Status.STALE_AFTER .. " s. Last: " .. old.headline .. ".",
		session = old.session,
		steps = old.steps,
		held = old.held,
	})
end

return Status
