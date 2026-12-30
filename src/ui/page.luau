--!strict
-- The content: the open tab or the search results, as two columns of boxes. It is rebuilt when the
-- rows change, and otherwise only told to read its values again.
local Make = require("./make")
local Model = require("./model")
local buildRow = require("./row")
local Schema = require("../core/settings-schema")
local Search = require("./search")
local Special = require("./special")

type Box = { title: string, rows: { any }, link: string? }

local ONE_COLUMN_UNDER = 480 -- pixels at scale 1
local ONE_COLUMN_UNDER_PC = 600 -- a number row there has a slider too, which takes 170 pixels from its name

local Page = {}
Page.__index = Page

function Page.new(ctx: any, scroll: any): any
	return setmetatable({ ctx = ctx, scroll = scroll, key = nil :: string?, shows = {}, width = 0 }, Page)
end

local function text(ctx: any, parent: any, words: string, order: number, back: string?): any
	local label = Make.text(parent, words, { size = ctx.size.small, color = if back then "why" else "mute" }, {
		LayoutOrder = order,
		BackgroundTransparency = if back then 0 else 1,
		BackgroundColor3 = Make.color(back or "box"),
	})
	Make.pad(label, 12, 6)
	return label
end

-- A box with its heading. Returns the frame and where the rows go.
local function frameOf(ctx: any, scope: any, parent: any, box: Box, order: number): (any, any)
	local frame = Make.box(parent, { Name = box.title, LayoutOrder = order, BackgroundTransparency = 0, BackgroundColor3 = Make.color("box") })
	Make.corner(frame, 6)
	Make.stroke(frame, "rule")
	Make.list(frame, 0)
	local head = Make.box(frame, { LayoutOrder = 1 })
	Make.pad(head, 12, 7)
	Make.text(head, box.title, { size = ctx.size.text, weight = "SemiBold" }, { Size = UDim2.fromScale(0.6, 0) })
	if box.link then
		local link = Make.button(head, box.link, { size = ctx.size.small, color = "accent" }, {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.fromScale(1, 0),
			Size = UDim2.fromScale(0.4, 1),
			TextXAlignment = Enum.TextXAlignment.Right,
		})
		Make.on(scope, link.Activated, function()
			ctx.go(box.link)
		end)
	end
	Make.rule(frame, { LayoutOrder = 2 })
	local body = Make.box(frame, { LayoutOrder = 3 })
	Make.list(body, 0)
	Make.pad(body, 0, 3)
	return frame, body
end

-- A part that draws itself again whenever its key changes. seen(false) means it has nothing to show.
function Page._special(self: any, parent: any, row: any, order: number, seen: (boolean) -> ())
	local ctx = self.ctx
	local part = Special[row.special]
	local holder = Make.box(parent, { Name = row.id, LayoutOrder = order })
	Make.list(holder, 0)
	local life: any = nil
	local drawn: string? = nil
	table.insert(self.shows, function()
		local key = part.key(ctx, row.arg)
		if key == drawn and life then
			return
		end
		drawn = key
		if life then
			life:clean()
		end
		life = ctx.pageScope:child("part")
		Make.clear(holder)
		seen(key ~= nil)
		if key then
			part.draw(ctx, life, holder, row.arg)
		end
	end)
end

function Page._box(self: any, parent: any, box: Box, order: number, search: boolean)
	local ctx = self.ctx
	local frame, body = frameOf(ctx, ctx.pageScope, parent, box, order)
	local lastNeed: string? = nil
	for i, row in box.rows do
		if row.type == "special" then
			self:_special(body, row, i * 2, function(on: boolean)
				frame.Visible = on
			end)
			lastNeed = nil
			continue
		end
		local above, below = box.rows[i - 1], box.rows[i + 1]
		local need = ctx:need(row.id)
		-- rows that wait for the same switch say so once, above them
		if need and need ~= lastNeed then
			local many = below and below.type ~= "special" and ctx:need(below.id) == need
			local whole = if string.sub(need, -1) == " " then need .. (if many then "these." else "this.") else need
			text(ctx, body, whole, i * 2 - 1, "need")
		end
		lastNeed = need
		table.insert(self.shows, buildRow(ctx, ctx.pageScope, body, row, {
			order = i * 2,
			search = search,
			said = above ~= nil and above.desc ~= nil and above.desc == row.desc,
			off = need ~= nil,
		}))
	end
end

