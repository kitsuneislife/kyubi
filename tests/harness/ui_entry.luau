-- What tests/ui-window_spec.luau runs in the fake Roblox: the window with the real Calamity settings.
return {
	UI = require("../../src/ui/init"),
	Layout = require("../../src/games/calamity/ui-layout"),
	Settings = require("../../src/games/calamity/settings"),
	Store = require("../../src/core/settings-store"),
	Scope = require("../../src/core/scope"),
}
