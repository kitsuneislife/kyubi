--!strict
-- The rules every setting obeys (standards SET-1 to SET-5, SET-9). A game lists its entries
-- once; this module checks the list, validates values and says whether a row has any effect.
-- It holds no values: see settings-store. An entry may only refer to entries declared before
-- it in `shownFor` and `atLeast`, so neither can go in a circle.

export type Option = {
	key: string, -- what is saved; never changes
	label: string, -- what the player reads
	was: { string }?, -- labels older versions saved instead of the key
	about: string?, -- a sentence about this option
	risk: string?, -- as in Entry, for this option only
}

export type Conflict = {
	id: string,
	winner: string, -- this entry's id or the other's
	text: string, -- shown on the row that loses
	rule: string?, -- the standards row it applies, such as "CFL-10"
}

-- True when the choice `id` has one of these keys, or the set `id` holds one of them.
export type Condition = { id: string, is: { string } }

export type Entry = {
	id: string,
	type: "toggle" | "number" | "choice" | "set" | "order" | "key",
	default: any, -- set and order: a list of keys
	label: string,
	desc: string,
	min: number?, -- number
	max: number?,
	step: number?,
	unit: string?,
	options: { Option }?, -- choice, set, order
	needs: { string }?, -- toggles that must be on
	conflicts: { Conflict }?, -- between toggles, or choices that have an "off" option
	page: string?, -- where the UI shows it
	section: string?,
	key: string?, -- toggle: the `key` setting that flips it
	-- choice, set: the game adds options at run time. Saved keys that are not in the list
	-- are kept, because the list may be late or a patch may bring the option back.
	dynamic: boolean?,
	shownFor: { Condition }?, -- shown, and used, while at least one is true; nil: always
	atLeast: { id: string, plus: number }?, -- number: never less than that number plus this
	risk: string?,
	hook: string?, -- the game hook it depends on (LIF-6)
}

export type Schema = {
	entries: { Entry }, -- in the order the UI shows them
	byId: { [string]: Entry },
	losesTo: { [string]: { { id: string, text: string } } },
}

export type RowStatus = {
	enabled: boolean, -- false: the row is disabled, `text` says why
	effective: boolean, -- it does something right now
	shown: boolean, -- false: not part of what the player chose, leave the row out
	text: string?,
}

export type Stranger = { key: string, after: string? }

type Get = (id: string) -> any

local NO_KEY = "None" -- a `key` setting without a key
local MAX_KEY = 200 -- letters; a damaged file must not become a key
local OFF = "off" -- the option of a choice that means "do nothing"

local SettingsSchema = {}

local function optionByKey(entry: Entry, key: any): Option?
	for _, option in entry.options or {} do
		if option.key == key then
			return option
		end
	end
	return nil
end

