--!strict
-- Follows one mouse button or finger. The move connection exists only while something is held.
local UserInputService = game:GetService("UserInputService")

local Make = require("./make")
local Scope = require("../core/scope")

type Move = (position: Vector3) -> ()

local function isPress(input: InputObject): boolean
	return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
end

-- A finger keeps its InputObject; the mouse sends a new one for each kind of event.
local function isSame(input: InputObject, other: InputObject, mouseType: Enum.UserInputType): boolean
	return other == input
		or (input.UserInputType == Enum.UserInputType.MouseButton1 and other.UserInputType == mouseType)
end

-- begin(position) returns move(position), and optionally done().
return function(scope: Scope.Scope, handle: any, begin: (position: Vector3) -> (Move, (() -> ())?))
	local held: Scope.Scope? -- while a button or finger is down
	local finish: (() -> ())?

	local function stop()
		if held then
			held:clean()
			held = nil
			if finish then
				finish()
			end
		end
	end

	Make.on(scope, handle.InputBegan, function(input: InputObject)
		if held or not isPress(input) then
			return
		end
		local press = scope:child("drag")
		held = press
		local move: Move
		move, finish = begin(input.Position)
		Make.on(press, UserInputService.InputChanged, function(change: InputObject)
			if isSame(input, change, Enum.UserInputType.MouseMovement) then
				move(change.Position)
			end
		end)
		Make.on(press, UserInputService.InputEnded, function(ended: InputObject)
			if isSame(input, ended, Enum.UserInputType.MouseButton1) then
				stop()
			end
		end)
	end)
	scope:add(stop)
end
