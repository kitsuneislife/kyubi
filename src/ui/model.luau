--!strict
--[[
	Where every setting is shown. Pure. A setting says itself what it is and where it belongs
	(core/settings-schema: page, section, key, shownFor); the layout adds what no setting can say.

	layout = {
		pages = { "Combat", "Setup" },    -- the order of the pages after Farm
		goal = "FarmGoal",                -- choice: the only switch that starts anything
		order = "FarmQueue",              -- order: the activities the player can arrange, first is most important
		on = "FarmQueueOn",               -- set: which of them the player's own order uses
		plan = function(get) end,         -- ids the goal runs, or nil when the player's own order is used
		activities = { { key, label, about } },  -- what a plan can name that is not in the order
		rows = { Extra },
	}
	Extra stores nothing: { type = "action", id, label, desc, button, confirm } or { type = "info", id, label },
	placed with `with = settingId` (after it and only shown with it; `before = true` puts it on top) or with `page` and `section`.
	build() refuses a layout that leaves a setting without a place, or turns something risky on.
]]
local Schema = require("../core/settings-schema")

export type Row = any -- a settings entry, or an extra row
export type Activity = { id: string, name: string, about: string }
export type Section = { title: string, rows: { Row } }
export type Placed = { section: string?, row: Row? }
export type Model = {
	settings: Schema.Schema,
	pages: { string },
	sections: { [string]: { Section } }, -- by page
	activityById: { [string]: Activity },
	rows: { Row }, -- everything
	byId: { [string]: Row },
	path: { [string]: string }, -- "Combat, Defence"
	keyFor: { [string]: string },
	keyOf: { [string]: string },
	goal: string?,
	order: string?,
	on: string?,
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

local function register(model: Model, row: Row, path: string)
	check(not model.path[row.id], row.id, "is shown twice")
	model.byId[row.id] = row
	model.path[row.id] = path
	table.insert(model.rows, row)
end

-- Settings that a control of their own shows: they get no row.
local function own(model: Model, id: string?, kind: string)
	if id then
		local entry = model.settings.byId[id]
		check(entry and entry.type == kind, id, "is not a setting of type " .. kind)
		register(model, entry, Model.HOME)
	end
end

local function sectionOf(model: Model, page: any, title: any, id: string): Section
	local list = model.sections[page]
	check(list, id, "is on a page that does not exist: " .. tostring(page))
	check(title, id, "has no section")
	for _, section in list do
		if section.title == title then
			return section
		end
	end
	local section = { title = title, rows = {} }
	table.insert(list, section)
	return section
end

local function addEntries(model: Model)
	for _, entry in model.settings.entries do
		check(not (entry.risk and entry.default == true), entry.id, "is risky and on by default")
		local option = if entry.type == "choice" then Model.option(entry, entry.default) else nil
		check(not (option and option.risk), entry.id, "has a risky default")
		if not model.path[entry.id] and not model.keyOf[entry.id] then
			check(entry.type ~= "order", entry.id, "is an order, which only the running order can show")
			local section = sectionOf(model, entry.page, entry.section, entry.id)
			table.insert(section.rows, entry)
			register(model, entry, entry.page :: any .. ", " .. section.title)
		end
	end
	for key, toggle in model.keyOf do
		register(model, model.settings.byId[key], model.path[toggle])
	end
end

local function addExtra(model: Model, extra: any)
	check(extra.id and extra.label, extra.id or extra.label, "has no id or label")
	check(extra.type == "action" or extra.type == "info", extra.id, "is neither an action nor information")
	check(extra.type == "info" or (extra.desc and extra.button), extra.id, "has no description or button text")
	check(not model.settings.byId[extra.id], extra.id, "has the id of a setting")
	local host = extra.with and model.settings.byId[extra.with]
	check(host or not extra.with, extra.id, "goes with a setting that does not exist")
	local page = if host then host.page else extra.page
	local section = sectionOf(model, page, if host then host.section else extra.section, extra.id)
	local at = #section.rows + 1
	if host then
		at = table.find(section.rows, host) :: number
		-- several rows of one setting keep the order they were written in
		while not extra.before and (section.rows[at] == host or (section.rows[at] or {}).with == extra.with) do
			at += 1
		end
	end
	table.insert(section.rows, at, extra)
	register(model, extra, page .. ", " .. section.title)
end

function Model.build(settings: Schema.Schema, layout: any): Model
	local model: Model = {
		settings = settings,
		pages = layout.pages or {},
		sections = { [Model.HOME] = {} },
		activityById = {},
		rows = {},
		byId = {},
		path = {},
		keyFor = {},
		keyOf = {},
		goal = layout.goal,
		order = layout.order,
		on = layout.on,
		plan = layout.plan,
	}
	for _, page in model.pages do
		check(not model.sections[page], page, "is a page twice")
		model.sections[page] = {}
	end
	for _, entry in settings.entries do
		if entry.key then
			model.keyFor[entry.id] = entry.key
			model.keyOf[entry.key] = entry.id
		end
	end
	own(model, layout.goal, "choice")
	own(model, layout.order, "order")
	own(model, layout.on, "set")
	addEntries(model)
	for _, extra in layout.rows or {} do
		addExtra(model, extra)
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

-- The rows of a page that belong to what the player chose, with a heading before each group.
function Model.shown(model: Model, page: string, isShown: (id: string) -> boolean): { Placed }
	local list: { Placed } = {}
	-- the goal has its own heading, and what refines it follows its plan directly
	local goal = if model.goal and page == Model.HOME then model.byId[model.goal].section else nil
	for _, section in model.sections[page] do
		local titled = section.title == goal
		for _, row in section.rows do
			local source = if model.settings.byId[row.id] then row.id else row.with
			if not source or isShown(source) then
				if not titled then
					titled = true
					table.insert(list, { section = section.title })
				end
				table.insert(list, { row = row })
			end
		end
	end
	return list
end

-- What a setting that is left out of its page belongs to: "Only used when Goal is Auto Raid".
function Model.usedWhen(model: Model, row: Row): string?
	local parts = {}
	for _, condition in row.shownFor or {} do
		local source = model.byId[condition.id]
		-- the player reads the order, not the set behind it
		local label = if condition.id == model.on then "the running order has" else source.label .. " is"
		local names = {}
		for _, key in condition.is do
			table.insert(names, Model.option(source, key).label)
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
