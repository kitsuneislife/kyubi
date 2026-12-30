--[[
	Kyubi loader. Run it from an executor:
		loadstring(game:HttpGet("https://raw.githubusercontent.com/kitsuneislife/kyubi/refs/heads/main/dist/loader.luau"))()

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
	- Flow: manifest -> detect game (GameId first, then PlaceId) -> fetch core, then the game
	  bundle -> compile both -> ctx = core() -> start(ctx) -> queue this loader for the next
	  teleport with the same base URL and dev flag.
	- Errors: a failed or empty fetch retries once; every failure shows a notification and
	  loads nothing more. getgenv().KyubiLoaded guards double execution; it is cleared on failure.
	- Outside Roblox (no `game` global) the file returns the Loader table instead of running,
	  so tests can call Loader.run(host) with stubs.
]]

local DEFAULT_BASE = "https://raw.githubusercontent.com/kitsuneislife/kyubi/refs/heads/main/"
local DEV_PREFIX = "kyubi/"
local LOADER_PATH = "dist/loader.luau"
local MANIFEST_PATH = "dist/manifest.json"
local CORE_PATH = "dist/core.luau"
local BUILD_PATTERN = "^%-%- kyubi%-build: ([%w%._%-]+)"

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

local function fetchOnce(host, env, path)
	local ok, body = pcall(function()
		if env.dev then
			return host.readfile(DEV_PREFIX .. path)
		end
		return host.game:HttpGet(env.base .. path, true)
	end)
	if ok and type(body) == "string" and body ~= "" then
		return body
	end
	return nil, ok and "empty response" or tostring(body)
end

-- One retry, then an error the player can read.
local function fetch(host, env, path)
	local body, err = fetchOnce(host, env, path)
	if body then
		return body
	end
	if host.wait then
		host.wait(1)
	end
	body, err = fetchOnce(host, env, path)
	if body then
		return body
	end
	error(string.format("could not download %s (%s). Check your connection and run the script again.", path, err), 0)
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
	if id ~= build then
		error("Kyubi was updated while loading. Run the script again.", 0)
	end
	local fn, err = host.loadstring(source, "=" .. path)
	if not fn then
		error(string.format("compile error in %s: %s", path, tostring(err)), 0)
	end
	return fn
end

local function run(fn, path, ...)
	local ok, result = pcall(fn, ...)
	if not ok then
		error(string.format("runtime error in %s: %s", path, tostring(result)), 0)
	end
	return result
end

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
		source = string.format(
			"getgenv().KyubiBaseUrl = %q\nloadstring(game:HttpGet(%q, true))()",
			env.base,
			env.base .. LOADER_PATH
		)
	end
	pcall(host.queueOnTeleport, source)
end

local function load(host, env)
	local okJson, manifest = pcall(function()
		return host.game:GetService("HttpService"):JSONDecode(fetch(host, env, MANIFEST_PATH))
	end)
	if not okJson then
		error(tostring(manifest), 0)
	end
	if type(manifest) ~= "table" or type(manifest.build) ~= "string" or type(manifest.games) ~= "table" then
		error("the manifest is malformed. Run the script again later.", 0)
	end

	local key = Loader.detect(manifest.games, host.game.GameId, host.game.PlaceId)
	if not key then
		return false, "this game is not supported."
	end

	local gamePath = "dist/games/" .. key .. ".luau"
	local coreFn = compile(host, manifest.build, CORE_PATH, fetch(host, env, CORE_PATH))
	local gameFn = compile(host, manifest.build, gamePath, fetch(host, env, gamePath))

	local ctx = run(coreFn, CORE_PATH)
	local start = run(gameFn, gamePath)
	if type(start) ~= "function" then
		error(gamePath .. " did not return a start function.", 0)
	end
	run(start, gamePath, ctx)
	return true, key
end

-- Returns true and the game key on success, or false and the reason.
function Loader.run(host)
	local genv = host.getgenv()
	if genv.KyubiLoaded then
		notify(host, "Kyubi is already running.")
		return false, "already running"
	end
	genv.KyubiLoaded = true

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
	genv.KyubiLoaded = nil
	local reason = ok and detail or tostring(loaded)
	notify(host, "Kyubi: " .. reason)
	return false, reason
end

if game == nil then
	return Loader
end
Loader.run(Loader.defaultHost())
