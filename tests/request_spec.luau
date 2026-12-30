-- Run with `luau tests/request_spec.luau` from the repo root.
local Request = require("../src/games/calamity/decide/request")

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

test("one question at a time", function()
	local r = Request.new()
	eq(Request.begin(r, 0), 1)
	eq(Request.begin(r, 1), nil)
	eq(Request.finish(r, 1, 2), true)
	eq(Request.finish(r, 1, 2), false, "an answer counts once")
	eq(Request.begin(r, 2), 2)
end)

test("a hung question is given up, and its late answer is dropped", function()
	local r = Request.new(8)
	eq(Request.begin(r, 0), 1)
	eq(Request.begin(r, 8), 2)
	eq(Request.finish(r, 1, 9), false)
	eq(Request.finish(r, 2, 9), true)
	eq(Request.begin(r, 10), 3)
	eq(Request.finish(r, 3, 30), false, "too late even with nobody asking again")
end)

test("a cancelled question answers nobody", function()
	local r = Request.new()
	local token = Request.begin(r, 0)
	Request.cancel(r)
	eq(Request.finish(r, token, 1), false)
	eq(Request.begin(r, 1) ~= nil, true)
end)

print(string.format("request_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("request_spec failed", 0)
end
