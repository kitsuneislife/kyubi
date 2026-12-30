-- The whole built bundle fighting in the fake Roblox of tests/harness: what the pure specs cannot see.
-- Run: build/build.sh && tests/harness/pack.sh && luau tests/combat-scenarios_spec.luau
-- Positions, damage and answers are scripted here; nothing says how the real game behaves.
local Scenario = require("./harness/scenario")

local Vector3 = Scenario.Vector3
local passed, failed = 0, 0
local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end
local function booted()
	local s = Scenario.boot()
	local problem = s.bootProblem()
	if problem then
		error("did not boot: " .. problem, 2)
	end
	return s
end
local function clean(s)
	local e = s.world.sched.errors[1]
	if e then
		error(e.message .. "\n" .. e.trace, 2)
	end
end
local function now(s): number
	return s.world.sched.now
end
local function myHealth(s, health: number)
	s.tree.set(s.world.humanoid, "Health", health)
end
local function punches(s, since: number?): number
	return #s.called("VirtualKeys", "M1", since)
end
-- Runs in steps of 0.1 s and gives each to look
local function watch(s, seconds: number, look: () -> ())
	for _ = 1, math.floor(seconds * 10 + 0.5) do
		s.advance(0.1)
		look()
	end
end
local function inCombat(s, on: boolean)
	s.world.data.behaviors.InCombat = if on then {} else nil
end
-- A move of the character's own on slot 1, which the farm may use
local function giveMove(s, cost: number)
	s.world.data.costs["Harness Move"] = { Cast = cost }
	s.tree.make("Tool", {
		Name = "Harness Move",
		["@WeaponClass"] = "Harness",
		["@HotbarSlot"] = 1,
		Parent = s.tree.child(s.world.player, "Backpack"),
	})
	s.ctx().S.farm.skills["Slot 1"] = true
end
local function charges(s, since: number?): number
	local count = 0
	for _, call in s.called("VirtualKeys", "Charge", since) do
		count += if call.args[2] == true then 1 else 0
	end
	return count
end
local function raid(foeAt)
	local s = booted()
	s.toggle("FarmAutoRaid", true)
	s.startRaid("pit")
	local foe = s.raidFoe("pit", foeAt or Vector3.new(6, 3, 0))
	return s, foe
end

-- The boss farm on, at level 50, with bosses in the journal: { key = { at, paid seconds } }
local function bossFarm(bosses)
	local s = booted()
	s.attribute("Level", 50)
	local names = {}
	for key, boss in bosses do
		local name = string.upper(string.sub(key, 1, 1)) .. string.sub(key, 2)
		table.insert(s.ctx().scene.JournalMod.Bosses, { Key = key, Name = name, Kind = "WorldBoss" })
		s.world.data.bossWhere[key] = boss.at
		if boss.paid then
			s.attribute("BossPaid_" .. key, s.world.workspace:GetServerTimeNow() + boss.paid)
		end
		names[name] = true
	end
	s.ctx().S.farm.bossTargets = names
	s.toggle("FarmAutoBoss", true)
	return s
end

test("goes to the boss with the full reward, and says why", function()
	local s = bossFarm({
		choso = { at = Vector3.new(-2600, 3, 3000), paid = 600 },
		jogo = { at = Vector3.new(-1500, 3, 3000) },
		yuta = { at = Vector3.new(-2700, 3, 3000) },
	})
	s.advance(2)
	assert(s.status():find("^Going to Jogo, %d+ studs") and s.status():find("full reward", 1, true), s.status())
	local rows = table.concat(s.ctx().farm.bossBoard(s.world.character, s.position(), now(s)), "\n")
	assert(rows:find("Choso: reward in", 1, true), rows)
	assert(rows:find("Yuta: level 55 advised, you are 50", 1, true), rows)
	-- Nobody opens the gate: this boss is set aside, and the farm says so instead of standing there
	s.advance(60, function() return s.status():find("could not start it", 1, true) ~= nil end)
	assert(s.status():find("Jogo: could not start it", 1, true), s.status())
	clean(s)
end)

