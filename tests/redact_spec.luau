-- Run with `luau tests/redact_spec.luau` from the repo root.
local Redact = require("../src/core/redact")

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

local redact = Redact.new()
redact:learn({ name = "Kitsune_99", displayName = "Zoë B", userId = 123456 })
redact:learn({ name = "Kitsune", displayName = "Max", userId = 98765432101 })
redact:learn({ name = "a.b%d", displayName = "", userId = 7 })

local function cleans(name, from, to)
	test(name, function()
		eq(redact:clean(from), to)
	end)
end

cleans("a player's name", "target Kitsune_99, 12 studs", "target [player], 12 studs")
cleans("a display name with a space and an accent", "Zoë B: hello", "[player]: hello")
cleans("a name twice and in a possessive", "Kitsune hit Kitsune's friend", "[player] hit [player]'s friend")
cleans("a name inside a longer word stays", "Maximum MaxHealth xMax", "Maximum MaxHealth xMax")
cleans("a name right after part of a word", "xMax Max", "xMax [player]")
cleans("pattern characters in a name", "saw a.b%d there", "saw [player] there")
cleans("a known short user id", "KyubiResume-123456.json", "KyubiResume-[id].json")
cleans("a number that only contains a known id", "gold 1234567", "gold 1234567")
cleans("a tiny id does not hide every small number", "wave 7 of 7", "wave 7 of 7")
cleans("an unknown long number", "user 7654321098 left", "user [id] left")
cleans("an animation id stays", "rbxassetid://17654321098 played", "rbxassetid://17654321098 played")
cleans("a server id", "job 0f8fad5b-d9cb-469f-a165-70867728950e.", "job [id].")
cleans("a cookie takes the rest of the line", "x _|WARNING:-DO-NOT-SHARE abc", "x [secret]")
cleans("a long token", "key " .. ("aB3_"):rep(10) .. " end", "key [secret] end")
cleans("an address", "from 192.168.1.22 now", "from [ip] now")
cleans("a link loses its query", "GET https://x.example/a?token=1&b=2 failed", "GET https://x.example/a failed")
cleans("a path loses the account", "C:\\Users\\someone\\kyubi", "C:\\Users\\[user]\\kyubi")
cleans("ordinary lines are untouched", "Raid 2: wave 14, 85.5% health, 3 mobs", "Raid 2: wave 14, 85.5% health, 3 mobs")

print(string.format("redact_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("redact_spec failed", 0)
end
