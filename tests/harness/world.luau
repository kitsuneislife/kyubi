-- The fake Roblox the whole bundle runs in: services, globals, executor functions, remotes,
-- clock, and the record of everything the bundle did. Scenarios on this world test our logic,
-- not the real game: no physics, no replication, no server rules beyond what a spec scripts.
--
-- How the bundle is loaded: the plain luau CLI cannot read files and its require() sandboxes a
-- module and wants a return value, which dist/calamity.luau does not have. So pack.sh turns the
-- built file into a string module, loadstring() compiles it, and setfenv() gives it these globals.
local Types = require("./types")
local Scheduler = require("./scheduler")
local Instances = require("./instances")
local Json = require("./json")
local Facts = require("./facts")

local Vector3, Vector2, CFrame, Color3, Enum = Types.Vector3, Types.Vector2, Types.CFrame, Types.Color3, Types.Enum

local World = {}
World.FRAME = 1 / 60

-- Executor globals the bundle asks about that this fake executor does not have.
local ABSENT = {}
for _, name in
	{
		"syn", "fluxus", "http", "http_request", "Clipboard", "toclipboard", "set_clipboard", "queueonteleport",
		"clear_teleport_queue", "clearteleportqueue",
		"get_signal_cons", "getconnections", "firesignal", "hookmetamethod", "hookfunction", "getrawmetatable", "setreadonly",
		"make_writeable", "sethiddenproperty", "setsimulationradius", "getexecutorname", "iscclosure", "islclosure",
		"syn_context_set", "protect_gui", "getsynasset", "set_thread_identity", "get_thread_identity", "setidentity", "getidentity", "setthreadcontext", "set_thread_context", "getcustomasset", "fireclickdetector", "firetouchinterest",
	}
do
	ABSENT[name] = true
end

-- What survives a second execution in the same client: getgenv(), _G, shared and the files.
function World.newStore()
	return { genv = {}, globals = {}, shared = {}, files = {}, folders = {}, queued = {} }
end

