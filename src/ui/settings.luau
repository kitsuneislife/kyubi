--!strict
-- Settings that belong to the window itself, for every game. The game's settings module adds
-- them to its own list, so one store holds and saves everything.
local Settings = {}

Settings.entries = {
	{
		id = "UiHideKey",
		type = "key",
		label = "Show or hide the menu",
		desc = "Features keep running while it is hidden.",
		default = "RightShift",
	},
	{
		id = "UiPauseKey",
		type = "key",
		label = "Pause or resume",
		desc = "Presses the large button from anywhere.",
		default = "None",
	},
	{
		id = "UiScale",
		type = "number",
		label = "Menu size",
		desc = "Makes the whole menu smaller or larger.",
		default = 100,
		min = 80,
		max = 130,
		step = 5,
		unit = "%",
	},
	{
		id = "UiReduceMotion",
		type = "toggle",
		label = "No animations",
		desc = "Colours change at once.",
		default = false,
	},
} :: { any }

-- Added at the end of the Setup page.
Settings.section = {
	title = "This menu",
	rows = {
		"UiHideKey",
		"UiPauseKey",
		"UiScale",
		"UiReduceMotion",
		{
			type = "action",
			id = "UiClose",
			label = "Close kyubi",
			desc = "Stops every feature and removes the menu. Your settings are kept.",
			button = "Close",
			confirm = "Close kyubi?",
		},
	} :: { any },
}

return Settings
