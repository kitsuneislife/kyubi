--!strict
-- On or Off, written out. An optional key sits beside it on PC.
local Format = require("../format")
local Make = require("../make")
local Model = require("../model")
local Schema = require("../../core/settings-schema")

local Toggle = {}

-- The bare box, also used by the running order. Returns the function that shows a value.
function Toggle.box(ctx: any, parent: any, press: () -> ()): (boolean) -> ()
	local box = Make.button(parent, "", { back = "field", weight = "Bold" }, {
		LayoutOrder = 2,
		Size = UDim2.fromOffset(if ctx.touch then 62 else 54, ctx.size.control),
	})
	local edge = Make.new("UIStroke", {
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Color = Make.color("mute"),
		Transparency = 0.45,
		Parent = box,
	})
	Make.on(ctx.pageScope, box.Activated, press)
	return function(on: boolean)
		box.Text = if on then "On" else "Off"
		box.BackgroundColor3 = Make.color(if on then "gold" else "ground")
		box.TextColor3 = Make.color(if on then "ink" else "mute")
		edge.Enabled = not on
	end
end

-- The box of a toggle setting.
function Toggle.of(ctx: any, parent: any, id: string): (boolean) -> ()
	return Toggle.box(ctx, parent, function()
		ctx:request(id, not ctx:get(id))
	end)
end

function Toggle.width(ctx: any, setting: Model.Row): number
	return if ctx.model.keyFor[setting.id] and not ctx.touch then 160 else 62
end

function Toggle.build(ctx: any, row: any, setting: Model.Row): (any) -> ()
	local show = Toggle.of(ctx, row.side, setting.id)
	local keyId = ctx.model.keyFor[setting.id]
	if not keyId or ctx.touch then
		return show
	end
	local key = Make.button(row.side, "", { size = "small", weight = "Regular", color = "mute" }, {
		LayoutOrder = 1,
		Size = UDim2.fromOffset(0, ctx.size.control),
		AutomaticSize = Enum.AutomaticSize.X,
	})
	local function name()
		local bound = ctx:get(keyId)
		key.Text = "<u>" .. (if bound == Schema.NO_KEY then "Set key" else Format.key(bound)) .. "</u>"
	end
	Make.on(ctx.pageScope, key.Activated, function()
		key.Text = "Press a key"
		ctx.captureKey(keyId, name)
	end)
	return function(on: boolean)
		show(on)
		name()
	end
end

return Toggle
