--!strict
--[[
	The parts of a box that are not settings. Each has key(ctx, arg), which changes when it must be
	drawn again (nil hides it), and draw(ctx, scope, parent, arg).
	The texts of the Info tab come from the game's layout:
	info = { logo = { url, file }, checked, link, file, news = { date, title, text }, credits = { { label, text } }, origin }
]]
local Controls = require("./controls")
local Make = require("./make")
local Model = require("./model")
local Schema = require("../core/settings-schema")

type Part = { key: (ctx: any, arg: any) -> string?, draw: (ctx: any, scope: any, parent: any, arg: any) -> () }
local Special: { [string]: Part } = {}

local function once(): string
	return ""
end

local function para(ctx: any, parent: any, text: string, order: number, color: string?): any
	local label = Make.text(parent, text, { size = ctx.size.small, color = color or "mute" }, { LayoutOrder = order })
	Make.pad(label, 12, 6)
	return label
end

local function pair(ctx: any, parent: any, label: string, value: string, order: number)
	local line = Make.box(parent, { LayoutOrder = order })
	Make.pad(line, 12, 3)
	Make.text(line, label, { size = ctx.size.small, color = "mute" }, { Size = UDim2.fromScale(0.45, 0) })
	Make.text(line, value, { size = ctx.size.small }, { Position = UDim2.fromScale(0.45, 0), Size = UDim2.fromScale(0.55, 0) })
end

local function button(ctx: any, scope: any, parent: any, text: string, props: any, press: () -> ()): any
	props.Size = props.Size or UDim2.fromOffset(#text * 7 + 22, ctx.size.control)
	local b = Make.button(parent, text, { size = ctx.size.text, back = "control" }, props)
	Make.stroke(b, "edge")
	Make.on(scope, b.Activated, press)
	return b
end

local function footer(parent: any, order: number): any
	local bar = Make.box(parent, { LayoutOrder = order })
	Make.pad(bar, 12, 6, 12, 10)
	Make.list(bar, 6, { FillDirection = Enum.FillDirection.Horizontal, Wraps = true })
	return bar
end

-- number, name and text; the name's column leaves room at the right
local function step(ctx: any, parent: any, number: string, name: string, text: string, room: number, order: number, faded: boolean?): any
	local line = Make.box(parent, { LayoutOrder = order })
	Make.pad(line, 12, ctx.size.row)
	Make.text(line, number, { size = ctx.size.text, color = "group" }, { Size = UDim2.fromOffset(18, 0) })
	local words = Make.box(line, { Position = UDim2.fromOffset(20, 0), Size = UDim2.new(1, -(20 + room), 0, 0) })
	Make.list(words, 1)
	local see = if faded then 0.4 else 0
	Make.text(words, name, { size = ctx.size.text }, { LayoutOrder = 1, TextTransparency = see })
	Make.text(words, text, { size = ctx.size.small, color = "mute" }, { LayoutOrder = 2, TextTransparency = see })
	return line
end

-- Home -------------------------------------------------------------------------------------------

Special.now = {
	key = function(ctx)
		local view = ctx:view()
		local parts = { view.state }
		if view.progress then
			table.insert(parts, view.progress.label .. view.progress.text .. view.progress.ratio)
		end
		for _, item in view.session do
			table.insert(parts, item.label .. item.text)
		end
		return table.concat(parts, "|")
	end,
	draw = function(ctx, _, parent)
		local view = ctx:view()
		if view.state == "off" then
			para(ctx, parent, "No results yet. They show here once a goal runs.", 1)
			return
		elseif view.state == "ready" then
			para(ctx, parent, "Nothing has started. Results show here once it runs.", 1)
			return
		end
		local progress = view.progress
		if progress then
			local meter = Make.box(parent, { LayoutOrder = 1 })
			Make.pad(meter, 12, 8, 12, 4)
			Make.list(meter, 5)
			local top = Make.box(meter, { LayoutOrder = 1 })
			Make.text(top, progress.label, { size = ctx.size.small }, { Size = UDim2.fromScale(0.6, 0) })
			Make.text(top, progress.text, { size = ctx.size.small, color = "mute" }, {
				Position = UDim2.fromScale(0.6, 0),
				Size = UDim2.fromScale(0.4, 0),
				TextXAlignment = Enum.TextXAlignment.Right,
			})
			local bar = Make.new("Frame", { LayoutOrder = 2, BackgroundColor3 = Make.color("track"), Size = UDim2.new(1, 0, 0, 4), Parent = meter })
			Make.corner(bar, 2)
			Make.corner(Make.new("Frame", { BackgroundColor3 = Make.color("accent"), Size = UDim2.fromScale(progress.ratio, 1), Parent = bar }), 2)
		end
		for i, item in view.session do
			pair(ctx, parent, item.label, item.text, i + 1)
		end
		if not progress and #view.session == 0 then
			para(ctx, parent, "No results yet.", 1)
		end
	end,
}

Special.steps = {
	key = function(ctx)
		local parts = {}
		for _, item in ctx:view().steps do
			table.insert(parts, item.text .. (item.why or "") .. (if item.action then item.action.label else ""))
		end
		return if #parts > 0 then table.concat(parts, "|") else nil
	end,
	draw = function(ctx, scope, parent)
		for i, item in ctx:view().steps do
			local action = item.action
			local width = if action then #action.label * 7 + 22 else 0
			local line = Make.box(parent, { LayoutOrder = i })
			Make.pad(line, 12, ctx.size.row)
			local words = Make.box(line, { Size = UDim2.new(1, -(width + 8), 0, 0) })
			Make.list(words, 1)
			Make.text(words, item.text, { size = ctx.size.text }, { LayoutOrder = 1 })
			if item.why then
				Make.text(words, item.why, { size = ctx.size.small, color = "mute" }, { LayoutOrder = 2 })
			end
			if action then
				button(ctx, scope, line, action.label, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0) }, function()
					ctx:act(action)
				end)
			end
		end
	end,
}

