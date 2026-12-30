-- Run with `luau tests/queue_spec.luau` from the repo root.
local Queue = require("../src/core/queue")

local passed, failed = 0, 0
local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end
local function eq(actual, expected, what)
	if actual ~= expected then
		error(`{what or "value"}: expected {tostring(expected)}, got {tostring(actual)}`, 2)
	end
end

local function setup(order)
	local world = { now = 100, order = order or { "boss", "raid", "quests" }, on = {}, ready = {}, busy = {} }
	local entries = {}
	for _, id in { "boss", "raid", "quests" } do
		world.on[id], world.ready[id], world.busy[id] = true, true, false
		table.insert(entries, {
			id = id,
			name = string.upper(id),
			enabled = function()
				return world.on[id]
			end,
			ready = function(snapshot)
				eq(snapshot, "snap")
				return world.ready[id], id .. " is on cooldown"
			end,
			busy = function()
				return world.busy[id]
			end,
		})
	end
	world.queue = Queue.new({
		clock = function()
			return world.now
		end,
		order = function()
			return world.order
		end,
		entries = entries,
	})
	return world, function()
		return world.queue:step("snap")
	end
end

test("the player's order decides, and unlisted entries go last", function()
	local _, step = setup({ "quests", "nonsense", "quests" })
	local pick = step()
	eq(pick.current, "quests")
	eq(pick.changed, true)
	eq(#pick.skipped, 0)
	eq(step().changed, false)
end)

test("skipped entries say why, in order", function()
	local world, step = setup()
	world.on.raid = false
	world.ready.boss = false
	local pick = step()
	eq(pick.current, "quests")
	eq(pick.skipped[1].reason, "boss is on cooldown")
	eq(pick.skipped[2].reason, "Off")
end)

test("with nothing to run the text names the first blocked entry", function()
	local world, step = setup()
	world.ready.boss, world.ready.raid, world.on.quests = false, false, false
	local pick = step()
	eq(pick.current, nil)
	eq(pick.text, "Waiting: BOSS. boss is on cooldown")
	world.on.boss, world.on.raid = false, false
	eq(step().text, "Off")
end)

test("a better entry waits for the dwell, then takes over", function()
	local world, step = setup()
	world.ready.boss = false
	eq(step().current, "raid")
	world.ready.boss = true
	world.now += 0.5
	eq(step().current, "raid")
	world.now += 0.5
	local pick = step()
	eq(pick.current, "boss")
	eq(pick.previous, "raid")
end)

test("a busy entry is not switched away from, even when not ready", function()
	local world, step = setup({ "raid", "boss", "quests" })
	step()
	world.now += 10
	world.order = { "boss", "raid", "quests" }
	world.busy.raid, world.ready.raid = true, false
	local pick = step()
	eq(pick.current, "raid")
	eq(#pick.skipped, 0)
	world.busy.raid = false
	eq(step().current, "boss")
end)

test("turning the current entry off switches at once", function()
	local world, step = setup()
	world.busy.boss = true
	step()
	world.on.boss = false
	eq(step().current, "raid")
end)

test("set aside skips at once, shows the time left, and ends by itself", function()
	local world, step = setup()
	step()
	world.queue:setAside("boss", 120, "could not reach the boss")
	local pick = step()
	eq(pick.current, "raid")
	eq(pick.skipped[1].reason, "Set aside for 120 s: could not reach the boss")
	world.now += 119
	eq(step().current, "raid")
	world.now += 1
	eq(step().current, "boss")
end)

test("turning an entry off and on clears its set aside", function()
	local world, step = setup()
	world.queue:setAside("boss", 120, "stuck")
	step()
	world.on.boss = false
	step()
	world.on.boss = true
	world.now += 1
	eq(step().current, "boss")
end)

test("flickering readiness changes the pick at most once per second", function()
	local world, step = setup()
	world.ready.raid = false
	local changes = 0
	for frame = 1, 600 do
		world.now += 1 / 60
		world.ready.boss = frame % 2 == 0
		if step().changed then
			changes += 1
		end
	end
	assert(changes <= 11, "changes: " .. changes)
end)

test("declaration mistakes are errors", function()
	local world = setup()
	eq(pcall(world.queue.setAside, world.queue, "nope", 1, "x"), false)
	local entry = { id = "a", name = "A" }
	eq(pcall(Queue.new, { entries = { entry, entry } }), false)
end)

test("an entry whose check fails is skipped with a reason, the others run", function()
	local world = { now = 100, broken = nil, errors = {} }
	local function check(what, value)
		return function()
			if world.broken == what then
				error(what .. " broke")
			end
			return value
		end
	end
	local function yes()
		return true
	end
	local queue = Queue.new({
		clock = function()
			return world.now
		end,
		order = function()
			if world.broken == "order" then
				error("order broke")
			end
			return { "a", "b" }
		end,
		entries = {
			{ id = "a", name = "A", enabled = check("enabled", true), ready = check("ready", true), busy = check("busy", false) },
			{ id = "b", name = "B", enabled = yes, ready = yes },
		},
		onError = function(id, err)
			table.insert(world.errors, id .. ": " .. tostring(err))
		end,
	})
	for index, what in { "enabled", "ready", "busy" } do
		world.broken = nil
		world.now += 2
		queue:step("snap")
		world.now += 2
		eq(queue:step("snap").current, "a", what)
		world.broken = what
		world.now += 2
		for _ = 1, 10 do
			world.now += 0.125
			local pick = queue:step("snap")
			if what ~= "busy" then
				eq(pick.current, "b", what)
				eq(pick.skipped[1].reason, "Its check failed, see the log", what)
			end
		end
		eq(#world.errors, index, "reported once: " .. what)
		assert(string.find(world.errors[index], "a: .*" .. what .. " broke"), world.errors[index])
	end
	world.broken = "order"
	world.now += 2
	assert(queue:step("snap").current)
	eq(world.errors[4] ~= nil and string.find(world.errors[4], "order broke", 1, true) ~= nil, true)
end)

test("a set aside without a real number of seconds is refused", function()
	local world = setup()
	eq(pcall(world.queue.setAside, world.queue, "boss", 0 / 0, "x"), false)
end)

print(string.format("queue_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("queue_spec failed", 0)
end
