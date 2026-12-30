--!strict
-- Where to stand in a fight. Points are any table or Vector3 with X, Y and Z.
local Spacing = {}

export type Point = { X: number, Y: number, Z: number }
export type Input = {
	style: string,
	distance: number,
	target: Point,
	look: Point, -- the way the target faces
	now: number,
	floorY: number, -- void floor of the place
	downed: boolean?,
	crowd: { Point }?, -- other hostiles near the target
	stepOut: boolean?, -- guard refused or fragile: leave the crowd
	between: boolean?, -- fragile and nothing to attack with right now
}

local MIN_DISTANCE, MAX_DISTANCE = 3, 14
local FINISH_BEHIND = 3.2
-- Keeps lookAt away from its vertical singularity while still directly below the target
local BELOW_OFFSET = 0.45
local CIRCLE_SPEED = 1.85
local CROWD_RADIUS, CROWD_SIZE, CROWD_STEP_OUT = 14, 3, 12
local FRAGILE_DISTANCE = 8

local function flat(x: number, z: number): (number, number)
	local length = math.sqrt(x * x + z * z)
	if length < 0.01 then
		return 0, 1
	end
	return x / length, z / length
end

-- The flat direction from the target with the fewest hostiles, one of eight. nil without a crowd.
function Spacing.crowdSide(target: Point, crowd: { Point }?): (number?, number?)
	local near: { Point } = {}
	for _, other in crowd or {} do
		local dx, dz = other.X - target.X, other.Z - target.Z
		if dx * dx + dz * dz <= CROWD_RADIUS * CROWD_RADIUS then
			table.insert(near, other)
		end
	end
	-- The target itself is one of the crowd
	if #near + 1 < CROWD_SIZE then
		return nil, nil
	end
	local bestX, bestZ, bestLoad = 0, 1, math.huge
	for step = 0, 7 do
		local angle = step * math.pi / 4
		local x, z = math.cos(angle), math.sin(angle)
		local load = 0
		for _, other in near do
			local ox, oz = flat(other.X - target.X, other.Z - target.Z)
			load += math.max(0, ox * x + oz * z)
		end
		if load < bestLoad - 1e-6 then
			bestX, bestZ, bestLoad = x, z, load
		end
	end
	return bestX, bestZ
end

-- Returns the point, and whether it is below the ground the target stands on
function Spacing.standPoint(input: Input): (Point, boolean)
	local target = input.target
	local function at(x: number, y: number, z: number): Point
		return { X = target.X + x, Y = target.Y + y, Z = target.Z + z }
	end
	if input.downed then
		return at(-input.look.X * FINISH_BEHIND, 0.5 - input.look.Y * FINISH_BEHIND, -input.look.Z * FINISH_BEHIND), false
	end
	local distance = math.clamp(input.distance, MIN_DISTANCE, MAX_DISTANCE)
	local sideX, sideZ = Spacing.crowdSide(target, input.crowd)
	if sideX and sideZ and input.stepOut then
		return at(sideX * CROWD_STEP_OUT, 0.4, sideZ * CROWD_STEP_OUT), false
	end
	local backX, backZ = flat(-input.look.X, -input.look.Z)
	if input.style == "Stay Below" then
		local below = math.clamp(distance, MIN_DISTANCE, 8)
		local point = at(backX * BELOW_OFFSET, 0, backZ * BELOW_OFFSET)
		point.Y = math.max(target.Y - below, input.floorY + 6)
		return point, true
	elseif input.style == "Hover Above" then
		return at(0, math.clamp(distance, 5, 7.5), 0), false
	end
	if input.between then
		distance = math.max(distance, FRAGILE_DISTANCE)
	end
	if sideX and sideZ then
		backX, backZ = sideX, sideZ
	elseif input.style == "Circle Around" then
		local angle = input.now * CIRCLE_SPEED
		backX, backZ = math.cos(angle), math.sin(angle)
	end
	return at(backX * distance, 0.5, backZ * distance), false
end

return Spacing
