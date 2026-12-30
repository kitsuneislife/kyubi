-- Run with `luau tests/log-report_spec.luau` from the repo root.
local LogLines = require("../src/games/calamity/log-lines")
local LogReport = require("../src/core/log-report")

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

local function input(change)
	local base = {
		facts = { { label = "Kyubi", value = "1.000" } },
		settings = { { label = "TravelTo", value = "Secret" } },
		problems = { { feature = "old", message = "first", count = 1 }, { feature = "new", message = "Secret\nfailed", count = 3 } },
		jobs = { { name = "slow", average = 0.001, worst = 0.02, errors = 1 }, { name = "slower", average = 0.001, worst = 0.03, errors = 0 } },
		lines = { "line 1", "line 2 Secret" },
		clean = function(text)
			return (text:gsub("Secret", "[player]"))
		end,
		limit = 10000,
	}
	for key, value in change or {} do
		base[key] = value
	end
	return base
end

test("the report has every part, cleaned", function()
	eq(
		LogReport.build(input()),
		[[
Kyubi debug log. Names, ids and tokens were removed.

Kyubi: 1.000

== Settings you changed
TravelTo = [player]

== Errors, newest first
new: [player] failed (x3)
old: first (x1)

== Slowest work
slower: 1.00 ms average, 30.00 ms worst, 0 errors
slow: 1.00 ms average, 20.00 ms worst, 1 errors

== Timeline, UTC
line 1
line 2 [player]
]]
	)
end)

test("a full report stays under its limit and keeps the newest lines", function()
	local lines = {}
	for i = 1, 1000 do
		lines[i] = ("line %04d "):format(i) .. ("x"):rep(100)
	end
	local text = LogReport.build(input({ lines = lines, limit = 20000 }))
	assert(#text <= 20000, #text)
	assert(text:find("line 1000", 1, true) and not text:find("line 0001", 1, true), "the wrong end went")
	assert(text:find("older lines left out", 1, true), "the loss is not told")
end)

test("an empty log still makes a report", function()
	local text = LogReport.build(input({ settings = {}, problems = {}, jobs = {}, lines = {} }))
	assert(text:find("== Timeline, UTC\nnone", 1, true), text)
end)

test("arbiter owners fall in the right category", function()
	for owner, category in { ["Auto raid"] = "raid", ["Auto job"] = "job", ["Auto grade up"] = "grade", Defense = "combat", Farm = "goal", Manual = "move" } do
		eq(LogLines.category(owner), category, owner)
	end
end)

test("a retry asks for a snapshot, an unknown kind is ignored", function()
	local lines, flags = {}, {}
	local hear = LogLines.arbiter({
		log = function(_, level, category, text, ...)
			table.insert(lines, level .. " " .. category .. " " .. text:format(...))
		end,
		flag = function(_, kind, why)
			table.insert(flags, kind .. " " .. why)
		end,
	})
	hear("Auto job", "retry", "Travel", "no progress")
	hear("Auto job", "take", "Going there", nil)
	hear("Auto job", "other", nil, nil)
	eq(table.concat(lines, "\n"), "warn job Auto job tries again after Travel: no progress\ndebug job Auto job takes over: Going there")
	eq(table.concat(flags, "\n"), "stuck Auto job: no progress")
end)

print(string.format("log-report_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("log-report_spec failed", 0)
end
