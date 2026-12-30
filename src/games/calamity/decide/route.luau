--!strict
-- Pure travel geometry: which leg comes next, where it leads and what it may not cross.
-- Points are plain { X, Y, Z } tables, so a Vector3 can be read here but none is created.

export type Point = { X: number, Y: number, Z: number }

-- A thin wall. right, up and look are unit vectors; half is half the size along each.
export type Veil = { center: Point, right: Point, up: Point, look: Point, half: Point }

export type Bounds = { center: Point, radius: number }

export type Door = { id: string, at: Point, label: string?, wait: number? }

export type ChoiceKind = "door" | "veil" | "teleport" | "walk" | "fly"

export type Choice = {
	kind: ChoiceKind,
	to: Point,
	lift: number,
	door: Door?,
	note: string?, -- why a teleport the user asked for is not used
}

export type Query = {
	from: Point,
	stand: Point, -- where the character should end up
	mode: "auto" | "fly" | "walk",
	lift: number,
	ceiling: boolean, -- something solid above the leg
	door: Door?,
	veils: { Veil }?,
	bounds: Bounds?,
	wantTeleport: boolean, -- the user's setting
	busy: string?, -- "a job", "a raid" or "a fight"
	canTeleport: boolean, -- the adapter's own conditions
}

local CRUISE_FROM = 28 -- studs of flat distance; shorter legs stay level (travel.luau, stepTowardPoint)
local CLIMB_LEAD = 10 -- studs forward while climbing (same source)
local CLIMB_SLACK = 4 -- studs under the cruise height that still count as climbed (same source)
local VEIL_MARGIN = 4 -- studs around a veil (farm/targets.luau, isBlockedByMissionVeil)
local LEAD_SECONDS = 0.2 -- how far ahead of a moving target we aim
local LEAD_MAX = 6 -- studs
local EASE_IN = 0.25 -- seconds
local EASE_OUT = 8 -- studs
local EASE_FLOOR = 25 -- studs/s; the slowest speed today's stepper accepts
local PROMPT_REACH_MAX = 4.2 -- studs (farm/missions.luau)
local PROMPT_REACH_MIN = 3.2

local Route = {}

local function point(x: number, y: number, z: number): Point
	return { X = x, Y = y, Z = z }
end
Route.point = point

