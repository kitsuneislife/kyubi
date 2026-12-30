--!strict
-- Owns everything a feature creates or changes, and undoes it newest first (standards
-- LIF-1 to LIF-3). Add things at the moment they are created.

export type Options = {
	onError: ((scope: string, err: any) -> ())?, -- a cleanup that failed; the rest still run
	cancel: ((thread: thread) -> ())?, -- pass task.cancel in the game; default coroutine.close
}

type Cleanup = () -> ()

type ScopeData = {
	_name: string,
	_options: Options,
	_items: { Cleanup },
	_closed: boolean,
	_parent: any,
	_entry: Cleanup?, -- this scope's cleanup in its parent
}

local Scope = {}
Scope.__index = Scope

export type Scope = typeof(setmetatable({} :: ScopeData, Scope))

-- Which method undoes a value, when it is not a function or a thread.
local function findMethod(item: any): string?
	local kind = typeof(item)
	if kind == "RBXScriptConnection" then
		return "Disconnect"
	elseif kind == "Instance" then
		return "Destroy"
	elseif type(item) == "table" then
		for _, name in { "Disconnect", "Destroy", "destroy" } do
			if type(item[name]) == "function" then
				return name
			end
		end
	end
	return nil
end

function Scope.new(name: string, options: Options?): Scope
	local data: ScopeData = {
		_name = name,
		_options = options or {},
		_items = {},
		_closed = false,
		_parent = nil,
		_entry = nil,
	}
	return setmetatable(data, Scope)
end

function Scope._run(self: Scope, cleanup: Cleanup)
	-- A cleanup touches things the game may already have destroyed.
	local ok, err = pcall(cleanup)
	local onError = self._options.onError
	if not ok and onError then
		pcall(onError, self._name, err) -- a broken reporter must not stop the cleanup
	end
end

function Scope._push(self: Scope, cleanup: Cleanup)
	if self._closed then
		self:_run(cleanup) -- a late thread must not leave things behind after unload
	else
		table.insert(self._items, cleanup)
	end
end

function Scope._cancel(self: Scope, thread: thread)
	-- The thread that asked for the cleanup (an Unload button) ends by itself.
	local status = coroutine.status(thread)
	if status ~= "suspended" then
		return
	end
	local cancel = self._options.cancel
	if cancel then
		cancel(thread)
	else
		coroutine.close(thread)
	end
end

-- Adds a function, thread, connection, instance, or anything with a method that undoes it.
-- Returns the item: `local part = scope:add(Instance.new("Part"))`.
function Scope.add<T>(self: Scope, item: T, method: string?): T
	local value: any = item
	local name = method or findMethod(value)
	if method and value[method] == nil then
		error(`{self._name}: a {typeof(value)} has no {method}`, 2) -- now, not at the unload
	end
	if name then
		self:_push(function()
			value[name](value)
		end)
	elseif type(value) == "function" then
		self:_push(value)
	elseif type(value) == "thread" then
		self:_push(function()
			self:_cancel(value)
		end)
	else
		error(`{self._name}: no way to clean up a {typeof(value)}`, 2)
	end
	return item
end

-- Changes a property and restores the old value on cleanup (LIF-2). For a change that
-- lasts as long as the scope, not for one written every frame.
function Scope.set(self: Scope, object: any, property: string, value: any)
	local original = object[property]
	self:_push(function()
		object[property] = original
	end)
	if not self._closed then
		object[property] = value
	end
end

-- A scope that ends with this one, or earlier by its own `clean`.
function Scope.child(self: Scope, name: string): Scope
	local child = Scope.new(`{self._name}/{name}`, self._options)
	local function entry()
		child:clean()
	end
	child._parent = self
	child._entry = entry
	self:_push(entry)
	return child
end

function Scope.isClosed(self: Scope): boolean
	return self._closed
end

-- Undoes everything, newest first. One failure does not stop the rest. Safe to call twice.
function Scope.clean(self: Scope)
	if self._closed then
		return
	end
	self._closed = true
	local parent, entry = self._parent, self._entry
	if parent and entry then
		local index = table.find(parent._items, entry)
		if index then
			table.remove(parent._items, index)
		end
	end
	while #self._items > 0 do
		local cleanup = table.remove(self._items) :: Cleanup
		self:_run(cleanup)
	end
end

-- Unloads the copy that is already running, then makes this scope the running one.
-- `registry` is the executor's shared table; the value stored is a plain function, so a
-- newer or older build can call it.
function Scope.replaceRunning(self: Scope, registry: { [string]: any }, key: string)
	local previous = registry[key]
	if type(previous) == "function" then
		self:_run(previous)
	end
	local function unload()
		self:clean()
	end
	registry[key] = unload
	self:_push(function()
		if registry[key] == unload then
			registry[key] = nil
		end
	end)
end

return Scope