test("a live boss obeys the reward, the level and the mammoth switch", function()
	local function fights(name: string, setup: (any) -> ()?, attrs: any?): boolean
		local s = bossFarm({ choso = { at = Vector3.new(-9000, 3, 3000), paid = if name == "Choso" then 600 else nil } })
		s.ctx().S.farm.bossTargets.Yuta = true
		if setup then
			setup(s)
		end
		s.enemy({ name = name, at = s.position() + Vector3.new(6, 0, 0), boss = attrs == nil, attrs = attrs })
		s.advance(3)
		clean(s)
		return punches(s) > 0
	end
	assert(not fights("Choso"), "fought without the full reward")
	assert(fights("Choso", function(s) s.ctx().store:set("FarmBossSkipRewardCd", false) end), "the reward switch does nothing")
	assert(not fights("Yuta"), "fought above its level")
	assert(fights("Yuta", function(s) s.ctx().store:set("FarmBossAboveLevel", true) end), "the level switch does nothing")
	assert(not fights("Curse_Spider", nil, { Mammoth = true }), "fought a mammoth nobody chose")
	assert(fights("Curse_Spider", function(s) s.ctx().store:set("FarmMammoths", true) end, { Mammoth = true }), "no mammoths")
end)

test("does not leave a boss fight that shows no boss for a moment", function()
	local s = bossFarm({ jogo = { at = Vector3.new(-1500, 3, 3000) } })
	s.tree.setAttr(s.world.character, "InBossFight", "choso")
	local from = s.position()
	s.advance(8)
	assert((s.position() - from).Magnitude < 5, "left the fight: " .. s.status())
	s.advance(8)
	assert(s.status():find("Going to Jogo", 1, true), "waits without end: " .. s.status())
	clean(s)
end)

test("waiting for a call fights back when hit", function()
	for _, queued in { false, true } do
		local s = booted()
		if queued then
			s.toggle("FarmEnabled", true)
			s.option("FarmQueueOn", { "jobs", "nearby" })
		else
			s.toggle("FarmAutoPhoneJobs", true)
		end
		s.attribute("PhoneState", "waiting")
		s.advance(3)
		s.enemy({ at = s.position() + Vector3.new(6, 0, 0) })
		inCombat(s, true)
		local since = now(s)
		for i = 1, 3 do
			myHealth(s, 100 - 8 * i)
			s.advance(5)
		end
		assert(punches(s, since) > 0, "stood still while hit, queued " .. tostring(queued))
		clean(s)
	end
end)

test("on the way to a raid the first hit is answered", function()
	local s = booted()
	s.toggle("FarmAutoRaid", true)
	s.advance(3)
	assert(s.status():find("Disciplinary Pit", 1, true), "not on the way: " .. s.status())
	local foe = s.enemy({ at = s.position() + Vector3.new(20, 0, 0) })
	s.advance(0.4) -- the list of enemies is renewed every 0.25 s
	s.tree.set(foe.root, "Position", s.position() + Vector3.new(6, 0, 0))
	inCombat(s, true)
	local since = now(s)
	myHealth(s, 92)
	s.advance(4)
	assert(punches(s, since) > 0, "walked on while hit: " .. s.status())
	clean(s)
end)

test("a veil needs no more energy than the character can hold", function()
	local s = booted()
	s.attribute("MaxCursedEnergy", 30)
	s.attribute("CursedEnergy", 30)
	local at = s.position()
	s.attribute("QuestBook", ('{"q":[{"id":"v","s":1,"k":"veil","ti":"Veil","p":{"a":[%.1f,%.1f,%.1f],"n":"there"},"rows":[]}],"o":[],"t":"v"}'):format(at.X, at.Y, at.Z))
	s.toggle("FarmAutoClanQuests", true)
	s.advance(15)
	assert(not s.status():find("Charging CE", 1, true), s.status())
	clean(s)
end)

test("a job enemy that left its place is still found", function()
	local s = booted()
	s.toggle("FarmAutoPhoneJobs", true)
	local place = Vector3.new(-2900, 3, 3000)
	s.startJob({ { kind = "curse", at = place } })
	s.enemy({ at = place + Vector3.new(130, 0, 0) })
	local since = now(s)
	s.advance(90, function() return punches(s, since) > 0 end)
	assert(punches(s, since) > 0, s.status())
	clean(s)
end)

