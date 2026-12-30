-- The small status panel.
return function(ctx)
	local scene = ctx.scene
	local UserInputService = game:GetService("UserInputService")
	local regConn = ctx.regConn
	local FONT_BOLD = scene.FONT_BOLD
	local FONT_SEMI = scene.FONT_SEMI
	local PAL = scene.PAL
	local addInkStroke = scene.addInkStroke

	-- ========================================================================
	-- 3. NATIVE TACTICAL STATUS BAR (SHARP 0PX CALAMITY HUD CARD)
	-- ========================================================================
	local hudFrame
	local function ensureStatusHud()
		ctx.elevateThread()
		if scene.hudGui and scene.hudGui.Parent then return scene.hudGui end
		scene.hudGui = Instance.new("ScreenGui")
		scene.hudGui.Name = "CalamityThreatHud"
		scene.hudGui.ResetOnSpawn = false
		scene.hudGui.IgnoreGuiInset = true
		scene.hudGui.DisplayOrder = 150
		scene.hudGui:SetAttribute("FluffyOwner", "Calamity")
		scene.hudGui.Parent = ctx.getOverlayParent()

		hudFrame = Instance.new("Frame")
		hudFrame.Name = "Card"
		hudFrame.Size = UDim2.fromOffset(264, 48)
		hudFrame.Position = UDim2.new(0.5, -132, 0, 52)
		hudFrame.BackgroundColor3 = PAL.Ink
		hudFrame.BackgroundTransparency = 0.22
		hudFrame.BorderSizePixel = 0
		hudFrame.Active = true
		hudFrame.Parent = scene.hudGui

		local stroke = Instance.new("UIStroke")
		stroke.Color = PAL.Line
		stroke.Thickness = 1
		stroke.Transparency = 0.62
		stroke.LineJoinMode = Enum.LineJoinMode.Miter
		stroke.Parent = hudFrame

		scene.hudAccent = Instance.new("Frame")
		scene.hudAccent.Name = "LeftRule"
		scene.hudAccent.Size = UDim2.new(0, 2, 1, 0)
		scene.hudAccent.BackgroundColor3 = PAL.Gold
		scene.hudAccent.BorderSizePixel = 0
		scene.hudAccent.Parent = hudFrame

		scene.hudTitle = Instance.new("TextLabel")
		scene.hudTitle.BackgroundTransparency = 1
		scene.hudTitle.Position = UDim2.fromOffset(10, 5)
		scene.hudTitle.Size = UDim2.new(1, -18, 0, 18)
		scene.hudTitle.FontFace = FONT_BOLD
		scene.hudTitle.TextSize = 13
		scene.hudTitle.TextColor3 = PAL.Bone
		scene.hudTitle.TextXAlignment = Enum.TextXAlignment.Left
		scene.hudTitle.Text = "AUTO PARRY  //  READY"
		scene.hudTitle.Parent = hudFrame
		addInkStroke(scene.hudTitle, 1.5, 0.1)

		scene.hudStats = Instance.new("TextLabel")
		scene.hudStats.BackgroundTransparency = 1
		scene.hudStats.Position = UDim2.fromOffset(10, 25)
		scene.hudStats.Size = UDim2.new(1, -18, 0, 16)
		scene.hudStats.FontFace = FONT_SEMI
		scene.hudStats.TextSize = 11
		scene.hudStats.TextColor3 = PAL.Dim
		scene.hudStats.TextXAlignment = Enum.TextXAlignment.Left
		scene.hudStats.Text = "PARRY 0   DODGE 0   CLASH 0"
		scene.hudStats.Parent = hudFrame
		addInkStroke(scene.hudStats, 1.3, 0.15)

		local dragging, dragStart, startPos = false, nil, nil
		regConn(hudFrame.InputBegan:Connect(function(inp)
			if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
				dragging = true
				dragStart = inp.Position
				startPos = hudFrame.Position
			end
		end))
		regConn(UserInputService.InputEnded:Connect(function(inp)
			if inp.UserInputType == Enum.UserInputType.MouseButton1 or inp.UserInputType == Enum.UserInputType.Touch then
				dragging = false
			end
		end))
		regConn(UserInputService.InputChanged:Connect(function(inp)
			if dragging and (inp.UserInputType == Enum.UserInputType.MouseMovement or inp.UserInputType == Enum.UserInputType.Touch) then
				local delta = inp.Position - dragStart
				hudFrame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
			end
		end))

		return scene.hudGui
	end

	scene.ensureStatusHud = ensureStatusHud
end
