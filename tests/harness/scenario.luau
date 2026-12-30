-- Boots the bundle in a fake world and plays situations on it.
-- A passing scenario shows that our logic does what we meant with the inputs written here. It is
-- never evidence of what the real game does: positions, health and server answers are scripted.
--
--   local Scenario = require("./harness/scenario")
--   local s = Scenario.boot({ seed = 7 })
--   local foe = s.enemy({ at = Vector3.new(40, 3, 0) })
--   s.toggle("FarmEnabled", true)
--   s.advance(10)
--   print(s.position(), s.called("VirtualKeys"), s.status())
local Types = require("./types")
local World = require("./world")
local Facts = require("./facts")

local Vector3, CFrame = Types.Vector3, Types.CFrame

local Scenario = { Vector3 = Vector3, CFrame = CFrame, Enum = Types.Enum, Facts = Facts, newStore = World.newStore }

local packed, source = pcall(require, "./bundle_source")
if not packed then
	error("tests/harness/bundle_source.luau is missing: run build/build.sh, then tests/harness/pack.sh\n" .. tostring(source), 0)
end
Scenario.sourceBytes = #source
local bundle, compileError = loadstring(source, "=calamity")
if not bundle then
	error("the bundle does not compile: " .. tostring(compileError), 0)
end

local lines
local function sourceLine(n: number): string
	lines = lines or string.split(source, "\n")
	return string.match(lines[n] or "?", "^%s*(.-)%s*$") :: string
end

-- Values the bundle can change on things it did not create, read before it runs.
local function snapshotModules(world)
	local seen, out = {}, {}
	local function walk(path, t)
		if seen[t] or type(t) ~= "table" then
			return
		end
		seen[t] = true
		for key, value in next, t do
			local at = path .. "." .. tostring(key)
			table.insert(out, { path = at, t = t, key = key, value = value })
			if type(value) == "table" and (getmetatable(value) == nil or type(getmetatable(value)) == "table") then
				walk(at, value)
			end
		end
	end
	for _, entry in world.modules do
		if type(entry.value) == "table" then
			walk(entry.path, entry.value)
		end
	end
	return out
end