test("a long trip to the enemy is not time without damage", function()
	local s = booted()
	s.toggle("FarmAutoPhoneJobs", true)
	s.advance(2)
	local pin = Vector3.new(-1500, 3, 3000)
	s.startJob({ { kind = "curse", at = pin } })
	s.enemy({ at = pin })
	for _ = 1, 600 do
		if (s.position() - pin).Magnitude < 15 then
			break
		end
		s.advance(0.1)
	end
	local arrived = now(s)
	assert(arrived > 14, "too short a trip to tell")
	s.advance(5)
	assert(punches(s, arrived) > 5, "did not fight on arrival: " .. s.status())
	clean(s)
end)

test("a retreat is not time without damage", function()
	local s = raid()
	s.toggle("FarmLowHpSafe", true)
	s.advance(3)
	assert(punches(s) > 3, "did not fight: " .. s.status())
	myHealth(s, 15)
	s.advance(14)
	local back = now(s)
	assert(punches(s, back - 5) == 0, "fought while hiding")
	myHealth(s, 100)
	s.advance(5)
	assert(punches(s, back) > 3, "did not come back: " .. s.status())
	clean(s)
end)

test("keeps its place by a walking enemy and looks straight at it", function()
	for _, style in { "Stay Below", "Stay Behind", "Hover Above" } do
		local s, foe = raid()
		s.ctx().S.farm.style = style
		s.advance(3)
		watch(s, 4, function()
			s.tree.set(foe.root, "CFrame", Scenario.CFrame.new(foe.root.Position + Vector3.new(-1, 0, 0)))
			s.advance(0.05)
			local away = foe.root.Position - s.position()
			assert(math.abs(away.Magnitude - 5) < 0.2, style .. ": stands at " .. away.Magnitude)
			assert(s.world.root.CFrame.LookVector:Dot(away.Unit) > 0.99, style .. ": looks elsewhere")
		end)
		assert(punches(s) > 10, style .. ": did not fight")
		clean(s)
	end
end)

test("stays out of a danger zone until it ends", function()
	local s, foe = raid()
	s.advance(2)
	s.ctx().ParryEngine.dangerZones[foe.model] = { till = now(s) + 1e9, radius = 14 }
	local zone = s.ctx().ParryEngine.dangerZones[foe.model]
	s.advance(1.5)
	local changes, last, closest = 0, s.status(), math.huge
	watch(s, 4, function()
		if s.status() ~= last then
			changes, last = changes + 1, s.status()
		end
		closest = math.min(closest, (s.position() - foe.root.Position).Magnitude)
	end)
	assert(changes <= 4, changes .. " status changes")
	assert(closest > 14, "went back in, to " .. closest)
	zone.till = 0
	local ended = now(s)
	s.advance(3)
	assert(punches(s, ended) > 3, "did not come back: " .. s.status())
	clean(s)
end)

test("self-defense finishes the enemy it started on", function()
	local s = booted()
	s.toggle("FarmAutoBoss", true)
	s.advance(1)
	local foe = s.enemy({ at = s.position() + Vector3.new(6, 0, 0), health = 100 })
	s.advance(1)
	inCombat(s, true)
	myHealth(s, 90)
	for step = 1, 12 do
		s.advance(1)
		s.hurt(foe, 100 - step * 4)
	end
	assert(punches(s, now(s) - 3) > 3, "left it at half health: " .. s.status())
	clean(s)
end)

test("a fall next to a curse is not its attack", function()
	local s = booted()
	s.toggle("FarmAutoBoss", true)
	s.advance(1)
	s.enemy({ at = s.position() + Vector3.new(6, 0, 0) })
	s.advance(1)
	myHealth(s, 90)
	s.advance(4)
	assert(punches(s) == 0, "attacked it")
	clean(s)
end)

test("does not charge during a raid", function()
	local s, foe = raid(Vector3.new(10, 3, 0))
	s.attribute("CursedEnergy", 5)
	s.attribute("MaxCursedEnergy", 100)
	giveMove(s, 20)
	s.advance(5)
	assert(punches(s) > 3, "did not fight: " .. s.status())
	s.hurt(foe, 0)
	s.remove(foe)
	s.raidState({ State = "rest" })
	s.advance(8)
	assert(charges(s) == 0, "charged in the raid")
	clean(s)
end)

