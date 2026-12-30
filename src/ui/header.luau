--!strict
-- The title bar, which also moves the window, and under it what runs now with the goal and the main button.
local Controls = require("./controls")
local Format = require("./format")
local Make = require("./make")
local Schema = require("../core/settings-schema")

type Actions = { shrink: () -> (), close: () -> () }

local Header = { BAR = 74 }

-- Returns the handle that moves the window, and refresh().
function Header.title(ctx: any, parent: any, actions: Actions): (any, () -> ())
	local size = ctx.size
	local bar = Make.new("Frame", { Name = "Title", Active = true, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, size.title), Parent = parent })
	local names = Make.new("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(12, 0), Size = UDim2.new(1, -260, 1, 0), Parent = bar })
	Make.list(names, 8, { FillDirection = Enum.FillDirection.Horizontal, VerticalAlignment = Enum.VerticalAlignment.Center })
	local logo = Make.new("ImageLabel", { Name = "Logo", BackgroundTransparency = 1, Size = UDim2.fromOffset(32, 32), Visible = false, Parent = names })
	local function word(text: string, style: Make.Style, order: number): any
		return Make.text(names, text, style, { LayoutOrder = order, Size = UDim2.new(), AutomaticSize = Enum.AutomaticSize.XY, TextWrapped = false })
	end
	local name = word("kyubi", { size = 14, weight = "Bold" }, 1)
	word(ctx.game, { size = 13, color = "mute" }, 2)
	word(ctx.version, { size = 12, color = "hint" }, 3)
	local wide, high = if ctx.touch then 44 else 30, if ctx.touch then 34 else 26
	for i, item in { { "×", actions.close }, { "−", actions.shrink } } :: { { any } } do
		local b = Make.button(bar, item[1], { size = 18, back = "side", color = "mute" }, {
			Name = if i == 1 then "Close" else "Minimize",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -(6 + (i - 1) * wide), 0.5, 0),
			Size = UDim2.fromOffset(wide, high),
		})
		Make.on(ctx.scope, b.Activated, item[2])
	end
	local hint = Make.text(bar, "", { size = 12, color = "hint" }, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -(14 + wide * 2), 0, 0),
		Size = UDim2.new(0, 200, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextYAlignment = Enum.TextYAlignment.Center,
	})
	Make.rule(parent, { Position = UDim2.fromOffset(0, size.title - 1), ZIndex = 2 })
	return bar, function()
		logo.Visible = ctx.logo ~= nil
		logo.Image = ctx.logo or ""
		name.Visible = ctx.logo == nil -- the picture stands for the name
		local key = ctx:menu("UiHideKey", Schema.NO_KEY)
		hint.Text = if ctx.touch or key == Schema.NO_KEY then "" else Format.key(key) .. " hides this"
	end
end

local PILL = {
	working = { "accent", "ink" },
	attention = { "alert", "white" },
}

function Header.status(ctx: any, parent: any): () -> ()
	local size = ctx.size
	local bar = Make.new("Frame", { Name = "Status", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, Header.BAR), Parent = parent })
	local controls = size.goal + size.main + 8
	local function line(y: number, height: number, style: Make.Style, left: number): any
		return Make.text(bar, "", style, {
			Position = UDim2.fromOffset(12 + left, y),
			Size = UDim2.new(1, -(controls + 32 + left), 0, height),
			AutomaticSize = Enum.AutomaticSize.None,
			TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextYAlignment = Enum.TextYAlignment.Center,
		})
	end
	local pill = Make.text(bar, "", { size = 11.5, weight = "SemiBold" }, {
		Name = "State",
		Position = UDim2.fromOffset(12, 11),
		Size = UDim2.fromOffset(68, 17),
		AutomaticSize = Enum.AutomaticSize.None,
		BackgroundTransparency = 0,
		TextWrapped = false,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Center,
	})
	Make.corner(pill)
	local headline = line(9, 20, { size = 15, weight = "SemiBold" }, 76)
	local why = line(32, 15, { size = 12, color = "mute" }, 0)
	local nextUp = line(48, 15, { size = 12, color = "mute" }, 0)

	local top = (Header.BAR - size.status) / 2
	local showGoal = Controls.select(ctx, ctx.scope, bar, ctx.model.goal, {
		Name = "Goal",
		lead = "Goal",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -(12 + size.main + 8), 0, top),
		Size = UDim2.fromOffset(size.goal, size.status),
	}, {
		width = 290,
		pick = function(key: string)
			ctx:pickGoal(key)
		end,
	})
	local main = Make.button(bar, "", { size = 14, weight = "SemiBold", back = "accent", color = "ink" }, {
		Name = "Main",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, top),
		Size = UDim2.fromOffset(size.main, size.status),
	})
	Make.on(ctx.scope, main.Activated, function()
		ctx:act(ctx:view().action)
	end)
	Make.rule(bar, { AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1) })
	local progress = Make.new("Frame", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		BackgroundColor3 = Make.color("accent"),
		ZIndex = 2,
		Parent = bar,
	})

	return function()
		local view = ctx:view()
		local colors = PILL[view.state] or { "hover", "soft" }
		pill.Text = view.word
		pill.BackgroundColor3 = Make.color(colors[1])
		pill.TextColor3 = Make.color(colors[2])
		headline.Text = view.headline
		why.Text = view.why
		nextUp.Text = if view.nextUp ~= "" then "Next: " .. view.nextUp else ""
		showGoal()
		local pause, dead = view.action.id == "pause", view.state == "off"
		main.Text = view.action.label
		main.BackgroundColor3 = Make.color(if pause or dead then "control" else "accent")
		main.TextColor3 = Make.color(if pause then "text" elseif dead then "mute" else "ink")
		main.Interactable = not dead
		local ratio = if view.state == "working" and view.progress then view.progress.ratio else 0
		progress.Size = UDim2.new(ratio, 0, 0, 2)
	end
end

-- The small button that stays while the window is away. Returns it and refresh().
function Header.mini(ctx: any, gui: any): (any, () -> ())
	local button = Make.button(gui, "", { back = "side" }, {
		Name = "Mini",
		Size = UDim2.fromOffset(0, if ctx.touch then 44 else 36),
		AutomaticSize = Enum.AutomaticSize.X,
		Visible = false,
	})
	Make.stroke(button, "edge")
	Make.pad(button, 12, 0)
	Make.list(button, 8, { FillDirection = Enum.FillDirection.Horizontal, VerticalAlignment = Enum.VerticalAlignment.Center })
	local logo = Make.new("ImageLabel", {
		Name = "Logo",
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(32, 32),
		Visible = false,
		Parent = button,
	})
	local words = {}
	for i, weight in { "Bold", "Regular" } do
		words[i] = Make.text(button, if i == 1 then "kyubi" else "", { size = 13, weight = weight }, {
			LayoutOrder = i,
			Size = UDim2.new(),
			AutomaticSize = Enum.AutomaticSize.XY,
			TextWrapped = false,
		})
	end
	return button, function()
		local view = ctx:view()
		logo.Visible = ctx.logo ~= nil
		logo.Image = ctx.logo or ""
		words[1].Visible = ctx.logo == nil -- the picture stands for the name
		words[2].Text = view.word
		words[2].TextColor3 = Make.color(if view.state == "working" then "accent" elseif view.state == "attention" then "bad" else "mute")
	end
end

return Header
