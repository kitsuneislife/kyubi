-- Run with `luau tests/recorder_spec.luau` from the repo root.
local Recorder = require("../src/core/recorder")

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

local function setup(capacity)
	local world = { now = 0, cleaned = 0 }
	world.log = Recorder.new({
		clock = function()
			return world.now
		end,
		epoch = 1767052800, -- 2025-12-30 00:00:00 UTC
		clean = function(text)
			world.cleaned += 1
			return (text:gsub("Secret", "[player]"))
		end,
		capacity = capacity,
	})
	return world
end

test("a line shows time, level, category and text", function()
	local world = setup()
	world.now = 61
	world.log:log("info", "job", "took %s, %d left", "Courier", 2)
	eq(world.log:lines()[1], "00:01:01 info  job      took Courier, 2 left")
end)

test("each mode keeps its levels", function()
	for mode, expected in { off = 0, errors = 2, normal = 4, everything = 4 } do
		local world = setup()
		world.log:setMode(mode)
		for _, level in { "error", "warn", "info", "debug" } do
			world.log:log(level, "job", level)
		end
		eq(world.log:size(), expected, mode)
	end
end)

test("a dropped line builds no text", function()
	local world = setup()
	world.log:setMode("errors")
	local built = 0
	local value = setmetatable({}, { __tostring = function()
		built += 1
		return "x"
	end })
	world.log:log("debug", "job", "%*", value)
	eq(built, 0, "tostring calls")
	eq(world.cleaned, 0, "clean calls")
end)

test("the file gets info in normal and debug in everything", function()
	local world = setup()
	world.log:log("debug", "job", "a")
	world.log:log("info", "job", "b")
	eq(#world.log:drain(), 1)
	eq(#world.log:drain(), 0, "drained twice")
	world.log:setMode("everything")
	world.log:log("debug", "job", "c")
	eq(#world.log:drain(), 1)
end)

test("a repeat is counted, also between other lines", function()
	local world = setup()
	for i = 1, 5 do
		world.now = i
		world.log:log("info", "job", "same")
		world.log:log("info", "job", "other")
	end
	eq(world.log:size(), 2)
	eq(world.log:lines()[1], "00:00:01 info  job      same (x5, last 00:00:05)")
	eq(world.cleaned, 2, "clean calls")
end)

test("a repeat goes to the file again after half a minute, and is new after a silence", function()
	local world = setup()
	world.log:log("info", "job", "same")
	world.log:drain()
	for i = 1, 29 do
		world.now = i
		world.log:log("info", "job", "same")
	end
	eq(#world.log:drain(), 0)
	world.now = 30
	world.log:log("info", "job", "same")
	eq(world.log:drain()[1], "00:00:00 info  job      same (x31, last 00:00:30)")
	world.now = 61
	world.log:log("info", "job", "same")
	eq(world.log:size(), 2)
end)

test("the memory holds the newest lines in order", function()
	local world = setup(3)
	for i = 1, 5 do
		world.log:log("info", "job", "line %d", i)
	end
	local lines = world.log:lines()
	eq(#lines, 3)
	assert(lines[1]:find("line 3") and lines[3]:find("line 5"), lines[1])
end)

test("filters: category, level, time and the newest few", function()
	local world = setup()
	world.log:log("info", "job", "a")
	world.log:log("error", "raid", "b")
	world.now = 10
	world.log:log("info", "raid", "c")
	eq(#world.log:lines({ category = "raid" }), 2)
	eq(#world.log:lines({ level = "warn" }), 1)
	eq(#world.log:lines({ since = 5 }), 1)
	local last = world.log:lines({ limit = 2 })
	assert(last[1]:find(" b") and last[2]:find(" c"), last[1])
end)

test("a flood is cut and the loss is told", function()
	local world = setup()
	for i = 1, 500 do
		world.log:log("info", "job", "line %d", i)
	end
	eq(world.log:size(), 100)
	world.now = 6
	world.log:log("info", "job", "after")
	assert(world.log:lines({ limit = 2 })[1]:find("400 lines left out"))
end)

test("a line is one short line without half a character", function()
	local world = setup()
	world.log:log("info", "job", "a\nb\27c" .. ("é"):rep(600))
	local line = world.log:lines()[1]
	assert(not line:find("%c"), "control character")
	assert(#line < 450, #line)
	assert(utf8.len(line), "broken UTF-8")
end)

test("text is cleaned before it is kept or flagged", function()
	local world = setup()
	world.log:log("error", "job", "Secret broke")
	assert(world.log:lines()[1]:find("[player] broke", 1, true))
	local kind, why = world.log:takeFlag()
	eq(kind, "error")
	eq(why, "[player] broke")
	eq(world.log:takeFlag(), nil, "flag taken twice")
end)

test("an error outweighs a stuck state, not the other way round", function()
	local world = setup()
	world.log:flag("stuck", "no progress")
	world.log:log("error", "job", "broke")
	world.log:flag("stuck", "again")
	eq((world.log:takeFlag()), "error")
end)

test("a bad format or a cleaner that throws never reaches the caller", function()
	local world = setup()
	world.log:log("info", "job", "%d", "word")
	world.log:log("info", "job", "%d")
	eq(world.log:size(), 2, "lines")
	local broken = Recorder.new({
		clock = function()
			return 0
		end,
		epoch = 0,
		clean = function()
			error("no")
		end,
	})
	broken:log("error", "job", "x")
	eq(broken:size(), 0)
end)

test("clear empties everything", function()
	local world = setup()
	world.log:log("error", "job", "x")
	world.log:clear()
	eq(world.log:size(), 0)
	eq(#world.log:drain(), 0)
	eq(world.log:takeFlag(), nil)
	world.log:log("error", "job", "x")
	eq(world.log:lines()[1], "00:00:00 error job      x")
end)

print(string.format("recorder_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("recorder_spec failed", 0)
end
