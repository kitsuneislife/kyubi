--!strict
-- The line above the page: words for navigation, the search box, Shrink.
local Make = require("./make")
local Model = require("./model")

local SEARCH_DELAY = 0.12 -- seconds after the last letter
local SHRINK_WIDTH = 62

local Header = {}
Header.__index = Header

local function buildFind(ctx: any, parent: any): any
	local find = Make.new("TextBox", {
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = Make.color("field"),
		TextColor3 = Make.color("bone"),
		PlaceholderColor3 = Make.color("mute"),
		PlaceholderText = "Find a setting",
		Text = "",
		FontFace = Make.font(),
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		ClearTextOnFocus = false,
		Parent = parent,
	})
	Make.corner(find)
	Make.pad(find, 10, 0)
	return find
end

-- on.go(page), on.search(text or nil), on.shrink()
function Header.new(ctx: any, parent: any, height: number, on: any): any
	local nav = Make.new("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, height),
		Parent = parent,
	})
	Make.pad(nav, ctx.size.gap - 8, 0, 8, 0)
	local words = Make.new("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(0, 1),
		AutomaticSize = Enum.AutomaticSize.X,
		Parent = nav,
	})
	Make.list(words, 0, { FillDirection = Enum.FillDirection.Horizontal })
	local style: Make.Style = { back = "ground", weight = "Medium", size = "name", color = "mute" }
	local tabs = {}
	for i, name in { Model.HOME, table.unpack(ctx.model.pages) } do
		local tab = Make.button(words, name, style, {
			LayoutOrder = i,
			AutoButtonColor = false,
			Size = UDim2.fromScale(0, 1),
			AutomaticSize = Enum.AutomaticSize.X,
		})
		Make.pad(tab, 8, 0)
		tabs[name] = tab
		Make.on(ctx.scope, tab.Activated, function()
			on.go(name)
		end)
	end
	local shrink = Make.button(nav, "Shrink", style, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0, SHRINK_WIDTH, 1, 0),
	})
	Make.on(ctx.scope, shrink.Activated, on.shrink)
	local self = setmetatable({ ctx = ctx, words = words, tabs = tabs, find = buildFind(ctx, nav), turn = 0 }, Header) :: any
	Make.on(ctx.scope, self.find:GetPropertyChangedSignal("Text"), function()
		self:typed(on.search)
	end)
	return self
end

function Header.typed(self: any, search: (string?) -> ())
	self.turn += 1
	local turn = self.turn
	task.delay(SEARCH_DELAY, function()
		if turn ~= self.turn or self.ctx.scope:isClosed() then
			return
		end
		local text = string.match(self.find.Text, "^%s*(.-)%s*$")
		if text ~= "" then
			search(text)
		elseif self.find:IsFocused() then
			search(nil)
		end
	end)
end

function Header.clearSearch(self: any)
	self.find.Text = ""
end

function Header.mark(self: any, current: string?)
	for name, tab in self.tabs do
		tab.TextColor3 = Make.color(if name == current then "bone" else "mute")
		tab.FontFace = Make.font(if name == current then "ExtraBold" else "Medium")
	end
end

-- The search box takes whatever the words leave free.
function Header.fit(self: any, scale: number)
	local used = self.words.AbsoluteSize.X / scale + 8
	self.find.Position = UDim2.new(0, used, 0.5, 0)
	self.find.Size = UDim2.new(1, -(used + SHRINK_WIDTH + 8), 0, if self.ctx.touch then 44 else 30)
end

return Header
