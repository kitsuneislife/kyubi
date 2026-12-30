--!strict
-- The player's settings: loaded and checked before anything can read them, saved a moment
-- after a change (standards SET-4 to SET-6). `open` is the only way to get a store, so no
-- feature can start on values that were not loaded.
--
-- File, version 1 and up: { "schema": n, "values": { id: value } }. Version 0 is the old
-- hub's flat { id: value }. Only what the player changed is in it, so a better default still
-- reaches everyone else. Ids this version does not know are kept as they are.

local Schema = require("./settings-schema")

local SAVE_DELAY = 1.5 -- seconds after the last change, as in the old hub
local MAX_BACKUPS = 20

export type Files = {
	exists: (path: string) -> boolean,
	read: (path: string) -> string,
	write: (path: string, text: string) -> (),
}

export type Json = { encode: (value: any) -> string, decode: (text: string) -> any }

type Values = { [string]: any }

export type Options = {
	schema: Schema.Schema,
	path: string,
	version: number, -- of the file format this build writes
	migrations: { [number]: (values: Values) -> Values }, -- [n] goes from n to n + 1; pure
	files: Files?, -- nil when the executor has no file functions
	json: Json,
	clock: () -> number,
	onError: ((id: string, err: any) -> ())?, -- a listener that failed
}

export type Report = {
	-- new: no file. recovered: a broken file was put aside. locked: nothing will be saved.
	status: "new" | "loaded" | "migrated" | "recovered" | "locked",
	message: string?, -- tell the player
	adjusted: { string }, -- ids whose saved value was not valid any more
}

type Listener = (value: any, id: string) -> ()

type StoreData = {
	_options: Options,
	_values: Values, -- what the player changed, validated
	_defaults: Values,
	_unknown: Values,
	_missing: { [string]: string },
	_listeners: { [string]: { Listener } },
	_locked: string?,
	_dirtyAt: number?,
}

local SettingsStore = {}
SettingsStore.__index = SettingsStore

export type Store = typeof(setmetatable({} :: StoreData, SettingsStore))

-- Puts a copy of a broken file next to it. Executors have no rename.
local function backUp(files: Files, path: string, text: string): string?
	local base, extension = string.match(path, "^(.*)(%.%w+)$")
	for index = 1, MAX_BACKUPS do
		local suffix = if index == 1 then ".corrupt" else `.corrupt-{index}`
		local target = `{base or path}{suffix}{extension or ""}`
		-- the executor may refuse any of these; then the original must stay untouched
		local ok, done = pcall(function()
			if files.exists(target) then
				return false
			end
			files.write(target, text)
			return files.read(target) == text
		end)
		if not ok then
			return nil
		elseif done then
			return target
		end
	end
	return nil
end

-- Returns the version and the values, or nil when the document makes no sense.
local function unwrap(document: any): (number?, Values?)
	if type(document) ~= "table" then
		return nil, nil
	end
	local version = document.schema
	if version == nil then
		return 0, document
	end
	if type(version) ~= "number" or version < 1 or version % 1 ~= 0 or type(document.values) ~= "table" then
		return nil, nil
	end
	return version, document.values
end

function SettingsStore._lock(self: Store, why: string): Report
	self._locked = why
	return { status = "locked", message = why .. " Changes will not be saved this time.", adjusted = {} }
end

function SettingsStore._recover(self: Store, files: Files, text: string): Report
	local backup = backUp(files, self._options.path, text)
	if not backup then
		return self:_lock("Your settings file is damaged and could not be copied.")
	end
	local saved, err = self:save()
	if not saved then
		return self:_lock("Your settings file is damaged and could not be replaced: " .. tostring(err))
	end
	return {
		status = "recovered",
		message = `Your settings file was damaged. Defaults are in use; the old file is {backup}.`,
		adjusted = {},
	}
end

function SettingsStore._accept(self: Store, values: Values): { string }
	local adjusted: { string } = {}
	for id, raw in values do
		local entry = self._options.schema.byId[id]
		if entry then
			local value, problem = Schema.validate(entry, raw)
			self._values[id] = value
			if problem then
				table.insert(adjusted, id)
			end
		elseif type(id) == "string" then
			self._unknown[id] = raw
		end
	end
	table.sort(adjusted)
	return adjusted
end

