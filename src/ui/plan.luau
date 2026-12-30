--!strict
-- The Farm page: the one goal, what is worth doing now, what will run, and the goal's settings.
-- Position is priority, so two activities can never compete (ARB-7).
local Choice = require("./controls/choice")
local Make = require("./make")
local Model = require("./model")
local Status = require("./status")
local Toggle = require("./controls/toggle")

type Line = {
	number: number?,
	side: string?, -- "toggle", "move" or nothing
	last: number?,
	on: () -> boolean,
	press: (() -> ())?,
}

local Plan = {}

local function moveButtons(ctx: any, parent: any, id: string, line: Line)
	for i, label in { "Up", "Down" } do
		local b = Make.button(parent, label, { back = "field" }, {
			AnchorPoint = Vector2.new(i - 1, 0),
			Position = UDim2.fromScale(i - 1, 0),
			Size = UDim2.new(0.5, -3, 1, 0),
			Visible = line.number ~= (if i == 1 then 1 else line.last),
		})
		Make.on(ctx.pageScope, b.Activated, function()
			ctx:moveQueued(id, i * 2 - 3)
		end)
	end
end

local function sideWidth(ctx: any, line: Line): number
	if line.side == "move" then
		return if ctx.touch then 132 else 116
	end
	return if line.side then 62 else 0
end

local function buildLine(ctx: any, parent: any, activity: Model.Activity, line: Line): () -> ()
	local width = sideWidth(ctx, line)
	local outer = Make.box(parent, { Name = activity.id })
	Make.pad(outer, 0, 8, 0, 0)
	Make.list(outer, 0)
	local frame = Make.box(outer, { LayoutOrder = 1 })
	Make.new("Frame", {
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = Make.color("line"),
		Parent = outer,
	})
	local numeral = Make.text(frame, if line.number then tostring(line.number) else "", { weight = "ExtraBold" }, {
		Size = UDim2.fromOffset(28, 0),
		TextSize = 26,
	})
	local open = Make.new("TextButton", {
		Text = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(34, 0),
		Size = UDim2.new(1, -(34 + width + 12), 0, ctx.size.row),
		AutomaticSize = Enum.AutomaticSize.Y,
		Parent = frame,
	})
	Make.list(open, 1)
	Make.pad(open, 0, 0, 0, 9)
	local name = Make.text(open, activity.name, { size = "section", weight = "Bold" }, { LayoutOrder = 1 })
	local text = Make.text(open, "", { size = "small", color = "mute" }, { LayoutOrder = 2 })
	Make.on(ctx.pageScope, open.Activated, function()
		ctx.go({ page = Model.HOME, activity = activity.id })
	end)
	local right = Make.new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 3),
		Size = UDim2.fromOffset(width, ctx.size.control),
		Parent = frame,
	})
	local show: (boolean) -> () = function() end
	if line.side == "move" then
		moveButtons(ctx, right, activity.id, line)
	elseif line.press then
		show = Toggle.box(ctx, right, line.press)
	end
	return function()
		local on = line.on()
		local words, running = Status.activityLine(ctx.status, activity, on, line.number)
		text.Text = words
		numeral.TextColor3 = Make.color(if running then "gold" else "mute")
		name.TextColor3 = Make.color(if running then "gold" else "bone")
		show(on)
	end
end

-- The big choice: every goal as a button, and the chosen one explained in a sentence.
local function buildGoal(ctx: any, parent: any): () -> ()
	local setting = ctx.model.byId[ctx.model.goal]
	local box = Make.box(parent)
	Make.list(box, 6)
	Make.pad(box, 0, 4)
	local mark = Choice.flow(ctx, ctx.pageScope, box, setting)
	local about = Make.text(box, "", { color = "mute" }, { LayoutOrder = 3 })
	return function()
		local value = ctx:get(setting.id)
		local option = Model.option(setting, value)
		mark(value)
		about.Text = if option and option.about then option.about else setting.desc
	end
end

