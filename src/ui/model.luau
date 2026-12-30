--!strict
--[[
	Where every setting is shown. Pure. A setting says what it is (core/settings-schema); the layout
	says where it goes and adds what no setting can say.

	layout = {
		tabs = { { group = "Farm", name = "Auto raid", goal = "raid", left = { Box }, right = { Box } } },
		                                  -- Box = { title, row ids... }; pinned = true puts a tab at the foot
		goal = "FarmGoal",                -- choice: the only switch that starts anything
		hidden = { "reroll" },            -- goals that are not offered
		order = "FarmQueue",              -- order: the activities the player can arrange, first is most important
		on = "FarmQueueOn",               -- set: which of them the player's own order uses
		plan = function(get) end,         -- ids the goal runs, or nil when the player's own order is used
		activities = { { key, label, about } },  -- what a plan can name that is not in the order
		homes = { boss = "Bosses" },      -- the tab with an activity's settings
		explain = { "FarmFiller" },       -- settings that say on their tab when they are used
		unplaced = { "FarmReroll" },      -- settings without a control, on purpose
		rows = { Extra },                 -- what the boxes show beside settings
		values = { "ServerVersion" },     -- what win:info may set without a row of its own
		info = {},                        -- see special.luau
	}
	Extra stores nothing: { type = "action", id, label, desc, button, confirm } or { type = "info", id, label }.
	A row id that starts with * is a part of special.luau, with an argument after the colon: "*plan:boss".
	build() refuses a layout that leaves a setting without a place, or turns something risky on.
]]
local Schema = require("../core/settings-schema")

export type Row = any -- a settings entry, an extra row, or { type = "special", id, special, arg }
export type Activity = { id: string, name: string, about: string }
export type Box = { title: string, rows: { Row } }
export type Tab = { group: string?, name: string, goal: string?, pinned: boolean?, columns: { { Box } } }
export type Model = {
	settings: Schema.Schema,
	tabs: { Tab },
	tabByName: { [string]: Tab },
	activityById: { [string]: Activity },
	rows: { Row }, -- everything but the special parts
	byId: { [string]: Row },
	tabOf: { [string]: string },
	boxOf: { [string]: string },
	keyFor: { [string]: string },
	keyOf: { [string]: string },
	values: { [string]: boolean },
	explain: { [string]: boolean },
	hidden: { [string]: boolean },
	homes: { [string]: string },
	info: any,
	goal: string?,
	order: string?,
	on: string?,
	plan: ((get: (string) -> any) -> { string }?)?,
}
type Get = (string) -> any

-- The first tab: what runs, what is worth doing and what the goal will do.
local Model = { HOME = "Home" }

local SPECIAL = {
	now = true, steps = true, plan = true, use = true, order = true, orderhelp = true,
	about = true, github = true, file = true, news = true, report = true, credits = true,
}

local function check(ok: any, id: any, problem: string)
	if not ok then
		error("ui layout: " .. tostring(id) .. " " .. problem, 0)
	end
end

local function flags(list: { string }?): { [string]: boolean }
	local out = {}
	for _, id in list or {} do
		out[id] = true
	end
	return out
end

function Model.option(row: Row, key: any): any
	for _, option in row.options or {} do
		if option.key == key then
			return option
		end
	end
	return nil
end

-- The default in the form the store hands out.
function Model.default(row: Row): any
	if row.default == nil then
		return nil
	end
	return (Schema.validate(row, row.default))
end

local function register(model: Model, row: Row, tab: string, box: string)
	check(not model.tabOf[row.id], row.id, "is shown twice")
	model.byId[row.id] = row
	model.tabOf[row.id] = tab
	model.boxOf[row.id] = box
	table.insert(model.rows, row)
end

-- Settings that a control of their own shows: they get no row.
local function own(model: Model, id: string?, kind: string)
	if id then
		local entry = model.settings.byId[id]
		check(entry and entry.type == kind, id, "is not a setting of type " .. kind)
		register(model, entry, Model.HOME, "Goal")
	end
end

local function checkEntry(entry: any)
	check(not (entry.risk and entry.default == true), entry.id, "is risky and on by default")
	local option = if entry.type == "choice" then Model.option(entry, entry.default) else nil
	check(not (option and option.risk), entry.id, "has a risky default")
end

local function extrasOf(model: Model, list: { any }?): { [string]: any }
	local extras = {}
	for _, extra in list or {} do
		check(extra.id and extra.label, extra.id or extra.label, "has no id or label")
		check(extra.type == "action" or extra.type == "info", extra.id, "is neither an action nor information")
		check(extra.type == "info" or (extra.desc and extra.button), extra.id, "has no description or button text")
		check(not model.settings.byId[extra.id], extra.id, "has the id of a setting")
		check(not extras[extra.id], extra.id, "is defined twice")
		extras[extra.id] = extra
	end
	return extras
end

local function special(id: string): Row
	local name, arg = string.match(id, "^%*(%a+):?(.*)$")
	check(name and (SPECIAL :: any)[name], id, "is not a part of the menu")
	return { type = "special", id = id, special = name, arg = if arg ~= "" then arg else nil }
