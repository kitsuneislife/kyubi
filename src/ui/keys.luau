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

-- Returns capture(id): the next key becomes that setting's key. Escape leaves it as it was,
-- Backspace clears it, and a key that already does something is refused with the reason.
-- Also returns cancel(), for whatever takes the asking button off the screen.
return function(ctx: any, actions: Actions): ((string) -> (), () -> ())
	local function finish()
		ctx.capturing = nil
		ctx.changed()
	end
	local function take(id: string, code: Enum.KeyCode)
		finish()
		if code == Enum.KeyCode.Escape then
			return
		end
		local name = if code == Enum.KeyCode.Backspace then Schema.NO_KEY else code.Name
		local owner = Model.keyOwner(ctx.model, ctx.read, name, id)
		if owner then
			local title, text = Format.key(name) .. " is taken", owner.label .. " uses it. Pick another key."
			ctx.notify({ title = title, text = text, kind = "error", again = true })
		else
			ctx:request(id, name)
		end
	end

	Make.on(ctx.scope, UserInputService.InputBegan, function(input: InputObject, handled: boolean)
		if input.UserInputType ~= Enum.UserInputType.Keyboard then
			return
		end
		local code = input.KeyCode
		if ctx.capturing then
			take(ctx.capturing, code)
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

	return function(id: string)
		ctx.capturing = id
		ctx.changed()
	end, function()
		if ctx.capturing then
			finish()
		end
	end
end
