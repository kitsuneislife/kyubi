--!strict
-- One question over the window. done(yes) is always called, also when the window goes away.
local Make = require("./make")

local Dialog = {}
Dialog.__index = Dialog

function Dialog.new(ctx: any, frame: any): any
	return setmetatable({ ctx = ctx, frame = frame, life = nil :: any, done = nil :: any }, Dialog)
end

function Dialog.answer(self: any, yes: boolean): boolean
	local life, done = self.life, self.done
	if not life then
		return false
	end
	self.life, self.done = nil, nil
	life:clean()
	done(yes)
	return true
end

-- question = { title, text, label }
function Dialog.ask(self: any, question: any, done: (boolean) -> ())
	self:answer(false)
	local ctx = self.ctx
	local life = ctx.scope:child("question")
	self.life, self.done = life, done
	local shade = life:add(Make.new("TextButton", {
		Name = "Question",
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		BackgroundColor3 = Make.color("side"),
		BackgroundTransparency = 0.28,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 30,
		Parent = self.frame,
	}))
	Make.corner(shade, 8)
	local card = Make.box(shade, {
		Active = true,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(330, 0),
		BackgroundTransparency = 0,
		BackgroundColor3 = Make.color("raised"),
	})
	Make.corner(card, 6)
	Make.stroke(card, "track")
	Make.pad(card, 16, 14)
	Make.list(card, 6)
	Make.text(card, question.title, { size = 15, weight = "SemiBold" }, { LayoutOrder = 1 })
	Make.text(card, question.text or "", { color = "mute" }, { LayoutOrder = 2 })
	local high = ctx.size.control
	local bar = Make.new("Frame", { LayoutOrder = 3, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, high + 6), Parent = card })
	Make.list(bar, 8, {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Right,
		VerticalAlignment = Enum.VerticalAlignment.Bottom,
	})
	local function button(text: string, yes: boolean)
		local b = Make.button(bar, text, {
			back = if yes then "accent" else "control",
			color = if yes then "ink" else "text",
			weight = if yes then "SemiBold" else "Regular",
		}, {
			LayoutOrder = if yes then 2 else 1,
			Size = UDim2.fromOffset(0, high),
			AutomaticSize = Enum.AutomaticSize.X,
		})
		Make.pad(b, 14, 0)
		Make.on(life, b.Activated, function()
			self:answer(yes)
		end)
	end
	button("Cancel", false)
	button(question.label or "Yes", true)
end

return Dialog
