-- Boots the whole built bundle in the fake Roblox of tests/harness and shakes it.
-- Run: build/build.sh && tests/harness/pack.sh && luau tests/boot_spec.luau
-- Replay one random sequence: luau tests/boot_spec.luau -a <seed>
-- These scenarios test our logic, not the real game: no physics, no server, scripted answers.
local Scenario = require("./harness/scenario")

local Vector3 = Scenario.Vector3
local onlySeed = tonumber((...))
local SEEDS, ACTIONS = 12, 80

local passed, failed, known = 0, 0, 0
local function test(name: string, fn: () -> ())
	if onlySeed then
		return
	end
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end
-- A bug that is there today: must fail, and with this message. When it is fixed this test fails
-- until known() is turned into test().
local function knownBug(name: string, reason: string, message: string, fn: () -> ())
	if onlySeed then
		return
	end
	local ok, err = pcall(fn)
	if ok then
		failed += 1
		print("FAIL " .. name .. ": passes now, so the bug is fixed: turn knownBug() into test() here")
	elseif not string.find(tostring(err), message, 1, true) then
		failed += 1
		print("FAIL " .. name .. ": expected the known failure '" .. message .. "', got: " .. tostring(err))
	else
		known += 1
		print("known bug: " .. name .. ": " .. reason)
	end
end

