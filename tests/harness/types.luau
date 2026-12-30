-- Roblox value types for the offline harness: vectors, CFrame, colours, UDim, Font, Enum.
-- Only what the bundle uses. An unknown member raises an error with its name and is
-- reported through Types.onUnknown, because the bundle's pcalls would hide the error.
local Types = {}

function Types.onUnknown(_what: string) end

function Types.unknown(what: string, level: number?): never
	Types.onUnknown(what)
	error("harness: unknown member " .. what, (level or 1) + 1)
end

local function kindOf(v)
	if type(v) ~= "table" then
		return nil
	end
	local mt = getmetatable(v)
	return if type(mt) == "string" then mt else nil
end

-- The fakes are tables that carry their Roblox type name as a locked metatable.
function Types.typeof(v)
	return kindOf(v) or typeof(v)
end

function Types.type(v)
	local kind = kindOf(v)
	if kind == nil then
		return type(v)
	end
	return if kind == "Vector3" then "vector" else "userdata"
end

local typeofFake = Types.typeof

local function expect(v, kind: string, where: string)
	if typeofFake(v) ~= kind then
		error(string.format("%s expects %s, got %s", where, kind, typeofFake(v)), 3)
	end
	return v
end

-- getters: computed members; methods: functions; ops: metamethods.
local function valueType(kind: string, getters, methods, ops)
	local mt = ops or {}
	mt.__metatable = kind
	mt.__index = function(self, key)
		local getter = getters[key]
		if getter then
			return getter(self)
		end
		local method = methods[key]
		if method then
			return method
		end
		return Types.unknown(kind .. "." .. tostring(key), 2)
	end
	mt.__newindex = function(_, key)
		error(string.format("%s.%s cannot be assigned", kind, tostring(key)), 2)
	end
	return mt
end

local function library(name: string, members)
	return setmetatable(members, {
		__index = function(_, key)
			return Types.unknown(name .. "." .. tostring(key), 2)
		end,
	})
end

local function num(v, where: string): number
	if v == nil then
		return 0
	end
	return tonumber(v) or error(where .. " expects numbers, got " .. typeofFake(v), 3)
end

-- Vector3 ------------------------------------------------------------------
local V3
local function v3(x: number, y: number, z: number)
	return setmetatable({ X = x, Y = y, Z = z }, V3)
end
local function dot3(a, b)
	return a.X * b.X + a.Y * b.Y + a.Z * b.Z
end
local function cross3(a, b)
	return v3(a.Y * b.Z - a.Z * b.Y, a.Z * b.X - a.X * b.Z, a.X * b.Y - a.Y * b.X)
end
local function mag3(a)
	return math.sqrt(dot3(a, a))
end
local function unit3(a)
	local m = mag3(a)
	return v3(a.X / m, a.Y / m, a.Z / m)
