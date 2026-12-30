--!strict
-- How the script's events read in the debug log: level, category and words. The hooks are at the
-- shared points (ctx.logEvent, the arbiter and the state machines), not in each activity.
local LogLines = {}

type Event = { level: string, category: string }
type Recorder = { log: (self: any, level: any, category: string, text: string, ...any) -> (), flag: (self: any, kind: string, why: string) -> () }

local EVENTS: { [string]: Event } = {
	Error = { level = "error", category = "script" },
	Stopped = { level = "error", category = "script" },
	["Farm error"] = { level = "error", category = "goal" },
	Settings = { level = "warn", category = "settings" },
	["Level up"] = { level = "info", category = "goal" },
	["Grade promoted"] = { level = "info", category = "grade" },
	["Job completed"] = { level = "info", category = "job" },
	["Boss exorcised"] = { level = "info", category = "combat" },
	["Slot protected"] = { level = "warn", category = "combat" },
}
local OTHER: Event = { level = "info", category = "script" }

function LogLines.event(title: string): (string, string)
	local event = EVENTS[title] or OTHER
	return event.level, event.category
end

-- The first word found in an owner's name decides.
local OWNERS = {
	{ "raid", "raid" }, { "job", "job" }, { "grade", "grade" }, { "assessment", "grade" }, { "vouch", "grade" },
	{ "defense", "combat" }, { "survival", "combat" }, { "retreat", "combat" }, { "fight", "combat" },
	{ "parry", "combat" }, { "minigame", "combat" }, { "boss", "combat" }, { "farm", "goal" }, { "reroll", "goal" },
}
local known: { [string]: string } = {}

function LogLines.category(owner: string): string
	local found = known[owner]
	if not found then
		found = "move"
		local name = string.lower(owner)
		for _, pair in OWNERS do
			if string.find(name, pair[1], 1, true) then
				found = pair[2]
				break
			end
		end
		known[owner] = found -- owners are a short fixed list
	end
	return found
end

type Kind = { level: string, text: string, stuck: boolean? }
-- %s: owner, then what the arbiter or the machine told (core/arbiter.luau, `tell`)
local KINDS: { [string]: Kind } = {
	take = { level = "debug", text = "%s takes over: %s" },
	release = { level = "debug", text = "%s lets go" },
	wait = { level = "debug", text = "%s waits: %s" },
	lose = { level = "info", text = "%s lost control (%s): %s" },
	yield = { level = "debug", text = "%s gave a part away (%s): %s" },
	start = { level = "info", text = "%s starts" },
	stop = { level = "info", text = "%s stops: %s" },
	state = { level = "info", text = "%s -> %s: %s" },
	aside = { level = "warn", text = "%s set aside in %s: %s" },
	stall = { level = "warn", text = "%s makes no progress in %s (step %s)" },
	retry = { level = "warn", text = "%s tries again after %s: %s", stuck = true },
}

function LogLines.arbiter(recorder: Recorder): (owner: string, kind: string, a: any, b: any) -> ()
	return function(owner, kind, a, b)
		local line = KINDS[kind]
		if not line then
			return
		end
		recorder:log(line.level, LogLines.category(owner), line.text, owner, tostring(a), tostring(b))
		if line.stuck then
			recorder:flag("stuck", ("%s: %s"):format(owner, tostring(b)))
		end
	end
end

return LogLines
