--!strict
-- The player's settings: loaded and checked before anything can read them, saved a moment
-- after a change (standards SET-4 to SET-6). `open` is the only way to get a store, so no
-- feature can start on values that were not loaded.
--
-- File, version 1 and up: { "schema": n, "values": { id: value } }. Version 0 is the old
-- hub's flat { id: value }. Only what the player changed is in it, so a better default still
-- reaches everyone else. Ids and order keys this version does not know are kept as they are.
-- After each save the same text goes to a second file, used when the first one is broken.
-- One store per file: of two, the last to save wins.

local Schema = require("./settings-schema")

local SAVE_DELAY = 1.5 -- seconds after the last change, as in the old hub
local MAX_BACKUPS = 20
local GOOD_SUFFIX = ".last-good"
local NEWER = "Your settings were saved by a newer kyubi. Run the script again to update."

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

-- One option as the UI shows it. Not available: chosen before, or listed here, but the
-- game does not offer it now.
export type Offer = { key: string, label: string, available: boolean, about: string?, risk: string? }

type Listener = (value: any, id: string) -> ()

type StoreData = {
	_options: Options,
	_values: Values, -- what the player changed, validated
	_defaults: Values,
	_unknown: Values,
	_strangers: { [string]: { Schema.Stranger } }, -- unknown keys of saved orders
	_missing: { [string]: string },
	_live: { [string]: { Schema.Option } }, -- options the game gave, by setting
	_listeners: { [string]: { Listener } },
	_locked: string?,
	_dirtyAt: number?,
}

local SettingsStore = {}
SettingsStore.__index = SettingsStore

export type Store = typeof(setmetatable({} :: StoreData, SettingsStore))

-- "a.json" and ".good" give "a.good.json".
local function beside(path: string, suffix: string): string
	local base, extension = string.match(path, "^(.*)(%.%w+)$")
	return `{base or path}{suffix}{extension or ""}`
end

-- Puts a copy of a broken file next to it. Executors have no rename.
local function backUp(files: Files, path: string, text: string): string?
	for index = 1, MAX_BACKUPS do
		local target = beside(path, if index == 1 then ".corrupt" else `.corrupt-{index}`)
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

-- Text to values of this version. Nil when it makes no sense; the second result is the
-- version it had, also when that is newer than this build.
function SettingsStore._parse(self: Store, text: string): (Values?, number?)
	local options = self._options
	-- throws on text that is not JSON, for example a half-written file
	local decoded, document = pcall(options.json.decode, text)
	local version: number?, found: Values? = nil, nil
	if decoded then
		version, found = unwrap(document)
	end
	if not version or not found then
		return nil, nil
	elseif version > options.version then
		return nil, version
	end
	local saved = found :: Values
	local values = saved
	for step = version, options.version - 1 do
		-- a migration may meet a shape nobody expected
		local ok, migrated = pcall(options.migrations[step], values)
		if not ok or type(migrated) ~= "table" then
			return nil, nil
		end
		values = migrated
	end
	if version == 0 and next(saved) ~= nil and not self:_recognises(saved, values) then
		return nil, nil
	end
	return values, version
end

-- Version 0 has no mark of its own, so any JSON looks like it. It is ours when it has an id
-- we know or one that a migration used up.
function SettingsStore._recognises(self: Store, saved: Values, values: Values): boolean
	for id in saved do
		if values[id] == nil then
			return true
		end
	end
	for id in values do
		if self._options.schema.byId[id] then
			return true
		end
	end
	return false
end

function SettingsStore._recover(self: Store, files: Files, text: string): Report
	local path = self._options.path
	local backup = backUp(files, path, text)
	if not backup then
		return self:_lock("Your settings file is damaged and could not be copied.")
	end
	-- there may be no such file
	local read, goodText = pcall(files.read, beside(path, GOOD_SUFFIX))
	local good: Values?, version: number? = nil, nil
	if read and type(goodText) == "string" then
		good, version = self:_parse(goodText)
	end
	if version and version > self._options.version then
		return self:_lock(NEWER)
	end
	local adjusted = if good then self:_accept(good) else {}
	local saved, err = self:save()
	if not saved then
		return self:_lock("Your settings file is damaged and could not be replaced: " .. tostring(err))
	end
	return {
		status = "recovered",
		message = `Your settings file was damaged. {if good then "The last good copy is" else "Defaults are"} in use; the old file is {backup}.`,
		adjusted = adjusted,
	}
end

function SettingsStore._accept(self: Store, values: Values): { string }
	local adjusted: { string } = {}
	for id, raw in values do
		local entry = self._options.schema.byId[id]
		if entry then
			local known = raw
			if entry.type == "order" and type(raw) == "table" then
				known, self._strangers[id] = Schema.splitOrder(entry, raw)
			end
			local value, problem = Schema.validate(entry, known)
			self._values[id] = value
			if problem then
				table.insert(adjusted, id)
			end
		elseif type(id) == "string" then
			self._unknown[id] = raw
		end
	end
	local moved = Schema.settle(self._options.schema, function(id)
		return self:get(id)
	end)
	for id, value in moved do
		self._values[id] = value
		if not table.find(adjusted, id) then
			table.insert(adjusted, id)
		end
	end
	table.sort(adjusted)
	return adjusted
end