-- opts: see World.new, plus settle = seconds to run after the boot (default 3).
function Scenario.boot(opts)
	opts = opts or {}
	local world = World.new(opts)
	local tree, sched = world.tree, world.sched
	local s = { world = world, tree = tree, seed = world.seed, store = world.store }
	local modulesBefore = snapshotModules(world)
	local connectedBefore = {}
	for inst in sched.conns do
		connectedBefore[inst] = true
	end

	setfenv(bundle, world.env)
	s.advance = world.advance
	-- Runs the script (again), as pressing Execute does.
	function s.execute()
		sched.spawn(coroutine.create(bundle))
		world.advance(opts.settle or 3)
	end
	s.execute()

	-- The interface --------------------------------------------------------------------
	function s.ctx()
		return world.store.genv.__FluffyCalamityCtx
	end
	-- nil when the whole script started, else what is missing
	function s.bootProblem(): string?
		if #sched.errors > 0 then
			return sched.errors[1].message .. "\n" .. sched.errors[1].trace
		end
		for _, line in world.output do
			if string.find(line, "failed", 1, true) then
				return line
			end
		end
		if world.store.globals.__ClientUIErr then
			return tostring(world.store.globals.__ClientUIErr)
		end
		local ctx = s.ctx()
		if not ctx then
			return "no calamity context"
		elseif not ctx.UIReady then
			return "the window did not open"
		end
		return nil
	end
	-- Every switch of the settings, and one name per thing the farm can do: those choose a goal and press Start,
	-- or Pause when that goal is the chosen one.
	local FARMS = {
		FarmEnabled = "custom",
		FarmAutoBoss = "boss",
		FarmAutoRaid = "raid",
		FarmAutoPhoneJobs = "job",
		FarmReroll = "reroll",
		FarmAutoClanQuests = "custom", -- side quests only
	}
	function s.toggles(): { string }
		local out = {}
		for id in FARMS do
			table.insert(out, id)
		end
		for _, entry in s.ctx().window.ctx.model.settings.entries do
			if entry.type == "toggle" then
				table.insert(out, entry.id)
			end
		end
		table.sort(out)
		return out
	end
	function s.toggle(id: string, on: boolean)
		local ctx = s.ctx()
		local goal = FARMS[id]
		if not goal then
			s.option(id, on)
			return
		end
		sched.spawn(coroutine.create(function()
			if on then
				local own = ctx.window.ctx.model.byId.FarmQueueOn.default
				ctx.store:set("FarmQueueOn", if id == "FarmAutoClanQuests" then { "quests" } else own)
				ctx.store:set("FarmGoal", goal)
				ctx.status:press("goal-changed")
				ctx.status:press("start")
			elseif ctx.store:get("FarmGoal") == goal then
				ctx.status:press("pause")
			end
		end))
	end
	-- a set is given as a list of keys
	function s.option(id: string, value)
		local store = s.ctx().store
		sched.spawn(coroutine.create(function()
			local _, problem = store:set(id, value)
			if problem then
				error("harness: " .. id .. ": " .. problem)
			end
		end))
	end

	-- The window ------------------------------------------------------------------------
	local function each(at, fn)
		for _, inst in at:GetChildren() do
			if not inst:IsA("GuiObject") or tree.get(inst, "Visible") then
				fn(inst)
				each(inst, fn)
			end
		end
	end
	-- what is on screen with that name, or with that text, inside `at` (default: the window)
	function s.find(want: { name: string?, text: string? }, at)
		local found
		each(at or tree.child(world.hui, "kyubi"), function(inst)
			local fits = (not want.name or tree.get(inst, "Name") == want.name)
				and (not want.text or ((inst:IsA("TextLabel") or inst:IsA("TextButton")) and tree.get(inst, "Text") == want.text))
			if fits and not found then
				found = inst
			end
		end)
		return found
	end
	function s.click(inst)
		tree.fire(inst or error("harness: nothing to click", 2), "Activated")
		world.advance(0.2)
	end

	-- the unload the hub itself offers; waits for the loops that end on their own
	function s.unload(reason: string?)
		local unload = world.store.genv.KyubiHubUnload
		if unload then
			sched.spawn(coroutine.create(function()
				unload(reason or "test")
			end))
		end
		world.advance(1)
	end

	-- What happened ------------------------------------------------------------------------
	function s.position()
		return tree.get(world.root, "Position")
	end
	function s.status(): string
		local ctx = s.ctx()
		return tostring(ctx and ctx.Automation and ctx.Automation.status)
	end
	-- calls to a remote or to VirtualKeys, EntityPacket.Input, executor...; first = wanted first argument
	function s.called(name: string, first, since: number?)
		local out = {}
		for _, call in world.calls do
			if call.name == name and (first == nil or call.args[1] == first) and call.t >= (since or 0) then
				table.insert(out, call)
			end
		end
		return out
	end

	-- The other side ------------------------------------------------------------------------
	-- { name, at, health, boss = true, attrs, tags }: a cursed spirit by default
	function s.enemy(o)
		local attrs = { Faction = "Curse" }
		for key, value in o.attrs or {} do
			attrs[key] = value
		end
		local tags = table.clone(o.tags or {})
		if o.boss then
			table.insert(tags, "Boss")
			attrs.Boss = true
		end
		local model, root = world.rig(o.name or "Harness Curse", o.at, o.health or (if o.boss then Facts.BossHealth else Facts.EnemyHealth), attrs, tags)
		tree.set(root, "ReceiveAge", if o.owned then 0 else 0.03) -- the server simulates it, unless owned
		tree.set(model, "Parent", world.entities)
		return { model = model, root = root, humanoid = tree.child(model, "Humanoid") }
	end
	function s.hurt(foe, health: number)
		tree.set(foe.humanoid, "Health", health)
		if health <= 0 then
			tree.setAttr(foe.model, "Died", true)
			tree.fire(foe.humanoid, "Died")
		end
	end
	function s.remove(foe)
		tree.destroy(foe.model)
	end
	-- server to client: s.fromServer("MissionEvent", { Kind = "Call" })
	function s.fromServer(remote: string, ...)
		tree.fire(tree.child(world.remotes, remote), "OnClientEvent", ...)
	end
	-- a VisualPacket event, as the game's own effects announce attacks
	function s.visual(...)
		for _, node in world.visualNodes() do
			sched.spawn(coroutine.create(node.Fn), ...)
		end
	end
	function s.attribute(name: string, value)
		tree.setAttr(world.player, name, value)
	end

	function s.die()
		tree.setAttr(world.character, "Died", true)
		tree.set(world.humanoid, "Health", 0)
		tree.fire(world.humanoid, "Died")
	end
	function s.respawn(at)
		local old = world.character
		tree.fire(world.player, "CharacterRemoving", old)
		tree.set(world.player, "Character", nil)
		tree.destroy(old)
		return world.spawnCharacter(at)
	end

	-- The ring that starts a raid; startRaid() is the server letting us in.
	function s.raidRing(id: string)
		return tree.make("Part", {
			Name = id,
			Anchored = true,
			CanCollide = false,
			Size = Vector3.new(12, 1, 12),
			CFrame = CFrame.new(Facts.raids[id].ring),
			["@Raid"] = id,
			["#RaidZone"] = true,
			Parent = world.folder(world.workspace, "Map.Setup.RaidZones"),
		})
	end
	function s.raidState(attrs)
		local live = tree.child(world.replicated, "RaidLive") or tree.make("Folder", { Name = "RaidLive", Parent = world.replicated })
		for key, value in attrs do
			tree.setAttr(live, key, value)
		end
	end
	function s.startRaid(id: string)
		local center, half = Facts.RaidArena.center, Facts.RaidArena.half
		local arena = tree.make("Model", { Name = "RaidArena", ["@HalfX"] = half, ["@HalfZ"] = half }, {
			tree.make("Folder", { Name = "Markers" }, {
				tree.make("Part", { Name = "Middle", Anchored = true, CanCollide = false, CFrame = CFrame.new(center + Vector3.new(0, 3, 0)) }),
			}),
			tree.make("Part", { Name = "Floor", Anchored = true, Size = Vector3.new(half * 2, 2, half * 2), CFrame = CFrame.new(center - Vector3.new(0, 1, 0)) }),
		})
		tree.set(arena, "Parent", world.workspace)
		s.raidState({ State = "fight", Wave = 1, Of = Facts.raids[id].of })
		tree.set(world.root, "CFrame", CFrame.new(center + Vector3.new(0, 3, 0)))
		tree.setAttr(world.player, "InRaid", id)
		return center
	end
	function s.raidFoe(id: string, offset, o)
		o = table.clone(o or {})
		o.at = Facts.RaidArena.center + offset
		o.attrs = table.clone(o.attrs or {})
		o.attrs.RaidFoe = id
		return s.enemy(o)
	end
	function s.endRaid(state: string)
		s.raidState({ State = state })
		world.advance(1)
		tree.setAttr(world.player, "InRaid", nil)
		local arena = tree.child(world.workspace, "RaidArena")
		if arena then
			tree.destroy(arena)
		end
		tree.set(world.root, "CFrame", CFrame.new(Facts.Spawn))
	end

	-- A phone job already under way. pins: { { kind = "curse", at = Vector3, name } }.
	-- The job id and place are the harness's own, not game content.
	function s.startJob(pins, at)
		local base = at or Vector3.new(-3000, 3, 3000)
		local kit = world.folder(world.workspace, "Locations.HarnessPlace.MissionKit")
		for _, name in { "Doors", "Spots", "BossSpots", "Areas" } do
			world.folder(kit, name)
		end
		world.data.jobs.harness_job = { Id = "harness_job", Name = "Harness job", Place = { Path = { "Locations", "HarnessPlace" }, Kit = "MissionKit" }, Stages = { { Name = "Harness stage" } } }
		tree.set(world.root, "CFrame", CFrame.new(base))
		tree.setAttr(world.player, "MissionWith", tree.get(world.player, "UserId"))
		s.jobPins(pins)
		local list = world.data.markers.list
		s.fromServer("MissionEvent", { Kind = "Arrive", Id = "harness_job", Place = "HarnessPlace", Stage = 1, List = {}, Pins = list })
		return kit, base
	end
	function s.jobPins(pins)
		local targets, list = {}, {}
		for _, pin in pins do
			table.insert(targets, { own = true, kind = pin.kind, name = pin.name or pin.kind, at = pin.at })
			table.insert(list, { Kind = pin.kind, Name = pin.name or pin.kind, At = pin.at, Model = pin.model })
		end
		world.data.markers = { on = true, quiet = false, job = "harness_job", stage = 1, phase = "work", targets = targets, list = list }
	end
	function s.endJob()
		s.fromServer("MissionEvent", { Kind = "Complete" })
		world.data.markers = { on = false, quiet = false, targets = {} }
		tree.setAttr(world.player, "MissionWith", nil)
		s.fromServer("MissionEvent", { Kind = "Home" })
	end

	-- What the bundle left behind. Call after unload().
	function s.leftovers(): { string }
		local out = {}
		local function add(...)
			table.insert(out, string.format(...))
		end
		for conn, where in sched.conns do
			if not connectedBefore[conn] and string.sub(where, 1, 4) == "dist" then
				add("connection: %s", where)
			end
		end
		for _, thread in sched.liveThreads() do
			local line = tonumber(string.match(thread.at, ":(%d+)$"))
			add("thread: started %s, waits at %s: %s", thread.start, thread.at, if line then sourceLine(line) else "?")
		end
		for inst, where in world.made do
			if tree.inGame(inst) then
				local parent = tree.get(inst, "Parent")
				if not world.made[parent] then -- the top one is enough
					add("instance: %s made at %s", tree.fullName(inst), where)
				end
			end
		end
		for _, node in world.visualNodes() do
			add("VisualPacket listener: %s", debug.info(node.Fn, "s") .. ":" .. debug.info(node.Fn, "l"))
		end
		for inst, keys in world.writes do
			if tree.inGame(inst) then
				for key, first in keys do
					local now
					if string.sub(key, 1, 1) == "@" then
						now = tree.attr(inst, string.sub(key, 2))
					else
						now = tree.get(inst, key)
					end
					-- moving the character is what the script does; there is nothing to put back
					local moved = key == "CFrame" or key == "Position" or key == "AssemblyLinearVelocity" or key == "AssemblyAngularVelocity"
					if now ~= first.value and not moved then
						add("property: %s.%s is %s, was %s", tree.fullName(inst), key, tostring(now), tostring(first.value))
					end
				end
			end
		end
		for _, m in modulesBefore do
			if m.t[m.key] ~= m.value then
				add("game module: %s is %s, was %s", m.path, tostring(m.t[m.key]), tostring(m.value))
			end
		end
		for name, down in world.keys do
			if down then
				add("key held: %s", name)
			end
		end
		if not world.rendering then
			add("3D rendering is off")
		end
		table.sort(out)
		return out
	end

	return s
end

return Scenario