end
V3 = valueType("Vector3", { Magnitude = mag3, Unit = unit3 }, {
	Dot = function(a, b)
		return dot3(a, expect(b, "Vector3", "Vector3:Dot"))
	end,
	Cross = function(a, b)
		return cross3(a, expect(b, "Vector3", "Vector3:Cross"))
	end,
	Lerp = function(a, b, t)
		return v3(a.X + (b.X - a.X) * t, a.Y + (b.Y - a.Y) * t, a.Z + (b.Z - a.Z) * t)
	end,
}, {
	__add = function(a, b)
		expect(a, "Vector3", "+")
		expect(b, "Vector3", "+")
		return v3(a.X + b.X, a.Y + b.Y, a.Z + b.Z)
	end,
	__sub = function(a, b)
		expect(a, "Vector3", "-")
		expect(b, "Vector3", "-")
		return v3(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
	end,
	__mul = function(a, b)
		if type(a) == "number" then
			return v3(a * b.X, a * b.Y, a * b.Z)
		elseif type(b) == "number" then
			return v3(a.X * b, a.Y * b, a.Z * b)
		end
		expect(b, "Vector3", "*")
		return v3(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
	end,
	__div = function(a, b)
		if type(b) == "number" then
			return v3(a.X / b, a.Y / b, a.Z / b)
		end
		expect(b, "Vector3", "/")
		return v3(a.X / b.X, a.Y / b.Y, a.Z / b.Z)
	end,
	__unm = function(a)
		return v3(-a.X, -a.Y, -a.Z)
	end,
	__eq = function(a, b)
		return a.X == b.X and a.Y == b.Y and a.Z == b.Z
	end,
	__tostring = function(a)
		return string.format("%g, %g, %g", a.X, a.Y, a.Z)
	end,
})
Types.Vector3 = library("Vector3", {
	new = function(x, y, z)
		return v3(num(x, "Vector3.new"), num(y, "Vector3.new"), num(z, "Vector3.new"))
	end,
	zero = v3(0, 0, 0),
	one = v3(1, 1, 1),
	xAxis = v3(1, 0, 0),
	yAxis = v3(0, 1, 0),
	zAxis = v3(0, 0, 1),
})

-- Vector2 ------------------------------------------------------------------
local V2
local function v2(x: number, y: number)
	return setmetatable({ X = x, Y = y }, V2)
end
V2 = valueType("Vector2", {
	Magnitude = function(a)
		return math.sqrt(a.X * a.X + a.Y * a.Y)
	end,
	Unit = function(a)
		local m = math.sqrt(a.X * a.X + a.Y * a.Y)
		return v2(a.X / m, a.Y / m)
	end,
}, {}, {
	__add = function(a, b)
		return v2(a.X + expect(b, "Vector2", "+").X, a.Y + b.Y)
	end,
	__sub = function(a, b)
		return v2(a.X - expect(b, "Vector2", "-").X, a.Y - b.Y)
	end,
	__mul = function(a, b)
		if type(a) == "number" then
			return v2(a * b.X, a * b.Y)
		elseif type(b) == "number" then
			return v2(a.X * b, a.Y * b)
		end
		return v2(a.X * b.X, a.Y * b.Y)
	end,
	__div = function(a, b)
		if type(b) == "number" then
			return v2(a.X / b, a.Y / b)
		end
		return v2(a.X / b.X, a.Y / b.Y)
	end,
	__eq = function(a, b)
		return a.X == b.X and a.Y == b.Y
	end,
	__tostring = function(a)
		return string.format("%g, %g", a.X, a.Y)
	end,
})
Types.Vector2 = library("Vector2", {
	new = function(x, y)
		return v2(num(x, "Vector2.new"), num(y, "Vector2.new"))
	end,
	zero = v2(0, 0),
	one = v2(1, 1),
})

-- CFrame: position plus the three axis columns ------------------------------
local CF
local function cf(p, r, u, b)
	return setmetatable({ X = p.X, Y = p.Y, Z = p.Z, Position = p, RightVector = r, UpVector = u, _back = b }, CF)
end
local AXIS_X, AXIS_Y, AXIS_Z, ORIGIN = v3(1, 0, 0), v3(0, 1, 0), v3(0, 0, 1), v3(0, 0, 0)
local function turn(c, v)
	return c.RightVector * v.X + c.UpVector * v.Y + c._back * v.Z
end
local function unturn(c, v)
	return v3(dot3(c.RightVector, v), dot3(c.UpVector, v), dot3(c._back, v))
end
local function inverse(c)
	local r, u, b = c.RightVector, c.UpVector, c._back
	return cf(-unturn(c, c.Position), v3(r.X, u.X, b.X), v3(r.Y, u.Y, b.Y), v3(r.Z, u.Z, b.Z))
end
local function mul(a, b)
	return cf(a.Position + turn(a, b.Position), turn(a, b.RightVector), turn(a, b.UpVector), turn(a, b._back))
end
local function lookAt(at, target, up)
	expect(at, "Vector3", "CFrame.lookAt")
	expect(target, "Vector3", "CFrame.lookAt")
	local d = target - at
	if mag3(d) < 1e-9 then
		return cf(at, AXIS_X, AXIS_Y, AXIS_Z)
	end
	local look = unit3(d)
	local side = cross3(look, up or AXIS_Y)
	if mag3(side) < 1e-6 then
		side = cross3(look, AXIS_Z)
	end
	local right = unit3(side)
	return cf(at, right, cross3(right, look), -look)
end
CF = valueType("CFrame", {
	LookVector = function(c)
		return -c._back
	end,
	Rotation = function(c)
		return cf(ORIGIN, c.RightVector, c.UpVector, c._back)
	end,
}, {
	Inverse = inverse,
	-- Close to the engine's for small turns: the axes are blended and made square again
	Lerp = function(c, goal, t)
		expect(goal, "CFrame", "CFrame:Lerp")
		local at = c.Position + (goal.Position - c.Position) * t
		local look = -(c._back + (goal._back - c._back) * t)
		if mag3(look) < 1e-6 then -- opposite ways, half done
			look = c.RightVector
		end
		return lookAt(at, at + look, c.UpVector + (goal.UpVector - c.UpVector) * t)
	end,
	PointToWorldSpace = function(c, v)
		return c.Position + turn(c, expect(v, "Vector3", "CFrame:PointToWorldSpace"))
	end,
	PointToObjectSpace = function(c, v)
		return unturn(c, expect(v, "Vector3", "CFrame:PointToObjectSpace") - c.Position)
	end,
	VectorToWorldSpace = function(c, v)
		return turn(c, expect(v, "Vector3", "CFrame:VectorToWorldSpace"))
	end,
	VectorToObjectSpace = function(c, v)
		return unturn(c, expect(v, "Vector3", "CFrame:VectorToObjectSpace"))
	end,
	ToObjectSpace = function(c, other)
		return mul(inverse(c), expect(other, "CFrame", "CFrame:ToObjectSpace"))
	end,
	ToWorldSpace = function(c, other)
		return mul(c, expect(other, "CFrame", "CFrame:ToWorldSpace"))
	end,
}, {
	__mul = function(a, b)
		expect(a, "CFrame", "*")
		if typeofFake(b) == "Vector3" then
			return a.Position + turn(a, b)
		end
		return mul(a, expect(b, "CFrame", "*"))
	end,
	__add = function(a, b)
		return cf(a.Position + b, a.RightVector, a.UpVector, a._back)
	end,
	__sub = function(a, b)
		return cf(a.Position - b, a.RightVector, a.UpVector, a._back)
	end,
	__eq = function(a, b)
		return a.Position == b.Position
			and a.RightVector == b.RightVector
			and a.UpVector == b.UpVector
			and a._back == b._back
	end,
	__tostring = function(a)
		return tostring(a.Position)
	end,
})
local function rotX(t)
	return cf(ORIGIN, AXIS_X, v3(0, math.cos(t), math.sin(t)), v3(0, -math.sin(t), math.cos(t)))
end
local function rotY(t)
	return cf(ORIGIN, v3(math.cos(t), 0, -math.sin(t)), AXIS_Y, v3(math.sin(t), 0, math.cos(t)))
end
local function rotZ(t)
	return cf(ORIGIN, v3(math.cos(t), math.sin(t), 0), v3(-math.sin(t), math.cos(t), 0), AXIS_Z)
end
Types.CFrame = library("CFrame", {
	new = function(a, b, c, ...)
		if select("#", ...) > 0 then
			return Types.unknown("CFrame.new with more than 3 arguments", 2)
		end
		if typeofFake(a) == "Vector3" then
			if b ~= nil then
				return lookAt(a, b)
			end
			return cf(a, AXIS_X, AXIS_Y, AXIS_Z)
		end
		return cf(
			v3(num(a, "CFrame.new"), num(b, "CFrame.new"), num(c, "CFrame.new")),
			AXIS_X,
			AXIS_Y,
			AXIS_Z
		)
	end,
	lookAt = lookAt,
	Angles = function(x, y, z)
		return mul(mul(rotX(x), rotY(y)), rotZ(z))
	end,
	identity = cf(ORIGIN, AXIS_X, AXIS_Y, AXIS_Z),
})

-- Colours, UDim, fonts -------------------------------------------------------
local C3
local function c3(r, g, b)
	return setmetatable({ R = r, G = g, B = b }, C3)
end
C3 = valueType("Color3", {}, {
	Lerp = function(a, b, t)
		return c3(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
	end,
}, {
	__eq = function(a, b)
		return a.R == b.R and a.G == b.G and a.B == b.B
	end,
	__tostring = function(a)
		return string.format("%g, %g, %g", a.R, a.G, a.B)
	end,
})
Types.Color3 = library("Color3", {
	new = function(r, g, b)
		return c3(num(r, "Color3.new"), num(g, "Color3.new"), num(b, "Color3.new"))
	end,
	fromHex = function(hex)
		local n = tonumber((string.gsub(hex, "#", "")), 16) or error("Color3.fromHex expects a colour, got " .. tostring(hex), 2)
		return c3(math.floor(n / 65536) / 255, math.floor(n / 256) % 256 / 255, n % 256 / 255)
	end,
	fromRGB = function(r, g, b)
		return c3(num(r, "Color3.fromRGB") / 255, num(g, "Color3.fromRGB") / 255, num(b, "Color3.fromRGB") / 255)
	end,
})

local UD = valueType("UDim", {}, {}, {
	__eq = function(a, b)
		return a.Scale == b.Scale and a.Offset == b.Offset
	end,
	__tostring = function(a)
		return string.format("%g, %g", a.Scale, a.Offset)
	end,
})
local function udim(scale, offset)
	return setmetatable({ Scale = num(scale, "UDim.new"), Offset = num(offset, "UDim.new") }, UD)
end
Types.UDim = library("UDim", { new = udim })

local UD2 = valueType("UDim2", {}, {}, {
	__eq = function(a, b)
		return a.X == b.X and a.Y == b.Y
	end,
	__tostring = function(a)
		return string.format("{%s}, {%s}", tostring(a.X), tostring(a.Y))
	end,
})
local function udim2(xs, xo, ys, yo)
	return setmetatable({ X = udim(xs, xo), Y = udim(ys, yo) }, UD2)
end
Types.UDim2 = library("UDim2", {
	new = function(a, b, c, d)
		if typeofFake(a) == "UDim" then
			return udim2(a.Scale, a.Offset, b.Scale, b.Offset)
		end
		return udim2(a, b, c, d)
	end,
	fromOffset = function(x, y)
		return udim2(0, x, 0, y)
	end,
	fromScale = function(x, y)
		return udim2(x, 0, y, 0)
	end,
})

-- Enum: only the items listed here exist ---------------------------------------
local ENUM_ITEM = valueType("EnumItem", {}, {}, {
	__tostring = function(item)
		return string.format("Enum.%s.%s", item._type, item.Name)
	end,
})
local enums = {}
local function enum(name: string, items)
	local out = {}
	for key, value in items do
		if type(key) == "number" and type(value) == "string" then
			out[value] = setmetatable({ Name = value, Value = key - 1, _type = name }, ENUM_ITEM)
		else
			out[key] = setmetatable({ Name = key, Value = value, _type = name }, ENUM_ITEM)
		end
	end
	enums[name] = library("Enum." .. name, out)
end
-- Numbers below are Roblox's own for KeyCode (SDL key numbers); the bundle reads KeyCode.Value.
-- For the other enums the number is only a list position and nothing may depend on it.
local keys = {
	Unknown = 0, Backspace = 8, Tab = 9, Return = 13, Escape = 27, Space = 32,
	Zero = 48, One = 49, Two = 50, Three = 51, Four = 52, Five = 53, Six = 54, Seven = 55, Eight = 56, Nine = 57,
	Delete = 127, Insert = 277, Home = 278, End = 279, PageUp = 280, PageDown = 281,
	RightShift = 303, LeftShift = 304, RightControl = 305, LeftControl = 306, RightAlt = 307, LeftAlt = 308,
}
for i = 0, 25 do
	keys[string.char(65 + i)] = 97 + i
end
for i = 1, 12 do
	keys["F" .. i] = 281 + i
end
enum("KeyCode", keys)
enum("UserInputType", { "MouseButton1", "MouseButton2", "MouseButton3", "MouseWheel", "MouseMovement", "Touch", "Keyboard", "None" })
enum("UserInputState", { "Begin", "Change", "End", "Cancel", "None" })
enum("MouseBehavior", { "Default", "LockCenter", "LockCurrentPosition" })
enum("Font", { "Gotham", "GothamMedium", "GothamBold", "SourceSans", "Unknown" })
enum("FontWeight", { "Regular", "Medium", "SemiBold", "Bold" })
enum("FontStyle", { "Normal", "Italic" })
enum("AutomaticSize", { "None", "X", "Y", "XY" })
enum("SortOrder", { "Name", "Custom", "LayoutOrder" })
enum("TextXAlignment", { "Left", "Right", "Center" })
enum("TextYAlignment", { "Top", "Center", "Bottom" })
enum("TextTruncate", { "None", "AtEnd" })
enum("FillDirection", { "Horizontal", "Vertical" })
enum("HorizontalAlignment", { "Center", "Left", "Right" })
enum("VerticalAlignment", { "Center", "Top", "Bottom" })
enum("ZIndexBehavior", { "Global", "Sibling" })
enum("ScreenInsets", { "None", "DeviceSafeInsets", "CoreUISafeInsets" })
enum("ScrollingDirection", { "X", "Y", "XY" })
enum("LineJoinMode", { "Round", "Bevel", "Miter" })
enum("ApplyStrokeMode", { "Contextual", "Border" })
enum("ResamplerMode", { "Default", "Pixelated" })
enum("ThumbnailType", { "HeadShot" })
enum("ThumbnailSize", { "Size100x100" })
enum("HighlightDepthMode", { "AlwaysOnTop", "Occluded" })
enum("RaycastFilterType", { "Exclude", "Include" })
enum("Material", { "Plastic", "Air" })
enum("CameraType", { "Fixed", "Custom", "Scriptable" })
enum("PathStatus", { "Success", "NoPath" })
enum("HumanoidStateType", { "Running", "Jumping", "Dead", "GettingUp", "Freefall", "Physics" })
enum("AnimationPriority", { "Idle", "Movement", "Action", "Action2", "Action3", "Action4", "Core" })
enum("TeleportResult", { "Success", "Failure", "GameNotFound", "GameEnded", "GameFull", "Unauthorized", "Flooded", "IsTeleporting" })
enum("TeleportState", { "RequestedFromServer", "Started", "WaitingForServer", "Failed", "InProgress" })
Types.Enum = library("Enum", enums)

local FONT = valueType("Font", {}, {}, {})
Types.Font = library("Font", {
	new = function(family, weight, style)
		return setmetatable({
			Family = family,
			Weight = weight or enums.FontWeight.Regular,
			Style = style or enums.FontStyle.Normal,
		}, FONT)
	end,
})

-- Query parameters: plain writable records with a fixed set of fields ----------------
local function record(kind: string, defaults)
	local mt = {
		__metatable = kind,
		__index = function(_, key)
			return Types.unknown(kind .. "." .. tostring(key), 2)
		end,
		__newindex = function(_, key)
			Types.unknown(kind .. "." .. tostring(key), 2)
		end,
	}
	return function()
		return setmetatable(defaults(), mt)
	end
end
local function queryDefaults()
	return {
		FilterDescendantsInstances = {},
		FilterType = enums.RaycastFilterType.Exclude,
		RespectCanCollide = false,
		CollisionGroup = "Default",
	}
end
Types.RaycastParams = library("RaycastParams", {
	new = record("RaycastParams", function()
		local r = queryDefaults()
		r.IgnoreWater = false
		function r:AddToFilter(instances)
			local list = table.clone(self.FilterDescendantsInstances)
			for _, instance in if type(instances) == "table" then instances else { instances } do
				table.insert(list, instance)
			end
			self.FilterDescendantsInstances = list
		end
		return r
	end),
})
Types.OverlapParams = library("OverlapParams", {
	new = record("OverlapParams", function()
		local r = queryDefaults()
		r.MaxParts = 0
		return r
	end),
})

Types.TweenInfo = library("TweenInfo", {
	new = function(time)
		return { Time = time or 1 }
	end,
})

Types.valueType = valueType
Types.library = library
return Types
