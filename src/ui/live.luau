--!strict
--[[
	The live plane: what is running, why, what comes next, and the one large button.
	Its colour is the state, so it reads from the corner of the eye. Questions appear here too,
	in place of the status, so nothing ever covers the page. The strip is the same information
	in one line for when the window is shrunk.
]]
local TweenService = game:GetService("TweenService")

local Format = require("./format")
local Make = require("./make")
local Theme = require("./theme")

export type Question = { title: string, text: string?, label: string?, done: ((boolean) -> ())? }

local Live = {}
Live.__index = Live

local function paint(ctx: any, frame: any, token: string)
	local color = Make.color(token)
	if ctx:menu("UiReduceMotion", false) then
		frame.BackgroundColor3 = color
	else
		TweenService:Create(frame, TweenInfo.new(Theme.fade), { BackgroundColor3 = color }):Play()
	end
end

local function sessionText(session: { any }, columns: number): string
	local lines, line = {}, {}
	for i, item in session do
		table.insert(line, "<b>" .. Format.escape(tostring(item.text)) .. "</b> " .. Format.escape(item.label))
		if #line == columns or i == #session then
			table.insert(lines, table.concat(line, "    "))
			line = {}
		end
	end
	return table.concat(lines, "\n")
end

-- State word, headline, progress, why and next, from top to bottom.
local function buildStory(ctx: any, parent: any): any
	local story = Make.box(parent)
	Make.list(story, 8)
	local heading = Make.box(story, { LayoutOrder = 1 })
	Make.list(heading, 0)
	local meter = Make.box(story, { LayoutOrder = 2 })
	local track = Make.new("Frame", {
		Position = UDim2.fromOffset(0, 19),
		Size = UDim2.new(1, 0, 0, 6),
		BackgroundTransparency = 0.78,
		Parent = meter,
	})
	return {
		frame = story,
		word = Make.text(heading, "", { weight = "Medium" }, { LayoutOrder = 1 }),
		headline = Make.text(heading, "", { weight = "ExtraBold" }, { LayoutOrder = 2, TextSize = ctx.size.headline }),
		meter = meter,
		meterLabel = Make.text(meter, "", { size = "small" }),
		meterValue = Make.text(meter, "", { size = "small" }, { TextXAlignment = Enum.TextXAlignment.Right }),
		track = track,
		fill = Make.new("Frame", { Size = UDim2.fromScale(0, 1), Parent = track }),
		why = Make.text(story, "", {}, { LayoutOrder = 3 }),
		nextUp = Make.text(story, "", {}, { LayoutOrder = 4 }),
	}
end

local function buildFoot(parent: any, height: number): (any, any)
	local foot = Make.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, height),
		Parent = parent,
	})
	local main = Make.button(foot, "", { back = "gold", color = "ink", weight = "Bold", size = "name" })
	local cancel = Make.button(foot, "Cancel", { back = "ink", color = "bone", weight = "Bold", size = "name" }, {
		Size = UDim2.new(0.5, -4, 1, 0),
		Visible = false,
	})
	return main, cancel
end

function Live.new(ctx: any, parent: any): any
	local touch = ctx.touch
	local frame = Make.new("Frame", {
		Name = "Live",
		Size = UDim2.new(0, ctx.size.plane, 1, 0),
		BackgroundColor3 = Make.color("deep"),
		Parent = parent,
	})
	Make.corner(frame, 5)
	Make.pad(frame, 16, if touch then 10 else 14, 16, 14)

	-- Name bar: also the handle that moves the window.
	local handleHeight, buttonHeight = if touch then 24 else 30, if touch then 44 else 38
	local handle = Make.new("TextButton", {
		Name = "Handle",
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, handleHeight),
		Parent = frame,
	})
	local brand = Make.text(handle, "kyubi", { weight = "Bold" })
	local place = Make.text(handle, ctx.game, { size = "small" }, { TextXAlignment = Enum.TextXAlignment.Right })
	local top = Make.new("Frame", {
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		Position = UDim2.fromOffset(0, handleHeight),
		Size = UDim2.new(1, 0, 1, -(handleHeight + buttonHeight + 10)),
		Parent = frame,
	})
	local story = buildStory(ctx, top)
	local session = Make.text(top, "", { size = "small" }, {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		RichText = true,
	})
	local main, cancel = buildFoot(frame, buttonHeight)
	local self = setmetatable({
		ctx = ctx, frame = frame, handle = handle, top = top, story = story, session = session,
		main = main, cancelButton = cancel, question = nil :: Question?,
		texts = {
			brand, place, story.word, story.headline, story.meterLabel, story.meterValue,
			story.why, story.nextUp, session,
		},
	}, Live) :: any
	Make.on(ctx.scope, story.frame:GetPropertyChangedSignal("AbsoluteSize"), function() self:fit() end)
	Make.on(ctx.scope, top:GetPropertyChangedSignal("AbsoluteSize"), function() self:fit() end)
	Make.on(ctx.scope, cancel.Activated, function() self:answer(false) end)
	Make.on(ctx.scope, main.Activated, function()
		if self.question then
			self:answer(true)
		else
			ctx:act(ctx.status.action)
		end
	end)
	return self
