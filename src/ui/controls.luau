--!strict
-- The controls a row can hold. Each builds into a parent and returns show(), which reads the store.
local drag = require("./drag")
local Format = require("./format")
local Layout = require("./layout")
local Make = require("./make")
local Schema = require("../core/settings-schema")

local Controls = {}

-- A switch that shows what it is told and calls press().
function Controls.switch(ctx: any, scope: any, parent: any, props: any, press: () -> ()): (boolean) -> ()
	local size = ctx.size
	local knobSize = size.switchHigh - 6
	local all = {
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.fromOffset(size.switch, size.switchHigh),
		BackgroundColor3 = Make.color("track"),
		Parent = parent,
	}
	for name, value in props do
		all[name] = value
	end
	local track = Make.new("TextButton", all)
	Make.corner(track, size.switchHigh / 2)
	local knob = Make.new("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 3, 0.5, 0),
		Size = UDim2.fromOffset(knobSize, knobSize),
		BackgroundColor3 = Make.color("knob"),
		Parent = track,
	})
	Make.corner(knob, knobSize / 2)
	Make.on(scope, track.Activated, press)
	local shown: boolean? = nil
	return function(on: boolean)
		if shown == on then
			return
		end
		shown = on
		Make.ease(ctx, track, { BackgroundColor3 = Make.color(if on then "accent" else "track") })
		Make.ease(ctx, knob, {
			BackgroundColor3 = Make.color(if on then "white" else "knob"),
			Position = if on then UDim2.new(1, -(knobSize + 3), 0.5, 0) else UDim2.new(0, 3, 0.5, 0),
		})
	end
end

-- The button that opens a list. lead is a quiet word before the value.
function Controls.select(ctx: any, scope: any, parent: any, id: string, props: any, list: any?): () -> ()
	local all = { Size = UDim2.new(1, 0, 0, ctx.size.control) }
	for name, value in props do
		all[name] = value
	end
	local lead = all.lead
	all.lead = nil
	local button = Make.button(parent, "", { back = "control" }, all)
	Make.stroke(button, "edge")
	Make.pad(button, 9, 0, 8)
	local left = 0
	if lead then
		left = 34
		Make.text(button, lead, { size = ctx.size.small, color = "mute" }, {
			Size = UDim2.new(0, left, 1, 0),
			TextYAlignment = Enum.TextYAlignment.Center,
		})
	end
	local value = Make.text(button, "", { size = ctx.size.text }, {
		Position = UDim2.fromOffset(left, 0),
		Size = UDim2.new(1, -(left + 16), 1, 0),
		AutomaticSize = Enum.AutomaticSize.None,
		TextWrapped = false,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextYAlignment = Enum.TextYAlignment.Center,
	})
	Make.text(button, "▼", { size = 9, color = "mute" }, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0, 12, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextYAlignment = Enum.TextYAlignment.Center,
	})
	Make.on(scope, button.Activated, function()
		local opened = list or {}
		ctx.openList(button, { id = id, width = opened.width, pick = opened.pick })
	end)
	return function()
		value.Text = ctx:words(ctx.model.byId[id], ctx:get(id))
	end
end

-- "Key" beside a toggle, "Not set" on a row of its own, "Press a key" while it listens.
function Controls.key(ctx: any, scope: any, parent: any, id: string, props: any, unset: string): () -> ()
	local button = Make.button(parent, "", { size = ctx.size.small, back = "control" }, props)
	Make.stroke(button, "edge")
	Make.pad(button, 8, 0)
	Make.on(scope, button.Activated, function()
		ctx.captureKey(id)
	end)
	return function()
		local listening, key = ctx.capturing == id, ctx:get(id)
		button.Text = if listening then "Press a key" elseif key == Schema.NO_KEY then unset else Format.key(key)
		button.TextColor3 = Make.color(if listening then "accent" elseif key == Schema.NO_KEY then "mute" else "text")
	end
end

-- The box a number can be typed in.
function Controls.number(ctx: any, scope: any, parent: any, row: any, props: any): (number) -> ()
	local all = {
		BackgroundColor3 = Make.color("control"),
		TextColor3 = Make.color("text"),
		FontFace = Make.font(),
		TextSize = ctx.size.text,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ClearTextOnFocus = true,
		Text = "",
		Parent = parent,
	}
	for name, value in props do
		all[name] = value
	end
	local field = Make.new("TextBox", all)
	Make.corner(field)
	Make.stroke(field, "edge")
	Make.pad(field, 4, 0)
	local typing = false
	Make.on(scope, field.Focused, function()
		typing = true
	end)
	Make.on(scope, field.FocusLost, function()
		typing = false
		local typed = tonumber(string.match((string.gsub(field.Text, ",", "")), "%-?%d+%.?%d*") or "")
		if typed then
			ctx:request(row.id, typed)
		end
		field.Text = ctx:words(row, ctx:get(row.id))
	end)
	return function(value: number)
		if not typing then
			field.Text = ctx:words(row, value)
		end
	end
end

-- A track to drag; seen(value) is told what is under the finger, the store gets it on release.
function Controls.slider(ctx: any, scope: any, parent: any, row: any, props: any, seen: (number) -> ()): (number) -> ()
	local knobSize = if ctx.touch then 20 else 12
	local all = { Text = "", AutoButtonColor = false, BackgroundTransparency = 1, Parent = parent }
	for name, value in props do
		all[name] = value
	end
	local hit = Make.new("TextButton", all)
	local track = Make.new("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, knobSize / 2, 0.5, 0),
		Size = UDim2.new(1, -knobSize, 0, 4),
		BackgroundColor3 = Make.color("track"),
		Parent = hit,
	})
	Make.corner(track, 2)
	local fill = Make.new("Frame", { BackgroundColor3 = Make.color("accent"), Size = UDim2.fromScale(0, 1), Parent = track })
	Make.corner(fill, 2)
	local knob = Make.new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(knobSize, knobSize),
		BackgroundColor3 = Make.color("white"),
		Parent = track,
	})
	Make.corner(knob, knobSize / 2)

	local held: number? = nil
	local function show(saved: number)
		local value = held or saved
		local ratio = Layout.ratio(value, row.min, row.max)
		fill.Size = UDim2.fromScale(ratio, 1)
		knob.Position = UDim2.fromScale(ratio, 0.5)
		seen(value)
	end
	-- The page must not scroll under the finger, and the value is saved once, on release.
	drag(scope, hit, function(position)
		ctx.lockScroll(true)
		local function move(at: any)
			local raw = Layout.valueAt(at.X, track.AbsolutePosition.X, track.AbsoluteSize.X, row.min, row.max)
			held = Schema.validate(row, raw)
			show(raw)
		end
		move(position)
		return move, function()
			local value = held
			held = nil
			ctx.lockScroll(false)
			ctx:request(row.id, value)
		end
	end)
	return show
end

return Controls
