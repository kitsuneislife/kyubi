--!strict
-- Design tokens. Plain data, so the spec can check contrast without Roblox.
-- Colours are hex strings; make.luau turns them into Color3.
return {
	ground = "#1D3336", -- the page
	deep = "#142528", -- live plane when nothing runs
	field = "#284447", -- values, buttons, slider track
	line = "#30494B",
	bone = "#EFE8D6", -- text on dark, chosen option
	mute = "#A8BBB5", -- descriptions
	gold = "#F2B632", -- on, working, takes effect
	ash = "#D5CFBD", -- waiting
	red = "#BF3A20", -- needs the player
	warn = "#FF9B80", -- risk text on dark
	ink = "#17262A", -- text on gold, ash and bone
	white = "#FFFFFF",

	-- Live plane: background and text per state.
	plane = {
		working = { back = "gold", text = "ink", button = "ink", buttonText = "bone" },
		waiting = { back = "ash", text = "ink", button = "ink", buttonText = "bone" },
		paused = { back = "ash", text = "ink", button = "ink", buttonText = "bone" },
		attention = { back = "red", text = "white", button = "white", buttonText = "ink" },
		ready = { back = "deep", text = "bone", button = "gold", buttonText = "ink" },
		off = { back = "deep", text = "bone", button = "gold", buttonText = "ink" },
	},

	size = { small = 13, body = 14, name = 15, section = 17, title = 22, headline = 30 },
	corner = 3,
	fade = 0.16,

	-- Sizes that change with the input type, in pixels at scale 1.
	pointer = { row = 44, control = 28, plane = 236, gap = 18, headline = 30 },
	touch = { row = 56, control = 44, plane = 226, gap = 14, headline = 26 },
}
