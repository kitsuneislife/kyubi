--!strict
--[[
	kyubi's window. Design and reasons: docs/knowledge/ui-design.md.

	local win = UI.window({
		game = "Calamity",
		version = "8.890",
		settings = schema,                -- core/settings-schema, the one the store was opened with
		store = store,                    -- core/settings-store
		layout = layout,                  -- see model.luau
		scope = scope,                    -- the script's root scope; Close cleans it
		onAction = function(id) end,      -- "start", "pause", "resume", "goal-changed", or an id the status gave a button
		startShrunk = false,
	})
	win:status({ state = "working", headline = "Fighting Jogo", ... })  -- see status.luau
	win:info(id, text), win:onPress(id, fn)
	win:notify({ title, text, kind }), win:confirm({ title, text, label }, fn)
	win:go(tab), win:show(), win:shrink(), win:hide()

	Features listen to the store, never to the window, so they behave the same without one.
	The window ends with the scope it was given.
]]
local Model = require("./model")
local Window = require("./window")

local UI = {}

function UI.window(opts: any): any
	return Window.new(Model.build(opts.settings, opts.layout), opts)
end

return UI