end

-- The story and the session never overlap: on a short screen the session gives way.
function Live.fit(self: any)
	local needed = self.story.frame.AbsoluteSize.Y + self.session.AbsoluteSize.Y + 8
	self.session.Visible = self.question == nil and needed <= self.top.AbsoluteSize.Y
end

function Live.paintAll(self: any)
	local look = (Theme.plane :: any)[if self.question then "attention" else self.ctx.status.state]
	paint(self.ctx, self.frame, look.back)
	for _, label in self.texts do
		label.TextColor3 = Make.color(look.text)
	end
	self.story.track.BackgroundColor3 = Make.color(look.text)
	self.story.fill.BackgroundColor3 = Make.color(look.text)
	self.main.BackgroundColor3 = Make.color(look.button)
	self.main.TextColor3 = Make.color(look.buttonText)
end

function Live.refresh(self: any)
	local status, asked, story = self.ctx.status, self.question, self.story
	self:paintAll()
	story.word.Text = if asked then "Please confirm" else status.word
	story.headline.Text = if asked then asked.title else status.headline
	story.why.Text = if asked then asked.text or "" else status.why
	story.nextUp.Text = if asked then "" else status.nextUp
	story.why.Visible = story.why.Text ~= ""
	story.nextUp.Visible = story.nextUp.Text ~= ""
	self.main.Text = if asked then asked.label or "Yes" else status.action.label
	self.main.Size = if asked then UDim2.new(0.5, -4, 1, 0) else UDim2.fromScale(1, 1)
	self.main.Position = if asked then UDim2.new(0.5, 4, 0, 0) else UDim2.new()
	self.cancelButton.Visible = asked ~= nil

	local progress = if asked then nil else status.progress
	story.meter.Visible = progress ~= nil
	if progress then
		story.meterLabel.Text = progress.label
		story.meterValue.Text = progress.text
		story.fill.Size = UDim2.fromScale(progress.ratio, 1)
	end
	self.session.Text = sessionText(status.session, if self.ctx.touch then 2 else 1)
	self:fit()
end

function Live.answer(self: any, yes: boolean)
	local asked = self.question
	if asked then
		self.question = nil
		self.ctx.dim(false)
		self:refresh()
		self.ctx:guard(asked.title, asked.done, yes)
	end
end

-- A new question answers the old one with no.
function Live.ask(self: any, asked: Question)
	self:answer(false)
	self.question = asked
	self.ctx.dim(true)
	self:refresh()
end

-- The shrunk window. Returns { frame, open, refresh }.
function Live.strip(ctx: any, parent: any): any
	local height = if ctx.touch then 44 else 32
	local frame = Make.new("Frame", {
		Name = "Strip",
		Size = UDim2.fromOffset(0, height + 10),
		AutomaticSize = Enum.AutomaticSize.X,
		Active = true,
		Visible = false,
		Parent = parent,
	})
	Make.corner(frame, 4)
	Make.pad(frame, 14, 5, 5, 5)
	Make.list(frame, 12, {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
	})
	local function label(order: number, weight: string): any
		return Make.text(frame, "", { weight = weight, size = "name" }, {
			LayoutOrder = order,
			Size = UDim2.new(),
			AutomaticSize = Enum.AutomaticSize.XY,
			TextWrapped = false,
		})
	end
	local function button(order: number, text: string): any
		local b = Make.button(frame, text, { back = "ink", weight = "Bold" }, {
			LayoutOrder = order,
			Size = UDim2.fromOffset(0, height),
			AutomaticSize = Enum.AutomaticSize.X,
		})
		Make.pad(b, 12, 0)
		return b
	end
	local headline, detail = label(1, "ExtraBold"), label(2, "Regular")
	local main, open = button(3, ""), button(4, "Open")
	Make.on(ctx.scope, main.Activated, function()
		ctx:act(ctx.status.action)
	end)

	local strip = { frame = frame, open = open }
	function strip.refresh()
		local status = ctx.status
		local look = (Theme.plane :: any)[status.state]
		paint(ctx, frame, look.back)
		headline.Text = status.headline
		headline.TextColor3 = Make.color(look.text)
		detail.Text = if status.progress then status.progress.text else status.word
		detail.TextColor3 = Make.color(look.text)
		main.Text = status.action.label
		for _, b: any in { main, open } do
			b.BackgroundColor3 = Make.color(look.button)
			b.TextColor3 = Make.color(look.buttonText)
		end
	end
	return strip
end

return Live
