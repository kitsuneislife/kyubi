--!strict
-- Builds whatever the right side shows: the Farm page, a page of settings, or matches.
local Choice = require("./controls/choice")
local Field = require("./controls/field")
local Make = require("./make")
local Number = require("./controls/number")
local Plan = require("./plan")
local Row = require("./controls/row")
local Model = require("./model")
local Search = require("./search")
local Toggle = require("./controls/toggle")

local MAX_MATCHES = 30

export type Route = { page: string, query: string? }

local function fixed(width: number): (...any) -> number
	return function()
		return width
	end
end
local CONTROLS: { [string]: { build: any, width: any } } = {
	toggle = { build = Toggle.build, width = Toggle.width },
	number = { build = Number.build, width = Number.width },
	choice = { build = Choice.build, width = Choice.width },
	set = { build = Choice.build, width = Choice.width },
	key = { build = Field.key, width = fixed(140) },
	action = { build = Field.action, width = fixed(130) },
	info = { build = Field.info, width = fixed(0) },
}

local Page = {}
Page.__index = Page

function Page.new(ctx: any, scroll: any): any
	return setmetatable({
		ctx = ctx,
		scroll = scroll,
		refreshers = {},
		shape = "",
		route = { page = Model.HOME },
	}, Page)
end

local function heading(ctx: any, parent: any, text: string, link: string?, onLink: (() -> ())?)
	local frame = Make.box(parent)
	Make.pad(frame, 0, 14, 0, 2)
	Make.text(frame, text, { size = "section", weight = "ExtraBold" })
	if link and onLink then
		local b = Make.button(frame, link, { weight = "Regular", color = "mute" }, {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.fromScale(1, 0),
			Size = UDim2.fromOffset(0, if ctx.touch then 44 else 20),
			AutomaticSize = Enum.AutomaticSize.X,
		})
		Make.on(ctx.pageScope, b.Activated, onLink)
	end
end

function Page.addRow(self: any, setting: Model.Row, path: string?)
	local ctx = self.ctx
	local stores = ctx.model.settings.byId[setting.id] ~= nil
	local control = CONTROLS[setting.type]
	local row = Row(ctx, self.scroll, setting, control.width(ctx, setting), path)
	local show = control.build(ctx, row, setting)
	table.insert(self.refreshers, function()
		row.refresh()
		show(if stores then ctx:get(setting.id) else nil)
	end)
end

function Page.addRows(self: any, list: { Model.Placed })
	for _, item in list do
		if item.section then
			heading(self.ctx, self.scroll, item.section)
		else
			self:addRow(item.row)
		end
	end
end

function Page.buildMatches(self: any, query: string)
	local ctx, scroll = self.ctx, self.scroll
	local hits = Search.find(Search.index(ctx.model, function(id: string)
		return ctx:options(id)
	end), query)
	if #hits == 0 then
		heading(ctx, scroll, "No setting matches that")
		Make.text(scroll, "Try a word for what it does, like speed or boss.", { color = "mute" })
		return
	end
	heading(ctx, scroll, #hits .. (if #hits == 1 then " match" else " matches"))
	if #hits > MAX_MATCHES then
		Make.text(scroll, "Showing the first " .. MAX_MATCHES .. ". Another word narrows it.", { color = "mute" })
	end
	for i = 1, math.min(#hits, MAX_MATCHES) do
		self:addRow(hits[i], ctx.model.path[hits[i].id])
	end
end

function Page._shown(self: any): { Model.Placed }
	local ctx = self.ctx
	return Model.shown(ctx.model, self.route.page, function(id: string): boolean
		return ctx.store:status(id).shown
	end)
end

-- What the page is built from; when it changes the page is rebuilt instead of refreshed.
function Page._shape(self: any): string
	if self.route.query then
		return ""
	end
	local parts = { if self.route.page == Model.HOME then Plan.shape(self.ctx) else "" }
	for _, item in self:_shown() do
		table.insert(parts, item.section or item.row.id)
	end
	return table.concat(parts, "|")
end

function Page.build(self: any)
	local ctx, scroll, route = self.ctx, self.scroll, self.route
	ctx.pageScope:clean()
	ctx.pageScope = ctx.scope:child("page")
	Make.clear(scroll)
	self.refreshers, self.shape = {}, self:_shape()
	if route.query then
		self:buildMatches(route.query)
	else
		if route.page == Model.HOME then
			self.refreshers = Plan.build(ctx, scroll, function(...)
				heading(ctx, ...)
			end)
		end
		self:addRows(self:_shown())
	end
	-- Children are laid out in the order they were made.
	for i, child in scroll:GetChildren() do
		if child:IsA("GuiObject") then
			child.LayoutOrder = i
		end
	end
end

function Page.refresh(self: any)
	if self.shape ~= self:_shape() then
		self:build()
	end
	for _, refresh in self.refreshers do
		refresh()
	end
end

function Page.go(self: any, route: Route)
	self.route = route
	self:build()
	self.scroll.CanvasPosition = Vector2.zero
	self:refresh()
end

return Page