function SettingsStore._load(self: Store): Report
	local options = self._options
	local files = options.files
	if not files or not files.exists or not files.read or not files.write then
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
	local values, version = self:_parse(text)
	if version and version > options.version then
		return self:_lock(NEWER)
	elseif not version or not values then
		return self:_recover(files, text)
	end
	local adjusted = self:_accept(values)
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
		_strangers = {},
		_missing = {},
		_live = {},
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
	-- other settings may have to follow, such as "return at" after "retreat below"
	local changed = Schema.settle(self._options.schema, function(key)
		return self:get(key)
	end, id, value)
	for key, new in changed do
		self._values[key] = new
	end
	self._dirtyAt = self._options.clock()
	for key in changed do
		self:_notify(key)
	end
	return value, problem
end

function SettingsStore._notify(self: Store, id: string)
	local list = self._listeners[id] or {}
	for _, listener in table.clone(list) do
		if not table.find(list, listener) then
			continue -- an earlier listener stopped it
		end
		-- one broken row must not keep the others from updating
		local ok, err = pcall(listener, self:get(id), id)
		local onError = self._options.onError
		if not ok and onError then
			pcall(onError, id, err) -- nor may a broken reporter
		end
	end
end

local function declared(entry: Schema.Entry, key: string): Schema.Option?
	for _, option in entry.options or {} do
		if option.key == key then
			return option
		end
	end
	return nil
end

-- The option of the game that a saved key means: the same key, or one whose label or older
-- label is what was saved or what this version calls it.
local function liveOption(entry: Schema.Entry, live: { Schema.Option }, key: string): Schema.Option?
	local known = declared(entry, key)
	local function sameName(name: string): boolean
		return name == key
			or (known ~= nil and (name == known.label or (known.was ~= nil and table.find(known.was, name) ~= nil)))
	end
	for _, option in live do
		if option.key == key then
			return option
		end
	end
	for _, option in live do
		if sameName(option.label) then
			return option
		end
		for _, name in option.was or {} do
			if sameName(name) then
				return option
			end
		end
	end
	return nil
end

-- Gives a dynamic setting the options the game has now; nil when the list is not known.
-- Values saved by name get the game's key. Nothing the player chose is ever dropped.
function SettingsStore.setLiveOptions(self: Store, id: string, options: { Schema.Option }?)
	local entry = self:_entry(id)
	if not entry.dynamic then
		error("setting has a fixed list: " .. id, 2)
	end
	if not options then
		self._live[id] = nil
		return
	end
	local live: { Schema.Option } = {}
	local seen: { [string]: boolean } = {}
	for _, option in options do
		-- comes from the game, so one odd entry must not cost the rest
		if type(option.key) == "string" and option.key ~= "" and type(option.label) == "string" and not seen[option.key] then
			seen[option.key] = true
			table.insert(live, option)
		end
	end
	self._live[id] = live
	local function translate(value: any): any
		if entry.type == "choice" then
			local option = liveOption(entry, live, value)
			return if option then option.key else value
		end
		local out: { [string]: boolean } = {}
		for key in value do
			local option = liveOption(entry, live, key)
			out[if option then option.key else key] = true
		end
		return table.freeze(out)
	end
	local before = self:get(id)
	self._defaults[id] = translate(self._defaults[id])
	local saved = self._values[id]
	if saved ~= nil then
		local new = translate(saved)
		if not Schema.equals(entry, saved, new) then
			self._values[id] = new
			self._dirtyAt = self._options.clock()
		end
	end
	if not Schema.equals(entry, before, self:get(id)) then
		self:_notify(id)
	end
end

-- The options to show for a choice, set or order: the game's, then the listed ones it lacks,
-- then what the player chose that nobody lists any more.
function SettingsStore.optionsFor(self: Store, id: string): { Offer }
	local entry = self:_entry(id)
	local live = self._live[id]
	local offers: { Offer } = {}
	local shown: { [string]: boolean } = {}
	local function offer(key: string, option: Schema.Option?, available: boolean)
		if not shown[key] then
			shown[key] = true
			table.insert(offers, {
				key = key,
				label = if option then option.label else key,
				available = available,
				about = if option then option.about else nil,
				risk = if option then option.risk else nil,
			})
		end
	end
	for _, option in live or {} do
		offer(option.key, option, true)
	end
	for _, option in entry.options or {} do
		if not live then
			offer(option.key, option, true)
		elseif not liveOption(entry, live, option.key) then
			offer(option.key, option, false)
		end
	end
	if entry.dynamic then
		local value = self:get(id)
		for _, key in if entry.type == "set" then Schema.toStored(entry, value) else { value } do
			offer(key, nil, false)
		end
	end
	return offers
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

-- Whether the row belongs on screen, is usable, has an effect now, and why not (SET-9).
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
	for id, strangers in self._strangers do
		values[id] = Schema.joinOrder(values[id], strangers)
	end
	-- the disk may be full or the executor may refuse; the change stays due
	local ok, err = pcall(function()
		local text = options.json.encode({ schema = options.version, values = values })
		files.write(options.path, text)
		if files.read(options.path) ~= text then
			error("the file does not hold what was written", 0)
		end
		-- only a spare: the settings are saved even when this one fails
		pcall(files.write, beside(options.path, GOOD_SUFFIX), text)
	end)
	if not ok then
		self._dirtyAt = options.clock()
		return false, tostring(err)
	end
	self._dirtyAt = nil
	return true, nil
end

-- Saves a change that is still waiting, when the script closes.
function SettingsStore.flush(self: Store): (boolean, string?)
	if not self._dirtyAt then
		return true, nil
	end
	return self:save()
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
