-- Run with `luau tests/settings-store_spec.luau` from the repo root.
local Schema = require("../src/core/settings-schema")
local Store = require("../src/core/settings-store")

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

local PATH = "KyubiCalamity.json"

local function copy(value)
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for key, member in value do
		out[key] = copy(member)
	end
	return out
end

-- Stands for HttpService: text is a ticket for a deep copy, anything else does not parse.
local documents = {}
local json = {
	encode = function(value)
		table.insert(documents, copy(value))
		return "doc " .. #documents
	end,
	decode = function(text)
		local index = tonumber(string.match(text, "^doc (%d+)$"))
		return copy(documents[index or error("cannot parse")])
	end,
}

local BOSSES = { { key = "sukuna", label = "Sukuna" }, { key = "jogo", label = "Jogo" } }
local function schema()
	return Schema.new({
		{ id = "BossFarmEnabled", type = "toggle", default = false, label = "Boss farm", desc = "d" },
		{ id = "FarmDistance", type = "number", default = 5, min = 3, max = 14, step = 1, label = "Distance", desc = "d", needs = { "BossFarmEnabled" }, hook = "root" },
		{ id = "Bosses", type = "set", default = { "sukuna" }, options = BOSSES, label = "Bosses", desc = "d" },
		{ id = "Queue", type = "order", default = { "sukuna", "jogo" }, options = BOSSES, label = "Order", desc = "d" },
	})
end

-- One player's disk; `open` is a new run of the script on it.
local function machine(text)
	local world = { now = 100, disk = { [PATH] = text }, writes = 0 }
	world.files = {
		exists = function(path)
			return world.disk[path] ~= nil
		end,
		read = function(path)
			if world.readFails then
				error("read refused")
			end
			return world.disk[path]
		end,
		write = function(path, body)
			if world.writeFails then
				error("disk full")
			end
			world.writes += 1
			world.disk[path] = body
		end,
	}
	function world.open(change)
		local shape = schema()
		local options = {
			schema = shape,
			path = PATH,
			version = 1,
			migrations = { [0] = Schema.migrateLabels(shape) },
			files = world.files,
			json = json,
			clock = function()
				return world.now
			end,
			onError = function(id, err)
				world.listenerError = id .. tostring(err)
			end,
		}
		if change then
			change(options)
		end
		return Store.open(options)
	end
	return world
end

test("a new player gets defaults and no file is written", function()
	local world = machine()
	local store, report = world.open()
	eq(report.status, "new")
	eq(store:get("FarmDistance"), 5)
	eq(store:get("BossFarmEnabled"), false)
	eq(store:get("Bosses").sukuna, true)
	world.now += 10
	store:step()
	eq(world.writes, 0)
end)

