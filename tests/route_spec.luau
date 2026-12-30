-- Route choice and flight geometry. Run: luau tests/route_spec.luau
local Route = require("../src/games/calamity/decide/route")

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

local p = Route.point

local function near(actual: number, expected: number, what: string?)
	if math.abs(actual - expected) > 0.01 then
		error((what or "value") .. ": expected " .. expected .. ", got " .. actual, 2)
	end
end

-- A wall across the X axis at x = 50, facing along X, 20 wide and 20 high.
local wall: Route.Veil =
	{ center = p(50, 0, 0), right = p(0, 0, 1), up = p(0, 1, 0), look = p(1, 0, 0), half = p(10, 10, 1) }

local function query(change: { [string]: any }?): any
	local q: { [string]: any } = {
		from = p(0, 0, 0),
		stand = p(100, 0, 0),
		mode = "auto",
		lift = 24,
		ceiling = false,
		wantTeleport = false,
		canTeleport = true,
	}
	for key, value in change or {} do
		q[key] = value
	end
	return q
end

test("flies by default with the caller's lift", function()
	local c = Route.choose(query())
	eq(c.kind, "fly")
	eq(c.lift, 24)
end)

test("a door comes before everything else", function()
	local door = { id = "A", at = p(20, 0, 0) }
	local c = Route.choose(query({ door = door, veils = { wall }, wantTeleport = true }))
	eq(c.kind, "door")
	eq(c.to, door.at)
end)

test("the travel mode does not change which doors are used", function()
	local door = { id = "A", at = p(20, 0, 0) }
	for _, want in { true, false } do
		eq(Route.choose(query({ door = door, wantTeleport = want })).kind, "door")
	end
end)

test("a veil without a door blocks every mode", function()
	for _, mode in { "auto", "fly", "walk" } do
		eq(Route.choose(query({ mode = mode, veils = { wall }, wantTeleport = true, lift = 0 })).kind, "veil", mode)
	end
end)

test("a veil beside the leg does not block it", function()
	eq(Route.crossesVeil(p(0, 0, 40), p(100, 0, 40), { wall }), false)
	eq(Route.crossesVeil(p(0, 0, 0), p(40, 0, 0), { wall }), false)
	eq(Route.crossesVeil(p(0, 0, 13), p(100, 0, 13), { wall }), true, "within the margin")
end)

test("a veil only the cruise crosses still blocks", function()
	local high: Route.Veil =
		{ center = p(50, 30, 0), right = p(0, 0, 1), up = p(0, 1, 0), look = p(1, 0, 0), half = p(10, 5, 1) }
	eq(Route.choose(query({ veils = { high } })).kind, "veil")
	eq(Route.choose(query({ veils = { high }, lift = 0 })).kind, "fly")
end)

test("teleport only when asked for, allowed and free", function()
	eq(Route.choose(query({ wantTeleport = true })).kind, "teleport")
	eq(Route.choose(query({ wantTeleport = true, canTeleport = false })).kind, "fly")
	eq(Route.choose(query({ wantTeleport = true, mode = "fly" })).kind, "fly")
	eq(Route.choose(query({ wantTeleport = true, bounds = { center = p(0, 0, 0), radius = 200 } })).kind, "fly")
end)

test("never teleports in a job, a raid or a fight", function()
	for _, busy in { "a job", "a raid", "a fight" } do
		local c = Route.choose(query({ wantTeleport = true, busy = busy }))
		eq(c.kind, "fly", busy)
		eq(c.note, "no teleport during " .. busy)
	end
end)

test("walks when asked", function()
	eq(Route.choose(query({ mode = "walk" })).kind, "walk")
end)

test("stays level under a ceiling and inside bounds", function()
	eq(Route.choose(query({ ceiling = true })).lift, 0)
	eq(Route.choose(query({ bounds = { center = p(0, 0, 0), radius = 200 } })).lift, 0)
end)

test("climbs, cruises and descends like the old stepper", function()
	local climb = Route.nextWaypoint(p(0, 0, 0), p(100, 0, 0), 24)
	near(climb.X, 10)
	near(climb.Y, 24)
	local cruise = Route.nextWaypoint(p(50, 24, 0), p(100, 0, 0), 24)
	near(cruise.X, 100)
	near(cruise.Y, 24)
	local high = Route.nextWaypoint(p(50, 70, 0), p(100, 0, 0), 24)
	near(high.Y, 70, "keeps a height it already has")
	near(Route.nextWaypoint(p(80, 24, 0), p(100, 0, 0), 24).Y, 0, "descends within 28 studs")
	near(Route.nextWaypoint(p(0, 0, 0), p(100, 0, 0), 0).X, 100, "no lift")
end)

test("a step never overshoots", function()
	near(Route.step(p(0, 0, 0), p(10, 0, 0), 4).X, 4)
	near(Route.step(p(0, 0, 0), p(3, 0, 0), 4).X, 3)
	near(Route.step(p(1, 1, 1), p(1, 1, 1), 0).X, 1)
end)

test("easing is never faster than asked", function()
	near(Route.ease(74, 0, 100), 25)
	near(Route.ease(74, 0.125, 100), 37)
	near(Route.ease(74, 1, 100), 74)
	near(Route.ease(74, 1, 4), 37)
	near(Route.ease(20, 0, 0), 20, "slower than the floor")
end)

test("bounds pull a point to their edge", function()
	local clamped = Route.clampTo({ center = p(0, 5, 0), radius = 95 }, p(190, 7, 0))
	near(clamped.X, 95)
	near(clamped.Y, 7)
end)

test("aims ahead of a moving target, at most 6 studs", function()
	near(Route.lead(p(0, 0, 0), p(10, 0, 0)).X, 2)
	near(Route.lead(p(0, 0, 0), p(100, 0, 0)).X, 6)
	near(Route.lead(p(1, 0, 0), nil).X, 1)
end)

test("offsets follow the target's own directions", function()
	-- Looking along -Z: right is +X, behind is +Z.
	local at = Route.offset(p(0, 0, 0), p(0, 0, -1), p(2, 1, 5))
	near(at.X, 2)
	near(at.Y, 1)
	near(at.Z, 5)
	-- Looking along +X: behind is -X, right is +Z.
	local turned = Route.offset(p(0, 0, 0), p(1, 0, 0), p(2, 0, 5))
	near(turned.X, -5)
	near(turned.Z, 2)
end)

test("prompt reach stays between 3.2 and 4.2", function()
	near(Route.promptReach(12), 4.2)
	near(Route.promptReach(6), 4)
	near(Route.promptReach(3), 3.2)
end)

print(string.format("route_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("route_spec failed", 0)
end
