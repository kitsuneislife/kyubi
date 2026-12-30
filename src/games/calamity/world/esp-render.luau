-- Draws the ESP and connects the world loops.
return function(ctx)
	local scene = ctx.scene
	local RunService = game:GetService("RunService")
	local Workspace = game:GetService("Workspace")
	local UserInputService = game:GetService("UserInputService")
	local S = ctx.S
	local isAliveEpoch = ctx.isAliveEpoch
	local regConn = ctx.regConn
	local GameAdapter = ctx.GameAdapter
	local ParryEngine = ctx.ParryEngine
	local Minigames = ctx.Minigames
	local PAL = scene.PAL
	local KIND_TO_ICON = scene.KIND_TO_ICON
	local applyMarkerRect = scene.applyMarkerRect
	local ensureCursorOverlay = scene.ensureCursorOverlay
	local ensureStatusHud = scene.ensureStatusHud
	local formatWeapon = scene.formatWeapon
	local activeQuestPins = scene.activeQuestPins
	local activeTrailNodes = scene.activeTrailNodes
	local resolveQuestTargets = scene.resolveQuestTargets
	local questPinCards = scene.questPinCards
	local trailAdorns = scene.trailAdorns
	local ensureQuestOverlay = scene.ensureQuestOverlay
	local getQuestPinCard = scene.getQuestPinCard
	local hideAllQuestVisuals = scene.hideAllQuestVisuals
	local espSlots = scene.espSlots
	local chamsPool = scene.chamsPool
	local trackedTargets = scene.trackedTargets
	local applyWorldVisualsFrame = scene.applyWorldVisualsFrame
	local ensureEspOverlay = scene.ensureEspOverlay
	local getEspSlot = scene.getEspSlot
	local getChamSlot = scene.getChamSlot
	local hideAllEspVisuals = scene.hideAllEspVisuals
	local scanEspWorld = scene.scanEspWorld

	-- ========================================================================
	-- 6. PERIODIC DATA SCAN (4 Hz) + SMOOTH 60 FPS VIEWPORT RENDERER
	-- ========================================================================
	local lastScanAt = 0
	regConn(RunService.Heartbeat:Connect(function()
		if not isAliveEpoch() then return end
		ctx.elevateThread()
		local now = os.clock()
		if (now - lastScanAt) < 0.22 then return end
		lastScanAt = now

		-- Status Card (Native CALAMITY Sarpanch style)
		if S.parry.threatHud then
			ensureStatusHud()
			scene.hudGui.Enabled = true
			local st = ParryEngine.Telemetry.stats
			local clashes = Minigames.stats.clashSolved + Minigames.stats.veilSolved + Minigames.stats.momentumSolved
			if ctx.StaffPaused then
				scene.hudTitle.Text = "AUTO PARRY  //  PAUSED (STAFF)"
				scene.hudTitle.TextColor3 = PAL.Ember
				if scene.hudAccent then scene.hudAccent.BackgroundColor3 = PAL.Ember end
			elseif S.parry.enabled then
				scene.hudTitle.Text = ("AUTO PARRY  //  ACTIVE %d%%"):format(tonumber(S.parry.parryChance) or 100)
				scene.hudTitle.TextColor3 = PAL.Bone
				if scene.hudAccent then scene.hudAccent.BackgroundColor3 = PAL.Gold end
			else
				scene.hudTitle.Text = "AUTO PARRY  //  STANDBY"
				scene.hudTitle.TextColor3 = PAL.Dim
				if scene.hudAccent then scene.hudAccent.BackgroundColor3 = PAL.Dim end
			end
			scene.hudStats.Text = ("PARRY %d   DODGE %d   CLASH %d"):format(
				st.parry + st.block, st.perfectDodge, clashes
			)
		elseif scene.hudGui then
			scene.hudGui.Enabled = false
		end

		local myChar, myHrp = GameAdapter.getLocalCharacter()
		if not myChar or not myHrp then
			ctx.QuestState.summary = "Waiting for character..."
			ctx.QuestState.count = 0
			table.clear(activeQuestPins)
			table.clear(activeTrailNodes)
			table.clear(trackedTargets)
			return
		end

		if S.quest.enabled then
			resolveQuestTargets(myHrp.Position)
			if #activeQuestPins > 0 then
				local p = activeQuestPins[1]
				local d = math.floor((p.pos - myHrp.Position).Magnitude + 0.5)
				ctx.QuestState.summary = ("%s: %s (%dm)"):format(p.title, p.sub, d)
				ctx.QuestState.count = #activeQuestPins
			else
				ctx.QuestState.summary = "No active quest target found"
				ctx.QuestState.count = 0
			end
		else
			table.clear(activeQuestPins)
			table.clear(activeTrailNodes)
		end

		if S.esp.enabled then
			scanEspWorld(myChar, myHrp.Position)
		else
			table.clear(trackedTargets)
		end
	end))

	regConn(RunService.RenderStepped:Connect(function()
		if not isAliveEpoch() then return end
		ctx.elevateThread()

		-- 0. Render Custom UI Mouse Pointer & Modal Mouse-Unlock whenever Fluffy UI is visible
		do
			local lib = ctx.Library
			local mPos = UserInputService:GetMouseLocation()
			local fullOpen = (lib ~= nil) and (lib.Toggled == true) and (lib.Minimized ~= true)
			local pillHover = (lib ~= nil) and (lib.Minimized == true) and (S.ui.showIsland ~= false) and (mPos.Y <= 74)
			if fullOpen or pillHover then
				ensureCursorOverlay()
				scene.cursorGui.Enabled = true
				scene.cursorModalBtn.Visible = fullOpen
				scene.cursorRoot.Position = UDim2.fromOffset(mPos.X, mPos.Y)
				scene.cursorRoot.Visible = true
			elseif scene.cursorGui then
				scene.cursorModalBtn.Visible = false
				scene.cursorRoot.Visible = false
				scene.cursorGui.Enabled = false
			end
		end

		local cam = Workspace.CurrentCamera
		local myChar, myHrp = GameAdapter.getLocalCharacter()
		if not cam or not myChar or not myHrp then
			hideAllQuestVisuals()
			hideAllEspVisuals()
			return
		end

		local vpSize = cam.ViewportSize
		if vpSize.X < 20 or vpSize.Y < 20 then return end
		local center = vpSize * 0.5
		local myPos = myHrp.Position
		local baseCF = myHrp.CFrame
		local now = os.clock()

		-- A. Render Quest Arrow, Native MissionMarkers.Art World Pins & 3D Trail Rings
		if S.quest.enabled and #activeQuestPins > 0 then
			ensureQuestOverlay()
			scene.questGui.Enabled = true

			local primary = activeQuestPins[1]
			local pPos = primary.pos
			local dist = math.floor((pPos - myPos).Magnitude + 0.5)
			local dy = pPos.Y - myPos.Y
			local elevTag = (dy > 18 and "  //  UP") or (dy < -18 and "  //  DOWN") or ""

			local vp, onScreen = cam:WorldToViewportPoint(pPos + Vector3.new(0, 2.6, 0))
			local screenPt = Vector2.new(vp.X, vp.Y)
			local delta2D = screenPt - center
			local ringRadius = math.clamp(math.min(vpSize.X, vpSize.Y) * 0.21, 110, 168)

			local showCompassArrow = (vp.Z <= 0) or (not onScreen) or (delta2D.Magnitude > ringRadius * 0.85 and dist > 20)
			if showCompassArrow then
				local dir2D
				if vp.Z > 0 and delta2D.Magnitude > 1 then
					dir2D = delta2D.Unit
				else
					local rel = cam.CFrame:PointToObjectSpace(pPos)
					local proj = Vector2.new(rel.X, -rel.Y + 0.35 * math.abs(rel.Z))
					dir2D = (proj.Magnitude > 1e-3) and proj.Unit or Vector2.new(0, 1)
				end

				local arrowPos = center + dir2D * ringRadius
				local deg = math.deg(math.atan2(dir2D.Y, dir2D.X)) + 90
				scene.arrowRoot.Position = UDim2.fromOffset(arrowPos.X, arrowPos.Y)
				scene.arrowRoot.Rotation = deg
				scene.arrowChevronL.BackgroundColor3 = primary.color
				scene.arrowChevronR.BackgroundColor3 = primary.color
				if scene.arrowTail then scene.arrowTail.BackgroundColor3 = PAL.Bone end
				scene.arrowRoot.Visible = true

				local cardPos = arrowPos + Vector2.new(0, (dir2D.Y > 0.35) and -34 or 34)
				cardPos = Vector2.new(
					math.clamp(cardPos.X, 122, vpSize.X - 122),
					math.clamp(cardPos.Y, 32, vpSize.Y - 32)
				)
				scene.arrowCard.Position = UDim2.fromOffset(cardPos.X, cardPos.Y)
				if scene.arrowRule then scene.arrowRule.BackgroundColor3 = primary.color end
				scene.arrowTitle.Text = ("%s   %dM%s"):format(string.upper(primary.title), dist, elevTag)
				scene.arrowSub.Text = primary.sub
				scene.arrowCard.Visible = true
			else
				scene.arrowRoot.Visible = false
				scene.arrowCard.Visible = false
			end

			-- Render on-screen native MissionMarkers.Art sprite pins
			local pinUsed = 0
			for i = 1, math.min(#activeQuestPins, 6) do
				local qPin = activeQuestPins[i]
				local qVp = cam:WorldToViewportPoint(qPin.pos + Vector3.new(0, 2.8, 0))
				if qVp.Z > 0 and qVp.X >= -40 and qVp.X <= vpSize.X + 40 and qVp.Y >= -40 and qVp.Y <= vpSize.Y + 40 then
					pinUsed = pinUsed + 1
					local card = getQuestPinCard(pinUsed)
					local qDist = math.floor((qPin.pos - myPos).Magnitude + 0.5)
					local qDy = qPin.pos.Y - myPos.Y
					card.root.Position = UDim2.fromOffset(qVp.X, qVp.Y)
					applyMarkerRect(card.pinImg, qPin.isPrimary and "pin_lit" or "pin")
					card.pinImg.ImageColor3 = qPin.color
					applyMarkerRect(card.icoImg, KIND_TO_ICON[qPin.kind] or "ico_onward")
					card.icoImg.ImageColor3 = PAL.Bone
					if math.abs(qDy) > 18 then
						applyMarkerRect(card.elevImg, qDy > 0 and "up" or "down")
						card.elevImg.ImageColor3 = qPin.color
						card.elevImg.Visible = true
					else
						card.elevImg.Visible = false
					end
					card.title.Text = ("%s   %dM"):format(string.upper(qPin.title), qDist)
					card.title.TextColor3 = qPin.isPrimary and PAL.Bone or PAL.Soft
					card.sub.Text = qPin.sub
					card.root.Visible = true
				end
			end
			for j = pinUsed + 1, #questPinCards do
				if questPinCards[j] and questPinCards[j].root then
					questPinCards[j].root.Visible = false
				end
			end

			-- 3D Destination Hairline Beacon + Ground Ring (Adorneed to myHrp so it renders 100% reliably!)
			if S.quest.showBeacon then
				if not scene.beaconAdorn or not scene.beaconAdorn.Parent then
					scene.beaconAdorn = Instance.new("CylinderHandleAdornment")
					scene.beaconAdorn.Name = "QuestBeacon"
					scene.beaconAdorn.AlwaysOnTop = true
					scene.beaconAdorn.Height = 24
					scene.beaconAdorn.Radius = 0.16
					scene.beaconAdorn.Transparency = 0.42
					scene.beaconAdorn.ZIndex = 3
					scene.beaconAdorn.Parent = scene.questWorldFolder
				end
				if not scene.beaconRingAdorn or not scene.beaconRingAdorn.Parent then
					scene.beaconRingAdorn = Instance.new("CylinderHandleAdornment")
					scene.beaconRingAdorn.Name = "QuestRing"
					scene.beaconRingAdorn.AlwaysOnTop = true
					scene.beaconRingAdorn.Height = 0.14
					scene.beaconRingAdorn.Radius = 2.2
					scene.beaconRingAdorn.InnerRadius = 1.85
					scene.beaconRingAdorn.Transparency = 0.28
					scene.beaconRingAdorn.ZIndex = 4
					scene.beaconRingAdorn.Parent = scene.questWorldFolder
				end
				scene.beaconAdorn.Adornee = myHrp
				scene.beaconAdorn.Color3 = primary.color
				scene.beaconAdorn.CFrame = baseCF:ToObjectSpace(CFrame.new(pPos + Vector3.new(0, 12, 0)) * CFrame.Angles(math.rad(90), 0, 0))
				scene.beaconAdorn.Visible = (dist >= 12)

				scene.beaconRingAdorn.Adornee = myHrp
				scene.beaconRingAdorn.Color3 = primary.color
				scene.beaconRingAdorn.CFrame = baseCF:ToObjectSpace(CFrame.new(pPos + Vector3.new(0, 0.2, 0)) * CFrame.Angles(math.rad(90), 0, 0))
				scene.beaconRingAdorn.Visible = (dist >= 6)
			else
				if scene.beaconAdorn then scene.beaconAdorn.Visible = false end
				if scene.beaconRingAdorn then scene.beaconRingAdorn.Visible = false end
			end

			-- 3D Flat Tactical Ground Ring Steps for residue/clue trails (Adorneed to myHrp)
			local trailUsed = 0
			if S.quest.showTrail and #activeTrailNodes > 0 then
				for i, pt in ipairs(activeTrailNodes) do
					trailUsed = trailUsed + 1
					local ring = trailAdorns[trailUsed]
					if not ring or not ring.Parent then
						ring = Instance.new("CylinderHandleAdornment")
						ring.Name = "TrailRing" .. trailUsed
						ring.AlwaysOnTop = true
						ring.Height = 0.12
						ring.ZIndex = 4
						ring.Parent = scene.questWorldFolder
						trailAdorns[trailUsed] = ring
					end
					local isGoal = (i == #activeTrailNodes)
					ring.Adornee = myHrp
					ring.Radius = isGoal and 1.65 or 0.85
					ring.InnerRadius = isGoal and 1.25 or 0.58
					ring.Color3 = isGoal and PAL.Gold or PAL.Sage
					ring.Transparency = isGoal and 0.20 or 0.35
					ring.CFrame = baseCF:ToObjectSpace(CFrame.new(pt + Vector3.new(0, 0.25, 0)) * CFrame.Angles(math.rad(90), 0, 0))
					ring.Visible = true
				end
			end
			for j = trailUsed + 1, #trailAdorns do
				if trailAdorns[j] then trailAdorns[j].Visible = false end
			end
		else
			hideAllQuestVisuals()
		end

		-- B. Render Tactical CALAMITY L-Bracket + Chams ESP
		if S.esp.enabled and #trackedTargets > 0 then
			ensureEspOverlay()
			scene.espGui.Enabled = true

			local slotUsed = 0
			local chamUsed = 0

			for i = 1, math.min(#trackedTargets, 36) do
				local t = trackedTargets[i]
				if t.isChar then
					local hrp = t.hrp
					local hum = t.hum
					local curHp = (hum and hum.Health) or t.curHp or 0
					local maxHp = (hum and hum.MaxHealth) or t.maxHp or 100
					if hrp and hrp.Parent and curHp > 0 then
						local wPos = hrp.Position
						local dist = math.floor((wPos - myPos).Magnitude + 0.5)

						-- Subtle muted character Highlight Chams (nearest 16 characters)
						if S.esp.showChams and chamUsed < 16 and t.model and t.model.Parent then
							chamUsed = chamUsed + 1
							local hl = getChamSlot(chamUsed)
							hl.Adornee = t.model
							hl.FillColor = t.color
							hl.OutlineColor = t.color
							hl.FillTransparency = 0.82
							hl.OutlineTransparency = 0.32
							hl.Enabled = true
						end

						local topVp = cam:WorldToViewportPoint(wPos + Vector3.new(0, 3.1, 0))
						local botVp = cam:WorldToViewportPoint(wPos - Vector3.new(0, 3.0, 0))
						if topVp.Z > 0 and botVp.Z > 0
							and topVp.X >= -80 and topVp.X <= vpSize.X + 80
							and botVp.Y >= -80 and topVp.Y <= vpSize.Y + 80
						then
							slotUsed = slotUsed + 1
							local slot = getEspSlot(slotUsed)
							local h = math.clamp(math.abs(botVp.Y - topVp.Y), 14, vpSize.Y * 0.75)
							local w = math.clamp(h * 0.58, 10, vpSize.X * 0.45)
							local x = math.floor((topVp.X + botVp.X) * 0.5 - w * 0.5 + 0.5)
							local y = math.floor(topVp.Y + 0.5)

							slot.holder.Position = UDim2.fromOffset(x, y)
							slot.holder.Size = UDim2.fromOffset(w, h)
							slot.pointTick.Visible = false

							local inCounter = S.esp.showAlerts and ParryEngine.isInCounterStance(t.model, now)
							local frameColor = inCounter and PAL.Ember or t.color

							local showBoxNow = S.esp.showBoxes and (dist <= 360) and (h >= 16)
							slot.box.Visible = showBoxNow
							if showBoxNow then
								local arm = math.clamp(math.floor(math.min(w, h) * 0.25), 4, 12)
								for _, c in ipairs(slot.corners) do
									c.h.Size = UDim2.fromOffset(arm, 2)
									c.v.Size = UDim2.fromOffset(2, arm)
									c.h.BackgroundColor3 = frameColor
									c.v.BackgroundColor3 = frameColor
								end
							end

							local stateTag = ""
							if inCounter then
								stateTag = "  //  COUNTER"
							elseif S.esp.showAlerts and t.stealth then
								stateTag = "  //  UNSEEN"
							elseif t.isBoss then
								stateTag = "  //  BOSS"
							end

							slot.topLbl.Text = ("%s   %dM%s"):format(t.name, dist, stateTag)
							slot.topLbl.TextColor3 = inCounter and PAL.Ember
								or (t.stealth and S.esp.showAlerts and PAL.Gold)
								or t.color

							if S.esp.showBars and h >= 18 then
								local hpRatio = math.clamp(curHp / math.max(maxHp, 1), 0, 1)
								slot.hpBg.Visible = true
								slot.hpFill.Size = UDim2.fromScale(1, hpRatio)
								slot.hpFill.BackgroundColor3 = (hpRatio <= 0.28 and PAL.Ember)
									or (hpRatio <= 0.58 and PAL.Gold)
									or PAL.Bone

								local posture = math.clamp((tonumber(t.model:GetAttribute("Posture")) or 0) / 100, 0, 1)
								if posture > 0.02 then
									slot.posBg.Visible = true
									slot.posFill.Size = UDim2.fromScale(posture, 1)
									slot.posFill.BackgroundColor3 = (posture >= 0.78 and PAL.Ember)
										or (posture >= 0.52 and PAL.Gold)
										or PAL.Slate
								else
									slot.posBg.Visible = false
								end
							else
								slot.hpBg.Visible = false
								slot.posBg.Visible = false
							end

							if S.esp.showWeapon then
								local detailTxt = t.detail
								if not detailTxt or detailTxt == "" then
									detailTxt = string.upper(formatWeapon(tostring(t.model:GetAttribute("Weapon") or "Fist")))
								end
								slot.botLbl.Text = detailTxt
								slot.botLbl.Visible = true
							else
								slot.botLbl.Visible = false
							end

							slot.holder.Visible = true
						end
					end
				elseif t.pos then
					-- World Item / Shop / Story NPC / Loot / Shrine Sharp Diamond Marker
					local pVp = cam:WorldToViewportPoint(t.pos + Vector3.new(0, 1.5, 0))
					if pVp.Z > 0 and pVp.X >= -40 and pVp.X <= vpSize.X + 40 and pVp.Y >= -40 and pVp.Y <= vpSize.Y + 40 then
						slotUsed = slotUsed + 1
						local slot = getEspSlot(slotUsed)
						local dist = math.floor((t.pos - myPos).Magnitude + 0.5)

						slot.holder.Position = UDim2.fromOffset(math.floor(pVp.X - 6 + 0.5), math.floor(pVp.Y - 6 + 0.5))
						slot.holder.Size = UDim2.fromOffset(12, 12)
						slot.box.Visible = false
						slot.pointTick.BackgroundColor3 = t.color
						slot.pointTick.Visible = true
						slot.hpBg.Visible = false
						slot.posBg.Visible = false
						slot.topLbl.Text = ("%s   %dM"):format(string.upper(t.name), dist)
						slot.topLbl.TextColor3 = t.color
						if type(t.sub) == "string" and t.sub ~= "" and S.esp.showWeapon then
							slot.botLbl.Text = string.upper(t.sub)
							slot.botLbl.Visible = true
						else
							slot.botLbl.Visible = false
						end
						slot.holder.Visible = true
					end
				end
			end

			for j = slotUsed + 1, #espSlots do
				if espSlots[j] and espSlots[j].holder then
					espSlots[j].holder.Visible = false
				end
			end
			for j = chamUsed + 1, #chamsPool do
				if chamsPool[j] then
					chamsPool[j].Enabled = false
					chamsPool[j].Adornee = nil
				end
			end
		else
			hideAllEspVisuals()
		end

		-- C. Apply Fullbright / No Fog / Post-FX Booster cleanly after WorldSky's RenderPriority.First step
		applyWorldVisualsFrame()
	end))
end
