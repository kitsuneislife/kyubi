-- Destinations, flight, teleport and walk speed.
-- Over 800 lines: moved verbatim by the split (ARC-5 exception).
return function(ctx)
	local scene = ctx.scene
	local RunService = game:GetService("RunService")
	local Workspace = game:GetService("Workspace")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local UserInputService = game:GetService("UserInputService")
	local CollectionService = game:GetService("CollectionService")
	local LocalPlayer = ctx.LocalPlayer
	local AC_LIMITS = ctx.AC_LIMITS
	local S = ctx.S
	local isAliveEpoch = ctx.isAliveEpoch
	local regConn = ctx.regConn
	local regTask = ctx.regTask
	local Guards = scene.Guards
	local Movement = scene.Movement
	local GameAdapter = ctx.GameAdapter
	local ParryEngine = ctx.ParryEngine
	local getModelPos = scene.getModelPos
	local findStoryPersonModel = scene.findStoryPersonModel
	local StoryHelper = scene.StoryHelper
	local getDecodedQuestBook = scene.getDecodedQuestBook
	local activeQuestPins = scene.activeQuestPins
	local activeTrailNodes = scene.activeTrailNodes
	local resolveQuestTargets = scene.resolveQuestTargets

	-- ========================================================================
	-- 4B. WORLD / SHOPKEEPER / BROKER / STORY CATALOG & SPEED-CAPPED MOVEMENT
	-- Verified PlaceVersion 1295/1297 Limits:
	--   Fly <= 95 studs/s, Tween <= 92 studs/s (Nue Fast ceiling = 96.2 studs/s)
	--   Walk Boost <= 65 studs/s (Controller overwrites WalkSpeed on PreRender)
	--   Zero BodyMovers inserted (FloatFree.luau safe), Velocity.Y >= 0 (FallDamage.luau safe)
	-- ========================================================================
	local KAISEN_GRADES = { "Grade 4", "Grade 3", "Grade 2", "Semi-Grade 1", "Grade 1", "Special Grade" }

	local function formatShortGrade(g)
		if type(g) == "number" then
			g = KAISEN_GRADES[g]
		end
		if type(g) ~= "string" or g == "" then return nil end
		local low = g:lower()
		if low:find("special", 1, true) then return "SPECIAL" end
		if low:find("semi", 1, true) then return "SEMI-G1" end
		local num = g:match("(%d)")
		if num then return "G" .. num end
		return g:upper()
	end

	local function followWorkspacePath(pathList)
		local cur = Workspace
		for _, seg in ipairs(pathList) do
			cur = cur and cur:FindFirstChild(seg)
		end
		if not cur then return nil end
		if cur:IsA("Attachment") then return cur.WorldPosition end
		if cur:IsA("BasePart") then return cur.Position end
		return getModelPos(cur)
	end

	local function isLocalInCombat(ch)
		local beh = GameAdapter.getLocalBehavior()
		if beh then
			local ok, res = pcall(function() return beh:GetBehavior("InCombat") end)
			if ok and res ~= nil then
				if (ch and ch:GetAttribute("Sparring")) or LocalPlayer:GetAttribute("Sparring") then
					return false
				end
				return true
			end
		end
		return false
	end

	local cachedWorldPoints = {}
	local lastWorldPointsAt = 0

	function Movement.collectWorldPoints(myPos, forceRefresh)
		local now = os.clock()
		if not forceRefresh and (now - lastWorldPointsAt) < 1.2 and #cachedWorldPoints > 0 then
			return cachedWorldPoints
		end
		lastWorldPointsAt = now
		table.clear(cachedWorldPoints)

		local refPos = myPos or Vector3.zero
		local dedup = {}
		local function addPoint(order, label, espName, espRole, pos, liveFn, showInEsp)
			if typeof(pos) ~= "Vector3" then return end
			for _, ex in ipairs(dedup) do
				if ex.espRole == espRole and (ex.pos - pos).Magnitude < 26 then
					return
				end
			end
			local entry = {
				order     = order,
				label     = label,
				espName   = espName,
				espRole   = espRole,
				pos       = pos,
				liveFn    = liveFn,
				showInEsp = (showInEsp ~= false),
				dist      = (pos - refPos).Magnitude,
			}
			dedup[#dedup + 1] = entry
			cachedWorldPoints[#cachedWorldPoints + 1] = entry
		end

		-- 1. Black Market Broker (Kagemura)
		do
			local bmPos, bmModel = nil, nil
			for _, inst in ipairs(CollectionService:GetTagged("BM_Vendor")) do
				local p = getModelPos(inst)
				if p then bmPos, bmModel = p, inst; break end
			end
			if not bmPos then
				local kg = findStoryPersonModel("kagemura")
				local p = getModelPos(kg)
				if p then bmPos, bmModel = p, kg end
			end
			if bmPos then
				addPoint(2, "[Broker] Kagemura (Black Market)", "Kagemura", "Black Market Broker", bmPos, function()
					return (bmModel and bmModel.Parent and getModelPos(bmModel)) or bmPos
				end, true)
			end
		end

		-- 2. Weapon & Gear Shops (Live Keepers + ReplicatedStorage.ShopPins1129 + Fight Club Oda)
		for _, inst in ipairs(CollectionService:GetTagged("WeaponShop_Keeper")) do
			if inst:IsDescendantOf(Workspace) then
				local p = getModelPos(inst)
				if p then
					local kName = tostring(inst:GetAttribute("KaisenName") or inst:GetAttribute("Keeper") or inst.Name)
					if kName:match("^%x+%-%x+") or kName == "Model" then kName = "Armorer" end
					addPoint(3, "[Weapons] " .. kName, kName, "Weapon Shop", p, function()
						return (inst.Parent and getModelPos(inst)) or p
					end, true)
				end
			end
		end
		local shopPins1129 = ReplicatedStorage:FindFirstChild("ShopPins1129")
		if shopPins1129 then
			for attrName, v3 in pairs(shopPins1129:GetAttributes()) do
				if typeof(v3) == "Vector3" then
					local kind, townKey = string.match(attrName, "^(%a+)_(.+)$")
					local prettyTown = (townKey == "JujutsuHigh") and "Jujutsu High" or tostring(townKey or attrName)
					if kind == "weapon" then
						local shopMeta = scene.WeaponShopMod and scene.WeaponShopMod.Shops and scene.WeaponShopMod.Shops[townKey]
						local keeper = shopMeta and shopMeta.Keeper and shopMeta.Keeper.Name or nil
						local lbl = keeper and ("[Weapons] %s (%s)"):format(prettyTown, keeper) or ("[Weapons] " .. prettyTown)
						local eName = keeper and ("%s (%s)"):format(keeper, prettyTown) or (prettyTown .. " Weapons")
						addPoint(3, lbl, eName, "Weapon Shop", v3, nil, true)
					elseif kind == "tailor" then
						addPoint(4, "[Tailor] " .. prettyTown, "Tailor (" .. prettyTown .. ")", "Tailor Shop", v3, nil, true)
					end
				end
			end
		end
		do
			local odaPos = followWorkspacePath({ "Map", "Setup", "CarPark", "Crowd", "Oda", "Head" })
				or Vector3.new(786.8, 3.8, 1174.7)
			addPoint(3, "[Fight Club] Oda", "Oda", "Fight Club Broker", odaPos, nil, true)
		end

		-- 3. Tailor (Tsumugi) & Bathhouses (ShopPins.luau verified coordinates)
		for _, inst in ipairs(CollectionService:GetTagged("Tailor_Keeper")) do
			if inst:IsDescendantOf(Workspace) then
				local p = getModelPos(inst)
				if p then
					addPoint(4, "[Tailor] Tsumugi", "Tsumugi", "Tailor Shop", p, function()
						return (inst.Parent and getModelPos(inst)) or p
					end, true)
				end
			end
		end
		do
			local tPos = followWorkspacePath({ "Map", "Setup", "Tailor", "Markers", "EntranceSouth" })
				or Vector3.new(242.9, 0.25, 1204.7)
			addPoint(4, "[Tailor] Tsumugi (Main)", "Tsumugi", "Tailor Shop", tPos, nil, true)
			addPoint(4, "[Bathhouse] Kagenuma", "Bathhouse (Kagenuma)", "Rest & Heal Bones", Vector3.new(84.2, 0.8, 798.4), nil, true)
			addPoint(4, "[Bathhouse] Shimonuma", "Bathhouse (Shimonuma)", "Rest & Heal Bones", Vector3.new(796, 23.6, -1663.8), nil, true)
		end

		-- 4. Food Shops (Live FoodShop_Keeper + ReplicatedStorage.FoodShopPins)
		for _, inst in ipairs(CollectionService:GetTagged("FoodShop_Keeper")) do
			if inst:IsDescendantOf(Workspace) then
				local p = getModelPos(inst)
				if p then
					local kName = tostring(inst:GetAttribute("KaisenName") or inst.Name)
					if kName:match("^%x+%-%x+") or kName == "Model" then kName = "Chef" end
					addPoint(5, "[Food] " .. kName, kName, "Food Shop", p, function()
						return (inst.Parent and getModelPos(inst)) or p
					end, true)
				end
			end
		end
		local foodPins = ReplicatedStorage:FindFirstChild("FoodShopPins")
		if foodPins then
			for key, v3 in pairs(foodPins:GetAttributes()) do
				if typeof(v3) == "Vector3" then
					local shop = scene.FoodMod and scene.FoodMod.Shops and scene.FoodMod.Shops[key]
					local title = shop and shop.Keeper and shop.Keeper.Title or "Food Shop"
					local kName = shop and shop.Keeper and shop.Keeper.Name or tostring(key)
					addPoint(5, ("[Food] %s (%s)"):format(title, kName), ("%s (%s)"):format(kName, title), "Food Shop", v3, nil, true)
				end
			end
		end

		-- 5. Story People & Friendly Named Townsfolk / Quest NPCs
		if scene.StoryMod and type(scene.StoryMod.People) == "table" then
			for pid, pInfo in pairs(scene.StoryMod.People) do
				if type(pInfo) == "table" and tostring(pid) ~= "kagemura" then
					local mdl = findStoryPersonModel(tostring(pid))
					local p = getModelPos(mdl)
					if p then
						local pName = tostring(pInfo.Name or pid)
						local role = tostring(pInfo.Role or "Story NPC")
						addPoint(6, ("[Story] %s (%s)"):format(pName, role), pName, role, p, function()
							local m = (mdl and mdl.Parent and mdl) or findStoryPersonModel(tostring(pid))
							return getModelPos(m) or p
						end, true)
					end
				end
			end
		end
		for _, containerName in ipairs({ "StoryPeople", "StoryClient" }) do
			local folder = Workspace:FindFirstChild(containerName)
			if folder then
				for _, ch in ipairs(folder:GetChildren()) do
					if ch:IsA("Model") then
						local p = getModelPos(ch)
						if p then
							local cleanName = ch.Name:gsub("^Person_", "")
							addPoint(6, "[Story] " .. cleanName, cleanName, "Story NPC", p, function()
								return (ch.Parent and getModelPos(ch)) or p
							end, true)
						end
					end
				end
			end
		end
		local world = Workspace:FindFirstChild("World")
		local entities = world and world:FindFirstChild("Entities")
		if entities then
			for _, m in ipairs(entities:GetChildren()) do
				if m:IsA("Model") and m:GetAttribute("KaisenFolk") == true and (tonumber(m:GetAttribute("KaisenAggro") or 0) == 0) then
					local kName = m:GetAttribute("KaisenName")
					if type(kName) == "string" and kName ~= "" and not kName:match("^%x+%-%x+") then
						local p = getModelPos(m)
						if p then
							local kTitle = tostring(m:GetAttribute("KaisenTitle") or "Townsfolk")
							addPoint(7, ("[NPC] %s (%s)"):format(kName, kTitle), kName, kTitle, p, function()
								return (m.Parent and getModelPos(m)) or nil
							end, true)
						end
					end
				end
			end
		end

		-- 6. Boss Entrances & Nearest Shrine (for Fast Travel dropdown convenience)
		if scene.JournalMod and type(scene.JournalMod.Bosses) == "table" then
			for _, b in ipairs(scene.JournalMod.Bosses) do
				if typeof(b.Door) == "Vector3" then
					local bName = tostring(b.Name or b.Key or "Boss")
					addPoint(8, "[Boss] " .. bName, bName, "Boss Entrance", b.Door, nil, false)
				end
			end
		end
		do
			local bestShrine, bestDist = nil, math.huge
			for _, sh in ipairs(CollectionService:GetTagged("Shrine")) do
				local p = getModelPos(sh)
				if p then
					local d = (p - refPos).Magnitude
					if d < bestDist then
						bestDist = d
						bestShrine = p
					end
				end
			end
			if bestShrine then
				addPoint(8, "[Shrine] Nearest Upgrade Shrine", "Shrine", "Upgrade & Meditate", bestShrine, nil, false)
			end
		end

		table.sort(cachedWorldPoints, function(a, b)
			if a.order ~= b.order then return a.order < b.order end
			if math.abs(a.dist - b.dist) > 25 then return a.dist < b.dist end
			return a.label < b.label
		end)
		return cachedWorldPoints
	end

	function Movement.refreshDestinations()
		local _, myHrp = GameAdapter.getLocalCharacter()
		local myPos = myHrp and myHrp.Position or Vector3.zero
		local pts = Movement.collectWorldPoints(myPos, true)

		local names = { "[Quest] Current Objective" }
		local map = {}
		map["[Quest] Current Objective"] = {
			label  = "[Quest] Current Objective",
			short  = "Quest Objective",
			liveFn = function()
				local _, h = GameAdapter.getLocalCharacter()
				local p = h and h.Position or Vector3.zero
				resolveQuestTargets(p)
				return activeQuestPins[1] and activeQuestPins[1].pos or nil
			end,
		}

		for _, pt in ipairs(pts) do
			local lbl = pt.label
			if not map[lbl] then
				names[#names + 1] = lbl
				map[lbl] = {
					label  = lbl,
					short  = pt.espName or lbl,
					pos    = pt.pos,
					liveFn = pt.liveFn,
				}
			end
		end

		Movement.destinationNames = names
		Movement.destinationMap = map
		if not map[S.move.tweenTarget] then
			S.move.tweenTarget = names[1]
		end
		return names
	end

	-- Noclip & WallSweep state management (restores 100% cleanly on toggle-off / respawn / unload)
	local savedCanCollide = setmetatable({}, { __mode = "k" })
	local cachedChar = nil
	local cachedCharParts = {}
	local cachedCharConns = {}
	local noclipActiveNow = false
	local wallSweepOverridden = false
	local wallSweepOrigOn = true
	local softLandUntil = 0
	local tweenState = nil -- { targetEntry, shortLabel }

	local function bindCachedCharParts(ch)
		if cachedChar == ch then return end
		for _, c in ipairs(cachedCharConns) do pcall(function() c:Disconnect() end) end
		table.clear(cachedCharConns)
		table.clear(cachedCharParts)
		cachedChar = ch
		if not ch then return end
		for _, d in ipairs(ch:GetDescendants()) do
			if d:IsA("BasePart") then
				cachedCharParts[#cachedCharParts + 1] = d
			end
		end
		local cAdd = regConn(ch.DescendantAdded:Connect(function(d)
			if cachedChar == ch and d:IsA("BasePart") then
				cachedCharParts[#cachedCharParts + 1] = d
			end
		end))
		local cRem = regConn(ch.DescendantRemoving:Connect(function(d)
			if cachedChar == ch and d:IsA("BasePart") then
				local idx = table.find(cachedCharParts, d)
				if idx then table.remove(cachedCharParts, idx) end
				savedCanCollide[d] = nil
			end
		end))
		cachedCharConns[1] = cAdd
		cachedCharConns[2] = cRem
	end

	local function restoreCharacterCollision()
		for part, orig in pairs(savedCanCollide) do
			if typeof(part) == "Instance" and part.Parent then
				pcall(function() part.CanCollide = orig end)
			end
		end
		table.clear(savedCanCollide)
		if wallSweepOverridden and scene.WallSweepMod and type(scene.WallSweepMod.K) == "table" then
			scene.WallSweepMod.K.On = wallSweepOrigOn
			wallSweepOverridden = false
		end
		noclipActiveNow = false
	end

	-- Safely lifts character back above terrain/floor after dismounting "Stay Below"
	function Movement.snapAboveFloor(ch, hrp, liftStuds)
		if not ch or not hrp then return end
		local rp = RaycastParams.new()
		rp.FilterType = Enum.RaycastFilterType.Exclude
		rp.FilterDescendantsInstances = { ch }
		rp.RespectCanCollide = true
		local cur = hrp.Position
		local lift = math.max(tonumber(liftStuds) or 10, 8)
		local probeTop = cur + Vector3.new(0, lift + 4, 0)
		local res = Workspace:Raycast(probeTop, Vector3.new(0, -(lift + 10), 0), rp)
		-- Only snap upward when a solid floor/ceiling is actually above/around the player; never float upward in open air
		if res and (res.Position.Y + 3.4) > cur.Y then
			hrp.CFrame = CFrame.new(cur.X, res.Position.Y + 3.4, cur.Z) * (hrp.CFrame - hrp.CFrame.Position)
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero
		end
		softLandUntil = math.max(softLandUntil, os.clock() + 0.65)
	end

	function Movement.stopTween(reason)
		local wasActive = Movement.tweenActive
		Movement.tweenActive = false
		tweenState = nil
		Movement.tweenStatus = tostring(reason or "Idle")
		softLandUntil = math.max(softLandUntil, os.clock() + 0.45)
		if not S.move.noclipEnabled then
			restoreCharacterCollision()
		end
		if wasActive and reason and reason:find("Arrived", 1, true) then
			ctx.notify("Arrived", reason, 3)
		end
	end

	function Movement.startTween(targetKey)
		if ctx.StaffPaused then
			ctx.notify("Mod Protection", "Fast travel is paused while a moderator is in server.", 3.5)
			return false
		end
		local myChar, myHrp = GameAdapter.getLocalCharacter()
		if not myChar or not myHrp then
			ctx.notify("Cannot Travel", "Spawn your character before starting fast travel.", 3)
			return false
		end

		if not next(Movement.destinationMap) then
			Movement.refreshDestinations()
		end
		local key = tostring(targetKey or S.move.tweenTarget or "[Quest] Current Objective")
		local entry = Movement.destinationMap[key]
		if not entry then
			Movement.refreshDestinations()
			entry = Movement.destinationMap[key]
		end
		if not entry then
			ctx.notify("Destination Not Found", "Click Refresh Destinations and pick a valid target.", 3)
			return false
		end

		local destPos = (type(entry.liveFn) == "function" and entry.liveFn()) or entry.pos
		if typeof(destPos) ~= "Vector3" then
			ctx.notify("No Target Position", (key == "[Quest] Current Objective")
				and "No active quest pin found right now."
				or "Target NPC is currently unloaded or unavailable.", 3.5)
			return false
		end

		-- SafeZoneBarrier.luau guard: prevent slamming into a SafeZone while InCombat
		if isLocalInCombat(myChar) and GameAdapter.SafeZone and type(GameAdapter.SafeZone.At) == "function" then
			local okSz, inSz = pcall(GameAdapter.SafeZone.At, destPos)
			if okSz and inSz == true then
				Movement.tweenStatus = "Blocked: Safe Zone while In Combat"
				ctx.notify("Safe Zone Blocked", "Leave combat first before entering safe zones.", 4)
				return false
			end
		end

		tweenState = {
			entry = entry,
			short = tostring(entry.short or key),
		}
		Movement.tweenLabel = key
		Movement.tweenActive = true
		local d = math.floor((destPos - myHrp.Position).Magnitude + 0.5)
		Movement.tweenStatus = ("Moving to %s (%dm)"):format(tweenState.short, d)
		return true
	end

	Movement.startTravel         = Movement.startTween
	Movement.stopTravel          = Movement.stopTween
	Movement.isTraveling         = function() return Movement.tweenActive == true end
	Movement.getTravelStatus     = function() return Movement.tweenStatus or "Idle" end
	Movement.getTravelSpeedLimit = function() return AC_LIMITS.movement.safeTweenMaxSpeed end
	Movement.getTravelSpeed      = function() return S.move.tweenSpeed end
	Movement.setTravelSpeed      = function(v) S.move.tweenSpeed = v end
	Movement.getTravelTarget     = function() return S.move.tweenTarget end
	Movement.setTravelTarget     = function(v) S.move.tweenTarget = v end

	local function isBlueFloatWindow(ch)
		local blueAt = ch and ch:GetAttribute("BlueLetAt")
		if type(blueAt) == "number" then
			local okT, srvNow = pcall(Workspace.GetServerTimeNow, Workspace)
			if okT and (srvNow - blueAt) >= -1 and (srvNow - blueAt) <= 15 then
				return true
			end
		end
		return false
	end

	Movement.isLocalInCombat = isLocalInCombat
	Movement.isBlueFloatWindow = isBlueFloatWindow
	Movement.getModelPos = getModelPos
	Movement.findStoryPersonModel = findStoryPersonModel

	function Movement.armSoftLanding(durationSec)
		softLandUntil = math.max(softLandUntil, os.clock() + (tonumber(durationSec) or 0.45))
	end

	function Movement.setFarmDriving(active)
		if Movement.farmDriving == (active == true) then return end
		Movement.farmDriving = (active == true)
		if not Movement.farmDriving then
			softLandUntil = math.max(softLandUntil, os.clock() + 0.45)
			if not S.move.noclipEnabled and not Movement.tweenActive and not Movement.permaEvading then
				restoreCharacterCollision()
			end
		end
	end

	function Movement.isManualOverrideActive()
		return (S.move.flyEnabled == true) or (Movement.tweenActive == true) or (Movement.permaEvading == true)
	end

	function Movement.resolvePrimaryQuestPin(myPos, mode, onlyQuest)
		resolveQuestTargets(myPos or Vector3.zero, mode, onlyQuest)
		return activeQuestPins[1], activeQuestPins, activeTrailNodes
	end

	Movement.findNearestGatherNode = StoryHelper.findNearestGather
	Movement.resolveStoryPersonPos = StoryHelper.personPos
	Movement.resolveStoryRegionPos = StoryHelper.regionAnchor
	Movement.getDecodedQuestBook   = getDecodedQuestBook

	-- Teleport travel: jump once, then hold still until the ground has streamed in under us
	local teleport = { pin = nil, from = nil, startedAt = 0, checkUntil = 0, refused = 0, blockedUntil = 0 }
	Movement.teleport = teleport
	local teleportRay = RaycastParams.new()
	teleportRay.FilterType = Enum.RaycastFilterType.Exclude

	function Movement.tryTeleport(ch, hrp, goalPos, walkOnly)
		if teleport.pin then return true end
		local limits = AC_LIMITS.movement
		local now = os.clock()
		if walkOnly or S.move.travelMode ~= "Teleport" or now < teleport.blockedUntil
			or (now - teleport.startedAt) < limits.teleportGapSec
			or (goalPos - hrp.Position).Magnitude < limits.teleportMinDist
			or goalPos.Y < AC_LIMITS.automation.voidFloorY
			or LocalPlayer:GetAttribute("InRaid") ~= nil
		then
			return false
		end
		if isLocalInCombat(ch) and GameAdapter.SafeZone and type(GameAdapter.SafeZone.At) == "function" then
			local okSz, inSz = pcall(GameAdapter.SafeZone.At, goalPos)
			if okSz and inSz == true then return false end
		end
		teleport.from = hrp.Position
		teleport.pin = goalPos
		teleport.startedAt = now
		regTask(task.spawn(function()
			pcall(LocalPlayer.RequestStreamAroundAsync, LocalPlayer, goalPos, 3)
		end))
		hrp.CFrame = hrp.CFrame.Rotation + goalPos
		return true
	end

	-- Returns true while the jump still owns the character
	local function stepTeleportPin(ch, hrp, now)
		local limits = AC_LIMITS.movement
		if teleport.pin then
			local held = now - teleport.startedAt
			teleportRay.FilterDescendantsInstances = { ch }
			local grounded = Workspace:Raycast(teleport.pin + Vector3.new(0, 3, 0), Vector3.new(0, -150, 0), teleportRay) ~= nil
			if held >= limits.teleportPinMaxSec or (held >= limits.teleportPinMinSec and grounded) then
				teleport.landed = teleport.pin
				teleport.pin = nil
				teleport.checkUntil = now + 1.5
			else
				hrp.CFrame = hrp.CFrame.Rotation + teleport.pin
			end
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero
			softLandUntil = math.max(softLandUntil, now + 0.65)
			return true
		end
		if teleport.checkUntil > 0 then
			-- Back where we jumped from means the server refused it
			if (hrp.Position - teleport.from).Magnitude < 20 and (hrp.Position - teleport.landed).Magnitude > 25 then
				teleport.checkUntil = 0
				teleport.refused = teleport.refused + 1
				if teleport.refused >= 2 then
					teleport.refused = 0
					teleport.blockedUntil = now + limits.teleportRetrySec
					ctx.notify("Teleport Refused", "The server sent us back twice. Flying for a minute.", 4)
				end
			elseif now >= teleport.checkUntil then
				teleport.checkUntil = 0
				teleport.refused = 0
			end
		end
		return false
	end

	-- Shared speed-clamped, void-floor-guarded CFrame stepper for Fast Travel & Auto Farm
	-- walkOnly keeps the trip on foot speed, for leading an ally who has to follow
	function Movement.stepTowardPoint(ch, hrp, goalPos, reqSpeed, dt, liftClearance, lookTarget, walkOnly)
		lookTarget = ParryEngine.getFacePoint() or lookTarget
		if not ch or not hrp or typeof(goalPos) ~= "Vector3" then return false, 999 end
		if isBlueFloatWindow(ch) or ch:GetAttribute("HeldAt") ~= nil then return false, 999 end
		if Movement.tryTeleport(ch, hrp, goalPos, walkOnly) then
			return false, (goalPos - hrp.Position).Magnitude
		end
		local voidFloor = (AC_LIMITS.automation and AC_LIMITS.automation.voidFloorY) or -180
		local safeGoal = Vector3.new(goalPos.X, math.max(goalPos.Y, voidFloor), goalPos.Z)

		local speed = math.clamp(tonumber(reqSpeed) or 74, 25, AC_LIMITS.movement.safeTweenMaxSpeed)
		local stepDt = math.clamp(tonumber(dt) or 0.016, 0.001, 0.05)
		local curPos = hrp.Position
		local flatVec = Vector3.new(safeGoal.X - curPos.X, 0, safeGoal.Z - curPos.Z)
		local flatDist = flatVec.Magnitude
		local totalDist = (safeGoal - curPos).Magnitude

		local lift = tonumber(liftClearance) or 0
		local waypoint = safeGoal
		if lift > 0 and flatDist > 28 then
			local cruiseY = math.max(curPos.Y, safeGoal.Y + lift)
			if curPos.Y < safeGoal.Y + (lift - 4) then
				waypoint = Vector3.new(curPos.X, safeGoal.Y + lift, curPos.Z) + (flatVec.Unit * math.min(flatDist, 10))
			else
				waypoint = Vector3.new(safeGoal.X, cruiseY, safeGoal.Z)
			end
		end

		local toWay = waypoint - curPos
		local maxStep = speed * stepDt
		local nextPos = (toWay.Magnitude <= maxStep) and waypoint or (curPos + toWay.Unit * maxStep)
		if typeof(lookTarget) == "Vector3" and (lookTarget - nextPos).Magnitude > 0.25 then
			hrp.CFrame = CFrame.lookAt(nextPos, lookTarget)
		else
			local lookFlat = (flatDist > 0.5) and flatVec.Unit or Vector3.new(hrp.CFrame.LookVector.X, 0, hrp.CFrame.LookVector.Z)
			if lookFlat.Magnitude > 0.01 then
				hrp.CFrame = CFrame.lookAt(nextPos, nextPos + lookFlat.Unit)
			else
				hrp.CFrame = hrp.CFrame.Rotation + nextPos
			end
		end
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.AssemblyAngularVelocity = Vector3.zero
		softLandUntil = math.max(softLandUntil, os.clock() + 0.45)
		return (totalDist <= 3.4), totalDist
	end

	-- Global Boss Spawn & Reward Timer Resolver (BossTimers.luau without 150-stud line-of-sight hide)
	local cachedBossList = {}
	local lastBossScanAt = 0
	function Movement.getBossStatuses(forceRefresh)
		local now = os.clock()
		if not forceRefresh and (now - lastBossScanAt) < 1.0 and #cachedBossList > 0 then
			return cachedBossList
		end
		lastBossScanAt = now
		table.clear(cachedBossList)

		local okSrv, srvNow = pcall(Workspace.GetServerTimeNow, Workspace)
		if not okSrv then srvNow = os.time() end

		local bosses = (scene.JournalMod and type(scene.JournalMod.Bosses) == "table") and scene.JournalMod.Bosses or {}
		local readyNames = {}
		local detailLines = {}
		local soonestText = nil
		local soonestSec = math.huge

		local function fmtClock(sec)
			local s = math.max(0, math.ceil(sec))
			return ("%d:%02d"):format(math.floor(s / 60), s % 60)
		end

		for _, b in ipairs(bosses) do
			local key = string.lower(tostring(b.Key or ""))
			if key ~= "" then
				local gate = (type(b.Gate) == "table") and followWorkspacePath(b.Gate) or nil
				local gateInst = nil
				if type(b.Gate) == "table" then
					local cur = Workspace
					for _, seg in ipairs(b.Gate) do cur = cur and cur:FindFirstChild(seg) end
					if cur and cur ~= Workspace then gateInst = cur end
				end

				local backAt = tonumber(ReplicatedStorage:GetAttribute("BossBack_" .. key))
					or (gateInst and tonumber(gateInst:GetAttribute("BackAt")))
				local openAt = gateInst and tonumber(gateInst:GetAttribute("OpenAt")) or nil
				local sealed = (gateInst ~= nil) and (gateInst:GetAttribute("Sealed") ~= nil) and (b.Kind ~= "WorldBoss")

				local payWait = 0
				for attrName, attrVal in pairs(LocalPlayer:GetAttributes()) do
					if attrName:sub(1, 9) == "BossPaid_"
						and attrName:sub(10):lower():find(key, 1, true)
						and type(attrVal) == "number"
						and srvNow < attrVal
					then
						payWait = math.max(payWait, attrVal - srvNow)
					end
				end

				local spot = nil
				-- A gate keeps its position in attributes even while unloaded. The arena is on its Out side and the
				-- mist only starts the fight from the other one. The journal's Door can be far off (Choso's is the cave entrance)
				local center, out = gateInst and gateInst:GetAttribute("Center"), gateInst and gateInst:GetAttribute("Out")
				if typeof(center) == "Vector3" and typeof(out) == "Vector3" then
					spot = center - out * 5.5
				elseif gateInst and gateInst:IsA("PVInstance") and b.Kind ~= "WorldBoss" then
					local okP, cf = pcall(gateInst.GetPivot, gateInst)
					-- A gate that isn't streamed in has no parts, and its pivot reads as the map origin
					if okP and typeof(cf) == "CFrame" and cf.Position.Magnitude > 1 then spot = cf.Position end
				end
				if not spot and scene.BossWhereMod then
					local okW, res = pcall(scene.BossWhereMod, b.Key)
					if okW and typeof(res) == "Vector3" then spot = res end
				end
				if not spot and typeof(b.Door) == "Vector3" then spot = b.Door end
				if not spot and typeof(gate) == "Vector3" then spot = gate end

				local waitSec = 0
				if backAt and srvNow < backAt then
					waitSec = backAt - srvNow
				elseif openAt and srvNow < openAt then
					waitSec = openAt - srvNow
				end

				local isUp = (waitSec <= 0) and (not sealed)
				local fullReward = (payWait <= 0)
				local bName = tostring(b.Name or b.Key)

				cachedBossList[#cachedBossList + 1] = {
					key        = key,
					rawKey     = b.Key,
					name       = bName,
					kind       = tostring(b.Kind or "Boss"),
					pos        = spot,
					gate       = gateInst,
					isUp       = isUp,
					sealed     = sealed,
					waitSec    = waitSec,
					payWaitSec = payWait,
					fullReward = fullReward,
				}

				local statusTag
				if sealed then
					statusTag = "In Fight (Busy)"
				elseif waitSec > 0 then
					statusTag = "Respawn " .. fmtClock(waitSec)
				elseif not fullReward then
					statusTag = "Up · Reward CD " .. fmtClock(payWait)
				else
					statusTag = "READY"
				end
				detailLines[#detailLines + 1] = ("%s: %s"):format(bName, statusTag)

				if isUp and fullReward then
					readyNames[#readyNames + 1] = bName
				elseif waitSec > 0 and waitSec < soonestSec then
					soonestSec = waitSec
					soonestText = ("%s in %s"):format(bName, fmtClock(waitSec))
				elseif not fullReward and payWait > 0 and payWait < soonestSec then
					soonestSec = payWait
					soonestText = ("%s reward in %s"):format(bName, fmtClock(payWait))
				end
			end
		end

		Movement.bossDetailLines = (#detailLines > 0) and table.concat(detailLines, "\n") or "No boss data found."
		if #readyNames > 0 then
			Movement.bossSummary = "Boss Ready: " .. table.concat(readyNames, ", ")
		elseif soonestText then
			Movement.bossSummary = "Next Boss: " .. soonestText
		else
			Movement.bossSummary = "Bosses: Checking timers..."
		end
		return cachedBossList
	end

	-- PreSimulation: enforce Noclip CanCollide=false before physics step & prevent downward velocity fall-arming
	regConn(RunService.PreSimulation:Connect(function()
		if not isAliveEpoch() then return end
		local wantNoclip = (not ctx.StaffPaused)
			and (S.move.noclipEnabled or Movement.tweenActive or Movement.farmDriving or Movement.permaEvading or teleport.pin ~= nil)
		local ch, hrp = GameAdapter.getLocalCharacter()

		if wantNoclip and ch then
			noclipActiveNow = true
			if not wallSweepOverridden and scene.WallSweepMod and type(scene.WallSweepMod.K) == "table" then
				wallSweepOrigOn = (scene.WallSweepMod.K.On ~= false)
				scene.WallSweepMod.K.On = false
				wallSweepOverridden = true
			end
			bindCachedCharParts(ch)
			for i = 1, #cachedCharParts do
				local part = cachedCharParts[i]
				if part and part.Parent then
					if savedCanCollide[part] == nil then
						savedCanCollide[part] = part.CanCollide
					end
					if part.CanCollide then
						part.CanCollide = false
					end
				end
			end
		elseif noclipActiveNow or wallSweepOverridden then
			restoreCharacterCollision()
		end

		local now = os.clock()
		local activeAirControl = (not ctx.StaffPaused)
			and (S.move.flyEnabled or Movement.tweenActive or Movement.farmDriving or Movement.permaEvading or now < softLandUntil)
		if activeAirControl and ch and hrp and ch:GetAttribute("HeldAt") == nil and not isBlueFloatWindow(ch) then
			if S.move.flyEnabled or Movement.tweenActive or Movement.farmDriving or Movement.permaEvading then
				hrp.AssemblyLinearVelocity = Vector3.zero
				hrp.AssemblyAngularVelocity = Vector3.zero
			elseif hrp.AssemblyLinearVelocity.Y < -18 then
				-- Soft-landing cushion so FallDamage.luau (Y < -40) never triggers after dismount
				local v = hrp.AssemblyLinearVelocity
				hrp.AssemblyLinearVelocity = Vector3.new(v.X * 0.5, -12, v.Z * 0.5)
			end
		end
	end))

	-- Heartbeat: Speed-capped Fly (<= 95), World/NPC Tween (<= 92), and Controller-safe Speed Boost (<= 65)
	regConn(RunService.Heartbeat:Connect(function(dt)
		if not isAliveEpoch() then return end
		if ctx.StaffPaused then
			if Movement.tweenActive then
				Movement.stopTween("Paused (Staff)")
			end
			return
		end

		local ch, hrp, hum = GameAdapter.getLocalCharacter()
		if not ch or not hrp or not hum then
			teleport.pin = nil
			teleport.checkUntil = 0
			if Movement.tweenActive then
				Movement.stopTween("Stopped (Respawning)")
			end
			return
		end
		if ch:GetAttribute("HeldAt") ~= nil or ch:GetAttribute("Died") or LocalPlayer:GetAttribute("InCutscene") == true then
			teleport.pin = nil
			return
		end

		local now = os.clock()
		if stepTeleportPin(ch, hrp, now) then return end
		local stepDt = math.clamp(dt, 0.001, 0.05)
		local limits = AC_LIMITS.movement

		-- 0. Perma-Death Slot Protection (Lives.luau + anti-combat-log Sky Evade -> safe Server Hop; OFF by default & skipped on Infinite slots / Raids)
		local lifeMode = tostring(LocalPlayer:GetAttribute("LifeMode") or ""):lower()
		if S.guard.permaProtect and lifeMode ~= "infinite" and ctx.PlaceRole == "gameplay" and not Guards.hopping then
			local hpRatio = hum.Health / math.max(hum.MaxHealth, 1)
			local isDownedRisk = (ch:GetAttribute("Limp") == true and hpRatio <= 0.30) or (hpRatio > 0 and hpRatio <= 0.16)
			local inCombatNow = isLocalInCombat(ch)

			if Movement.permaEvading then
				if hpRatio >= 0.62 and not isDownedRisk then
					Movement.permaEvading = false
					softLandUntil = now + 0.5
				elseif not inCombatNow then
					Movement.permaEvading = false
					ctx.logEvent("Slot protected", "Combat cleared during evade, switching server.")
					ctx.notify("Slot Protected", "Out of combat, switching server.", 5)
					Guards.serverHop()
					return
				else
					-- Hold safely above danger while keeping velocity 0 so nobody can Grip/Execute us
					local capSkyY = math.max(360, hrp.Position.Y + 60)
					local safeSkyPos = Vector3.new(hrp.Position.X, math.min(math.max(hrp.Position.Y, 40) + math.min(78 * stepDt, 3.5), capSkyY), hrp.Position.Z)
					hrp.CFrame = hrp.CFrame.Rotation + safeSkyPos
					hrp.AssemblyLinearVelocity = Vector3.zero
					hrp.AssemblyAngularVelocity = Vector3.zero
					softLandUntil = now + 0.5
					return
				end
			elseif isDownedRisk and (LocalPlayer:GetAttribute("InRaid") == nil or LocalPlayer:GetAttribute("InRaid") == false) then
				-- Confirm an active threat exists within 65 studs before triggering emergency escape
				local nearThreat = inCombatNow
				if not nearThreat then
					local world = Workspace:FindFirstChild("World")
					local ents = world and world:FindFirstChild("Entities")
					for _, m in ipairs(ents and ents:GetChildren() or {}) do
						if m ~= ch and m:IsA("Model") then
							local r = GameAdapter.getModelRoot(m)
							if r and (r.Position - hrp.Position).Magnitude <= 65 then
								nearThreat = true
								break
							end
						end
					end
				end
				if nearThreat then
					if Movement.tweenActive then Movement.stopTween("Emergency Slot Save") end
					if not inCombatNow then
						ctx.logEvent("Slot protected", ("Critical HP (%d%%), switching server."):format(math.floor(hpRatio * 100)))
						ctx.notify("Slot Protected", "Critical HP, switching server.", 5)
						Guards.serverHop()
						return
					else
						Movement.permaEvading = true
						ctx.notify("Slot Protection", "Critical HP in combat, evading upward.", 5)
						return
					end
				end
			end
		elseif Movement.permaEvading then
			Movement.permaEvading = false
		end

		-- 1. World & NPC Speed-Capped Tween (<= 92 studs/s, Nue sustained flight envelope)
		if Movement.tweenActive and tweenState then
			if isBlueFloatWindow(ch) then return end
			local entry = tweenState.entry
			local destPos = (entry and type(entry.liveFn) == "function" and entry.liveFn()) or (entry and entry.pos)
			if typeof(destPos) ~= "Vector3" then
				Movement.stopTween("Target despawned")
				return
			end
			if isLocalInCombat(ch) and GameAdapter.SafeZone and type(GameAdapter.SafeZone.At) == "function" then
				local okSz, inSz = pcall(GameAdapter.SafeZone.At, destPos)
				if okSz and inSz == true then
					Movement.stopTween("Blocked: Safe Zone in Combat")
					ctx.notify("Safe Zone Blocked", "Entered combat, stopped before safe zone.", 3.5)
					return
				end
			end

			local speed = math.clamp(tonumber(S.move.tweenSpeed) or 74, 30, limits.safeTweenMaxSpeed)
			local goalPos = destPos + Vector3.new(0, 3.0, 0)
			local curPos = hrp.Position
			local flatVec = Vector3.new(goalPos.X - curPos.X, 0, goalPos.Z - curPos.Z)
			local flatDist = flatVec.Magnitude
			local totalDist = (goalPos - curPos).Magnitude
			if Movement.tryTeleport(ch, hrp, goalPos) then return end

			if totalDist <= 3.2 then
				hrp.CFrame = hrp.CFrame.Rotation + goalPos
				hrp.AssemblyLinearVelocity = Vector3.zero
				hrp.AssemblyAngularVelocity = Vector3.zero
				Movement.stopTween("Arrived at " .. tweenState.short)
				return
			end

			-- Elevated cruise arc (+24 studs clearance) over obstacles when > 28 studs away
			local waypoint = goalPos
			if flatDist > 28 then
				local cruiseY = math.max(curPos.Y, goalPos.Y + 24)
				if curPos.Y < goalPos.Y + 20 then
					waypoint = Vector3.new(curPos.X, goalPos.Y + 24, curPos.Z) + (flatVec.Unit * math.min(flatDist, 10))
				else
					waypoint = Vector3.new(goalPos.X, cruiseY, goalPos.Z)
				end
			end

			local toWay = waypoint - curPos
			local maxStep = speed * stepDt
			local nextPos = (toWay.Magnitude <= maxStep) and waypoint or (curPos + toWay.Unit * maxStep)
			local lookFlat = (flatDist > 0.5) and flatVec.Unit or hrp.CFrame.LookVector
			lookFlat = Vector3.new(lookFlat.X, 0, lookFlat.Z)
			if lookFlat.Magnitude > 0.01 then
				hrp.CFrame = CFrame.lookAt(nextPos, nextPos + lookFlat.Unit)
			else
				hrp.CFrame = hrp.CFrame.Rotation + nextPos
			end
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero
			softLandUntil = now + 0.45

			local eta = totalDist / math.max(speed, 1)
			Movement.tweenStatus = ("Moving to %s (%dm · %.1fs)"):format(
				tweenState.short, math.floor(totalDist + 0.5), eta
			)
			return
		end

		-- 2. Zero-BodyMover Camera-Guided Fly (<= 95 studs/s, Nue Fast flight ceiling 96.2)
		if S.move.flyEnabled then
			if isBlueFloatWindow(ch) then return end
			local cam = Workspace.CurrentCamera
			if not cam then return end

			local fwd, right, up = 0, 0, 0
			local typing = (UserInputService:GetFocusedTextBox() ~= nil) or GameAdapter.isMenuBlocked()
			if not typing then
				if UserInputService:IsKeyDown(Enum.KeyCode.W) then fwd = fwd + 1 end
				if UserInputService:IsKeyDown(Enum.KeyCode.S) then fwd = fwd - 1 end
				if UserInputService:IsKeyDown(Enum.KeyCode.D) then right = right + 1 end
				if UserInputService:IsKeyDown(Enum.KeyCode.A) then right = right - 1 end
				if UserInputService:IsKeyDown(Enum.KeyCode.Space) then up = up + 1 end
				if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) or UserInputService:IsKeyDown(Enum.KeyCode.LeftAlt) then
					up = up - 1
				end
			end

			local camCF = cam.CFrame
			local moveVec = (camCF.LookVector * fwd) + (camCF.RightVector * right) + Vector3.new(0, up, 0)
			if moveVec.Magnitude < 0.05 and not typing and hum.MoveDirection.Magnitude > 0.05 then
				-- Mobile / gamepad thumbstick fallback
				moveVec = hum.MoveDirection + Vector3.new(0, camCF.LookVector.Y * hum.MoveDirection.Magnitude, 0)
			end

			local flySpeed = math.clamp(tonumber(S.move.flySpeed) or 72, 20, limits.safeFlyMaxSpeed)
			local curPos = hrp.Position
			local nextPos = curPos
			if moveVec.Magnitude > 0.05 then
				nextPos = curPos + (moveVec.Unit * (flySpeed * stepDt))
				if not S.move.noclipEnabled and scene.WallSweepMod and type(scene.WallSweepMod.Clear) == "function" then
					local okCl, cleared = pcall(scene.WallSweepMod.Clear, ch, hrp, curPos, nextPos)
					if okCl and typeof(cleared) == "Vector3" then
						nextPos = cleared
					end
				end
			end

			local flatLook = Vector3.new(camCF.LookVector.X, 0, camCF.LookVector.Z)
			if flatLook.Magnitude > 0.01 then
				hrp.CFrame = CFrame.lookAt(nextPos, nextPos + flatLook.Unit)
			else
				hrp.CFrame = hrp.CFrame.Rotation + nextPos
			end
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero
			softLandUntil = now + 0.45
			return
		end

		-- 3. Controller-Safe Ground Speed Boost (<= 65 studs/s; Controller resets WalkSpeed on PreRender)
		if S.move.speedEnabled and hum.MoveDirection.Magnitude > 0.05 then
			if not GameAdapter.isMenuBlocked()
				and not GameAdapter.ourBlockHeld
				and ch:GetAttribute("Limp") ~= true
				and ch:GetAttribute("Kneeling") ~= true
			then
				local wantSpeed = math.clamp(tonumber(S.move.walkSpeed) or 42, 20, limits.safeWalkBoostMax)
				local curWalk = math.max(tonumber(hum.WalkSpeed) or 16, 0)
				local extra = wantSpeed - curWalk
				if extra > 0.5 then
					local flatDir = Vector3.new(hum.MoveDirection.X, 0, hum.MoveDirection.Z)
					if flatDir.Magnitude > 0.05 then
						local curPos = hrp.Position
						local nextPos = curPos + (flatDir.Unit * (extra * stepDt))
						if not S.move.noclipEnabled and scene.WallSweepMod and type(scene.WallSweepMod.Clear) == "function" then
							local okCl, cleared = pcall(scene.WallSweepMod.Clear, ch, hrp, curPos, nextPos)
							if okCl and typeof(cleared) == "Vector3" then
								nextPos = cleared
							end
						end
						hrp.CFrame = hrp.CFrame.Rotation + nextPos
					end
				end
			end
		end
	end))

	scene.KAISEN_GRADES = KAISEN_GRADES
	scene.formatShortGrade = formatShortGrade
	scene.restoreCharacterCollision = restoreCharacterCollision
end