-- What a goal does -----------------------------------------------------------------------------------

local function liveText(ctx: any, goal: string?, id: string): (string, boolean)
	local live = if goal == nil or goal == ctx:goal().key then ctx.status.activities[id] else nil
	return if live and live.text then live.text else ctx.model.activityById[id].about, live ~= nil and live.running == true
end

Special.plan = {
	key = function(ctx, goal)
		local parts = { if goal then goal else ctx:goal().key }
		for _, id in ctx:plan(goal) do
			local text, running = liveText(ctx, goal, id)
			table.insert(parts, id .. text .. tostring(running))
		end
		return table.concat(parts, "|")
	end,
	draw = function(ctx, scope, parent, goal)
		local list = ctx:plan(goal)
		if #list == 0 then
			local custom = (goal or ctx:goal().key) ~= Schema.OFF
			para(ctx, parent, if custom then "Your order is empty. Turn on an activity in Custom order." else "Nothing runs until you pick a goal at the top.", 1)
			return
		end
		for i, id in list do
			local text, running = liveText(ctx, goal, id)
			local line = step(ctx, parent, tostring(i), ctx.model.activityById[id].name, text, 66, i)
			if running then
				line.BackgroundTransparency = 0
				line.BackgroundColor3 = Make.color("control")
			end
			local home = ctx.model.homes[id]
			if home and home ~= ctx.tab then
				local link = Make.button(line, "Settings", { size = ctx.size.small, color = "accent" }, {
					AnchorPoint = Vector2.new(1, 0),
					Position = UDim2.fromScale(1, 0),
					Size = UDim2.fromOffset(58, if ctx.touch then 34 else 20),
					TextXAlignment = Enum.TextXAlignment.Right,
				})
				Make.on(scope, link.Activated, function()
					ctx.go(home)
				end)
			end
		end
		if #list > 1 then
			para(ctx, parent, "The first one with something to do runs. The others wait.", #list + 1)
		end
	end,
}

Special.use = {
	key = once,
	draw = function(ctx, _, parent, goal)
		para(ctx, parent, Model.option(ctx.model.byId[ctx.model.goal], goal).about, 1)
	end,
}

Special.order = {
	key = function(ctx)
		local on = ctx:get(ctx.model.on)
		local parts = {}
		for _, id in ctx:get(ctx.model.order) do
			table.insert(parts, id .. tostring(on[id] == true))
		end
		return table.concat(parts, "|")
	end,
	draw = function(ctx, scope, parent)
		local order, on = ctx:get(ctx.model.order), ctx:get(ctx.model.on)
		local size, place = ctx.size, 0
		local small = if ctx.touch then 34 else 24
		for i, id in order do
			local used = on[id] == true
			place += if used then 1 else 0
			local activity = ctx.model.activityById[id]
			local room = small * 2 + size.switch + 22
			local line = step(ctx, parent, if used then tostring(place) else "", activity.name, activity.about, room, i, not used)
			for at, direction in { -1, 1 } do
				local edge = order[i + direction] == nil
				local b = button(ctx, scope, line, if direction < 0 then "▲" else "▼", {
					AnchorPoint = Vector2.new(1, 0),
					Position = UDim2.new(1, -(size.switch + 10 + (2 - at) * (small + 4)), 0, 0),
					Size = UDim2.fromOffset(small, small),
					TextSize = 10,
					TextTransparency = if edge then 0.6 else 0,
				}, function()
					ctx:moveQueued(id, direction)
				end)
				b.Interactable = not edge
			end
			Controls.switch(ctx, scope, line, {
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, 0, 0, (small - size.switchHigh) / 2),
			}, function()
				ctx:setQueued(id, not used)
			end)(used)
		end
	end,
}

