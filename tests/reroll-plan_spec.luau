-- Run with `luau tests/reroll-plan_spec.luau` from the repo root.
local Plan = require("../src/games/calamity/decide/reroll-plan")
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

local function decide(changes)
	local state = { level = 1, perma = true, lives = 3, reborn = false, yen = 0, mayEnd = false, feathers = 0 }
	for key, value in changes do
		state[key] = value
	end
	return Plan.decide(state)
end
local function runs(action)
	local order, arguments = Plan.runs(action)
	return table.concat(order, " "), arguments
end

test("quests up to 40 and from 50, the Ton Room between", function()
	for level, want in { [1] = "quests", [39] = "quests", [40] = "raid", [49] = "raid", [50] = "quests", [54] = "quests" } do
		eq(decide({ level = level }), want, "level " .. level)
	end
	local _, text = decide({ level = 39 })
	eq(text, "Curse 39, next reroll at 40")
end)

test("Mei Mei from 55 until there are three feathers", function()
	eq(decide({ level = 55, feathers = 2 }), "boss")
	eq(decide({ level = 59, feathers = 3 }), "quests")
end)

test("the last life of a perma death slot takes no risk", function()
	eq(decide({ level = 45, lives = 1 }), "quests")
	eq(decide({ level = 57, lives = 1 }), "quests")
	eq(decide({ level = 45, lives = 0, perma = false }), "raid", "infinite lives")
end)

test("at 60 it saves for Double EXP in the pit", function()
	local action, text = decide({ level = 60, yen = 125000, mayEnd = true })
	eq(action, "pit")
	eq(text, "Saving yen for Double EXP (50%)")
end)

test("a life ends only with consent, at 60, in a perma death slot, once, with the yen", function()
	local ready = { level = 60, yen = 250000, mayEnd = true }
	eq(decide(ready), "end")
	for key, value in { mayEnd = false, level = 59, perma = false, reborn = true, yen = 249999 } do
		local state = table.clone(ready)
		state[key] = value
		assert(decide(state) ~= "end", key .. " did not stop it")
	end
end)

test("not knowing if the character was reborn never ends a life", function()
	for _, mayEnd in { true, false } do
		local state = { level = 60, perma = true, lives = 3, yen = 250000, mayEnd = mayEnd, feathers = 0 }
		local action, text = Plan.decide(state)
		eq(action, "done")
		assert(string.find(text, "Can't tell if you were reborn", 1, true), text)
	end
	eq((Plan.decide({ level = 10, perma = true, lives = 3, yen = 0, mayEnd = true, feathers = 0 })), "quests", "it still levels up")
end)

test("without consent no state ends a life", function()
	for level = 0, 70 do
		for _, perma in { true, false } do
			for _, reborn in { true, false } do
				for lives = 0, 3 do
					for _, yen in { 0, 250000, 1e9 } do
						local action = decide({ level = level, perma = perma, reborn = reborn, lives = lives, yen = yen })
						assert(action ~= "end", "level " .. level)
					end
				end
			end
		end
	end
end)

test("what the queue runs for each", function()
	eq(runs("quests"), "quests")
	eq(runs("boss"), "boss quests")
	eq(runs("done"), "")
	eq(runs("end"), "")
	for action, arena in { raid = "ton", pit = "pit" } do
		local order, arguments = runs(action)
		eq(order, "raid")
		eq(arguments.raid.arena, arena)
		eq(arguments.raid.runs, 0, "no limit")
	end
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("reroll plan spec failed")
end