-- On the tab of a goal that is not the chosen one: what it is, and the way to choose it.
function Page._goalCard(self: any, goal: string, tab: Model.Tab)
	local ctx = self.ctx
	local option = Model.option(ctx.model.byId[ctx.model.goal], goal)
	local chosen = ctx:goal()
	local about = option.about
	for _, box in if chosen.key ~= Schema.OFF then tab.columns[1] else {} do
		for _, row in box.rows do
			if row.shownFor and ctx.store:status(row.id).shown then
				about = "Your goal, " .. chosen.label .. ", uses the settings here too."
			end
		end
	end
	local card = Make.box(self.scroll, { Name = "GoalCard", LayoutOrder = 1, BackgroundTransparency = 0, BackgroundColor3 = Make.color("box") })
	Make.corner(card, 6)
	Make.stroke(card, "rule")
	Make.pad(card, 12, 9)
	local words = Make.box(card, { Size = UDim2.new(1, -110, 0, 0) })
	Make.list(words, 2)
	Make.text(words, option.label, { size = ctx.size.text, weight = "SemiBold" }, { LayoutOrder = 1 })
	Make.text(words, about, { size = ctx.size.small, color = "mute" }, { LayoutOrder = 2 })
	local set = Make.button(card, "Set as goal", { size = ctx.size.text, back = "control" }, {
		Name = "SetGoal",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(98, ctx.size.control),
	})
	Make.stroke(set, "edge")
	Make.on(ctx.pageScope, set.Activated, function()
		ctx:pickGoal(goal)
	end)
end

-- Results grouped by the box they live in, spread over two columns of about the same height.
function Page._results(self: any): { { Box } }
	local ctx = self.ctx
	local columns: { { Box } }, heights = { {}, {} }, { 0, 0 }
	local groups: { Box } = {}
	local index = Search.index(ctx.model, function(id: string)
		return ctx:options(id)
	end)
	for _, row in Search.find(index, ctx.query) do
		local tab, title = ctx.model.tabOf[row.id], ctx.model.boxOf[row.id]
		if row.id == ctx.model.goal then
			continue -- always on screen, at the top
		end
		local group: Box? = nil
		for _, box in groups do
			if box.title == title and box.link == tab then
				group = box
			end
		end
		if not group then
			group = { title = title, rows = {}, link = tab }
			table.insert(groups, group :: Box)
		end
		table.insert((group :: Box).rows, row)
	end
	for _, box in groups do
		local at = if heights[1] <= heights[2] then 1 else 2
		table.insert(columns[at], box)
		heights[at] += #box.rows + 1
	end
	return columns
end

function Page._single(self: any): boolean
	return self.width < (if self.ctx.touch then ONE_COLUMN_UNDER else ONE_COLUMN_UNDER_PC)
end

function Page._columns(self: any): { { Box } }
	return if self.ctx.query then self:_results() else self.ctx.model.tabByName[self.ctx.tab].columns :: any
end

-- What decides which rows there are and which of them can be used.
function Page._key(self: any, columns: { { Box } }): string
	local ctx = self.ctx
	local parts = { ctx.query or ctx.tab, ctx:goal().key, tostring(self:_single()) }
	for _, column in columns do
		for _, box in column do
			for _, row in box.rows do
				table.insert(parts, row.id .. (if row.type == "special" then "" else ctx:need(row.id) or ""))
			end
		end
	end
	return table.concat(parts, "|")
end

function Page._build(self: any, columns: { { Box } })
	local ctx = self.ctx
	ctx.pageScope:clean()
	ctx.pageScope = ctx.scope:child("page")
	Make.clear(self.scroll)
	self.shows = {}
	local tab: Model.Tab? = if ctx.query then nil else ctx.model.tabByName[ctx.tab]
	if tab and tab.goal and ctx:goal().key ~= tab.goal then
		self:_goalCard(tab.goal, tab)
	elseif tab and ctx.model.homes.stats == tab.name and ctx:goal().key == Schema.OFF then
		Make.corner(text(ctx, self.scroll, "Points are only spent while a goal runs.", 1, "need"))
	end
	local holder = Make.box(self.scroll, { Name = "Columns", LayoutOrder = 2 })
	if #columns[1] == 0 and #columns[2] == 0 then
		local _, body = frameOf(ctx, ctx.pageScope, holder, { title = "No setting matches", rows = {} }, 1)
		text(ctx, body, "Try a word for what it does, like speed, boss or heal.", 1)
		return
	end
	local single = self:_single()
	if single then
		Make.list(holder, 10)
	end
	for i, boxes in columns do
		local column = Make.box(holder, if single
			then { LayoutOrder = i }
			else { Position = UDim2.new((i - 1) / 2, (i - 1) * 5, 0, 0), Size = UDim2.new(0.5, -5, 0, 0) })
		Make.list(column, 10)
		for at, box in boxes do
			self:_box(column, box, at, ctx.query ~= nil)
		end
	end
end

function Page.refresh(self: any)
	local columns = self:_columns()
	local key = self:_key(columns)
	if key ~= self.key then
		self.key = key
		self:_build(columns)
	end
	for _, show in self.shows do
		show()
	end
end

-- Another tab or another search starts at the top.
function Page.top(self: any)
	self.scroll.CanvasPosition = Vector2.zero
end

function Page.fit(self: any, width: number)
	self.width = width
end

return Page
