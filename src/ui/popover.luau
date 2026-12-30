--!strict
-- The list a select opens: one choice closes it, a set stays open. One list at a time.
local UserInputService = game:GetService("UserInputService")
local Make = require("./make")

local MAX_HEIGHT = 300
local SEARCH_FROM = 9 -- options
local SHORT = 14 -- an "about" shorter than this sits at the right of its option

export type List = {
	id: string,
	width: number?,
	pick: ((key: string) -> ())?, -- instead of saving the choice
}

local Popover = {}
Popover.__index = Popover

function Popover.new(ctx: any, frame: any): any
	return setmetatable({ ctx = ctx, frame = frame, life = nil :: any }, Popover)
end

-- The same text for the same options
local function mark(options: { any }): string
	local parts = {}
	for i, option in options do
		parts[i] = table.concat({ option.key, option.label, option.about or "", option.risk or "", tostring(option.available) }, "\0")
	end
	return table.concat(parts, "\n")
end

function Popover.close(self: any): boolean
	local life = self.life
	if life then
		self.life = nil
		life:clean()
	end
	return life ~= nil
end

local function buildCard(self: any, life: any, anchor: any, list: List, count: number): (any, number)
	local ctx, frame = self.ctx, self.frame
	-- a press outside only closes the list
	local catcher = life:add(Make.new("TextButton", {
		Text = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		Selectable = false,
		Position = UDim2.fromScale(-2, -2),
		Size = UDim2.fromScale(5, 5),
		ZIndex = 20,
		Parent = frame,
	}))
	Make.on(life, catcher.Activated, function()
		self:close()
	end)
	local scale = ctx.scale
	local function place(at: any): (number, number)
		return (at.X - frame.AbsolutePosition.X) / scale, (at.Y - frame.AbsolutePosition.Y) / scale
	end
	local x, top = place(anchor.AbsolutePosition)
	local width = list.width or anchor.AbsoluteSize.X / scale
	local bottom = top + anchor.AbsoluteSize.Y / scale
	local frameWidth, frameHeight = frame.AbsoluteSize.X / scale, frame.AbsoluteSize.Y / scale
	local below, above = frameHeight - bottom - 12, top - 12
	local up = below < math.min(count * 30, 200) and above > below
	local card = life:add(Make.new("Frame", {
		Name = "List",
		Active = true,
		AnchorPoint = Vector2.new(0, if up then 1 else 0),
		Position = UDim2.fromOffset(math.clamp(x, 6, math.max(6, frameWidth - width - 6)), if up then top - 4 else bottom + 4),
		Size = UDim2.fromOffset(width, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Make.color("raised"),
		ZIndex = 21,
		Parent = frame,
	}))
	Make.corner(card, 6)
	Make.stroke(card, "track")
	Make.pad(card, 4, 4)
	Make.list(card, 4)
	return card, math.clamp(if up then above else below, 80, MAX_HEIGHT)
end

function Popover.open(self: any, anchor: any, list: List)
	self:close()
	local ctx = self.ctx
	local setting = ctx.model.byId[list.id]
	local many = setting.type == "set"
	local options = ctx:options(list.id)
	local life = ctx.scope:child("list")
	self.life = life
	self.shown = { anchor = anchor, list = list, mark = mark(options) }
	local card, room = buildCard(self, life, anchor, list, #options)

	local function choose(key: string)
		if many then
			local chosen = table.clone(ctx:get(list.id))
			chosen[key] = if chosen[key] then nil else true
			ctx:request(list.id, chosen)
			return
		end
		self:close()
		if list.pick then
			list.pick(key)
		else
			ctx:request(list.id, key)
		end
	end

	local find: any
	if #options >= SEARCH_FROM then
		find = Make.new("TextBox", {
			LayoutOrder = 1,
			Size = UDim2.new(1, 0, 0, ctx.size.control),
			BackgroundColor3 = Make.color("control"),
			TextColor3 = Make.color("text"),
			PlaceholderText = "Search",
			PlaceholderColor3 = Make.color("hint"),
			FontFace = Make.font(),
			TextSize = ctx.size.text,
			TextXAlignment = Enum.TextXAlignment.Left,
			ClearTextOnFocus = false,
			Text = "",
			Parent = card,
		})
		Make.corner(find)
		Make.pad(find, 8, 0)
	end
	local foot = if many then 34 else 0
	local scroll = Make.new("ScrollingFrame", {
		LayoutOrder = 2,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 0),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = Make.color("group"),
		Parent = card,
	})
	self.shown.find, self.shown.scroll = find, scroll
	local layout = Make.list(scroll, 0)
	local function fit()
		local tall = room - foot - (if find then ctx.size.control + 4 else 0)
		scroll.Size = UDim2.new(1, 0, 0, math.clamp(layout.AbsoluteContentSize.Y / ctx.scale, ctx.size.control, tall))
	end
	Make.on(life, layout:GetPropertyChangedSignal("AbsoluteContentSize"), fit)

	local marks = {}
	local none = Make.text(
		scroll,
		if #options == 0 then "Nothing to choose from yet." else "Nothing with that name.",
		{ size = ctx.size.small, color = "mute" },
		{ Visible = #options == 0 }
	)
	Make.pad(none, 8, 6)
	for i, option in options do
		local item = Make.button(scroll, "", { back = "raised" }, {
			LayoutOrder = i,
			Size = UDim2.fromScale(1, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
		})
		Make.pad(item, 8, if ctx.touch then 9 else 5)
		Make.list(item, 1)
		local head = Make.box(item, { LayoutOrder = 1 })
		marks[option.key] = Make.text(head, "", { size = ctx.size.text, color = "accent" }, { Size = UDim2.fromOffset(16, 0) })
		local about = option.risk or option.about
		local short = about and not option.risk and #about < SHORT
		Make.text(head, option.label, { size = ctx.size.text, color = if option.available == false then "mute" else "text" }, {
			Position = UDim2.fromOffset(18, 0),
			Size = UDim2.new(1, if short then -98 else -18, 0, 0),
		})
		if short then
			Make.text(head, about, { size = ctx.size.small, color = "mute" }, {
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.fromScale(1, 0),
				Size = UDim2.fromOffset(80, 0),
				TextXAlignment = Enum.TextXAlignment.Right,
			})
		elseif about then
			local under = Make.text(item, about, { size = ctx.size.small, color = if option.risk then "bad" else "mute" }, { LayoutOrder = 2 })
			Make.pad(under, 18, 0, 0, 0)
		end
		Make.on(life, item.Activated, function()
			choose(option.key)
		end)
		if find then
			Make.on(life, find:GetPropertyChangedSignal("Text"), function()
				item.Visible = string.find(string.lower(option.label), string.lower(find.Text), 1, true) ~= nil
			end)
		end
	end
	if find then
		Make.on(life, find:GetPropertyChangedSignal("Text"), function()
			local any = false
			for _, option in options do
				any = any or string.find(string.lower(option.label), string.lower(find.Text), 1, true) ~= nil
			end
			none.Visible = not any
		end)
	end

	local count: any
	if many then
		local bar = Make.new("Frame", { LayoutOrder = 3, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 28), Parent = card })
		count = Make.text(bar, "", { size = ctx.size.small, color = "mute" }, {
			Position = UDim2.fromOffset(8, 0),
			Size = UDim2.new(1, -120, 1, 0),
			TextYAlignment = Enum.TextYAlignment.Center,
		})
		for i, name in { "All", "None" } do
			local button = Make.button(bar, name, { size = ctx.size.small, back = "control" }, {
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, (i - 2) * 56, 0, 0),
				Size = UDim2.fromOffset(52, 28),
			})
			Make.on(life, button.Activated, function()
				local all = {}
				for _, option in if name == "All" then options else {} do
					all[option.key] = true
				end
				ctx:request(list.id, all)
			end)
		end
	end

	local function show()
		local value = ctx:get(list.id)
		local chosen = 0
		for _, option in options do
			local on = value == option.key or (many and value[option.key] == true)
			marks[option.key].Text = if on then "✓" else ""
			chosen += if on then 1 else 0
		end
		if count then
			count.Text = chosen .. " chosen"
		end
	end
	life:add(ctx.store:onChanged(list.id, show))
	show()
	fit()
end

-- Shows the options as they are now, where the player was in the list.
function Popover.refresh(self: any)
	local shown = self.life and self.shown
	if not shown or mark(self.ctx:options(shown.list.id)) == shown.mark then
		return
	elseif not shown.anchor:IsDescendantOf(self.frame) then
		self:close()
		return
	end
	local text = if shown.find then shown.find.Text else ""
	local typing = shown.find and UserInputService:GetFocusedTextBox() == shown.find
	local at = shown.scroll.CanvasPosition
	self:open(shown.anchor, shown.list)
	local find = self.shown.find
	if find then
		find.Text = text
		if typing then
			find:CaptureFocus()
		end
	end
	self.shown.scroll.CanvasPosition = at
end

return Popover
