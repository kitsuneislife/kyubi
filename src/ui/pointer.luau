--!strict
--[[
	Gives the player a mouse while the window is open, and gives it back after.
	Calamity locks the mouse in combat and hides the cursor. A visible Modal button makes Roblox
	free the lock, so no arrow is drawn and nothing runs per frame.
]]
local UserInputService = game:GetService("UserInputService")

local Make = require("./make")
local Scope = require("../core/scope")

return function(scope: Scope.Scope, windowFrame: any): { take: () -> (), release: () -> () }
	Make.new("TextButton", {
		Name = "FreeMouse",
		Modal = true,
		Text = "",
		BackgroundTransparency = 1,
		Selectable = false,
		Size = UDim2.fromOffset(1, 1),
		Parent = windowFrame,
	})

	local watch: Scope.Scope?
	local wanted = true
	local pointer = {}

	function pointer.take()
		if watch or not UserInputService.MouseEnabled then
			return
		end
		watch = scope:child("pointer")
		wanted = UserInputService.MouseIconEnabled
		Make.on(watch :: any, UserInputService:GetPropertyChangedSignal("MouseIconEnabled"), function()
			if not UserInputService.MouseIconEnabled then
				wanted = false -- the game's latest wish, restored on release
				UserInputService.MouseIconEnabled = true
			end
		end)
		UserInputService.MouseIconEnabled = true
	end

	function pointer.release()
		if watch then
			watch:clean()
			watch = nil
			UserInputService.MouseIconEnabled = wanted
		end
	end

	return pointer
end
