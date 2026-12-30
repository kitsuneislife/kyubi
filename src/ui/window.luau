--!strict
-- The window: live plane on the left, words for navigation, one page on the right. This file puts
-- the parts together and holds the public API described in init.luau.
local CoreGui = game:GetService("CoreGui")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local Context = require("./context")
local Format = require("./format")
local Header = require("./header")
local Keys = require("./keys")
local Live = require("./live")
local Make = require("./make")
local Model = require("./model")
local newMessages = require("./notify")
local newPointer = require("./pointer")
local Page = require("./page")
local Placement = require("./placement")
local Schema = require("../core/settings-schema")
local Status = require("./status")

local Window = {}
Window.__index = Window

local function guiParent(): any
	if type(gethui) == "function" then
		return gethui()
	end
	-- Without gethui, CoreGui may refuse the parent; PlayerGui always takes it.
	local probe = Instance.new("Folder")
	local ok = pcall(function()
		probe.Parent = CoreGui
	end)
	probe:Destroy()
	return if ok then CoreGui else (Players.LocalPlayer :: any):WaitForChild("PlayerGui")
end

local function buildScroll(ctx: any, right: any, top: number): any
	local scroll = Make.new("ScrollingFrame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, top),
		Size = UDim2.new(1, 0, 1, -top),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = Make.color("mute"),
		Parent = right,
	})
	Make.pad(scroll, ctx.size.gap, 0, ctx.size.gap, 22)
	Make.list(scroll, 0)
	return scroll
end

-- Covers the page while a question is open, so the only thing to answer is the question.
local function buildShade(right: any): any
	return Make.new("TextButton", {
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = Make.color("ground"),
		BackgroundTransparency = 0.35,
		Selectable = false,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 5,
		Visible = false,
		Parent = right,
	})
end

function Window._build(self: any)
	local ctx = self.ctx
	local gui = ctx.scope:add(Make.new("ScreenGui", {
		Name = "kyubi",
		ResetOnSpawn = false,
		DisplayOrder = 100,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		Parent = guiParent(),
	}))
	local frame = Make.new("Frame", {
		Name = "Window",
		BackgroundColor3 = Make.color("ground"),
		Active = true,
		Parent = gui,
	})
	Make.corner(frame, 5)
	self.gui, self.frame = gui, frame
	self.pointer = newPointer(ctx.scope, frame)
	ctx.scope:add(self.pointer.release)
	self.plane = Live.new(ctx, frame)
	self.strip = Live.strip(ctx, gui)
	ctx.notify = newMessages(ctx.scope, gui)

	local right = Make.new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(ctx.size.plane, 0),
		Size = UDim2.new(1, -ctx.size.plane, 1, 0),
		Parent = frame,
	})
	local headerHeight = if ctx.touch then 48 else 46
	self.header = Header.new(ctx, right, headerHeight, {
		go = function(name: string)
			ctx.go({ page = name })
		end,
		search = function(query: string?)
			self:_showRoute(if query then { page = self.route.page, query = query } else self.route)
		end,
		shrink = function()
			self:shrink()
		end,
	})
	self.scroll = buildScroll(ctx, right, headerHeight)
	self.shade = buildShade(right)
	self.page = Page.new(ctx, self.scroll)
end

-- What the parts ask of the window.
function Window._connect(self: any)
	local ctx = self.ctx
	function ctx.go(route: Page.Route)
		self.route = route
		ctx.arranging = false
		self.header:clearSearch()
		self:_showRoute(route)
	end
	function ctx.arrange(on: boolean)
		ctx.arranging = on
		self:_refresh()
	end
	function ctx.dim(on: boolean)
		self.shade.Visible = on
	end
	function ctx.lockScroll(on: boolean)
		self.scroll.ScrollingEnabled = not on
	end
	function ctx.show()
		self:show()
	end
	function ctx.confirm(question: any, done: (boolean) -> ())
		self:confirm(question, done)
	end
	local capture = Keys(ctx, {
		cancel = function()
			self.plane:answer(false)
		end,
		find = function()
			self:show()
			self.header.find:CaptureFocus()
		end,
		hide = function()
			if self.state == "open" then
				self:hide()
			else
				self:show()
			end
		end,
		main = function()
			ctx:act(ctx.status.action)
		end,
	})
	function ctx.captureKey(id: string, done: () -> ())
		capture(id, function()
			if not ctx.scope:isClosed() then
				done()
			end
		end)
	end
	Make.on(ctx.scope, self.strip.open.Activated, function()
		self:show()
	end)
	for _, entry in ctx.model.settings.entries do
		ctx.scope:add(ctx.store:onChanged(entry.id, function()
			if entry.id == "UiScale" then
				self:_resize()
			end
			self:_refresh()
		end))
	end
end

function Window._place(self: any)
	local ctx = self.ctx
	self.placement = Placement.new(ctx, self.gui)
	self.placement:add(self.frame, self.plane.handle, function(width: number, height: number, view: any)
		return Vector2.new((view.X - width) / 2, (view.Y - height) / 2)
	end)
	self.placement:add(self.strip.frame, self.strip.frame, function(width: number, _, view: any)
		return Vector2.new((view.X - width) / 2, 8)
	end)
	Make.on(ctx.scope, self.gui:GetPropertyChangedSignal("AbsoluteSize"), function()
		self:_resize()
	end)
	Make.on(ctx.scope, self.header.words:GetPropertyChangedSignal("AbsoluteSize"), function()
		self.header:fit(self.scale)
	end)
	self:_resize()
