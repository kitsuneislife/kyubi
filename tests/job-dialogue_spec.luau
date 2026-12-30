-- Run with `luau tests/job-dialogue_spec.luau` from the repo root.
local Dialogue = require("../src/games/calamity/decide/job-dialogue")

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

local function choices(...)
	local list = {}
	for _, id in { ... } do
		table.insert(list, { Id = id, Word = id })
	end
	return list
end

local function run(ids, book, limit)
	local talk = Dialogue.begin("gym", "q1")
	local given = {}
	for _ = 1, limit or 20 do
		local choice = Dialogue.pick(talk, choices(table.unpack(ids)), book or {})
		if not choice then
			break
		end
		Dialogue.given(talk, choice)
		table.insert(given, choice.Id)
	end
	return table.concat(given, " "), talk
end

test("questions, then the accusation, then the one without proof, and never leave", function()
	eq((run({ "leave", "noproof", "accuse", "alibi", "back", "no" })), "alibi accuse noproof")
end)

test("no proof is read from the word too", function()
	local talk = Dialogue.begin("gym", "q1")
	local list = { { Id = "x", Word = "Accuse (no proof)" }, { Id = "accuse", Word = "Accuse" } }
	eq(Dialogue.pick(talk, list, {}).Id, "accuse")
end)

test("only leave left closes the talk", function()
	eq((run({ "leave" })), "")
	eq((run({})), "")
end)

test("more may repeat, and stops at the limit", function()
	local given, talk = run({ "more", "leave" }, nil, 50)
	eq(talk.count, 12)
	eq(#string.split(given, " "), 12)
end)

test("a choice that led on is first next time; one that lost the job is last", function()
	local book = {}
	local _, talk = run({ "alibi", "clue" }, book, 1)
	eq(talk.last, "alibi")
	Dialogue.learn(book, talk, "bad")
	eq((run({ "alibi", "clue", "accuse" }, book)), "clue accuse alibi")
	local other = Dialogue.begin("gym", "q1")
	Dialogue.given(other, { Id = "accuse" })
	Dialogue.learn(book, other, "good")
	eq((run({ "alibi", "clue", "accuse" }, book)), "accuse clue alibi")
end)

test("a result is learned once, and only for its job and question", function()
	local book = {}
	local talk = Dialogue.begin("gym", "q1")
	Dialogue.learn(book, talk, "good")
	eq(next(book), nil)
	Dialogue.given(talk, { Id = "a" })
	Dialogue.learn(book, talk, "good")
	Dialogue.learn(book, talk, "bad")
	eq(book["gym|q1"].a, "good")
	eq(Dialogue.pick(Dialogue.begin("gym", "q2"), choices("z", "a"), book).Id, "z")
end)

print(string.format("job-dialogue_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("job-dialogue_spec failed", 0)
end