Special.orderhelp = {
	key = once,
	draw = function(ctx, scope, parent)
		para(ctx, parent, "The first activity that is on and has something to do runs. When it is done or has to wait, the next one takes its turn.", 1)
		para(ctx, parent, "Each activity uses the settings of its own tab.", 2)
		local bar = footer(parent, 3)
		for i, id in Model.default(ctx.model.byId[ctx.model.order]) do
			local home = ctx.model.homes[id]
			local tab = home and ctx.model.tabByName[home]
			if tab and tab.goal then
				button(ctx, scope, bar, home, { LayoutOrder = i }, function()
					ctx.go(home)
				end)
			end
		end
	end,
}

-- Info -------------------------------------------------------------------------------------------------

Special.about = {
	key = function(ctx)
		return tostring(ctx.infos.ServerVersion) .. tostring(ctx.logo)
	end,
	draw = function(ctx, _, parent)
		local info, server = ctx.model.info, ctx.infos.ServerVersion
		local top = Make.box(parent, { LayoutOrder = 1 })
		Make.pad(top, 12, 10, 12, 2)
		if ctx.logo then
			Make.new("ImageLabel", { Name = "Logo", Image = ctx.logo, BackgroundTransparency = 1, Size = UDim2.fromOffset(64, 64), Parent = top })
		else
			Make.text(top, "kyubi", { size = 24, weight = "Bold" })
		end
		para(ctx, parent, "Free for everyone. No key, no ads, no premium.", 2)
		pair(ctx, parent, "Script version", ctx.version, 3)
		pair(ctx, parent, "Game", ctx.game, 4)
		pair(ctx, parent, "Checked on game version", info.checked, 5)
		pair(ctx, parent, "This server runs", if server then tostring(server) else "Unknown", 6)
		local newer = (tonumber(server) or 0) > (tonumber(info.checked) or math.huge)
		if newer then
			para(ctx, parent, "The game is newer than the version kyubi was checked on. If something acts up, send a report.", 7, "why")
		else
			Make.new("Frame", { LayoutOrder = 7, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 6), Parent = parent })
		end
	end,
}

Special.github = {
	key = once,
	draw = function(ctx, scope, parent)
		para(ctx, parent, "The code, new versions and where to report a problem.", 1)
		pair(ctx, parent, "Page", ctx.model.info.link, 2)
		button(ctx, scope, footer(parent, 3), "Copy link", {}, function()
			ctx:copy("https://" .. ctx.model.info.link, ctx.model.info.link)
		end)
	end,
}

Special.file = {
	key = once,
	draw = function(ctx, scope, parent)
		para(ctx, parent, "Kept on your device, in your executor's workspace folder. Delete the file to start fresh.", 1)
		pair(ctx, parent, "File", ctx.model.info.file, 2)
		button(ctx, scope, footer(parent, 3), "Copy file name", {}, function()
			ctx:copy(ctx.model.info.file, ctx.model.info.file)
		end)
	end,
}

Special.news = {
	key = once,
	draw = function(ctx, _, parent)
		local news = ctx.model.info.news
		para(ctx, parent, news.date, 1)
		local title = Make.text(parent, news.title, { size = ctx.size.text }, { LayoutOrder = 2 })
		Make.pad(title, 12, 0)
		para(ctx, parent, news.text, 3)
	end,
}

-- Settings and versions only: nothing that says who the player is.
local function report(ctx: any): string
	local changed = {}
	for _, entry in ctx.model.settings.entries do
		local value = ctx:get(entry.id)
		if entry.id ~= ctx.model.goal and not Schema.equals(entry, value, Model.default(entry)) then
			table.insert(changed, entry.label .. ": " .. ctx:words(entry, value))
		end
	end
	return table.concat({
		string.format("kyubi %s, %s %s (checked on %s)", ctx.version, ctx.game, tostring(ctx.infos.ServerVersion or "?"), ctx.model.info.checked),
		string.format("%s, goal: %s, %s", if ctx.touch then "Phone" else "PC", ctx:goal().label, string.lower(ctx:view().word)),
		"Last error: " .. tostring(ctx.infos.LastError or "none"),
		"Changed: " .. (if #changed > 0 then table.concat(changed, "; ") else "nothing"),
	}, "\n")
end

Special.report = {
	key = report,
	draw = function(ctx, scope, parent)
		local text = report(ctx)
		para(ctx, parent, "Copies the text below. Nothing about your account, and nothing is sent.", 1)
		local shown = para(ctx, parent, text, 2, "text")
		shown.BackgroundTransparency = 0
		shown.BackgroundColor3 = Make.color("bg")
		button(ctx, scope, footer(parent, 3), "Copy details for a bug report", {}, function()
			ctx:copy(text, "Paste it in a new issue on GitHub.")
		end)
	end,
}

Special.credits = {
	key = once,
	draw = function(ctx, _, parent)
		for i, item in ctx.model.info.credits do
			pair(ctx, parent, item[1], item[2], i)
		end
		para(ctx, parent, ctx.model.info.origin, #ctx.model.info.credits + 1)
	end,
}

return Special
