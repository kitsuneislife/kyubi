--!strict
--[[
	Where every setting is shown. Pure. What a setting is (type, limits, default, words) lives in
	the game's settings module and core/settings-schema; this file only arranges them.

	layout = {
		pages = { { name = "Fight", sections = { { title = "Defence", rows = { Row } } } } },  -- after Farm
		activities = { { id, name, about, toggle, rows } },  -- with a toggle: an errand, never in the order
		goal = "FarmGoal",        -- choice: the only switch that starts anything
		shows = { Raid = { "raids" } },  -- goal to the activities whose settings the Farm page shows
		order = "FarmQueue",      -- order: the activities the player can arrange, first is most important
		on = "FarmQueueOn",       -- set: which of them the player's own order uses
		plan = function(get) end, -- ids the goal runs, or nil when the player's own order is used
		keys = { ParryEnabled = "ParryKey" },  -- toggle to the key that flips it
	}
	Row is a setting id, or something that stores nothing:
		{ type = "action", id, label, desc, button, confirm }  or  { type = "info", id, label }
	build() refuses a layout that hides a setting, shows one twice, or turns something risky on.
]]
local Schema = require("../core/settings-schema")

export type Row = any -- a settings entry, or an action or info row
export type Activity = { id: string, name: string, about: string, toggle: string?, rows: { any }? }
export type Placed = { section: string?, row: Row? }
export type Model = {
	settings: Schema.Schema,
	pages: { string },
	pageRows: { [string]: { Placed } },
	activities: { Activity },
	activityById: { [string]: Activity },
	activityRows: { [string]: { Placed } },
	rows: { Row }, -- everything, in the order it is shown
	byId: { [string]: Row },
	path: { [string]: string }, -- "Fight, Defence"
	keyFor: { [string]: string },
	keyOf: { [string]: string },
	goal: string?,
	order: string?,
	on: string?,
	shows: { [string]: { string } },
	plan: ((get: (string) -> any) -> { string }?)?,
}
type Get = (string) -> any

-- The first page: the goal, what it will do, and its settings.
local Model = { HOME = "Farm" }

local function check(ok: any, id: any, problem: string)
	if not ok then
		error("ui layout: " .. tostring(id) .. " " .. problem, 0)
	end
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

local function place(model: Model, row: Row, path: string)
	check(not model.path[row.id], row.id, "is shown twice")
	model.byId[row.id] = row
	model.path[row.id] = path
	table.insert(model.rows, row)
end

local function resolve(model: Model, given: any): Row
	if type(given) == "string" then
		local entry = model.settings.byId[given]
		check(entry, given, "is not a setting")
		return entry
	end
	check(given.type == "action" or given.type == "info", given.id, "is neither a setting, an action nor information")
	check(given.id and given.label, given.id or given.label, "has no id or label")
	check(given.type == "info" or (given.desc and given.button), given.id, "has no description or button text")
	check(not model.settings.byId[given.id], given.id, "has the id of a setting")
	return given
end

-- Settings that a control of their own shows: they get no row.
local function own(model: Model, id: string?, kind: string, path: string)
	if id then
		local entry = model.settings.byId[id]
		check(entry and entry.type == kind, id, "is not a setting of type " .. kind)
		place(model, entry, path)
	end
end

local function addActivities(model: Model, layout: any)
	local inOrder: { [string]: boolean } = {}
	for _, a: Activity in model.activities do
		check(not model.activityById[a.id], a.id, "is an activity defined twice")
		check(a.name and a.about, a.id, "is an activity without a name or description")
		model.activityById[a.id] = a
		local path = Model.HOME .. ", " .. a.name
		own(model, a.toggle, "toggle", path)
		inOrder[a.id] = a.toggle == nil or nil
		local list: { Placed } = {}
		for _, given in a.rows or {} do
			local row = resolve(model, given)
			place(model, row, path)
			table.insert(list, { row = row })
		end
		model.activityRows[a.id] = list
	end
	for _, id in { layout.order, layout.on } do
		for _, option in model.settings.byId[id].options or {} do
			check(inOrder[option.key], option.key, "is in " .. id .. " but is not an activity without a toggle")
		end
	end
	local shown: { [string]: boolean } = {}
	for goal, ids in model.shows do
		check(model.goal and Model.option(model.byId[model.goal], goal), goal, "is not a goal")
		for _, id in ids do
			check(model.activityById[id], id, "is shown for " .. goal .. " but is not an activity")
			shown[id] = true
		end
	end
	for id in inOrder do
		local queued = layout.order and Model.option(model.byId[layout.order], id)
		check(queued or shown[id], id, "is an activity no goal shows")
		check(not queued or (layout.on and Model.option(model.byId[layout.on], id)), id, "cannot be turned on")
	end
end

local function addPages(model: Model, pages: { any })
	for _, page in pages do
		check(page.name and not model.pageRows[page.name], page.name, "is a page without a name, or defined twice")
		table.insert(model.pages, page.name)
		local list: { Placed } = {}
		for _, section in page.sections do
			table.insert(list, { section = section.title })
			for _, given in section.rows do
				local row = resolve(model, given)
				place(model, row, page.name .. ", " .. section.title)
				table.insert(list, { row = row })
			end
		end
		model.pageRows[page.name] = list
	end
end

function Model.build(settings: Schema.Schema, layout: any): Model
	local model: Model = {
		settings = settings,
		pages = {},
		pageRows = {},
		activities = layout.activities or {},
		activityById = {},
		activityRows = {},
		rows = {},
		byId = {},
		path = {},
		keyFor = layout.keys or {},
		keyOf = {},
		goal = layout.goal,
		order = layout.order,
		on = layout.on,
		plan = layout.plan,
		shows = layout.shows or {},
	}
	own(model, layout.goal, "choice", Model.HOME)
	own(model, layout.order, "order", Model.HOME)
	own(model, layout.on, "set", Model.HOME)
	addActivities(model, layout)
	addPages(model, layout.pages or {})
	for toggle, key in model.keyFor do
		check(model.byId[toggle] and model.byId[toggle].type == "toggle", toggle, "has a key but is not a toggle on screen")
		own(model, key, "key", model.path[toggle])
		model.keyOf[key] = toggle
	end
	for _, entry in settings.entries do
		check(model.path[entry.id], entry.id, "is a setting that is not shown anywhere")
		check(not (entry.risk and entry.default == true), entry.id, "is risky and on by default")
		local option = if entry.type == "choice" then Model.option(entry, entry.default) else nil
		check(not (option and option.risk), entry.id, "has a risky default")
	end
	return model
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

-- Moves id past its nearest neighbour that is on; the ones that are off keep out of the way.
function Model.move(order: { string }, on: { [string]: boolean }, id: string, direction: number): { string }
	local out = table.clone(order)
	local from = table.find(out, id)
	if not from then
		return out
	end
	local to = from + direction
	while out[to] and not on[out[to]] do
		to += direction
	end
	if out[to] then
		table.remove(out, from)
		table.insert(out, to, id)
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
