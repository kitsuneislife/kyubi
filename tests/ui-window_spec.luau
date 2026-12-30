-- Opens the window in the fake Roblox of tests/harness, on a PC and on a phone, and uses it.
-- Run: tests/harness/pack-ui.sh && luau tests/ui-window_spec.luau
-- The fake has no text layout: this shows what is built and what a press does, not how it looks.
local Types = require("./harness/types")
local World = require("./harness/world")
local source = require("./harness/ui_source")

local Vector2, Enum = Types.Vector2, Types.Enum
local PHONE = { screen = Vector2.new(740, 330), touch = true }

local passed, failed = 0, 0
local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end
local function eq(got, want, what: string?)
	if got ~= want then
		error(`{what or "value"}: got {tostring(got)}, want {tostring(want)}`, 2)
	end
end

local function open(opts, prepare: ((any) -> ())?)
	local world = World.new(opts)
	if prepare then
		prepare(world)
	end
	local chunk = assert(loadstring(source, "=ui"))
	setfenv(chunk, world.env)
	local parts = chunk()
	local tree = world.tree
	local s = { world = world, tree = tree, actions = {} }
	s.scope = parts.Scope.new("test")
	s.store = parts.Store.open({
		schema = parts.Settings.schema,
		path = "x.json",
		version = parts.Settings.version,
		migrations = parts.Settings.migrations,
		json = { encode = function() return "" end, decode = function() return {} end },
		clock = function() return world.sched.now end,
	})
	s.layout = parts.Layout
	s.win = parts.UI.window({
		game = "Calamity",
		version = "test",
		settings = parts.Settings.schema,
		store = s.store,
		layout = parts.Layout,
		scope = s.scope,
		onAction = function(id)
			table.insert(s.actions, id)
		end,
	})
	s.gui = tree.child(world.hui, "kyubi")

	function s.settle(seconds: number?)
		world.advance(seconds or 0.1)
		local e = world.sched.errors[1]
		if e then
			error(e.message .. "\n" .. e.trace, 2)
		end
		for name, where in world.unknown do
			error("the fake does not have " .. name .. " at " .. where, 2)
		end
		if world.warnings[1] then
			error("warned: " .. world.warnings[1], 2)
		end
	end
	-- Everything on screen, so not what sits in something hidden.
	function s.each(at, fn)
		for _, inst in at:GetChildren() do
			if not inst:IsA("GuiObject") or tree.get(inst, "Visible") then
				fn(inst)
				s.each(inst, fn)
			end
		end
	end
	function s.named(name: string, at: any?)
		local found
		s.each(at or s.gui, function(inst)
			if not found and tree.get(inst, "Name") == name then
				found = inst
			end
		end)
		return found
	end
	function s.says(text: string, at: any?)
		local found
		s.each(at or s.gui, function(inst)
			if (inst:IsA("TextLabel") or inst:IsA("TextButton")) and string.find(tree.get(inst, "Text"), text, 1, true) then
				found = found or inst
			end
		end)
		return found
	end
	function s.press(inst)
		assert(inst, "nothing to press")
		tree.fire(inst, "Activated")
		s.settle()
	end
	function s.answer(label: string)
		local button
		s.each(s.named("Question"), function(inst)
			if inst:IsA("TextButton") and tree.get(inst, "Text") == label then
				button = inst
			end
		end)
		s.press(button)
	end
	function s.key(name: string)
		local input = { KeyCode = Enum.KeyCode[name], UserInputType = Enum.UserInputType.Keyboard, UserInputState = Enum.UserInputState.Begin }
		tree.fire(world.services.UserInputService, "InputBegan", input, false)
		s.settle()
	end
	function s.search(text: string)
		tree.set(s.named("Search"), "Text", text)
		s.settle()
	end
	function s.goal(key: string)
		s.store:set("FarmGoal", key)
		s.settle()
	end
	s.settle()
	return s
end

