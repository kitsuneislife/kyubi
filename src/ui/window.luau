--!strict
-- The window: title bar, sidebar, what runs now, and the open tab. This file puts the parts together
-- and holds the public API described in init.luau.
local CoreGui = game:GetService("CoreGui")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local Context = require("./context")
local Dialog = require("./dialog")
local Format = require("./format")
local Header = require("./header")
local Keys = require("./keys")
local loadLogo = require("./logo")
local Make = require("./make")
local Model = require("./model")
local newMessages = require("./notify")
local newPointer = require("./pointer")
local Page = require("./page")
local Placement = require("./placement")
local Popover = require("./popover")
local Schema = require("../core/settings-schema")
local Sidebar = require("./sidebar")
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

function Window._build(self: any)
	local ctx = self.ctx
	local size = ctx.size
	local gui = ctx.scope:add(Make.new("ScreenGui", {
		Name = "kyubi",
		ResetOnSpawn = false,
		DisplayOrder = 200, -- over every overlay of the game modules
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		Parent = guiParent(),
	}))
	local frame = Make.new("Frame", { Name = "Window", BackgroundColor3 = Make.color("side"), Active = true, Parent = gui })
	Make.corner(frame, 8)
	Make.stroke(frame, "edge")
	self.gui, self.frame = gui, frame
	self.pointer = newPointer(ctx.scope, frame)
	ctx.scope:add(self.pointer.release)
	ctx.notify = newMessages(ctx.scope, gui)
	self.list = Popover.new(ctx, frame)
	self.dialog = Dialog.new(ctx, frame)
	self:_connect()

	self.handle, self.showTitle = Header.title(ctx, frame, {
		shrink = function()
			self:shrink()
		end,
		close = function()
			self:confirm({
				title = "Close kyubi?",
				text = "Every feature stops and the menu goes away. Your settings are kept.",
				label = "Close",
			}, function(yes: boolean)
				if yes then
					self.root:clean()
				end
			end)
		end,
	})
	self.sidebar = Sidebar.new(ctx, frame, {
		search = function(query: string?)
			ctx.query = query
			self:_leave()
			self.page:top()
			self:_refresh()
		end,
	})
	local content = Make.new("Frame", {
		Name = "Content",
		BackgroundColor3 = Make.color("bg"),
		Position = UDim2.fromOffset(size.side, size.title),
		Size = UDim2.new(1, -size.side, 1, -size.title),
		Parent = frame,
	})
	Make.corner(content, 8)
	self.showStatus = Header.status(ctx, content)
	self.scroll = Make.new("ScrollingFrame", {
		Name = "Page",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, Header.BAR),
		Size = UDim2.new(1, 0, 1, -Header.BAR),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = Make.color("track"),
		Parent = content,
	})
	Make.pad(self.scroll, if ctx.touch then 10 else 12, size.pad)
	Make.list(self.scroll, 10)
	self.page = Page.new(ctx, self.scroll)
	self.mini, self.showMini = Header.mini(ctx, gui)
	Make.on(ctx.scope, self.mini.Activated, function()
		self:show()
	end)
	Make.on(ctx.scope, self.scroll:GetPropertyChangedSignal("CanvasPosition"), function()
		self.list:close()
	end)
end

-- What was open over the page, or waited for a key, ends when the page goes away.
function Window._leave(self: any)
	self.list:close()
	self.cancelKey()
end

