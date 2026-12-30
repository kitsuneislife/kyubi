--!strict
--[[
	kyubi's window. Design and reasons: docs/knowledge/ui-design.md.

	UI.entries                            -- the window's own settings; add them to the game's list
	local win = UI.window({
		game = "Calamity",
		settings = schema,                -- core/settings-schema, the one the store was opened with
		store = store,                    -- core/settings-store
		layout = { pages, activities, goal, shows, order, on, plan, keys },  -- see model.luau
		scope = scope,                    -- the script's root scope; Close cleans it
		onAction = function(id) end,      -- "pause", "resume", or an id the status gave a button
		startShrunk = false,
	})
	win:status({ state = "working", headline = "Fighting Jogo", ... })  -- see status.luau
	win:info(id, text), win:options(id, list), win:onPress(id, fn)
	win:notify({ title, text, kind }), win:confirm({ title, text, label }, fn)
	win:go({ page, activity }), win:show(), win:shrink(), win:hide()

	Features listen to the store, never to the window, so they behave the same without one.
	The window ends with the scope it was given.
]]
local Model = require("./model")
local Settings = require("./settings")
local Window = require("./window")

local SETUP = "Setup"

local UI = {}

UI.entries = Settings.entries

-- Puts the window's own rows at the end of the Setup page.
local function withOwn(layout: any): any
	local out = table.clone(layout)
	out.pages = table.clone(layout.pages or {})
	for i, page in out.pages do
		if page.name == SETUP then
			local sections = table.clone(page.sections)
			table.insert(sections, Settings.section)
			out.pages[i] = { name = SETUP, sections = sections }
			return out
		end
	end
	table.insert(out.pages, { name = SETUP, sections = { Settings.section } })
	return out
end

function UI.window(opts: any): any
	return Window.new(Model.build(opts.settings, withOwn(opts.layout)), opts)
end

return UI
