--!strict
-- One of several, or several of several. Up to four short options sit in the row; longer lists
-- open under it, so nothing floats over the page or gets cut off.
local Make = require("../make")
local Scope = require("../../core/scope")
local Model = require("../model")

local FILTER_ABOVE = 12 -- options; longer lists get a box to narrow them
local MAX_SHORT_LETTERS = 26

type Item = { button: any, value: any, label: string }

local Choice = {}

local function isShort(setting: Model.Row): boolean
	local options = setting.options :: { any }
	if setting.type == "set" or setting.dynamic or #options > 4 then
		return false
	end
	local letters = 0
	for _, option in options do
		letters += #option.label
	end
	return letters < MAX_SHORT_LETTERS
end

function Choice.width(): number
	return 220
end

local function pick(ctx: any, setting: Model.Row, value: any)
	if setting.type ~= "set" then
		ctx:request(setting.id, value)
		return
	end
	local current: { [string]: boolean } = ctx:get(setting.id)
	local list = table.clone(current)
	list[value] = if list[value] then nil :: any else true
	ctx:request(setting.id, list)
end

local function mark(setting: Model.Row, items: { Item }, current: any)
	local many = setting.type == "set"
	for _, item in items do
		local on = if many then current[item.value] == true else current == item.value
		item.button.BackgroundColor3 = Make.color(if not on then "field" elseif many then "gold" else "bone")
		item.button.TextColor3 = Make.color(if on then "ink" else "mute")
	end
end

local function addButtons(ctx: any, scope: Scope.Scope, parent: any, setting: Model.Row): { Item }
	local items = {}
	for i, option in ctx:options(setting.id) do
		local b = Make.button(parent, if option.available then option.label else option.label .. " (not here now)", { back = "field" }, {
			LayoutOrder = i,
			Size = UDim2.fromOffset(0, ctx.size.control),
			AutomaticSize = Enum.AutomaticSize.X,
		})
		Make.pad(b, 10, 0)
		Make.on(scope, b.Activated, function()
			pick(ctx, setting, option.key)
		end)
		table.insert(items, { button = b, value = option.key, label = string.lower(option.label) })
	end
	return items
end

-- Every option as a button, wrapping over lines. Returns the function that shows a value.
function Choice.flow(ctx: any, scope: Scope.Scope, parent: any, setting: Model.Row): ((any) -> (), { Item })
	local flow = Make.box(parent, { LayoutOrder = 2 })
	Make.list(flow, 6, { FillDirection = Enum.FillDirection.Horizontal, Wraps = true })
	local items = addButtons(ctx, scope, flow, setting)
	return function(current: any)
		mark(setting, items, current)
	end, items
end

local function addFilter(ctx: any, panel: any): any
	local filter = Make.new("TextBox", {
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, ctx.size.control),
		BackgroundColor3 = Make.color("field"),
		TextColor3 = Make.color("bone"),
		PlaceholderColor3 = Make.color("mute"),
		PlaceholderText = "Type to narrow the list",
		Text = "",
		FontFace = Make.font(),
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	Make.corner(filter)
	Make.pad(filter, 10, 0)
	return filter
end

-- A closed list: the value in the row, the options under it when pressed.
local function buildList(ctx: any, row: any, setting: Model.Row): (any) -> ()
	local value = Make.button(row.side, "", { back = "field" }, {
		Size = UDim2.fromOffset(0, ctx.size.control),
		AutomaticSize = Enum.AutomaticSize.X,
		TextTruncate = Enum.TextTruncate.AtEnd,
	})
	Make.pad(value, 10, 0)
	Make.new("UISizeConstraint", { MaxSize = Vector2.new(Choice.width(), math.huge), Parent = value })

	local scope: Scope.Scope? -- while the list is open
	local show: ((any) -> ())?
	local function close()
		if scope then
			scope:clean()
		end
		scope, show = nil, nil
	end
	local function open()
		local life = ctx.pageScope:child("list")
		scope = life
		local panel = life:add(Make.box(row.wide))
		Make.list(panel, 6)
		local filter = if #ctx:options(setting.id) > FILTER_ABOVE then addFilter(ctx, panel) else nil
		local shower, items = Choice.flow(ctx, life, panel, setting)
		show = shower
		if filter then
			Make.on(life, filter:GetPropertyChangedSignal("Text"), function()
				local typed = string.lower(filter.Text)
				for _, item in items do
					item.button.Visible = string.find(item.label, typed, 1, true) ~= nil
				end
			end)
		end
	end
	local function refresh(current: any)
		value.Text = ctx:words(setting, current)
		if show then
			show(current)
		end
	end
	Make.on(ctx.pageScope, value.Activated, function()
		if show then
			close()
		else
			open()
		end
		refresh(ctx:get(setting.id))
	end)
	return refresh
end

function Choice.build(ctx: any, row: any, setting: Model.Row): (any) -> ()
	if not isShort(setting) then
		return buildList(ctx, row, setting)
	end
	row.side:FindFirstChildOfClass("UIListLayout").Padding = UDim.new(0, 2)
	local items = addButtons(ctx, ctx.pageScope, row.side, setting)
	return function(current: any)
		mark(setting, items, current)
	end
end

return Choice
