-- Frees the mouse while the window is open.
return function(ctx)
	local scene = ctx.scene

	-- ========================================================================
	-- 0. UI CURSOR RESTORER (Defeats TitanCrosshair MouseIconEnabled = false)
	-- Renders a sub-pixel-accurate tactical pointer above CoreGui/gethui()
	-- AND unlocks ShiftLock/mouse-lock via Modal button ONLY while UI is open.
	-- ========================================================================
	-- set later: scene.cursorGui, scene.cursorModalBtn, scene.cursorRoot
	local function ensureCursorOverlay()
		ctx.elevateThread()
		if scene.cursorGui and scene.cursorGui.Parent then return scene.cursorGui end
		scene.cursorGui = Instance.new("ScreenGui")
		scene.cursorGui.Name = "CalamityCursorOverlay"
		scene.cursorGui.ResetOnSpawn = false
		scene.cursorGui.IgnoreGuiInset = true
		scene.cursorGui.DisplayOrder = 2147483645
		scene.cursorGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
		scene.cursorGui:SetAttribute("FluffyOwner", "Calamity")
		scene.cursorGui.Parent = ctx.getOverlayParent()

		scene.cursorModalBtn = Instance.new("TextButton")
		scene.cursorModalBtn.Name = "ModalUnlock"
		scene.cursorModalBtn.Size = UDim2.fromOffset(1, 1)
		scene.cursorModalBtn.Position = UDim2.fromOffset(-10, -10)
		scene.cursorModalBtn.BackgroundTransparency = 1
		scene.cursorModalBtn.Text = ""
		scene.cursorModalBtn.AutoButtonColor = false
		scene.cursorModalBtn.Modal = true
		scene.cursorModalBtn.Visible = false
		scene.cursorModalBtn.Parent = scene.cursorGui

		scene.cursorRoot = Instance.new("ImageLabel")
		scene.cursorRoot.Name = "Pointer"
		scene.cursorRoot.Image = "rbxasset://textures/Cursors/KeyboardMouse/ArrowFarCursor.png"
		scene.cursorRoot.AnchorPoint = Vector2.new(0.5, 0.5)
		scene.cursorRoot.Size = UDim2.fromOffset(64, 64)
		scene.cursorRoot.BackgroundTransparency = 1
		scene.cursorRoot.Active = false
		pcall(function() scene.cursorRoot.Interactable = false end)
		scene.cursorRoot.Visible = false
		scene.cursorRoot.ZIndex = 100
		scene.cursorRoot.Parent = scene.cursorGui

		return scene.cursorGui
	end

	scene.ensureCursorOverlay = ensureCursorOverlay
end