local function defineServices(world, tree, sched, opts)
	local C = Instances.CLASSES
	local record = world.record
	C.DataModel = {
		base = "Instance",
		props = { PlaceId = 0, GameId = 0, PlaceVersion = 0, JobId = "" },
		signals = { "Loaded" },
		methods = {
			GetService = function(_self, name)
				return world.services[name] or Types.unknown("service " .. tostring(name), 2)
			end,
			IsLoaded = function(_self)
				return true
			end,
			HttpGet = function(_self, url)
				return world.request("HttpGet", url)
			end,
		},
	}
	C.Workspace = {
		base = "Model",
		props = { CurrentCamera = { optional = "Instance" }, Gravity = 196.2, StreamingEnabled = true },
		methods = {
			Raycast = function(self, origin, direction, params)
				return tree.raycast(self, origin, direction, params)
			end,
			GetPartBoundsInRadius = function(self, center, radius, params)
				return tree.partsInRadius(self, center, radius, params)
			end,
			GetServerTimeNow = function(_self)
				return world.unix()
			end,
		},
	}
	C.Camera = {
		base = "PVInstance",
		props = {
			CFrame = CFrame.new(0, 10, 20),
			ViewportSize = Vector2.new(1920, 1080),
			CameraType = Enum.CameraType.Custom,
			CameraSubject = { optional = "Instance" },
			FieldOfView = 70,
		},
		methods = {
			-- 70 degree pinhole camera; good enough to know what is in front
			WorldToViewportPoint = function(self, at)
				local p = tree.get(self, "CFrame"):PointToObjectSpace(at)
				local depth = -p.Z
				local scale = 540 / (math.tan(math.rad(35)) * math.max(depth, 0.01))
				local x, y = 960 + p.X * scale, 540 - p.Y * scale
				return Vector3.new(x, y, depth), depth > 0 and x >= 0 and x <= 1920 and y >= 0 and y <= 1080
			end,
		},
	}
	C.Players = {
		base = "Instance",
		props = { LocalPlayer = { optional = "Instance" } },
		signals = { "PlayerAdded", "PlayerRemoving" },
		methods = {
			GetPlayers = function(self)
				return table.clone(tree.data(self).children)
			end,
			GetPlayerFromCharacter = function(self, model)
				for _, p in tree.data(self).children do
					if model ~= nil and tree.get(p, "Character") == model then
						return p
					end
				end
				return nil
			end,
			GetPlayerByUserId = function(self, id)
				for _, p in tree.data(self).children do
					if tree.get(p, "UserId") == id then
						return p
					end
				end
				return nil
			end,
			GetUserThumbnailAsync = function(_self, id)
				return "rbxthumb://type=AvatarHeadShot&id=" .. tostring(id), true
			end,
		},
	}
	C.Player = {
		base = "Instance",
		props = { UserId = 0, DisplayName = "", Character = { optional = "Instance" }, Team = { optional = "Instance" } },
		signals = { "CharacterAdded", "CharacterRemoving", "Idled", "OnTeleport", "Chatted" },
		methods = {
			GetRankInGroup = function(self, _group)
				return tree.data(self).rank or 0
			end,
			IsInGroup = function(self, _group)
				return (tree.data(self).rank or 0) > 0
			end,
			GetNetworkPing = function(_self)
				return world.ping / 1000
			end,
			RequestStreamAroundAsync = function(_self, at)
				record("Player", "RequestStreamAroundAsync", at)
			end,
		},
	}
	C.PlayerGui = { base = "Instance" }
	C.PlayerScripts = { base = "Instance" }
	C.LocalScript = { base = "Instance" }
	C.CoreGui = { base = "Instance" }
	C.ReplicatedStorage = { base = "Instance" }
	C.AnimationTrack = {
		base = "Instance",
		props = {
			Animation = { optional = "Instance" },
			IsPlaying = true,
			Length = 1,
			Looped = false,
			Priority = Enum.AnimationPriority.Action,
			Speed = 1,
			TimePosition = 0,
			WeightCurrent = 1,
			WeightTarget = 1,
		},
		signals = { "DidLoop", "Stopped", "Ended" },
	}
	C.Animation = { base = "Instance", props = { AnimationId = "" } }
	C.UserInputService = {
		base = "Instance",
		props = {
			MouseBehavior = Enum.MouseBehavior.Default,
			MouseIconEnabled = true,
			TouchEnabled = opts.touch == true,
			MouseEnabled = not opts.touch,
			KeyboardEnabled = not opts.touch,
			GamepadEnabled = false,
		},
		signals = { "InputBegan", "InputEnded", "InputChanged", "WindowFocusReleased", "WindowFocused" },
		methods = {
			IsKeyDown = function(_self, key)
				return world.keys[key.Name] == true
			end,
			IsMouseButtonPressed = function(_self, button)
				return world.keys[button.Name] == true
			end,
			GetFocusedTextBox = function(_self)
				return nil
			end,
			GetMouseLocation = function(_self)
				return Vector2.new(960, 540)
			end,
		},
	}
	C.GuiService = { base = "Instance", props = { SelectedObject = { optional = "Instance" } } }
	-- A tween is over as soon as it plays.
	C.TweenService = {
		base = "Instance",
		methods = {
			Create = function(_self, inst, _info, goal)
				return {
					Play = function(_tween)
						for name, value in goal do
							inst[name] = value
						end
					end,
				}
			end,
		},
	}
	C.RunService = {
		base = "Instance",
		signals = { "Heartbeat", "RenderStepped", "Stepped", "PreSimulation", "PostSimulation", "PreRender" },
		methods = {
			Set3dRenderingEnabled = function(_self, on)
				world.rendering = on
				record("RunService", "Set3dRenderingEnabled", on)
			end,
			IsStudio = function(_self)
				return false
			end,
		},
	}
	C.CollectionService = {
		base = "Instance",
		methods = {
			GetTagged = function(_self, tag)
				return tree.getTagged(tag)
			end,
			HasTag = function(_self, inst, tag)
				return tree.data(inst).tags[tag] == true
			end,
			GetInstanceAddedSignal = function(_self, tag)
				return tree.tagSignal(tag, "added")
			end,
			GetInstanceRemovedSignal = function(_self, tag)
				return tree.tagSignal(tag, "removed")
			end,
		},
	}
	C.HttpService = {
		base = "Instance",
		methods = {
			JSONEncode = function(_self, value)
				return Json.encode(value)
			end,
			JSONDecode = function(_self, text)
				return Json.decode(text)
			end,
		},
	}
	C.StarterGui = {
		base = "Instance",
		methods = {
			SetCore = function(_self, name, value)
				record("StarterGui", "SetCore", name, value)
			end,
		},
	}
	local function recorded(class: string, names: { string })
		local methods = {}
		for _, name in names do
			methods[name] = function(_self, ...)
				record(class, name, ...)
			end
		end
		C[class] = { base = "Instance", methods = methods }
	end
	recorded("VirtualUser", { "CaptureController", "ClickButton2", "KeyDown", "KeyUp", "SetKeyDown", "SetKeyUp", "Button1Down", "Button1Up", "Button2Down", "Button2Up" })
	recorded("VirtualInputManager", { "SendKeyEvent", "SendMouseButtonEvent", "SendMouseMoveEvent" })
	recorded("TeleportService", { "Teleport", "TeleportToPlaceInstance" })
	C.TeleportService.signals = { "TeleportInitFailed" }
	C.Stats = { base = "Instance" }
	C.StatsItem = {
		base = "Instance",
		methods = {
			GetValue = function(_self)
				return world.ping
			end,
		},
	}
	C.MarketplaceService = {
		base = "Instance",
		methods = {
			GetProductInfo = function(_self, _id)
				return { Name = "Calamity" }
			end,
		},
	}
	C.Lighting = {
		base = "Instance",
		props = {
			GlobalShadows = true,
			Brightness = 2,
			ClockTime = 14,
			ExposureCompensation = 0,
			Ambient = Color3.new(0.3, 0.3, 0.3),
			OutdoorAmbient = Color3.new(0.5, 0.5, 0.5),
			FogStart = 0,
			FogEnd = 1000,
		},
	}
	C.Atmosphere = { base = "Instance", props = { Density = 0.3, Haze = 1, Glare = 0.5 } }
	C.Terrain = { base = "Instance" }
	C.Clouds = { base = "Instance", props = { Enabled = true, Cover = 0.5, Density = 0.5 } }
	C.PostEffect = { base = "Instance", props = { Enabled = true } }
	C.BlurEffect = { base = "PostEffect", props = { Size = 10 } }
	C.ColorCorrectionEffect = { base = "PostEffect" }
	C.PathfindingService = {
		base = "Instance",
		methods = {
			CreatePath = function(_self, _options)
				return tree.make("Path")
			end,
		},
	}
	-- a straight line in 8-stud steps
	C.Path = {
		base = "Instance",
		props = { Status = Enum.PathStatus.NoPath },
		methods = {
			ComputeAsync = function(self, from, to)
				local points = {}
				local n = math.max(1, math.ceil((to - from).Magnitude / 8))
				for i = 0, n do
					table.insert(points, { Position = from:Lerp(to, i / n), Action = "Walk", Label = "" })
				end
				tree.data(self).points = points
				tree.set(self, "Status", Enum.PathStatus.Success)
			end,
			GetWaypoints = function(self)
				return table.clone(tree.data(self).points or {})
			end,
		},
	}
	C.ProximityPromptService = { base = "Instance", signals = { "PromptShown", "PromptHidden" } }
	local _ = sched
