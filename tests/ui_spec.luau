-- UI spec for the parts that need no Roblox: run with `luau tests/ui_spec.luau` from the repo root.
local Format = require("../src/ui/format")
local Layout = require("../src/ui/layout")
local Model = require("../src/ui/model")
local Schema = require("../src/core/settings-schema")
local Search = require("../src/ui/search")
local Status = require("../src/ui/status")
local Theme = require("../src/ui/theme")

local passed = 0
local function test(name, fn)
	local ok, err = pcall(fn)
	if not ok then
		error("FAIL " .. name .. ": " .. tostring(err), 0)
	end
	passed += 1
end
local function eq(got, want)
	if type(want) == "table" then
		assert(type(got) == "table" and #got == #want, "wrong length")
		for i, v in want do
			assert(got[i] == v, "got " .. table.concat(got, ","))
		end
	else
		assert(got == want, "got " .. tostring(got) .. ", want " .. tostring(want))
	end
end

-- A small piece of the Calamity settings, with real ids, limits and defaults.
local ACTIVITIES = {
	{ key = "boss", label = "Boss Farm", about = "Fights bosses." },
	{ key = "side", label = "Side Quests", about = "Takes side quests." },
	{ key = "jobs", label = "Phone Jobs", about = "Answers calls." },
}
local function entries(): any
	return {
		{
			id = "FarmGoal", type = "choice", label = "Goal", desc = "What your character works on.", default = "Off",
			options = { { key = "Off", label = "Off" }, { key = "Bosses", label = "Farm Bosses" }, { key = "Custom", label = "Custom" } },
		},
		{ id = "FarmQueue", type = "order", label = "Order", desc = "First matters most.", default = { "boss", "side", "jobs" }, options = ACTIVITIES },
		{ id = "FarmQueueOn", type = "set", label = "Used", desc = "What runs.", default = { "boss", "side" }, options = ACTIVITIES },
		{
			id = "FarmBossTargets", type = "set", label = "Bosses to fight", desc = "Others are ignored.", default = { "Choso", "Jogo" },
			dynamic = true,
			shownFor = { { id = "FarmGoal", is = { "Bosses" } }, { id = "FarmQueueOn", is = { "boss" } } },
			options = { { key = "Choso", label = "Choso" }, { key = "Jogo", label = "Jogo" }, { key = "Sukuna", label = "Sukuna" } },
		},
		{ id = "FarmAutoStats", type = "toggle", label = "Spend points", desc = "On or off.", default = false },
		{ id = "ParryEnabled", type = "toggle", label = "Auto Parry", desc = "Blocks attacks.", default = false, key = "ParryKey" },
		{ id = "ParryKey", type = "key", label = "Auto Parry key", desc = "Flips it.", default = "None" },
		{
			id = "InstaKillEnabled", type = "toggle", label = "Insta Kill", desc = "Finishes hurt enemies.", default = false,
			risk = "The server can notice this.", 
		},
		{
			id = "ParryLeadMs", type = "number", label = "Timing", desc = "Raise it if parries come late.", 
			default = 18, min = -25, max = 60, step = 1, unit = " ms", needs = { "ParryEnabled" },
		},
		{
			id = "ParryMode", type = "choice", label = "How to defend", desc = "What it presses.", default = "Smart", 
			options = { { key = "Smart", label = "Parry and dodge" }, { key = "Parry", label = "Parry Only" } },
		},
	}
end
local function layout(): any
	return {
		tabs = {
			{
				group = "Farm",
				name = "Home",
				left = { { "Now", "*now" }, { "Boss Farm", "FarmBossTargets", "Timers" } },
				right = { { "Along the way", "FarmAutoStats" }, { "Plan", "*plan:Bosses" } },
			},
			{
				group = "Fight",
				name = "Combat",
				left = { { "Defence", "Build", "ParryEnabled", "ParryLeadMs", "ParryMode" }, { "Insta Kill", "InstaKillEnabled" } },
				right = { { "Log", "Clear" } },
			},
		},
		homes = { boss = "Home" },
		goal = "FarmGoal",
		order = "FarmQueue",
		on = "FarmQueueOn",
		plan = function(get)
			local goal = get("FarmGoal")
			if goal == "Custom" then
				return nil
			end
			return if goal == "Bosses" then { "boss", "side" } else {}
		end,
		rows = {
			{ type = "info", id = "Timers", label = "Boss timers" },
			{ type = "info", id = "Build", label = "Your build" },
			{ type = "action", id = "Clear", label = "Clear the log", desc = "Resets it.", button = "Clear" },
		},
	}
end
local model = Model.build(Schema.new(entries()), layout())
local function getter(values)
	return function(id)
		local v = values[id]
		return if v == nil then Model.default(model.byId[id]) else v
	end
end

test("a layout that hides, repeats or invents a setting is refused", function()
	local function rejects(problem, change)
		local list, where = entries(), layout()
		local byId = {}
		for _, e in list do
			byId[e.id] = e
		end
		change(where, byId)
		local ok, err = pcall(function()
			Model.build(Schema.new(list), where)
		end)
		assert(not ok and string.find(tostring(err), problem, 1, true), problem .. " / " .. tostring(err))
	end
	rejects("ParryMode has no place", function(l) table.remove(l.tabs[2].left[1]) end)
	rejects("Clear has no place", function(l) l.tabs[2].right = {} end)
	rejects("ParryMode is shown twice", function(l) table.insert(l.tabs[1].left[1], "ParryMode") end)
	rejects("Nope is neither a setting nor a row", function(l) table.insert(l.tabs[1].left[1], "Nope") end)
	rejects("*nope is not a part of the menu", function(l) table.insert(l.tabs[1].left[1], "*nope") end)
	rejects("Combat is a tab twice", function(l) table.insert(l.tabs, l.tabs[2]) end)
	rejects("Home is missing", function(l) l.tabs[1].name = "Farm" end)
	rejects("on a tab that does not exist: Gone", function(l) l.homes.boss = "Gone" end)
	rejects("defined twice", function(l) l.rows[3].id = "Timers" end)
	rejects("has the id of a setting", function(l) l.rows[3].id = "ParryMode" end)
	rejects("no description or button text", function(l) l.rows[3].button = nil end)
	rejects("risky and on by default", function(_, s) s.InstaKillEnabled.default = true end)
	rejects("risky default", function(_, s) s.ParryMode.options[1].risk = "Bad." end)
	rejects("not a setting of type order", function(l) l.order = "FarmGoal" end)
	rejects("which only the running order can show", function(l) l.order = nil table.insert(l.tabs[1].left[1], "FarmQueue") end)
	rejects("activity without a description", function(_, s) s.FarmQueue.options = { { key = "boss", label = "Boss" } } s.FarmQueue.default = { "boss" } end)
	rejects("cannot be turned on", function(_, s) s.FarmQueueOn.options = { ACTIVITIES[1], ACTIVITIES[2] } end)
end)

test("rows keep their place, and a key goes with its toggle", function()
	local ids = {}
	for _, row in model.tabByName.Combat.columns[1][1].rows do
		table.insert(ids, row.id)
	end
	eq(ids, { "Build", "ParryEnabled", "ParryLeadMs", "ParryMode" })
	eq(model.tabByName.Home.columns[2][2].rows[1].arg, "Bosses")
	eq(model.tabOf.ParryKey, "Combat")
	eq(model.boxOf.ParryKey, "Defence")
	eq(model.tabOf.FarmGoal, "Home")
	eq(Model.usedWhen(model, model.byId.FarmBossTargets), "Only used when Goal is Farm Bosses, or your custom order has Boss Farm")
	eq(Model.usedWhen(model, model.byId.ParryMode), nil)
end)

test("the goal decides the plan, and only Custom can be rearranged", function()
	local order, editable = Model.running(model, getter({ FarmGoal = "Bosses" }))
	eq(order, { "boss", "side" })
	eq(editable, false)
	order, editable = Model.running(model, getter({ FarmGoal = "Custom", FarmQueue = { "jobs", "boss", "side" } }))
	eq(order, { "boss", "side" })
	eq(editable, true)
	eq(#(Model.running(model, getter({}))), 0)
	eq(Model.move({ "a", "b", "c" }, "c", -1), { "a", "c", "b" })
	eq(Model.move({ "a", "b", "c" }, "a", -1), { "a", "b", "c" })
	eq(Model.move({ "a", "b", "c" }, "a", 1), { "b", "a", "c" })
	eq(Model.move({ "a" }, "ghost", 1), { "a" })
end)

test("a key belongs to one setting", function()
	local get = getter({ ParryKey = "F" })
	eq((Model.keyOwner(model, get, "F", nil) :: any).id, "ParryEnabled")
	eq(Model.keyOwner(model, get, "F", "ParryKey"), nil)
	eq(Model.keyOwner(model, get, "None", nil), nil)
end)

test("search finds settings by name, description, option and place", function()
	local index = Search.index(model, function(id)
		return model.byId[id].options
	end)
	local function first(query)
		local hit = Search.find(index, query)[1]
		return hit and hit.id
	end
	eq(first("parry"), "ParryEnabled")
	eq(first("late"), "ParryLeadMs")
	eq(first("SUKUNA"), "FarmBossTargets")
	eq(first("boss farm"), "FarmBossTargets")
	eq(first("timing defence"), "ParryLeadMs")
	eq(first("boss timers"), nil)
	eq(first("zzz"), nil)
end)

test("values read as words with units", function()
	eq(Format.value(model.byId.ParryLeadMs, 18), "18 ms")
	eq(Format.value({ type = "number", unit = "%" }, 92), "92%")
	eq(Format.value({ type = "number", unit = " yen" }, 250000), "250,000 yen")
	eq(Format.number(0.5), "0.5")
	eq(Format.number(100), "100")
	eq(Format.number(999), "999")
	eq(Format.number(1000), "1,000")
	eq(Format.number(-1234567.25), "-1,234,567.25")
	eq(Format.value(model.byId.ParryMode, "Smart"), "Parry and dodge")
	eq(Format.value(model.byId.FarmBossTargets, {}), "None")
	eq(Format.value(model.byId.FarmBossTargets, { Jogo = true }), "Jogo")
	eq(Format.value(model.byId.FarmBossTargets, { Jogo = true, Choso = true, Sukuna = true }), "All 3")
	eq(Format.value(model.byId.FarmBossTargets, { Yuta = true }, { { key = "Yuta", label = "Yuta" } }), "All 1")
	eq(Format.value({ type = "number", unit = " runs", desc = "0 means no limit." }, 0), "No limit")
	eq(Format.sentence("Turn on x first"), "Turn on x first.")
	eq(Format.sentence("Gone."), "Gone.")
	eq(Format.key("RightShift"), "Right Shift")
end)

test("status is never blank or stale", function()
	local empty = Status.fill(nil)
	eq(empty.state, "off")
	eq(empty.headline, "Nothing is running")
	eq(empty.action.id, "start")
	eq(Status.fill({ state = "paused" }).action.id, "resume")
	eq(Status.fill({ state = "ready" }).action.id, "start")
	local s = Status.fill({
		state = "working",
		headline = "Fighting Jogo",
		progress = { value = 62, max = 100 },
		activities = { boss = { text = "Fighting Jogo", running = true } },
		steps = { { text = "1" }, { text = "2" }, { text = "3" }, { text = "4" } },
	})
	eq((s.progress :: any).text, "62%")
	eq(#s.steps, 3)
	eq(Status.fill({ progress = { value = 1, max = 0 } }).progress, nil)
	local old = Status.stale(s)
	eq(old.state, "waiting")
	eq(old.why, "Nothing was reported for 10 s. Last: Fighting Jogo.")
	eq(old.activities.boss, nil)
	eq(#old.steps, 3)
	-- a pause or a problem holds: its steps and its button stay
	for state, expires in { working = true, waiting = true, paused = false, attention = false, ready = false, off = false } do
		eq(Status.expires(Status.fill({ state = state })), expires)
	end
end)

test("layout stays inside the screen", function()
	for _, view in { { 1920, 1080, false }, { 1366, 700, false }, { 844, 354, true }, { 740, 324, true }, { 1180, 780, true } } do
		for _, user in { 80, 100, 130 } do
			local scale = Layout.scale(view[2], view[3], user)
			local w, h = Layout.window(view[1], view[2], view[3], scale)
			assert(w * scale <= view[1] and h * scale <= view[2], "window larger than the screen")
		end
	end
	eq(Layout.scale(768, false, 100), 1)
	eq(Layout.scale(1440, false, 90), 1440 / 1080 * 0.9)
	eq({ Layout.window(1920, 1080, false, 1) }, { 880, 600 })
	eq({ Layout.window(844, 354, true, 1) }, { 828, 342 })
	eq({ Layout.clamp(-40, 900, 200, 100, 1000, 600) }, { 0, 500 })
	eq({ Layout.clamp(50, 50, 2000, 100, 1000, 600) }, { 0, 50 })
	eq(Layout.valueAt(150, 100, 100, 0, 10), 5)
	eq(Layout.valueAt(999, 100, 100, 0, 10), 10)
	eq(Layout.valueAt(5, 0, 0, 3, 14), 3)
	eq(Layout.ratio(60, -25, 60), 1)
end)

test("text contrast is at least 4.5 to 1", function()
	local function luminance(hex)
		local sum = 0
		for i, weight in { 0.2126, 0.7152, 0.0722 } do
			local c = tonumber(string.sub(hex, i * 2, i * 2 + 1), 16) / 255
			sum += weight * (if c <= 0.03928 then c / 12.92 else ((c + 0.055) / 1.055) ^ 2.4)
		end
		return sum
	end
	local function readable(text, back)
		local a, b = luminance(Theme[text]), luminance(Theme[back])
		local ratio = (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05)
		print(string.format("  %s on %s %.1f", text, back, ratio))
		assert(ratio >= 4.5, text .. " on " .. back .. " is " .. ratio)
	end
	for _, back in { "box", "raised", "side", "bg" } do
		for _, text in { "text", "soft", "mute", "accent", "bad", "why" } do
			readable(text, back)
		end
	end
	readable("text", "control")
	readable("hint", "control")
	readable("group", "side")
	readable("white", "active")
	readable("why", "need")
	readable("ink", "accent")
	readable("white", "alert")
	readable("soft", "hover")
end)

print(passed .. " ui tests passed")
