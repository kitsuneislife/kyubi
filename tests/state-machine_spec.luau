-- Run with `luau tests/state-machine_spec.luau` from the repo root.
local Arbiter = require("../src/core/arbiter")
local Ladder = require("../src/core/ladder")
local Machine = require("../src/core/state-machine")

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

-- A small boss farm: Travel -> Fight -> Done, with a snapshot the tests change.
local function setup(change)
	local world = { now = 100, open = true, log = {}, snap = { distance = 100, hp = 100 } }
	world.arb = Arbiter.new({
		clock = function()
			return world.now
		end,
		gate = function()
			return world.open, "you are dead"
		end,
	})
	local function note(text)
		return function(_, extra)
			table.insert(world.log, if type(extra) == "string" then text .. ":" .. extra else text)
		end
	end
	local def = {
		name = "Boss farm",
		rung = Ladder.ACTIVITY,
		initial = "Travel",
		setAside = "SetAside",
		states = {
			Travel = {
				text = "Going to the boss",
				why = "the road is long",
				timeout = 60,
				onTimeout = Machine.RETRY,
				need = { "move" },
				enter = note("enter Travel"),
				exit = note("exit Travel"),
			},
			Fight = {
				text = function(snapshot)
					return "Fighting, " .. snapshot.hp .. "% HP"
				end,
				timeout = 30,
				onTimeout = "Travel",
				need = { "move" },
				want = { "attack" },
				enter = note("enter Fight"),
				exit = note("exit Fight"),
			},
			Done = { terminal = "done", text = "Boss beaten" },
			SetAside = { terminal = "setAside", text = "Set aside" },
		},
		next = function(state, snapshot)
			if snapshot.broken then
				return Machine.RETRY, "the boss vanished"
			elseif state == "Travel" and snapshot.distance < 10 then
				return "Fight", "arrived"
			elseif state == "Fight" and snapshot.hp <= 0 then
				return "Done", "boss dead"
			end
			return nil
		end,
		onLost = function(_, lost)
			table.insert(world.log, "lost " .. (if lost.kept then "some" else "all"))
		end,
	}
	if change then
		change(def, world)
	end
	world.def = def
	world.machine = Machine.new(def, world.arb, world)
	-- Steps in frames of 0.125 s, which add up exactly.
	function world.run(seconds)
		local status = world.machine:status()
		for _ = 1, seconds / 0.125 do
			world.now += 0.125
			status = world.machine:step(world.snap, 0.125)
		end
		return status
	end
	return world, world.machine
end

local function count(list, text)
	local n = 0
	for _, value in list do
		if value == text then
			n += 1
		end
	end
	return n
end

test("runs from start to done and releases everything", function()
	local world, machine = setup()
	eq(machine:step(world.snap, 0.1).text, "Off")
	machine:start()
	eq(world.run(0.125).text, "Going to the boss")
	eq(world.arb:holderOf("move").owner, "Boss farm")
	world.snap.distance = 5
	world.run(0.25)
	eq(world.arb:holderOf("attack").owner, "Boss farm")
	world.snap.hp = 0
	local status = world.run(0.125)
	eq(status.phase, "done")
	eq(status.text, "Boss beaten")
	eq(world.arb:holderOf("move"), nil)
	eq(table.concat(world.log, ", "), "enter Travel, exit Travel:arrived, enter Fight, exit Fight:boss dead")
end)

test("a definition without timeout, destination or text is refused", function()
	local breaks = {
		function(def) def.states.Travel.timeout = nil end,
		function(def) def.states.Travel.timeout = math.huge end,
		function(def) def.states.Travel.onTimeout = nil end,
		function(def) def.states.Travel.onTimeout = "Nowhere" end,
		function(def) def.states.Travel.text = "" end,
		function(def) def.initial = "Nowhere" end,
		function(def) def.initial = "Done" end,
		function(def) def.setAside = "Done" end,
		function(def) def.states.Retry = def.states.Travel end,
	}
	for index, change in breaks do
		eq(pcall(setup, change), false, "break " .. index)
	end
end)

test("every state's timeout goes to its named destination", function()
	local world, machine = setup()
	machine:start()
	world.snap.distance = 5
	world.run(0.25) -- Travel, then Fight entered
	world.snap.distance = 100
	eq(world.run(29.875).state, "Fight")
	eq(world.run(0.125).state, "Travel")
	eq(count(world.log, "exit Fight:it took too long"), 1)
	eq(world.run(0.125 + 59.875).phase, "running")
	eq(world.run(0.125).phase, "retrying")
end)

test("three retries after 2, 5 and 15 s, then set aside for 120 s", function()
	local world, machine = setup()
	world.snap.broken = true
	machine:start()
	for _, wait in { 2, 5, 15 } do
		local status = world.run(0.125)
		eq(status.phase, "retrying")
		eq(status.secondsLeft, wait)
		eq(status.why, "the boss vanished")
		eq(world.arb:holderOf("move"), nil)
		eq(world.run(wait - 0.125).phase, "retrying")
	end
	local status = world.run(0.125)
	eq(status.phase, "setAside")
	eq(status.secondsLeft, 120)
	eq(status.text, "Set aside: the boss vanished")
	eq(count(world.log, "enter Travel"), 4)
	eq(count(world.log, "exit Travel:the boss vanished"), 4)
	eq(world.run(5).phase, "setAside")
	machine:start()
	eq(world.run(0.125).secondsLeft, 2, "a new start forgets old failures")
end)