test("charges after an unpaid move, also when the maximum is not known", function()
	local s = booted()
	s.attribute("MaxCursedEnergy", nil)
	s.attribute("CursedEnergy", 5)
	giveMove(s, 20)
	s.toggle("FarmAutoBoss", true)
	s.advance(4)
	assert(charges(s) == 0, "charged for nothing")
	local foe = s.enemy({ at = s.position() + Vector3.new(6, 0, 0) })
	s.advance(0.5)
	inCombat(s, true)
	myHealth(s, 90)
	s.advance(3)
	assert(punches(s) > 3, "did not fight: " .. s.status())
	inCombat(s, false)
	s.hurt(foe, 0)
	s.remove(foe)
	s.advance(5)
	assert(charges(s) == 1, "charged " .. charges(s) .. " times: " .. s.status())
	clean(s)
end)

test("waits only once in a life for a weapon that never comes", function()
	local s = booted()
	s.world.data.noWeapon = true
	s.toggle("FarmAutoRaid", true)
	s.startRaid("pit")
	local foe = s.raidFoe("pit", Vector3.new(6, 3, 0))
	s.advance(11)
	assert(punches(s) > 3, "never fought: " .. s.status())
	s.hurt(foe, 0)
	s.remove(foe)
	s.raidFoe("pit", Vector3.new(-6, 3, 0))
	local second = now(s)
	s.advance(3)
	assert(punches(s, second) > 3, "waited again: " .. s.status())
	clean(s)
end)