-- What the parts ask of the window.
function Window._connect(self: any)
	local ctx = self.ctx
	function ctx.go(name: string)
		ctx.tab = name
		self:_leave()
		self.sidebar:clearSearch()
		self.page:top()
		self:_refresh()
	end
	function ctx.openList(anchor: any, list: Popover.List)
		self.cancelKey()
		self.list:open(anchor, list)
	end
	function ctx.lockScroll(on: boolean)
		self.scroll.ScrollingEnabled = not on
	end
	function ctx.changed()
		self:_refresh()
	end
	function ctx.show()
		self:show()
	end
	function ctx.confirm(question: any, done: (boolean) -> ())
		self:confirm(question, done)
	end
	ctx.captureKey, self.cancelKey = Keys(ctx, {
		cancel = function()
			if not self.list:close() then
				self.dialog:answer(false)
			end
		end,
		find = function()
			self:show()
			self.sidebar.find:CaptureFocus()
		end,
		hide = function()
			if self.state == "open" then
				self:hide()
			else
				self:show()
			end
		end,
		main = function()
			ctx:act(ctx:view().action)
		end,
	})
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
	self.placement:add(self.frame, self.handle, function(width: number, height: number, view: any)
		return Vector2.new((view.X - width) / 2, (view.Y - height) / 2)
	end)
	self.placement:add(self.mini, self.mini, function(_, height: number, view: any)
		return Vector2.new(14, (view.Y - height) / 2)
	end)
	Make.on(ctx.scope, self.gui:GetPropertyChangedSignal("AbsoluteSize"), function()
		self:_resize()
	end)
	self:_resize()
end

function Window._resize(self: any)
	local scale, size = self.placement:resize()
	if scale then
		self.list:close()
		self.ctx.scale = scale
		self.frame.Size = size
		self.page:fit(size.X.Offset - self.ctx.size.side - self.ctx.size.pad * 2)
		self:_refresh()
	end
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
			self.showTitle()
			self.showStatus()
			self.sidebar:refresh()
			self.page:refresh()
			self.list:refresh()
		elseif self.state == "mini" then
			self.showMini()
		end
	end)
end

function Window._setState(self: any, state: string)
	if self.ctx.scope:isClosed() or self.state == state then
		return
	end
	self.state = state
	self.frame.Visible = state == "open"
	self.mini.Visible = state == "mini"
	if state == "open" then
		self.pointer.take()
		if UserInputService.GamepadEnabled and not UserInputService.MouseEnabled and not self.ctx.touch then
			GuiService.SelectedObject = self.sidebar.tabs[Model.HOME]
		end
	else
		self:_leave()
		self.dialog:answer(false)
		self.pointer.release()
	end
	self:_refresh()
end

-- One timer while something runs, so an old line never stays as if it were true (TXT-5).
function Window._watchStatus(self: any)
	if self.watching or not Status.expires(self.ctx.status) then
		return
	end
	self.watching = true
	task.delay(Status.STALE_AFTER, function()
		self.watching = false
		if self.ctx.scope:isClosed() or not Status.expires(self.ctx.status) then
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
		root = opts.scope,
		state = "new",
		heardAt = 0,
	}, Window)
	self:_build()
	self:_place()
	self.ctx.scope:add(function()
		self.dialog:answer(false)
	end)
	self:_setState(if opts.startShrunk then "mini" else "open")
	loadLogo(model.info.logo, function(id: string)
		if not self.ctx.scope:isClosed() then
			self.ctx.logo = id
			self:_refresh()
		end
	end)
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
	if not self.ctx.model.values[id] then
		self:_setting(id, "info")
	end
	self.ctx.infos[id] = value
	self:_refresh()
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
	self:_leave()
	self.dialog:ask(question, done)
end

function Window.go(self: any, tab: string)
	assert(self.sidebar.tabs[tab], "no tab " .. tostring(tab))
	self:show()
	self.ctx.go(tab)
end

function Window.show(self: any)
	self:_setState("open")
end

function Window.shrink(self: any)
	self:_setState("mini")
end

-- A phone has no key to bring the menu back, so there hiding means shrinking.
function Window.hide(self: any)
	local key = self.ctx:menu("UiHideKey", Schema.NO_KEY)
	if self.ctx.touch or key == Schema.NO_KEY then
		self:_setState("mini")
		return
	end
	self:_setState("hidden")
	self.ctx.notify({ title = "kyubi is hidden", text = "Press " .. Format.key(key) .. " to bring it back.", again = true })
end

return Window