test("a known game cooldown replaces the retries", function()
	local world, machine = setup(function(def)
		def.cooldown = function()
			return 300
		end
	end)
	world.snap.broken = true
	machine:start()
	local status = world.run(0.125)
	eq(status.phase, "setAside")
	eq(status.secondsLeft, 300)
end)

test("a checkpoint forgets earlier failures", function()
	local world, machine = setup(function(def)
		def.states.Fight.checkpoint = true
	end)
	world.snap.broken = true
	machine:start()
	eq(world.run(0.125).secondsLeft, 2)
	world.snap.broken, world.snap.distance = false, 5
	eq(world.run(2.25).state, "Fight")
	world.snap.broken = true
	eq(world.run(0.125).secondsLeft, 2)
end)

test("paused time does not count and nothing runs", function()
	local steps = 0
	local world, machine = setup(function(def)
		def.states.Travel.step = function()
			steps += 1
		end
	end)
	machine:start()
	world.run(30.125)
	local before = steps
	for _ = 1, 100 do
		world.arb:claim({ owner = "Fly", rung = Ladder.MANUAL, need = { "move" }, reason = "you are flying" })
		eq(world.run(0.125).text, "Paused: you are flying")
		eq(world.arb:status().waiting[1].owner, "Boss farm")
	end
	eq(steps, before)
	eq(count(world.log, "lost all"), 1)
	eq(count(world.log, "enter Travel"), 1)
	world.arb:release("Fly")
	eq(world.run(0.875).phase, "paused")
	eq(world.run(29.875).phase, "running")
	eq(world.run(0.5).phase, "retrying")
	eq(count(world.log, "enter Travel"), 1, "resuming the same state does not enter it twice")
end)

test("after a pause it asks the game where it stands", function()
	local world, machine = setup(function(def)
		def.derive = function(_, snapshot)
			return if snapshot.hp <= 0 then "Done" elseif snapshot.distance < 10 then "Fight" else "Travel"
		end
	end)
	machine:start()
	world.run(1)
	world.open = false
	eq(world.run(0.125).text, "Paused: you are dead")
	world.open, world.snap.distance = true, 5
	eq(world.run(1.5).state, "Fight")
	world.open = false
	world.run(0.125)
	world.open, world.snap.hp = true, 0
	eq(world.run(1.5).phase, "done")
	eq(world.arb:holderOf("move"), nil)
end)

test("losing only a wanted resource does not pause", function()
	local world, machine = setup()
	world.snap.distance = 5
	machine:start()
	world.run(0.25)
	world.arb:claim({ owner = "Parry", rung = Ladder.DEFENSE, need = { "attack" }, reason = "Defending" })
	eq(world.run(0.125).phase, "running")
	eq(count(world.log, "lost some"), 1)
end)

test("a state that holds nothing still stops at the gate", function()
	local world, machine = setup(function(def)
		def.states.Travel.need = nil
	end)
	machine:start()
	eq(world.run(0.125).phase, "running")
	world.open = false
	eq(world.run(0.125).phase, "paused")
end)

test("stuck: re-path at 5.5 s, change approach at 10.5 s, then fail", function()
	local levels = {}
	local world, machine = setup(function(def)
		def.states.Travel.progress = function(snapshot)
			return snapshot.distance
		end
		def.states.Travel.onStall = function(_, _, level)
			table.insert(levels, level)
		end
	end)
	machine:start()
	world.run(0.125)
	world.run(5.375)
	eq(#levels, 0)
	world.run(0.125)
	eq(#levels, 1)
	world.snap.distance = 99.5
	world.run(5)
	eq(table.concat(levels, ","), "1,2", "half a stud is not progress")
	world.snap.distance = 90
	eq(world.run(15).phase, "running")
	eq(world.run(1).phase, "retrying")
	eq(machine:status().why, "no progress")
end)

test("stop exits once, releases, and is idempotent", function()
	local world, machine = setup()
	machine:start()
	machine:start()
	world.run(0.25)
	machine:stop()
	machine:stop()
	eq(count(world.log, "exit Travel:turned off"), 1)
	eq(world.arb:holderOf("move"), nil)
	eq(machine:status().text, "Off")
	eq(world.run(1).phase, "off")
end)

test("stop releases even when exit throws", function()
	local world, machine = setup(function(def)
		def.states.Travel.exit = function()
			error("boom")
		end
	end)
	machine:start()
	world.run(0.25)
	eq(pcall(machine.stop, machine), false)
	eq(world.arb:holderOf("move"), nil)
	eq(machine:status().phase, "off")
	machine:stop()
end)

test("a callback may stop the machine", function()
	for _, hook in { "enter", "step" } do
		local world, machine = setup(function(def, world)
			def.states.Travel[hook] = function()
				world.machine:stop()
			end
		end)
		machine:start()
		eq(world.run(0.25).phase, "off", hook)
		eq(world.arb:holderOf("move"), nil, hook)
	end
end)

print(string.format("state-machine_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("state-machine_spec failed", 0)
end
