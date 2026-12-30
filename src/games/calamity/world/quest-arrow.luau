-- Arrow, beacon and trail to the current objective.
-- Over 800 lines: moved verbatim by the split (ARC-5 exception).
return function(ctx)
	local scene = ctx.scene
	local Workspace = game:GetService("Workspace")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local HttpService = game:GetService("HttpService")
	local CollectionService = game:GetService("CollectionService")
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S
	local FONT_BOLD = scene.FONT_BOLD
	local FONT_SEMI = scene.FONT_SEMI
	local PAL = scene.PAL
	local applyMarkerRect = scene.applyMarkerRect
	local addInkStroke = scene.addInkStroke

	-- ========================================================================
	-- 4. QUEST ARROW & TRAIL NAVIGATOR (ZERO-HOOK LIVE QUEST/MISSION RESOLVER)
	-- ========================================================================
	local PRETTY_WEAPON = {
		SplitSoul     = "Split Soul",
		PlayfulCloud  = "Playful Cloud",
		InvertedSpear = "Inverted Spear",
		ThousandMiles = "Chain of 1000 Miles",
		DualPistols   = "Dual Pistols",
	}
	local function formatWeapon(w)
		if not w or w == "" then return "Fist" end
		return PRETTY_WEAPON[w] or w
	end

	local function vecFromArr(a)
		if type(a) == "table" and #a >= 3 then
			local x, y, z = tonumber(a[1]), tonumber(a[2]), tonumber(a[3])
			if x and y and z then return Vector3.new(x, y, z) end
		end
		return nil
	end

	local function getModelPos(inst)
		if not inst or not inst.Parent then return nil end
		if inst:IsA("BasePart") then return inst.Position end
		if inst:IsA("Attachment") then return inst.WorldPosition end
		if inst:IsA("Model") then
			local hrp = inst:FindFirstChild("HumanoidRootPart") or inst.PrimaryPart
			if hrp then return hrp.Position end
			local ok, cf = pcall(inst.GetPivot, inst)
			if ok and typeof(cf) == "CFrame" then return cf.Position end
		end
		return nil
	end

	local function findStoryPersonModel(personId)
		if type(personId) ~= "string" or personId == "" then return nil end
		local pInfo = scene.StoryMod and scene.StoryMod.People and scene.StoryMod.People[personId]
		if pInfo and pInfo.Existing then
			for _, inst in ipairs(CollectionService:GetTagged(pInfo.Existing)) do
				if inst:IsDescendantOf(Workspace) and inst:IsA("Model") then
					return inst
				end
			end
		end
		local sp = Workspace:FindFirstChild("StoryPeople")
		if sp then
			local byName = pInfo and pInfo.Name and sp:FindFirstChild(pInfo.Name)
			if byName and byName:IsA("Model") then return byName end
			for _, ch in ipairs(sp:GetChildren()) do
				if ch:IsA("Model") and ch.Name:lower():find(personId:lower(), 1, true) then
					return ch
				end
			end
		end
		local sc = Workspace:FindFirstChild("StoryClient")
		if sc then
			local byId = sc:FindFirstChild("Person_" .. personId)
			if byId and byId:IsA("Model") then return byId end
		end
		return nil
	end

	local function findKaisenById(kId)
		local world = Workspace:FindFirstChild("World")
		local entities = world and world:FindFirstChild("Entities")
		if not entities then return nil end
		for _, m in ipairs(entities:GetChildren()) do
			if m:IsA("Model") then
				if tostring(m:GetAttribute("Kaisen") or "") == kId then
					return m
				end
				local hrp = m:FindFirstChild("HumanoidRootPart")
				local greet = hrp and hrp:FindFirstChild("KaisenGreet")
				if greet and tostring(greet:GetAttribute("Kaisen") or "") == kId then
					return m
				end
			end
		end
		return nil
	end

	local StoryHelper = {
		gatherCache   = {},
		gatherCacheAt = 0,
	}

	function StoryHelper.pointPos(markerName)
		if type(markerName) ~= "string" or markerName == "" then return nil end
		local titan = ReplicatedStorage:FindFirstChild("Titan")
		local stFolder = titan and titan:FindFirstChild("Story")
		local pts = stFolder and stFolder:FindFirstChild("Points")
		local ch = pts and pts:FindFirstChild(markerName)
		if ch then
			if ch:IsA("CFrameValue") then return ch.Value.Position end
			if ch:IsA("Vector3Value") then return ch.Value end
		end
		return nil
	end

	function StoryHelper.personPos(personId)
		if type(personId) ~= "string" or personId == "" then return nil, nil end
		local mdl = findStoryPersonModel(personId)
		local p = getModelPos(mdl)
		if p then return p, mdl end
		local pInfo = scene.StoryMod and scene.StoryMod.People and scene.StoryMod.People[personId]
		if pInfo and type(pInfo.Marker) == "string" then
			return StoryHelper.pointPos(pInfo.Marker), nil
		end
		return nil, nil
	end

	function StoryHelper.regionAnchor(whereStr)
		if type(whereStr) ~= "string" or whereStr == "" then return nil end
		local wl = whereStr:lower()
		local titan = ReplicatedStorage:FindFirstChild("Titan")
		local neg = titan and titan:FindFirstChild("NegativityState")
		if neg then
			for _, pl in ipairs(neg:GetChildren()) do
				local nl = pl.Name:lower()
				if nl:find(wl, 1, true) or wl:find(nl, 1, true)
					or (wl:find("wood", 1, true) and (nl:find("wood", 1, true) or nl:find("forest", 1, true) or nl:find("kagenuma", 1, true)))
					or (wl:find("amber", 1, true) and (nl:find("amber", 1, true) or nl:find("kuchiba", 1, true)))
				then
					local anc = pl:GetAttribute("Anchor")
					if typeof(anc) == "Vector3" then return anc end
				end
			end
		end
		local stFolder = titan and titan:FindFirstChild("Story")
		local pts = stFolder and stFolder:FindFirstChild("Points")
		if pts then
			for _, pt in ipairs(pts:GetChildren()) do
				local nl = pt.Name:lower()
				if nl:find(wl, 1, true) or (wl:find("wood", 1, true) and (nl:find("wood", 1, true) or nl:find("forest", 1, true))) then
					if pt:IsA("CFrameValue") then return pt.Value.Position end
					if pt:IsA("Vector3Value") then return pt.Value end
				end
			end
		end
		return nil
	end

	function StoryHelper.refreshGatherCache(now)
		if (now - StoryHelper.gatherCacheAt) < 1.0 and #StoryHelper.gatherCache > 0 then
			return
		end
		StoryHelper.gatherCacheAt = now
		table.clear(StoryHelper.gatherCache)
		local mapFolder = Workspace:FindFirstChild("Map")
		if not mapFolder then return end
		for _, d in ipairs(mapFolder:GetDescendants()) do
			if d:IsA("ProximityPrompt") and d.Name == "Gather" then
				local p = getModelPos(d.Parent)
				if p then
					local gp = d.Parent and d.Parent.Parent
					StoryHelper.gatherCache[#StoryHelper.gatherCache + 1] = {
						prompt = d,
						pos    = p,
						act    = tostring(d.ActionText or ""):lower(),
						obj    = tostring(d.ObjectText or ""):lower(),
						gpName = gp and gp.Name:lower() or "",
					}
				end
			end
		end
	end

	function StoryHelper.findNearestGather(keywords, myPos, skipTable)
		local now = os.clock()
		StoryHelper.refreshGatherCache(now)
		local bestPr, bestPos, bestAct, bestDist = nil, nil, nil, math.huge
		for _, item in ipairs(StoryHelper.gatherCache) do
			local pr = item.prompt
			if pr and pr.Parent and pr.Enabled then
				local skipExp = skipTable and skipTable[pr]
				if not skipExp or now >= skipExp then
					local matched = false
					if not keywords or #keywords == 0 then
						matched = true
					else
						for _, kw in ipairs(keywords) do
							local kl = tostring(kw):lower()
							if item.act:find(kl, 1, true) or item.obj:find(kl, 1, true) or item.gpName:find(kl, 1, true)
								or (kl == "herb" and item.gpName:find("weed", 1, true))
								or (kl == "wood" and item.act:find("bamboo", 1, true))
							then
								matched = true
								break
							end
						end
					end
					if matched then
						local p = getModelPos(pr.Parent) or item.pos
						local d = (p - myPos).Magnitude
						if d < bestDist then
							bestDist = d
							bestPr = pr
							bestPos = p
							bestAct = pr.ActionText
						end
					end
				end
			end
		end
		return bestPr, bestPos, bestAct, bestDist
	end

	local MISSION_KIND_RANK = {
		boss     = 1,
		item     = 2,
		body     = 2,
		ally     = 2,
		help     = 2,
		curse    = 3,
		presence = 4,
		clue     = 5,
		search   = 5,
		seen     = 5,
		onward   = 6,
		exit     = 6,
		talk     = 7,
	}

	local KIND_COLORS = {
		boss   = PAL.Ember,
		curse  = PAL.Curse,
		clue   = PAL.Slate,
		search = PAL.Slate,
		trail  = PAL.Sage,
		item   = PAL.Gold,
		talk   = PAL.Gold,
		offer  = PAL.Bone,
		onward = PAL.Gold,
	}

	local cachedQuestBookRaw = nil
	local cachedQuestBook = nil
	local cachedGuideRaw = nil
	local cachedGuide = nil
	local cachedTrialRaw = nil
	local cachedTrial = nil

	local function getDecodedQuestBook()
		local raw = LocalPlayer:GetAttribute("QuestBook")
		if type(raw) ~= "string" or raw == "" then
			cachedQuestBookRaw, cachedQuestBook = nil, nil
			return nil
		end
		if raw ~= cachedQuestBookRaw then
			cachedQuestBookRaw = raw
			local ok, dec = pcall(HttpService.JSONDecode, HttpService, raw)
			cachedQuestBook = (ok and type(dec) == "table") and dec or nil
		end
		return cachedQuestBook
	end

	local function getDecodedGuideNext()
		local raw = LocalPlayer:GetAttribute("GuideNext")
		if type(raw) ~= "string" or raw == "" then
			cachedGuideRaw, cachedGuide = nil, nil
			return nil
		end
		if raw ~= cachedGuideRaw then
			cachedGuideRaw = raw
			local ok, dec = pcall(HttpService.JSONDecode, HttpService, raw)
			cachedGuide = (ok and type(dec) == "table") and dec or nil
		end
		return cachedGuide
	end

	local function getDecodedGradeTrial()
		local raw = LocalPlayer:GetAttribute("GradeTrial")
		if type(raw) ~= "string" or raw == "" then
			cachedTrialRaw, cachedTrial = nil, nil
			return nil
		end
		if raw ~= cachedTrialRaw then
			cachedTrialRaw = raw
			local ok, dec = pcall(HttpService.JSONDecode, HttpService, raw)
			cachedTrial = (ok and type(dec) == "table") and dec or nil
		end
		return cachedTrial
	end

	local activeQuestPins = {}   -- array of { pos, title, sub, kind, color, isPrimary }
	local activeTrailNodes = {}  -- array of Vector3 for 3D residue path

	-- onlyQuest limits the result to that one entry of the quest book
	local function resolveQuestTargets(myPos, modeOverride, onlyQuest)
		table.clear(activeQuestPins)
		table.clear(activeTrailNodes)

		local mode = modeOverride or S.quest.mode or "Active Quest & Mission"

		if onlyQuest then mode = "Active Quest & Mission" end

		-- 0. Waiting Mission Pickup Car (MissionPickup._cars -> exact Park.Position / PickupZone)
		if not onlyQuest and mode ~= "Nearby Quest Givers" and scene.MissionPickupMod and type(scene.MissionPickupMod._cars) == "table" then
			for _, car in pairs(scene.MissionPickupMod._cars) do
				if type(car) == "table" and car.mine == true and not car.boardAt and not car.leaving and not car.gone then
					local parkPos = (car.pin and typeof(car.pin.base) == "Vector3" and car.pin.base)
						or (car.plan and typeof(car.plan.Park) == "CFrame" and car.plan.Park.Position)
					if parkPos then
						activeQuestPins[#activeQuestPins + 1] = {
							pos       = parkPos,
							title     = "Your Ride",
							sub       = "Step into pickup circle to depart",
							kind      = "onward",
							color     = KIND_COLORS.onward,
							isPrimary = true,
						}
						if mode ~= "All Active Quests" then
							return
						end
					end
				end
			end
		end

		-- 1. Active Mission / Dungeon Targets (MissionMarkers.State().targets — verified v1301 schema)
		if not onlyQuest and mode ~= "Nearby Quest Givers" and scene.MissionMarkersMod and type(scene.MissionMarkersMod.State) == "function" then
			local okSt, st = pcall(scene.MissionMarkersMod.State)
			if okSt and type(st) == "table" and st.on == true and type(st.targets) == "table" then
				local missionCandidates = {}
				for _, t in ipairs(st.targets) do
					if type(t) == "table" and typeof(t.at) == "Vector3" and t.own == true then
						local kind = tostring(t.kind or "onward")
						missionCandidates[#missionCandidates + 1] = {
							pos     = t.at,
							title   = tostring((t.name and t.name ~= "" and t.name) or st.job or "Mission Target"),
							sub     = tostring((t.sub and t.sub ~= "" and t.sub) or kind:gsub("^%l", string.upper)),
							kind    = kind,
							tracked = (t.tracked == true),
							rank    = MISSION_KIND_RANK[kind] or 8,
							dist    = (t.at - myPos).Magnitude,
							color   = KIND_COLORS[kind] or KIND_COLORS.onward,
						}
					end
				end
				table.sort(missionCandidates, function(a, b)
					if a.tracked ~= b.tracked then return a.tracked end
					if a.rank ~= b.rank then return a.rank < b.rank end
					return a.dist < b.dist
				end)
				for i = 1, math.min(#missionCandidates, 4) do
					local c = missionCandidates[i]
					c.isPrimary = (#activeQuestPins == 0 and i == 1)
					activeQuestPins[#activeQuestPins + 1] = c
				end
				if #activeQuestPins > 0 and mode ~= "All Active Quests" then
					return
				end
			end
		end

		-- 1b. Active Clan Work objective / residue trail (PlayerScripts/ClanWork.luau)
		if not onlyQuest and mode ~= "Nearby Quest Givers" and LocalPlayer:GetAttribute("ClanJob") ~= nil then
			local clanExtra = scene.MissionMarkersMod and type(scene.MissionMarkersMod.Extra) == "table" and scene.MissionMarkersMod.Extra["clan_work"] or nil
			local cPos = clanExtra and (getModelPos(clanExtra.model) or (typeof(clanExtra.base) == "Vector3" and clanExtra.base)) or nil
			if not cPos then
				local rawTrail = LocalPlayer:GetAttribute("ClanJobTrail")
				if type(rawTrail) == "string" and rawTrail ~= "" then
					local okT, pts = pcall(HttpService.JSONDecode, HttpService, rawTrail)
					local marks = okT and type(pts) == "table" and pts.marks
					if type(marks) == "table" and #marks > 0 then
						cPos = vecFromArr(marks[#marks])
					end
				end
			end
			if cPos then
				local kind = (clanExtra and tostring(clanExtra.kind or "search")) or "search"
				activeQuestPins[#activeQuestPins + 1] = {
					pos       = cPos,
					title     = tostring((clanExtra and clanExtra.name) or "Clan Work"),
					sub       = tostring((clanExtra and clanExtra.sub) or "Active clan task"),
					kind      = kind,
					color     = KIND_COLORS[kind] or KIND_COLORS.search,
					isPrimary = (#activeQuestPins == 0),
				}
				if mode ~= "All Active Quests" then
					return
				end
			end
		end

		-- 2. Carry Objectives owned by LocalPlayer
		local storyCarry = Workspace:FindFirstChild("StoryCarry")
		if mode ~= "Nearby Quest Givers" and storyCarry then
			for _, ch in ipairs(storyCarry:GetChildren()) do
				if ch:GetAttribute("StoryOwner") == LocalPlayer.UserId then
					local g = ch:GetAttribute("Ground")
					local cPos = (typeof(g) == "Vector3" and g) or getModelPos(ch)
					if cPos then
						activeQuestPins[#activeQuestPins + 1] = {
							pos       = cPos,
							title     = "Quest Item",
							sub       = "Pick up & carry objective",
							kind      = "item",
							color     = KIND_COLORS.item,
							isPrimary = (#activeQuestPins == 0),
						}
					end
				end
			end
		end

		local book = getDecodedQuestBook()
		local trackedId = tostring(LocalPlayer:GetAttribute("Quest") or (book and book.t) or "")

		-- 3. Nearby Quest Givers Mode
		if mode == "Nearby Quest Givers" then
			local offers = {}
			if book and type(book.o) == "table" then
				for _, pid in ipairs(book.o) do
					local mdl = findStoryPersonModel(tostring(pid))
					local pos = getModelPos(mdl)
					if pos then
						local pInfo = scene.StoryMod and scene.StoryMod.People and scene.StoryMod.People[pid]
						offers[#offers + 1] = {
							pos   = pos,
							title = tostring((pInfo and pInfo.Name) or pid),
							sub   = "Available Quest",
							kind  = "offer",
							dist  = (pos - myPos).Magnitude,
							color = KIND_COLORS.offer,
						}
					end
				end
			end
			local gn = getDecodedGuideNext()
			for _, g in ipairs(gn or {}) do
				local gid = tostring(g.Id or "")
				if gid:sub(1, 11) == "questoffer_" or gid:sub(1, 9) == "questfar_" then
					local pPos = vecFromArr(g.Pin)
					if pPos then
						offers[#offers + 1] = {
							pos   = pPos,
							title = tostring(g.PinName or g.Text or "Quest Giver"),
							sub   = tostring(g.Sub or "Available Quest"),
							kind  = "offer",
							dist  = (pPos - myPos).Magnitude,
							color = KIND_COLORS.offer,
						}
					end
				end
			end
			table.sort(offers, function(a, b) return a.dist < b.dist end)
			for i = 1, math.min(#offers, 5) do
				offers[i].isPrimary = (i == 1)
				activeQuestPins[#activeQuestPins + 1] = offers[i]
			end
			return
		end

		-- 4. Accepted Quests from QuestBook (Direct Pins, Residue Trails, Search Props, Spawns, Kagemura)
		if book and type(book.q) == "table" then
			local orderedQuests = {}
			for _, q in ipairs(book.q) do
				if type(q) == "table" and (not onlyQuest or q.id == onlyQuest) then
					local isTracked = (tostring(q.id or "") == trackedId)
					if mode ~= "Tracked Quest Only" or isTracked or trackedId == "" then
						orderedQuests[#orderedQuests + 1] = { q = q, tracked = isTracked }
					end
				end
			end
			table.sort(orderedQuests, function(a, b)
				if a.tracked ~= b.tracked then return a.tracked end
				return false
			end)

			for idx, entry in ipairs(orderedQuests) do
				local q = entry.q
				local qTitle = tostring(q.ti or "Quest")
				local stepText = ""
				if type(q.rows) == "table" then
					for _, r in ipairs(q.rows) do
						if type(r) == "table" and not r.Done and type(r.Text) == "string" and r.Text ~= "" then
							stepText = r.Text
							break
						end
					end
				end
				if stepText == "" then
					stepText = tostring((type(q.p) == "table" and q.p.n) or q.w or q.li or "Objective")
				end

				local resolvedPos = nil
				local resolvedKind = tostring(q.k or "onward")
				local resolvedSub = stepText
				local resolvedPersonId = (type(q.p) == "table" and type(q.p.m) == "string") and q.p.m or nil
				local resolvedGatherPrompt = nil
				local qDef = scene.StoryMod and scene.StoryMod.Quests and scene.StoryMod.Quests[q.id] or nil
				local giverId = (qDef and type(qDef.Giver) == "string") and qDef.Giver or nil

				-- A. Residue / Footprint Trail Quest (q.tr)
				if type(q.tr) == "table" and #q.tr > 0 then
					local pts = {}
					for _, node in ipairs(q.tr) do
						local v = vecFromArr(node)
						if v then pts[#pts + 1] = v end
					end
					if #pts > 0 then
						local closestIdx, closestDist = 1, math.huge
						for i, pt in ipairs(pts) do
							local d = (pt - myPos).Magnitude
							if d < closestDist then
								closestDist = d
								closestIdx = i
							end
						end
						local targetIdx
						if closestDist > 55 and closestIdx == 1 then
							targetIdx = 1
						elseif closestDist <= 18 then
							targetIdx = math.min(#pts, closestIdx + 2)
						else
							targetIdx = math.min(#pts, closestIdx + 1)
						end
						resolvedPos = pts[targetIdx]
						resolvedKind = "trail"
						resolvedSub = ("%s (Trail %d/%d)"):format(stepText, targetIdx, #pts)

						if #activeQuestPins == 0 and S.quest.showTrail then
							local startNode = math.max(1, targetIdx - 1)
							for i = startNode, math.min(#pts, startNode + 18) do
								activeTrailNodes[#activeTrailNodes + 1] = pts[i]
							end
							if pts[#pts] and activeTrailNodes[#activeTrailNodes] ~= pts[#pts] then
								activeTrailNodes[#activeTrailNodes + 1] = pts[#pts]
							end
						end
					end
				end

				-- B. Direct Pin / NPC (q.p) — preserves semantic step kind (veil, lower, hold, curse, lurk, talk, report, go, stay, boss, take)
				if not resolvedPos and type(q.p) == "table" then
					local npcPos = resolvedPersonId and StoryHelper.personPos(resolvedPersonId) or nil
					resolvedPos = npcPos or vecFromArr(q.p.a)
					local stepK = tostring(q.k or "")
					if stepK ~= "" then
						resolvedKind = stepK
					else
						resolvedKind = tostring(q.p.k or "onward")
					end
					if type(q.p.n) == "string" and q.p.n ~= "" then
						resolvedSub = q.p.n
					end
				end

				-- C. Search Prop (q.pr)
				if not resolvedPos and type(q.pr) == "table" then
					resolvedPos = vecFromArr(q.pr.a)
					resolvedKind = "search"
					resolvedSub = tostring(q.pr.pt or "Search area") .. " · " .. stepText
				end

				-- D. Spawned Encounter / People (q.sp)
				if not resolvedPos and type(q.sp) == "table" then
					resolvedPos = vecFromArr(q.sp.a)
					resolvedKind = (q.k == "curse" or q.k == "lurk" or q.k == "hold" or q.k == "boss") and q.k or "talk"
				end

				-- E. Kagemura Black Market objective (q.kg)
				if not resolvedPos and q.kg == true then
					resolvedPos = StoryHelper.personPos("kagemura")
					resolvedPersonId = "kagemura"
					resolvedKind = "talk"
					resolvedSub = "Talk to Kagemura (Black Market)"
				end

				-- F. Gather / Bring Material Quests (Short on Stock: Mushrooms/Herbs, Wood, Bamboo, Stone, Ice)
				if not resolvedPos and (q.k == "bring" or q.s == "gather") then
					local needWords = {}
					local progressParts = {}
					local allRowsDone = true
					if type(q.rows) == "table" and #q.rows > 0 then
						for _, r in ipairs(q.rows) do
							if type(r) == "table" and not r.Done then
								allRowsDone = false
								local rt = tostring(r.Text or ""):lower()
								if rt:find("mushroom", 1, true) then needWords[#needWords + 1] = "mushroom" end
								if rt:find("herb", 1, true) then needWords[#needWords + 1] = "herb" end
								if rt:find("bamboo", 1, true) then needWords[#needWords + 1] = "bamboo" end
								if rt:find("stone", 1, true) or rt:find("rock", 1, true) then needWords[#needWords + 1] = "stone" end
								if rt:find("ice", 1, true) then needWords[#needWords + 1] = "ice" end
								if rt:find("wood", 1, true) then needWords[#needWords + 1] = "wood" end
								progressParts[#progressParts + 1] = ("%s %d/%d"):format(tostring(r.Text or "Item"), tonumber(r.Count) or 0, tonumber(r.Of) or 1)
							end
						end
					end
					if not allRowsDone then
						local gPr, gPos, gAct = StoryHelper.findNearestGather(needWords, myPos, nil)
						if gPr and gPos then
							resolvedPos = gPos
							resolvedKind = "gather"
							resolvedGatherPrompt = gPr
							resolvedSub = (gAct and gAct ~= "" and gAct or "Gather") .. " · " .. table.concat(progressParts, ", ")
						else
							resolvedPos = StoryHelper.regionAnchor(q.w) or (giverId and StoryHelper.personPos(giverId))
							resolvedKind = "gather_stream"
							resolvedSub = "Go to " .. tostring(q.w or "woods") .. " · " .. table.concat(progressParts, ", ")
						end
					elseif giverId then
						resolvedPos = StoryHelper.personPos(giverId)
						resolvedPersonId = giverId
						resolvedKind = "report"
						resolvedSub = "Return to " .. tostring((scene.StoryMod and scene.StoryMod.People and scene.StoryMod.People[giverId] and scene.StoryMod.People[giverId].Name) or giverId)
					end
				end

				-- G. Fallback for Talk / Report / Hunt / Raid / Go / Stay / Curse without inline coordinates
				if not resolvedPos then
					if q.k == "raid" then
						resolvedPos = myPos
						resolvedKind = "raid"
						resolvedSub = stepText
					elseif (q.k == "report" or q.k == "talk") and giverId then
						resolvedPos = StoryHelper.personPos(giverId)
						resolvedPersonId = giverId
						resolvedKind = tostring(q.k)
					else
						resolvedPos = StoryHelper.regionAnchor(q.w) or (giverId and StoryHelper.personPos(giverId))
					end
				end

				if resolvedPos then
					activeQuestPins[#activeQuestPins + 1] = {
						pos          = resolvedPos,
						title        = qTitle,
						sub          = resolvedSub,
						kind         = resolvedKind,
						color        = KIND_COLORS[resolvedKind] or KIND_COLORS.onward,
						isPrimary    = (#activeQuestPins == 0),
						qData        = q,
						personId     = resolvedPersonId or giverId,
						gatherPrompt = resolvedGatherPrompt,
					}
					if mode ~= "All Active Quests" then
						return
					end
				end
			end
		end

		if onlyQuest or (#activeQuestPins > 0 and mode ~= "All Active Quests") then
			return
		end

		-- 5. Fallback / Guide Objectives (GradeTrial, GuideNext & MissionMarkers.Extra: Vouch, Gojo, Shrine, SensePlace)
		if mode ~= "Tracked Quest Only" then
			local trial = (LocalPlayer:GetAttribute("MissionCover") ~= true) and getDecodedGradeTrial() or nil
			if trial and type(trial.Pin) == "table" and #trial.Pin == 3 then
				local tPos = vecFromArr(trial.Pin)
				if tPos then
					local kind = type(trial.PinKind) == "string" and trial.PinKind or "search"
					activeQuestPins[#activeQuestPins + 1] = {
						pos       = tPos,
						title     = type(trial.PinName) == "string" and trial.PinName or "Grade Promotion Trial",
						sub       = type(trial.PinSub) == "string" and trial.PinSub or "Complete your next Grade trial",
						kind      = kind,
						color     = KIND_COLORS[kind] or KIND_COLORS.onward,
						isPrimary = (#activeQuestPins == 0),
					}
					if mode ~= "All Active Quests" then
						return
					end
				end
			end

			local gn = getDecodedGuideNext()
			for _, g in ipairs(gn or {}) do
				if type(g) == "table" then
					local gid = tostring(g.Id or "")
					local isOffer = (gid:sub(1, 11) == "questoffer_" or gid:sub(1, 9) == "questfar_")
					if not isOffer then
						local pPos = nil
						if type(g.PinModel) == "string" then
							if g.PinModel == "gojo" then
								pPos = getModelPos(findStoryPersonModel("gojo"))
							elseif g.PinModel:sub(1, 7) == "kaisen:" then
								pPos = getModelPos(findKaisenById(g.PinModel:sub(8)))
							end
						end
						if not pPos and type(g.SensePlace) == "string" then
							local titan = ReplicatedStorage:FindFirstChild("Titan")
							local neg = titan and titan:FindFirstChild("NegativityState")
							local pl = neg and neg:FindFirstChild(g.SensePlace)
							local anc = pl and pl:GetAttribute("Anchor")
							if typeof(anc) == "Vector3" then pPos = anc end
						end
						if not pPos then
							pPos = vecFromArr(g.Pin)
						end
						if pPos then
							local kind = tostring(g.PinKind or "onward")
							activeQuestPins[#activeQuestPins + 1] = {
								pos       = pPos,
								title     = tostring(g.PinName or g.Text or "Next Objective"),
								sub       = tostring(g.Sub or ""),
								kind      = kind,
								color     = KIND_COLORS[kind] or KIND_COLORS.onward,
								isPrimary = (#activeQuestPins == 0),
							}
							if mode ~= "All Active Quests" then
								return
							end
						end
					end
				end
			end

			if #activeQuestPins == 0 and scene.MissionMarkersMod and type(scene.MissionMarkersMod.Extra) == "table" then
				for k, ex in pairs(scene.MissionMarkersMod.Extra) do
					if type(ex) == "table" and not tostring(k):find("offer", 1, true) then
						local pPos = getModelPos(ex.model) or (typeof(ex.base) == "Vector3" and ex.base) or (typeof(ex.anchor) == "Vector3" and ex.anchor)
						if pPos then
							local kind = tostring(ex.kind or "onward")
							activeQuestPins[#activeQuestPins + 1] = {
								pos       = pPos,
								title     = tostring(ex.name or "Objective"),
								sub       = tostring(ex.sub or ""),
								kind      = kind,
								color     = KIND_COLORS[kind] or KIND_COLORS.onward,
								isPrimary = true,
							}
							break
						end
					end
				end
			end
		end
	end

	-- Quest Arrow UI & 3D World Beacon Adornments (Native CALAMITY MissionMarkers.Art + Sarpanch)
	-- set later: scene.questGui, scene.arrowRoot, scene.arrowChevronL, scene.arrowChevronR, scene.arrowTail, scene.arrowCard, scene.arrowRule, scene.arrowTitle, scene.arrowSub
	local questPinCards = {}
	scene.questWorldFolder = nil
	scene.beaconAdorn = nil
	scene.beaconRingAdorn = nil
	local trailAdorns = {}

	local function ensureQuestOverlay()
		ctx.elevateThread()
		if scene.questGui and scene.questGui.Parent then
			if not scene.questWorldFolder or not scene.questWorldFolder.Parent then
				scene.questWorldFolder = Instance.new("Folder")
				scene.questWorldFolder.Name = "CalamityQuestWorld"
				scene.questWorldFolder:SetAttribute("FluffyOwner", "Calamity")
				scene.questWorldFolder.Parent = ctx.get3dOverlayParent()
			end
			return
		end
		local parent = ctx.getOverlayParent()

		scene.questGui = Instance.new("ScreenGui")
		scene.questGui.Name = "CalamityQuestOverlay"
		scene.questGui.ResetOnSpawn = false
		scene.questGui.IgnoreGuiInset = true
		scene.questGui.DisplayOrder = 145
		scene.questGui:SetAttribute("FluffyOwner", "Calamity")
		scene.questGui.Parent = parent

		-- Razor-sharp 0px tactical directional reticle (no rounded capsule bars)
		scene.arrowRoot = Instance.new("Frame")
		scene.arrowRoot.Name = "CompassArrow"
		scene.arrowRoot.Size = UDim2.fromOffset(32, 32)
		scene.arrowRoot.AnchorPoint = Vector2.new(0.5, 0.5)
		scene.arrowRoot.BackgroundTransparency = 1
		scene.arrowRoot.Visible = false
		scene.arrowRoot.ZIndex = 10
		scene.arrowRoot.Parent = scene.questGui

		scene.arrowChevronL = Instance.new("Frame")
		scene.arrowChevronL.Size = UDim2.fromOffset(2, 14)
		scene.arrowChevronL.AnchorPoint = Vector2.new(0.5, 0.5)
		scene.arrowChevronL.Position = UDim2.fromOffset(12, 12)
		scene.arrowChevronL.Rotation = 32
		scene.arrowChevronL.BackgroundColor3 = PAL.Gold
		scene.arrowChevronL.BorderSizePixel = 0
		scene.arrowChevronL.ZIndex = 12
		scene.arrowChevronL.Parent = scene.arrowRoot
		local stL = Instance.new("UIStroke", scene.arrowChevronL)
		stL.Color = PAL.Ink
		stL.Thickness = 1.4
		stL.LineJoinMode = Enum.LineJoinMode.Miter

		scene.arrowChevronR = Instance.new("Frame")
		scene.arrowChevronR.Size = UDim2.fromOffset(2, 14)
		scene.arrowChevronR.AnchorPoint = Vector2.new(0.5, 0.5)
		scene.arrowChevronR.Position = UDim2.fromOffset(20, 12)
		scene.arrowChevronR.Rotation = -32
		scene.arrowChevronR.BackgroundColor3 = PAL.Gold
		scene.arrowChevronR.BorderSizePixel = 0
		scene.arrowChevronR.ZIndex = 12
		scene.arrowChevronR.Parent = scene.arrowRoot
		local stR = Instance.new("UIStroke", scene.arrowChevronR)
		stR.Color = PAL.Ink
		stR.Thickness = 1.4
		stR.LineJoinMode = Enum.LineJoinMode.Miter

		scene.arrowTail = Instance.new("Frame")
		scene.arrowTail.Size = UDim2.fromOffset(4, 4)
		scene.arrowTail.AnchorPoint = Vector2.new(0.5, 0.5)
		scene.arrowTail.Position = UDim2.fromOffset(16, 18)
		scene.arrowTail.Rotation = 45
		scene.arrowTail.BackgroundColor3 = PAL.Bone
		scene.arrowTail.BorderSizePixel = 0
		scene.arrowTail.ZIndex = 11
		scene.arrowTail.Parent = scene.arrowRoot
		local stT = Instance.new("UIStroke", scene.arrowTail)
		stT.Color = PAL.Ink
		stT.Thickness = 1.2
		stT.LineJoinMode = Enum.LineJoinMode.Miter

		-- Minimalist flat readout plate with 2px left rule (0px corners, Sarpanch font)
		scene.arrowCard = Instance.new("Frame")
		scene.arrowCard.Name = "QuestReadout"
		scene.arrowCard.Size = UDim2.fromOffset(224, 36)
		scene.arrowCard.AnchorPoint = Vector2.new(0.5, 0.5)
		scene.arrowCard.BackgroundColor3 = PAL.Ink
		scene.arrowCard.BackgroundTransparency = 0.28
		scene.arrowCard.BorderSizePixel = 0
		scene.arrowCard.Visible = false
		scene.arrowCard.ZIndex = 10
		scene.arrowCard.Parent = scene.questGui

		local cardEdge = Instance.new("UIStroke", scene.arrowCard)
		cardEdge.Color = PAL.Line
		cardEdge.Thickness = 1
		cardEdge.Transparency = 0.68
		cardEdge.LineJoinMode = Enum.LineJoinMode.Miter

		scene.arrowRule = Instance.new("Frame")
		scene.arrowRule.Name = "LeftRule"
		scene.arrowRule.Size = UDim2.new(0, 2, 1, 0)
		scene.arrowRule.BackgroundColor3 = PAL.Gold
		scene.arrowRule.BorderSizePixel = 0
		scene.arrowRule.ZIndex = 11
		scene.arrowRule.Parent = scene.arrowCard

		scene.arrowTitle = Instance.new("TextLabel")
		scene.arrowTitle.BackgroundTransparency = 1
		scene.arrowTitle.Position = UDim2.fromOffset(9, 2)
		scene.arrowTitle.Size = UDim2.new(1, -14, 0, 16)
		scene.arrowTitle.FontFace = FONT_BOLD
		scene.arrowTitle.TextSize = 12
		scene.arrowTitle.TextColor3 = PAL.Bone
		scene.arrowTitle.TextXAlignment = Enum.TextXAlignment.Left
		scene.arrowTitle.TextTruncate = Enum.TextTruncate.AtEnd
		scene.arrowTitle.ZIndex = 11
		scene.arrowTitle.Parent = scene.arrowCard
		addInkStroke(scene.arrowTitle, 1.5, 0.1)

		scene.arrowSub = Instance.new("TextLabel")
		scene.arrowSub.BackgroundTransparency = 1
		scene.arrowSub.Position = UDim2.fromOffset(9, 18)
		scene.arrowSub.Size = UDim2.new(1, -14, 0, 14)
		scene.arrowSub.FontFace = FONT_SEMI
		scene.arrowSub.TextSize = 11
		scene.arrowSub.TextColor3 = PAL.Dim
		scene.arrowSub.TextXAlignment = Enum.TextXAlignment.Left
		scene.arrowSub.TextTruncate = Enum.TextTruncate.AtEnd
		scene.arrowSub.ZIndex = 11
		scene.arrowSub.Parent = scene.arrowCard
		addInkStroke(scene.arrowSub, 1.3, 0.15)

		scene.questWorldFolder = Instance.new("Folder")
		scene.questWorldFolder.Name = "CalamityQuestWorld"
		scene.questWorldFolder:SetAttribute("FluffyOwner", "Calamity")
		scene.questWorldFolder.Parent = ctx.get3dOverlayParent()
	end

	local function getQuestPinCard(idx)
		local slot = questPinCards[idx]
		if slot and slot.root and slot.root.Parent then return slot end

		local root = Instance.new("Frame")
		root.Name = "WorldPin" .. idx
		root.Size = UDim2.fromOffset(210, 62)
		root.AnchorPoint = Vector2.new(0.5, 1)
		root.BackgroundTransparency = 1
		root.Visible = false
		root.ZIndex = 8
		root.Parent = scene.questGui

		-- Native CALAMITY pixel-art pin frame & icon from MissionMarkers/Art.luau
		local pinImg = Instance.new("ImageLabel")
		pinImg.Name = "PinFrame"
		pinImg.BackgroundTransparency = 1
		pinImg.AnchorPoint = Vector2.new(0.5, 1)
		pinImg.Position = UDim2.new(0.5, 0, 1, 0)
		pinImg.Size = UDim2.fromOffset(30, 30)
		applyMarkerRect(pinImg, "pin_lit")
		pinImg.ZIndex = 9
		pinImg.Parent = root

		local icoImg = Instance.new("ImageLabel")
		icoImg.Name = "PinIcon"
		icoImg.BackgroundTransparency = 1
		icoImg.AnchorPoint = Vector2.new(0.5, 0.5)
		icoImg.Position = UDim2.fromScale(0.5, 0.46)
		icoImg.Size = UDim2.fromOffset(16, 16)
		applyMarkerRect(icoImg, "ico_onward")
		icoImg.ZIndex = 10
		icoImg.Parent = pinImg

		local elevImg = Instance.new("ImageLabel")
		elevImg.Name = "ElevSprite"
		elevImg.BackgroundTransparency = 1
		elevImg.AnchorPoint = Vector2.new(0, 0.5)
		elevImg.Position = UDim2.new(1, 3, 0.45, 0)
		elevImg.Size = UDim2.fromOffset(9, 8)
		applyMarkerRect(elevImg, "up")
		elevImg.Visible = false
		elevImg.ZIndex = 10
		elevImg.Parent = pinImg

		local title = Instance.new("TextLabel")
		title.BackgroundTransparency = 1
		title.Position = UDim2.fromOffset(0, 0)
		title.Size = UDim2.new(1, 0, 0, 16)
		title.FontFace = FONT_BOLD
		title.TextSize = 12
		title.TextColor3 = PAL.Bone
		title.ZIndex = 9
		title.Parent = root
		addInkStroke(title, 1.6, 0.08)

		local sub = Instance.new("TextLabel")
		sub.BackgroundTransparency = 1
		sub.Position = UDim2.fromOffset(0, 15)
		sub.Size = UDim2.new(1, 0, 0, 14)
		sub.FontFace = FONT_SEMI
		sub.TextSize = 11
		sub.TextColor3 = PAL.Dim
		sub.ZIndex = 9
		sub.Parent = root
		addInkStroke(sub, 1.4, 0.12)

		slot = { root = root, pinImg = pinImg, icoImg = icoImg, elevImg = elevImg, title = title, sub = sub }
		questPinCards[idx] = slot
		return slot
	end

	local function hideAllQuestVisuals()
		if scene.arrowRoot then scene.arrowRoot.Visible = false end
		if scene.arrowCard then scene.arrowCard.Visible = false end
		for _, s in ipairs(questPinCards) do
			if s.root then s.root.Visible = false end
		end
		if scene.beaconAdorn then scene.beaconAdorn.Visible = false end
		if scene.beaconRingAdorn then scene.beaconRingAdorn.Visible = false end
		for _, a in ipairs(trailAdorns) do
			if a then a.Visible = false end
		end
	end

	scene.formatWeapon = formatWeapon
	scene.getModelPos = getModelPos
	scene.findStoryPersonModel = findStoryPersonModel
	scene.StoryHelper = StoryHelper
	scene.getDecodedQuestBook = getDecodedQuestBook
	scene.activeQuestPins = activeQuestPins
	scene.activeTrailNodes = activeTrailNodes
	scene.resolveQuestTargets = resolveQuestTargets
	scene.questPinCards = questPinCards
	scene.trailAdorns = trailAdorns
	scene.ensureQuestOverlay = ensureQuestOverlay
	scene.getQuestPinCard = getQuestPinCard
	scene.hideAllQuestVisuals = hideAllQuestVisuals
end
