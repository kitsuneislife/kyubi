-- Run with `luau tests/settings-schema_spec.luau` from the repo root.
local Schema = require("../src/core/settings-schema")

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

local NAN = 0 / 0

local function entry(kind, default, extra)
	local out = { id = "X", type = kind, default = default, label = "X label", desc = "What X does." }
	for key, value in extra or {} do
		out[key] = value
	end
	return out
end

local OPTIONS = {
	{ key = "sukuna", label = "Sukuna", was = { "Sukuna (old)" } },
	{ key = "mahoraga", label = "Mahoraga" },
	{ key = "jogo", label = "Jogo" },
}
local distance = entry("number", 5, { min = 3, max = 14, step = 0.5 })
local choice = entry("choice", "jogo", { options = OPTIONS })
local set = entry("set", { "jogo" }, { options = OPTIONS })
local order = entry("order", { "sukuna", "mahoraga", "jogo" }, { options = OPTIONS })

local function check(e, raw, expected, bad)
	local value, problem = Schema.validate(e, raw)
	eq(value, expected, tostring(raw))
	eq(problem ~= nil, bad == true, "problem for " .. tostring(raw))
end

test("toggle", function()
	local e = entry("toggle", false)
	check(e, true, true)
	check(e, "true", false, true)
	check(e, 1, false, true)
	check(e, nil, false, true)
end)

test("number clamps, snaps, and refuses NaN and other types", function()
	check(distance, 7.5, 7.5)
	check(distance, 7.6, 7.5, true)
	check(distance, 99, 14, true)
	check(distance, -99, 3, true)
	check(distance, math.huge, 14, true)
	check(distance, -math.huge, 3, true)
	check(distance, NAN, 5, true)
	check(distance, "7", 5, true)
	check(distance, {}, 5, true)
	check(entry("number", 0, { min = 0, max = 1, step = 0.1 }), 0.3, 0.3)
end)

test("choice keeps keys only", function()
	check(choice, "sukuna", "sukuna")
	check(choice, "Sukuna", "jogo", true)
	check(choice, 1, "jogo", true)
end)

test("set accepts lists and maps, drops strangers, stores a stable list", function()
	local value, problem = Schema.validate(set, { "jogo", "sukuna" })
	eq(problem, nil)
	eq(value.jogo and value.sukuna, true)
	eq(table.concat(Schema.toStored(set, value), ","), "sukuna,jogo")
	value, problem = Schema.validate(set, { mahoraga = true, jogo = false, gone = true })
	eq(table.concat(Schema.toStored(set, value), ","), "mahoraga")
	assert(problem)
	eq(next((Schema.validate(set, {}))), nil, "an empty set is a choice, not an error")
	eq(Schema.validate(set, "jogo").jogo, true)
	eq(pcall(function()
		value.jogo = true
	end), false, "values are read only")
end)

