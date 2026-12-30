-- boss_names spec: run with `luau tests/boss_names_spec.luau` from the repo root.
local BossNames = require("../src/games/calamity/farm/boss-names")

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
local function eq(got, want)
	if got ~= want then
		error(string.format("expected %s, got %s", tostring(want), tostring(got)), 2)
	end
end

-- Made-up journal: the real names are not known offline
local JOURNAL = {
	{ Name = "Naoya", Key = "naoya" },
	{ Name = "Maki Zen'in", Key = "maki" },
	{ Name = "Mei Mei", Key = "meimei" },
	{ Name = "Red Oni", Key = "red_oni" },
	{ Name = "Red Fox", Key = "red_fox" },
}

test("name and key both find the boss, whatever the case or punctuation", function()
	eq(BossNames.isSelected(JOURNAL, { ["Mei Mei"] = true }, "MeiMei"), true)
	eq(BossNames.isSelected(JOURNAL, { ["Maki Zenin"] = true }, "maki"), true)
	eq(BossNames.isSelected(JOURNAL, { ["Maki Zenin"] = false }, "maki"), false)
end)

test("another surname still means the same boss, and only that one", function()
	eq(BossNames.isSelected(JOURNAL, { ["Naoya Zenin"] = true }, "naoya"), true)
	eq(BossNames.isSelected(JOURNAL, { ["Naoya Zenin"] = true }, "maki"), false)
end)

test("shared letters or a shared first word choose nothing", function()
	eq(BossNames.isSelected(JOURNAL, { ["Mei Mei"] = true }, "Mei"), false)
	eq(BossNames.isSelected(JOURNAL, { ["Red Oni"] = true }, "red_fox"), false)
	eq(BossNames.isSelected(JOURNAL, { ["Red Titan"] = true }, "red_fox"), false)
	eq(BossNames.isSelected(JOURNAL, { ["Naoya"] = true }, ""), false)
end)

test("without the journal the listed labels still work", function()
	eq(BossNames.isSelected({}, { ["Naoya Zenin"] = true }, "Naoya"), true)
	eq(BossNames.isSelected({}, { ["Naoya Zenin"] = true }, "Zenin"), false)
	eq(table.concat(BossNames.labels({}, { "Choso", "Jogo" }), ","), "Choso,Jogo")
end)

test("the list to choose from is the journal's", function()
	eq(BossNames.labels(JOURNAL, { "Choso" })[1], "Naoya")
	eq(#BossNames.labels(JOURNAL, { "Choso" }), 5)
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("boss names spec failed")
end
