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
		version = opts.version or "",
		model = model,
		store = opts.store,
		onAction = opts.onAction,
		touch = touch,
		size = if touch then Theme.touch else Theme.pointer,
		scope = opts.scope:child("window"), -- lives as long as the window
		status = Status.fill(nil),
		infos = {},
		handlers = {},
		tab = Model.HOME,
		query = nil, -- what is typed in the search box
		capturing = nil, -- the key setting that waits for a key
		scale = 1,
		logo = nil, -- an image id once the logo is ready
	}, Context)
	self.pageScope = self.scope:child("page") -- replaced every time the content is rebuilt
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
	local options = self.store:optionsFor(id)
	if id ~= self.model.goal then
		return options
	end
	local offered = {}
	for _, option in options do
		if not self.model.hidden[option.key] then
			table.insert(offered, option)
		end
	end
	return offered
end

function Context.words(self: any, setting: Model.Row, value: any): string
	local listed = setting.type == "choice" or setting.type == "set"
	return Format.value(setting, value, if listed then self:options(setting.id) else nil)
end

-- What has to be on, or exist, before the control works: "Turn on ESP to use " waits for its last word.
function Context.need(self: any, id: string): string?
	if not self.model.settings.byId[id] then
		return nil
	end
	local state = self.store:status(id)
	if state.enabled then
		return nil
	end
	local text = state.text or "Not available"
	for _, need in self.model.byId[id].needs or {} do
		if not self:get(need) and string.find(text, self.model.byId[need].label, 1, true) then
			return "Turn on " .. self.model.byId[need].label .. " to use "
		end
	end
	return Format.sentence(text)
end

-- Why a row that can be changed has no effect right now.
function Context.note(self: any, id: string, searching: boolean): string?
	if self.model.settings.byId[id] then
		local state = self.store:status(id)
		if state.enabled and state.text then
			return Format.sentence(state.text)
		elseif not state.shown and (searching or self.model.explain[id]) then
			local when = Model.usedWhen(self.model, self.model.byId[id])
			return if when then Format.sentence(when) else nil
		end
	end
	local held = self.status.held[id]
	return if held then Format.sentence(held) else nil
end

-- What needs a yes before it is set: a risky toggle, or a risky option.
local function riskOf(ctx: any, setting: Model.Row, value: any): (string?, string)
	if setting.type == "toggle" then
		return if value then setting.risk else nil, setting.label
	end
	local option = Model.option({ options = if setting.type == "choice" then ctx:options(setting.id) else nil }, value)
	return if option then option.risk else nil, ctx:words(setting, value)
end

function Context.request(self: any, id: string, given: any)
	local setting = self.model.byId[id]
	local value = Schema.validate(setting, given)
	if Schema.equals(setting, value, self:get(id)) then
		return
	end
	local need = self:need(id)
	if need then
		local text = if string.sub(need, -1) == " " then need .. "this." else need
		self.notify({ title = setting.label .. " can't change now", text = text, again = true })
		return
	end
	local risk, name = riskOf(self, setting, value)
	if not risk then
		self.store:set(id, value)
		return
	end
	local toggle = setting.type == "toggle"
	self.confirm({
		title = setting.confirm or (if toggle then "Turn on " .. name .. "?" else setting.label .. ": " .. name .. "?"),
		text = risk,
		label = if toggle then "Turn on" else "Use " .. name,
	}, function(yes: boolean)
		if yes then
			self.store:set(id, value)
		end
	end)
end

-- The goal and the running order ----------------------------------------------------------------------

function Context.goal(self: any): any
	return Model.option(self.model.byId[self.model.goal], self:get(self.model.goal))
end

-- The status as shown: with nothing running, the chosen goal decides the words.
function Context.view(self: any): Status.Status
	local status = self.status
	if status.state ~= "off" and status.state ~= "ready" then
		return status
	end
	local goal = self:goal()
	if goal.key == Schema.OFF then
		return Status.fill({ state = "off", why = "You play. Pick a goal and it shows what it will do.", steps = status.steps, held = status.held })
	end
	return Status.fill({
		state = "ready",
		headline = goal.label,
		-- why the last run of this goal ended, if one did
		why = if status.state == "ready" and status.headline == goal.label and status.why ~= "" then status.why else goal.about,
		nextUp = "press Start when the settings look right.",
		steps = status.steps,
		held = status.held,
	})
end

-- Choosing a goal never starts anything; what was running stops.
function Context.pickGoal(self: any, key: string)
	if key == self:get(self.model.goal) then
		return
	end
	local ran = self.status.state ~= "off" and self.status.state ~= "ready"
	self.store:set(self.model.goal, key)
	if not ran then
		return
	end
	self:guard("Goal", self.onAction, "goal-changed")
	if key == Schema.OFF then
		self.notify({ title = "Stopped", text = "You play. Nothing runs by itself.", again = true })
	else
		self.notify({ title = "Goal changed", text = "Now " .. self:goal().label .. ". Press Start to begin.", again = true })
	end
end

-- The activities of a goal, or of the chosen one.
function Context.plan(self: any, goal: string?): { string }
	return (Model.running(self.model, function(id: string): any
		return if goal and id == self.model.goal then goal else self:get(id)
	end))
end

function Context.setQueued(self: any, id: string, on: boolean)
	local list = table.clone(self:get(self.model.on))
	list[id] = if on then true else nil
	self:request(self.model.on, list)
end

function Context.moveQueued(self: any, id: string, direction: number)
	self:request(self.model.order, Model.move(self:get(self.model.order), id, direction))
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

-- The main button and the buttons beside "Worth doing now".
function Context.act(self: any, action: Status.Action)
	if action.id == "start" and self:goal().key == Schema.OFF then
		self.show()
		self.go(Model.HOME)
	else
		self:guard(action.label, self.onAction, action.id)
	end
end

function Context.copy(self: any, text: string, said: string)
	local ok = type(setclipboard) == "function" and pcall(setclipboard, text)
	if ok then
		self.notify({ title = "Copied", text = said, again = true })
	else
		self.notify({ title = "Could not copy", text = "Your executor has no clipboard.", kind = "error", again = true })
	end
end

return Context
