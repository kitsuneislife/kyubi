-- Run with `luau tests/spacing_spec.luau` from the repo root.
local Spacing = require("../src/games/calamity/decide/spacing")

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

local TARGET = { X = 100, Y = 10, Z = 50 }
local function stand(extra)
	local input = { style = "Stay Behind", distance = 5, target = TARGET, look = { X = 0, Y = 0, Z = -1 }, now = 0, floorY = -180 }
	for key, value in extra or {} do
		input[key] = value
	end
	return Spacing.standPoint(input)
end
local function at(point, x, y, z)
	if math.abs(point.X - x) + math.abs(point.Y - y) + math.abs(point.Z - z) > 0.01 then
		error(`expected {x}, {y}, {z}, got {point.X}, {point.Y}, {point.Z}`, 2)
	end
end
local function around(...)
	local crowd = {}
	for _, offset in { ... } do
		table.insert(crowd, { X = TARGET.X + offset[1], Y = 10, Z = TARGET.Z + offset[2] })
	end
	return crowd
end

test("each style", function()
	at(stand(), 100, 10.5, 55)
	at(stand({ style = "Circle Around" }), 105, 10.5, 50)
	at(stand({ style = "Hover Above", distance = 3 }), 100, 15, 50)
	local point, below = stand({ style = "Stay Below" })
	at(point, 100, 5, 50.45)
	eq(below, true)
end)

test("limits: distance, depth and the void", function()
	at(stand({ distance = 99 }), 100, 10.5, 64)
	at(stand({ style = "Stay Below", distance = 14 }), 100, 2, 50.45)
	at(stand({ style = "Stay Below", floorY = 2 }), 100, 8, 50.45)
end)

test("a downed enemy is approached from behind in every style", function()
	at(stand({ style = "Stay Below", downed = true }), 100, 10.5, 53.2)
end)

test("a target looking straight up still gives a point", function()
	local point = stand({ look = { X = 0, Y = 1, Z = 0 } })
	eq(point.X == point.X and point.Z == point.Z, true)
end)

test("a crowd is met from its empty side", function()
	at(stand({ crowd = around({ -5, 0 }, { -6, 1 }) }), 105, 10.5, 50)
	at(stand({ crowd = around({ -5, 0 }) }), 100, 10.5, 55)
	at(stand({ crowd = around({ -30, 0 }, { -31, 0 }) }), 100, 10.5, 55)
	at(stand({ style = "Stay Below", stepOut = true, crowd = around({ -5, 0 }, { -6, 1 }) }), 112, 10.4, 50)
end)

test("a fragile character keeps away between attacks", function()
	at(stand({ between = true }), 100, 10.5, 58)
end)

print(string.format("spacing_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("spacing_spec failed", 0)
end