function SettingsStore._load(self: Store): Report
	local options = self._options
	local files = options.files
	if not files then
		return self:_lock("This executor cannot save files.")
	end
	-- file functions belong to the executor and may throw
	local found, exists = pcall(files.exists, options.path)
	if found and not exists then
		return { status = "new", message = nil, adjusted = {} }
	end
	local read, text = pcall(files.read, options.path)
	if not found or not read or type(text) ~= "string" then
		return self:_lock("Your settings file could not be read.")
	end
	-- throws on text that is not JSON, for example a half-written file
	local decoded, document = pcall(options.json.decode, text)
	local version: number?, values: Values? = nil, nil
	if decoded then
		version, values = unwrap(document)
	end
	if not version or not values then
		return self:_recover(files, text)
	elseif version > options.version then
		return self:_lock("Your settings were saved by a newer kyubi. Run the script again to update.")
	end
	for step = version, options.version - 1 do
		-- a migration may meet a shape nobody expected
		local ok, migrated = pcall(options.migrations[step], values :: Values)
		if not ok or type(migrated) ~= "table" then
			return self:_recover(files, text)
		end
		values = migrated
	end
	local adjusted = self:_accept(values :: Values)
	local message = if #adjusted > 0
		then `{#adjusted} saved settings were not valid any more and were corrected.`
		else nil
	return {
		status = if version < options.version then "migrated" else "loaded",
		message = message,
		adjusted = adjusted,
	}
end

-- Loads, migrates and validates. The store is ready when this returns.
function SettingsStore.open(options: Options): (Store, Report)
	for step = 0, options.version - 1 do
		if not options.migrations[step] then
			error(`no migration from version {step}`, 2)
		end
	end
	local defaults: Values = {}
	for _, entry in options.schema.entries do
		defaults[entry.id] = (Schema.validate(entry, entry.default))
	end
	local data: StoreData = {
		_options = options,
		_values = {},
		_defaults = defaults,
		_unknown = {},
		_missing = {},
		_listeners = {},
		_locked = nil,
		_dirtyAt = nil,
	}
	local store = setmetatable(data, SettingsStore)
	return store, store:_load()
end

function SettingsStore._entry(self: Store, id: string): Schema.Entry
	local entry = self._options.schema.byId[id]
	if not entry then
		error("unknown setting: " .. tostring(id), 3)
	end
	return entry
end

-- Sets come back as { [key]: true }, orders as a list of keys. Both are read only.
function SettingsStore.get(self: Store, id: string): any
	self:_entry(id)
	local value = self._values[id]
	if value == nil then
		return self._defaults[id]
	end
	return value
end

-- For the player's own changes only: UI and presets (SET-6). Returns the value now in
-- use and what was wrong with the one given. NaN is refused and changes nothing.
function SettingsStore.set(self: Store, id: string, raw: any): (any, string?)
	local entry = self:_entry(id)
	local before = self:get(id)
	local value, problem = Schema.validate(entry, raw)
	if raw ~= raw then
		return before, problem
	end
	if Schema.equals(entry, before, value) then
		return before, problem
	end
	self._values[id] = value
	self._dirtyAt = self._options.clock()
	for _, listener in table.clone(self._listeners[id] or {}) do
		-- one broken row must not keep the others from updating
		local ok, err = pcall(listener, value, id)
		local onError = self._options.onError
		if not ok and onError then
			onError(id, err)
		end
	end
	return value, problem
end

-- Calls `listener(value, id)` after each change. Returns a function that stops it.
function SettingsStore.onChanged(self: Store, id: string, listener: Listener): () -> ()
	self:_entry(id)
	local list = self._listeners[id] or {}
	self._listeners[id] = list
	-- wrapped so that the same function added twice is removed one at a time
	local function call(value: any, changed: string)
		listener(value, changed)
	end
	table.insert(list, call)
	return function()
		local index = table.find(list, call)
		if index then
			table.remove(list, index)
		end
	end
end

-- Says that a game hook is absent, with the sentence for its rows; nil when it appears.
function SettingsStore.setMissingHook(self: Store, hook: string, text: string?)
	self._missing[hook] = text :: any
end

-- Whether the row is usable, has an effect now, and why not (SET-9).
function SettingsStore.status(self: Store, id: string): Schema.RowStatus
	return Schema.status(self._options.schema, id, function(key)
		return self:get(key)
	end, self._missing)
end

-- Writes now. Returns false and the reason when it could not.
function SettingsStore.save(self: Store): (boolean, string?)
	local options = self._options
	local files = options.files
	if self._locked or not files then
		return false, self._locked or "This executor cannot save files."
	end
	local values = table.clone(self._unknown)
	for id, value in self._values do
		values[id] = Schema.toStored(options.schema.byId[id], value)
	end
	-- the disk may be full or the executor may refuse; the change stays due
	local ok, err = pcall(function()
		files.write(options.path, options.json.encode({ schema = options.version, values = values }))
	end)
	if not ok then
		self._dirtyAt = options.clock()
		return false, tostring(err)
	end
	self._dirtyAt = nil
	return true, nil
end

-- Call a few times per second: saves once the player stops changing things. Returns
-- false and the reason when a save that was due failed; it is tried again later.
function SettingsStore.step(self: Store): (boolean, string?)
	local dirtyAt = self._dirtyAt
	if self._locked or not dirtyAt or self._options.clock() - dirtyAt < SAVE_DELAY then
		return true, nil
	end
	return self:save()
end

return SettingsStore
