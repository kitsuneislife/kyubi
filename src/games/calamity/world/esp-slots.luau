-- Finds the ESP targets and pools their labels.
return function(ctx)
	local scene = ctx.scene
	local Players = game:GetService("Players")
	local Workspace = game:GetService("Workspace")
	local CollectionService = game:GetService("CollectionService")
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S
	local regCleanup = ctx.regCleanup
	local Movement = scene.Movement
	local GameAdapter = ctx.GameAdapter
	local FONT_BOLD = scene.FONT_BOLD
	local FONT_SEMI = scene.FONT_SEMI
	local PAL = scene.PAL
	local addInkStroke = scene.addInkStroke
	local formatWeapon = scene.formatWeapon
	local getModelPos = scene.getModelPos
	local hideAllQuestVisuals = scene.hideAllQuestVisuals
	local KAISEN_GRADES = scene.KAISEN_GRADES
	local formatShortGrade = scene.formatShortGrade
	local restoreCharacterCollision = scene.restoreCharacterCollision
	local restoreWorldVisuals = scene.restoreWorldVisuals

	-- ========================================================================
	-- 5. TACTICAL CALAMITY-NATIVE 2D L-BRACKET + CHAMS ESP (ZERO AI CLUTTER)
	-- ========================================================================
	scene.espGui = nil
	local chamsFolder = nil
	local espSlots = {}       -- pooled 2D viewport HUD slots
	local chamsPool = {}      -- pooled Highlight instances in CoreGui
	local trackedTargets = {} -- refreshed at 4 Hz

	local ESP_COLORS = {
		player   = PAL.Bone,
		boss     = PAL.Ember,
		sorcerer = PAL.Slate,
		curse    = PAL.Curse,
		npc      = PAL.Gold,
		loot     = PAL.Sage,
		drop     = PAL.Gold,
		shrine   = PAL.Slate,
	}

	local function ensureEspOverlay()
		ctx.elevateThread()
		if not chamsFolder or not chamsFolder.Parent then
			chamsFolder = Instance.new("Folder")
			chamsFolder.Name = "CalamityChamsFolder"
			chamsFolder:SetAttribute("FluffyOwner", "Calamity")
			chamsFolder.Parent = ctx.get3dOverlayParent()
		end
		if scene.espGui and scene.espGui.Parent then return end
		scene.espGui = Instance.new("ScreenGui")
		scene.espGui.Name = "CalamityEspOverlay"
		scene.espGui.ResetOnSpawn = false
		scene.espGui.IgnoreGuiInset = true
		scene.espGui.DisplayOrder = 140
		scene.espGui:SetAttribute("FluffyOwner", "Calamity")
		scene.espGui.Parent = ctx.getOverlayParent()
	end

	local CORNER_SIGNS = {
		{ ax = 0, ay = 0, px = 0, py = 0 }, -- Top-Left
		{ ax = 1, ay = 0, px = 1, py = 0 }, -- Top-Right
		{ ax = 0, ay = 1, px = 0, py = 1 }, -- Bottom-Left
		{ ax = 1, ay = 1, px = 1, py = 1 }, -- Bottom-Right
	}

	local function getEspSlot(idx)
		local slot = espSlots[idx]
		if slot and slot.holder and slot.holder.Parent then return slot end

		local holder = Instance.new("Frame")
		holder.Name = "EspSlot" .. idx
		holder.BackgroundTransparency = 1
		holder.Visible = false
		holder.ZIndex = 4
		holder.Parent = scene.espGui

		-- 4 sharp L-shaped corner brackets (MomentumQTE tactical style, 0px corners)
		local box = Instance.new("Frame")
		box.Name = "CornerFrame"
		box.Size = UDim2.fromScale(1, 1)
		box.BackgroundTransparency = 1
		box.BorderSizePixel = 0
		box.ZIndex = 5
		box.Parent = holder

		local corners = {}
		for ci, cs in ipairs(CORNER_SIGNS) do
			local hArm = Instance.new("Frame")
			hArm.Name = "H" .. ci
			hArm.AnchorPoint = Vector2.new(cs.ax, cs.ay)
			hArm.Position = UDim2.fromScale(cs.px, cs.py)
			hArm.Size = UDim2.fromOffset(9, 2)
			hArm.BackgroundColor3 = PAL.Bone
			hArm.BorderSizePixel = 0
			hArm.ZIndex = 6
			hArm.Parent = box
			local hSt = Instance.new("UIStroke", hArm)
			hSt.Color = PAL.Ink
			hSt.Thickness = 1
			hSt.LineJoinMode = Enum.LineJoinMode.Miter

			local vArm = Instance.new("Frame")
			vArm.Name = "V" .. ci
			vArm.AnchorPoint = Vector2.new(cs.ax, cs.ay)
			vArm.Position = UDim2.fromScale(cs.px, cs.py)
			vArm.Size = UDim2.fromOffset(2, 9)
			vArm.BackgroundColor3 = PAL.Bone
			vArm.BorderSizePixel = 0
			vArm.ZIndex = 6
			vArm.Parent = box
			local vSt = Instance.new("UIStroke", vArm)
			vSt.Color = PAL.Ink
			vSt.Thickness = 1
			vSt.LineJoinMode = Enum.LineJoinMode.Miter

			corners[ci] = { h = hArm, v = vArm }
		end

		-- Sharp rotated 0px diamond tick for point items (Loot, Drops, Shrines)
		local pointTick = Instance.new("Frame")
		pointTick.Name = "PointTick"
		pointTick.AnchorPoint = Vector2.new(0.5, 0.5)
		pointTick.Position = UDim2.fromScale(0.5, 0.5)
		pointTick.Size = UDim2.fromOffset(7, 7)
		pointTick.Rotation = 45
		pointTick.BackgroundColor3 = PAL.Gold
		pointTick.BorderSizePixel = 0
		pointTick.Visible = false
		pointTick.ZIndex = 6
		pointTick.Parent = holder
		local ptSt = Instance.new("UIStroke", pointTick)
		ptSt.Color = PAL.Ink
		ptSt.Thickness = 1.4
		ptSt.LineJoinMode = Enum.LineJoinMode.Miter

		-- Vertical HP Micro-Bar (BossBar bone-white/gold/ember palette, 1px ink rim)
		local hpBg = Instance.new("Frame")
		hpBg.Size = UDim2.new(0, 2, 1, 0)
		hpBg.Position = UDim2.fromOffset(-6, 0)
		hpBg.BackgroundColor3 = PAL.Ink
		hpBg.BackgroundTransparency = 0.15
		hpBg.BorderSizePixel = 0
		hpBg.ZIndex = 5
		hpBg.Parent = holder
		local hpSt = Instance.new("UIStroke", hpBg)
		hpSt.Color = PAL.Ink
		hpSt.Thickness = 1

		local hpFill = Instance.new("Frame")
		hpFill.AnchorPoint = Vector2.new(0, 1)
		hpFill.Position = UDim2.fromScale(0, 1)
		hpFill.Size = UDim2.fromScale(1, 1)
		hpFill.BackgroundColor3 = PAL.Bone
		hpFill.BorderSizePixel = 0
		hpFill.ZIndex = 6
		hpFill.Parent = hpBg

		-- Horizontal Posture Micro-Bar (below frame)
		local posBg = Instance.new("Frame")
		posBg.Size = UDim2.new(1, 0, 0, 2)
		posBg.Position = UDim2.new(0, 0, 1, 3)
		posBg.BackgroundColor3 = PAL.Ink
		posBg.BackgroundTransparency = 0.15
		posBg.BorderSizePixel = 0
		posBg.ZIndex = 5
		posBg.Parent = holder
		local posSt = Instance.new("UIStroke", posBg)
		posSt.Color = PAL.Ink
		posSt.Thickness = 1

		local posFill = Instance.new("Frame")
		posFill.Size = UDim2.fromScale(0, 1)
		posFill.BackgroundColor3 = PAL.Slate
		posFill.BorderSizePixel = 0
		posFill.ZIndex = 6
		posFill.Parent = posBg

		-- Top Name + Distance + Tactical Tag Label (Sarpanch Bold)
		local topLbl = Instance.new("TextLabel")
		topLbl.BackgroundTransparency = 1
		topLbl.AnchorPoint = Vector2.new(0.5, 1)
		topLbl.Position = UDim2.new(0.5, 0, 0, -4)
		topLbl.Size = UDim2.fromOffset(250, 15)
		topLbl.FontFace = FONT_BOLD
		topLbl.TextSize = 12
		topLbl.TextColor3 = PAL.Bone
		topLbl.ZIndex = 7
		topLbl.Parent = holder
		addInkStroke(topLbl, 1.6, 0.08)

		-- Bottom Weapon / Metadata Sub-Readout Label (Sarpanch SemiBold)
		local botLbl = Instance.new("TextLabel")
		botLbl.BackgroundTransparency = 1
		botLbl.AnchorPoint = Vector2.new(0.5, 0)
		botLbl.Position = UDim2.new(0.5, 0, 1, 6)
		botLbl.Size = UDim2.fromOffset(300, 13)
		botLbl.FontFace = FONT_SEMI
		botLbl.TextSize = 11
		botLbl.TextColor3 = PAL.Dim
		botLbl.ZIndex = 7
		botLbl.Parent = holder
		addInkStroke(botLbl, 1.4, 0.12)

		slot = {
			holder    = holder,
			box       = box,
			corners   = corners,
			pointTick = pointTick,
			hpBg      = hpBg,
			hpFill    = hpFill,
			posBg     = posBg,
			posFill   = posFill,
			topLbl    = topLbl,
			botLbl    = botLbl,
		}
		espSlots[idx] = slot
		return slot
	end

	local function getChamSlot(idx)
		ctx.elevateThread()
		local hl = chamsPool[idx]
		if hl and hl.Parent then return hl end
		if not chamsFolder or not chamsFolder.Parent then
			chamsFolder = Instance.new("Folder")
			chamsFolder.Name = "CalamityChamsFolder"
			chamsFolder:SetAttribute("FluffyOwner", "Calamity")
			chamsFolder.Parent = ctx.get3dOverlayParent()
		end
		hl = Instance.new("Highlight")
		hl.Name = "EspCham" .. idx
		hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		hl.FillTransparency = 0.74
		hl.OutlineTransparency = 0.20
		hl.Enabled = false
		hl.Parent = chamsFolder
		chamsPool[idx] = hl
		return hl
	end

	local function hideAllEspVisuals()
		for _, s in ipairs(espSlots) do
			if s.holder then s.holder.Visible = false end
		end
		for _, hl in ipairs(chamsPool) do
			if hl then
				hl.Enabled = false
				hl.Adornee = nil
			end
		end
	end

	regCleanup(function()
		ctx.elevateThread()
		Movement.stopTween("Unloaded")
		restoreCharacterCollision()
		restoreWorldVisuals()
		hideAllQuestVisuals()
		hideAllEspVisuals()
		-- pairs, not ipairs: any of these may not exist yet, and ipairs stops at the first nil.
		for _, g in pairs({ scene.cursorGui, scene.hudGui, scene.questGui, scene.questWorldFolder, scene.espGui, chamsFolder }) do
			pcall(function() g:Destroy() end)
		end
		scene.cursorGui, scene.hudGui, scene.questGui, scene.questWorldFolder, scene.espGui, chamsFolder = nil, nil, nil, nil, nil, nil
	end)

	local function myMissionRunId()
		local mw = LocalPlayer:GetAttribute("MissionWith")
		return (type(mw) == "number") and mw or LocalPlayer.UserId
	end

	local function scanEspWorld(myChar, myPos)
		table.clear(trackedTargets)
		local maxDist = tonumber(S.esp.maxDistance) or 650
		local seenModels = {}

		local function considerModel(model)
			if not model or model == myChar or seenModels[model] or not model:IsA("Model") then return end
			seenModels[model] = true
			local hrp = GameAdapter.getModelRoot(model)
			local hum = model:FindFirstChildOfClass("Humanoid")
			local maxHp = hum and hum.MaxHealth or tonumber(model:GetAttribute("MaxHealth"))
			local curHp = hum and hum.Health or tonumber(model:GetAttribute("Health"))
			if not hrp then return end
			if hum and hum.Health <= 0 then return end
			if not hum and (not curHp or curHp <= 0) and not CollectionService:HasTag(model, "Boss") then return end

			local dist = (hrp.Position - myPos).Magnitude
			if dist > maxDist then return end

			local ownerId = model:GetAttribute("SummonOf") or model:GetAttribute("OwnerId") or model:GetAttribute("OwnerUserId")
			if ownerId == LocalPlayer.UserId then return end

			local plr = Players:GetPlayerFromCharacter(model)
			local kGradeIdx = tonumber(model:GetAttribute("KaisenGrade"))
			local isBoss = (not plr) and (
				CollectionService:HasTag(model, "Boss")
				or model:GetAttribute("Boss") ~= nil
				or model:GetAttribute("BossId") ~= nil
				or model:GetAttribute("ChallengeBoss") ~= nil
				or model:GetAttribute("Mammoth") ~= nil
				or (kGradeIdx ~= nil and kGradeIdx >= 6) -- 6 = Special Grade in Kaisen.luau:9
			)
			local isCurse = (not plr) and (not isBoss) and (
				model:GetAttribute("CursePersona") ~= nil
				or model:GetAttribute("Curse") == true
				or model.Name:find("Curse", 1, true) ~= nil
				or (model.Parent and model.Parent.Name == "TenShadows")
			)
			local isFriendlyFolk = (not plr) and (not isBoss) and (not isCurse)
				and (model:GetAttribute("KaisenFolk") == true)
				and (tonumber(model:GetAttribute("KaisenAggro") or 0) == 0)

			local category, allowed, rank = nil, false, 5
			if plr then
				category = "player"
				allowed = (S.esp.showPlayers == true)
				rank = 1
			elseif isBoss then
				category = "boss"
				allowed = (S.esp.showBosses == true)
				rank = 1
			elseif isCurse then
				category = "curse"
				allowed = (S.esp.showCurses == true)
				rank = 2
			elseif not isFriendlyFolk then
				category = "sorcerer"
				allowed = (S.esp.showBosses == true)
				rank = 3
			end

			if allowed then
				local dispName = plr and plr.DisplayName
					or tostring(model:GetAttribute("Boss") or model:GetAttribute("KaisenName") or model:GetAttribute("CursePersona") or model.Name)
				if dispName:match("^%x+%-%x+%-%x+") then
					dispName = isCurse and "Curse Spirit" or "Sorcerer"
				end
				local isStealth = (plr and plr:GetAttribute("Energy") == "none")
					or (model:GetAttribute("GuardUnseen") == true)

				-- Build rich tactical sub-label (Player: Grade · Technique · Clan · Weapon | NPC: Title · Grade · Weapon)
				local metaParts = {}
				if plr then
					local gShort = formatShortGrade(plr:GetAttribute("Grade"))
					if gShort then metaParts[#metaParts + 1] = gShort end
					local tech = plr:GetAttribute("Technique")
					if plr:GetAttribute("Energy") == "none" then
						metaParts[#metaParts + 1] = "HR"
					elseif type(tech) == "string" and tech ~= "" and tech:lower() ~= "none" then
						metaParts[#metaParts + 1] = tech
					end
					local clan = plr:GetAttribute("Clan")
					if type(clan) == "string" and clan ~= "" and clan:lower() ~= "none" then
						metaParts[#metaParts + 1] = clan
					end
					local wpn = formatWeapon(tostring(model:GetAttribute("Weapon") or "Fist"))
					metaParts[#metaParts + 1] = wpn
				else
					local kTitle = model:GetAttribute("KaisenTitle") or model:GetAttribute("Faction")
					local gFull = kGradeIdx and KAISEN_GRADES[kGradeIdx] or nil
					if isCurse then
						metaParts[#metaParts + 1] = gFull and (gFull .. " Curse") or "Curse Spirit"
					else
						if type(kTitle) == "string" and kTitle ~= "" then
							metaParts[#metaParts + 1] = kTitle
						end
						if gFull then
							metaParts[#metaParts + 1] = gFull
						end
						local kTech = model:GetAttribute("KaisenTechnique")
						if type(kTech) == "string" and kTech ~= "" then
							metaParts[#metaParts + 1] = kTech
						else
							local rawWpn = model:GetAttribute("Weapon")
							if type(rawWpn) == "string" and rawWpn ~= "" then
								metaParts[#metaParts + 1] = formatWeapon(rawWpn)
							end
						end
					end
				end

				trackedTargets[#trackedTargets + 1] = {
					isChar   = true,
					model    = model,
					hrp      = hrp,
					hum      = hum,
					curHp    = curHp or 100,
					maxHp    = maxHp or 100,
					name     = dispName,
					detail   = string.upper(table.concat(metaParts, " · ")),
					category = category,
					color    = ESP_COLORS[category] or ESP_COLORS.sorcerer,
					stealth  = isStealth,
					isBoss   = isBoss,
					dist     = dist,
					rank     = rank,
				}
			end
		end

		-- 1. Living Entities (World.Entities + Boss-tagged + TenShadows)
		local world = Workspace:FindFirstChild("World")
		local entities = world and world:FindFirstChild("Entities")
		if entities then
			for _, model in ipairs(entities:GetChildren()) do
				considerModel(model)
			end
		end
		for _, bossInst in ipairs(CollectionService:GetTagged("Boss")) do
			if bossInst:IsA("Model") then
				considerModel(bossInst)
			elseif bossInst.Parent and bossInst.Parent:IsA("Model") then
				considerModel(bossInst.Parent)
			end
		end
		local tsFolder = Workspace:FindFirstChild("TenShadows")
		if tsFolder then
			for _, model in ipairs(tsFolder:GetChildren()) do
				considerModel(model)
			end
		end

		-- 2. Loot Bags, Dropped Items/Yen, Cursed Tools, Domain Shards & Mission Pickups
		if S.esp.showLoot then
			local runId = myMissionRunId()
			for _, bag in ipairs(CollectionService:GetTagged("LootBag")) do
				local forAttr = bag:GetAttribute("For")
				if forAttr == nil or forAttr == runId then
					local pos = getModelPos(bag)
					if pos and (pos - myPos).Magnitude <= maxDist then
						trackedTargets[#trackedTargets + 1] = {
							isChar   = false,
							pos      = pos,
							name     = "Loot Bag",
							sub      = "Ready to claim",
							category = "loot",
							color    = ESP_COLORS.loot,
							dist     = (pos - myPos).Magnitude,
							rank     = 2,
						}
					end
				end
			end

			for _, drop in ipairs(CollectionService:GetTagged("Dropped")) do
				local pos = getModelPos(drop)
				if pos and (pos - myPos).Magnitude <= maxDist then
					local yen = drop:GetAttribute("Yen") or drop:GetAttribute("Amount")
					local itemName = drop:GetAttribute("Item") or drop:GetAttribute("Name")
					local label = (tonumber(yen) and ("¥" .. tostring(yen)))
						or (type(itemName) == "string" and itemName)
						or "Dropped Item"
					trackedTargets[#trackedTargets + 1] = {
						isChar   = false,
						pos      = pos,
						name     = label,
						sub      = "Drop",
						category = "drop",
						color    = ESP_COLORS.drop,
						dist     = (pos - myPos).Magnitude,
						rank     = 3,
					}
				end
			end

			for _, tagInfo in ipairs({
				{ "CursedTool",    "Cursed Tool" },
				{ "DomainShard",   "Domain Shard" },
				{ "MissionItem",   "Mission Item" },
				{ "MissionPickup", "Mission Pickup" },
			}) do
				for _, obj in ipairs(CollectionService:GetTagged(tagInfo[1])) do
					local pos = getModelPos(obj)
					if pos and (pos - myPos).Magnitude <= maxDist then
						trackedTargets[#trackedTargets + 1] = {
							isChar   = false,
							pos      = pos,
							name     = tostring(obj:GetAttribute("Name") or obj.Name or tagInfo[2]),
							sub      = tagInfo[2],
							category = "loot",
							color    = ESP_COLORS.loot,
							dist     = (pos - myPos).Magnitude,
							rank     = 2,
						}
					end
				end
			end
		end

		-- 3. Shops, Black Market Broker, Tailor, Bathhouse & Story NPCs
		if S.esp.showNpcs then
			local pts = Movement.collectWorldPoints(myPos, false)
			for _, pt in ipairs(pts) do
				if pt.showInEsp then
					local p = (type(pt.liveFn) == "function" and pt.liveFn()) or pt.pos
					if typeof(p) == "Vector3" then
						local d = (p - myPos).Magnitude
						if d <= maxDist then
							trackedTargets[#trackedTargets + 1] = {
								isChar   = false,
								pos      = p,
								name     = tostring(pt.espName or pt.label),
								sub      = tostring(pt.espRole or "NPC"),
								category = "npc",
								color    = ESP_COLORS.npc,
								dist     = d,
								rank     = 5,
							}
						end
					end
				end
			end
		end

		-- 4. Shrines
		if S.esp.showShrines then
			for _, sh in ipairs(CollectionService:GetTagged("Shrine")) do
				local pos = getModelPos(sh)
				if pos and (pos - myPos).Magnitude <= maxDist then
					trackedTargets[#trackedTargets + 1] = {
						isChar   = false,
						pos      = pos,
						name     = "Shrine",
						sub      = "Upgrade & Meditate",
						category = "shrine",
						color    = ESP_COLORS.shrine,
						dist     = (pos - myPos).Magnitude,
						rank     = 6,
					}
				end
			end
		end

		table.sort(trackedTargets, function(a, b)
			if a.rank ~= b.rank then return a.rank < b.rank end
			return a.dist < b.dist
		end)
	end

	scene.espSlots = espSlots
	scene.chamsPool = chamsPool
	scene.trackedTargets = trackedTargets
	scene.ensureEspOverlay = ensureEspOverlay
	scene.getEspSlot = getEspSlot
	scene.getChamSlot = getChamSlot
	scene.hideAllEspVisuals = hideAllEspVisuals
	scene.scanEspWorld = scanEspWorld
end
