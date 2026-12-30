--[[
	Kyubi loader. Run it from an executor:
		loadstring(game:HttpGet("https://raw.githubusercontent.com/kitsuneislife/kyubi/refs/heads/main/calamity"))()

	Contract
	- Base URL: getgenv().KyubiBaseUrl, default DEFAULT_BASE (must end with "/").
	- Dev mode: getgenv().KyubiDev = true reads every file with readfile("kyubi/" .. path)
	  instead of HttpGet(base .. path).
	- Files, relative to the base:
	    dist/manifest.json   { "build": "<id>", "games": { "<key>": { "gameIds": [..], "placeIds": [..] } } }
	    dist/core.luau       core + ui + shared; the chunk returns ctx
	    dist/games/<key>.luau  the chunk returns function start(ctx)
	  Every bundle starts with the line "-- kyubi-build: <id>". An id that differs from the
	  manifest's means a deploy happened mid-load: the player is told to run the script again.
	- Flow: manifest -> detect game (GameId first, then PlaceId) -> fetch core and the game
	  bundle at the same time -> compile both -> ctx = core() -> start(ctx) -> queue this loader for the next
	  teleport with the same base URL and dev flag.
	- Errors: a fetch that fails, gives a web page or takes over TIME_LIMIT retries once; every
	  failure shows a notification and loads nothing more. A runtime error also puts its
	  traceback in the console.
	- getgenv().KyubiLoaded guards double execution: a table made by this run, { job = JobId }.
	  Only its owner clears it: this file on failure, src/core/unload.luau when the hub closes.
	- The queued code tries its download three times and runs once per server.
	- Outside Roblox (no `game` global) the file returns the Loader table instead of running,
	  so tests can call Loader.run(host) with stubs.
]]

local DEFAULT_BASE = "https://raw.githubusercontent.com/kitsuneislife/kyubi/refs/heads/main/"
local DEV_PREFIX = "kyubi/"
local LOADER_PATH = "calamity"
local MANIFEST_PATH = "dist/manifest.json"
local CORE_PATH = "dist/core.luau"
local BUILD_PATTERN = "^%-%- kyubi%-build: ([%w%._%-]+)"
local TIME_LIMIT = 15 -- seconds for one download (design)
local TRIES = 2

local Loader = {}

-- Everything the loader touches in the executor, so tests can replace it.
function Loader.defaultHost()
	return {
		game = game,
		getgenv = getgenv or function()
			return _G
		end,
		readfile = readfile,
		loadstring = loadstring,
		queueOnTeleport = queue_on_teleport or (syn and syn.queue_on_teleport) or nil,
		wait = task and task.wait,
		spawn = task and task.spawn,
		clock = os.clock,
		warn = warn,
	}
end

local function notify(host, text)
	pcall(function()
		host.game:GetService("StarterGui"):SetCore("SendNotification", {
			Title = "Kyubi",
			Text = text,
			Duration = 10,
		})
	end)
end

-- What a server sends instead of a missing file. Some executors return it as a normal body.
local function isWebPage(body)
	local start = string.lower(string.sub(body, 1, 200))
	return string.find(start, "^%s*404: not found") ~= nil
		or string.find(start, "^%s*<!doctype") ~= nil
		or string.find(start, "^%s*<html") ~= nil
end

local function read(host, env, path)
	local ok, body = pcall(function()
		if env.dev then
			return host.readfile(DEV_PREFIX .. path)
		end
		return host.game:HttpGet(env.base .. path, true)
	end)
	if not ok then
		return nil, tostring(body)
	elseif type(body) ~= "string" or body == "" then
		return nil, "empty response"
	elseif isWebPage(body) then
		return nil, "the server sent a web page instead of the file"
	end
	return body
end

-- Downloads every path at the same time and returns path -> body. One retry for those that
-- failed, then an error the player can read.
local function fetch(host, env, paths)
	local bodies, errors = {}, {}
	for try = 1, TRIES do
		if try > 1 then
			host.wait(1)
		end
		local answers = {}
		local startedAt = host.clock()
		for _, path in paths do
			if not bodies[path] then
				host.spawn(function()
					local body, err = read(host, env, path)
					answers[path] = { body = body, err = err } -- after the limit nobody reads it
				end)
			end
		end
		local missing = false
		for _, path in paths do
			if not bodies[path] then
				while not answers[path] and host.clock() - startedAt < TIME_LIMIT do
					host.wait(0.1)
				end
				local answer = answers[path] or { err = string.format("no answer in %d s", TIME_LIMIT) }
				bodies[path], errors[path] = answer.body, answer.err
				missing = missing or not answer.body
			end
		end
		if not missing then
			return bodies
		end
	end
	for _, path in paths do
		if not bodies[path] then
			error(
				string.format("could not download %s (%s). Check your connection and run the script again.", path, errors[path]),
				0
			)
		end
	end
	return bodies
end

local function contains(list, value)
	if type(list) ~= "table" then
		return false
	end
	for _, v in list do
		if tonumber(v) == value then
			return true
		end
	end
	return false
