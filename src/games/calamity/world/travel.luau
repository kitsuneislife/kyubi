-- Destinations for Go There, boss timers and quest pins.
local Places = require("../places")

return function(ctx)
	local scene = ctx.scene
	local Workspace = game:GetService("Workspace")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local CollectionService = game:GetService("CollectionService")
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S
	local Movement = scene.Movement
	local GameAdapter = ctx.GameAdapter
	local getModelPos = scene.getModelPos
	local findStoryPersonModel = scene.findStoryPersonModel
	local StoryHelper = scene.StoryHelper
	local getDecodedQuestBook = scene.getDecodedQuestBook
	local activeQuestPins = scene.activeQuestPins
	local activeTrailNodes = scene.activeTrailNodes
	local resolveQuestTargets = scene.resolveQuestTargets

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

	local function placeAt(id)
		local at = (Places.get(id) :: any).fallback
		return Vector3.new(at.X, at.Y, at.Z)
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
				or placeAt("fight-club")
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
				or placeAt("tailor-kagenuma")
			addPoint(4, "[Tailor] Tsumugi (Main)", "Tsumugi", "Tailor Shop", tPos, nil, true)
			addPoint(4, "[Bathhouse] Kagenuma", "Bathhouse (Kagenuma)", "Rest & Heal Bones", placeAt("bathhouse-kagenuma"), nil, true)
			addPoint(4, "[Bathhouse] Shimonuma", "Bathhouse (Shimonuma)", "Rest & Heal Bones", placeAt("bathhouse-shimonuma"), nil, true)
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

	Movement.isLocalInCombat = isLocalInCombat
	Movement.getModelPos = getModelPos
	Movement.findStoryPersonModel = findStoryPersonModel

	function Movement.resolvePrimaryQuestPin(myPos, mode, onlyQuest)
		resolveQuestTargets(myPos or Vector3.zero, mode, onlyQuest)
		return activeQuestPins[1], activeQuestPins, activeTrailNodes
	end

	Movement.findNearestGatherNode = StoryHelper.findNearestGather
	Movement.resolveStoryPersonPos = StoryHelper.personPos
	Movement.resolveStoryRegionPos = StoryHelper.regionAnchor
	Movement.getDecodedQuestBook   = getDecodedQuestBook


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

	scene.KAISEN_GRADES = KAISEN_GRADES
	scene.formatShortGrade = formatShortGrade
end
