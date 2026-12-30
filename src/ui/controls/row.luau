--!strict
-- The one row every setting uses: name, description with its default, risk, why it has no effect, control.
local Format = require("../format")
local Make = require("../make")
local Model = require("../model")
local Schema = require("../../core/settings-schema")

local function describe(setting: Model.Row): string
	local default = Format.default(setting)
	local about = setting.desc or ""
	if default then
		about ..= (if about == "" then "" else " ") .. default
	end
	return about
end

local function words(ctx: any, top: any, setting: Model.Row, width: number, path: string?): (any, any)
	local box = Make.box(top, { Size = UDim2.new(1, -(width + 14), 0, 0) })
	Make.list(box, 1)
	local order = 0
	local function add(text: string?, color: string): any
		order += 1
		if not text or text == "" then
			return nil
		end
		return Make.text(box, text, { size = "small", color = color }, { LayoutOrder = order })
	end
	Make.text(box, setting.label, { size = "name", weight = "SemiBold" }, { LayoutOrder = 0 })
	add(path, "mute")
	add(describe(setting), "mute")
	add(if setting.risk then "Risky. " .. setting.risk else nil, "warn")
	for _, option in setting.options or {} do
		if option.risk then
			add(option.label .. " is risky. " .. option.risk, "warn")
		end
	end
	local reason = add("-", "gold")
	local reset
	if setting.default ~= nil then
		reset = Make.button(box, "Back to default", { size = "small", weight = "Regular" }, {
			LayoutOrder = order + 1,
			Size = UDim2.fromOffset(0, if ctx.touch then 44 else 20),
			AutomaticSize = Enum.AutomaticSize.X,
			Visible = false,
		})
		Make.on(ctx.pageScope, reset.Activated, function()
			ctx:request(setting.id, setting.default)
		end)
	end
	return reason, reset
end

-- width is the space the control needs on the right; path is shown in search results.
return function(ctx: any, parent: any, setting: Model.Row, width: number, path: string?): any
	local frame = Make.box(parent, { Name = setting.id })
	Make.list(frame, 6)
	Make.pad(frame, 0, 8, 0, 0)
	local top = Make.box(frame, { LayoutOrder = 1 })
	local default = Model.default(setting)
	local reason, reset = words(ctx, top, setting, width, path)

	local place = {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(width, ctx.size.control),
		Parent = top,
	}
	local side = Make.new("Frame", place)
	Make.list(side, 8, {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Right,
		VerticalAlignment = Enum.VerticalAlignment.Center,
	})
	-- Dims a control that has no effect, and takes its presses when it is disabled.
	place.BackgroundTransparency = 0.4
	local cover = Make.new("Frame", place)
	cover.BackgroundColor3 = Make.color("ground")
	cover.ZIndex = 2
	local wide = Make.box(frame, { LayoutOrder = 2 })
	Make.new("Frame", {
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = Make.color("line"),
		Parent = frame,
	})

	local row = { side = side, wide = wide }
	function row.refresh()
		local text, disabled = ctx:blocked(setting.id)
		reason.Text = text or ""
		reason.Visible = text ~= nil
		cover.Visible = text ~= nil
		cover.Active = disabled
		wide.Visible = not disabled
		if reset then
			reset.Visible = not disabled and not Schema.equals(setting, ctx:get(setting.id), default)
		end
	end
	return row
end
