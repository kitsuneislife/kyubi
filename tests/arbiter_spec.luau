-- Run with `luau tests/arbiter_spec.luau` from the repo root.
local Arbiter = require("../src/core/arbiter")
local Ladder = require("../src/core/ladder")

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
	local world = { now = 100, open = true, reason = nil, errors = {}, told = {} }
	world.arb = Arbiter.new({
		clock = function()
			return world.now
		end,
		gate = function()
			return world.open, world.reason
		end,
		onError = function(owner, err)
			table.insert(world.errors, owner .. ": " .. tostring(err))
		end,
		onEvent = function(owner, kind, a, b)
			table.insert(world.told, table.concat({ owner, kind, tostring(a), tostring(b) }, " | "))
			if world.failing then
				error("no log")
			end
		end,
	})
	return world, world.arb
end

local function claim(owner, rung, need, extra)
	local out = { owner = owner, rung = rung, need = need, reason = owner .. " works", ttl = 10 }
	for key, value in extra or {} do
		out[key] = value
	end
	return out
end

test("every rung pair: higher takes at once, same or lower waits", function()
	for _, first in Ladder.RUNGS do
		for _, second in Ladder.RUNGS do
			if first.id ~= Ladder.GATE and second.id ~= Ladder.GATE then
				local _, arb = setup()
				local pair = first.name .. " then " .. second.name
				local lost
				local a = arb:claim(claim("A", first.id, { "move" }, {
					onLost = function(info)
						lost = info
					end,
				}))
				assert(a, pair)
				local b, holder = arb:claim(claim("B", second.id, { "move" }))
				if second.id < first.id then
					assert(b and lost, pair)
					eq(lost.cause, "preempted", pair)
					eq(lost.kept, false, pair)
					eq(lost.winner.reason, "B works", pair)
					eq(arb:holderOf("move").owner, "B", pair)
					eq(arb:isValid(a), false, pair)
				else
					eq(b, nil, pair)
					eq(lost, nil, pair)
					eq(holder.owner, "A", pair)
					eq(holder.resource, "move", pair)
					eq(arb:isValid(a), true, pair)
				end
			end
		end
	end
end)

test("rung 0: a closed gate refuses every rung and drops every lease in the same call", function()
	for _, rung in Ladder.RUNGS do
		if rung.id ~= Ladder.GATE then
			local world, arb = setup()
			local lost
			assert(arb:claim(claim("A", rung.id, { "move" }, {
				onLost = function(info)
					lost = info
				end,
			})))
			world.open, world.reason = false, "you are dead"
			arb:step()
			eq(lost.cause, "gate", rung.name)
			eq(lost.winner.reason, "you are dead", rung.name)
			local lease, holder = arb:claim(claim("A", rung.id, { "move" }))
			eq(lease, nil, rung.name)
			eq(holder.rung, Ladder.GATE, rung.name)
			eq(arb:status().text, "Paused: you are dead", rung.name)
		end
	end
end)