local function buildSteps(ctx: any, parent: any)
	for _, step in ctx.status.steps do
		local width = if step.action then 130 else 0
		local box = Make.box(parent)
		Make.pad(box, 0, 5)
		local words = Make.box(box, { Size = UDim2.new(1, -(width + 14), 0, 0) })
		Make.list(words, 1)
		Make.text(words, step.text, { size = "name", weight = "SemiBold" }, { LayoutOrder = 1 })
		if step.why then
			Make.text(words, step.why, { size = "small", color = "mute" }, { LayoutOrder = 2 })
		end
		if step.action then
			local b = Make.button(box, step.action.label, { back = "field" }, {
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.fromScale(1, 0),
				Size = UDim2.fromOffset(width, ctx.size.control),
			})
			Make.on(ctx.pageScope, b.Activated, function()
				ctx:act(step.action)
			end)
		end
	end
end

local function orderHint(ctx: any, count: number, editable: boolean): string
	if count == 0 then
		return if editable then "Nothing is in the order yet. Turn on an activity below." else "Nothing runs until you pick a goal."
	elseif not editable then
		return "This goal sets the order. The first one with something to do runs."
	end
	return "The first one with something to do runs. The others wait."
end

local function buildOrder(ctx: any, parent: any, heading: any, add: (Model.Activity, Line) -> ())
	local order, editable = ctx:plan()
	local arranging = ctx.arranging and editable and #order > 1
	local link = if editable and #order > 1 then (if arranging then "Done" else "Change order") else nil
	heading(parent, if editable then "Running order" else "What it will do", link, function()
		ctx.arrange(not arranging)
	end)
	Make.text(parent, orderHint(ctx, #order, editable), { color = "mute" })
	local function line(id: string, number: number?): Line
		return {
			number = number,
			last = #order,
			side = if number and arranging then "move" elseif editable then "toggle" else nil,
			on = function()
				return number ~= nil
			end,
			press = if editable
				then function()
					ctx:setQueued(id, number == nil)
				end
				else nil,
		}
	end
	for i, id in order do
		add(ctx.model.activityById[id], line(id, i))
	end
	local titled = false
	for _, activity in if editable then ctx.model.activities else {} do
		if not activity.toggle and not table.find(order, activity.id) then
			if not titled then
				titled = true
				heading(parent, "Not in the order")
			end
			add(activity, line(activity.id, nil))
		end
	end
end

local function buildErrands(ctx: any, parent: any, heading: any, add: (Model.Activity, Line) -> ())
	local titled = false
	for _, activity in ctx.model.activities do
		if activity.toggle then
			if not titled then
				titled = true
				heading(parent, "Along the way")
				Make.text(parent, "Short errands between activities, never during a fight.", { color = "mute" })
			end
			add(activity, {
				side = "toggle",
				on = function()
					return ctx:get(activity.toggle)
				end,
				press = function()
					ctx:request(activity.toggle, not ctx:get(activity.toggle))
				end,
			})
		end
	end
end

-- The activities whose settings belong to the chosen goal.
local function shown(ctx: any): { string }
	local model = ctx.model
	return if model.goal then model.shows[ctx:get(model.goal)] or {} else {}
end

-- What the page is built from; when it changes the page is rebuilt instead of refreshed.
function Plan.shape(ctx: any): string
	local order, editable = ctx:plan()
	local parts = { tostring(ctx.arranging), tostring(editable), table.concat(order, " "), table.concat(shown(ctx), " ") }
	for _, step in ctx.status.steps do
		table.insert(parts, step.text .. (step.why or "") .. (if step.action then step.action.label else ""))
	end
	return table.concat(parts, "|")
end

-- heading(parent, text, linkText?, onLink?) and addRows(list) come from page.luau.
-- Returns the refreshers.
function Plan.build(ctx: any, parent: any, heading: any, addRows: any): { () -> () }
	local refreshers: { () -> () } = {}
	local function add(activity: Model.Activity, line: Line)
		table.insert(refreshers, buildLine(ctx, parent, activity, line))
	end
	if ctx.model.goal then
		heading(parent, ctx.model.byId[ctx.model.goal].label)
		table.insert(refreshers, buildGoal(ctx, parent))
	end
	if #ctx.status.steps > 0 then
		heading(parent, "Worth doing now")
		buildSteps(ctx, parent)
	end
	if ctx.model.order then
		buildOrder(ctx, parent, heading, add)
	end
	for _, id in shown(ctx) do
		local activity = ctx.model.activityById[id]
		heading(parent, activity.name .. " settings")
		addRows(ctx.model.activityRows[id])
	end
	local order, editable = ctx:plan()
	if editable or #order > 0 then
		buildErrands(ctx, parent, heading, add)
	end
	return refreshers
end

return Plan
