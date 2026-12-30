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
		onEvent = function(owner, kind, a, b)
			if owner == "Boss farm" and kind ~= "take" and kind ~= "release" then
				table.insert(world.told, table.concat({ kind, tostring(a), tostring(b) }, " | "))
			end
		end,
	})
	world.told = {}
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
	eq(count(world.log, "enter Travel"), 2, "what enter began with the old lease is dead")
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

-- Loses `move` to Defense for a moment and gets it back.
local function interrupt(world, seconds)
	for _ = 1, seconds / 0.125 do
		world.arb:claim({ owner = "Defense", rung = Ladder.DEFENSE, need = { "move" }, reason = "Defending" })
		world.run(0.125)
	end
	world.arb:release("Defense")
end

test("after a pause, enter runs again with the new lease and the time goes on", function()
	local leases = {}
	local world, machine = setup(function(def, world)
		def.states.Travel.enter = function(_, _, lease)
			table.insert(leases, lease)
		end
		def.states.Travel.step = function(_, _, _, lease)
			eq(lease, leases[#leases], "step and enter get the same lease")
			eq(world.arb:isValid(lease, "move"), true)
		end
	end)
	machine:start()
	world.run(30.125)
	interrupt(world, 0.5)
	eq(world.run(1.125).phase, "running")
	eq(#leases, 2)
	assert(leases[1] ~= leases[2])
	eq(world.run(29.625).phase, "running")
	eq(world.run(0.125).phase, "retrying", "the pause did not restart the timeout")
	eq(count(world.log, "exit Travel:it took too long"), 1)
end)

test("a long frame that ends the lease counts as a pause: derive, then enter", function()
	for _, frameStart in { true, false } do -- with and without arb:step() at the start of a frame
		local derived = 0
		local world, machine = setup(function(def)
			def.derive = function(_, snapshot)
				derived += 1
				return if snapshot.distance < 10 then "Fight" else "Travel"
			end
		end)
		local function frame(seconds)
			world.now += seconds
			if frameStart then
				world.arb:step()
			end
			return machine:step(world.snap, seconds)
		end
		machine:start()
		frame(0.125)
		eq(derived, 1)
		frame(0.375)
		eq(derived, 2)
		eq(count(world.log, "enter Travel"), 2)
		eq(count(world.log, "lost all"), 1)
		frame(0.125)
		eq(derived, 2)
		world.snap.distance = 5
		eq(frame(0.375).state, "Fight")
		eq(count(world.log, "enter Travel"), 2, "it does not enter a state the game has left")
		eq(count(world.log, "enter Fight"), 1)
	end
end)

test("a checkpoint the game put us in does not forgive failures", function()
	local world, machine = setup(function(def)
		def.states.Fight.checkpoint = true
		def.derive = function()
			return "Fight"
		end
	end)
	world.snap.broken = true
	machine:start()
	world.run(22.5)
	eq(machine:status().phase, "setAside")
	eq(count(world.log, "enter Fight"), 4)
end)

test("exit runs for a state whose enter failed, and enter is tried again", function()
	local tries = 0
	local world, machine = setup(function(def)
		def.states.Travel.enter = function()
			tries += 1
			if tries < 3 then
				error("no root")
			end
		end
	end)
	machine:start()
	eq(pcall(world.run, 0.125), false)
	eq(pcall(world.run, 0.125), false)
	eq(world.run(0.25).phase, "running")
	eq(tries, 3)
	machine:stop()
	eq(count(world.log, "exit Travel:turned off"), 1)

	tries = 0
	machine:start()
	eq(pcall(world.run, 0.125), false)
	machine:stop()
	eq(count(world.log, "exit Travel:turned off"), 2, "stopped after a failed enter")
end)

test("exit runs when enter itself stops the machine", function()
	local world, machine = setup(function(def, world)
		def.states.Travel.enter = function()
			world.machine:stop()
		end
	end)
	machine:start()
	world.run(0.25)
	eq(count(world.log, "exit Travel:turned off"), 1)
	eq(world.arb:holderOf("move"), nil)
end)

test("a text that fails does not keep exit from running or hide the end", function()
	for _, target in { "Fight", "Done" } do
		local world, machine = setup(function(def)
			def.states[target].text = function(snapshot)
				return snapshot.boss.Name
			end
			def.next = function()
				return target, "go"
			end
		end)
		machine:start()
		eq(pcall(world.run, 0.125), false, target)
		eq(count(world.log, "exit Travel:go"), 1, target)
		eq(machine:status().state, target)
		if target == "Done" then
			eq(world.run(0.125).phase, "done")
			eq(world.arb:holderOf("move"), nil)
		end
	end
end)

test("an exit that fails does not hide the end either", function()
	local world, machine = setup(function(def)
		def.states.Travel.exit = function()
			error("boom")
		end
		def.next = function()
			return "Done"
		end
	end)
	machine:start()
	eq(pcall(world.run, 0.125), false)
	eq(world.run(0.125).phase, "done")
	eq(world.run(0.125).text, "Boss beaten")
end)

test("an exit may stop the machine", function()
	local world, machine = setup(function(def, world)
		def.states.Travel.exit = function()
			world.machine:stop()
		end
	end)
	machine:start()
	world.snap.distance = 5
	eq(world.run(0.25).phase, "off")
	eq(world.run(0.25).text, "Off")
	eq(world.arb:holderOf("move"), nil)
end)

-- Runs Travel with a progress reading per second and returns the status after them.
local function progress(change, readings)
	local levels = 0
	local world, machine = setup(function(def)
		local travel = def.states.Travel
		travel.timeout, travel.progressStep = 600, 2.5
		travel.progress = function(snapshot)
			return snapshot.distance
		end
		travel.onStall = function()
			levels += 1
		end
		if change then
			change(travel)
		end
	end)
	machine:start()
	local status
	for _, reading in readings do
		world.snap.distance = reading
		status = world.run(1)
	end
	return status, levels, world
end

local function readings(count, fn)
	local list = {}
	for index = 1, count do
		list[index] = fn(index)
	end
	return list
end

test("progress has a direction: away or back and forth is standing still", function()
	local function down(travel)
		travel.progressTo = "down"
	end
	local function up(travel)
		travel.progressTo = "up"
	end
	local away = readings(16, function(index)
		return 100 + index * 3
	end)
	local closer = readings(16, function(index)
		return 100 - index * 3
	end)
	local swinging = readings(18, function(index)
		return 100 + index % 2 * 3
	end)
	eq(progress(down, away).phase, "retrying")
	eq(progress(down, swinging).phase, "retrying")
	eq(progress(down, closer).phase, "running")
	eq(progress(up, closer).phase, "retrying")
	eq(progress(up, away).phase, "running")
	eq(progress(nil, swinging).phase, "running", "any change counts when no direction is given")
	eq(pcall(setup, function(def)
		def.states.Travel.progressTo = "sideways"
	end), false)
end)

test("a reading that is not a number is no reading", function()
	local list = readings(20, function(index)
		return if index < 3 then 0 / 0 else 100 - index * 3
	end)
	local status, levels = progress(nil, list)
	eq(status.phase, "running")
	eq(levels, 0)
end)

test("after a pause progress is measured from where it goes on", function()
	local _, levels, world = progress(function(travel)
		travel.progressTo = "down"
	end, { 50 })
	interrupt(world, 0.5)
	world.snap.distance = 200
	world.run(1)
	for _ = 1, 30 do
		world.snap.distance -= 3
		eq(world.run(1).phase, "running")
	end
	eq(levels, 0)
end)

-- A fight that belongs to its caller, as combat does for a boss farm, a raid or a job.
local function withFight(change)
	local world, caller
	local function note(text)
		return function()
			table.insert(world.log, text)
		end
	end
	local fight = {
		name = "Combat",
		rung = Ladder.ACTIVITY,
		initial = "Approach",
		setAside = "Failed",
		states = {
			Approach = {
				text = "Closing in",
				timeout = 5,
				onTimeout = Machine.RETRY,
				need = { "move" },
				enter = note("enter Approach"),
				exit = note("exit Approach"),
			},
			Hit = { text = "Hitting", timeout = 5, onTimeout = Machine.RETRY, need = { "attack" }, enter = note("enter Hit"), exit = note("exit Hit") },
			Failed = { terminal = "setAside", text = "Gave up" },
			Won = { terminal = "done", text = "Won" },
		},
		next = function(state, snapshot)
			if snapshot.hp <= 0 then
				return "Won"
			end
			return if state == "Approach" and snapshot.close then "Hit" else nil
		end,
		onLost = note("fight lost"),
	}
	world, caller = setup(function(def, made)
		def.initial = "Fight"
		def.states.Fight.text = function(_, ctx)
			return if ctx.fight then ctx.fight:status().text else "Fighting"
		end
		def.states.Fight.enter = function(ctx)
			ctx.fight:start()
		end
		def.states.Fight.step = function(ctx, snapshot, dt, lease)
			ctx.fight:step(snapshot, dt, lease)
		end
		def.states.Fight.exit = function(ctx)
			ctx.fight:stop()
		end
		def.onLost = function(ctx, lost)
			ctx.fight:lose(lost)
		end
		if change then
			change(def, made)
		end
	end)
	world.fight = Machine.new(fight, world.arb, world)
	return world, caller
end

test("a fight runs under its caller's lease, and ends with it", function()
	local world, caller = withFight()
	caller:start()
	world.run(0.25)
	eq(world.fight:status().phase, "running")
	eq(world.arb:holderOf("move").owner, "Boss farm")
	eq(world.arb:status().text, "Closing in")
	world.snap.close = true
	world.run(0.25)
	eq(world.fight:status().state, "Hit")
	world.snap.hp = 0
	eq(world.run(0.25).phase, "done")
	eq(count(world.log, "exit Hit"), 1)
	eq(world.fight:status().phase, "off")
	eq(world.arb:holderOf("move"), nil)
end)

test("a caller that is paused pauses its fight, which enters again after it", function()
	local world, caller = withFight()
	caller:start()
	world.run(3)
	interrupt(world, 4)
	eq(count(world.log, "fight lost"), 1)
	eq(count(world.log, "enter Approach"), 1)
	eq(world.run(1.5).phase, "running")
	eq(world.fight:status().phase, "running", "four seconds of defense are not its time")
	eq(count(world.log, "enter Approach"), 2)
	caller:stop()
	eq(count(world.log, "exit Approach"), 1)
end)

test("a wanted resource of the caller that its fight needs pauses only the fight", function()
	local world, caller = withFight()
	world.snap.close = true
	caller:start()
	world.run(0.5)
	for _ = 1, 8 do
		world.arb:claim({ owner = "Parry", rung = Ladder.DEFENSE, need = { "attack" }, reason = "Defending" })
		eq(world.run(0.125).phase, "running")
	end
	eq(world.fight:status().text, "Paused: Defending")
	eq(count(world.log, "fight lost"), 1)
	eq(count(world.log, "enter Hit"), 1)
	world.arb:release("Parry")
	world.run(0.25)
	eq(world.fight:status().phase, "running")
	eq(count(world.log, "enter Hit"), 2)
end)

test("a fight says what its caller does not hold", function()
	local world, caller = withFight(function(def)
		def.states.Fight.want = nil
	end)
	world.snap.close = true
	caller:start()
	world.run(0.5)
	eq(world.fight:status().text, "Paused: Boss farm does not hold attack")
end)

test("a cooldown that is no real wait is ignored", function()
	for _, cooldown in { 0, -5, 0 / 0, math.huge } do
		local world, machine = setup(function(def)
			def.cooldown = function()
				return cooldown
			end
		end)
		machine:start()
		world.snap.broken = true
		eq(world.run(0.125).phase, "retrying", cooldown)
	end
end)

test("stopped while its claim tells the losers, it holds nothing", function()
	local world, machine = setup()
	world.arb:claim({
		owner = "Idle",
		rung = Ladder.IDLE,
		need = { "move" },
		reason = "Idle",
		onLost = function()
			machine:stop()
		end,
	})
	machine:start()
	eq(world.run(0.125).phase, "off")
	eq(world.arb:holderOf("move"), nil)
end)

test("while the gate is closed no callback runs", function()
	local derived = 0
	local world, machine = setup(function(def)
		def.derive = function()
			derived += 1
			return "Fight"
		end
	end)
	machine:start()
	world.open = false
	world.run(1)
	eq(derived, 0)
	world.open = true
	eq(world.run(0.125).state, "Fight")
end)

test("an empty text shows the state's name", function()
	local world, machine = setup(function(def)
		def.states.Travel.text = function()
			return ""
		end
	end)
	machine:start()
	eq(world.run(0.25).text, "Travel")
end)

test("a frame without a real length does not break the clock", function()
	local world, machine = setup()
	machine:start()
	world.run(0.125)
	for _, dt in { 0 / 0, -5, math.huge } do
		eq(machine:step(world.snap, dt).phase, "running", dt)
	end
	eq(world.run(60).phase, "retrying")
end)

test("states, retries and giving up are told with their reason", function()
	local world, machine = setup()
	machine:start()
	world.run(1)
	world.snap.distance = 5
	world.run(1)
	world.snap.broken = true
	world.run(60)
	eq(
		table.concat(world.told, "\n"),
		table.concat({
			"start | nil | nil",
			"state | Fight | arrived",
			"retry | Fight | the boss vanished",
			"retry | Travel | the boss vanished",
			"retry | Travel | the boss vanished",
			"aside | Travel | the boss vanished",
		}, "\n")
	)
end)

print(string.format("state-machine_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("state-machine_spec failed", 0)
end
