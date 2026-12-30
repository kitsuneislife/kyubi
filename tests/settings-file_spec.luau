-- Settings spec: run with `luau tests/settings-file_spec.luau` from the repo root.
local Store = require("../src/legacy-ui/settings-file")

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
local function eq(got, want)
	if got ~= want then
		error(string.format("expected %s, got %s", tostring(want), tostring(got)), 2)
	end
end

test("a toggle takes booleans only", function()
	local toggle = { Type = "Toggle" }
	eq(Store.check(toggle, true), true)
	eq(Store.check(toggle, false), false)
	eq(Store.check(toggle, "true"), nil)
	eq(Store.check(toggle, 1), nil)
end)

test("a number is clamped and snapped, NaN and text are refused", function()
	local slider = { Type = "Slider", Min = 5, Max = 20, Rounding = 1 }
	eq(Store.check(slider, 7.26), 7.3)
	eq(Store.check(slider, -4), 5)
	eq(Store.check(slider, math.huge), 20)
	eq(Store.check(slider, 0 / 0), nil)
	eq(Store.check(slider, "7"), nil)
end)

test("a choice must still exist", function()
	local drop = { Type = "Dropdown", Values = { "Fly", "Teleport" } }
	eq(Store.check(drop, "Teleport"), "Teleport")
	eq(Store.check(drop, "Walk"), nil)
	eq(Store.check(drop, 1), nil)
end)

test("a set keeps the names that still exist", function()
	local set = { Type = "Dropdown", Multi = true, Values = { "NPCs", "Players" } }
	eq(table.concat(Store.check(set, { "Players", "Gone", "Players", 3 }), ","), "Players")
	eq(#Store.check(set, {}), 0)
	eq(Store.check(set, { "Gone" }), nil)
	eq(Store.check(set, "Players"), nil)
end)

test("an unknown control type takes nothing", function()
	eq(Store.check({ Type = "KeyPicker" }, "F"), nil)
end)

test("a corrupt file gives no settings and says so", function()
	local function decode(text)
		if text == "{}" then
			return {}
		elseif text == "7" then
			return 7
		end
		error("bad json")
	end
	local data, broken = Store.decode('{"MoveFly', decode)
	eq(next(data), nil)
	eq(broken, true)
	data, broken = Store.decode("7", decode)
	eq(next(data), nil)
	eq(broken, true)
	data, broken = Store.decode("{}", decode)
	eq(broken, false)
end)

test("what starts an activity is not stored, the rest is", function()
	for _, id in { "FarmEnabled", "FarmAutoRaid", "FarmRerollReincarnate", "InstaKillEnabled", "MoveFly" } do
		eq(Store.startsActivity(id), true)
	end
	for _, id in { "EspEnabled", "QuestArrowEnabled", "FarmRaidArena", "ParryChance", "MoveTravelMode" } do
		eq(Store.startsActivity(id), false)
	end
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("settings spec failed")
end
