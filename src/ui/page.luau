--!strict
-- Builds whatever the right side shows: the plan, one activity, a page of settings, or matches.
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

export type Route = { page: string, activity: string?, query: string? }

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
		index = Search.index(ctx.model),
		refreshers = {},
		shape = nil,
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

function Page.buildActivity(self: any, activity: Model.Activity)
	local ctx, scroll = self.ctx, self.scroll
	local top = Make.box(scroll)
	Make.pad(top, 0, 10, 0, 2)
	local back = Make.button(top, "Back", { color = "mute", weight = "Regular" }, {
		Size = UDim2.fromOffset(44, ctx.size.control),
	})
	Make.on(ctx.pageScope, back.Activated, function()
		ctx.go({ page = Model.HOME })
	end)
	Make.text(top, activity.name, { size = "title", weight = "ExtraBold" }, {
		Position = UDim2.fromOffset(54, 0),
		Size = UDim2.new(1, -130, 0, ctx.size.control),
		TextYAlignment = Enum.TextYAlignment.Center,
	})
	if activity.toggle then
		local side = Make.new("Frame", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.fromScale(1, 0),
			Size = UDim2.fromOffset(if ctx.touch then 62 else 54, ctx.size.control),
			Parent = top,
		})
		local show = Toggle.of(ctx, side, activity.toggle)
		table.insert(self.refreshers, function()
			show(ctx:get(activity.toggle))
		end)
	end
	Make.text(scroll, activity.about, { color = "mute" })
	local now = Make.text(scroll, "", { weight = "SemiBold" })
	table.insert(self.refreshers, function()
		local live = ctx.status.activities[activity.id]
		local on = if activity.toggle then ctx:get(activity.toggle) else table.find((ctx:plan()), activity.id) ~= nil
		now.Text = "Right now: " .. (if live and live.text then live.text elseif on then "ready" else "not in use")
	end)
	local rows = ctx.model.activityRows[activity.id]
	self:addRows(rows)
	if #rows == 0 then
		Make.text(scroll, "Nothing else to set here.", { color = "mute" })
	end
end

function Page.buildMatches(self: any, query: string)
	local ctx, scroll = self.ctx, self.scroll
	local hits = Search.find(self.index, query)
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

function Page.build(self: any)
	local ctx, scroll, route = self.ctx, self.scroll, self.route
	ctx.pageScope:clean()
	ctx.pageScope = ctx.scope:child("page")
	Make.clear(scroll)
	self.refreshers, self.shape = {}, nil
	if route.query then
		self:buildMatches(route.query)
	elseif route.activity then
		self:buildActivity(ctx.model.activityById[route.activity])
	elseif route.page == Model.HOME then
		self.shape = Plan.shape(ctx)
		local rest = Plan.build(ctx, scroll, function(...)
			heading(ctx, ...)
		end, function(list)
			self:addRows(list)
		end)
		table.move(rest, 1, #rest, #self.refreshers + 1, self.refreshers)
	else
		self:addRows(ctx.model.pageRows[route.page])
	end
	-- Children are laid out in the order they were made.
	for i, child in scroll:GetChildren() do
		if child:IsA("GuiObject") then
			child.LayoutOrder = i
		end
	end
end

function Page.refresh(self: any)
	if self.shape and self.shape ~= Plan.shape(self.ctx) then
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