test("order drops strangers and repeats and appends what is missing", function()
	local value, problem = Schema.validate(order, { "jogo", "gone", "jogo" })
	eq(table.concat(value, ","), "jogo,sukuna,mahoraga")
	assert(problem)
	value, problem = Schema.validate(order, { "jogo" })
	eq(#value, 3)
	eq(problem, nil)
	eq(table.concat((Schema.validate(order, 5)), ","), "sukuna,mahoraga,jogo")
end)

test("key", function()
	local e = entry("key", "RightShift")
	check(e, "F", "F")
	check(e, Schema.NO_KEY, "None")
	check(e, "", "RightShift", true)
	check(e, "Right Shift", "RightShift", true)
	check(e, 5, "RightShift", true)
end)

test("equals compares sets and orders by content", function()
	eq(Schema.equals(set, { jogo = true }, { jogo = true }), true)
	eq(Schema.equals(set, { jogo = true }, {}), false)
	eq(Schema.equals(order, { "jogo", "sukuna" }, { "sukuna", "jogo" }), false)
	eq(Schema.equals(distance, 5, 5), true)
end)

test("a broken schema is refused", function()
	local function toggle(id, extra)
		local e = entry("toggle", false, extra)
		e.id = id
		return e
	end
	local bad = {
		{ entry("toggle", nil) },
		{ entry("slider", 1) },
		{ entry("toggle", false, { id = "" }) },
		{ entry("toggle", false, { label = "" }) },
		{ entry("toggle", false, { desc = "" }) },
		{ entry("number", 5) },
		{ entry("number", 5, { min = 0, max = 10, step = 3 }) },
		{ entry("number", 50, { min = 0, max = 10, step = 1 }) },
		{ entry("number", 5, { min = 0, max = 10, step = 0 }) },
		{ entry("choice", "gone", { options = OPTIONS }) },
		{ entry("choice", "a", { options = {} }) },
		{ entry("choice", "a", { options = { { key = "a", label = "A" }, { key = "a", label = "B" } } }) },
		{ entry("choice", "a", { options = { { key = "a", label = "" } } }) },
		{ entry("set", nil, { options = OPTIONS }) },
		{ entry("set", { "gone" }, { options = OPTIONS }) },
		{ entry("key", "") },
		{ toggle("A"), toggle("A") },
		{ toggle("A", { needs = { "B" } }) },
		{ toggle("A", { needs = { "B" } }), toggle("B", { needs = { "A" } }) },
		{ toggle("A", { needs = { "X" } }), distance },
		{ toggle("A", { conflicts = { { id = "B", winner = "A", text = "x" } } }) },
		{ toggle("A", { conflicts = { { id = "B", winner = "C", text = "x" } } }), toggle("B") },
		{ toggle("A", { conflicts = { { id = "B", winner = "A", text = "" } } }), toggle("B") },
	}
	for index, entries in bad do
		eq(pcall(Schema.new, entries), false, "schema " .. index)
	end
	assert(Schema.new({ distance }))
end)

local function rows()
	local schema = Schema.new({
		{ id = "Farm", type = "toggle", default = false, label = "Boss farm", desc = "d" },
		{ id = "Skills", type = "toggle", default = false, label = "Use skills", desc = "d", needs = { "Farm" }, hook = "skills" },
		{ id = "Slot", type = "number", default = 1, min = 1, max = 4, step = 1, label = "Slot", desc = "d", needs = { "Skills" } },
		{ id = "Fly", type = "toggle", default = false, label = "Fly", desc = "d" },
		{
			id = "Travel",
			type = "toggle",
			default = false,
			label = "Travel",
			desc = "d",
			needs = { "Farm" },
			conflicts = { { id = "Fly", winner = "Travel", text = "Travelling. Fly waits" } },
		},
	})
	local values = { Farm = true, Skills = true, Slot = 1, Fly = true, Travel = false }
	return values, function(id, missing)
		return Schema.status(schema, id, function(key)
			return values[key]
		end, missing)
	end
end

test("an unmet need disables the row and names the deepest one", function()
	local values, status = rows()
	eq(status("Slot").effective, true)
	values.Skills = false
	eq(status("Slot").enabled, false)
	eq(status("Slot").text, 'Turn on "Use skills" first')
	values.Farm = false
	eq(status("Slot").text, 'Turn on "Boss farm" first')
	eq(status("Farm").enabled, true)
	eq(status("Farm").effective, false)
end)

test("a missing hook disables the row and those that need it", function()
	local _, status = rows()
	local missing = { skills = "Not available: the game's skill module changed" }
	eq(status("Skills", missing).text, missing.skills)
	eq(status("Slot", missing).text, missing.skills)
	eq(status("Farm", missing).effective, true)
end)

test("the loser of a conflict stays usable but not effective", function()
	local values, status = rows()
	eq(status("Fly").effective, true)
	values.Travel = true
	eq(status("Fly").enabled, true)
	eq(status("Fly").effective, false)
	eq(status("Fly").text, "Travelling. Fly waits")
	eq(status("Travel").effective, true)
	values.Farm = false
	eq(status("Fly").effective, true, "a rival that cannot run does not win")
end)

test("migration 0 to 1 turns labels into keys and leaves the rest alone", function()
	local function rename(e, id)
		local out = table.clone(e)
		out.id = id
		return out
	end
	local schema = Schema.new({ rename(choice, "Boss"), rename(set, "Bosses"), rename(distance, "FarmDistance") })
	local old = { Boss = "Sukuna (old)", Bosses = { "Jogo", "mahoraga", "Gone" }, FarmDistance = 7, Stranger = "Jogo" }
	local new = Schema.migrateLabels(schema)(old)
	eq(new.Boss, "sukuna")
	eq(table.concat(new.Bosses, ","), "jogo,mahoraga,Gone")
	eq(new.FarmDistance, 7)
	eq(new.Stranger, "Jogo")
	eq(old.Boss, "Sukuna (old)", "the input is not changed")
end)

print(string.format("settings-schema_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("settings-schema_spec failed", 0)
end