local function sub(a: Point, b: Point): Point
	return point(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
end

local function dot(a: Point, b: Point): number
	return a.X * b.X + a.Y * b.Y + a.Z * b.Z
end

function Route.raise(at: Point, height: number): Point
	return point(at.X, at.Y + height, at.Z)
end

function Route.distance(a: Point, b: Point): number
	local d = sub(a, b)
	return math.sqrt(dot(d, d))
end

function Route.flatDistance(a: Point, b: Point): number
	local x, z = a.X - b.X, a.Z - b.Z
	return math.sqrt(x * x + z * z)
end

-- Aims a little ahead of a target that moves.
function Route.lead(position: Point, velocity: Point?): Point
	if not velocity then
		return position
	end
	local length = math.sqrt(dot(velocity, velocity)) * LEAD_SECONDS
	if length < 0.01 then
		return position
	end
	local scale = LEAD_SECONDS * math.min(1, LEAD_MAX / length)
	return point(position.X + velocity.X * scale, position.Y + velocity.Y * scale, position.Z + velocity.Z * scale)
end

-- Adds an offset given in the target's own space: X right, Y up, Z behind.
function Route.offset(position: Point, look: Point?, offset: Point?): Point
	if not offset then
		return position
	end
	local fx, fz = 0, -1
	if look then
		local length = math.sqrt(look.X * look.X + look.Z * look.Z)
		if length > 0.01 then
			fx, fz = look.X / length, look.Z / length
		end
	end
	return point(
		position.X - fz * offset.X - fx * offset.Z,
		position.Y + offset.Y,
		position.Z + fx * offset.X - fz * offset.Z
	)
end

function Route.clampTo(bounds: Bounds?, at: Point): Point
	if not bounds then
		return at
	end
	local flat = Route.flatDistance(bounds.center, at)
	if flat <= bounds.radius then
		return at
	end
	local scale = bounds.radius / flat
	return point(
		bounds.center.X + (at.X - bounds.center.X) * scale,
		at.Y,
		bounds.center.Z + (at.Z - bounds.center.Z) * scale
	)
end

function Route.promptReach(maxDistance: number): number
	return math.max(math.min(maxDistance - 2, PROMPT_REACH_MAX), PROMPT_REACH_MIN)
end

-- The corners of the path nextWaypoint flies, start and end included.
function Route.corners(from: Point, stand: Point, lift: number): { Point }
	if lift <= 0 or Route.flatDistance(from, stand) <= CRUISE_FROM then
		return { from, stand }
	end
	local cruise = math.max(from.Y, stand.Y + lift)
	return { from, point(from.X, cruise, from.Z), point(stand.X, cruise, stand.Z), stand }
end

-- Where to head this frame: level when near or without lift, else climb, cruise, descend.
function Route.nextWaypoint(from: Point, stand: Point, lift: number): Point
	local flat = Route.flatDistance(from, stand)
	if lift <= 0 or flat <= CRUISE_FROM then
		return stand
	end
	if from.Y < stand.Y + lift - CLIMB_SLACK then
		local ahead = math.min(flat, CLIMB_LEAD) / flat
		return point(from.X + (stand.X - from.X) * ahead, stand.Y + lift, from.Z + (stand.Z - from.Z) * ahead)
	end
	return point(stand.X, math.max(from.Y, stand.Y + lift), stand.Z)
end

function Route.step(from: Point, to: Point, maxStep: number): Point
	local length = Route.distance(from, to)
	if length <= maxStep then
		return point(to.X, to.Y, to.Z)
	end
	local scale = maxStep / length
	return point(from.X + (to.X - from.X) * scale, from.Y + (to.Y - from.Y) * scale, from.Z + (to.Z - from.Z) * scale)
end

-- Slower than the request at both ends of a trip, never faster.
function Route.ease(speed: number, sinceStart: number, remaining: number): number
	local factor = math.min(1, sinceStart / EASE_IN, remaining / EASE_OUT)
	return math.min(speed, math.max(EASE_FLOOR, speed * factor))
end

local function crosses(from: Point, to: Point, veil: Veil): boolean
	local a, b = sub(from, veil.center), sub(to, veil.center)
	local z1, z2 = dot(a, veil.look), dot(b, veil.look)
	if z1 * z2 >= 0 then
		return false
	end
	local t = z1 / (z1 - z2)
	local x1, y1 = dot(a, veil.right), dot(a, veil.up)
	local x = x1 + (dot(b, veil.right) - x1) * t
	local y = y1 + (dot(b, veil.up) - y1) * t
	return math.abs(x) <= veil.half.X + VEIL_MARGIN and math.abs(y) <= veil.half.Y + VEIL_MARGIN
end

function Route.crossesVeil(from: Point, to: Point, veils: { Veil }?): boolean
	for _, veil in veils or {} do
		if crosses(from, to, veil) then
			return true
		end
	end
	return false
end

local function pathCrosses(query: Query, lift: number): boolean
	if Route.crossesVeil(query.from, query.stand, query.veils) then
		return true
	end
	local corners = Route.corners(query.from, query.stand, lift)
	for index = 2, #corners do
		if Route.crossesVeil(corners[index - 1], corners[index], query.veils) then
			return true
		end
	end
	return false
end

-- First match wins: door, veil, teleport, walk, fly.
function Route.choose(query: Query): Choice
	local lift = if query.bounds or query.ceiling then 0 else query.lift
	local door = query.door
	if door then
		return { kind = "door", to = door.at, lift = 0, door = door, note = nil }
	end
	if pathCrosses(query, lift) then
		return { kind = "veil", to = query.from, lift = 0, door = nil, note = nil }
	end
	local note: string? = nil
	if query.wantTeleport and query.mode == "auto" then
		if query.busy then
			note = "no teleport during " .. query.busy
		elseif query.canTeleport and not query.bounds then
			return { kind = "teleport", to = query.stand, lift = 0, door = nil, note = nil }
		end
	end
	if query.mode == "walk" then
		return { kind = "walk", to = query.stand, lift = 0, door = nil, note = note }
	end
	return { kind = "fly", to = query.stand, lift = lift, door = nil, note = note }
end

return Route
