--!strict
-- Every key the window listens to, in one connection. Nothing fires while the player types.
local UserInputService = game:GetService("UserInputService")

local Format = require("./format")
local Make = require("./make")
local Model = require("./model")
local Schema = require("../core/settings-schema")

type Actions = { cancel: () -> (), find: () -> (), hide: () -> (), main: () -> () }

local function fire(ctx: any, actions: Actions, setting: Model.Row)
	if setting.id == "UiHideKey" then
		actions.hide()
	elseif setting.id == "UiPauseKey" then
		actions.main()
	else
		local toggle = ctx.model.keyOf[setting.id]
		if toggle then
			ctx:request(toggle, not ctx:get(toggle))
		end
	end
end

-- Returns capture(id, done): the next key becomes that setting's key. Escape leaves it as it was,
-- Backspace clears it, and a key that already does something is refused with the reason.
return function(ctx: any, actions: Actions): (string, () -> ()) -> ()
	local capturing: ((KeyCode: Enum.KeyCode) -> ())?

	Make.on(ctx.scope, UserInputService.InputBegan, function(input: InputObject, handled: boolean)
		if input.UserInputType ~= Enum.UserInputType.Keyboard then
			return
		end
		local code = input.KeyCode
		if capturing then
			local fn = capturing
			capturing = nil
			fn(code)
		elseif code == Enum.KeyCode.Escape then
			actions.cancel()
		elseif handled or UserInputService:GetFocusedTextBox() then
			return
		elseif code == Enum.KeyCode.F and UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then
			actions.find()
		else
			for _, setting in ctx.model.rows do
				if setting.type == "key" and ctx:get(setting.id) == code.Name then
					fire(ctx, actions, setting)
					return
				end
			end
		end
	end)

	return function(id: string, done: () -> ())
		if capturing then
			capturing(Enum.KeyCode.Escape)
		end
		capturing = function(code: Enum.KeyCode)
			local name = if code == Enum.KeyCode.Backspace then Schema.NO_KEY else code.Name
			local owner = Model.keyOwner(ctx.model, ctx.read, name, id)
			if code ~= Enum.KeyCode.Escape then
				if owner then
					local text = Format.key(name) .. " belongs to " .. owner.label .. "."
					ctx.notify({ title = "Key already in use", text = text, kind = "error", again = true })
				else
					ctx:request(id, name)
				end
			end
			done()
		end
	end
end