test("a gate without a reason still shows one", function()
	local world, arb = setup()
	world.open = false
	assert(#arb:status().text > #"Paused: ")
	local open, reason = arb:gate()
	eq(open, false)
	assert(reason ~= "")
end)

test("a lease expires exactly at its ttl and tells the owner once", function()
	local world, arb = setup()
	local calls = {}
	local lease = arb:claim(claim("Farm", Ladder.ACTIVITY, { "move" }, {
		ttl = 0.25,
		onLost = function(info)
			table.insert(calls, info)
		end,
	}))
	world.now += 0.125
	eq(arb:isValid(lease, "move"), true)
	world.now += 0.125
	eq(arb:isValid(lease, "move"), false)
	eq(arb:holderOf("move"), nil)
	arb:step()
	eq(#calls, 1)
	eq(calls[1].cause, "expired")
	eq(calls[1].winner, nil)
end)

test("the default ttl is a quarter second and renewing keeps the same lease", function()
	local world, arb = setup()
	local request = claim("Farm", Ladder.ACTIVITY, { "move" })
	request.ttl = nil
	local first = arb:claim(request)
	for _ = 1, 10 do
		world.now += 0.2
		eq(arb:claim(request), first)
	end
	world.now += 0.25
	eq(arb:isValid(first), false)
	local second = arb:claim(request)
	assert(second and second ~= first, "a stale thread must not see its old lease revive")
	eq(arb:isValid(first), false)
end)

test("need is atomic: one blocked resource grants nothing and evicts nobody", function()
	local _, arb = setup()
	assert(arb:claim(claim("Defense", Ladder.DEFENSE, { "block" })))
	local lost = 0
	assert(arb:claim(claim("Idle", Ladder.IDLE, { "move" }, {
		onLost = function()
			lost += 1
		end,
	})))
	local lease, holder = arb:claim(claim("Farm", Ladder.ACTIVITY, { "move", "block" }))
	eq(lease, nil)
	eq(holder.owner, "Defense")
	eq(holder.resource, "block")
	eq(arb:holderOf("move").owner, "Idle")
	eq(lost, 0)
end)

test("a refused renewal leaves the old lease alone", function()
	local _, arb = setup()
	arb:claim(claim("Defense", Ladder.DEFENSE, { "block" }))
	local lease = arb:claim(claim("Farm", Ladder.ACTIVITY, { "move" }))
	eq(arb:claim(claim("Farm", Ladder.ACTIVITY, { "move", "block" })), nil)
	eq(arb:isValid(lease, "move"), true)
end)

test("losing one needed resource frees all the others", function()
	local _, arb = setup()
	local info
	arb:claim(claim("Farm", Ladder.ACTIVITY, { "move", "interact" }, {
		want = { "camera" },
		onLost = function(lost)
			info = lost
		end,
	}))
	arb:claim(claim("Fly", Ladder.MANUAL, { "move" }))
	eq(#info.resources, 3)
	eq(arb:holderOf("interact"), nil)
	eq(arb:holderOf("camera"), nil)
end)

test("want is a bonus: parry takes the swing, the farm keeps moving and gets it back", function()
	local _, arb = setup()
	local info
	local farm = claim("Farm", Ladder.ACTIVITY, { "move" }, {
		want = { "attack", "face" },
		onLost = function(lost)
			info = lost
		end,
	})
	local lease = arb:claim(farm)
	arb:claim(claim("Parry", Ladder.DEFENSE, { "face", "block" }, { want = { "attack" } }))
	eq(info.kept, true)
	eq(table.concat(info.resources, ","), "face,attack")
	eq(arb:isValid(lease, "move"), true)
	eq(arb:isValid(lease, "attack"), false)
	eq(arb:claim(farm), lease)
	eq(arb:holderOf("attack").owner, "Parry")
	arb:release("Parry")
	arb:claim(farm)
	eq(arb:holderOf("attack").owner, "Farm")
	eq(arb:holderOf("face").owner, "Farm")
end)

test("want never takes from the same rung", function()
	local _, arb = setup()
	arb:claim(claim("A", Ladder.ERRAND, { "camera" }))
	assert(arb:claim(claim("B", Ladder.ERRAND, { "move" }, { want = { "camera" } })))
	eq(arb:holderOf("camera").owner, "A")
end)

test("renewing with fewer resources frees the rest", function()
	local _, arb = setup()
	arb:claim(claim("Farm", Ladder.ACTIVITY, { "move", "interact" }))
	arb:claim(claim("Farm", Ladder.ACTIVITY, { "move" }))
	eq(arb:holderOf("interact"), nil)
	eq(arb:holderOf("move").owner, "Farm")
end)

test("release is silent, complete and idempotent", function()
	local _, arb = setup()
	local lost = 0
	arb:claim(claim("Farm", Ladder.ACTIVITY, { "move", "face" }, {
		onLost = function()
			lost += 1
		end,
	}))
	arb:release("Farm")
	arb:release("Farm")
	arb:release("nobody")
	eq(lost, 0)
	eq(arb:holderOf("move"), nil)
	eq(arb:status().text, "Off")
end)

test("an activity resumes one second after the winner is gone", function()
	local world, arb = setup()
	local farm = claim("Farm", Ladder.ACTIVITY, { "move" })
	arb:claim(farm)
	arb:claim(claim("Fly", Ladder.MANUAL, { "move" }))
	world.now += 5
	local _, holder = arb:claim(farm)
	eq(holder.owner, "Fly")
	arb:release("Fly")
	_, holder = arb:claim(farm)
	eq(holder.reason, "Fly works")
	world.now += 0.875
	eq(arb:claim(farm), nil)
	world.now += 0.125
	assert(arb:claim(farm))
end)

test("the resume delay counts from the last winner, from expiry, and from the gate", function()
	local world, arb = setup()
	local farm = claim("Farm", Ladder.ACTIVITY, { "move" })
	arb:claim(farm)
	arb:claim(claim("Fly", Ladder.MANUAL, { "move" }))
	arb:release("Fly")
	arb:claim(claim("Retreat", Ladder.RETREAT, { "move" }, { ttl = 3 }))
	eq(arb:claim(farm), nil)
	world.now += 3.5
	eq(arb:claim(farm), nil, "half a second after Retreat expired")
	world.now += 0.5
	assert(arb:claim(farm))
	world.open = false
	arb:step()
	world.now += 5
	world.open = true
	eq(arb:claim(farm), nil)
	world.now += 1
	assert(arb:claim(farm))
end)

test("only rung 8 waits to resume", function()
	local _, arb = setup()
	arb:claim(claim("Raid", Ladder.COMMITMENT, { "move" }))
	arb:claim(claim("Fly", Ladder.MANUAL, { "move" }))
	arb:release("Fly")
	assert(arb:claim(claim("Raid", Ladder.COMMITMENT, { "move" })))
end)

test("a flickering winner changes the owner less than once per second", function()
	local world, arb = setup()
	local farm = claim("Farm", Ladder.ACTIVITY, { "move" }, { ttl = 0.25 })
	local previous, changes = nil, 0
	for frame = 1, 600 do -- ten seconds at 60 fps, the winner flips every 6 frames
		world.now += 1 / 60
		if math.floor(frame / 6) % 2 == 1 then
			arb:claim(claim("Retreat", Ladder.RETREAT, { "move" }, { ttl = 0.05 }))
		end
		arb:claim(farm)
		local holder = arb:holderOf("move")
		if holder and holder.owner ~= previous then
			previous = holder.owner
			changes += 1
		end
	end
	eq(changes, 2, "owner changes")
end)

test("onLost that fails or yields is reported and does not stop the others", function()
	local world, arb = setup()
	local told = false
	arb:claim(claim("A", Ladder.ACTIVITY, { "move" }, {
		onLost = function()
			error("boom")
		end,
	}))
	arb:claim(claim("B", Ladder.ACTIVITY, { "face" }, {
		onLost = function()
			coroutine.yield()
		end,
	}))
	arb:claim(claim("C", Ladder.ACTIVITY, { "skill" }, {
		onLost = function()
			told = true
		end,
	}))
	assert(arb:claim(claim("Fly", Ladder.MANUAL, { "move", "face", "skill" })))
	eq(told, true)
	eq(#world.errors, 2)
	assert(string.find(world.errors[1], "boom", 1, true))
	assert(string.find(world.errors[2], "yielded", 1, true))
end)

test("onLost may call the arbiter", function()
	local _, arb = setup()
	arb:claim(claim("Farm", Ladder.ACTIVITY, { "move" }, {
		onLost = function()
			arb:release("Farm")
			arb:claim(claim("Farm loot", Ladder.ERRAND, { "interact" }))
		end,
	}))
	arb:claim(claim("Fly", Ladder.MANUAL, { "move" }))
	eq(arb:holderOf("move").owner, "Fly")
	eq(arb:holderOf("interact").owner, "Farm loot")
end)

test("every rung yields a sentence, with who waits", function()
	for _, rung in Ladder.RUNGS do
		if rung.id ~= Ladder.GATE then
			local world, arb = setup()
			arb:claim(claim("Owner", rung.id, { "move" }))
			arb:claim(claim("Late", Ladder.IDLE, { "move" }, { ttl = 0.25 }))
			local status = arb:status()
			eq(status.text, "Owner works", rung.name)
			eq(status.rung, rung.id, rung.name)
			eq(status.waiting[1].owner, "Late", rung.name)
			eq(status.waiting[1].blockedBy, "Owner works", rung.name)
			world.now += 0.25
			eq(#arb:status().waiting, 0, rung.name)
		end
	end
end)

test("the status shows the highest rung, then who is paused, then the fallback", function()
	local _, arb = setup()
	local farm = claim("Farm", Ladder.ACTIVITY, { "move" })
	arb:claim(farm)
	arb:claim(claim("Parry", Ladder.DEFENSE, { "face" }))
	eq(arb:status().owner, "Parry")
	arb:release("Parry")
	arb:claim(claim("Fly", Ladder.MANUAL, { "move" }))
	arb:release("Fly")
	arb:claim(farm)
	eq(arb:status().text, "Paused: Fly works")
	arb:release("Farm")
	eq(arb:status("Bosses on cooldown").text, "Bosses on cooldown")
	eq(arb:status("").text, "Off")
end)

test("bad claims are programmer errors", function()
	local _, arb = setup()
	local bad = {
		claim("", Ladder.IDLE, { "move" }),
		claim("A", Ladder.IDLE, { "move" }, { reason = "" }),
		claim("A", Ladder.GATE, { "move" }),
		claim("A", 10, { "move" }),
		claim("A", Ladder.IDLE, {}),
		claim("A", Ladder.IDLE, { "legs" }),
		claim("A", Ladder.IDLE, { "move" }, { want = { "legs" } }),
		claim("A", Ladder.IDLE, { "move" }, { ttl = 0 }),
		claim("A", Ladder.IDLE, { "move" }, { ttl = 0 / 0 }),
	}
	for index, request in bad do
		eq(pcall(arb.claim, arb, request), false, "claim " .. index)
	end
	eq(pcall(arb.holderOf, arb, "legs"), false)
end)

local function every(world, frames, fn)
	for _ = 1, frames do
		world.now += 1 / 64
		fn()
	end
end

test("a pause ends with the resources it was about, not with the winner's lease", function()
	local world, arb = setup()
	local farm = claim("Farm", Ladder.ACTIVITY, { "move" }, { want = { "face" }, ttl = 0.25 })
	arb:claim(farm)
	arb:claim(claim("Defense", Ladder.DEFENSE, { "move", "block" }))
	local waited = 0
	every(world, 64 * 3, function()
		arb:claim(claim("Defense", Ladder.DEFENSE, { "face", "block" }))
		if not arb:claim(farm) then
			waited += 1
		end
	end)
	eq(waited, 64, "frames refused: one second after move was free")
	eq(arb:holderOf("face").owner, "Defense")
end)

test("a paused activity may do something its winner never took", function()
	local world, arb = setup()
	local farm = claim("Farm", Ladder.ACTIVITY, { "move" })
	arb:claim(farm)
	arb:claim(claim("Noclip", Ladder.MANUAL, { "move" }))
	assert(arb:claim(claim("Farm", Ladder.ACTIVITY, { "server" })))
	eq(arb:claim(farm), nil)
	arb:release("Noclip")
	arb:claim(claim("Farm", Ladder.ACTIVITY, { "server" }))
	eq(arb:claim(farm), nil, "the other work does not shorten the wait")
	world.now += 1
	assert(arb:claim(farm))
end)

test("the wait starts when a lost resource was let go, also when nobody asked meanwhile", function()
	local world, arb = setup()
	local farm = claim("Farm", Ladder.ACTIVITY, { "move" })
	arb:claim(farm)
	arb:claim(claim("Defense", Ladder.DEFENSE, { "move", "block" }))
	arb:claim(claim("Defense", Ladder.DEFENSE, { "block" }))
	world.now += 2
	assert(arb:claim(farm))
end)

test("a failing onError does not keep the others from hearing onLost", function()
	local arb = Arbiter.new({
		clock = function()
			return 100
		end,
		gate = function()
			return true
		end,
		onError = function()
			error("no log")
		end,
	})
	local told = false
	arb:claim(claim("A", Ladder.ACTIVITY, { "move" }, {
		onLost = function()
			error("boom")
		end,
	}))
	arb:claim(claim("B", Ladder.ACTIVITY, { "face" }, {
		onLost = function()
			told = true
		end,
	}))
	assert(arb:claim(claim("Fly", Ladder.MANUAL, { "move", "face" })))
	eq(told, true)
end)

test("a gate that fails counts as closed, is reported once, and recovers", function()
	local world = setup()
	local arb = Arbiter.new({
		clock = function()
			return world.now
		end,
		gate = function()
			if world.broken then
				error("no Humanoid")
			end
			return true
		end,
		onError = function(owner, err)
			table.insert(world.errors, owner .. ": " .. tostring(err))
		end,
	})
	assert(arb:claim(claim("Farm", Ladder.ACTIVITY, { "move" })))
	world.broken = true
	for _ = 1, 10 do
		arb:step()
		eq(arb:claim(claim("Farm", Ladder.ACTIVITY, { "move" })), nil)
	end
	eq(arb:status().text, "Paused: waiting for the game")
	eq(#world.errors, 1)
	assert(string.find(world.errors[1], "Gate: .*no Humanoid"), world.errors[1])
	world.broken = false
	arb:step()
	world.now += 1
	assert(arb:claim(claim("Farm", Ladder.ACTIVITY, { "move" })))
	world.broken = true
	arb:step()
	eq(#world.errors, 2, "a new failure is news again")
end)

test("a claim whose lease was taken while it told the losers is refused", function()
	local world = setup()
	local arb = world.arb
	assert(arb:claim(claim("Farm", Ladder.ACTIVITY, { "move" }, {
		onLost = function()
			arb:claim(claim("Retreat", Ladder.SURVIVAL, { "move" }, { reason = "Low HP" }))
		end,
	})))
	local lease, holder = arb:claim(claim("Fly", Ladder.MANUAL, { "move" }))
	eq(lease, nil)
	eq(holder.owner, "Retreat")
	eq(arb:holderOf("move").owner, "Retreat")
end)

test("each decision is told once, with its reason", function()
	local world, arb = setup()
	for _ = 1, 3 do
		arb:claim(claim("A", Ladder.ACTIVITY, { "move" }))
		arb:claim(claim("C", Ladder.ACTIVITY, { "move" }))
	end
	arb:claim(claim("B", Ladder.MANUAL, { "move" }))
	arb:release("B")
	arb:release("B")
	eq(
		table.concat(world.told, "\n"),
		table.concat({
			"A | take | A works | nil",
			"C | wait | A works | nil",
			"B | take | B works | nil",
			"A | lose | preempted | B works",
			"B | release | nil | nil",
		}, "\n")
	)
end)

test("a listener that fails changes no decision", function()
	local world, arb = setup()
	world.failing = true
	assert(arb:claim(claim("A", Ladder.ACTIVITY, { "move" })), "claim")
	arb:release("A")
	eq(arb:holderOf("move"), nil)
end)

print(string.format("arbiter_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("arbiter_spec failed", 0)
end