test("what is saved in one run is active in the next, ids ending in Enabled too", function()
	local world = machine()
	local store = world.open()
	store:set("BossFarmEnabled", true)
	store:set("FarmDistance", 9)
	store:set("Bosses", { jogo = true })
	store:set("Queue", { "jogo", "sukuna" })
	world.now += 1.5
	eq(store:step(), true)
	local again, report = world.open()
	eq(report.status, "loaded")
	eq(#report.adjusted, 0)
	eq(again:get("BossFarmEnabled"), true)
	eq(again:get("FarmDistance"), 9)
	eq(again:get("Bosses").jogo, true)
	eq(again:get("Bosses").sukuna, nil)
	eq(again:get("Queue")[1], "jogo")
	eq(again:status("FarmDistance").effective, true)
end)

test("the old hub's flat file loads through migration 0 to 1", function()
	local world = machine(json.encode({ FarmDistance = 8, Bosses = { "Jogo" }, OldThing = { 1, 2 } }))
	local store, report = world.open()
	eq(report.status, "migrated")
	eq(store:get("FarmDistance"), 8)
	eq(store:get("Bosses").jogo, true)
	eq(store:get("Bosses").sukuna, nil)
	eq(world.writes, 0)
	store:save()
	local saved = json.decode(world.disk[PATH])
	eq(saved.schema, 1)
	eq(saved.values.FarmDistance, 8)
	eq(saved.values.Bosses[1], "jogo")
	eq(saved.values.OldThing[2], 2, "unknown ids are kept")
	eq(saved.values.BossFarmEnabled, nil, "defaults are not written")
	local _, second = world.open()
	eq(second.status, "loaded")
end)

test("migrations run in order from the file's version", function()
	local function double(options)
		options.version = 2
		options.migrations[1] = function(values)
			local out = table.clone(values)
			out.FarmDistance = values.FarmDistance * 2
			return out
		end
	end
	for version, text in { [0] = json.encode({ FarmDistance = 4 }), [1] = json.encode({ schema = 1, values = { FarmDistance = 4 } }) } do
		local store, report = machine(text).open(double)
		eq(report.status, "migrated", version)
		eq(store:get("FarmDistance"), 8, version)
	end
	local store = machine(json.encode({ schema = 2, values = { FarmDistance = 4 } })).open(double)
	eq(store:get("FarmDistance"), 4)
	eq(pcall(machine().open, function(options)
		options.version = 2
	end), false, "a missing migration is a programmer error")
end)

test("bad values are corrected and reported", function()
	local world = machine(json.encode({
		schema = 1,
		values = { FarmDistance = 0 / 0, BossFarmEnabled = "yes", Bosses = 5, Queue = { "gone" } },
	}))
	local store, report = world.open()
	eq(table.concat(report.adjusted, ","), "BossFarmEnabled,Bosses,FarmDistance,Queue")
	assert(report.message)
	eq(store:get("FarmDistance"), 5)
	eq(store:get("BossFarmEnabled"), false)
	eq(#store:get("Queue"), 2)
end)

test("a corrupt file is put aside, defaults load, and the next run is clean", function()
	local broken = { "", "{ half", json.encode("text"), json.encode({ schema = "x", values = {} }), json.encode({ schema = 1 }), json.encode({ schema = 0.5, values = {} }) }
	for index, text in broken do
		local world = machine(text)
		world.disk["KyubiCalamity.corrupt.json"] = "an older one"
		local store, report = world.open()
		eq(report.status, "recovered", index)
		assert(string.find(report.message, "KyubiCalamity.corrupt-2.json", 1, true), report.message)
		eq(world.disk["KyubiCalamity.corrupt-2.json"], text, index)
		eq(world.disk["KyubiCalamity.corrupt.json"], "an older one", index)
		eq(store:get("FarmDistance"), 5, index)
		local _, second = world.open()
		eq(second.status, "loaded", index)
	end
end)

test("a migration that throws counts as a corrupt file", function()
	local world = machine(json.encode({ FarmDistance = 4 }))
	local _, report = world.open(function(options)
		options.migrations[0] = function()
			error("boom")
		end
	end)
	eq(report.status, "recovered")
end)

test("a file that cannot be read, copied, or is newer is never overwritten", function()
	local newer = json.encode({ schema = 9, values = { FarmDistance = 4 } })
	local cases = {
		{ text = newer },
		{ text = "{ half", writeFails = true },
		{ text = newer, readFails = true },
	}
	for index, case in cases do
		local world = machine(case.text)
		world.writeFails, world.readFails = case.writeFails, case.readFails
		local store, report = world.open()
		eq(report.status, "locked", index)
		assert(report.message, index)
		world.writeFails, world.readFails = false, false
		store:set("FarmDistance", 9)
		eq(store:get("FarmDistance"), 9, index)
		world.now += 10
		eq(store:step(), true, index)
		eq(store:save(), false, index)
		eq(world.disk[PATH], case.text, index)
	end
end)

test("without file functions everything works except saving", function()
	local store, report = machine().open(function(options)
		options.files = nil
	end)
	eq(report.status, "locked")
	store:set("FarmDistance", 9)
	eq(store:get("FarmDistance"), 9)
	eq(store:save(), false)
end)

test("saving waits for the last change and retries after a failure", function()
	local world = machine()
	local store = world.open()
	store:set("FarmDistance", 6)
	world.now += 1
	store:set("FarmDistance", 7)
	world.now += 1
	store:step()
	eq(world.writes, 0)
	world.now += 0.5
	world.writeFails = true
	local ok, err = store:step()
	eq(ok, false)
	assert(string.find(err, "disk full", 1, true))
	eq(store:step(), true)
	world.writeFails = false
	world.now += 1.5
	store:step()
	store:step()
	eq(world.writes, 1)
end)

test("set validates, refuses NaN, and tells listeners only about real changes", function()
	local world = machine()
	local store = world.open()
	local heard = {}
	store:onChanged("FarmDistance", function()
		error("broken row")
	end)
	local stop = store:onChanged("FarmDistance", function(value, id)
		table.insert(heard, id .. value)
	end)
	eq(store:set("FarmDistance", 99), 14)
	local value, problem = store:set("FarmDistance", 0 / 0)
	eq(value, 14)
	assert(problem)
	store:set("FarmDistance", 14)
	stop()
	stop()
	store:set("FarmDistance", 3)
	eq(table.concat(heard, ","), "FarmDistance14")
	assert(string.find(world.listenerError, "broken row", 1, true))
	eq(pcall(store.set, store, "Nope", 1), false)
	eq(pcall(store.get, store, "Nope"), false)
end)

test("row status follows needs and missing hooks", function()
	local store = machine().open()
	eq(store:status("FarmDistance").text, 'Turn on "Boss farm" first')
	store:set("BossFarmEnabled", true)
	eq(store:status("FarmDistance").effective, true)
	store:setMissingHook("root", "Not available: test")
	eq(store:status("FarmDistance").text, "Not available: test")
	store:setMissingHook("root", nil)
	eq(store:status("FarmDistance").enabled, true)
end)

print(string.format("settings-store_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("settings-store_spec failed", 0)
end
