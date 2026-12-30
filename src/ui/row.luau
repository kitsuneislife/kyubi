--!strict
-- One row of a box: the name and its control, the description, and what the player should know.
local Controls = require("./controls")
local Make = require("./make")
local Model = require("./model")
local Schema = require("../core/settings-schema")

type Show = () -> ()
export type Look = {
	order: number,
	search: boolean, -- found by the search
	said: boolean, -- the row above has the same description
	off: boolean, -- something else has to be on first
}

local SLIDER, VALUE, KEY = 96, 66, 74

local function right(ctx: any, width: number, inset: number?): any
	return {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -(inset or 0), 0, 0),
		Size = UDim2.fromOffset(width, ctx.size.control),
	}
end

local BUILD: { [string]: (ctx: any, scope: any, row: any, head: any, wide: any) -> (Show, number) } = {}

function BUILD.toggle(ctx, scope, row, head)
	local size = ctx.size
	local show = Controls.switch(ctx, scope, head, {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0, size.switchHigh / 2),
	}, function()
		ctx:request(row.id, not ctx:get(row.id))
	end)
	local key = ctx.model.keyFor[row.id]
	if not key or ctx.touch then
		return function()
			show(ctx:get(row.id))
		end, size.switch
	end
	local props = right(ctx, KEY)
	props.Size = UDim2.fromOffset(KEY, 22)
	props.Position = UDim2.new(1, -(size.switch + 8), 0, (size.switchHigh - 22) / 2)
	local showKey = Controls.key(ctx, scope, head, key, props, "Key")
	return function()
		show(ctx:get(row.id))
		showKey()
	end, size.switch + 8 + KEY
end

local function buildSelect(ctx: any, scope: any, row: any, head: any, wide: any): (Show, number)
	local width = ctx.size.select
	if width > 0 then
		return Controls.select(ctx, scope, head, row.id, right(ctx, width)), width
	end
	return Controls.select(ctx, scope, wide, row.id, {}), 0
end
BUILD.choice = buildSelect
BUILD.set = buildSelect

