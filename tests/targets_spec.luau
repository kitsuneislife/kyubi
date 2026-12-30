-- Run with `luau tests/targets_spec.luau` from the repo root.
local Targets = require("../src/games/calamity/decide/targets")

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

local ME, OTHER = 10, 20
local MODES = { false, true, "none" }
local function entity(attrs, extra)
	local tags = {}
	local made = {
		attr = function(name)
			return attrs[name]
		end,
		hasTag = function(name)
			return tags[name] == true
		end,
		isPlayer = false,
		userId = ME,
	}
	for key, value in extra or {} do
		if key == "tag" then
			tags[value] = true
		else
			made[key] = value
		end
	end
	return made
end
local function hostile(attrs, extra, mode)
	return (Targets.isHostile(entity(attrs, extra), mode or false))
end
local function owner(value)
	return Targets.resolveOwner(value, { [ME] = true, Me = true }, { [OTHER] = true, Someone = true }, function(id)
		return id == "npc-1"
	end)
end

test("a curse is hostile", function()
	eq(hostile({ Faction = "Curse", NoReward = true }), true)
end)

test("owners are resolved by id, by text and by name", function()
	eq(owner(nil), nil)
	eq(owner(ME), "mine")
	eq(owner("10"), "mine")
	eq(owner("Me"), "mine")
	eq(owner(OTHER), "player")
	eq(owner("20"), "player")
	eq(owner("Someone"), "player")
	eq(owner("npc-1"), "npc")
	eq(owner(999), "unknown")
	eq(owner("gone"), "unknown")
end)

test("players and players' summons are rejected in every mode, even as bosses", function()
	for _, mode in MODES do
		eq(hostile({ Boss = "x" }, { isPlayer = true }, mode), false, "player")
		for _, who in { "mine", "player", "unknown" } do
			eq(hostile({ Boss = "x" }, { owner = who }, mode), false, who)
		end
	end
	eq(hostile({}, { owner = "npc" }), true, "an enemy's summon")
end)

test("a raid enemy may carry an id nobody here has, but not a player's", function()
	eq(hostile({ RaidFoe = "run" }, { owner = "unknown" }), true)
	eq(hostile({ RaidFoe = "run" }, { owner = "player" }), false)
end)

test("friends, civilians and shops are rejected", function()
	for _, attrs in {
		{ Faction = "Ally" }, { Faction = "Civilian" }, { Civilian = true }, { Witness = true }, { Escort = true },
		{ EscortOf = 3 }, { Assessor = "x" }, { StoryPerson = "x" }, { Disguised = true }, { Died = true },
		{ SpawnProtected = true }, { StoryQuestFoe = OTHER },
	} do
		eq(hostile(attrs), false, (next(attrs)))
	end
	eq(hostile({}, { tag = "FoodShop_Keeper" }), false)
	eq(hostile({}, { friendly = true }), false)
	eq(hostile({ StoryQuestFoe = ME }), true)
end)

test("peaceful people until provoked", function()
	eq(hostile({ KaisenFolk = true }), false)
	eq(hostile({ KaisenFolk = true, KaisenAggro = 1 }), true)
	eq(hostile({ Faction = "Kaisen", KaisenAggro = 1, KaisenState = "escort" }), false)
	eq(hostile({ NoReward = true }), false)
	eq(hostile({ NoReward = true, RaidFoe = "x" }), true)
end)

test("the modes differ", function()
	eq(hostile({}, nil, true), false)
	eq(hostile({ BossId = "x" }, nil, true), true)
	eq(hostile({ ChallengeBoss = "x" }, nil, "none"), false)
	eq(hostile({ ChallengeBoss = "x" }, nil, false), true)
end)

test("score: bosses, attackers, downed and groups come first", function()
	eq(Targets.score({ id = 1, distance = 100 }), 100)
	eq(Targets.score({ id = 1, distance = 100, isBoss = true }), 65)
	eq(Targets.score({ id = 1, distance = 100, hurtUs = true }), 75)
	eq(Targets.score({ id = 1, distance = 100, downed = true }), 100)
	eq(Targets.score({ id = 1, distance = 10, downed = true }), 8)
	eq(Targets.score({ id = 1, distance = 100, near = 5 }), 100)
	eq(Targets.score({ id = 1, distance = 100, near = 5 }, true) < 73, true)
	eq(Targets.score({ id = 1, distance = 100, unreachable = true }), 140)
end)

test("the target is kept until another is 25% better", function()
	local function pick(there)
		return Targets.pick({ { id = "a", distance = 100 }, { id = "b", distance = there } }, { radius = 200, current = "a" }).id
	end
	eq(pick(80), "a")
	eq(pick(75), "b")
	local close = { { id = "a", distance = 40 }, { id = "b", distance = 2 } }
	eq(Targets.pick(close, { radius = 200, current = "a" }).id, "a", "a started fight is finished")
	eq(Targets.pick(close, { radius = 200 }).id, "b")
	eq(Targets.pick(close, { radius = 1 }), nil)
end)

test("self-defense finishes the enemy it started on", function()
	local foe = { { id = "a", distance = 10 } }
	eq((Targets.pick(foe, { radius = 85, current = "a", onlyHurtUs = true }) or {}).id, "a")
	eq(Targets.pick(foe, { radius = 85, current = "b", onlyHurtUs = true }), nil)
end)

test("self-defense ignores passers-by, also when alone with them", function()
	local options = { radius = 85, onlyHurtUs = true }
	eq(Targets.pick({ { id = "a", distance = 3 } }, options), nil)
	eq(Targets.pick({ { id = "a", distance = 3 }, { id = "b", distance = 30, hurtUs = true } }, options).id, "b")
end)

print(string.format("targets_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("targets_spec failed", 0)
end
