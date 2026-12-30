--!strict
-- Short messages at the bottom right; a press closes one. They show even while the window is hidden.
local Make = require("./make")
local Scope = require("../core/scope")

local MAX_SHOWN = 3
local QUIET = 30 -- seconds before the same message may show again (TXT-7)

export type Message = {
	title: string,
	text: string?,
	kind: string?, -- "error"
	duration: number?,
	again: boolean?, -- the answer to a press: never held back
}

local function card(holder: any, message: Message, order: number): any
	local frame = Make.new("TextButton", {
		Text = "",
		AutoButtonColor = false,
		LayoutOrder = order,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Make.color("raised"),
		Parent = holder,
	})
	Make.corner(frame, 6)
	Make.stroke(frame, "track")
	Make.pad(frame, 12, 9)
	Make.list(frame, 2)
	local color = if message.kind == "error" then "bad" else "text"
	Make.text(frame, message.title, { weight = "SemiBold", color = color }, { LayoutOrder = 1 })
	if message.text and message.text ~= "" then
		Make.text(frame, message.text, { size = 12, color = "mute" }, { LayoutOrder = 2 })
	end
	return frame
end

return function(scope: Scope.Scope, gui: any): (Message) -> ()
	local holder = Make.box(gui, {
		Name = "Messages",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -14, 1, -14),
		Size = UDim2.fromOffset(264, 0),
		ZIndex = 10,
	})
	Make.list(holder, 8, { VerticalAlignment = Enum.VerticalAlignment.Bottom })
	local shown: { Scope.Scope } = {}
	local lastAt: { [string]: number } = {}
	local count = 0

	return function(message: Message)
		local key = message.title .. "\n" .. (message.text or "")
		local now = os.clock()
		if not message.again and lastAt[key] and now - lastAt[key] < QUIET then
			return
		end
		lastAt[key] = now
		count += 1
		local life = scope:child("message")
		local frame = life:add(card(holder, message, count))
		table.insert(shown, life)
		life:add(function()
			table.remove(shown, table.find(shown, life))
		end)
		local function close()
			life:clean()
		end
		Make.on(life, frame.Activated, close)
		life:add(task.delay(message.duration or (if message.kind == "error" then 8 else 4.5), close))
		if #shown > MAX_SHOWN then
			shown[1]:clean()
		end
	end
end
