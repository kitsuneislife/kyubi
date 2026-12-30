--!strict
-- The rules every setting obeys (standards SET-1 to SET-5, SET-9). A game lists its entries
-- once; this module checks the list, validates values and says whether a row has any effect.
-- It holds no values: see settings-store.

export type Option = {
	key: string, -- what is saved; never changes
	label: string, -- what the player reads
	was: { string }?, -- labels older versions saved instead of the key
}

export type Conflict = {
	id: string,
	winner: string, -- this entry's id or the other's
	text: string, -- shown on the row that loses
}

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
	conflicts: { Conflict }?,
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
	text: string?,
}

type Get = (id: string) -> any

local NO_KEY = "None" -- a `key` setting without a key

local SettingsSchema = {}

local function optionByKey(entry: Entry, key: any): Option?
	for _, option in entry.options or {} do
		if option.key == key then
			return option
		end
	end
	return nil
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
		local option = optionByKey(entry, name)
		if option then
			value[option.key] = true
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
		if not optionByKey(entry, raw) then
			return entry.default, "unknown choice"
		end
		return raw, nil
	elseif entry.type == "set" then
		return validateSet(entry, raw)
	elseif entry.type == "order" then
		return validateOrder(entry, raw)
	end
	-- key: an Enum.KeyCode name. The UI only offers real ones.
	if type(raw) ~= "string" or not string.find(raw, "^%a%w*$") then
		return entry.default, "not a key"
	end
	return raw, nil
end

-- The form that goes into the file: sets become lists in the declared order.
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
	local options = entry.options
	if not options or #options == 0 then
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
	if (entry.type == "set" or entry.type == "order") and type(entry.default) ~= "table" then
		fail("needs a list as default")
	end
	local _, problem = SettingsSchema.validate(entry, entry.default)
	if problem then
		fail("has a bad default: " .. problem)
	end
	return
end

local function checkNeeds(byId: { [string]: Entry }, entry: Entry, path: { string })
	if table.find(path, entry.id) then
		error("settings need each other in a circle: " .. entry.id, 3)
	end
	table.insert(path, entry.id)
	for _, id in entry.needs or {} do
		local needed = byId[id]
		if not needed or needed.type ~= "toggle" then
			error(`setting {entry.id} needs {id}, which is not a toggle`, 3)
		end
		checkNeeds(byId, needed, path)
	end
	table.remove(path)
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
		byId[entry.id] = entry
		losesTo[entry.id] = {}
	end
	for _, entry in entries do
		checkNeeds(byId, entry, {})
		for _, conflict in entry.conflicts or {} do
			local other = byId[conflict.id]
			if not other or other == entry or other.type ~= "toggle" or entry.type ~= "toggle" then
				error(`setting {entry.id} conflicts with {conflict.id}: both must be toggles`, 2)
			elseif conflict.winner ~= entry.id and conflict.winner ~= conflict.id then
				error(`setting {entry.id}: the winner must be one of the two`, 2)
			elseif type(conflict.text) ~= "string" or conflict.text == "" then
				error(`setting {entry.id}: the conflict has no text`, 2)
			end
			local loser = if conflict.winner == entry.id then conflict.id else entry.id
			table.insert(losesTo[loser], { id = conflict.winner, text = conflict.text })
		end
	end
	return { entries = entries, byId = byId, losesTo = losesTo }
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

-- What the row shows. `missing` maps an absent hook to its sentence.
function SettingsSchema.status(schema: Schema, id: string, get: Get, missing: { [string]: string }?): RowStatus
	local entry = schema.byId[id]
	if not entry then
		error("unknown setting: " .. tostring(id), 2)
	end
	local hooks = missing or {}
	local blocked = blockedText(schema, entry, get, hooks)
	if blocked then
		return { enabled = false, effective = false, text = blocked }
	end
	local on = entry.type ~= "toggle" or get(id) == true
	if on then
		for _, rival in schema.losesTo[id] do
			if get(rival.id) == true and not blockedText(schema, schema.byId[rival.id], get, hooks) then
				return { enabled = true, effective = false, text = rival.text }
			end
		end
	end
	return { enabled = true, effective = on, text = nil }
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

return SettingsSchema
