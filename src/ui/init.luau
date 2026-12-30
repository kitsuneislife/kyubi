--!strict
--[[
	kyubi's window. Design and reasons: docs/knowledge/ui-design.md.

	local win = UI.window({
		game = "Calamity",
		settings = schema,                -- core/settings-schema, the one the store was opened with
		store = store,                    -- core/settings-store
		layout = { pages, goal, order, on, plan, activities, rows },  -- see model.luau
		scope = scope,                    -- the script's root scope; Close cleans it
		onAction = function(id) end,      -- "start", "pause", "resume", or an id the status gave a button
		startShrunk = false,
	})
	win:status({ state = "working", headline = "Fighting Jogo", ... })  -- see status.luau
	win:info(id, text), win:onPress(id, fn)
	win:notify({ title, text, kind }), win:confirm({ title, text, label }, fn)
	win:go({ page }), win:show(), win:shrink(), win:hide()

	Features listen to the store, never to the window, so they behave the same without one.
	The window ends with the scope it was given.
]]
local Model = require("./model")
local Window = require("./window")

local UI = {}

local CLOSE = {
	page = "Setup",
	section = "This menu",
	type = "action",
	id = "UiClose",
	label = "Close kyubi",
	desc = "Stops every feature and removes the menu. Your settings are kept.",
	button = "Close",
	confirm = "Close kyubi?",
}

local function withOwn(layout: any): any
	local out = table.clone(layout)
	out.pages = table.clone(layout.pages or {})
	if not table.find(out.pages, CLOSE.page) then
		table.insert(out.pages, CLOSE.page)
	end
	out.rows = table.clone(layout.rows or {})
	table.insert(out.rows, CLOSE)
	return out
end

function UI.window(opts: any): any
	return Window.new(Model.build(opts.settings, withOwn(opts.layout)), opts)
end

return UI
