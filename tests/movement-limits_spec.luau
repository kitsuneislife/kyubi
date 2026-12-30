-- The movement limits are carried over from the original script. A refactor must not change them.
-- Run from the repo root: luau tests/movement-limits_spec.luau
local passed, failed = 0, 0

-- state.luau reads Roblox globals while it loads; anything it asks for answers itself.
local stub: any = setmetatable({}, {
	__index = function(self) return self end,
	__call = function(self) return self end,
})
local known: any = getfenv(1)
local environment = {}
local env = setmetatable({
	getgenv = function()
		return environment
	end,
}, {
	__index = function(_, name)
		local value = known[name]
		return if value == nil then stub else value
	end,
})

local ctx: any = { hub = stub }
local load: any = require("../src/games/calamity/state")
setfenv(load, env)
local ok, err = pcall(load, ctx)

local EXPECTED = {
	movement = {
		baseWalkSpeed = 16, baseSprintSpeed = 30, traversalSprintSpeed = 42, flashStepDashSpeed = 55,
		nueNormalFlySpeed = 74, nueFastFlyCeiling = 96.2, safeFlyMaxSpeed = 95, safeTweenMaxSpeed = 92,
		safeWalkBoostMax = 65, wallSweepMaxStep = 60, fallDamageVelYFloor = -40, safeZoneBounceRange = 300,
		teleportMinDist = 40, teleportGapSec = 0.60, teleportPinMinSec = 0.35, teleportPinMaxSec = 4.00,
		teleportRetrySec = 60,
	},
	automation = { shrineReach = 9.0, voidFloorY = -180, promptCooldownSec = 0.25, maxPacketsPerFrame = 2 },
}

if not ctx.AC_LIMITS then
	failed += 1
	print("FAIL limits not found: " .. tostring(ok) .. " " .. tostring(err))
else
	for group, values in EXPECTED do
		for name, value in values do
			local got = ctx.AC_LIMITS[group][name]
			if got == value then
				passed += 1
			else
				failed += 1
				print(("FAIL %s.%s: expected %s, got %s"):format(group, name, tostring(value), tostring(got)))
			end
		end
	end
end

print(("movement-limits_spec: %d passed, %d failed"):format(passed, failed))
if failed > 0 then
	error("movement-limits_spec failed")
end
