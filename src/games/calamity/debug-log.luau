-- What the debug log records of this game besides the shared points, and what the Debug page shows
-- and does: ctx.debugPage.infos (row id to text) and ctx.debugPage.actions (button id to function).
local Ladder = require("../../core/ladder")
local LogReport = require("../../core/log-report")
local watch = require("./debug-watch")

local LIVE_LINES = 12 -- a phone wraps each to two or three
local LIVE_WIDTH = 110 -- bytes per line in the menu; the file has the whole line
local MAX_COPY = 100000 -- bytes; larger texts freeze some clipboards [design]
local MAX_FILE = 250 * 1024
local CLEAN_PER_FRAME = 100 -- lines; each is searched for every known name [measured: 0.07 ms with 500 names]

-- A setting's value in words. A set is sorted, so it can be compared; an order keeps its order.
local function describe(value, kind)
	if type(value) ~= "table" then return tostring(value) end
	local parts = {}
	for key, item in pairs(value) do
		if type(key) == "number" then
			parts[#parts + 1] = tostring(item)
		elseif item then
			parts[#parts + 1] = item == true and tostring(key) or ("%s=%s"):format(tostring(key), tostring(item))
		end
	end
	if kind == "set" or #value == 0 then table.sort(parts) end
	return "{" .. table.concat(parts, ", ") .. "}"
end

return function(ctx)
	local hub, store = ctx.hub, ctx.store
	local recorder, files = hub.recorder, hub.logFiles
	local entries = store and require("./settings").schema.entries

	local function executor()
		local ok, name, version = pcall(function() return identifyexecutor() end) -- some executors lack it
		return ok and ("%s %s"):format(tostring(name), tostring(version or "")) or "unknown"
	end
	local tweaks = hub.Config.Version.Tweaks
	local version = ("%d.%03d"):format(tweaks // 100, tweaks)

	-- ------------------------------------------------------------------ what is recorded

	recorder:setMode(store:get("LogRecord"))
	recorder:log("info", "script", "kyubi %s started, game build %s, executor %s", version, tostring(game.PlaceVersion), executor())

	for _, entry in ipairs(entries) do
		store:onChanged(entry.id, function(value)
			if entry.id == "LogRecord" then recorder:setMode(value) end
			if recorder:wants("info") then recorder:log("info", "settings", "%s = %s", entry.id, describe(value, entry.type)) end
		end)
	end

	local last, doing = nil, "nothing"
	ctx.status:onChange(function(raw)
		local text = raw.state
		if raw.headline then text = text .. ": " .. raw.headline end
		if raw.why and raw.why ~= "" then text = text .. " (" .. raw.why .. ")" end
		doing = text
		local same = text:gsub("%d+", "#") -- a countdown is not a change
		if same ~= last then
			last = same
			recorder:log("info", "goal", "%s", text)
		end
	end)

	watch(ctx, function() return doing end)
	ctx.scheduler:add({ name = "debug log", rate = 1, run = function() hub.saveLog() end })
	ctx.regCleanup(function()
		recorder:log("info", "script", "kyubi closed")
		hub.saveLog(true)
	end)

	-- ------------------------------------------------------------------ export

	local function report(limit, clean)
		local changed, jobs = {}, {}
		for _, entry in ipairs(entries) do
			local value = describe(store:get(entry.id), entry.type)
			if value ~= describe(entry.default, entry.type) then changed[#changed + 1] = { label = entry.id, value = value } end
		end
		for _, job in ipairs(ctx.scheduler:stats()) do
			jobs[#jobs + 1] = { name = job.name, average = job.average, worst = job.worst, errors = job.errors }
		end
		local holder = ctx.arbiter:holderOf(Ladder.RESOURCES[1])
		return LogReport.build({
			facts = {
				{ label = "Kyubi", value = version },
				{ label = "Game", value = ("Calamity, build %s"):format(tostring(game.PlaceVersion)) },
				{ label = "Executor", value = executor() },
				{ label = "Written", value = os.date("!%Y-%m-%d %H:%M:%S UTC") },
				{ label = "Running for", value = ("%d minutes"):format(hub.logClock() // 60) },
				{ label = "Ping", value = ("%d ms"):format(ctx.getPingMs()) },
				{ label = "Recording", value = recorder:mode() },
				{ label = "Files", value = (files:status()) },
				{ label = "Moving now", value = holder and hub.cleanText(("%s: %s"):format(holder.owner, holder.reason)) or "nobody" },
			},
			settings = changed,
			problems = ctx.errorLog:entries(),
			jobs = jobs,
			lines = recorder:lines(),
			clean = clean,
			limit = limit,
		})
	end

	-- Cleans over several frames, and each line once for both texts
	local function spreadCleaner()
		local done, count = {}, 0
		return function(text)
			if not done[text] then
				count += 1
				if count % CLEAN_PER_FRAME == 0 then task.wait() end
				done[text] = hub.cleanText(text)
			end
			return done[text]
		end
	end

	local function save()
		local clean = spreadCleaner()
		local path = files:export(report(MAX_FILE, clean))
		local copied = type(setclipboard) == "function" and pcall(setclipboard, report(MAX_COPY, clean))
		if path then
			ctx.notify("Debug log", ("Saved to %s%s."):format(path, copied and " and copied" or ""), 8)
		elseif copied then
			ctx.notify("Debug log", "Copied. This executor could not save a file.", 8)
		else
			ctx.notify("Debug log", "Your executor can neither save files nor copy.", 8)
		end
	end

	local exporting = false
	local function export()
		if exporting then return end
		exporting = true
		task.spawn(function()
			local ok, err = pcall(save)
			exporting = false
			if not ok then
				ctx.errorLog:report("debug log export", err)
				ctx.notify("Debug log", "The export failed.", 8)
			end
		end)
	end

	-- ------------------------------------------------------------------ the page

	local drawn, text = nil, ""
	local function live()
		local show = store:get("LogShow")
		local key = show .. recorder.version
		if key == drawn then return text end
		drawn = key
		local filter = { limit = LIVE_LINES }
		if show == "problems" then
			filter.level = "warn"
		elseif show ~= "all" then
			filter.category = show
		end
		local lines = recorder:lines(filter)
		for i, line in ipairs(lines) do
			if #line > LIVE_WIDTH then
				lines[i] = line:sub(1, LIVE_WIDTH):gsub("[\192-\247][\128-\191]*$", "") .. "..."
			end
		end
		text = table.concat(lines, "\n")
		return text
	end

	ctx.debugPage = {
		infos = {
			LogLines = live,
			LogState = function()
				local saved = files:status()
				if recorder:mode() == "off" then return "Off. Nothing is recorded." end
				return ("%d lines in memory\n%s"):format(recorder:size(), saved)
			end,
		},
		actions = {
			LogExport = export,
			LogClear = function()
				recorder:clear()
				ctx.notify("Debug log", files:clear() and "The log is empty." or "Some files could not be deleted.")
			end,
		},
	}
end