function BUILD.number(ctx, scope, row, head, wide)
	local typed = Controls.number(ctx, scope, head, row, right(ctx, if ctx.touch then 84 else VALUE))
	if not ctx.touch then
		local show = Controls.slider(ctx, scope, head, row, right(ctx, SLIDER, VALUE + 8), typed)
		return function()
			show(ctx:get(row.id))
		end, SLIDER + 8 + VALUE
	end
	local high = ctx.size.control
	local lane = Make.new("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, high), Parent = wide })
	local steps = {}
	for i, sign in { "−", "+" } do
		local b = Make.button(lane, sign, { size = 18, back = "control" }, {
			AnchorPoint = Vector2.new(i - 1, 0),
			Position = UDim2.fromScale(i - 1, 0),
			Size = UDim2.fromOffset(high, high),
		})
		Make.on(scope, b.Activated, function()
			ctx:request(row.id, ctx:get(row.id) + (i * 2 - 3) * (row.step or 1))
		end)
		steps[i] = b
	end
	local show = Controls.slider(ctx, scope, lane, row, {
		Position = UDim2.fromOffset(high + 6, 0),
		Size = UDim2.new(1, -(high * 2 + 12), 1, 0),
	}, typed)
	return function()
		local value = ctx:get(row.id)
		show(value)
		for i, limit in { row.min, row.max } do
			steps[i].Interactable = value ~= limit
			steps[i].TextTransparency = if value == limit then 0.6 else 0
		end
	end, 84
end

function BUILD.key(ctx, scope, row, head)
	local show = Controls.key(ctx, scope, head, row.id, right(ctx, 110), "Not set")
	return show, 110
end

function BUILD.action(ctx, scope, row, head)
	local width = math.max(64, #row.button * 7 + 22)
	local b = Make.button(head, row.button, { size = ctx.size.text, back = "control" }, right(ctx, width))
	Make.stroke(b, "edge")
	Make.on(scope, b.Activated, function()
		ctx:press(row.id)
	end)
	return function() end, width
end

function BUILD.info(ctx, _, row, _, wide)
	local text = Make.text(wide, "", { size = ctx.size.small, color = "mute" })
	return function()
		local value = ctx.infos[row.id]
		text.Text = if value == nil or value == "" then "Nothing yet" else tostring(value)
	end, 0
end

-- "Default: 5 studs  Reset", shown once the value differs.
local function buildDefault(ctx: any, scope: any, row: any, frame: any): Show
	local line = Make.box(frame, { LayoutOrder = 7 })
	Make.list(line, 6, { FillDirection = Enum.FillDirection.Horizontal })
	local size = ctx.size.small
	local usual = Model.default(row)
	Make.text(line, "Default: " .. ctx:words(row, usual), { size = size, color = "mute" }, {
		LayoutOrder = 1,
		Size = UDim2.new(),
		AutomaticSize = Enum.AutomaticSize.XY,
		TextWrapped = false,
	})
	local reset = Make.button(line, "Reset", { size = size, color = "accent" }, {
		LayoutOrder = 2,
		Size = UDim2.new(),
		AutomaticSize = Enum.AutomaticSize.XY,
	})
	Make.on(scope, reset.Activated, function()
		ctx:request(row.id, usual)
	end)
	return function()
		line.Visible = not Schema.equals(row, ctx:get(row.id), usual)
	end
end

local function fade(frame: any)
	for _, inst in frame:GetDescendants() do
		if inst:IsA("TextLabel") or inst:IsA("TextButton") or inst:IsA("TextBox") then
			inst.TextTransparency = 0.58
		end
		if inst:IsA("GuiObject") then
			inst.Interactable = false
		end
	end
end

return function(ctx: any, scope: any, parent: any, row: any, look: Look): Show
	local size = ctx.size
	local frame = Make.box(parent, { Name = row.id, LayoutOrder = look.order })
	Make.pad(frame, 12, size.row)
	Make.list(frame, 1)
	local info = row.type == "info"
	local high = if info then 0 elseif row.type == "toggle" then size.switchHigh else size.control
	local head = Make.box(frame, { LayoutOrder = 1, Size = UDim2.new(1, 0, 0, high) })
	local wide = Make.box(frame, { LayoutOrder = 5 })
	local control, width = BUILD[row.type](ctx, scope, row, head, wide)
	Make.text(head, row.label, { size = size.text }, {
		Size = UDim2.new(1, if width > 0 then -(width + 10) else 0, 0, high),
		TextYAlignment = Enum.TextYAlignment.Center,
	})
	if row.desc and not look.said then
		local desc = Make.text(frame, row.desc, { size = size.small, color = "mute" }, { LayoutOrder = 2 })
		if row.type == "toggle" then
			Make.pad(desc, 0, 0, size.switch + 12, 0)
		end
	end
	if row.risk then
		Make.text(frame, row.risk, { size = size.small, color = "bad" }, { LayoutOrder = 3 })
	end

	local shows: { Show } = { control }
	if row.type == "choice" then
		local risk = Make.text(frame, "", { size = size.small, color = "bad" }, { LayoutOrder = 4 })
		table.insert(shows, function()
			local option = Model.option(row, ctx:get(row.id))
			risk.Visible = option ~= nil and option.risk ~= nil
			risk.Text = if risk.Visible then (option :: any).risk else ""
		end)
	end
	if not look.off then
		local note = Make.text(frame, "", { size = size.small, color = "why" }, { LayoutOrder = 6 })
		table.insert(shows, function()
			local text = ctx:note(row.id, look.search)
			note.Visible = text ~= nil
			note.Text = text or ""
		end)
		if row.default ~= nil and row.type ~= "toggle" then
			table.insert(shows, buildDefault(ctx, scope, row, frame))
		end
	end

	local function show()
		for _, fn in shows do
			fn()
		end
	end
	show()
	if look.off then
		fade(frame)
	end
	return show
end