for name, opts in { pc = {}, ["small pc"] = { screen = Vector2.new(800, 500) }, phone = PHONE } :: { [string]: any } do
	test(name .. ": every tab opens under every goal and the window fits", function()
		local s = open(opts)
		local size, screen = s.tree.get(s.named("Window"), "AbsoluteSize"), s.tree.screen
		assert(size.X <= screen.X and size.Y <= screen.Y, `{size} does not fit {screen}`)
		if name == "pc" then
			eq(tostring(size), "880, 600", "size")
		end
		for _, option in s.store:optionsFor("FarmGoal") do
			s.goal(option.key)
			for _, tab in s.win.ctx.model.tabs do
				s.win:go(tab.name)
				s.settle()
				assert(#s.named("Page"):GetDescendants() > 3, tab.name .. " is empty")
			end
		end
	end)
end

for name, opts in { pc = {}, phone = PHONE } :: { [string]: any } do
	test(name .. ": every button of every tab can be pressed", function()
		local s = open(opts)
		s.goal("custom")
		for _, tab in s.win.ctx.model.tabs do
			s.win:go(tab.name)
			s.settle()
			local buttons = {}
			s.each(s.named("Page"), function(inst)
				if inst:IsA("TextButton") and s.tree.get(inst, "Interactable") then
					table.insert(buttons, inst)
				end
			end)
			for _, button in buttons do
				-- a press can rebuild the page; then the rest of the old buttons are gone
				if button:IsDescendantOf(s.gui) then
					s.press(button)
					if s.named("Question") then
						s.answer("Cancel")
					end
					s.key("Escape")
				end
			end
		end
	end)
end

test("a narrow PC window has one column, so number rows keep room for their names", function()
	for _, case in {
		{ opts = {}, single = false },
		{ opts = { screen = Vector2.new(850, 600) }, single = false },
		{ opts = { screen = Vector2.new(800, 500) }, single = true },
		{ opts = { screen = Vector2.new(720, 500) }, single = true }, -- a window of 688
		{ opts = PHONE, single = false }, -- no slider beside the name
	} do
		local s = open(case.opts)
		local single = false
		for _, child in s.named("Columns"):GetChildren() do
			single = single or child:IsA("UIListLayout")
		end
		eq(single, case.single, tostring(s.tree.screen))
	end
end)
test("a set stays open, and All and None work", function()
	local s = open({})
	s.goal("boss")
	local anchor = s.named("Goal")
	s.win.ctx.openList(anchor, { id = "FarmBossTargets" })
	s.settle()
	local function chosen()
		local n = 0
		for _ in s.store:get("FarmBossTargets") do
			n += 1
		end
		return n
	end
	s.press(s.says("None", s.named("List")))
	eq(chosen(), 0)
	assert(s.named("List"), "closed")
	s.press(s.says("All", s.named("List")))
	eq(chosen(), #s.store:optionsFor("FarmBossTargets"))
end)

test("an open list follows its options and keeps what was typed", function()
	local s = open({})
	local function offer(count: number)
		local options = {}
		for i = 1, count do
			options[i] = { key = "boss" .. i, label = "Boss number " .. i }
		end
		s.store:setLiveOptions("FarmBossTargets", options)
		s.win:status({ state = "working", headline = "x", why = tostring(count) })
		s.settle()
	end
	offer(11)
	s.win.ctx.openList(s.named("Goal"), { id = "FarmBossTargets" })
	s.settle()
	local find
	s.each(s.named("List"), function(inst)
		find = if inst:IsA("TextBox") then inst else find
	end)
	s.tree.set(find, "Text", "number 1")
	s.settle()
	assert(not s.says("Boss number 12", s.named("List")))
	offer(12)
	assert(s.says("Boss number 12", s.named("List")), "the new boss is not in the open list")
	assert(not s.says("Boss number 2", s.named("List")), "the search was lost")
	local list = s.named("List")
	offer(12)
	eq(s.named("List"), list, "built again for nothing")
end)

test("why a run ended stays on screen until another goal is chosen", function()
	local s = open({})
	s.goal("raid")
	local label = s.win.ctx:goal().label
	s.win:status({ state = "ready", headline = label, why = "Finished: level 60 reached." })
	s.settle()
	assert(s.says("Finished: level 60 reached."), "the reason is not shown")
	s.goal("boss")
	assert(not s.says("Finished: level 60 reached."), "the reason of another goal")
end)

test("the order moves one place at a time", function()
	local s = open({})
	local first, second = s.store:get("FarmQueue")[1], s.store:get("FarmQueue")[2]
	s.win.ctx:moveQueued(first, 1)
	eq(s.store:get("FarmQueue")[1], second)
	eq(s.store:get("FarmQueue")[2], first)
end)

test("choosing a goal never starts it", function()
	local s = open({})
	s.press(s.named("Goal"))
	local list = s.named("List")
	assert(s.says("Farm bosses", list), "no bosses in the list")
	assert(s.says("Reroll", list), "no Reroll in the list")
	s.press(s.tree.get(s.says("Auto raid", list), "Parent").Parent)
	eq(s.store:get("FarmGoal"), "raid")
	eq(#s.actions, 0, "actions")
	eq(s.named("List"), nil, "list")
	eq(s.tree.get(s.named("Main"), "Text"), "Start")
	s.press(s.named("Main"))
	eq(s.actions[1], "start")
end)

test("the old automation toggles are nowhere", function()
	local s = open({})
	for _, id in { "FarmAutoPhoneJobs", "FarmAutoRaid", "FarmAutoGrade" } do
		eq(s.win.ctx.model.byId[id], nil, id)
	end
end)

test("changing the goal while it runs tells the script", function()
	local s = open({})
	s.goal("raid")
	s.win:status({ state = "working", headline = "Raiding", why = "x" })
	s.win.ctx:pickGoal("boss")
	s.settle()
	eq(s.actions[1], "goal-changed")
	assert(s.says("Goal changed"), "no notice")
end)

-- H2
test("a pause keeps its steps and Resume without new reports", function()
	local s = open({})
	s.goal("raid")
	s.win:status({ state = "paused", headline = "Paused", why = "You paused it.", steps = { { text = "Buy a potion", why = "You have none." } } })
	s.settle(30)
	eq(s.tree.get(s.named("State"), "Text"), "Paused")
	eq(s.tree.get(s.named("Main"), "Text"), "Resume")
	assert(s.says("Buy a potion"), "the step is gone")
end)
test("a line that stops being reported does not stay as if it were true", function()
	local s = open({})
	s.goal("raid")
	s.win:status({ state = "working", headline = "Fighting Jogo", why = "x" })
	s.settle(1)
	eq(s.tree.get(s.named("State"), "Text"), "Running")
	s.settle(30)
	eq(s.tree.get(s.named("State"), "Text"), "Waiting")
	assert(s.says("No news"), "still shown")
end)

-- H3
for how, leave in
	{
		["another page"] = function(s) s.win:go("Combat") end,
		search = function(s) s.search("boss") end,
		hiding = function(s) s.win:hide() end,
		shrinking = function(s) s.win:shrink() end,
		["a question"] = function(s) s.win:confirm({ title = "Sure?" }, function() end) end,
	} :: { [string]: (any) -> () }
do
	test("a key stops being asked for after " .. how, function()
		local s = open({})
		local before = s.store:get("UiHideKey")
		s.win.ctx.captureKey("UiHideKey")
		s.settle()
		eq(s.win.ctx.capturing, "UiHideKey")
		leave(s)
		s.settle()
		eq(s.win.ctx.capturing, nil, "capturing")
		s.key("J")
		eq(s.store:get("UiHideKey"), before, "key")
	end)
end
test("the next key is taken, Escape leaves it, Backspace clears it", function()
	local s = open({})
	local function ask(key)
		s.win.ctx.captureKey("UiHideKey")
		s.settle()
		s.key(key)
		return s.store:get("UiHideKey")
	end
	eq(ask("J"), "J")
	eq(ask("Escape"), "J")
	assert(ask("Backspace") ~= "J", "not cleared")
end)

test("a risky switch asks first, and closing the question means no", function()
	local s = open({})
	local risky
	for _, entry in s.win.ctx.model.settings.entries do
		if entry.type == "toggle" and entry.risk and entry.default == false and not entry.needs then
			risky = risky or entry.id
		end
	end
	s.win.ctx:request(risky, true)
	s.settle()
	assert(s.named("Question"), "no question")
	s.answer("Cancel")
	eq(s.store:get(risky), false)
	s.win.ctx:request(risky, true)
	s.settle()
	s.answer("Turn on")
	eq(s.store:get(risky), true)
end)

test("search finds settings and says when there are none", function()
	local s = open({})
	s.search("webhook zzz")
	assert(s.says("No setting matches"), "nothing said")
	s.search("walk")
	assert(not s.says("No setting matches"), "found nothing for walk")
	s.win:go("Info")
	s.settle()
	eq(s.tree.get(s.named("Search"), "Text"), "", "search box")
end)

test("a phone has no keys: hiding leaves the small button", function()
	local s = open(PHONE)
	s.win:hide()
	s.settle()
	eq(s.named("Window"), nil, "window")
	s.press(s.named("Mini"))
	assert(s.named("Window"), "did not come back")
end)

test("closing asks, then leaves nothing", function()
	local s = open({})
	s.press(s.named("Close"))
	assert(s.says("Close kyubi?"), "no question")
	s.answer("Close")
	eq(s.scope:isClosed(), true)
	eq(s.tree.child(s.world.hui, "kyubi"), nil, "gui")
	s.settle(30)
end)

-- The logo: text unless everything it needs is there and works ----------------------------------------
local PNG = "\137PNG and the rest"
local function withLogo(answer: any, prepare: ((any) -> ())?)
	local asked = { count = 0 }
	local s = open({}, function(world)
		world.store.genv.getcustomasset = function(path)
			return "rbxasset://" .. path
		end
		world.request = function()
			asked.count += 1
			return answer()
		end
		if prepare then
			prepare(world)
		end
	end)
	s.win:go("Info")
	s.settle()
	return s, asked
end
local function isText(s)
	eq(s.named("Logo"), nil, "logo")
	assert(s.says("kyubi", s.named("Page")), "no name")
	assert(s.says("kyubi", s.named("Title")), "no name in the title bar")
	s.win:shrink()
	s.settle()
	eq(s.named("Logo"), nil, "small logo")
	assert(s.says("kyubi", s.named("Mini")), "no name on the button")
end
local function png()
	return PNG
end

test("logo: the name is text without getcustomasset", function()
	local s, asked = withLogo(png, function(world)
		world.store.genv.getcustomasset = nil
	end)
	isText(s)
	eq(asked.count, 0, "downloads")
end)
test("logo: the name is text without writefile", function()
	local s, asked = withLogo(png, function(world)
		-- the fake always has it: hide it the way an executor lacks it
		world.env.writefile = false
	end)
	isText(s)
	eq(asked.count, 0, "downloads")
end)
test("logo: the name is text when the download fails", function()
	isText((withLogo(function()
		error("HTTP 404")
	end)))
end)
test("logo: a web page is not kept as a picture", function()
	local s = withLogo(function()
		return "404: Not Found"
	end)
	isText(s)
	eq(next(s.world.store.files), nil, "files")
end)
test("logo: the window is there while the download never ends", function()
	local s = withLogo(function()
		return coroutine.yield()
	end)
	isText(s)
end)
test("logo: shown at 32 or more, and downloaded once", function()
	local s, asked = withLogo(png)
	local function check(where: string)
		local logo = s.named("Logo", s.named(where))
		assert(logo, "no logo on " .. where)
		local size = s.tree.get(logo, "AbsoluteSize")
		assert(size.X >= 32 and size.X == size.Y, where .. " " .. tostring(size))
	end
	check("Title")
	eq(s.says("kyubi", s.named("Title")), nil, "the name beside its picture")
	check("Page")
	s.win:shrink()
	s.settle()
	check("Mini")
	eq(asked.count, 1, "downloads")
	local _, again = withLogo(png, function(world)
		for path, text in s.world.store.files do
			world.store.files[path] = text
		end
	end)
	eq(again.count, 0, "downloads of a second run")
end)

print(`{passed} passed, {failed} failed`)
if failed > 0 then
	error("ui-window_spec failed", 0)
end