end

-- opts: seed; store (World.newStore, reused to re-execute); without = { "Titan.Raids", ... } paths below
-- ReplicatedStorage or "Workspace.x" to leave out; broken = { ["Titan.Raids"] = true } modules that
-- throw; screen = Vector2 and touch = true for a phone; remotes = "refuse" | "silent" | "error" for every remote; frame = seconds per frame.
function World.new(opts)
	opts = opts or {}
	local store = opts.store or World.newStore()
	local sched = Scheduler.new()
	local tree = Instances.new(sched)
	local world = {
		tree = tree,
		sched = sched,
		store = store,
		seed = opts.seed or 1,
		frame = opts.frame or World.FRAME,
		ping = 60,
		keys = {},
		services = {},
		calls = {}, -- { t, name, method, args }: everything sent to the game or the executor
		http = {}, -- { t, method, url }
		unknown = {}, -- [what] = first site
		swallowed = {}, -- [message] = times: errors the bundle caught with pcall
		warnings = {},
		output = {},
		path = {}, -- { t, at }: every place the bundle put our character
		writes = {}, -- [inst] = { [key] = value before the bundle's first write }
		made = {}, -- [inst] = site: created by the bundle
		answers = {}, -- [remote] = function(...) or "refuse" | "silent" | "error"
		remoteMode = opts.remotes,
		data = Facts.data(),
		fps = nil,
		rendering = true,
	}
	math.randomseed(world.seed)

	Types.onUnknown = function(what)
		world.unknown[what] = world.unknown[what] or Scheduler.site()
	end
	function world.unix()
		return 1767052800 + sched.now
	end
	function world.record(name, method, ...)
		table.insert(world.calls, { t = sched.now, name = name, method = method, args = table.pack(...) })
	end
	-- Only the Roblox server list is answered; any other address is recorded and refused.
	function world.request(method, url)
		table.insert(world.http, { t = sched.now, method = method, url = url })
		if string.find(url, "^https://games%.roblox%.com/v1/games/%d+/servers/Public") then
			return Json.encode({ data = { { id = "other-server", playing = 3, maxPlayers = 20 } } })
		end
		error("harness: no answer scripted for " .. tostring(url), 2)
	end

	tree.onRemote = function(self, method, ...)
		local name = tree.get(self, "Name")
		world.record(name, method, ...)
		if method == "Fire" then
			return nil
		end
		local answer = world.answers[name] or world.remoteMode
		if type(answer) == "function" then
			return answer(...)
		elseif answer == "error" then
			error("harness: remote " .. name .. " failed", 2)
		elseif method == "InvokeServer" then
			if answer == "silent" then
				return sched.park()
			end
			return if answer == "refuse" then false else nil
		end
		return nil
	end
	local function trigger(prompt)
		world.record("Prompt " .. tree.get(prompt, "Name"), "Triggered", prompt)
		tree.fire(prompt, "Triggered", world.player)
		if world.onPrompt then
			world.onPrompt(prompt)
		end
	end
	local holding = {}
	tree.onPrompt = function(prompt, phase)
		if phase == "begin" then
			holding[prompt] = sched.now
		elseif holding[prompt] then
			local held = sched.now - holding[prompt]
			holding[prompt] = nil
			if held >= tree.get(prompt, "HoldDuration") then
				trigger(prompt)
			end
		end
	end
	tree.onWrite = function(inst, key, old, _new)
		if inst == world.root and (key == "CFrame" or key == "Position") then
			table.insert(world.path, { t = sched.now, at = tree.get(inst, "Position") })
		end
		if world.made[inst] then
			return
		end
		local seen = world.writes[inst]
		if not seen then
			seen = {}
			world.writes[inst] = seen
		end
		if seen[key] == nil then
			seen[key] = { value = old }
		end
	end

	tree.screen = opts.screen or tree.screen
	defineServices(world, tree, sched, opts)

	-- The place ------------------------------------------------------------------
	local make = tree.make
	local function service(name, props)
		local s = make(name, props)
		tree.set(s, "Name", name)
		world.services[name] = s
		return s
	end
	local game = make("DataModel", {
		Name = "Game",
		PlaceId = opts.placeId or Facts.PlaceId,
		GameId = Facts.GameId,
		PlaceVersion = Facts.PlaceVersion,
		JobId = "harness-job",
	})
	tree.setRoot(game)
	world.game = game
	for _, name in
		{
			"Workspace", "ReplicatedStorage", "Players", "UserInputService", "GuiService", "TweenService", "RunService", "CollectionService", "HttpService",
			"StarterGui", "VirtualUser", "VirtualInputManager", "TeleportService", "Stats", "MarketplaceService", "CoreGui",
			"Lighting", "PathfindingService", "ProximityPromptService",
		}
	do
		tree.set(service(name), "Parent", game)
	end
	local workspace, replicated = world.services.Workspace, world.services.ReplicatedStorage
	world.workspace, world.replicated = workspace, replicated
	make("Atmosphere", { Parent = world.services.Lighting })
	make("Terrain", { Parent = workspace }, { make("Clouds", {}) })
	make("BlurEffect", { Name = "Blur", Parent = world.services.Lighting })
	make("Folder", { Name = "Network", Parent = world.services.Stats }, {
		make("Folder", { Name = "ServerStatsItem" }, { make("StatsItem", { Name = "Data Ping" }) }),
	})

	-- Creates the folders of a dotted path and returns the last one.
	local function folder(parent, path: string)
		for _, name in string.split(path, ".") do
			parent = tree.child(parent, name) or make("Folder", { Name = name, Parent = parent })
		end
		return parent
	end
	world.folder = folder
	for _, name in Facts.worldFolders do
		folder(workspace, "World." .. name)
	end
	folder(workspace, "Map.Setup")
	folder(workspace, "Locations")
	world.entities = folder(workspace, "World.Entities")
	make("Part", {
		Name = "Ground",
		Anchored = true,
		Size = Vector3.new(20000, 10, 20000),
		CFrame = CFrame.new(0, -5, 0),
		Parent = tree.child(workspace, "Map"),
	})
	tree.set(workspace, "CurrentCamera", make("Camera", { Parent = workspace }))

	local modules = {}
	for path, value in Facts.modules(world) do
		local at = string.split(path, ".")
		local name = table.remove(at) :: string
		local parent = folder(replicated, table.concat(at, "."))
		local existing = tree.child(parent, name)
		if existing then -- a folder made for a child module: Titan.Kaisen.Clans
			error("harness: " .. path .. " exists already")
		end
		local inst = make("ModuleScript", { Name = name, Parent = parent })
		modules[inst] = { value = value, path = path }
		world.modules = modules
		if type(value) == "table" and getmetatable(value) == nil then
			Types.library(path, value)
		end
	end
	local remotes = folder(replicated, "Titan.Remotes")
	world.remotes = remotes
	for _, name in Facts.remoteEvents do
		make("RemoteEvent", { Name = name, Parent = remotes })
	end
	for _, name in Facts.remoteFunctions do
		make("RemoteFunction", { Name = name, Parent = remotes })
	end

	local player = make("Player", { Name = "HarnessPlayer", DisplayName = "Harness Player", UserId = 1 })
	world.player = player
	for name, value in Facts.playerAttributes do
		tree.setAttr(player, name, value)
	end
	make("PlayerGui", { Name = "PlayerGui", Parent = player })
	make("Backpack", { Name = "Backpack", Parent = player })
	make("Folder", { Name = "Inventory", Parent = player })
	make("PlayerScripts", { Name = "PlayerScripts", Parent = player }, {
		make("LocalScript", { Name = "Missions" }, { make("BindableEvent", { Name = "CallAction" }) }),
		make("LocalScript", { Name = "CursedMenu" }, { make("BindableEvent", { Name = "Shrine" }) }),
	})
	tree.set(player, "Parent", world.services.Players)
	tree.set(world.services.Players, "LocalPlayer", player)

	-- A Model with the parts the bundle looks for. attrs: attributes; tags: list.
	function world.rig(name: string, at, health: number, attrs, tags)
		local model = make("Model", { Name = name })
		for key, value in attrs or {} do
			tree.setAttr(model, key, value)
		end
		local root = make("Part", { Name = "HumanoidRootPart", Size = Vector3.new(2, 2, 1), CFrame = CFrame.new(at), Parent = model })
		make("Part", { Name = "Torso", Size = Vector3.new(2, 2, 1), CFrame = CFrame.new(at), Parent = model })
		make("Part", { Name = "Head", Size = Vector3.new(1, 1, 1), CFrame = CFrame.new(at + Vector3.new(0, 1.5, 0)), Parent = model })
		tree.set(model, "PrimaryPart", root)
		make("Humanoid", { Name = "Humanoid", MaxHealth = health, Health = health, Parent = model }, { make("Animator", { Name = "Animator" }) })
		for _, tag in tags or {} do
			tree.tag(model, tag)
		end
		return model, root
	end
	function world.spawnCharacter(at)
		local model, root = world.rig("HarnessPlayer", at or Facts.Spawn, 100, {})
		world.character, world.root, world.humanoid = model, root, tree.child(model, "Humanoid")
		tree.set(model, "Parent", world.entities)
		tree.set(player, "Character", model)
		tree.fire(player, "CharacterAdded", model)
		return model
	end
	world.spawnCharacter()

	for _, path in opts.without or {} do
		local parent, last = replicated, nil
		if string.sub(path, 1, 10) == "Workspace." then
			parent, path = workspace, string.sub(path, 11)
		end
		for _, name in string.split(path, ".") do
			parent = tree.child(parent, name) or error("harness: nothing to leave out at " .. path)
			last = parent
		end
		tree.destroy(last)
	end

	-- Globals ----------------------------------------------------------------------
	local ticks, tickAt = 0, 0
	local function clock()
		if tickAt ~= sched.now then
			ticks, tickAt = 0, sched.now
		end
		ticks += 1
		return sched.now + ticks * 1e-6
	end
	world.clock = clock
	local G = store.genv
	local files = store.files
	local function readfile(path)
		return files[path] or error("file does not exist: " .. tostring(path), 2)
	end
	local executor = {
		getgenv = function()
			return G
		end,
		gethui = function()
			return world.hui
		end,
		getthreadidentity = function()
			return 8
		end,
		setthreadidentity = function(_level) end,
		readfile = readfile,
		writefile = function(path, text)
			files[path] = text
		end,
		appendfile = function(path, text)
			files[path] = (files[path] or "") .. text
		end,
		isfile = function(path)
			return files[path] ~= nil
		end,
		delfile = function(path)
			files[path] = nil
		end,
		makefolder = function(path)
			store.folders[path] = true
		end,
		isfolder = function(path)
			return store.folders[path] == true
		end,
		delfolder = function(path)
			store.folders[path] = nil
		end,
		listfiles = function(dir)
			local out = {}
			for path in files do
				if dir == "" and not string.find(path, "/", 1, true) or dir ~= "" and string.sub(path, 1, #dir + 1) == dir .. "/" then
					table.insert(out, path)
				end
			end
			return out
		end,
		queue_on_teleport = function(code)
			table.insert(store.queued, code)
		end,
		setfpscap = function(n)
			world.fps = n
		end,
		identifyexecutor = function()
			return "Harness", "1"
		end,
		cloneref = function(x)
			return x
		end,
		newcclosure = function(fn)
			return fn
		end,
		request = function(options)
			return world.request("request", options.Url)
		end,
		setclipboard = function(text)
			world.record("executor", "setclipboard", text)
		end,
		fireproximityprompt = function(prompt)
			trigger(prompt)
		end,
		isnetworkowner = function(part)
			return tree.get(part, "ReceiveAge") == 0
		end,
		keypress = function(code)
			world.record("executor", "keypress", code)
		end,
		keyrelease = function(code)
			world.record("executor", "keyrelease", code)
		end,
	}
	for name, fn in executor do
		if G[name] == nil then
			G[name] = fn
		end
	end
	-- a second run in the same client: point the executor functions at this world
	for name, fn in executor do
		if store.executor and G[name] == store.executor[name] then
			G[name] = fn
		end
	end
	store.executor = executor
	world.hui = make("Folder", { Name = "HiddenUI", Parent = world.services.CoreGui })

	local function text(...)
		local out = {}
		for i = 1, select("#", ...) do
			out[i] = tostring((select(i, ...)))
		end
		return table.concat(out, " ")
	end
	local env = {
		game = game,
		workspace = workspace,
		Vector3 = Types.Vector3,
		Vector2 = Types.Vector2,
		CFrame = Types.CFrame,
		Color3 = Types.Color3,
		UDim = Types.UDim,
		UDim2 = Types.UDim2,
		Enum = Types.Enum,
		Font = Types.Font,
		TweenInfo = Types.TweenInfo,
		RaycastParams = Types.RaycastParams,
		OverlapParams = Types.OverlapParams,
		type = Types.type,
		typeof = Types.typeof,
		task = sched.task,
		_G = store.globals,
		shared = store.shared,
		os = Types.library("os", {
			clock = clock,
			time = function(t)
				return if t then os.time(t) else math.floor(world.unix())
			end,
			date = function(format, t)
				return os.date(format, t or math.floor(world.unix()))
			end,
		}),
		tick = world.unix,
		time = function()
			return sched.now
		end,
		warn = function(...)
			table.insert(world.warnings, text(...))
		end,
		print = function(...)
			table.insert(world.output, text(...))
		end,
		Instance = Types.library("Instance", {
			new = function(class, parent)
				local inst = make(class)
				world.made[inst] = Scheduler.site()
				if parent then
					tree.set(inst, "Parent", parent)
				end
				return inst
			end,
		}),
		Random = Types.library("Random", {
			new = function(_seed)
				return Types.library("Random object", {
					NextNumber = function(_self, low, high)
						return (low or 0) + math.random() * ((high or 1) - (low or 0))
					end,
					NextInteger = function(_self, low, high)
						return math.random(low, high)
					end,
				})
			end,
		}),
		require = function(inst)
			local entry = modules[inst]
			if not entry then
				local what = "module " .. (if tree.isInstance(inst) then tree.fullName(inst) else tostring(inst))
				return Types.unknown(what, 2)
			end
			if opts.broken and opts.broken[entry.path] then
				error("harness: module " .. entry.path .. " failed to load", 2)
			end
			return entry.value
		end,
	}
	for _, name in
		{
			"assert", "error", "getmetatable", "ipairs", "next", "pairs", "pcall", "rawequal", "rawget", "rawlen", "rawset",
			"select", "setmetatable", "tonumber", "tostring", "unpack", "xpcall", "math", "string", "table", "coroutine",
			"debug", "utf8", "bit32", "buffer",
		}
	do
		env[name] = getfenv()[name]
	end
	-- The bundle guards much of its work with pcall; keep what it swallowed, for whoever debugs a scenario.
	local function noted(ok, ...)
		if not ok then
			local message = tostring((...))
			world.swallowed[message] = (world.swallowed[message] or 0) + 1
		end
		return ok, ...
	end
	env.pcall = function(fn, ...)
		return noted(pcall(fn, ...))
	end
	env.xpcall = function(fn, handler, ...)
		return noted(xpcall(fn, handler, ...))
	end
	setmetatable(env, {
		__index = function(_, name)
			local value = G[name]
			if value == nil and not ABSENT[name] then
				Types.onUnknown("global " .. tostring(name))
				error("harness: unknown global " .. tostring(name), 2)
			end
			return value
		end,
	})
	world.env = env

	-- Time ---------------------------------------------------------------------------
	local run = world.services.RunService
	function world.step()
		local dt = world.frame
		sched.now += dt
		tree.fire(run, "PreRender", dt)
		tree.fire(run, "RenderStepped", dt)
		tree.fire(run, "Stepped", sched.now, dt)
		tree.fire(run, "PreSimulation", dt)
		sched.runDue()
		tree.fire(run, "PostSimulation", dt)
		tree.fire(run, "Heartbeat", dt)
		sched.flush()
	end
	-- Runs until the time is over or each(world) returns true. Returns whether it stopped early.
	function world.advance(seconds: number, each)
		local stop = sched.now + seconds
		while sched.now < stop - 1e-9 do
			world.step()
			if each and each(world) then
				return true
			end
		end
		return false
	end
	return world
end

return World
