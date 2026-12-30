-- Loader spec: run with `luau tests/loader_spec.luau` from the repo root.
local Loader = require("../src/loader")

local BUILD = "b1"
local MANIFEST = '{"build":"b1"}'
local function bundle(id, body)
	return "-- kyubi-build: " .. id .. "\n" .. body
end

-- A fake executor. files maps a path (without base or dev prefix) to a body or a list of
-- bodies served in turn; a body of false makes HttpGet throw.
local function makeHost(opts)
	opts = opts or {}
	local h = { notes = {}, gets = {}, warned = {}, queued = nil, genv = opts.genv or {}, now = 0 }
	local sleeping = {}
	local served = {}
	local files = opts.files
		or {
			["dist/manifest.json"] = MANIFEST,
			["dist/core.luau"] = bundle(BUILD, "return { name = 'ctx' }"),
			["dist/games/calamity.luau"] = bundle(
				BUILD,
				"return function(ctx) mark(ctx.name) end"
			),
		}
	local function serve(path)
		table.insert(h.gets, path)
		local delay = opts.delays and opts.delays[path] -- seconds until this file answers
		if delay then
			table.insert(sleeping, { thread = coroutine.running(), at = h.now + delay })
			coroutine.yield()
		end
		local v = files[path]
		if type(v) == "table" then
			served[path] = (served[path] or 0) + 1
			v = v[math.min(served[path], #v)]
		end
		if v == false then
			error("HTTP 503")
		end
		return v or ""
	end
	local base = opts.base or "https://raw.githubusercontent.com/kitsuneislife/kyubi/refs/heads/main/"
	h.game = {
		GameId = opts.gameId or 10771959469,
		PlaceId = opts.placeId or 1,
		JobId = opts.jobId or "job-1",
		HttpGet = function(_, url)
			assert(string.sub(url, 1, #base) == base, "unexpected url " .. url)
			return serve(string.sub(url, #base + 1))
		end,
		GetService = function(_, name)
			if name == "StarterGui" then
				return {
					SetCore = function(_, kind, data)
						assert(kind == "SendNotification")
						table.insert(h.notes, data.Text)
					end,
				}
			elseif name == "HttpService" then
				return {
					JSONDecode = function(_, s)
						assert(s == MANIFEST, "unexpected manifest " .. s)
						return opts.manifest
							or {
								build = BUILD,
								games = { calamity = { gameIds = { 10771959469 }, placeIds = {} } },
							}
					end,
				}
			end
			error("no service " .. name)
		end,
	}
	h.getgenv = function()
		return h.genv
	end
	h.spawn = function(fn)
		assert(coroutine.resume(coroutine.create(fn)))
	end
	h.clock = function()
		return h.now
	end
	h.wait = function(seconds)
		h.now += seconds or 0
		for i = #sleeping, 1, -1 do
			if sleeping[i].at <= h.now then
				assert(coroutine.resume(table.remove(sleeping, i).thread))
			end
		end
	end
	h.warn = function(text)
		table.insert(h.warned, text)
	end
	h.readfile = function(path)
		assert(string.sub(path, 1, 6) == "kyubi/", "unexpected dev path " .. path)
		return serve(string.sub(path, 7))
	end
	-- Bundles report back through mark(), since the CLI's _G is read-only.
	h.loadstring = function(src, name)
		local fn, err = loadstring(src, name)
		if fn then
			setfenv(fn, setmetatable({
				mark = function(v)
					h.started = v
				end,
			}, { __index = getfenv(0) }))
		end
		return fn, err
	end
	h.queueOnTeleport = function(src)
		h.queued = src
	end
	return h
end

local passed, failed = 0, 0
local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end
local function has(list, needle)
	for _, s in list do
		if string.find(s, needle, 1, true) then
			return true
		end
	end
	return false
end

test("success loads core then the game and queues a reload", function()
	local h = makeHost()
	local ok, key = Loader.run(h)
	assert(ok and key == "calamity", tostring(key))
	assert(h.started == "ctx", "start(ctx) not called with core's return")
	assert(h.gets[2] == "dist/core.luau" and h.gets[3] == "dist/games/calamity.luau")
	assert(#h.notes == 0)
	assert(h.genv.KyubiLoaded)
	assert(h.queued and string.find(h.queued, "calamity", 1, true), "no teleport reload")
end)

test("HTTP failure then success retries once", function()
	local h = makeHost({
		files = {
			["dist/manifest.json"] = { false, MANIFEST },
			["dist/core.luau"] = { "", bundle(BUILD, "return {}") },
			["dist/games/calamity.luau"] = bundle(BUILD, "return function() mark(true) end"),
		},
	})
	assert(Loader.run(h))
	assert(h.started == true)
	assert(#h.gets == 5, "expected 5 requests, got " .. #h.gets)
end)

test("permanent failure notifies and clears the flag", function()
	local h = makeHost({ files = { ["dist/manifest.json"] = false } })
	local ok, reason = Loader.run(h)
	assert(not ok and string.find(reason, "could not download dist/manifest.json", 1, true), reason)
	assert(#h.gets == 2, "expected 2 attempts")
	assert(has(h.notes, "could not download"))
	assert(h.genv.KyubiLoaded == nil)
	assert(h.queued == nil)
end)

test("unsupported game notifies and loads nothing", function()
	local h = makeHost({ gameId = 1, placeId = 2 })
	local ok = Loader.run(h)
	assert(not ok)
	assert(#h.gets == 1, "fetched more than the manifest")
	assert(has(h.notes, "not supported"))
	assert(h.genv.KyubiLoaded == nil)
end)

test("PlaceId matches when GameId does not", function()
	local h = makeHost({
		gameId = 5,
		placeId = 77,
		manifest = { build = BUILD, games = { calamity = { gameIds = {}, placeIds = { 77 } } } },
	})
	assert(Loader.run(h))
end)

test("build id mismatch asks the player to run again", function()
	local h = makeHost({
		files = {
			["dist/manifest.json"] = MANIFEST,
			["dist/core.luau"] = bundle("b0", "return {}"),
			["dist/games/calamity.luau"] = bundle(BUILD, "return function() end"),
		},
	})
	local ok = Loader.run(h)
	assert(not ok)
	assert(has(h.notes, "Run the script again"))
	assert(h.genv.KyubiLoaded == nil)
end)

test("compile error names the chunk", function()
	local h = makeHost({
		files = {
			["dist/manifest.json"] = MANIFEST,
			["dist/core.luau"] = bundle(BUILD, "return {}"),
			["dist/games/calamity.luau"] = bundle(BUILD, "return function( end"),
		},
	})
	local ok, reason = Loader.run(h)
	assert(not ok)
	assert(has(h.notes, "compile error in dist/games/calamity.luau"), reason)
	assert(h.started == nil)
end)

test("runtime error in core is reported", function()
	local h = makeHost({
		files = {
			["dist/manifest.json"] = MANIFEST,
			["dist/core.luau"] = bundle(BUILD, "error('boom')"),
			["dist/games/calamity.luau"] = bundle(BUILD, "return function() end"),
		},
	})
	local ok = Loader.run(h)
	assert(not ok and has(h.notes, "runtime error in dist/core.luau") and has(h.notes, "boom"))
	assert(#h.warned == 1 and string.find(h.warned[1], "dist/core.luau:", 1, true), "no traceback in the console")
end)

test("double execution is refused while loaded", function()
	local h = makeHost()
	assert(Loader.run(h))
	local before = #h.gets
	local ok, reason = Loader.run(h)
	assert(not ok and reason == "already running")
	assert(#h.gets == before, "second run fetched files")
	assert(has(h.notes, "already running"))
end)

test("the flag of another server does not block this one", function()
	local h = makeHost()
	assert(Loader.run(h))
	h.game.JobId = "job-2"
	assert(Loader.run(h))
end)

test("the bundles download at the same time", function()
	local h = makeHost({ delays = { ["dist/core.luau"] = 6, ["dist/games/calamity.luau"] = 6 } })
	assert(Loader.run(h))
	assert(h.now < 7, "took " .. h.now .. " s")
end)

test("a download without an answer is given up, and a late answer changes nothing", function()
	local h = makeHost({ delays = { ["dist/core.luau"] = 40 } })
	local ok, reason = Loader.run(h)
	assert(not ok and string.find(reason, "no answer in 15 s", 1, true), reason)
	assert(h.now < 35, "took " .. h.now .. " s")
	assert(h.genv.KyubiLoaded == nil)
	h.wait(60)
	assert(h.started == nil and #h.notes == 1)
end)

for name, page in
	{
		["a 404 page"] = "404: Not Found",
		["an HTML page"] = "\n<!DOCTYPE html><html><body>Sorry</body></html>",
		["another HTML page"] = "<HTML><body>Sorry</body></HTML>",
	}
do
	test(name .. " is a failed download, not an update", function()
		local h = makeHost({
			files = {
				["dist/manifest.json"] = MANIFEST,
				["dist/core.luau"] = page,
				["dist/games/calamity.luau"] = bundle(BUILD, "return function() end"),
			},
		})
		local ok, reason = Loader.run(h)
		assert(not ok and string.find(reason, "could not download dist/core.luau", 1, true), reason)
		assert(not has(h.notes, "updated while loading"))
	end)
end

test("a file without a build id is named as such", function()
	local h = makeHost({
		files = {
			["dist/manifest.json"] = MANIFEST,
			["dist/core.luau"] = "return {}",
			["dist/games/calamity.luau"] = bundle(BUILD, "return function() end"),
		},
	})
	local ok, reason = Loader.run(h)
	assert(not ok and string.find(reason, "dist/core.luau is not a Kyubi file", 1, true), reason)
end)

-- Runs the code queued for the next server. answers: bodies in turn, false throws.
local function nextServer(code, answers, genv)
	local out = { gets = 0, notes = {}, waited = 0, ran = 0 }
	local env = {
		getgenv = function()
			return genv
		end,
		game = {
			JobId = "job-2",
			HttpGet = function()
				out.gets += 1
				local body = answers[out.gets]
				if not body then
					error("HTTP 503")
				end
				return body
			end,
			GetService = function()
				return {
					SetCore = function(_, _, data)
						table.insert(out.notes, data.Text)
					end,
				}
			end,
		},
		task = {
			wait = function(seconds)
				out.waited += seconds
			end,
		},
	}
	env.loadstring = function(source)
		local fn, err = loadstring(source)
		if fn then
			setfenv(fn, {
				mark = function()
					out.ran += 1
				end,
			})
		end
		return fn, err
	end
	setmetatable(env, { __index = getfenv(0) })
	local fn = assert(loadstring(code))
	setfenv(fn, env)
	fn()
	return out
end
local function queuedCode()
	local h = makeHost()
	assert(Loader.run(h))
	return h.queued
end

test("the queued download is retried, and a page is not run", function()
	local out = nextServer(queuedCode(), { false, "404: Not Found", "mark()" }, {})
	assert(out.gets == 3 and out.ran == 1 and out.waited > 0 and #out.notes == 0)
end)

test("the queued download gives up after three tries and says so", function()
	local out = nextServer(queuedCode(), {}, {})
	assert(out.gets == 3 and out.ran == 0)
	assert(has(out.notes, "Run the script again"))
end)

test("two queued copies start one, and none starts after a close", function()
	local code, genv = queuedCode(), {}
	assert(nextServer(code, { "mark()" }, genv).ran == 1)
	assert(nextServer(code, { "mark()" }, genv).gets == 0)
	assert(nextServer(code, { "mark()" }, { KyubiHubStopped = true }).gets == 0)
end)

test("dev mode reads files and queues a dev reload", function()
	local h = makeHost({ genv = { KyubiDev = true } })
	h.game.HttpGet = function()
		error("HttpGet used in dev mode")
	end
	assert(Loader.run(h))
	assert(string.find(h.queued, "KyubiDev = true", 1, true) and string.find(h.queued, "readfile", 1, true))
end)

test("base URL override is used and kept for teleport", function()
	local base = "https://example.com/fork/"
	local h = makeHost({ base = base, genv = { KyubiBaseUrl = "https://example.com/fork" } })
	assert(Loader.run(h))
	assert(string.find(h.queued, base .. "calamity", 1, true), h.queued)
end)

print(string.format("loader_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("loader_spec failed", 0)
end