-- A key this entry may hold.
local function accepts(entry: Entry, key: any): boolean
	return optionByKey(entry, key) ~= nil
		or (entry.dynamic == true and type(key) == "string" and key ~= "" and #key <= MAX_KEY)
end

local function validateNumber(entry: Entry, raw: any): (any, string?)
	if type(raw) ~= "number" then
		return entry.default, "not a number"
	elseif raw ~= raw then
		return entry.default, "not a number (NaN)"
	end
	local min, max, step = entry.min :: number, entry.max :: number, entry.step :: number
	local value = math.clamp(raw, min, max)
	value = min + math.round((value - min) / step) * step
	-- 0.1 steps leave 0.30000000000000004; ten digits are plenty for a setting
	value = tonumber(string.format("%.10g", value)) :: number
	return value, if value == raw then nil else "adjusted to the allowed range"
end

local function validateSet(entry: Entry, raw: any): (any, string?)
	local value: { [string]: boolean } = {}
	local problem: string? = nil
	local source = raw
	if type(source) ~= "table" then
		source, problem = entry.default, "not a list"
	end
	for key: any, member: any in source do
		-- accepts a list of keys (saved) and a map of key to true (runtime)
		local name: any = nil
		if type(key) == "number" then
			name = member
		elseif member == true then
			name = key
		end
		if accepts(entry, name) then
			value[name] = true
		elseif name ~= nil then
			problem = "had an unknown choice"
		end
	end
	return table.freeze(value), problem
end

local function validateOrder(entry: Entry, raw: any): (any, string?)
	local value: { string } = {}
	local problem: string? = nil
	local source = raw
	if type(source) ~= "table" then
		source, problem = {}, "not a list"
	end
	for _, list in { source, entry.default } do
		for _, key: any in ipairs(list :: { any }) do
			if not optionByKey(entry, key) then
				problem = "had an unknown choice"
			elseif not table.find(value, key) then
				table.insert(value, key)
			end
		end
	end
	return table.freeze(value), problem
end

-- The one check every write goes through: load, UI and presets (SET-4). Returns a value
-- that is always usable, and what was wrong when it differs from the input.
function SettingsSchema.validate(entry: Entry, raw: any): (any, string?)
	if entry.type == "toggle" then
		if type(raw) ~= "boolean" then
			return entry.default, "not on or off"
		end
		return raw, nil
	elseif entry.type == "number" then
		return validateNumber(entry, raw)
	elseif entry.type == "choice" then
		if not accepts(entry, raw) then
			return entry.default, "unknown choice"
		end
		return raw, nil
	elseif entry.type == "set" then
		return validateSet(entry, raw)
	elseif entry.type == "order" then
		return validateOrder(entry, raw)
	end
	-- key: an Enum.KeyCode name. The UI only offers real ones.
	if type(raw) ~= "string" or #raw > MAX_KEY or not string.find(raw, "^%a%w*$") then
		return entry.default, "not a key"
	end
	return raw, nil
end

-- The form that goes into the file: sets become lists in the declared order, then by name.
function SettingsSchema.toStored(entry: Entry, value: any): any
	if entry.type ~= "set" then
		return value
	end
	local list: { string } = {}
	for _, option in entry.options or {} do
		if value[option.key] then
			table.insert(list, option.key)
		end
	end
	local others: { string } = {}
	for key in value do
		if not optionByKey(entry, key) then
			table.insert(others, key)
		end
	end
	table.sort(others)
	return table.move(others, 1, #others, #list + 1, list)
end

-- For a saved order: the keys this version does not know, each with the key before it.
function SettingsSchema.splitOrder(entry: Entry, raw: { any }): ({ any }, { Stranger })
	local known: { any }, strangers: { Stranger } = {}, {}
	local previous: string? = nil
	for _, key: any in ipairs(raw) do
		if type(key) == "string" and #key <= MAX_KEY and not optionByKey(entry, key) then
			table.insert(strangers, { key = key, after = previous })
		else
			table.insert(known, key)
		end
		previous = if type(key) == "string" then key else previous
	end
	return known, strangers
end

-- Puts them back after the same neighbours.
function SettingsSchema.joinOrder(order: { string }, strangers: { Stranger }): { string }
	local list = table.clone(order)
	for _, stranger in strangers do
		if not table.find(list, stranger.key) then
			local after = if stranger.after then table.find(list, stranger.after) else nil
			table.insert(list, (after or 0) + 1, stranger.key)
		end
	end
	return list
end

function SettingsSchema.equals(entry: Entry, a: any, b: any): boolean
	if entry.type ~= "set" and entry.type ~= "order" then
		return a == b
	end
	local left, right = SettingsSchema.toStored(entry, a), SettingsSchema.toStored(entry, b)
	return table.concat(left, "\0") == table.concat(right, "\0")
end

local function checkOptions(entry: Entry, fail: (string) -> ())
	local options = entry.options or {}
	if #options == 0 and not (entry.dynamic and entry.type == "set") then
		return fail("has no options")
	end
	local seen: { [string]: boolean } = {}
	for _, option in options do
		if type(option.key) ~= "string" or option.key == "" or seen[option.key] then
			fail("has a missing or repeated option key")
		elseif type(option.label) ~= "string" or option.label == "" then
			fail("has an option without a label: " .. option.key)
		end
		seen[option.key] = true
	end
	return
end

local function checkEntry(entry: Entry)
	local function fail(problem: string): ()
		error(`setting {tostring(entry.id)} {problem}`, 4)
	end
	for _, field in { "id", "label", "desc" } do
		local text = (entry :: any)[field]
		if type(text) ~= "string" or text == "" then
			fail("has no " .. field)
		end
	end
	if entry.type == "number" then
		local min, max, step = entry.min, entry.max, entry.step
		if not min or not max or not step or not (min < max and step > 0) then
			return fail("needs min < max and step > 0")
		end
		local steps = (max - min) / step
		if math.abs(steps - math.round(steps)) > 1e-6 then
			fail("has a max that its steps never reach")
		end
	elseif entry.type == "choice" or entry.type == "set" or entry.type == "order" then
		checkOptions(entry, fail)
	elseif entry.type ~= "toggle" and entry.type ~= "key" then
		fail("has an unknown type: " .. tostring(entry.type))
	end
	if entry.dynamic and entry.type ~= "choice" and entry.type ~= "set" then
		fail("cannot be dynamic")
	elseif entry.type == "choice" and not optionByKey(entry, entry.default) then
		fail("has a default that is not in its options")
	end
	if (entry.type == "set" or entry.type == "order") and type(entry.default) ~= "table" then
		fail("needs a list as default")
	end
	local _, problem = SettingsSchema.validate(entry, entry.default)
	if problem then
		fail("has a bad default: " .. problem)
	end
	return
end

local function checkNeeds(byId: { [string]: Entry }, entry: Entry)
	for _, id in entry.needs or {} do
		local needed = byId[id]
		if not needed or needed.type ~= "toggle" then
			error(`setting {entry.id} needs {id}, which is not a toggle`, 3)
		end
	end
end

-- Whether a setting has an effect depends on what it needs and on what beats it. Neither may
-- lead back to it, which also refuses two entries that each name themselves the winner.
local function checkCircles(schema: Schema)
	local done: { [string]: boolean } = {}
	local function visit(id: string)
		if done[id] == false then
			error("settings depend on each other in a circle: " .. id, 0)
		elseif done[id] then
			return
		end
		done[id] = false
		for _, needed in schema.byId[id].needs or {} do
			visit(needed)
		end
		for _, rival in schema.losesTo[id] do
			visit(rival.id)
		end
		done[id] = true
	end
	for _, entry in schema.entries do
		visit(entry.id)
	end
end

-- `byId` holds only the entries before this one.
local function checkReferences(byId: { [string]: Entry }, entry: Entry)
	for _, condition in entry.shownFor or {} do
		local source = byId[condition.id]
		if not source or (source.type ~= "choice" and source.type ~= "set") then
			error(`setting {entry.id} is shown for {condition.id}, which is no earlier choice or set`, 3)
		end
		for _, key in condition.is do
			if not optionByKey(source, key) then
				error(`setting {entry.id} is shown for {condition.id} = {key}, which does not exist`, 3)
			end
		end
	end
	local rule = entry.atLeast
	if not rule then
		return
	end
	local base = byId[rule.id]
	if not base or base.type ~= "number" or entry.type ~= "number" then
		error(`setting {entry.id} follows {rule.id}, which is no earlier number`, 3)
	end
	-- either one can then move the other without leaving its range or its steps
	local room = (entry.min :: number) - rule.plus - (base.min :: number)
	local step = entry.step :: number
	if
		step ~= base.step
		or room < 0
		or room % step ~= 0
		or (base.max :: number) + rule.plus > (entry.max :: number)
		or entry.default < base.default + rule.plus
	then
		error(`settings {entry.id} and {rule.id} have ranges that do not fit together`, 3)
	end
end

-- Whether it can take part in a conflict: it must be able to be off.
local function canBeOff(entry: Entry): boolean
	return entry.type == "toggle" or (entry.type == "choice" and optionByKey(entry, OFF) ~= nil)
end

-- Checks the list and prepares it. Throws on any mistake, so a bad schema never ships.
function SettingsSchema.new(entries: { Entry }): Schema
	local byId: { [string]: Entry } = {}
	local losesTo: { [string]: { { id: string, text: string } } } = {}
	for _, entry in entries do
		checkEntry(entry)
		if byId[entry.id] then
			error("setting declared twice: " .. entry.id, 2)
		end
		checkReferences(byId, entry)
		byId[entry.id] = entry
		losesTo[entry.id] = {}
	end
	for _, entry in entries do
		checkNeeds(byId, entry)
		if entry.key and (entry.type ~= "toggle" or not byId[entry.key] or byId[entry.key].type ~= "key") then
			error(`setting {entry.id} must be a toggle and {entry.key} a key`, 2)
		end
		for _, conflict in entry.conflicts or {} do
			local other = byId[conflict.id]
			if not other or other == entry or not canBeOff(other) or not canBeOff(entry) then
				error(`setting {entry.id} conflicts with {conflict.id}: both must be able to be off`, 2)
			elseif conflict.winner ~= entry.id and conflict.winner ~= conflict.id then
				error(`setting {entry.id}: the winner must be one of the two`, 2)
			elseif type(conflict.text) ~= "string" or conflict.text == "" then
				error(`setting {entry.id}: the conflict has no text`, 2)
			end
			local loser = if conflict.winner == entry.id then conflict.id else entry.id
			table.insert(losesTo[loser], { id = conflict.winner, text = conflict.text })
		end
	end
	local schema: Schema = { entries = entries, byId = byId, losesTo = losesTo }
	checkCircles(schema)
	return schema
end

-- Whether what the player chose elsewhere makes this entry matter. A condition on an entry
-- that is itself left out does not count.
local function isShown(schema: Schema, entry: Entry, get: Get): boolean
	if not entry.shownFor then
		return true
	end
	for _, condition in entry.shownFor do
		local source = schema.byId[condition.id]
		local value = get(source.id)
		for _, key in condition.is do
			local holds = if source.type == "set" then value[key] == true else value == key
			if holds and isShown(schema, source, get) then
				return true
			end
		end
	end
	return false
end

local function isOn(entry: Entry, value: any): boolean
	if entry.type == "toggle" then
		return value == true
	end
	return not canBeOff(entry) or value ~= OFF
end

-- Keeps every `atLeast` true when `id` becomes `value`: the changed setting stays as the
-- player put it and the others move. Without an id it repairs loaded values. Returns the
-- new values by id, `id` included.
function SettingsSchema.settle(schema: Schema, get: Get, id: string?, value: any): { [string]: any }
	local changed: { [string]: any } = {}
	local function read(key: string): any
		local new = changed[key]
		return if new == nil then get(key) else new
	end
	if id then
		changed[id] = value
		local entry = schema.byId[id]
		while entry.atLeast do
			local rule = entry.atLeast
			local limit = read(entry.id) - rule.plus
			if read(rule.id) > limit then
				changed[rule.id] = limit
			end
			entry = schema.byId[rule.id]
		end
	end
	for _, entry in schema.entries do
		local rule = entry.atLeast
		if rule and read(entry.id) < read(rule.id) + rule.plus then
			changed[entry.id] = read(rule.id) + rule.plus
		end
	end
	return changed
end

-- The text to show when something the entry depends on is off or missing.
local function blockedText(schema: Schema, entry: Entry, get: Get, missing: { [string]: string }): string?
	local hook = entry.hook
	if hook and missing[hook] then
		return missing[hook]
	end
	for _, id in entry.needs or {} do
		local needed = schema.byId[id]
		local deeper = blockedText(schema, needed, get, missing)
		if deeper then
			return deeper
		elseif get(id) ~= true then
			return `Turn on "{needed.label}" first`
		end
	end
	return nil
end

-- The text of the conflict that takes its effect away, its own or one of a toggle it needs.
local function beatenText(schema: Schema, entry: Entry, get: Get, missing: { [string]: string }): string?
	for _, rival in schema.losesTo[entry.id] do
		local other = schema.byId[rival.id]
		if
			isOn(other, get(rival.id))
			and isShown(schema, other, get)
			and not blockedText(schema, other, get, missing)
		then
			return rival.text
		end
	end
	for _, id in entry.needs or {} do
		local text = beatenText(schema, schema.byId[id], get, missing)
		if text then
			return text
		end
	end
	return nil
end

-- What the row shows. `missing` maps an absent hook to its sentence.
function SettingsSchema.status(schema: Schema, id: string, get: Get, missing: { [string]: string }?): RowStatus
	local entry = schema.byId[id]
	if not entry then
		error("unknown setting: " .. tostring(id), 2)
	end
	local hooks = missing or {}
	local shown = isShown(schema, entry, get)
	local blocked = blockedText(schema, entry, get, hooks)
	if blocked then
		return { enabled = false, effective = false, shown = shown, text = blocked }
	end
	local on = shown and isOn(entry, get(id))
	local beaten = if on then beatenText(schema, entry, get, hooks) else nil
	return { enabled = true, effective = on and beaten == nil, shown = shown, text = beaten }
end

-- Migration 0 to 1. Version 0 is the flat file of the old hub: id to value, with choices
-- saved by label. Labels become keys; everything else passes through to validation.
function SettingsSchema.migrateLabels(schema: Schema): (values: { [string]: any }) -> { [string]: any }
	local function toKey(entry: Entry, saved: any): any
		if optionByKey(entry, saved) then
			return saved
		end
		for _, option in entry.options or {} do
			if option.label == saved or (option.was and table.find(option.was, saved)) then
				return option.key
			end
		end
		return saved
	end
	return function(values)
		local out = table.clone(values)
		for id, saved in values do
			local entry = schema.byId[id]
			if entry and entry.options then
				if type(saved) == "table" then
					local list = {}
					for index, member in ipairs(saved) do
						list[index] = toKey(entry, member)
					end
					out[id] = list
				else
					out[id] = toKey(entry, saved)
				end
			end
		end
		return out
	end
end

SettingsSchema.NO_KEY = NO_KEY
SettingsSchema.OFF = OFF

return SettingsSchema
