-- Two things nobody else writes down, for the debug log: from what health the character died, during
-- what and next to whom, and that it stands still while a goal runs. Reads only.
local HEALTH_SECONDS, HEALTH_STEP = 10, 1 -- how far back a death looks, and the smallest change worth a number
local HEALTH_SAMPLES = 8
local NEAR, NEAR_COUNT = 60, 3 -- studs and enemies named at a death
local STILL_SECONDS, STILL_STUDS = 60, 3

-- doing(): what the status says now
return function(ctx, doing)
	local recorder = ctx.hub.recorder
	local LocalPlayer = ctx.LocalPlayer
	local health, lastDoing, lastPosition, dead = {}, "nothing", nil, false
	local anchor, since, told = nil, 0, false

	local function nearby(character, now)
		local found = {}
		if not lastPosition then return "unknown" end
		for _, model in ipairs(ctx.farm.getEntityCandidates(now)) do
			local ok, root = ctx.farm.isHostilePvETarget(model, character, "none", now)
			local distance = ok and root and (root.Position - lastPosition).Magnitude
			if distance and distance <= NEAR then
				found[#found + 1] = { name = ctx.farm.getPrettyEnemyName(model), distance = distance }
			end
		end
		table.sort(found, function(a, b) return a.distance < b.distance end)
		local parts = {}
		for i = 1, math.min(#found, NEAR_COUNT) do
			parts[i] = ("%s %d studs"):format(found[i].name, found[i].distance)
		end
		if #found > NEAR_COUNT then parts[#parts + 1] = ("%d more"):format(#found - NEAR_COUNT) end
		return #parts > 0 and table.concat(parts, ", ") or "no enemy"
	end

	local function died(character, now)
		local numbers = {}
		for _, sample in ipairs(health) do
			if now - sample.at <= HEALTH_SECONDS or sample == health[#health] then
				numbers[#numbers + 1] = ("%d"):format(sample.value)
			end
		end
		local ok, near = pcall(nearby, character, now)
		recorder:log("warn", "combat", "you died. Health before: %s. Near: %s. Doing: %s",
			table.concat(numbers, ", "), ok and near or "unknown", lastDoing)
	end

	local function standing(position, now)
		if not anchor or not ctx.goals:running() or (position - anchor).Magnitude > STILL_STUDS then
			anchor, since, told = position, now, false
		elseif not told and now - since >= STILL_SECONDS then
			told = true
			local holder = ctx.arbiter:holderOf("move")
			recorder:log("info", "goal", "has not moved for %d s. %s, movement: %s", STILL_SECONDS, doing(),
				holder and ("%s, %s"):format(holder.owner, holder.reason) or "nobody")
		end
	end

	ctx.scheduler:add({ name = "debug watch", rate = 4, run = function()
		local character = LocalPlayer.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not humanoid then return end
		local now = os.clock()
		if humanoid.Health <= 0 then
			if not dead then
				dead = true
				died(character, now)
				table.clear(health)
				anchor = nil
			end
			return
		end
		dead = false
		lastDoing = doing()
		local last = health[#health]
		if not last or math.abs(last.value - humanoid.Health) >= HEALTH_STEP then
			health[#health + 1] = { at = now, value = humanoid.Health }
			if #health > HEALTH_SAMPLES then table.remove(health, 1) end
		end
		local root = character:FindFirstChild("HumanoidRootPart")
		if root then
			lastPosition = root.Position
			standing(root.Position, now)
		end
	end })
end
