--!strict
-- Where the window and the strip sit: scaled to the screen, always inside it, moved by hand.
local drag = require("./drag")
local Layout = require("./layout")
local Make = require("./make")

local Placement = {}
Placement.__index = Placement

function Placement.new(ctx: any, gui: any): any
	return setmetatable({ ctx = ctx, gui = gui, items = {} }, Placement)
end

-- usual(width, height, view) gives the position until the player moves it by the handle.
function Placement.add(self: any, frame: any, handle: any, usual: (number, number, any) -> any)
	local item = { frame = frame, scale = Make.new("UIScale", { Parent = frame }), usual = usual, moved = nil :: any }
	table.insert(self.items, item)
	drag(self.ctx.scope, handle, function(from: any)
		local start = Vector2.new(frame.Position.X.Offset, frame.Position.Y.Offset)
		return function(to: any)
			item.moved = start + Vector2.new(to.X - from.X, to.Y - from.Y)
			self:place(item)
		end, nil
	end)
	Make.on(self.ctx.scope, frame:GetPropertyChangedSignal("AbsoluteSize"), function()
		self:place(item)
	end)
end

function Placement.place(self: any, item: any)
	local size, view = item.frame.AbsoluteSize, self.gui.AbsoluteSize
	local at = item.moved or item.usual(size.X, size.Y, view)
	local x, y = Layout.clamp(at.X, at.Y, size.X, size.Y, view.X, view.Y)
	item.frame.Position = UDim2.fromOffset(x, y)
end

-- Applies the scale for this screen and the player's Menu size. Returns it and the window's size.
function Placement.resize(self: any): (number?, UDim2?)
	local view, touch = self.gui.AbsoluteSize, self.ctx.touch
	if view.X < 1 or view.Y < 1 then
		return nil, nil
	end
	local scale = Layout.scale(view.X, view.Y, touch, self.ctx:menu("UiScale", 100))
	for _, item in self.items do
		item.scale.Scale = scale
		self:place(item)
	end
	return scale, UDim2.fromOffset(Layout.window(view.X, view.Y, touch, scale))
end

return Placement
