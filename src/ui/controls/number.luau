--!strict
-- A number: drag it, step it on touch, or type it.
local drag = require("../drag")
local Format = require("../format")
local Layout = require("../layout")
local Make = require("../make")
local Model = require("../model")
local Schema = require("../../core/settings-schema")

local Number = {}

local function ratioOf(setting: Model.Row, value: number): number
	return Layout.ratio(value, setting.min :: number, setting.max :: number)
end

function Number.width(): number
	return 120
end

-- The track with a mark where the default sits. Returns it and a function that shows a value.
local function buildTrack(ctx: any, lane: any, setting: Model.Row, inset: number): (any, (number) -> ())
	local thumbWidth = if ctx.touch then 20 else 12
	local track = Make.new("TextButton", {
		Text = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(inset + thumbWidth / 2, 0),
		Size = UDim2.new(1, -(inset * 2 + thumbWidth), 1, 0),
		Parent = lane,
	})
	local function bar(token: string): any
		return Make.new("Frame", {
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.fromScale(0, 0.5),
			Size = UDim2.new(1, 0, 0, 4),
			BackgroundColor3 = Make.color(token),
			Parent = track,
		})
	end
	bar("field")
	local fill = bar("gold")
	local function upright(token: string, at: number, width: number, height: number): any
		return Make.new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(at, 0.5),
			Size = UDim2.fromOffset(width, height),
			BackgroundColor3 = Make.color(token),
			Parent = track,
		})
	end
	upright("mute", ratioOf(setting, setting.default), 2, 12)
	local thumb = upright("bone", 0, thumbWidth, if ctx.touch then 30 else 20)
	Make.corner(thumb, 2)
	return track, function(value: number)
		local ratio = ratioOf(setting, value)
		fill.Size = UDim2.new(ratio, 0, 0, 4)
		thumb.Position = UDim2.fromScale(ratio, 0.5)
	end
end

local function buildField(ctx: any, row: any, setting: Model.Row): any
	local field = Make.new("TextBox", {
		Size = UDim2.fromOffset(0, ctx.size.control),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = Make.color("field"),
		TextColor3 = Make.color("bone"),
		FontFace = Make.font("SemiBold"),
		TextSize = 14,
		ClearTextOnFocus = true,
		Parent = row.side,
	})
	Make.corner(field)
	Make.pad(field, 10, 0)
	Make.on(ctx.pageScope, field.FocusLost, function()
		local typed = tonumber(string.match((string.gsub(field.Text, ",", "")), "%-?%d+%.?%d*") or "")
		if typed then
			ctx:request(setting.id, typed)
		end
		field.Text = Format.value(setting, ctx:get(setting.id))
	end)
	return field
end

local function buildSteps(ctx: any, lane: any, setting: Model.Row)
	for i, text in { "Less", "More" } do
		local b = Make.button(lane, text, { back = "field" }, {
			AnchorPoint = Vector2.new(i - 1, 0),
			Position = UDim2.fromScale(i - 1, 0),
			Size = UDim2.fromOffset(54, ctx.size.control),
		})
		Make.on(ctx.pageScope, b.Activated, function()
			ctx:request(setting.id, ctx:get(setting.id) + (i * 2 - 3) * (setting.step or 1))
		end)
	end
end

function Number.build(ctx: any, row: any, setting: Model.Row): (any) -> ()
	local field = buildField(ctx, row, setting)
	local lane = Make.new("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, if ctx.touch then ctx.size.control else 22),
		Parent = row.wide,
	})
	local track, slide = buildTrack(ctx, lane, setting, if ctx.touch then 64 else 0)
	if ctx.touch then
		buildSteps(ctx, lane, setting)
	end

	local held: number?
	local function show(saved: number)
		local value = held or saved
		slide(value)
		if not field:IsFocused() then
			field.Text = Format.value(setting, value)
		end
	end

	-- The page must not scroll under the finger, and the value is saved once, on release.
	drag(ctx.pageScope, track, function(position)
		ctx.lockScroll(true)
		local function move(at: any)
			local raw = Layout.valueAt(at.X, track.AbsolutePosition.X, track.AbsoluteSize.X, setting.min :: number, setting.max :: number)
			held = Schema.validate(setting, raw)
			show(raw)
		end
		move(position)
		return move, function()
			local value = held
			held = nil
			ctx.lockScroll(false)
			ctx:request(setting.id, value)
		end
	end)
	return show
end

return Number
