-- Run with `luau tests/readiness_spec.luau` from the repo root.
local Readiness = require("../src/games/calamity/decide/readiness")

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

local function facts(change)
	local base = { health = 100, hunger = 80, hasFood = false, canBuyFood = false, points = 0, inCombat = false }
	for key, value in change or {} do
		base[key] = value
	end
	return base
end
local function rules(change)
	local base = { returnHealth = 70, retreatHealth = 35, buyFood = false, pointsBatch = 5 }
	for key, value in change or {} do
		base[key] = value
	end
	return base
end

test("healthy, fed and spent goes on", function()
	local check = Readiness.step(Readiness.new(), facts(), rules(), 0.1)
	eq(check.action, "go")
	eq(check.note, nil)
end)

test("nothing is done in combat", function()
	local memory = Readiness.new()
	eq(Readiness.step(memory, facts({ health = 20, inCombat = true }), rules(), 1).action, "wait")
	eq(next(memory.spent), nil, "time spent")
end)

test("health comes first, then goes on after 90 s when above the retreat line", function()
	local memory = Readiness.new()
	local hurt = facts({ health = 52, hunger = 10, hasFood = true })
	local check = Readiness.step(memory, hurt, rules(), 1)
	eq(check.action, "rest")
	eq(check.text, "Healing before going on, 52%")
	for _ = 1, 89 do
		eq(Readiness.step(memory, hurt, rules(), 1).action, "rest")
	end
	eq(Readiness.step(memory, hurt, rules(), 1).action, "eat")
end)

test("below the retreat line it rests while health comes back, and 90 s more", function()
	local memory = Readiness.new()
	for second = 1, 300 do
		eq(Readiness.step(memory, facts({ health = 10 + second // 30 }), rules(), 1).action, "rest")
	end
	local check
	for _ = 1, 91 do
		check = Readiness.step(memory, facts({ health = 20 }), rules(), 1)
	end
	eq(check.action, "go")
	eq(check.note, "Still hurt, and nothing heals")
end)

test("carried food is eaten with the food switch off, and gives up after 20 s", function()
	local memory = Readiness.new()
	local hungry = facts({ hunger = 40, hasFood = true })
	for _ = 1, 20 do
		eq(Readiness.step(memory, hungry, rules(), 1).action, "eat")
	end
	local check = Readiness.step(memory, hungry, rules(), 1)
	eq(check.action, "go")
	eq(check.note, "Hungry, and eating did not work")
end)

test("food is bought only with the switch and the yen", function()
	local hungry = facts({ hunger = 40 })
	eq(Readiness.step(Readiness.new(), hungry, rules(), 1).note, "Hungry. Turn on Buy food")
	eq(Readiness.step(Readiness.new(), hungry, rules({ buyFood = true }), 1).note, "Hungry, and food can't be bought now")
	hungry.canBuyFood = true
	eq(Readiness.step(Readiness.new(), hungry, rules({ buyFood = true }), 1).action, "buy")
end)

test("points wait for the batch, and are left alone when stats are off", function()
	local check = Readiness.step(Readiness.new(), facts({ points = 6 }), rules(), 1)
	eq(check.text, "Spending 6 points")
	eq(Readiness.step(Readiness.new(), facts({ points = 4 }), rules(), 1).action, "go")
	eq(Readiness.step(Readiness.new(), facts({ points = 60 }), rules({ pointsBatch = 0 }), 1).action, "go")
end)

test("an unknown hunger is not hunger", function()
	local plain = facts()
	plain.hunger = nil
	eq(Readiness.step(Readiness.new(), plain, rules(), 1).note, nil)
end)

print(string.format("readiness_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("readiness_spec failed", 0)
end
