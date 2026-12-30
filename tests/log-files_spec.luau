-- Run with `luau tests/log-files_spec.luau` from the repo root.
local LogFiles = require("../src/core/log-files")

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
local function eq(actual, expected, what)
	if actual ~= expected then
		error(`{what or "value"}: expected {tostring(expected)}, got {tostring(actual)}`, 2)
	end
end

-- A disk in a table. `without` names the functions this executor lacks.
local function setup(without, files, stamp)
	local world = { now = 0, files = files or {}, folders = {}, writes = 0, broken = false }
	local function change(fn)
		return function(...)
			if world.broken then
				error("disk full")
			end
			world.writes += 1
			return fn(...)
		end
	end
	local fs = {
		write = change(function(path, text)
			world.files[path] = text
		end),
		append = change(function(path, text)
			world.files[path] = (world.files[path] or "") .. text
		end),
		list = function(folder)
			local found = {}
			for path in world.files do
				if path:sub(1, #folder + 1) == folder .. "/" then
					table.insert(found, path)
				end
			end
			return found
		end,
		delete = change(function(path)
			assert(world.files[path], "no such file")
			world.files[path] = nil
		end),
		deleteFolder = change(function(path)
			world.folders[path] = nil
		end),
		makeFolder = change(function(path)
			world.folders[path] = true
		end),
		isFolder = function(path)
			return world.folders[path] == true
		end,
		isFile = function(path)
			return world.files[path] ~= nil
		end,
	}
	for _, name in without or {} do
		fs[name] = nil
	end
	world.log = LogFiles.new({
		fs = fs,
		clock = function()
			return world.now
		end,
		stamp = stamp or "2026-12-30_10-00-00",
	})
	function world.say(text, seconds)
		world.now += seconds or 5
		world.log:add({ text })
		world.log:flush()
	end
	function world.bytes()
		local total = 0
		for _, text in world.files do
			total += #text
		end
		return total
	end
	return world
end

local FOLDER = "KyubiLogs/2026-12-30_10-00-00/"

test("nothing touches the disk before the first flush", function()
	local world = setup()
	world.log:add({ "a" })
	world.log:flush()
	eq(world.writes, 0)
end)

test("lines are written in batches", function()
	local world = setup()
	world.log:add({ "a", "b" })
	world.say("c")
	world.log:add({ "d" })
	world.log:flush()
	eq(world.files[FOLDER .. "log-1.txt"], "a\nb\nc\n")
	world.log:flush(true)
	eq(world.files[FOLDER .. "log-1.txt"], "a\nb\nc\nd\n")
end)

for _, case in { { "with append", {} }, { "without append", { "append" } } } do
	test("a long session stays within its size, " .. case[1], function()
		local world = setup(case[2])
		for i = 1, 400 do
			world.say(("x"):rep(10000), 30)
		end
		assert(world.bytes() <= 2 * 256 * 1024, world.bytes())
		local count = 0
		for _ in world.files do
			count += 1
		end
		eq(count, 2, "parts")
	end)
end

test("the newest five sessions stay", function()
	local files = {}
	for day = 1, 9 do
		files[("KyubiLogs/2026-12-0%d_10-00-00/log-1.txt"):format(day)] = "old"
	end
	local world = setup(nil, files)
	world.say("new")
	local sessions = {}
	for path in world.files do
		sessions[path:match("KyubiLogs/([^/]+)")] = true
	end
	local count = 0
	for _ in sessions do
		count += 1
	end
	eq(count, 5)
	assert(sessions["2026-12-06_10-00-00"] and not sessions["2026-12-05_10-00-00"], "the wrong ones went")
end)

test("files and folders the log did not make are never deleted", function()
	local files = {
		["KyubiLogs/mine/log-1.txt"] = "keep",
		["KyubiLogs/2026-01-01_00-00-00/notes.txt"] = "keep",
		["KyubiLogs/2026-01-01_00-00-00/log-1.txt"] = "old",
	}
	local world = setup(nil, files)
	world.log:clear()
	eq(world.files["KyubiLogs/mine/log-1.txt"], "keep")
	eq(world.files["KyubiLogs/2026-01-01_00-00-00/notes.txt"], "keep")
	eq(world.files["KyubiLogs/2026-01-01_00-00-00/log-1.txt"], nil)
end)

for _, missing in { "list", "delete", "deleteFolder" } do
	test("one folder is used again without " .. missing, function()
		local files = { ["KyubiLogs/last/error-1.txt"] = "old" }
		local world = setup({ missing }, files)
		for i = 1, 200 do
			world.say(("x"):rep(10000))
		end
		assert((world.files["KyubiLogs/last/error-1.txt"] or "") == "", "an old snapshot stayed")
		for path in world.files do
			assert(path:find("^KyubiLogs/last/"), path)
		end
		assert(world.bytes() <= 2 * 256 * 1024, world.bytes())
	end)
end

for _, missing in { "write", "makeFolder" } do
	test("without " .. missing .. " nothing is saved and nothing fails", function()
		local world = setup({ missing })
		world.say("a")
		eq(world.log:snapshot("error", "a"), nil)
		eq(world.log:export("a"), nil)
		eq(world.log:clear(), true)
		local text, saving = world.log:status()
		eq(text, "This executor cannot save files")
		eq(saving, false)
		eq(world.writes, 0)
	end)
end

test("a disk that fails is left alone after three tries", function()
	local world = setup()
	world.broken = true
	for i = 1, 3 do
		world.say("a")
	end
	local _, saving = world.log:status()
	eq(saving, false)
	world.broken = false
	world.say("b")
	eq(next(world.files), nil)
end)

test("a short failure loses nothing", function()
	local world = setup()
	world.broken = true
	world.say("a")
	world.broken = false
	world.say("b")
	eq(world.files[FOLDER .. "log-1.txt"], "a\nb\n")
end)

test("snapshots: the first ones, a minute apart, errors and stuck states apart", function()
	local world = setup()
	eq(world.log:snapshot("error", "one"), FOLDER .. "error-1.txt")
	eq(world.log:snapshot("error", "too soon"), nil)
	for i = 1, 5 do
		world.now += 60
		world.log:snapshot("error", "later " .. i)
	end
	eq(world.files[FOLDER .. "error-1.txt"], "one")
	eq(world.files[FOLDER .. "error-3.txt"], "later 2")
	eq(world.files[FOLDER .. "error-4.txt"], nil)
	world.now += 60
	eq(world.log:snapshot("stuck", "s"), FOLDER .. "stuck-1.txt")
end)

test("the fourth export replaces the first", function()
	local world = setup()
	for i = 1, 4 do
		world.log:export("export " .. i)
	end
	eq(world.files[FOLDER .. "export-1.txt"], "export 4")
	eq(world.files[FOLDER .. "export-4.txt"], nil)
end)

test("clear deletes every session and the log goes on", function()
	local world = setup(nil, { ["KyubiLogs/2026-12-01_10-00-00/log-1.txt"] = "old" })
	world.say("a")
	eq(world.log:clear(), true)
	eq(next(world.files), nil)
	world.say("b")
	eq(world.files[FOLDER .. "log-1.txt"], "b\n")
end)

print(string.format("log-files_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("log-files_spec failed", 0)
end