end

-- GameId (the universe) wins over PlaceId, so every place of a game matches one entry.
function Loader.detect(games, gameId, placeId)
	local keys = {}
	for key in games do
		table.insert(keys, key)
	end
	table.sort(keys)
	for _, field in { { "gameIds", gameId }, { "placeIds", placeId } } do
		for _, key in keys do
			if contains(games[key][field[1]], field[2]) then
				return key
			end
		end
	end
	return nil
end

local function compile(host, build, path, source)
	local id = string.match(source, BUILD_PATTERN)
	if not id then
		error(path .. " is not a Kyubi file. Run the script again later.", 0)
	elseif id ~= build then
		error("Kyubi was updated while loading. Run the script again.", 0)
	end
	local fn, err = host.loadstring(source, "=" .. path)
	if not fn then
		error(string.format("compile error in %s: %s", path, tostring(err)), 0)
	end
	return fn
end

local function run(host, fn, path, ...)
	local ok, result = xpcall(fn, function(err)
		if host.warn then
			host.warn("[Kyubi] " .. path .. ": " .. debug.traceback(tostring(err)))
		end
		return err
	end, ...)
	if not ok then
		error(string.format("runtime error in %s: %s", path, tostring(result)), 0)
	end
	return result
end

-- Runs in the next server. A page or a cut file does not compile, so it counts as a failed try.
-- KyubiPayloadJob is shared with src/core/reload.luau: one start per server.
local QUEUED = [[
local genv = getgenv()
if genv.KyubiHubStopped or genv.KyubiPayloadJob == game.JobId then return end
genv.KyubiPayloadJob = game.JobId
genv.KyubiBaseUrl = %q
for try = 1, 3 do
	local ok, body = pcall(function() return game:HttpGet(%q, true) end)
	local fn = ok and type(body) == "string" and body ~= "" and loadstring(body)
	if fn then return fn() end
	if try < 3 then task.wait(try * 2) end
end
pcall(function()
	game:GetService("StarterGui"):SetCore("SendNotification", {
		Title = "Kyubi",
		Text = "Could not download Kyubi in this server. Run the script again.",
		Duration = 10,
	})
end)
]]

local function queueReload(host, env)
	if not host.queueOnTeleport then
		return
	end
	local source
	if env.dev then
		source = string.format(
			"getgenv().KyubiDev = true\nloadstring(readfile(%q))()",
			DEV_PREFIX .. LOADER_PATH
		)
	else
		source = string.format(QUEUED, env.base, env.base .. LOADER_PATH)
	end
	pcall(host.queueOnTeleport, source)
end

local function load(host, env)
	local text = fetch(host, env, { MANIFEST_PATH })[MANIFEST_PATH]
	local okJson, manifest = pcall(function()
		return host.game:GetService("HttpService"):JSONDecode(text)
	end)
	if not okJson then
		error("the manifest cannot be read (" .. tostring(manifest) .. "). Run the script again later.", 0)
	end
	if type(manifest) ~= "table" or type(manifest.build) ~= "string" or type(manifest.games) ~= "table" then
		error("the manifest is malformed. Run the script again later.", 0)
	end

	local key = Loader.detect(manifest.games, host.game.GameId, host.game.PlaceId)
	if not key then
		return false, "this game is not supported."
	end

	local gamePath = "dist/games/" .. key .. ".luau"
	local files = fetch(host, env, { CORE_PATH, gamePath })
	local coreFn = compile(host, manifest.build, CORE_PATH, files[CORE_PATH])
	local gameFn = compile(host, manifest.build, gamePath, files[gamePath])

	local ctx = run(host, coreFn, CORE_PATH)
	local start = run(host, gameFn, gamePath)
	if type(start) ~= "function" then
		error(gamePath .. " did not return a start function.", 0)
	end
	run(host, start, gamePath, ctx)
	return true, key
end

-- Returns true and the game key on success, or false and the reason.
function Loader.run(host)
	local genv = host.getgenv()
	local running = genv.KyubiLoaded
	-- Some executors keep getgenv() across a teleport; the copy of another server is gone.
	if running and not (type(running) == "table" and running.job ~= host.game.JobId) then
		notify(host, "Kyubi is already running. Close it first to start it again.")
		return false, "already running"
	end
	local mark = { job = host.game.JobId }
	genv.KyubiLoaded = mark

	local base = genv.KyubiBaseUrl
	if type(base) ~= "string" or base == "" then
		base = DEFAULT_BASE
	elseif string.sub(base, -1) ~= "/" then
		base ..= "/"
	end
	local env = { base = base, dev = genv.KyubiDev == true }

	local ok, loaded, detail = pcall(load, host, env)
	if ok and loaded then
		queueReload(host, env)
		return true, detail
	end
	if genv.KyubiLoaded == mark then
		genv.KyubiLoaded = nil
	end
	local reason = ok and detail or tostring(loaded)
	notify(host, "Kyubi: " .. reason)
	return false, reason
end

if game == nil then
	return Loader
end
Loader.run(Loader.defaultHost())
