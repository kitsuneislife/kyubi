--!strict
-- Design tokens. Plain data, so the spec can check contrast without Roblox.
-- Colours are hex strings; make.luau turns them into Color3.
return {
	bg = "#111214", -- content
	side = "#0D0E10", -- title bar and sidebar
	box = "#17181B",
	raised = "#1D1F23", -- lists, questions, messages
	control = "#222428",
	hover = "#2B2D32",
	active = "#2F3137", -- the open tab: a plain fill
	need = "#241D17", -- behind "Turn on X to use this."
	rule = "#26282D",
	edge = "#33353B",
	track = "#3A3D44", -- a switch that is off, a slider
	knob = "#C9CAD0",

	text = "#ECECEF",
	soft = "#D6D7DC", -- tabs
	mute = "#A0A2AA", -- descriptions
	group = "#84868E", -- group names in the sidebar
	hint = "#8B8D95", -- placeholders
	why = "#E9C9A9", -- why a row has no effect
	bad = "#FF8F7D", -- risk
	accent = "#F08A3C", -- on, running, the main button
	ink = "#1A0F06", -- text on the accent
	alert = "#C23B28",
	white = "#FFFFFF",

	corner = 4,
	fade = 0.12,

	-- Sizes that change with the input type, in pixels at scale 1.
	pointer = {
		text = 13, small = 12, tabText = 13.5, title = 38, side = 168, tab = 22, control = 28, status = 34,
		switch = 32, switchHigh = 18, select = 150, row = 6, pad = 12, goal = 186, main = 84,
	},
	touch = {
		text = 14, small = 12.5, tabText = 14, title = 36, side = 150, tab = 38, control = 38, status = 40,
		switch = 44, switchHigh = 26, select = 0, row = 7, pad = 8, goal = 178, main = 84,
	},
}
