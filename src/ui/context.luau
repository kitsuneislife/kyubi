--!strict
--[[
	What every part of the window shares: the model, the current status, and the only paths by which
	the player's presses change a setting (SET-6). window.luau fills in the parts that need instances.
]]
local Format = require("./format")
local Model = require("./model")
local Schema = require("../core/settings-schema")
local Status = require("./status")
local Theme = require("./theme")

local Context = {}
Context.__index = Context

function Context.new(model: Model.Model, opts: any, touch: boolean): any
	local self: any = setmetatable({
		game = opts.game or "",
		model = model,
		store = opts.store,
		onAction = opts.onAction,
		touch = touch,
		size = if touch then Theme.touch else Theme.pointer,
		scope = opts.scope:child("window"), -- lives as long as the window
		status = Status.fill(nil),
		infos = {},
		handlers = {},
		arranging = false,
	}, Context)
	self.pageScope = self.scope:child("page") -- replaced every time the page is rebuilt
	self.read = function(id: string): any
		return self:get(id)
	end
	return self
end

-- Settings ---------------------------------------------------------------------------------------

function Context.get(self: any, id: string): any
	return self.store:get(id)
end

-- The menu's own settings (docs/knowledge/ui-design.md): a game that leaves one out gets the fallback.
function Context.menu(self: any, id: string, fallback: any): any
	return if self.model.settings.byId[id] then self:get(id) else fallback
end

-- The options now: the game may add or lose some while it runs.
function Context.options(self: any, id: string): { any }
	return self.store:optionsFor(id)
end

function Context.words(self: any, setting: Model.Row, value: any): string
	return Format.value(setting, value, if setting.options then self:options(setting.id) else nil)
end

-- Why the row has no effect right now, and whether its control is disabled for that reason.
function Context.blocked(self: any, id: string): (string?, boolean)
	if self.model.settings.byId[id] then
		local row = self.store:status(id)
		if row.text then
			return Format.sentence(row.text), not row.enabled
		elseif not row.shown then
			local when = Model.usedWhen(self.model, self.model.byId[id])
			return if when then Format.sentence(when) else nil, false
		end
	end
	local held = self.status.held[id]
	return if held then Format.sentence(held) else nil, false
end

-- What needs a yes before it is set: a risky toggle, or a risky option.
local function riskOf(ctx: any, setting: Model.Row, value: any): (string?, string)
	if setting.type == "toggle" then
		return if value then setting.risk else nil, setting.label
	end
	local option = Model.option({ options = if setting.options then ctx:options(setting.id) else nil }, value)
	return if option then option.risk else nil, ctx:words(setting, value)
end

function Context.request(self: any, id: string, given: any)
	local setting = self.model.byId[id]
	local value = Schema.validate(setting, given)
	if Schema.equals(setting, value, self:get(id)) then
		return
	end
	local reason, disabled = self:blocked(id)
	if disabled then
		self.notify({ title = setting.label .. " can't change now", text = reason, again = true })
		return
	end
	local risk, name = riskOf(self, setting, value)
	if not risk then
		self.store:set(id, value)
		return
	end
	self.confirm({ title = setting.confirm or "Turn on " .. name .. "?", text = risk, label = "Turn on" }, function(yes: boolean)
		if yes then
			self.store:set(id, value)
		end
	end)
end

-- The running order --------------------------------------------------------------------------------

function Context.plan(self: any): ({ string }, boolean)
	return Model.running(self.model, self.read)
end

function Context.setQueued(self: any, id: string, on: boolean)
	local current: { [string]: boolean } = self:get(self.model.on)
	local list = table.clone(current)
	list[id] = if on then true else nil :: any
	self:request(self.model.on, list)
end

function Context.moveQueued(self: any, id: string, direction: number)
	local model = self.model
	self:request(model.order, Model.move(self:get(model.order), self:get(model.on), id, direction))
end

-- Callbacks ----------------------------------------------------------------------------------------

-- Runs a feature's callback. An error becomes a message that names it; the window stays up.
function Context.guard(self: any, name: string, fn: ((...any) -> ())?, ...: any)
	if not fn then
		return
	end
	local args = table.pack(...)
	task.spawn(function()
		local ok, err = pcall(fn, table.unpack(args, 1, args.n))
		if ok then
			self.changed()
		else
			warn("[kyubi] " .. name .. ": " .. tostring(err))
			if not self.scope:isClosed() then
				self.notify({ title = name .. " failed", text = tostring(err), kind = "error", again = true })
			end
		end
	end)
end

function Context.press(self: any, id: string)
	local setting = self.model.byId[id]
	local reason, disabled = self:blocked(id)
	if disabled then
		self.notify({ title = setting.label .. " can't run now", text = reason, again = true })
		return
	end
	local function run()
		self:guard(setting.label, self.handlers[id])
	end
	if not setting.confirm then
		run()
		return
	end
	self.confirm({ title = setting.confirm, text = setting.desc, label = setting.button }, function(yes: boolean)
		if yes then
			run()
		end
	end)
end

-- The large button and the buttons beside "Worth doing now".
function Context.act(self: any, action: Status.Action)
	if action.id == "choose" then
		self.show()
		self.go({ page = Model.HOME })
	else
		self:guard(action.label, self.onAction, action.id)
	end
end

return Context
