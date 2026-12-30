--!strict
-- The search box and every tab, under small group names. Info stays at the foot.
local Make = require("./make")
local Schema = require("../core/settings-schema")

local Sidebar = {}
Sidebar.__index = Sidebar

local function groupName(parent: any, name: string, order: number)
	local line = Make.new("Frame", { LayoutOrder = order, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 23), Parent = parent })
	local label = Make.text(line, name, { size = 11, color = "group" }, {
		Position = UDim2.fromOffset(6, 7),
		Size = UDim2.fromOffset(0, 14),
		AutomaticSize = Enum.AutomaticSize.X,
		TextWrapped = false,
	})
	Make.pad(label, 0, 0, 8, 0)
	-- the rule fills what the name leaves: it lies under the name, whose background hides it
	label.BackgroundTransparency = 0
	label.BackgroundColor3 = Make.color("side")
	label.ZIndex = 2
	Make.rule(line, { Position = UDim2.fromOffset(6, 14), Size = UDim2.new(1, -12, 0, 1) })
end

function Sidebar._tab(self: any, parent: any, tab: any, order: number)
	local ctx = self.ctx
	local button = Make.button(parent, tab.name, { size = ctx.size.tabText, back = "side", color = "soft" }, {
		Name = tab.name,
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, ctx.size.tab),
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	Make.pad(button, if tab.group then 14 else 8, 0, 8)
	self.tabs[tab.name] = button
	self.marks[tab.name] = Make.text(button, "Goal", { size = 11.5, color = "accent" }, {
		Size = UDim2.fromScale(1, 1),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextYAlignment = Enum.TextYAlignment.Center,
		Visible = false,
	})
	Make.on(ctx.scope, button.Activated, function()
		ctx.go(tab.name)
	end)
end

function Sidebar._search(self: any, frame: any, actions: any)
	local ctx = self.ctx
	local find = Make.new("TextBox", {
		Name = "Search",
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.new(1, -16, 0, if ctx.touch then 34 else 28),
		BackgroundColor3 = Make.color("control"),
		TextColor3 = Make.color("text"),
		PlaceholderText = if ctx.touch then "Search" else "Search settings",
		PlaceholderColor3 = Make.color("hint"),
		FontFace = Make.font(),
		TextSize = ctx.size.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ClearTextOnFocus = false,
		Text = "",
		Parent = frame,
	})
	Make.corner(find)
	Make.stroke(find, "edge")
	Make.pad(find, 8, 0, 26)
	local clear = Make.button(find, "×", { size = 16, color = "mute" }, {
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0, 24, 1, 0),
		Visible = false,
	})
	Make.on(ctx.scope, clear.Activated, function()
		find.Text = ""
	end)
	Make.on(ctx.scope, find:GetPropertyChangedSignal("Text"), function()
		local words = string.match(find.Text, "^%s*(.-)%s*$") :: string
		clear.Visible = find.Text ~= ""
		actions.search(if words ~= "" then words else nil)
	end)
	self.find = find
end

function Sidebar.new(ctx: any, parent: any, actions: { search: (string?) -> () }): any
	local size = ctx.size
	local self: any = setmetatable({ ctx = ctx, tabs = {}, marks = {} }, Sidebar)
	local frame = Make.new("Frame", {
		Name = "Sidebar",
		BackgroundColor3 = Make.color("side"),
		Position = UDim2.fromOffset(0, size.title),
		Size = UDim2.new(0, size.side, 1, -size.title),
		Parent = parent,
	})
	Make.corner(frame, 8)
	self:_search(frame, actions)
	local foot = size.tab + 13
	local top = if ctx.touch then 48 else 40
	local scroll = Make.new("ScrollingFrame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, top),
		Size = UDim2.new(1, 0, 1, -(top + foot)),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 3,
		ScrollBarImageColor3 = Make.color("track"),
		Parent = frame,
	})
	Make.pad(scroll, 8, 0)
	Make.list(scroll, 0)
	local pinned = Make.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, foot),
		Parent = frame,
	})
	Make.pad(pinned, 8, 6)
	Make.rule(pinned, { Position = UDim2.fromOffset(0, -6) })
	local group: string? = nil
	for i, tab in ctx.model.tabs do
		if tab.group and tab.group ~= group then
			group = tab.group
			groupName(scroll, tab.group, i * 2 - 1)
		end
		self:_tab(if tab.pinned then pinned else scroll, tab, i * 2)
	end
	return self
end

function Sidebar.refresh(self: any)
	local ctx = self.ctx
	local goal = ctx:goal().key
	for _, tab in ctx.model.tabs do
		local open = tab.name == ctx.tab and not ctx.query
		local button = self.tabs[tab.name]
		button.BackgroundColor3 = Make.color(if open then "active" else "side")
		button.TextColor3 = Make.color(if open then "white" else "soft")
		self.marks[tab.name].Visible = goal ~= Schema.OFF and tab.goal == goal
	end
end

function Sidebar.clearSearch(self: any)
	if self.find.Text ~= "" then
		self.find.Text = ""
	end
end

return Sidebar