local function clean(s, what: string)
	local e = s.world.sched.errors[1]
	if e then
		error(what .. ": " .. #s.world.sched.errors .. " errors, first: " .. e.message .. "\n" .. e.trace, 2)
	end
	for name, where in s.world.unknown do
		error(what .. ": the bundle used something the fake does not have: " .. name .. " at " .. where, 2)
	end
	if #s.world.warnings > 0 then
		error(what .. ": warned: " .. s.world.warnings[1], 2)
	end
end
local function booted(opts)
	local s = Scenario.boot(opts)
	local problem = s.bootProblem()
	if problem then
		error("did not boot: " .. problem, 2)
	end
	return s
end
local function everything(s, on: boolean)
	for _, id in s.toggles() do
		s.toggle(id, on)
		s.advance(0.1)
	end
end
-- Only the Roblox server list may be asked for anything (standards PRV-3).
local function onlyRoblox(s)
	for _, call in s.world.http do
		if not string.find(call.url, "^https://games%.roblox%.com/v1/games/%d+/servers/Public%?") then
			error("outside request: " .. call.url, 2)
		end
	end
end
local function noLeftovers(s)
	local line = s.leftovers()[1]
	if line then
		error("left behind: " .. line, 2)
	end
end

test("the fake fails loudly on what it does not know", function()
	local s = booted()
	local env = s.world.env
	for name, use in
		{
			["Workspace.NoSuchThing"] = function()
				return env.workspace.NoSuchThing
			end,
			noSuchGlobal = function()
				return env.noSuchGlobal
			end,
			noSuchFunction = function()
				return env.task.noSuchFunction
			end,
		}
	do
		local ok, err = pcall(use)
		local word = string.match(name, "%a+$") :: string
		assert(not ok and string.find(tostring(err), word, 1, true), name .. " was let through")
	end
end)

test("boots", function()
	local s = booted()
	s.advance(10)
	clean(s, "idle")
	assert(#s.toggles() > 30, "only " .. #s.toggles() .. " toggles")
	assert(#s.world.http == 0, "a request while idle")
	assert(#s.world.path == 0, "moved the character while idle")
end)

test("each toggle on and off", function()
	local s = booted()
	s.enemy({ at = Vector3.new(60, 3, 0) })
	for _, id in s.toggles() do
		s.toggle(id, true)
		s.advance(1.5)
		s.toggle(id, false)
		s.advance(0.5)
		clean(s, id)
	end
	onlyRoblox(s)
end)

test("everything on at once", function()
	local s = booted()
	s.enemy({ at = Vector3.new(60, 3, 0) })
	everything(s, true)
	s.advance(60)
	everything(s, false)
	s.advance(2)
	clean(s, "everything on")
	onlyRoblox(s)
	local moves = #s.world.path
	s.advance(5)
	assert(#s.world.path == moves, "still moving the character with everything off")
end)

test("a staff member joins: only the Roblox server list is asked", function()
	local s = booted()
	s.toggle("GuardStaff", true)
	s.option("GuardStaffAction", "hop")
	s.advance(2)
	local tree = s.tree
	local staff = tree.make("Player", { Name = "HarnessStaff", UserId = 2 })
	tree.data(staff).rank = 255
	tree.set(staff, "Parent", s.world.services.Players)
	tree.fire(s.world.services.Players, "PlayerAdded", staff)
	s.advance(20)
	clean(s, "staff")
	assert(#s.world.http > 0, "the server list was never asked, so this test checks nothing")
	onlyRoblox(s)
end)

-- Random play --------------------------------------------------------------------------------
local function randomPlay(seed: number)
	local s = booted({ seed = seed })
	local rng = seed
	local function pick(n: number): number -- own generator: math.random belongs to the bundle
		rng = (rng * 48271) % 2147483647
		return rng % n + 1
	end
	pick(1)
	local ids, foes, log = s.toggles(), {}, {}
	local raid, job, dead = false, false, false
	local function act()
		local n = pick(20)
		if n <= 13 then
			local id = ids[pick(#ids)]
			local on = pick(3) > 1
			table.insert(log, id .. (if on then "+" else "-"))
			s.toggle(id, on)
		elseif n <= 15 then
			local at = s.position()
			table.insert(log, "enemy")
			table.insert(foes, s.enemy({ at = Vector3.new(at.X + pick(80) - 40, 3, at.Z + pick(80) - 40), boss = pick(4) == 1, owned = pick(3) == 1 }))
		elseif n == 16 and #foes > 0 then
			table.insert(log, "kill")
			local foe = table.remove(foes, pick(#foes))
			s.hurt(foe, 0)
			s.advance(0.5)
			s.remove(foe)
		elseif n == 17 then
			table.insert(log, if dead then "respawn" else "die")
			if dead then
				s.respawn()
			else
				s.die()
			end
			dead = not dead
		elseif n == 18 and not job and not dead then
			table.insert(log, "raid")
			if raid then
				s.endRaid(if pick(2) == 1 then "won" else "lost")
			else
				s.startRaid("pit")
				table.insert(foes, s.raidFoe("pit", Vector3.new(20, 3, 0)))
			end
			raid = not raid
		elseif n == 19 and not raid and not dead then
			table.insert(log, "job")
			if job then
				s.endJob()
			else
				s.startJob({ { kind = "curse", at = Vector3.new(-2900, 3, 3000) } })
			end
			job = not job
		end
		s.advance(pick(20) / 10)
	end
	local ok, err = pcall(function()
		for _ = 1, ACTIONS do
			act()
			clean(s, "playing")
		end
		s.unload()
		s.unload()
		s.advance(10)
		clean(s, "after unload")
		onlyRoblox(s)
		noLeftovers(s)
	end)
	if not ok then
		error("seed " .. seed .. ": " .. tostring(err) .. "\nactions: " .. table.concat(log, " "), 0)
	end
end
if onlySeed then
	randomPlay(onlySeed)
	print("seed " .. onlySeed .. " passes")
	return
end
local firstSeed = os.time() % 100000
print("random play: seeds " .. firstSeed .. " to " .. firstSeed + SEEDS - 1)
for seed = firstSeed, firstSeed + SEEDS - 1 do
	test("random play", function()
		randomPlay(seed)
	end)
end

test("death and respawn with everything on", function()
	local s = booted()
	everything(s, true)
	for i = 1, 3 do
		s.enemy({ at = s.position() + Vector3.new(30, 0, 0) })
		s.advance(4)
		s.die()
		s.advance(if i == 2 then 0.1 else 5)
		s.respawn()
		s.advance(4)
		clean(s, "life " .. i)
	end
	local before = #s.world.path
	s.advance(20)
	assert(#s.world.path > before, "does nothing after the respawn")
end)

for _, mode in { "refuse", "silent", "error" } do
	test("every remote: " .. mode, function()
		local s = booted({ remotes = mode })
		s.raidRing("pit")
		s.attribute("InvestmentPoints", 9)
		s.attribute("Hunger", 10)
		s.attribute("PhoneState", "waiting")
		s.enemy({ at = Vector3.new(60, 3, 0) })
		everything(s, true)
		s.advance(40)
		clean(s, mode)
		everything(s, false)
		s.unload()
		s.advance(10)
		clean(s, mode .. ", unloaded")
	end)
end

-- What a game update can take away ------------------------------------------------------------------
local function survives(name: string, opts, removed: { string })
	test(name, function()
		local s = booted(opts)
		s.enemy({ at = Vector3.new(60, 3, 0) })
		everything(s, true)
		s.advance(8)
		s.unload()
		for _, word in removed do -- asking for what we took away is not the fake's gap, but must be caught
			for what in s.world.unknown do
				if string.find(what, word, 1, true) then
					s.world.unknown[what] = nil
				end
			end
		end
		clean(s, name)
	end)
end
do
	local paths = {}
	for _, entry in Scenario.boot().world.modules do
		table.insert(paths, entry.path)
	end
	table.sort(paths)
	for _, path in paths do
		survives("without the module " .. path, { without = { path } }, { string.match(path, "[^.]+$") :: string })
		survives("the module " .. path .. " throws", { broken = { [path] = true } }, {})
	end
	for _, path in
		{
			"Titan", "Titan.Remotes", "Networking", "Entity", "Utilities", "Utilities.Visuals", "Utilities.Common",
			"Workspace.World", "Workspace.World.Entities", "Workspace.World.Missions", "Workspace.World.Interactables",
			"Workspace.Map", "Workspace.Locations",
		}
	do
		if path ~= "Workspace.World" and path ~= "Workspace.World.Entities" then
			survives("without " .. path, { without = { path } }, { string.match(path, "[^.]+$") :: string })
		end
	end
end

-- Unload ------------------------------------------------------------------------------------------------
local function unloaded()
	local s = booted()
	s.enemy({ at = Vector3.new(60, 3, 0) })
	everything(s, true)
	s.advance(10)
	s.unload()
	s.unload()
	s.advance(10)
	clean(s, "unload")
	return s
end
test("unload twice leaves nothing new behind", function()
	noLeftovers(unloaded())
end)
test("executing again replaces the running copy", function()
	local s = booted()
	local first = s.ctx()
	everything(s, true)
	s.advance(3)
	s.execute()
	clean(s, "second run")
	assert(s.ctx() ~= first and first.Unloaded, "the first copy still runs")
	assert(#s.toggles() > 30, "the second copy did not start")
	s.unload()
	s.advance(10)
	noLeftovers(s)
end)

test("closing lets the loader start again, but only the loader's own copy does", function()
	local store = Scenario.newStore()
	local mark = { job = "harness-job" }
	store.genv.KyubiLoaded = mark
	local s = booted({ store = store })
	local close = store.genv.KyubiHubUnload
	assert(store.genv.KyubiLoaded == mark, "the running copy lost its mark")
	s.unload()
	assert(store.genv.KyubiLoaded == nil, "the loader would still say it is running")
	local newer = { job = "harness-job" }
	store.genv.KyubiLoaded = newer
	close("again")
	assert(store.genv.KyubiLoaded == newer, "an old copy cleared the mark of the new one")
	clean(s, "close")
end)

-- What the player was told through Roblox's own notifications
local function told(s, words: string): number
	local count = 0
	for _, call in s.world.calls do
		if call.name == "StarterGui" and call.args[2] and string.find(tostring(call.args[2].Text), words, 1, true) then
			count += 1
		end
	end
	return count
end
-- Files ---------------------------------------------------------------------------------------------------
test("working files: no warning and no probe left", function()
	local s = booted()
	assert(told(s, "cannot save files") == 0)
	for path in s.store.files do
		assert(not string.find(path, "Probe", 1, true), "left " .. path)
	end
end)
for name, functions in
	{
		["missing"] = { writefile = false, readfile = false },
		["write only missing"] = { writefile = false },
		["throwing"] = {
			writefile = function()
				error("no permission")
			end,
		},
	}
do
	test("file functions " .. name .. ": the player is told once", function()
		local store = Scenario.newStore()
		for key, value in functions do
			store.genv[key] = value
		end
		local s = booted({ store = store })
		s.execute()
		assert(told(s, "cannot save files") == 1, "told " .. told(s, "cannot save files") .. " times")
	end)
end

-- Debug log ----------------------------------------------------------------------------------------------------
local function logFiles(s)
	local found = {}
	for path, text in s.store.files do
		if string.find(path, "^KyubiLogs/") then
			found[path] = text
		end
	end
	return found
end
test("debug log: one folder per session, without names, ids or the server", function()
	local store = Scenario.newStore()
	store.files["KyubiCalamity_events.log"] = "old"
	local s = booted({ store = store })
	local server = "0f8fad5b-d9cb-469f-a165-70867728950e"
	local other = s.tree.make("Player", { Name = "SomeoneElse", DisplayName = "Some One", UserId = 7654321 })
	s.tree.set(other, "Parent", s.world.services.Players)
	local ctx = s.ctx()
	ctx.logEvent("Error", "SomeoneElse (Some One, 7654321) hit HarnessPlayer in " .. server)
	s.option("FarmGoal", "job")
	ctx.goals:start()
	s.advance(8)
	local pressed = ctx.window.ctx
	pressed:press("LogExport")
	s.advance(1)
	local all, count = "", 0
	for path, text in logFiles(s) do
		assert(string.find(path, "^KyubiLogs/%d%d%d%d%-%d%d%-%d%d_%d%d%-%d%d%-%d%d/%a+%-1%.txt$"), path)
		all ..= text
		count += 1
	end
	assert(count == 3, "log, error and export expected, got " .. count)
	for _, private in { "SomeoneElse", "Some One", "7654321", "HarnessPlayer", "Harness Player", "harness-job", server } do
		assert(not string.find(all, private, 1, true), private .. " is in the files")
	end
	assert(not string.find(all, "EspDetails", 1, true), "a default is listed as changed")
	assert(string.find(all, "FarmGoal = job", 1, true) and string.find(all, "== Timeline, UTC", 1, true), "parts missing")
	assert(store.files["KyubiCalamity_events.log"] == nil, "the old event log stayed")
	clean(s, "debug log")
	onlyRoblox(s)
end)
test("debug log: the page shows lines, off records nothing, clear deletes the files", function()
	local s = booted()
	local ctx = s.ctx()
	s.advance(8)
	assert(next(logFiles(s)), "nothing was saved")
	ctx.window:go("Debug")
	s.advance(1)
	assert(string.find(ctx.window.ctx.infos.LogLines, "kyubi", 1, true), "no live lines")
	s.option("LogRecord", "off")
	ctx.debugPage.actions.LogClear()
	s.toggle("WorldFullbright", true)
	s.advance(10)
	assert(next(logFiles(s)) == nil, "files stayed or came back")
	assert(ctx.hub.recorder:size() == 0, "still recording")
	clean(s, "debug page")
end)
test("debug log: a disk that always fails is told on the page and stops nothing", function()
	local store = Scenario.newStore()
	store.genv.makefolder = function()
		error("no permission")
	end
	local s = booted({ store = store })
	s.advance(30)
	s.ctx().debugPage.actions.LogExport()
	assert(string.find(s.ctx().debugPage.infos.LogState(), "stays in memory", 1, true), "not told")
	clean(s, "broken disk")
end)

test("debug log: without file functions the page does not claim a saved file", function()
	local store = Scenario.newStore()
	store.genv.writefile, store.genv.readfile = false, false
	local s = booted({ store = store })
	s.advance(8)
	local state = s.ctx().debugPage.infos.LogState()
	assert(not string.find(state, "KyubiLogs", 1, true), state)
	s.ctx().debugPage.actions.LogExport()
	s.advance(1)
	local all = table.concat(s.ctx().hub.recorder:lines({}), "\n")
	assert(not string.find(all, "Saved to", 1, true), "told that a file was saved")
end)
test("debug log: the lines before a server change reach the disk", function()
	local s = booted()
	s.advance(8)
	s.ctx().hub.recorder:log("info", "goal", "the last thing done")
	s.tree.fire(s.world.player, "OnTeleport", Scenario.Enum.TeleportState.Started)
	local all = ""
	for _, text in logFiles(s) do
		all ..= text
	end
	assert(string.find(all, "the last thing done", 1, true), "lost")
	assert(string.find(all, "leaving for another server", 1, true), "the reason is missing")
	clean(s, "server change")
end)
local function newestLines(s)
	return table.concat(s.ctx().hub.recorder:lines({}), "\n")
end
test("debug log: a death says from what health, during what and who was near", function()
	local s = booted()
	s.toggle("FarmAutoRaid", true)
	s.enemy({ name = "Fly Head", at = s.position() + Vector3.new(6, 0, 0) })
	s.advance(3)
	s.tree.set(s.world.humanoid, "Health", 40)
	s.advance(0.5)
	s.die()
	s.advance(2)
	local text = newestLines(s)
	local line = string.match(text, "[^\n]*you died[^\n]*")
	assert(line, "no line about the death")
	assert(string.find(line, "40", 1, true) and string.find(line, "studs", 1, true), line)
	local _, count = string.gsub(text, "you died", "")
	assert(count == 1, "told " .. count .. " times")
	clean(s, "death line")
end)
test("debug log: standing still while a goal runs gives the reason", function()
	local s = booted()
	s.option("FarmGoal", "job")
	s.ctx().goals:start()
	s.advance(5)
	s.ctx().status:press("pause") -- standing is then no news
	s.advance(90)
	assert(not string.find(newestLines(s), "has not moved", 1, true), "told without a goal")
	s.option("FarmGoal", "custom")
	s.option("FarmQueueOn", {})
	s.ctx().goals:start()
	s.advance(90)
	local line = string.match(newestLines(s), "[^\n]*has not moved[^\n]*")
	assert(line and string.find(line, "movement: ", 1, true), tostring(line))
	clean(s, "standing still")
end)
test("debug log: a big export is spread over frames and pressed once", function()
	local s = booted()
	s.advance(2)
	local ctx = s.ctx()
	for i = 1, 900 do
		ctx.hub.recorder:log("info", "goal", "line %s", string.rep("x", i % 40) .. i)
		if i % 90 == 0 then
			s.advance(5.1)
		end
	end
	ctx.debugPage.actions.LogExport()
	ctx.debugPage.actions.LogExport()
	local function saved(): number
		return select(2, string.gsub(newestLines(s), "Saved to", ""))
	end
	assert(saved() == 0, "all in one frame")
	s.advance(2)
	assert(saved() == 1, "saved " .. saved() .. " times")
	clean(s, "big export")
end)

-- Teleports that fail -------------------------------------------------------------------------------------
local function teleportFails(s)
	s.tree.fire(s.world.services.TeleportService, "TeleportInitFailed", s.world.player, Scenario.Enum.TeleportResult.GameFull, "The server is full", 1, nil)
end
test("a failed teleport is disarmed and the player is told", function()
	local store = Scenario.newStore()
	store.genv.KyubiHubReloadUrl = "https://example.invalid/kyubi"
	store.genv.clear_teleport_queue = function()
		table.clear(store.queued)
	end
	local s = booted({ store = store })
	local function start()
		s.tree.fire(s.world.player, "OnTeleport", Scenario.Enum.TeleportState.Started)
	end
	start()
	assert(#store.queued == 1, "the reload was not queued")
	teleportFails(s)
	assert(#store.queued == 0, "still armed")
	assert(told(s, "Could not change server: The server is full") == 1, "the player was not told")
	start()
	assert(#store.queued == 1, "the next teleport was not armed")
	clean(s, "failed teleport")
end)
test("a failed teleport keeps what others queued", function()
	local store = Scenario.newStore()
	store.genv.KyubiLoaded = { job = "harness-job" } -- the loader queued itself
	store.genv.clear_teleport_queue = function()
		table.clear(store.queued)
	end
	table.insert(store.queued, "loader")
	local s = booted({ store = store })
	s.tree.fire(s.world.player, "OnTeleport", Scenario.Enum.TeleportState.Started)
	teleportFails(s)
	assert(#store.queued == 1)
end)
-- Situations --------------------------------------------------------------------------------------------
test("raid: goes to the ring, starts, fights, votes to skip", function()
	local s = booted()
	s.raidRing("pit")
	s.toggle("FarmAutoRaid", true)
	s.toggle("FarmRaidAutoSkip", true)
	s.advance(60) -- the ring is far away at the default speed
	assert(#s.called("Raids", "Grade") > 0 and #s.called("Raids", "Start") > 0, "never started: " .. s.status())
	s.startRaid("pit")
	local foe = s.raidFoe("pit", Vector3.new(20, 3, 0))
	s.advance(5)
	assert(#s.called("VirtualKeys", "M1") > 5, "did not fight: " .. s.status())
	s.hurt(foe, 0)
	s.raidState({ State = "rest" })
	s.advance(5)
	assert(#s.called("Raids", "Skip") > 0, "did not vote: " .. s.status())
	s.endRaid("won")
	clean(s, "raid")
end)
test("phone job: goes to the pin and fights what is there", function()
	local s = booted()
	s.toggle("FarmAutoPhoneJobs", true)
	s.advance(3)
	assert(#s.called("Phone", "In") > 0, "did not go on call")
	local pin = Vector3.new(-2900, 3, 3000)
	s.startJob({ { kind = "curse", at = pin } })
	s.advance(5)
	assert((s.position() - pin).Magnitude < 12, "is at " .. tostring(s.position()))
	s.enemy({ at = pin })
	s.advance(5)
	assert(#s.called("VirtualKeys", "M1") > 5, "did not fight: " .. s.status())
	s.endJob()
	s.advance(8)
	clean(s, "job")
end)
test("waiting for a job call: fights back when hit", function()
	local s = booted()
	s.toggle("FarmAutoPhoneJobs", true)
	s.advance(3)
	s.fromServer("Phone", "State", { State = "waiting" })
	assert(#s.called("VirtualKeys", "M1") == 0, "punched before anyone came")
	s.enemy({ at = s.position() + Vector3.new(6, 0, 0), health = 500 })
	s.world.data.behaviors.InCombat = {} -- the game marks whoever is hit
	for hit = 1, 3 do
		s.advance(0.5)
		s.hurt({ model = s.world.character, humanoid = s.world.humanoid }, 100 - hit * 5)
	end
	s.advance(4)
	assert(#s.called("VirtualKeys", "M1") > 5, "did not fight back: " .. s.status())
	clean(s, "hit while waiting")
end)
-- Low on energy with one move that costs more
local function lowEnergy(s, energy, most)
	local character = s.ctx().Character
	local read = character.profile
	character.profile = function()
		local profile = table.clone(read())
		profile.energy, profile.energyNow, profile.energyMax = "normal", energy, most
		profile.moves = { { name = "Harness Move", kind = "area", cost = 20, ready = false, why = "energy" } }
		return profile
	end
	character.moveSettings = function()
		return { mode = "all" }
	end
end
test("low energy: charges at rest, never in a raid", function()
	local s = booted()
	lowEnergy(s, 5, 100)
	s.toggle("FarmAutoPhoneJobs", true)
	s.advance(1)
	assert(s.ctx().farm.chargingCeNow, "does not charge at rest: " .. s.status())
	s.toggle("FarmAutoPhoneJobs", false)
	s.raidRing("pit")
	s.toggle("FarmAutoRaid", true)
	s.advance(60)
	s.startRaid("pit")
	local foe = s.raidFoe("pit", Vector3.new(10, 3, 0))
	for _ = 1, 20 do
		s.ctx().farm.sustainState.charge = nil -- no rest after a charge that gained nothing
		s.advance(0.25)
		assert(not s.ctx().farm.chargingCeNow, "charges with an enemy near: " .. s.status())
	end
	s.hurt(foe, 0)
	s.raidState({ State = "rest" })
	s.ctx().farm.sustainState.charge = nil
	s.advance(1)
	assert(not s.ctx().farm.chargingCeNow, "charges between waves: " .. s.status())
	clean(s, "raid on low energy")
end)
test("veil quest: a small energy maximum does not charge for ever", function()
	for _, case in { { now = 30, most = 30, wait = 5 }, { now = 20, most = 40, wait = 27 } } do
		local s = booted()
		lowEnergy(s, case.now, case.most)
		local ctx, cast = s.ctx(), 0
		ctx.GameAdapter.fireHotbarMove = function(name)
			cast += if name == "Veil" then 1 else 0
		end
		ctx.Movement.resolvePrimaryQuestPin = function()
			return { kind = "veil", pos = s.position(), title = "Raise a veil" }
		end
		ctx.SideQuests.step = function(char, hrp, hum, dt, now)
			return ctx.Automation.kit.stepStory(char, hrp, hum, dt, now)
		end
		s.toggle("FarmAutoClanQuests", true)
		s.advance(case.wait)
		assert(cast > 0, "never cast: " .. s.status())
		assert(not ctx.farm.chargingCeNow, "still charging: " .. s.status())
		clean(s, "veil quest")
	end
end)

test("veil quest: without cursed energy the next quest gets its turn", function()
	local s = booted()
	local from = s.position()
	s.attribute("Energy", "none")
	local place = from + Vector3.new(200, 0, 0)
	s.attribute("QuestBook", ('{"q":[{"id":"v","s":1,"k":"veil","ti":"Veil","p":{"a":[%.1f,%.1f,%.1f],"n":"there"},"rows":[]},{"id":"g","s":1,"k":"go","ti":"Go","p":{"a":[%.1f,%.1f,%.1f],"n":"there"},"rows":[]}],"o":[],"t":"v"}'):format(from.X, from.Y, from.Z, place.X, place.Y, place.Z))
	s.toggle("FarmAutoClanQuests", true)
	s.advance(45, function() return (s.position() - place).Magnitude < 12 end)
	assert(s.ctx().Character.profile().energy == "none", "the profile has energy")
	assert((s.position() - place).Magnitude < 12, "still at the veil: " .. s.status())
	clean(s, "veil without energy")
end)

test("after a server change: always the published file, whatever is on disk", function()
	local store = Scenario.newStore()
	store.files["KyubiHub.lua"] = "-- KyubiHub.lua (client-side Luau): an old copy"
	local s = booted({ store = store })
	local loader, note = s.ctx().hub.findReloadLoader()
	assert(note == "published file", "reload from: " .. tostring(note))
	assert(loader:find("kitsuneislife/kyubi/refs/heads/main/calamity", 1, true), loader)
	assert(loadstring == nil or loadstring(loader), "does not compile")
	clean(s, "reload source")
end)

test("a raid entrance with a similar id counts only when asked, and is logged", function()
	local s = booted()
	local ring = s.raidRing("pit")
	s.advance(1)
	local zone = s.ctx().Raid.zone
	assert(zone("pit", s.position()), "its own ring")
	s.tree.setAttr(ring, "Raid", "pit_event")
	assert(not zone("pit", s.position()), "another raid was taken for it")
	assert(zone("pit", s.position(), true), "the only similar one")
	assert(table.concat(s.ctx().hub.recorder:lines({}), "\n"):find("pit_event", 1, true), "not logged")
	s.tree.setAttr(ring, "Raid", "Pit")
	assert(zone("pit", s.position()), "capitals do not matter")
	clean(s, "raid ring")
end)

-- Trips ------------------------------------------------------------------------------------------------
test("low health: the safe pocket holds the character under the ground", function()
	local s = booted()
	s.toggle("FarmAutoPhoneJobs", true)
	s.toggle("FarmLowHpSafe", true)
	s.advance(3)
	local pin = Vector3.new(-2900, 3, 3000)
	s.startJob({ { kind = "curse", at = pin } })
	s.enemy({ at = pin })
	s.advance(5)
	s.world.data.behaviors.InCombat = { Tags = {}, LifeTime = 60 }
	s.hurt({ humanoid = s.world.humanoid }, 12)
	s.advance(12) -- longer than the 8 s an area gets to load
	assert(s.position().Y < 0, "is at " .. tostring(s.position()) .. ": " .. s.status())
	for _ = 1, 60 do
		s.advance(0.1)
		assert(s.ctx().navigation:isDriving(), "nothing holds the character: " .. s.status())
	end
	clean(s, "pocket")
end)
test("a shrine that cannot be reached does not stop the farm", function()
	local s = booted()
	local shrine = s.world.rig("Shrine", s.position() + Vector3.new(60, -400, 0), 100, { ShrineId = "harness" }, { "Shrine" })
	s.world.tree.set(shrine, "Parent", s.world.workspace)
	s.attribute("InvestmentPoints", 20)
	s.toggle("FarmAutoStats", true)
	s.toggle("FarmAutoPhoneJobs", true)
	s.advance(60) -- the trip fails: below the lowest height the script flies to
	local since = s.world.sched.now
	s.advance(340) -- a phone without an answer is left alone for 300 s
	assert(#s.called("Phone", "In", since) > 0, "never went on call: " .. s.status())
	clean(s, "shrine")
end)
test("a place to eat that cannot be reached does not stop the farm", function()
	local s = booted()
	local pins = s.world.folder(s.world.services.ReplicatedStorage, "FoodShopPins")
	s.world.tree.setAttr(pins, "harness", s.position() + Vector3.new(60, -400, 0))
	s.world.answers.UseItem = function() return false, "none" end -- nothing in the bag
	s.attribute("Hunger", 10)
	s.attribute("Yen", 100000)
	s.toggle("FarmAutoFood", true)
	s.toggle("FarmAutoPhoneJobs", true)
	s.advance(125) -- all four tries
	local since = s.world.sched.now
	s.advance(340)
	assert(#s.called("Phone", "In", since) > 2, "never went on call: " .. s.status())
	clean(s, "food")
end)
test("boss core: stands on it, and lets go when it is gone", function()
	local s = booted()
	s.toggle("FarmAutoPhoneJobs", true)
	s.advance(2)
	local at = s.position() + Vector3.new(60, 0, 0)
	local remnant = s.world.folder(s.world.workspace, "World.BossRemnant")
	local model, core = s.world.rig("Remains", at, 100, {})
	s.world.tree.set(core, "Name", "Core")
	s.world.tree.set(model, "Parent", remnant)
	s.advance(4)
	assert((s.position() - at).Magnitude < 3, "is at " .. tostring(s.position()) .. ": " .. s.status())
	assert(s.ctx().navigation:isDriving(), "does not use the travel service")
	s.world.tree.set(model, "Parent", nil)
	s.advance(1)
	assert(not s.ctx().navigation:isDriving(), "still held")
	clean(s, "core")
end)

-- Settings ----------------------------------------------------------------------------------------------
test("a new run restores settings, and starts nothing", function()
	local s = booted()
	s.toggle("WorldFullbright", true)
	s.toggle("FarmAutoBoss", true)
	s.advance(4)
	assert(next(s.store.files), "nothing was saved")
	local store = Scenario.newStore() -- a new client: only the files are still there
	store.files = s.store.files
	local again = booted({ store = store })
	assert(again.ctx().store:get("WorldFullbright") and again.ctx().S.world.fullbright, "WorldFullbright was not restored")
	assert(again.ctx().store:get("FarmGoal") == "boss" and not again.ctx().goals:running(), "a farm started by itself")
end)
local SETTINGS_FILE = "KyubiCalamity.json"
test("a setting has one value: in the store, the old modules, the window and the file", function()
	local s = booted()
	local ctx = s.ctx()
	local win = ctx.window
	win:go("Combat")
	win.ctx:request("FarmDistance", 9)
	assert(ctx.store:get("FarmDistance") == 9 and ctx.S.farm.distance == 9, "window to store")
	win:go("Safety")
	assert(s.find({ text = "Hop" }) == nil and ctx.store:get("GuardStaffAction") ~= "hop", "already chosen")
	s.option("GuardStaffAction", "hop")
	s.advance(0.5)
	assert(ctx.S.guard.staffAction == "Hop", "store to the old modules")
	local label = win.ctx:words(win.ctx.model.byId.GuardStaffAction, "hop")
	assert(s.find({ text = label }), "store to window: no " .. label)
	local before = ctx.store:get("FarmQueue")
	win.ctx:moveQueued(before[2], -1)
	assert(ctx.store:get("FarmQueue")[1] == before[2], "order")
	ctx.Unload() -- before the save was due
	assert(string.find(s.store.files[SETTINGS_FILE] or "", '"hop"', 1, true), "not saved when it closed")
	local store = Scenario.newStore()
	store.files = s.store.files
	local again = booted({ store = store })
	assert(again.ctx().S.farm.distance == 9 and again.ctx().store:get("GuardStaffAction") == "hop", "not restored")
	clean(again, "restore")
end)
test("only the teleport into a raid starts the goal again", function()
	local s = booted()
	local ctx = s.ctx()
	ctx.store:set("FarmGoal", "raid")
	ctx.store:set("ParryEnabled", true)
	s.advance(4)
	assert(not ctx.goals:running(), "choosing a goal started it")
	ctx.goals:start()
	s.tree.setAttr(s.world.player, "InRaid", "x")
	s.tree.fire(s.world.player, "OnTeleport", Scenario.Enum.TeleportState.Started)
	local files = {}
	for name, text in s.store.files do
		text = string.gsub(text, "harness%-job", "another server")
		files[name] = string.gsub(text, '"at":%s*(%d+)', function(at)
			return '"at":' .. tonumber(at) - 60 -- each fake world starts its clock anew
		end)
	end
	local store = Scenario.newStore()
	store.files = files
	local arrived = booted({ store = store }).ctx()
	assert(arrived.goals:running() and arrived.store:get("FarmGoal") == "raid", "the goal did not carry on")
	assert(arrived.S.parry.enabled, "parry did not carry on")
	local later = Scenario.newStore() -- the record is gone once used
	later.files = store.files
	local again = booted({ store = later }).ctx()
	assert(again.store:get("FarmGoal") == "raid" and not again.goals:running(), "a saved goal started by itself")
	assert(not again.S.parry.enabled, "parry started by itself")
end)
test("the lists show what the game has", function()
	local s = booted()
	local store = s.ctx().store
	table.insert(s.ctx().scene.JournalMod.Bosses, { Key = "TojiKey", Name = "Toji" })
	s.advance(6)
	local offers = store:optionsFor("FarmBossTargets")
	assert(offers[1].key == "TojiKey" and offers[1].available, "bosses do not come from the journal")
	assert(store:get("FarmBossTargets").TojiKey, "the choice was lost with the new name")
	assert(s.ctx().S.farm.bossTargets.Toji, "the farm does not know the chosen boss")
	assert(#store:optionsFor("MoveTravelTarget") > 1, "no destinations")
	assert(store:status("FarmStatMax_Output").enabled == false, "a stat we can't read is usable")
	s.advance(40)
	clean(s, "live lists")
end)
test("the status follows the goal from choice to pause", function()
	local s = booted()
	local ctx = s.ctx()
	local states, reports = {}, 0
	ctx.status:onChange(function(raw)
		reports += 1
		if states[#states] ~= raw.state then
			table.insert(states, raw.state)
		end
	end)
	ctx.store:set("FarmGoal", "level")
	s.advance(1)
	assert(not ctx.goals:running(), "choosing a goal started it")
	assert(ctx.status:press("start") and ctx.goals:running(), "start")
	s.advance(20)
	assert(reports >= 5, "too few reports: " .. reports)
	ctx.status:press("pause")
	assert(not ctx.goals:running() and ctx.store:get("FarmGoal") == "level", "pause lost the goal")
	ctx.status:press("resume")
	assert(ctx.goals:running(), "resume")
	ctx.store:set("FarmGoal", "raid")
	ctx.status:press("goal-changed")
	assert(not ctx.goals:running() and ctx.status:report().state == "ready", "the new goal waits for Start")
	assert(states[1] == "off" and states[2] == "ready", table.concat(states, ","))
	assert(table.find(states, "paused"), table.concat(states, ","))
	clean(s, "status")
end)
test("a goal that needs the player says so in the window", function()
	local s = booted()
	local ctx = s.ctx()
	ctx.store:set("FarmGoal", "level")
	ctx.status:press("start")
	s.advance(1)
	local status = ctx.goals.status
	ctx.goals.status = function(self)
		local now = table.clone(status(self))
		now.needs = { kind = "vouch", text = "Ask a sorcerer for a vouch" }
		return now
	end
	local raw = ctx.status:report()
	ctx.goals.status = nil
	assert(raw.headline == "Ask a sorcerer for a vouch" or raw.steps[1].text == "Ask a sorcerer for a vouch", tostring(raw.headline))
end)
test("why a run ended is told for that goal only", function()
	local s = booted()
	local ctx = s.ctx()
	s.attribute("Level", 60)
	ctx.store:set("FarmStopLevel", 60)
	ctx.store:set("FarmGoal", "level")
	ctx.status:press("start")
	s.advance(3)
	assert(ctx.status:report().why == "Finished: level 60 reached.", tostring(ctx.status:report().why))
	ctx.store:set("FarmGoal", "boss")
	assert(ctx.status:report().why == nil, "said of another goal: " .. tostring(ctx.status:report().why))
	ctx.status:press("start")
	ctx.status:press("pause")
	ctx.store:set("FarmGoal", "raid")
	assert(ctx.status:report().state == "ready", "a goal never started is paused")
	assert(ctx.status:report().why == nil, tostring(ctx.status:report().why))
	s.attribute("InvestmentPoints", 1)
	assert(ctx.status:report().steps[1].text == "1 stat point to spend", ctx.status:report().steps[1].text)
	clean(s, "ended")
end)
test("what fights or moves is off on a new run, also when it was saved on", function()
	local s = booted()
	s.toggle("ParryEnabled", true)
	s.toggle("MoveFly", true)
	s.advance(4)
	local store = Scenario.newStore()
	store.files = s.store.files
	local again = booted({ store = store })
	for _, id in { "ParryEnabled", "MoveFly" } do
		assert(again.ctx().store:get(id) == false, id .. " started by itself")
	end
	assert(again.ctx().S.parry.enabled == false, "the old modules think it is on")
end)
test("the settings of the old hub are carried over, and its file is kept", function()
	local store = Scenario.newStore()
	local old = '{"GuardStaffAction":"Hop","FarmDistance":8,"ParryEnabled":true,"FarmSkills":["Slot 1"]}'
	store.files[SETTINGS_FILE] = old
	local s = booted({ store = store })
	local ctx = s.ctx()
	assert(ctx.store:get("GuardStaffAction") == "hop" and ctx.S.farm.distance == 8, "values lost")
	assert(ctx.store:get("FarmMoves") == "picks", "move slots lost")
	assert(ctx.S.parry.enabled == false, "parry started by itself")
	assert(s.store.files["KyubiCalamity.old.json"] == old, "no copy of the old file")
	s.toggle("WorldFullbright", true)
	s.advance(4)
	assert(s.store.files[SETTINGS_FILE] ~= old, "never saved in the new form")
	clean(s, "migration")
end)
test("the boss board gives each chosen boss its reason", function()
	local s = booted()
	local ctx = s.ctx()
	table.insert(ctx.scene.JournalMod.Bosses, { Key = "TojiKey", Name = "Toji" })
	s.attribute("Level", 10)
	s.advance(6)
	local rows = ctx.window.ctx.infos.BossBoard
	assert(string.find(rows, "Toji: ", 1, true), rows)
	assert(rows == table.concat(ctx.farm.bossBoard(s.world.character, s.position(), os.clock()), "\n"), rows)
	ctx.store:set("FarmBossTargets", {})
	s.advance(1)
	assert(ctx.window.ctx.infos.BossBoard == "None of your chosen bosses is known yet.", ctx.window.ctx.infos.BossBoard)
	clean(s, "board")
end)
test("stat points stop at the limit of each stat", function()
	local s = booted()
	local ctx = s.ctx()
	for name, value in { InvestmentPoints = 20, StatCap = 100, Strength = 40, Defense = 100, Agility = 100, Intelligence = 100, Barrier = 100 } do
		s.attribute(name, value)
	end
	local function next(limit: number)
		ctx.store:set("FarmStatMax_Strength", limit)
		local stat, points = ctx.farm.pickSpendableStat()
		return tostring(stat) .. " " .. points
	end
	assert(next(300) == "Strength 10", next(300))
	assert(next(45) == "Strength 1", "goes past the limit: " .. next(45))
	assert(next(40) == "nil 0", "at the limit: " .. next(40))
	assert(next(0) == "nil 0", "never: " .. next(0))
	assert(next(300) == "Strength 10", "a raised limit is not seen: " .. next(300))
	clean(s, "limits")
end)
test("the window: pick a goal, start it, pause it, press a button", function()
	local s = booted()
	local ctx = s.ctx()
	s.click(s.find({ name = "Goal" }))
	local item = s.find({ text = "Farm bosses" }, s.find({ name = "List" }))
	s.click(s.tree.get(item, "Parent").Parent)
	assert(ctx.store:get("FarmGoal") == "boss" and not ctx.goals:running(), "choosing")
	s.click(s.find({ name = "Main" }))
	assert(ctx.goals:running(), "start")
	s.advance(3)
	s.click(s.find({ name = "Main" }))
	assert(not ctx.goals:running(), "pause")
	ctx.window:go("Travel")
	s.advance(1)
	ctx.window.ctx:press("TravelRefresh")
	ctx.window.ctx:press("TravelGo")
	s.advance(1)
	ctx.window.ctx:press("TravelStop")
	s.advance(1)
	for _, row in ctx.window.ctx.model.settings.entries do
		assert(ctx.window.ctx.model.byId[row.id], row.id .. " is not in the window")
	end
	for id, row in ctx.window.ctx.model.byId do
		assert(row.type ~= "action" or ctx.window.ctx.handlers[id], id .. " does nothing")
		assert(row.type ~= "info" or ctx.window.ctx.infos[id] ~= nil, id .. " says nothing")
	end
	clean(s, "window")
end)

-- Curse 60 in a perma death slot, with the yen: only the consent is missing
local function readyToReroll()
	local s = booted()
	for name, value in { Level = 60, LifeMode = "perma", Lives = 3, Yen = 300000, Reincarnations = 0 } do
		s.attribute(name, value)
	end
	s.toggle("FarmReroll", true)
	s.advance(20)
	return s
end
local function health(s): number
	return s.tree.get(s.world.humanoid, "Health")
end
test("reroll: without consent no life is ended and nothing is chosen at Tengen", function()
	local s = readyToReroll()
	assert(s.ctx().goals:running(), "the goal does not run")
	local told = s.ctx().status:report()
	assert(told.state == "attention" and string.find(told.headline, "Turn on Reincarnate at 60", 1, true), told.headline)
	s.fromServer("Tengen", "Life", { Reincarnate = "open" })
	s.advance(40)
	assert(health(s) > 0, "the life was ended")
	assert(#s.called("DeathCard") == 0 and #s.called("Tengen", "Choose") == 0, "chose to be reborn")
	clean(s, "reroll")
end)
test("reroll: with consent the life ends, and Pause still stops the choice", function()
	local s = readyToReroll()
	s.option("FarmRerollReincarnate", true)
	s.advance(3)
	assert(health(s) == 0, "the life goes on: " .. s.ctx().RerollFarm.status)
	s.fromServer("Tengen", "Life", { Reincarnate = "open" })
	s.toggle("FarmReroll", false)
	s.advance(10)
	assert(#s.called("Tengen", "Choose") == 0, "chose after Pause")

	s = readyToReroll()
	s.option("FarmRerollReincarnate", true)
	s.advance(3)
	s.fromServer("Tengen", "Life", { Reincarnate = "open" })
	s.advance(10)
	assert(#s.called("Tengen", "Choose") == 1, "did not choose")
end)
test("reroll: an absent or unreadable Reincarnations is unknown, so no life ends", function()
	for _, value in { "absent", "soon", -1, 0.5, 0 / 0, true } do
		local s = booted()
		for name, set in { Level = 60, LifeMode = "perma", Lives = 3, Yen = 300000 } do
			s.attribute(name, set)
		end
		if value ~= "absent" then
			s.attribute("Reincarnations", value)
		end
		s.toggle("FarmReroll", true)
		s.option("FarmRerollReincarnate", true)
		s.advance(20)
		assert(health(s) > 0 and #s.called("DeathCard") == 0, "the life was ended with " .. tostring(value))
		local told = s.ctx().status:report()
		assert(told.state == "attention" and string.find(told.headline, "Can't tell if you were reborn", 1, true), told.headline)
	end
end)
test("reroll: Reincarnations lost after a death leaves the rest to the player", function()
	local s = readyToReroll()
	s.option("FarmRerollReincarnate", true)
	for _ = 1, 20 do
		if health(s) == 0 then
			break
		end
		s.advance(0.25)
	end
	assert(health(s) == 0, "the life goes on")
	s.fromServer("Tengen", "Life", { Reincarnate = "open" })
	s.attribute("Reincarnations", nil)
	s.advance(10)
	assert(#s.called("DeathCard") == 0, "pressed continue")
	assert(#s.called("Tengen", "Choose") == 0, "chose to be reborn")
end)
test("reroll: consent taken back right after a death leaves the death card to the player", function()
	local s = readyToReroll()
	s.option("FarmRerollReincarnate", true)
	for _ = 1, 20 do
		if health(s) == 0 then
			break
		end
		s.advance(0.25)
	end
	assert(health(s) == 0, "the life goes on")
	s.option("FarmRerollReincarnate", false)
	s.advance(8)
	assert(#s.called("DeathCard") == 0, "pressed continue without consent")
end)
test("reroll: consent goes off when the goal changes or the run stops", function()
	local s = readyToReroll()
	local store = s.ctx().store
	local function given()
		return store:get("FarmRerollReincarnate")
	end
	s.option("FarmGoal", "boss")
	s.option("FarmRerollReincarnate", true)
	s.option("FarmGoal", "reroll")
	s.advance(0.1)
	assert(not given(), "kept over a change of goal")

	s = booted()
	store = s.ctx().store
	s.toggle("FarmReroll", true)
	s.option("FarmRerollReincarnate", true)
	s.advance(0.1)
	s.toggle("FarmReroll", false)
	s.advance(0.1)
	assert(not given(), "kept over Pause")

	s.option("FarmRerollReincarnate", true)
	s.toggle("FarmReroll", true)
	s.advance(3)
	assert(given(), "given before Start, for this goal")
	s.option("FarmStopLevel", 1)
	s.advance(3)
	assert(not s.ctx().goals:running() and not given(), "kept over a stop by a limit")
end)
test("reroll: no life ends inside a raid or a job", function()
	for what, begin in {
		raid = function(s)
			s.startRaid("pit")
		end,
		job = function(s)
			s.startJob({ { kind = "curse", at = Vector3.new(-2900, 3, 3000), name = "Curse" } })
		end,
	} do
		local s = readyToReroll()
		begin(s)
		s.option("FarmRerollReincarnate", true)
		s.advance(20)
		assert(health(s) > 0 and #s.called("DeathCard") == 0, "the life was ended in a " .. what)
		assert(string.find(s.ctx().RerollFarm.status, "raid or job", 1, true), s.ctx().RerollFarm.status)
		if what == "raid" then
			s.endRaid("won")
		else
			s.endJob()
		end
		s.advance(30)
		assert(#s.called("DeathCard") > 0, "waits forever after the " .. what)
	end
end)
test("Hide players: gone on this screen only, back when it goes off and at unload", function()
	local s = booted()
	local env = s.world.env
	local other = s.tree.make("Player", { Name = "SomeoneElse", UserId = 7654321 })
	local function body(name)
		local model = s.tree.make("Model", { Name = name, Parent = s.world.workspace }, {
			s.tree.make("Part", { Name = "HumanoidRootPart", CFrame = env.CFrame.new(30, 3, 0) }),
			s.tree.make("Part", { Name = "Half", LocalTransparencyModifier = 0.5 }),
			s.tree.make("BillboardGui", { Name = "Tag" }),
		})
		return model
	end
	local first = body("SomeoneElse")
	s.tree.set(other, "Character", first)
	s.tree.set(other, "Parent", env.game:GetService("Players"))
	local foe = s.enemy({ at = env.Vector3.new(20, 3, 0) })
	local function look(model)
		local get = s.tree.get
		return get(model.HumanoidRootPart, "LocalTransparencyModifier"), get(model.Half, "LocalTransparencyModifier"), get(model.Tag, "Enabled")
	end
	local function shown(model, what)
		local root, half, tag = look(model)
		assert(root == 0 and half == 0.5 and tag, what)
	end
	local function hidden(model, what)
		local root, half, tag = look(model)
		assert(root == 1 and half == 1 and not tag, what)
	end
	s.advance(2)
	shown(first, "hidden while it is off")
	s.option("PerfHidePlayers", true)
	s.advance(2)
	hidden(first, "still seen")
	assert(s.tree.get(first, "Parent") == s.world.workspace and s.tree.get(first.HumanoidRootPart, "Transparency") == 0, "more than its look changed")
	for _, model in { foe.model, s.world.character } do
		for _, part in model:GetDescendants() do
			assert(not part:IsA("BasePart") or s.tree.get(part, "LocalTransparencyModifier") == 0, "hid " .. part:GetFullName())
		end
	end
	local second = body("SomeoneElse") -- respawned
	s.tree.set(other, "Character", second)
	s.advance(2)
	hidden(second, "seen after a respawn")
	shown(first, "the old body")

	s.option("ParryPlayers", true)
	s.option("ParryEnabled", true)
	s.advance(2)
	shown(second, "hidden while Auto Parry answers players")
	s.option("ParryEnabled", false)
	s.advance(2)
	hidden(second, "seen after Auto Parry")
	s.option("PerfHidePlayers", false)
	s.advance(0.1)
	shown(second, "hidden after it went off")
	s.option("PerfHidePlayers", true)
	s.advance(2)
	clean(s, "hide players")
	s.unload()
	shown(second, "hidden after unload")
	s.advance(10)
	noLeftovers(s)
end)
test("Black screen: the text goes on, the goal goes on, and there is a way out", function()
	local s = booted()
	local ctx = s.ctx()
	s.toggle("FarmEnabled", true)
	s.advance(2)
	s.option("PerfBlackScreen", true)
	s.advance(2)
	assert(not s.world.rendering, "the game is still drawn")
	local screen = s.find({ name = "BlackScreen" }, s.world.hui)
	assert(screen and not s.tree.get(screen, "Active"), "it takes the clicks of the game")
	local gui = s.tree.get(screen, "Parent")
	assert(s.tree.get(gui, "DisplayOrder") < s.tree.get(ctx.window.gui, "DisplayOrder"), "it covers the window")
	assert(ctx.goals:running(), "the goal stopped")
	assert(s.tree.get(s.find({ name = "Headline" }, screen), "Text") == ctx.window.ctx.status.headline, "not the status of the window")
	s.toggle("FarmEnabled", false)
	s.advance(2)
	assert(s.tree.get(s.find({ name = "State" }, screen), "Text") == "Paused", "the text is old")
	s.click(s.find({ text = "Show the game" }, screen))
	s.advance(1)
	assert(s.world.rendering and ctx.store:get("PerfBlackScreen") == false, "no way out")
	assert(not s.find({ name = "BlackScreen" }, s.world.hui), "still there")
	s.option("PerfBlackScreen", true)
	s.advance(1)
	clean(s, "black screen")
	s.unload()
	s.advance(10)
	noLeftovers(s)
end)
test("Current raid follows the raid while no goal runs", function()
	local s = booted()
	local ctx = s.ctx()
	local function row() return ctx.Automation.raidSummary end
	assert(not ctx.goals:running() and string.find(row(), "Ready", 1, true), row())
	s.tree.setAttr(s.world.player, "InRaid", "pit")
	s.raidState({ State = "fight", Wave = 2, Of = 5, Left = 3 })
	s.advance(0.5)
	local second = row()
	assert(string.find(second, "2", 1, true) and not string.find(second, "Ready", 1, true), second)
	s.raidState({ State = "fight", Wave = 3, Of = 5, Left = 1 })
	s.advance(0.5)
	assert(row() ~= second and string.find(row(), "3", 1, true), row())
	s.tree.setAttr(s.world.player, "InRaid", nil)
	s.advance(0.5)
	assert(string.find(row(), "Ready", 1, true), "left the raid: " .. row())
end)
test("reroll: consent alone does nothing under another goal", function()
	local s = booted()
	for name, value in { Level = 60, LifeMode = "perma", Lives = 3, Yen = 300000 } do
		s.attribute(name, value)
	end
	s.option("FarmRerollReincarnate", true)
	s.toggle("FarmAutoClanQuests", true)
	s.advance(20)
	assert(health(s) > 0 and #s.called("DeathCard") == 0, "the life was ended")
end)
test("reroll: holds Mei Mei and stat points while it needs them, then gives the player's back", function()
	local s = booted()
	local ctx = s.ctx()
	s.attribute("Level", 56)
	s.attribute("LifeMode", "perma")
	s.attribute("Lives", 3)
	s.toggle("FarmReroll", true)
	s.advance(3)
	assert(ctx.S.farm.bossTargets["Mei Mei"] and not ctx.S.farm.bossTargets.Jogo, "bosses")
	assert(ctx.S.farm.autoStats and ctx.S.farm.rerollFarm, "stat points")
	assert(ctx.window.ctx.status.held.FarmBossTargets, "the window does not say it is held")
	assert(ctx.S.parry.enabled and ctx.window.ctx.status.held.ParryEnabled, "Auto Parry is on and the window does not say why")
	assert(ctx.store:get("FarmAutoStats") == false and ctx.store:get("FarmBossTargets").jogo, "saved over the player's choice")
	s.toggle("FarmReroll", false)
	s.advance(3)
	assert(ctx.S.farm.bossTargets.Jogo and not ctx.S.farm.bossTargets["Mei Mei"], "bosses after")
	assert(not ctx.S.farm.autoStats and not ctx.S.farm.rerollFarm, "stat points after")
	clean(s, "reroll")
end)
test("closing the window stops everything and leaves nothing", function()
	local s = booted()
	local ctx = s.ctx()
	everything(s, true)
	s.advance(3)
	s.click(s.find({ name = "Close" }))
	assert(not ctx.Unloaded, "closed without asking")
	s.click(s.find({ text = "Close" }, s.find({ name = "Question" })))
	s.advance(10)
	assert(ctx.Unloaded and s.world.store.genv.KyubiHubUnload == nil, "still runs")
	noLeftovers(s)
end)

print(string.format("boot_spec: %d passed, %d failed, %d known bugs (bundle of %d bytes)", passed, failed, known, Scenario.sourceBytes))
if failed > 0 then
	error("boot_spec failed", 0)
end
