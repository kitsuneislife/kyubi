-- Fonts, colours and image assets taken from the game.
return function(ctx)
	local scene = ctx.scene

	-- ========================================================================
	-- NATIVE CALAMITY ART DIRECTION (UIKit.luau + MomentumQTE + MissionMarkers.Art)
	-- ========================================================================
	local FONT_BOLD = Font.new("rbxasset://fonts/families/Sarpanch.json", Enum.FontWeight.Bold)
	local FONT_SEMI = Font.new("rbxasset://fonts/families/Sarpanch.json", Enum.FontWeight.SemiBold)

	local PAL = {
		Ink   = Color3.fromRGB(12, 11, 10),
		Plate = Color3.fromRGB(16, 15, 14),
		Bone  = Color3.fromRGB(246, 243, 236),
		Soft  = Color3.fromRGB(206, 200, 190),
		Dim   = Color3.fromRGB(176, 170, 160),
		Line  = Color3.fromRGB(222, 218, 210),
		Gold  = Color3.fromRGB(232, 200, 130),
		Ember = Color3.fromRGB(226, 104, 86),
		Slate = Color3.fromRGB(150, 192, 240),
		Curse = Color3.fromRGB(186, 152, 214),
		Sage  = Color3.fromRGB(164, 210, 176),
	}

	local MARKER_SHEET = "rbxassetid://93830898841247"
	local MARKER_RECTS = {
		pin        = { 0, 0, 21, 21 },
		pin_lit    = { 23, 0, 21, 21 },
		ico_talk   = { 46, 0, 15, 15 },
		ico_clue   = { 63, 0, 15, 15 },
		ico_curse  = { 80, 0, 15, 15 },
		ico_boss   = { 97, 0, 15, 15 },
		ico_onward = { 0, 23, 15, 15 },
		ico_seen   = { 68, 79, 15, 15 },
		ico_help   = { 85, 79, 15, 15 },
		ico_ally   = { 102, 79, 15, 15 },
		ico_exit   = { 0, 118, 15, 15 },
		ico_body   = { 17, 118, 15, 15 },
		ico_item   = { 34, 118, 15, 15 },
		up         = { 91, 23, 9, 8 },
		down       = { 102, 23, 9, 8 },
	}

	local KIND_TO_ICON = {
		boss     = "ico_boss",
		curse    = "ico_curse",
		presence = "ico_curse",
		clue     = "ico_clue",
		search   = "ico_clue",
		trail    = "ico_clue",
		seen     = "ico_seen",
		item     = "ico_item",
		body     = "ico_body",
		ally     = "ico_ally",
		help     = "ico_help",
		talk     = "ico_talk",
		offer    = "ico_talk",
		exit     = "ico_exit",
		onward   = "ico_onward",
	}

	local function applyMarkerRect(img, key)
		local r = MARKER_RECTS[key] or MARKER_RECTS.ico_onward
		img.Image = MARKER_SHEET
		img.ResampleMode = Enum.ResamplerMode.Pixelated
		img.ImageRectOffset = Vector2.new(r[1], r[2])
		img.ImageRectSize = Vector2.new(r[3], r[4])
	end

	local function addInkStroke(lbl, thickness, transparency)
		local st = Instance.new("UIStroke")
		st.Color = PAL.Ink
		st.Thickness = thickness or 1.6
		st.Transparency = transparency or 0.08
		st.LineJoinMode = Enum.LineJoinMode.Miter
		st.Parent = lbl
		return st
	end

	scene.FONT_BOLD = FONT_BOLD
	scene.FONT_SEMI = FONT_SEMI
	scene.PAL = PAL
	scene.KIND_TO_ICON = KIND_TO_ICON
	scene.applyMarkerRect = applyMarkerRect
	scene.addInkStroke = addInkStroke
end
