--!strict
-- Instance helpers.
local TweenService = game:GetService("TweenService")

local Scope = require("../core/scope")
local Theme = require("./theme")

type Props = { [string]: any }
export type Style = { size: number?, weight: string?, color: string?, back: string? }

local Make = {}
local colors: { [string]: Color3 } = {}

function Make.color(token: string): Color3
	local color = colors[token]
	if not color then
		color = Color3.fromHex((Theme :: any)[token])
		colors[token] = color
	end
	return color
end

function Make.font(weight: string?): Font
	return Font.new("rbxasset://fonts/families/BuilderSans.json", (Enum.FontWeight :: any)[weight or "Regular"])
end

function Make.new(class: string, props: Props): any
	local inst: any = Instance.new(class :: any)
	if inst:IsA("GuiObject") then
		inst.BorderSizePixel = 0
	end
	for name, value in props do
		if name ~= "Parent" then
			inst[name] = value
		end
	end
	inst.Parent = props.Parent
	return inst
end

-- An invisible container that grows with its content.
function Make.box(parent: any, props: Props?): any
	local all: Props = {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		Parent = parent,
	}
	for name, value in props or {} do
		all[name] = value
	end
	return Make.new("Frame", all)
end

-- style = { size, weight, color }; props override anything.
function Make.text(parent: any, text: string, style: Style, props: Props?): any
	local all: Props = {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		FontFace = Make.font(style.weight),
		TextSize = style.size or 13,
		TextColor3 = Make.color(style.color or "text"),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextWrapped = true,
		Text = text,
		Parent = parent,
	}
	for name, value in props or {} do
		all[name] = value
	end
	return Make.new("TextLabel", all)
end

-- style adds back (a token, or nil for a plain text link).
function Make.button(parent: any, text: string, style: Style, props: Props?): any
	local all: Props = {
		AutoButtonColor = style.back ~= nil,
		BackgroundColor3 = Make.color(style.back or "bg"),
		BackgroundTransparency = if style.back then 0 else 1,
		FontFace = Make.font(style.weight),
		TextSize = style.size or 13,
		TextColor3 = Make.color(style.color or "text"),
		Text = text,
		Parent = parent,
	}
	for name, value in props or {} do
		all[name] = value
	end
	local button = Make.new("TextButton", all)
	if style.back then
		Make.corner(button)
	end
	return button
end

function Make.stroke(parent: any, token: string): any
	return Make.new("UIStroke", {
		Color = Make.color(token),
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = parent,
	})
end

function Make.rule(parent: any, props: Props?): any
	local all: Props = { BackgroundColor3 = Make.color("rule"), Size = UDim2.new(1, 0, 0, 1), Parent = parent }
	for name, value in props or {} do
		all[name] = value
	end
	return Make.new("Frame", all)
end

-- Changes props over a moment, or at once when the player wants no animations.
function Make.ease(ctx: any, inst: any, props: Props)
	if ctx:menu("UiReduceMotion", false) then
		for name, value in props do
			inst[name] = value
		end
	else
		TweenService:Create(inst, TweenInfo.new(Theme.fade), props):Play()
	end
end

function Make.corner(parent: any, radius: number?): any
	return Make.new("UICorner", { CornerRadius = UDim.new(0, radius or Theme.corner), Parent = parent })
end

function Make.pad(parent: any, left: number, top: number, right: number?, bottom: number?): any
	return Make.new("UIPadding", {
		PaddingLeft = UDim.new(0, left),
		PaddingTop = UDim.new(0, top),
		PaddingRight = UDim.new(0, right or left),
		PaddingBottom = UDim.new(0, bottom or top),
		Parent = parent,
	})
end

function Make.list(parent: any, gap: number?, props: Props?): any
	local all: Props = {
		Padding = UDim.new(0, gap or 0),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = parent,
	}
	for name, value in props or {} do
		all[name] = value
	end
	return Make.new("UIListLayout", all)
end

function Make.clear(parent: any)
	for _, child in parent:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

-- Connects for as long as the scope lives.
function Make.on(scope: Scope.Scope, signal: any, fn: (...any) -> ()): any
	return scope:add(signal:Connect(fn))
end

return Make