test("a new life tries the skipped moves again", function()
	local s = raid()
	s.attribute("CursedEnergy", 100)
	s.attribute("MaxCursedEnergy", 100)
	giveMove(s, 5) -- the energy never goes down, so the game refused it
	s.advance(15)
	local tried = #s.called("EntityPacket.Input", "Ability")
	assert(tried == 3, "tried it " .. tried .. " times")
	s.die()
	s.advance(2)
	s.respawn(s.position())
	local life = now(s)
	s.advance(10)
	assert(#s.called("EntityPacket.Input", "Ability", life) > 0, "still skipped: " .. s.status())
	clean(s)
end)

local function lowWithNothing(s)
	inCombat(s, true)
	s.toggle("FarmLowHpSafe", true)
	s.advance(2)
	myHealth(s, 15)
	s.advance(300)
end
test("hides once when nothing heals, and again when something may", function()
	local s = raid()
	lowWithNothing(s)
	for _ = 1, 12 do
		local from = now(s)
		s.advance(10)
		assert(punches(s, from) > 0, "hid again: " .. s.status())
	end
	s.tree.setAttr(s.tree.child(s.world.player, "Inventory"), "Bandage", 3)
	s.advance(2)
	local from = now(s)
	s.advance(4)
	assert(punches(s, from) == 0, "did not go to heal: " .. s.status())
	clean(s)
end)
test("bandages as soon as it is in the safe pocket", function()
	local s = raid()
	inCombat(s, true)
	s.tree.setAttr(s.tree.child(s.world.player, "Inventory"), "Bandage", 3)
	s.toggle("FarmLowHpSafe", true)
	s.advance(2)
	local from = now(s)
	myHealth(s, 15)
	for _ = 1, 200 do
		s.advance(0.05)
		if #s.called("Bandaging", "start", from) > 0 then break end
	end
	local took = now(s) - from
	assert(took < 4, ("first bandage after %.2f s: %s"):format(took, s.status()))
	clean(s)
end)
test("keeps hiding on the last life of a perma slot", function()
	local s = raid()
	s.attribute("LifeMode", "perma")
	s.attribute("Lives", 1)
	lowWithNothing(s)
	local from = now(s)
	s.advance(120)
	assert(punches(s, from) == 0, "went back with 15% health")
	clean(s)
end)

-- Guard and held keys --------------------------------------------------------------------------------------
local function blockCalls(s, name: string, pressed: boolean, since: number?): number
	local count = 0
	for _, call in s.called(name, "Block", since) do
		count += if call.args[2] == pressed then 1 else 0
	end
	return count
end

test("a guard ends on its own, and the release repeats until the server ends it", function()
	local s = booted()
	assert(s.ctx().GameAdapter.pressBlock(0.2, false, {}), "no guard")
	s.world.data.behaviors.Blocking = {}
	s.advance(1)
	assert(blockCalls(s, "VirtualKeys", false) == 1, "not released")
	assert(blockCalls(s, "EntityPacket.Input", false) >= 2, "released only once")
	s.world.data.behaviors.Blocking = nil
	s.advance(0.5)
	local ended = now(s)
	s.advance(2)
	assert(blockCalls(s, "EntityPacket.Input", false, ended) == 0, "still releasing")
	clean(s)
end)

test("a guard that is always extended still has an end", function()
	local s = booted()
	local adapter = s.ctx().GameAdapter
	watch(s, 5, function()
		adapter.pressBlock(0.3, false, { guardOnly = true })
	end)
	assert(blockCalls(s, "VirtualKeys", false) >= 1, "held for 5 s")
	clean(s)
end)

test("ends a block the server forgot, but never the player's own", function()
	local function strays(farming: boolean, key: boolean): number
		local s = booted()
		s.toggle("FarmAutoBoss", farming)
		s.advance(1)
		s.world.keys.F = key or nil
		s.world.data.behaviors.Blocking = {}
		s.advance(4.5)
		clean(s)
		return blockCalls(s, "EntityPacket.Input", false)
	end
	local sent = strays(true, false)
	assert(sent >= 3 and sent <= 4, "sent " .. sent)
	assert(strays(true, true) == 0, "fought the player's key")
	assert(strays(false, false) == 0, "not farming: the player may hold it")
end)

test("during its own cast it dodges, or guards when the cast is over", function()
	local function attacked(dashReady: boolean): (number, number, number)
		local s = booted()
		s.toggle("ParryEnabled", true)
		local foe = s.enemy({ at = s.position() + Vector3.new(0, 0, -5) })
		s.advance(1)
		s.world.data.cooldowns.Dash = not dashReady or nil
		s.world.data.behaviors.RushState = {}
		local start = now(s)
		s.ctx().ParryEngine.activeThreats.test = {
			id = "test", attacker = foe.model, attName = "Harness Curse", src = "Test", hitTime = start + 0.5, bornAt = start,
			reach = 20, width = 20, shape = "circle", resp = "parry", lockedOnMe = true, channel = "ANIM",
		}
		s.advance(0.42)
		local during = blockCalls(s, "VirtualKeys", true, start)
		local dodges = #s.called("EntityPacket.Input", "Dash", start)
		s.world.data.behaviors.RushState = nil
		s.advance(0.1)
		clean(s)
		return during, blockCalls(s, "VirtualKeys", true, start), dodges
	end
	local during, after, dodges = attacked(true)
	assert(during == 0, "raised a guard the game ignores")
	assert(dodges > 0, "did not dodge")
	during, after = attacked(false)
	assert(during == 0, "raised a guard the game ignores")
	assert(after == 1, "did not guard after the cast: " .. after)
end)

test("a held key is let go when nobody renews it, and before a guard", function()
	local s = booted()
	local adapter = s.ctx().GameAdapter
	adapter.setHoldAction("Charge", true)
	s.advance(2)
	assert(adapter.heldActions.Charge ~= true, "still held")
	watch(s, 2, function()
		adapter.setHoldAction("Charge", true)
	end)
	assert(adapter.heldActions.Charge == true, "let go while in use")
	assert(adapter.pressBlock(0.2, false, {}), "no guard")
	assert(adapter.heldActions.Charge ~= true, "guarded while charging")
	clean(s)
end)

test("a fragile character leaves a crowd, but goes on fighting", function()
	local function farthest(cap: number?): (number, number)
		local s, foe = raid(Vector3.new(4, 3, 0))
		s.raidFoe("pit", Vector3.new(-2, 3, 2))
		s.raidFoe("pit", Vector3.new(-2, 3, -2))
		s.attribute("DefenseCap", cap)
		s.advance(1)
		local far, since = 0, now(s)
		watch(s, 12, function()
			local target = s.ctx().farm.engagedTarget
			local root = target and target:FindFirstChild("HumanoidRootPart") or foe.model.HumanoidRootPart
			local gap = s.position() - root.Position
			far = math.max(far, math.sqrt(gap.X * gap.X + gap.Z * gap.Z))
		end)
		clean(s)
		return far, punches(s, since)
	end
	local far, hits = farthest(20)
	assert(far > 11, "stayed in the crowd: " .. far)
	assert(hits > 10, "only kept away: " .. hits)
	far = farthest(nil)
	assert(far < 9, "a sturdy character left: " .. far)
end)

test("a job enemy that left its place is still found", function()
	local s = booted()
	s.toggle("FarmAutoPhoneJobs", true)
	local place = Vector3.new(-2900, 3, 3000)
	s.startJob({ { kind = "curse", at = place } })
	s.enemy({ at = place + Vector3.new(130, 0, 0) })
	local since = now(s)
	s.advance(90, function() return punches(s, since) > 0 end)
	assert(punches(s, since) > 0, s.status())
	clean(s)
end)

-- Fights on with 15% health because nothing heals it, then dies
local function deathWithNothing(s)
	inCombat(s, true)
	myHealth(s, 15)
	s.enemy({ at = s.position() + Vector3.new(6, 0, 0) })
	local since = now(s)
	s.advance(330, function() return punches(s, since) > 3 end)
	local fought = punches(s, since) > 3
	s.die()
	s.advance(2)
	s.respawn(s.position())
	s.advance(1)
	return fought
end
test("three deaths in a row with nothing to heal with stop the farm, and Start begins again", function()
	local s = booted()
	s.toggle("FarmEnabled", true)
	s.option("FarmQueueOn", { "nearby" })
	s.toggle("FarmLowHpSafe", true)
	s.advance(2)
	for i = 1, 3 do
		assert(s.ctx().goals:running(), "stopped before death " .. i)
		assert(deathWithNothing(s), "did not fight on: " .. s.status())
	end
	local since = now(s)
	s.advance(20)
	assert(not s.ctx().goals:running() and punches(s, since) == 0, "a loop of deaths")
	assert(s.ctx().goals:status().text:find("died 3 times", 1, true), s.ctx().goals:status().text)
	s.toggle("FarmEnabled", true)
	s.advance(5)
	assert(s.ctx().goals:running(), "did not start again")
	clean(s)
end)
test("health that comes back starts the count of deaths again", function()
	local s = booted()
	s.toggle("FarmEnabled", true)
	s.option("FarmQueueOn", { "nearby" })
	s.toggle("FarmLowHpSafe", true)
	s.advance(2)
	deathWithNothing(s)
	deathWithNothing(s)
	inCombat(s, true)
	myHealth(s, 20)
	s.advance(5)
	myHealth(s, 90) -- healed while it hid
	s.advance(5)
	deathWithNothing(s)
	assert(s.ctx().goals:running(), "stopped: " .. s.ctx().goals:status().text)
	clean(s)
end)

test("a call is answered while resting, unless too hurt for a job", function()
	for _, case in { { 40, true }, { 20, false } } do
		local s = booted()
		s.toggle("FarmAutoPhoneJobs", true)
		s.toggle("FarmLowHpSafe", true)
		s.attribute("PhoneState", "waiting")
		s.advance(2)
		myHealth(s, case[1])
		s.advance(1)
		assert(s.status():find("Resting", 1, true), "not resting: " .. s.status())
		local answers = 0
		s.world.player.PlayerScripts.Missions.CallAction.Event:Connect(function() answers += 1 end)
		s.attribute("MissionCall", "ringing")
		s.advance(5)
		assert((answers > 0) == case[2], case[1] .. "%: " .. s.status())
		assert(case[2] or s.status():find("too hurt", 1, true), "does not say why: " .. s.status())
		myHealth(s, 50)
		s.advance(3)
		assert(answers > 0, "not answered once healed: " .. s.status())
		clean(s)
	end
end)

test("a boss that refills for its next phase is not left alone", function()
	local s, foe = raid()
	s.advance(3)
	assert(punches(s) > 3, "did not fight: " .. s.status())
	s.hurt(foe, 5)
	s.advance(1)
	s.hurt(foe, 100)
	for health = 99, 80, -1 do -- hurt all the time, never below the first phase
		s.hurt(foe, health)
		s.advance(1)
		assert(not s.ctx().farm.targetBlacklist[foe.model], "left alone at " .. health .. ": " .. s.status())
	end
	clean(s)
end)

test("an enemy that heals slowly is still left alone", function()
	local s, foe = raid()
	s.advance(3)
	s.hurt(foe, 50)
	local left = false
	for i = 1, 200 do
		s.hurt(foe, 50 + i * 0.2)
		s.advance(0.1)
		left = left or s.ctx().farm.targetBlacklist[foe.model] ~= nil
	end
	assert(left, "hit it without end: " .. s.status())
	clean(s)
end)

test("turning Auto Parry off gives the character its own turning back", function()
	local s = booted()
	s.toggle("ParryEnabled", true)
	local foe = s.enemy({ at = s.position() + Vector3.new(6, 0, 0) })
	s.advance(1)
	s.ctx().ParryEngine.face = { attacker = foe.model, origin = foe.root.Position, ["till"] = now(s) + 5 }
	s.advance(0.2)
	assert(s.world.humanoid.AutoRotate == false, "never held the turn")
	s.toggle("ParryEnabled", false)
	s.advance(0.2)
	assert(s.world.humanoid.AutoRotate == true, "still holds the turn")
	clean(s)
end)

test("a roll does not go off a ledge", function()
	local s = booted()
	local at = s.position() + Vector3.new(0, 500, 0)
	s.tree.make("Part", { Name = "Ledge", Anchored = true, Size = Vector3.new(80, 2, 80), Position = at - Vector3.new(0, 4, 0), Parent = s.world.workspace })
	local root = s.world.character.HumanoidRootPart
	local roll = s.ctx().GameAdapter.solveRollDirection
	local function from(x: number): string
		s.tree.set(root, "Position", at + Vector3.new(x, 0, 0))
		return roll(root.Position - root.CFrame.RightVector * 6, nil, false)
	end
	local side = root.CFrame.RightVector.X
	assert(from(0) == "D", "with floor on every side it rolls away from the hit")
	assert(from(36 * side) ~= "D", "rolled off the ledge")
	s.tree.set(root, "Position", at + Vector3.new(0, 300, 0))
	assert(roll(root.Position - root.CFrame.RightVector * 6, nil, false) == "D", "in the air every side is the same")
end)

test("a boss that vanishes in the middle of the fight leaves nothing held", function()
	local s = bossFarm({ choso = { at = Vector3.new(-9000, 3, 3000) } })
	local boss = s.enemy({ name = "Choso", at = s.position() + Vector3.new(6, 0, 0), boss = true })
	s.tree.setAttr(s.world.character, "InBossFight", "choso")
	s.advance(4)
	assert(punches(s) > 3, "did not fight: " .. s.status())
	s.remove(boss)
	s.advance(1)
	local since = now(s)
	s.advance(6)
	assert(punches(s, since) == 0, "punches the air: " .. s.status())
	s.tree.setAttr(s.world.character, "InBossFight", nil)
	s.advance(4)
	assert(s.status():find("Going to Choso", 1, true), s.status())
	clean(s)
end)

test("a new character without energy or moves keeps to one enemy of a group", function()
	local s = booted()
	s.attribute("Level", 1)
	s.attribute("MaxCursedEnergy", nil)
	s.attribute("CursedEnergy", nil)
	s.toggle("FarmAutoRaid", true)
	s.startRaid("pit")
	local foes = {}
	for i = 1, 4 do
		foes[i] = s.raidFoe("pit", Vector3.new(5 + i, 3, i))
	end
	local last, changes = nil, 0
	for i = 1, 100 do
		for k, foe in foes do -- they change places all the time
			s.tree.set(foe.root, "Position", s.position() + Vector3.new(5 + (i + k) % 4, 0, k - 2))
		end
		s.advance(0.1)
		local target = s.ctx().farm.engagedTarget
		changes += if target ~= last then 1 else 0
		last = target
	end
	assert(punches(s) > 10, "did not fight: " .. s.status())
	assert(charges(s) == 0, "charged an energy it does not have")
	assert(changes <= 2, "changed its target " .. changes .. " times")
	clean(s)
end)

print(string.format("combat-scenarios_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("combat-scenarios_spec failed", 0)
end