end

function Window._resize(self: any)
	local scale, size = self.placement:resize()
	if scale then
		self.scale = scale
		self.frame.Size = size
		self.header:fit(scale)
	end
end

function Window._showRoute(self: any, route: Page.Route)
	self.page:go(route)
	self.header:mark(if route.query then nil else route.page)
end

-- One refresh per frame at most, and none while nothing is visible.
function Window._refresh(self: any)
	if self.dirty then
		return
	end
	self.dirty = true
	task.defer(function()
		self.dirty = false
		if self.ctx.scope:isClosed() then
			return
		elseif self.state == "open" then
			self.plane:refresh()
			self.page:refresh()
		elseif self.state == "strip" then
			self.strip.refresh()
		end
	end)
end

function Window._setState(self: any, state: string)
	if self.ctx.scope:isClosed() or self.state == state then
		return
	end
	self.state = state
	self.frame.Visible = state == "open"
	self.strip.frame.Visible = state == "strip"
	if state == "open" then
		self.pointer.take()
		if UserInputService.GamepadEnabled and not UserInputService.MouseEnabled and not self.ctx.touch then
			GuiService.SelectedObject = self.header.tabs[Model.HOME]
		end
	else
		self.plane:answer(false)
		self.pointer.release()
	end
	self:_refresh()
end

-- One timer while something runs, so an old line never stays as if it were true (TXT-5).
function Window._watchStatus(self: any)
	if self.watching or self.ctx.status.state == "off" then
		return
	end
	self.watching = true
	task.delay(Status.STALE_AFTER, function()
		self.watching = false
		if self.ctx.scope:isClosed() then
			return
		end
		if os.clock() - self.heardAt >= Status.STALE_AFTER then
			self.ctx.status = Status.stale(self.ctx.status)
			self:_refresh()
		else
			self:_watchStatus()
		end
	end)
end

function Window.new(model: Model.Model, opts: any): any
	local touch = UserInputService.TouchEnabled and not UserInputService.MouseEnabled
	local self: any = setmetatable({
		ctx = Context.new(model, opts, touch),
		route = { page = Model.HOME },
		state = "new",
		scale = 1,
		heardAt = 0,
	}, Window)
	self:_build()
	self:_connect()
	self:_place()
	self.ctx.handlers.UiClose = function()
		opts.scope:clean()
	end
	self.ctx.go(self.route)
	self:_setState(if opts.startShrunk then "strip" else "open")
	return self
end

-- What the game's ui module calls ------------------------------------------------------------------

function Window._setting(self: any, id: string, kind: string): Model.Row
	local setting = self.ctx.model.byId[id]
	assert(setting and setting.type == kind, tostring(id) .. " is not a setting of type " .. kind)
	return setting
end

function Window.status(self: any, raw: any)
	self.ctx.status = Status.fill(raw)
	self.heardAt = os.clock()
	self:_watchStatus()
	self:_refresh()
end

function Window.info(self: any, id: string, value: any)
	self:_setting(id, "info")
	self.ctx.infos[id] = value
	self:_refresh()
end

-- Replaces the options of a choice or set, such as the travel destinations: { { key, label } }.
-- The page is rebuilt only when the list really changed.
function Window.options(self: any, id: string, options: { any })
	local setting = self.ctx.model.byId[id]
	assert(setting and setting.options and #options > 0, tostring(id) .. " needs options")
	local same = #options == #setting.options
	for i, option in options do
		local old = setting.options[i]
		same = same and old.key == option.key and old.label == option.label
	end
	if not same then
		setting.options = options
		self.page:build()
		self:_refresh()
	end
end

function Window.onPress(self: any, id: string, fn: () -> ())
	self:_setting(id, "action")
	self.ctx.handlers[id] = fn
end

function Window.notify(self: any, message: any)
	if not self.ctx.scope:isClosed() then
		self.ctx.notify(message)
	end
end

-- question = { title, text, label }; done(yes).
function Window.confirm(self: any, question: any, done: (boolean) -> ())
	self:show()
	self.plane:ask({ title = question.title, text = question.text, label = question.label, done = done })
end

function Window.go(self: any, route: Page.Route)
	assert(self.header.tabs[route.page], "no page " .. tostring(route.page))
	self:show()
	self.ctx.go(route)
end

function Window.show(self: any)
	self:_setState("open")
end

function Window.shrink(self: any)
	self:_setState("strip")
end

-- A phone has no key to bring the menu back, so there hiding means shrinking.
function Window.hide(self: any)
	local key = self.ctx:get("UiHideKey")
	if self.ctx.touch or key == Schema.NO_KEY then
		self:_setState("strip")
		return
	end
	self:_setState("hidden")
	self.ctx.notify({ title = "kyubi is hidden", text = "Press " .. Format.key(key) .. " to bring it back.", again = true })
end

return Window
