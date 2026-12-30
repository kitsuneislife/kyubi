-- Run with `luau tests/scope_spec.luau` from the repo root.
local Scope = require("../src/core/scope")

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

local function setup()
	local log, errors = {}, {}
	local scope = Scope.new("hub", {
		onError = function(name, err)
			table.insert(errors, name .. ": " .. tostring(err))
		end,
	})
	local function note(text)
		return function()
			table.insert(log, text)
		end
	end
	return scope, log, errors, note
end

test("cleans newest first, and only once", function()
	local scope, log, _, note = setup()
	scope:add(note("a"))
	scope:add(note("b"))
	scope:add(note("c"))
	scope:clean()
	scope:clean()
	eq(table.concat(log, ""), "cba")
	eq(scope:isClosed(), true)
end)

test("one failing cleanup does not stop the rest", function()
	local scope, log, errors, note = setup()
	scope:add(note("a"))
	scope:add(function()
		error("boom")
	end)
	scope:add(note("c"))
	scope:clean()
	eq(table.concat(log, ""), "ca")
	eq(#errors, 1)
	assert(string.find(errors[1], "boom", 1, true))
end)

test("knows connections, instances, custom methods and threads", function()
	local scope, log = setup()
	local function object(method)
		return {
			[method] = function(self)
				table.insert(log, self and method)
			end,
		}
	end
	local connection = object("Disconnect")
	eq(scope:add(connection), connection)
	scope:add(object("Destroy"))
	scope:add(object("Remove"), "Remove")
	local thread = coroutine.create(function()
		coroutine.yield()
		table.insert(log, "leaked")
	end)
	coroutine.resume(thread)
	scope:add(thread)
	scope:clean()
	eq(table.concat(log, ","), "Remove,Destroy,Disconnect")
	eq(coroutine.status(thread), "dead")
	eq(pcall(scope.add, scope, 5), false)
end)

test("the injected cancel is used for threads", function()
	local cancelled
	local scope = Scope.new("hub", {
		cancel = function(thread)
			cancelled = thread
		end,
	})
	local thread = coroutine.create(function() end)
	scope:add(thread)
	scope:clean()
	eq(cancelled, thread)
end)

test("a thread inside the scope may clean it", function()
	local scope, log, errors, note = setup()
	scope:add(note("a"))
	local thread
	thread = coroutine.create(function()
		scope:add(thread)
		scope:clean()
		table.insert(log, "end")
	end)
	assert(coroutine.resume(thread))
	eq(table.concat(log, ","), "a,end")
	eq(#errors, 0)
end)

test("things added after the cleanup are undone at once", function()
	local scope, log, _, note = setup()
	scope:clean()
	scope:add(note("late"))
	scope:child("feature"):add(note("later"))
	eq(table.concat(log, ","), "late,later")
	local lighting = { Brightness = 2 }
	scope:set(lighting, "Brightness", 9)
	eq(lighting.Brightness, 2)
end)

test("children end with the parent, in order, or earlier alone", function()
	local scope, log, _, note = setup()
	scope:add(note("a"))
	local first = scope:child("first")
	first:add(note("b"))
	local second = scope:child("second")
	second:add(note("c"))
	scope:add(note("d"))
	first:clean()
	eq(#scope._items, 3, "a finished child leaves nothing in its parent")
	scope:clean()
	eq(table.concat(log, ""), "bdca")
	eq(second:isClosed(), true)
end)

test("every changed property is restored, even when changed twice", function()
	local scope = setup()
	local humanoid = { AutoRotate = true, WalkSpeed = 16 }
	scope:set(humanoid, "AutoRotate", false)
	scope:set(humanoid, "WalkSpeed", 30)
	scope:set(humanoid, "WalkSpeed", 50)
	eq(humanoid.WalkSpeed, 50)
	scope:clean()
	eq(humanoid.WalkSpeed, 16)
	eq(humanoid.AutoRotate, true)
end)

test("running again unloads the old copy first", function()
	local registry = {}
	local old, log, _, note = setup()
	old:add(note("old gone"))
	old:replaceRunning(registry, "unload")
	local new = Scope.new("new")
	new:replaceRunning(registry, "unload")
	eq(table.concat(log, ","), "old gone")
	eq(new:isClosed(), false)
	old:clean()
	assert(registry.unload, "the old copy must not unregister the new one")
	registry.unload()
	eq(new:isClosed(), true)
	eq(registry.unload, nil)
end)

test("a failing onError does not stop the cleanup", function()
	local log = {}
	local scope = Scope.new("hub", {
		onError = function()
			error("no log any more")
		end,
	})
	scope:add(function()
		table.insert(log, "a")
	end)
	scope:add(function()
		error("boom")
	end)
	scope:clean()
	eq(log[1], "a")
end)

test("a cleanup method that does not exist is refused at once", function()
	local scope = Scope.new("hub")
	eq(pcall(scope.add, scope, {}, "Destory"), false)
	eq(pcall(scope.add, scope, {}, "Destroy"), false)
end)

print(string.format("scope_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("scope_spec failed", 0)
end