end

local function addTab(model: Model, given: any, extras: { [string]: any })
	check(not model.tabByName[given.name], given.name, "is a tab twice")
	local tab: Tab = { group = given.group, name = given.name, goal = given.goal, pinned = given.pinned, columns = {} }
	for i, column in { given.left, given.right } do
		tab.columns[i] = {}
		for _, list in column do
			local box = { title = list[1], rows = {} }
			for at = 2, #list do
				local id = list[at]
				local row = if string.sub(id, 1, 1) == "*" then special(id) else model.settings.byId[id] or extras[id]
				check(row, id, "is neither a setting nor a row")
				check(row.type ~= "order", id, "is an order, which only the running order can show")
				if row.type ~= "special" then
					register(model, row, tab.name, box.title)
				end
				table.insert(box.rows, row)
			end
			table.insert(tab.columns[i], box)
		end
	end
	model.tabByName[tab.name] = tab
	table.insert(model.tabs, tab)
end

function Model.build(settings: Schema.Schema, layout: any): Model
	local model: Model = {
		settings = settings,
		tabs = {},
		tabByName = {},
		activityById = {},
		rows = {},
		byId = {},
		tabOf = {},
		boxOf = {},
		keyFor = {},
		keyOf = {},
		values = flags(layout.values),
		explain = flags(layout.explain),
		hidden = flags(layout.hidden),
		homes = layout.homes or {},
		info = layout.info or {},
		goal = layout.goal,
		order = layout.order,
		on = layout.on,
		plan = layout.plan,
	}
	for _, entry in settings.entries do
		checkEntry(entry)
		if entry.key then
			model.keyFor[entry.id] = entry.key
			model.keyOf[entry.key] = entry.id
		end
	end
	own(model, layout.goal, "choice")
	own(model, layout.order, "order")
	own(model, layout.on, "set")
	local extras = extrasOf(model, layout.rows)
	for _, tab in layout.tabs do
		addTab(model, tab, extras)
	end
	check(model.tabByName[Model.HOME], Model.HOME, "is missing")
	for key, toggle in model.keyOf do
		check(model.tabOf[toggle], toggle, "has no place")
		register(model, settings.byId[key], model.tabOf[toggle], model.boxOf[toggle])
	end
	local unplaced = flags(layout.unplaced)
	for _, entry in settings.entries do
		check(model.tabOf[entry.id] or unplaced[entry.id], entry.id, "has no place")
	end
	for id in extras do
		check(model.tabOf[id], id, "has no place")
	end
	for activity, tab in model.homes do
		check(model.tabByName[tab], activity, "has its settings on a tab that does not exist: " .. tab)
	end
	local queued = if layout.order then settings.byId[layout.order].options :: { any } else {}
	for _, list in { queued, layout.activities or {} } do
		for _, a in list do
			check(a.about, a.key, "is an activity without a description")
			model.activityById[a.key] = { id = a.key, name = a.label, about = a.about }
		end
	end
	for _, option in queued do
		check(layout.on and Model.option(settings.byId[layout.on], option.key), option.key, "cannot be turned on")
	end
	return model
end

-- What a setting without effect belongs to: "Only used when Goal is Auto raid".
function Model.usedWhen(model: Model, row: Row): string?
	local parts = {}
	for _, condition in row.shownFor or {} do
		local source = model.byId[condition.id]
		-- the player reads the order, not the set behind it
		local label = if condition.id == model.on then "your custom order has" else source.label .. " is"
		local names = {}
		for _, key in condition.is do
			if not model.hidden[key] or condition.id ~= model.goal then
				table.insert(names, Model.option(source, key).label)
			end
		end
		table.insert(parts, label .. " " .. table.concat(names, " or "))
	end
	return if #parts > 0 then "Only used when " .. table.concat(parts, ", or ") else nil
end

-- The ids that run, in order, and whether the player may rearrange them.
function Model.running(model: Model, get: Get): ({ string }, boolean)
	local fixed = if model.plan then model.plan(get) else nil
	if fixed then
		return fixed, false
	end
	local list: { string } = {}
	if model.order and model.on then
		local on = get(model.on)
		for _, id in get(model.order) do
			if on[id] then
				table.insert(list, id)
			end
		end
	end
	return list, model.order ~= nil
end

-- Moves id by one place.
function Model.move(order: { string }, id: string, direction: number): { string }
	local out = table.clone(order)
	local from = table.find(out, id)
	if from and out[from + direction] then
		out[from], out[from + direction] = out[from + direction], id
	end
	return out
end

-- The row that already uses this key, or nil.
function Model.keyOwner(model: Model, get: Get, key: string, exceptId: string?): Row?
	if key == Schema.NO_KEY then
		return nil
	end
	for _, row in model.rows do
		if row.type == "key" and row.id ~= exceptId and get(row.id) == key then
			return if model.keyOf[row.id] then model.byId[model.keyOf[row.id]] else row
		end
	end
	return nil
end

return Model
