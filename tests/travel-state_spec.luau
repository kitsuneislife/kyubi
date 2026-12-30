-- Trip states and their timeouts. Run: luau tests/travel-state_spec.luau
local TravelState = require("../src/games/calamity/decide/travel-state")

local passed, failed = 0, 0
local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end
local function eq(actual: any, expected: any, what: string?)
	if actual ~= expected then
		error((what or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
	end
end

local function snap(change: { [string]: any }?): any
	local s: { [string]: any } = {
		elapsed = 0,
		leased = true,
		held = false,
		hasPosition = true,
		present = true,
		loaded = true,
		atGoal = false,
		atDoor = false,
		doorOpen = false,
		blocked = false,
		moved = false,
		legTimeout = 12,
		waitTimeout = 30,
		doorTimeout = 6,
		settle = 0.6,
	}
	for key, value in change or {} do
		s[key] = value
	end
	return s
end

local function goes(from: string, change: { [string]: any }?, to: string, reason: string?)
	local state, why = TravelState.next(from :: any, snap(change))
	eq(state, to, from .. " state")
	if reason then
		eq(why, reason, from .. " reason")
	end
end

local ALL = {
	"Resolve", "Stream", "Leg", "Door", "Fade", "WaitTarget", "Settle", "Arrived", "Recover", "Held", "Paused",
}

test("a normal trip", function()
	goes("Resolve", nil, "Leg", "moving")
	goes("Leg", nil, "Leg", "moving")
	goes("Leg", { atGoal = true }, "Settle", "settling")
	goes("Settle", { atGoal = true, elapsed = 0.5 }, "Settle")
	goes("Settle", { atGoal = true, elapsed = 0.6 }, "Arrived", "arrived")
	goes("Arrived", { atGoal = true, elapsed = 1e6 }, "Arrived")
	goes("Arrived", nil, "Resolve")
end)

test("every waiting state ends by its timeout", function()
	goes("Resolve", { hasPosition = false, elapsed = 2.9 }, "Resolve")
	goes("Resolve", { hasPosition = false, elapsed = 3 }, "Failed", "no_position")
	goes("Stream", { loaded = false, atGoal = true, elapsed = 7.9 }, "Stream", "loading")
	goes("Stream", { loaded = false, atGoal = true, elapsed = 8 }, "Failed", "not_loaded")
	goes("Leg", { elapsed = 12 }, "Recover")
	goes("Door", { elapsed = 6 }, "Recover")
	goes("Fade", { elapsed = 0.9 }, "Resolve")
	goes("WaitTarget", { atGoal = true, present = false, elapsed = 30 }, "Failed", "target_absent")
	goes("WaitTarget", { blocked = true, elapsed = 30 }, "Failed", "veil")
	goes("Recover", nil, "Resolve")
end)

test("arriving at an area that has not loaded waits for it", function()
	goes("Leg", { atGoal = true, loaded = false }, "Stream", "loading")
	goes("Stream", { atGoal = true }, "Resolve")
end)

test("a target that is not there yet is waited for", function()
	goes("Leg", { atGoal = true, present = false }, "WaitTarget", "target_absent")
	goes("WaitTarget", { atGoal = true }, "Resolve")
end)

test("a door is opened by the caller, then the fade passes", function()
	goes("Leg", { atDoor = true }, "Door", "door")
	goes("Door", nil, "Door", "door")
	goes("Door", { doorOpen = true }, "Fade")
end)

test("a veil without a door waits instead of crossing", function()
	goes("Resolve", { blocked = true }, "WaitTarget", "veil")
	goes("Leg", { blocked = true }, "WaitTarget", "veil")
	goes("WaitTarget", nil, "Resolve")
end)

test("stuck steps recover, the last one fails", function()
	goes("Leg", { stuck = "retarget" }, "Recover")
	goes("Leg", { stuck = "around" }, "Recover")
	goes("Leg", { stuck = "failed" }, "Failed", "stuck")
end)

test("losing the lease pauses any state and resuming looks again", function()
	for _, state in ALL do
		goes(state, { leased = false }, "Paused", "paused")
	end
	goes("Paused", { atGoal = true }, "Resolve")
end)

test("the game holding the character stops any state", function()
	for _, state in ALL do
		goes(state, { held = true, elapsed = 1e6 }, "Held", "held")
	end
	goes("Held", nil, "Resolve")
end)

test("an outside failure ends any state and stays", function()
	for _, state in ALL do
		goes(state, { failure = "sent_back", leased = false }, "Failed", "sent_back")
	end
	goes("Failed", { failure = "sent_back" }, "Failed", "sent_back")
	goes("Failed", { failure = "cancelled" }, "Failed", "cancelled")
end)

test("only moving states hold the character in the air", function()
	for _, state in { "Settle", "Arrived", "WaitTarget", "Held", "Paused", "Failed" } do
		eq(TravelState.isDriving(state :: any), false, state)
	end
	eq(TravelState.isDriving("Leg"), true)
end)

print(string.format("travel-state_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("travel-state_spec failed", 0)
end
