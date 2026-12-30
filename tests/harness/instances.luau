-- The fake Instance tree: classes, properties, children, attributes, tags and signals.
-- A class lists only the members the bundle uses. Anything else raises
-- "X is not a valid member of Class" and is reported through Types.onUnknown.
local Types = require("./types")

local Vector3, Vector2, CFrame, Color3 = Types.Vector3, Types.Vector2, Types.CFrame, Types.Color3
local UDim, UDim2, Enum, Font = Types.UDim, Types.UDim2, Types.Enum, Types.Font
local typeofFake = Types.typeof

local Instances = {}

-- A property that may be nil, with the type it accepts.
local function optional(kind: string)
	return { optional = kind }
end
local INSTANCE = optional("Instance")

type ClassDef = { base: string?, props: { [string]: any }?, signals: { string }?, methods: { [string]: any }? }
local CLASSES: { [string]: ClassDef } = {}
Instances.CLASSES = CLASSES

function Instances.new(scheduler)
	local tree = {
		screen = Vector2.new(1920, 1080),
		onWrite = nil, -- function(inst, key, old, new): the bundle wrote a property or attribute
	}
	local data = {} -- [instance] = record; strong on purpose, so leaks stay visible
	local flat = {}
	local nextId = 0
	local tagged = {} -- [tag] = { [instance] = true }
	local tagSignals = {} -- [tag] = { added, removed }
	local parts = nil -- cached list of parts in the Workspace
	local root = nil

	local function members(class: string)
		if flat[class] then
			return flat[class]
		end
		local def = CLASSES[class]
		if not def then
			return Types.unknown("class " .. class, 3)
		end
		local out = { is = {}, kind = {}, value = {} }
		if def.base then
			local base = members(def.base)
			out = { is = table.clone(base.is), kind = table.clone(base.kind), value = table.clone(base.value) }
		end
		out.is[class] = true
		for name, value in def.props or {} do
			out.kind[name], out.value[name] = "prop", value
		end
		for _, name in def.signals or {} do
			out.kind[name], out.value[name] = "signal", true
		end
		for name, fn in def.methods or {} do
			out.kind[name], out.value[name] = "method", fn
		end
		flat[class] = out
		return out
	end

	local function rec(inst, where: string?)
		local d = type(inst) == "table" and data[inst]
		if not d then
			error((where or "harness") .. " expects an Instance, got " .. typeofFake(inst), 3)
		end
		return d
	end
	tree.data = rec

	local function isInstance(v)
		return type(v) == "table" and data[v] ~= nil
	end
	tree.isInstance = isInstance

	local function signalOf(d, name: string)
		local s = d.signals[name]
		if not s then
			s = scheduler.signal(d.class .. "." .. name)
			d.signals[name] = s
		end
		return s
	end
	-- Fires only what somebody listens to.
	local function fire(inst, name: string, ...)
		local s = rec(inst).signals[name]
		if s then
			scheduler.fire(s, ...)
		end
	end
	tree.fire = fire
	function tree.signal(inst, name: string)
		return signalOf(rec(inst), name)
	end

	local function fullName(inst): string
		local names = {}
		local at = inst
		while at and at ~= root do
			table.insert(names, 1, data[at].name)
			at = data[at].parent
		end
		return table.concat(names, ".")
	end
	tree.fullName = fullName

	local function under(inst, ancestor): boolean
		local at = data[inst].parent
		while at do
			if at == ancestor then
				return true
			end
			at = data[at].parent
		end
		return false
	end
	tree.under = under
	local function inGame(inst): boolean
		return inst == root or (root ~= nil and under(inst, root))
	end
	tree.inGame = inGame

	local function descendants(inst, out)
		out = out or {}
		for _, child in data[inst].children do
			table.insert(out, child)
			descendants(child, out)
		end
		return out
	end
	tree.descendants = descendants

	local function child(inst, name: string)
		for _, c in data[inst].children do
			if data[c].name == name then
				return c
			end
		end
		return nil
	end
	tree.child = child

	local function tagEvent(inst, entered: boolean)
		for tag in data[inst].tags do
			local s = tagSignals[tag]
			if s then
				scheduler.fire(if entered then s.added else s.removed, inst)
			end
		end
	end

	local function setParent(inst, parent)
		local d = data[inst]
		if d.parent == parent then
			return
		end
		if d.destroyed then
			error(string.format("The Parent property of %s is locked, current parent: NULL, new parent %s", d.name, parent and data[parent].name or "NULL"), 3)
		end
		if parent and (parent == inst or under(parent, inst)) then
			error("Attempt to set parent of " .. d.name .. " would result in circular reference", 3)
		end
		parts = nil
		local old = d.parent
		local family = descendants(inst, { inst })
		local wasIn = inGame(inst)
		if old then
			local at = old
			while at do
				for _, x in family do
					fire(at, "DescendantRemoving", x)
				end
				at = data[at].parent
			end
			table.remove(data[old].children, table.find(data[old].children, inst) :: number)
		end
		d.parent = parent
		if parent then
			table.insert(data[parent].children, inst)
		end
		local isIn = inGame(inst)
		if old then
			fire(old, "ChildRemoved", inst)
		end
		if wasIn and not isIn then
			for _, x in family do
				tagEvent(x, false)
			end
		end
		if parent then
			fire(parent, "ChildAdded", inst)
			local at = parent
			while at do
				for _, x in family do
					fire(at, "DescendantAdded", x)
				end
				at = data[at].parent
			end
		end
		if isIn and not wasIn then
			for _, x in family do
				tagEvent(x, true)
			end
		end
		for _, x in family do
			fire(x, "AncestryChanged", inst, parent)
		end
		fire(inst, "Prop:Parent")
	end

	local function destroy(inst)
		local d = data[inst]
		if d.destroyed then
			return
		end
		fire(inst, "Destroying")
		setParent(inst, nil)
		d.destroyed = true
		for _, c in table.clone(d.children) do
			destroy(c)
		end
		for _, s in d.signals do
			scheduler.disconnectAll(s)
		end
	end
	tree.destroy = destroy

	-- Properties ---------------------------------------------------------------
	local function isOptional(v)
		return type(v) == "table" and getmetatable(v) == nil and v.optional ~= nil
	end

	local function getProp(inst, key: string)
		local d = data[inst]
		if key == "Parent" then
			return d.parent
		elseif key == "Name" then
			return d.name
		elseif key == "ClassName" then
			return d.class
		end
		local value = d.props[key]
		if value ~= nil then
			return value
		end
		local default = d.members.value[key]
		if type(default) == "function" then
			return default(inst, tree)
		elseif isOptional(default) then
			return nil
		end
		return default
	end
	tree.get = getProp

	local function checkType(d, key: string, value)
		local default = d.members.value[key]
		if type(default) == "function" then
			error(string.format("Unable to assign property %s. Property is read only", key), 4)
		end
		local want = if isOptional(default) then default.optional else typeofFake(default)
		if value == nil and isOptional(default) then
			return nil
		end
		local got = typeofFake(value)
		if want == "string" and got == "number" then
			return tostring(value)
		end
		if got ~= want or (want == "EnumItem" and not isOptional(default) and value._type ~= default._type) then
			error(string.format("Unable to assign property %s. %s expected, got %s", key, want, got), 4)
		end
		return value
	end

	local function setProp(inst, key: string, value)
		local d = data[inst]
		if key == "Parent" then
			if value ~= nil and not isInstance(value) then
				error("Unable to assign property Parent. Instance expected, got " .. typeofFake(value), 3)
			end
			return setParent(inst, value)
		elseif key == "Name" then
			d.name = tostring(value)
			return fire(inst, "Prop:Name")
		end
		value = checkType(d, key, value)
		if key == "Position" and d.members.is.BasePart then
			key, value = "CFrame", getProp(inst, "CFrame").Rotation + value
		end
		local old = getProp(inst, key)
		d.props[key] = value
		if old ~= value then
			fire(inst, "Prop:" .. key)
			fire(inst, "Changed", key)
			if key == "CFrame" then
				fire(inst, "Prop:Position")
			elseif key == "Health" and d.members.is.Humanoid then
				fire(inst, "HealthChanged", value)
				if value <= 0 and old > 0 then
					fire(inst, "Died")
				end
			end
		end
	end
	tree.set = setProp

	function tree.attr(inst, name: string)
		return rec(inst).attrs[name]
	end
	function tree.setAttr(inst, name: string, value)
		local d = rec(inst)
		if d.attrs[name] ~= value then
			d.attrs[name] = value
			fire(inst, "Attr:" .. name)
			fire(inst, "AttributeChanged", name)
		end
	end

	-- Tags -----------------------------------------------------------------------
	function tree.tagSignal(tag: string, which: string)
		tagSignals[tag] = tagSignals[tag]
			or { added = scheduler.signal("Tag " .. tag .. " added"), removed = scheduler.signal("Tag " .. tag .. " removed") }
		return tagSignals[tag][which]
	end
	function tree.tag(inst, tag: string)
		rec(inst).tags[tag] = true
		tagged[tag] = tagged[tag] or {}
		tagged[tag][inst] = true
		if inGame(inst) and tagSignals[tag] then
			scheduler.fire(tagSignals[tag].added, inst)
		end
	end
	function tree.getTagged(tag: string)
		local out = {}
		for inst in tagged[tag] or {} do
			if inGame(inst) then
				table.insert(out, inst)
			end
		end
		table.sort(out, function(a, b)
			return data[a].id < data[b].id
		end)
		return out
	end

	-- The handle the bundle sees -----------------------------------------------------
	local mt = { __metatable = "Instance" }
	function mt.__index(inst, key)
		local d = data[inst]
		if type(key) ~= "string" then
			error("invalid argument #2 (string expected, got " .. typeofFake(key) .. ")", 2)
		end
		local kind = d.members.kind[key]
		if kind == "method" then
			return d.members.value[key]
		elseif kind == "signal" then
			return signalOf(d, key)
		elseif kind == "prop" then
			return getProp(inst, key)
		end
		local c = child(inst, key)
		if c then
			return c
		end
		local message = string.format('%s is not a valid member of %s "%s"', key, d.class, fullName(inst))
		Types.onUnknown(message)
		return error(message, 2)
	end
	function mt.__newindex(inst, key, value)
		local d = data[inst]
		if d.members.kind[key] ~= "prop" then
			local message = string.format('%s is not a valid member of %s "%s"', tostring(key), d.class, fullName(inst))
			Types.onUnknown(message)
			error(message, 2)
		end
		local old = getProp(inst, key)
		setProp(inst, key, value)
		if tree.onWrite then
			tree.onWrite(inst, key, old, getProp(inst, key))
		end
	end
	function mt.__tostring(inst)
		return data[inst].name
	end

	-- props: "@Name" sets an attribute, "#tag" = true adds a tag, "Parent" is applied last.
	function tree.make(class: string, props: { [string]: any }?, children: { any }?)
		nextId += 1
		local inst = setmetatable({}, mt)
		data[inst] = {
			id = nextId,
			class = class,
			name = class,
			members = members(class),
			props = {},
			attrs = {},
			tags = {},
			signals = {},
			children = {},
			parent = nil,
			destroyed = false,
		}
		for key, value in props or {} do
			local first = string.sub(key, 1, 1)
			if first == "@" then
				data[inst].attrs[string.sub(key, 2)] = value
			elseif first == "#" then
				tree.tag(inst, string.sub(key, 2))
			elseif key ~= "Parent" then
				if data[inst].members.kind[key] ~= "prop" then
					error("harness: " .. class .. " has no property " .. key, 2)
				end
				setProp(inst, key, value)
			end
		end
		for _, c in children or {} do
			setProp(c, "Parent", inst)
		end
		if props and props.Parent then
			setProp(inst, "Parent", props.Parent)
		end
		return inst
	end
	function tree.setRoot(game)
		root = game
	end
	function tree.isA(inst, class: string): boolean
		return data[inst].members.is[class] == true
	end

	-- Spatial queries: boxes only ------------------------------------------------------
	function tree.parts(workspace)
		if not parts then
			parts = {}
			for _, d in descendants(workspace) do
				if tree.isA(d, "BasePart") then
					table.insert(parts, d)
				end
			end
		end
		return parts
	end
	local function passes(part, params): boolean
		if params == nil then
			return true
		end
		if params.RespectCanCollide and not getProp(part, "CanCollide") then
			return false
		end
		local listed = false
		for _, f in params.FilterDescendantsInstances do
			if part == f or under(part, f) then
				listed = true
				break
			end
		end
		return listed == (params.FilterType == Enum.RaycastFilterType.Include)
	end
	tree.passes = passes

	function tree.raycast(workspace, origin, direction, params)
		local best, bestPart, bestNormal = math.huge, nil, nil
		for _, part in tree.parts(workspace) do
			if passes(part, params) and getProp(part, "CanQuery") then
				local cf = getProp(part, "CFrame")
				local o, dir = cf:PointToObjectSpace(origin), cf:VectorToObjectSpace(direction)
				local half = getProp(part, "Size") / 2
				local near, far, normal = -math.huge, math.huge, nil
				for _, axis in { "X", "Y", "Z" } do
					if math.abs(dir[axis]) < 1e-9 then
						if math.abs(o[axis]) > half[axis] then
							far = -math.huge
						end
					else
						local a = (-half[axis] - o[axis]) / dir[axis]
						local b = (half[axis] - o[axis]) / dir[axis]
						if math.min(a, b) > near then
							near = math.min(a, b)
							local sign = if dir[axis] > 0 then -1 else 1
							normal = Vector3.new(axis == "X" and sign or 0, axis == "Y" and sign or 0, axis == "Z" and sign or 0)
						end
						far = math.min(far, math.max(a, b))
					end
				end
				-- like Roblox, a ray that starts inside a part does not hit it
				if near <= far and near >= 0 and near <= 1 and near < best then
					best, bestPart, bestNormal = near, part, cf:VectorToWorldSpace(normal)
				end
			end
		end
		if not bestPart then
			return nil
		end
		return {
			Instance = bestPart,
			Position = origin + direction * best,
			Normal = bestNormal,
			Distance = direction.Magnitude * best,
			Material = Enum.Material.Plastic,
		}
	end

	function tree.partsInRadius(workspace, center, radius: number, params)
		local out = {}
		for _, part in tree.parts(workspace) do
			if passes(part, params) then
				local p = getProp(part, "CFrame"):PointToObjectSpace(center)
				local half = getProp(part, "Size") / 2
				local gap = Vector3.new(
					math.max(math.abs(p.X) - half.X, 0),
					math.max(math.abs(p.Y) - half.Y, 0),
					math.max(math.abs(p.Z) - half.Z, 0)
				)
				if gap.Magnitude <= radius then
					table.insert(out, part)
				end
			end
		end
		return out
	end

	-- Methods every instance has ---------------------------------------------------------
	local I = {}
	function I.GetAttribute(self, name)
		return rec(self, "GetAttribute").attrs[name]
	end
	function I.SetAttribute(self, name, value)
		local old = rec(self, "SetAttribute").attrs[name]
		tree.setAttr(self, name, value)
		if tree.onWrite then
			tree.onWrite(self, "@" .. name, old, value)
		end
	end
	function I.GetAttributes(self)
		return table.clone(rec(self, "GetAttributes").attrs)
	end
	function I.GetAttributeChangedSignal(self, name)
		return signalOf(rec(self), "Attr:" .. name)
	end
	function I.GetPropertyChangedSignal(self, name)
		local d = rec(self)
		if d.members.kind[name] ~= "prop" then
			Types.unknown(d.class .. "." .. tostring(name), 2)
		end
		return signalOf(d, "Prop:" .. name)
	end
	function I.FindFirstChild(self, name, recursive)
		local list = if recursive then descendants(self) else rec(self, "FindFirstChild").children
		for _, c in list do
			if data[c].name == name then
				return c
			end
		end
		return nil
	end
	function I.FindFirstChildOfClass(self, class)
		for _, c in rec(self, "FindFirstChildOfClass").children do
			if data[c].class == class then
				return c
			end
		end
		return nil
	end
	function I.FindFirstChildWhichIsA(self, class, recursive)
		for _, c in if recursive then descendants(self) else rec(self).children do
			if tree.isA(c, class) then
				return c
			end
		end
		return nil
	end
	function I.FindFirstAncestorOfClass(self, class)
		local at = rec(self).parent
		while at and data[at].class ~= class do
			at = data[at].parent
		end
		return at
	end
	function I.WaitForChild(self, name, timeout)
		local start = scheduler.now
		while true do
			local c = child(self, name)
			if c then
				return c
			end
			if timeout and scheduler.now - start >= timeout then
				return nil
			end
			scheduler.task.wait()
		end
	end
	function I.IsA(self, class)
		return rec(self, "IsA").members.is[class] == true
	end
	function I.GetChildren(self)
		return table.clone(rec(self, "GetChildren").children)
	end
	function I.GetDescendants(self)
		rec(self, "GetDescendants")
		return descendants(self)
	end
	function I.IsDescendantOf(self, ancestor)
		rec(self, "IsDescendantOf")
		return under(self, ancestor)
	end
	function I.GetFullName(self)
		rec(self, "GetFullName")
		return fullName(self)
	end
	function I.Destroy(self)
		rec(self, "Destroy")
		destroy(self)
	end
	function I.HasTag(self, tag)
		return rec(self, "HasTag").tags[tag] == true
	end
	CLASSES.Instance = {
		props = { Name = "", ClassName = "", Parent = INSTANCE },
		signals = { "ChildAdded", "ChildRemoved", "DescendantAdded", "DescendantRemoving", "AncestryChanged", "Changed", "AttributeChanged", "Destroying" },
		methods = I,
	}

	-- World classes --------------------------------------------------------------------------
	local function pivot(inst)
		if tree.isA(inst, "BasePart") then
			return getProp(inst, "CFrame")
		end
		local p = getProp(inst, "PrimaryPart") or I.FindFirstChildWhichIsA(inst, "BasePart", true)
		return if p then getProp(p, "CFrame") else CFrame.new(0, 0, 0)
	end
	CLASSES.Folder = { base = "Instance" }
	CLASSES.Configuration = { base = "Instance" }
	CLASSES.ModuleScript = { base = "Instance" }
	CLASSES.PVInstance = {
		base = "Instance",
		methods = {
			GetPivot = function(self)
				rec(self, "GetPivot")
				return pivot(self)
			end,
		},
	}
	CLASSES.Model = {
		base = "PVInstance",
		props = { PrimaryPart = INSTANCE },
		methods = {
			GetScale = function(_self)
				return 1
			end,
			GetBoundingBox = function(self)
				local low, high
				for _, d in descendants(self) do
					if tree.isA(d, "BasePart") then
						local p, half = getProp(d, "CFrame").Position, getProp(d, "Size") / 2
						local a, b = p - half, p + half
						low = if low then Vector3.new(math.min(low.X, a.X), math.min(low.Y, a.Y), math.min(low.Z, a.Z)) else a
						high = if high then Vector3.new(math.max(high.X, b.X), math.max(high.Y, b.Y), math.max(high.Z, b.Z)) else b
					end
				end
				if not low then
					return CFrame.new(0, 0, 0), Vector3.zero
				end
				return CFrame.new((low + high) / 2), high - low
			end,
		},
	}
	CLASSES.BasePart = {
		base = "PVInstance",
		props = {
			CFrame = CFrame.new(0, 0, 0),
			Position = Vector3.zero, -- read through the CFrame, see below
			Size = Vector3.new(4, 1, 2),
			CanCollide = true,
			CanQuery = true,
			CanTouch = true,
			Anchored = false,
			ReceiveAge = 0, -- 0: simulated here
			Transparency = 0,
			LocalTransparencyModifier = 0,
			CollisionGroup = "Default",
			Color = Color3.new(1, 1, 1),
			Material = Enum.Material.Plastic,
			AssemblyLinearVelocity = Vector3.zero,
			AssemblyAngularVelocity = Vector3.zero,
		},
	}
	CLASSES.Part = { base = "BasePart" }
	CLASSES.MeshPart = { base = "BasePart" }
	CLASSES.Attachment = {
		base = "Instance",
		props = {
			WorldPosition = function(inst)
				local p = data[inst].parent
				return if p and tree.isA(p, "BasePart") then getProp(p, "CFrame").Position else Vector3.zero
			end,
		},
	}
	CLASSES.Tool = { base = "Model", props = { Enabled = true }, signals = { "Activated", "Equipped", "Unequipped" } }
	CLASSES.Backpack = { base = "Instance" }
	CLASSES.Animator = {
		base = "Instance",
		signals = { "AnimationPlayed" },
		methods = {
			GetPlayingAnimationTracks = function(self)
				return table.clone(rec(self).tracks or {})
			end,
		},
	}
	CLASSES.Humanoid = {
		base = "Instance",
		props = {
			Health = 100,
			MaxHealth = 100,
			WalkSpeed = 16,
			MoveDirection = Vector3.zero,
			FloorMaterial = Enum.Material.Plastic,
			PlatformStand = false,
			AutoRotate = true,
			Sit = false,
			HipHeight = 2,
			DisplayName = "",
		},
		signals = { "HealthChanged", "Died", "StateChanged" },
		methods = {
			ChangeState = function(self, state)
				rec(self).state = state
			end,
			GetState = function(self)
				return rec(self).state or Enum.HumanoidStateType.Running
			end,
			EquipTool = function(self, tool)
				setParent(tool, rec(self).parent)
			end,
		},
	}
	CLASSES.ProximityPrompt = {
		base = "Instance",
		props = {
			Enabled = true,
			ActionText = "Interact",
			ObjectText = "",
			HoldDuration = 0,
			MaxActivationDistance = 10,
			RequiresLineOfSight = true,
			KeyboardKeyCode = Enum.KeyCode.E,
		},
		signals = { "Triggered", "PromptButtonHoldBegan", "PromptButtonHoldEnded" },
		methods = {
			InputHoldBegin = function(self)
				tree.onPrompt(self, "begin")
			end,
			InputHoldEnd = function(self)
				tree.onPrompt(self, "end")
			end,
		},
	}
	CLASSES.Highlight = {
		base = "Instance",
		props = {
			Adornee = INSTANCE,
			Enabled = true,
			FillColor = Color3.new(1, 0, 0),
			OutlineColor = Color3.new(1, 1, 1),
			FillTransparency = 0.5,
			OutlineTransparency = 0,
			DepthMode = Enum.HighlightDepthMode.AlwaysOnTop,
		},
	}
	CLASSES.HandleAdornment = {
		base = "Instance",
		props = {
			Adornee = INSTANCE,
			AlwaysOnTop = false,
			CFrame = CFrame.new(0, 0, 0),
			Color3 = Color3.new(1, 1, 1),
			Transparency = 0,
			Visible = true,
			ZIndex = -1,
		},
	}
	CLASSES.BoxHandleAdornment = { base = "HandleAdornment", props = { Size = Vector3.one } }
	CLASSES.CylinderHandleAdornment = { base = "HandleAdornment", props = { Height = 1, Radius = 1, InnerRadius = 0 } }
	CLASSES.LineHandleAdornment = { base = "HandleAdornment", props = { Length = 5, Thickness = 1 } }

	-- Remotes: what they answer is decided by the world.
	CLASSES.RemoteEvent = {
		base = "Instance",
		signals = { "OnClientEvent" },
		methods = {
			FireServer = function(self, ...)
				tree.onRemote(self, "FireServer", ...)
			end,
		},
	}
	CLASSES.RemoteFunction = {
		base = "Instance",
		methods = {
			InvokeServer = function(self, ...)
				return tree.onRemote(self, "InvokeServer", ...)
			end,
		},
	}
	CLASSES.BindableEvent = {
		base = "Instance",
		signals = { "Event" },
		methods = {
			Fire = function(self, ...)
				tree.onRemote(self, "Fire", ...)
				fire(self, "Event", ...)
			end,
		},
	}

	-- UI classes: sizes come from Size and the parent, layouts do not move anything ------------
	local function absoluteSize(inst)
		local p = data[inst].parent
		local size = if data[inst].members.is.GuiObject then getProp(inst, "Size") else nil
		if not size then
			return tree.screen
		end
		local base = if p and data[p].members.is.GuiBase2d then absoluteSize(p) else Vector2.zero
		return Vector2.new(base.X * size.X.Scale + size.X.Offset, base.Y * size.Y.Scale + size.Y.Offset)
	end
	local function absolutePosition(inst)
		local p = data[inst].parent
		if not data[inst].members.is.GuiObject or not p or not data[p].members.is.GuiBase2d then
			return Vector2.zero
		end
		local base, at, pos = absoluteSize(p), absolutePosition(p), getProp(inst, "Position")
		local size, anchor = absoluteSize(inst), getProp(inst, "AnchorPoint")
		return Vector2.new(
			at.X + base.X * pos.X.Scale + pos.X.Offset - anchor.X * size.X,
			at.Y + base.Y * pos.Y.Scale + pos.Y.Offset - anchor.Y * size.Y
		)
	end
	CLASSES.GuiBase2d = {
		base = "Instance",
		props = { AbsoluteSize = absoluteSize, AbsolutePosition = absolutePosition },
	}
	CLASSES.BillboardGui = { base = "GuiBase2d", props = { Enabled = true } }
	CLASSES.ScreenGui = {
		base = "GuiBase2d",
		props = {
			Enabled = true,
			ResetOnSpawn = true,
			IgnoreGuiInset = false,
			DisplayOrder = 0,
			ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
			ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		},
	}
	CLASSES.GuiObject = {
		base = "GuiBase2d",
		props = {
			Active = false,
			AnchorPoint = Vector2.zero,
			AutomaticSize = Enum.AutomaticSize.None,
			BackgroundColor3 = Color3.new(1, 1, 1),
			BackgroundTransparency = 0,
			BorderSizePixel = 1,
			ClipsDescendants = false,
			Interactable = true,
			LayoutOrder = 0,
			Position = UDim2.new(0, 0, 0, 0),
			Rotation = 0,
			Selectable = false,
			Size = UDim2.new(0, 0, 0, 0),
			Visible = true,
			ZIndex = 1,
		},
		signals = { "InputBegan", "InputChanged", "InputEnded", "MouseEnter", "MouseLeave" },
	}
	CLASSES.Frame = { base = "GuiObject" }
	CLASSES.ScrollingFrame = {
		base = "GuiObject",
		props = {
			CanvasPosition = Vector2.zero,
			CanvasSize = UDim2.new(0, 0, 2, 0),
			AutomaticCanvasSize = Enum.AutomaticSize.None,
			ScrollBarThickness = 12,
			ScrollingDirection = Enum.ScrollingDirection.XY,
			ScrollingEnabled = true,
			ScrollBarImageColor3 = Color3.new(1, 1, 1),
		},
	}
	local TEXT = {
		Text = "",
		TextSize = 8,
		TextColor3 = Color3.new(0, 0, 0),
		TextTransparency = 0,
		TextWrapped = false,
		TextTruncate = Enum.TextTruncate.None,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Center,
		Font = Enum.Font.SourceSans,
		FontFace = Font.new("rbxasset://fonts/families/SourceSansPro.json"),
		TextBounds = function(inst)
			return Vector2.new(#getProp(inst, "Text") * getProp(inst, "TextSize") * 0.5, getProp(inst, "TextSize"))
		end,
	}
	local IMAGE = {
		Image = "",
		ImageColor3 = Color3.new(1, 1, 1),
		ImageTransparency = 0,
		ImageRectOffset = Vector2.zero,
		ImageRectSize = Vector2.zero,
		ResampleMode = Enum.ResamplerMode.Default,
	}
	CLASSES.GuiButton = {
		base = "GuiObject",
		props = { AutoButtonColor = true, Modal = false },
		signals = { "MouseButton1Click", "MouseButton1Down", "MouseButton1Up", "Activated" },
	}
	CLASSES.TextLabel = { base = "GuiObject", props = TEXT }
	CLASSES.TextButton = { base = "GuiButton", props = TEXT }
	CLASSES.ImageLabel = { base = "GuiObject", props = IMAGE }
	local box = table.clone(TEXT)
	box.PlaceholderText = ""
	box.PlaceholderColor3 = Color3.new(0.7, 0.7, 0.7)
	box.ClearTextOnFocus = true
	CLASSES.TextBox = {
		base = "GuiObject",
		props = box,
		signals = { "Focused", "FocusLost" },
		methods = {
			ReleaseFocus = function(self)
				fire(self, "FocusLost", false)
			end,
			CaptureFocus = function(self)
				fire(self, "Focused")
			end,
		},
	}
	CLASSES.UICorner = { base = "Instance", props = { CornerRadius = UDim.new(0, 8) } }
	CLASSES.UIScale = { base = "Instance", props = { Scale = 1 } }
	CLASSES.UIStroke = {
		base = "Instance",
		props = {
			Color = Color3.new(0, 0, 0),
			Thickness = 1,
			Transparency = 0,
			Enabled = true,
			LineJoinMode = Enum.LineJoinMode.Round,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		},
	}
	CLASSES.UIPadding = {
		base = "Instance",
		props = {
			PaddingLeft = UDim.new(0, 0),
			PaddingRight = UDim.new(0, 0),
			PaddingTop = UDim.new(0, 0),
			PaddingBottom = UDim.new(0, 0),
		},
	}
	CLASSES.UIListLayout = {
		base = "Instance",
		props = {
			Padding = UDim.new(0, 0),
			SortOrder = Enum.SortOrder.Name,
			FillDirection = Enum.FillDirection.Vertical,
			HorizontalAlignment = Enum.HorizontalAlignment.Left,
			VerticalAlignment = Enum.VerticalAlignment.Top,
			Wraps = false,
			AbsoluteContentSize = function(_inst)
				return Vector2.zero
			end,
		},
	}

	-- Position is a view of CFrame.
	local plainGet = getProp
	local function getWithPosition(inst, key)
		if key == "Position" and data[inst].members.is.BasePart then
			return plainGet(inst, "CFrame").Position
		end
		return plainGet(inst, key)
	end
	getProp = getWithPosition
	tree.get = getProp
	return tree
end

return Instances
