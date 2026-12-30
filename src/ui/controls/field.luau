--!strict
-- Rows with one button on the right (a key, an action) and rows of live information.
local Format = require("../format")
local Make = require("../make")
local Model = require("../model")

local LINE_HEIGHT = 24
local NAME_SHARE = 0.45

local Field = {}

local function button(ctx: any, row: any, text: string): any
	local b = Make.button(row.side, text, { back = "field" }, {
		Size = UDim2.fromOffset(0, ctx.size.control),
		AutomaticSize = Enum.AutomaticSize.X,
	})
	Make.pad(b, 12, 0)
	return b
end

function Field.key(ctx: any, row: any, setting: Model.Row): (any) -> ()
	local b = button(ctx, row, "")
	local function show()
		b.Text = Format.key(ctx:get(setting.id))
	end
	Make.on(ctx.pageScope, b.Activated, function()
		b.Text = "Press a key"
		ctx.captureKey(setting.id, show)
	end)
	return show
end

function Field.action(ctx: any, row: any, setting: Model.Row): (any) -> ()
	Make.on(ctx.pageScope, button(ctx, row, setting.button :: string).Activated, function()
		ctx:press(setting.id)
	end)
	return function() end
end

local function infoLine(parent: any, index: number): any
	local frame = Make.box(parent, { Position = UDim2.fromOffset(0, (index - 1) * LINE_HEIGHT) })
	return {
		frame = frame,
		name = Make.text(frame, "", {}),
		value = Make.text(frame, "", {}, {
			Position = UDim2.fromScale(NAME_SHARE, 0),
			Size = UDim2.fromScale(1 - NAME_SHARE, 0),
			TextXAlignment = Enum.TextXAlignment.Right,
		}),
	}
end

-- Live text set with win:info(id, text) or win:info(id, { { name, value, now = bool } }).
function Field.info(ctx: any, row: any, setting: Model.Row): (any) -> ()
	local lines: { any } = {}
	return function()
		local value = ctx.infos[setting.id]
		local items: { any } = if type(value) == "table" then value else { { value or "Nothing yet" } }
		for i, item in items do
			local line = lines[i] or infoLine(row.wide, i)
			lines[i] = line
			line.frame.Visible = true
			line.name.Size = UDim2.fromScale(if item[2] then NAME_SHARE else 1, 0)
			line.name.Text = item[1]
			line.value.Text = item[2] or ""
			line.value.TextColor3 = Make.color(if item.now then "gold" else "mute")
		end
		for i = #items + 1, #lines do
			lines[i].frame.Visible = false
		end
	end
end

return Field
