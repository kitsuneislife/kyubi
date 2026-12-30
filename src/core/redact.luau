--!strict
-- Takes names, ids, tokens and addresses out of a text before the debug log keeps it (PRV-4).
-- It knows the players it was told about; the rest it finds by shape. When in doubt it removes:
-- a log that lost a word is still useful, a log with someone's name in it is not.

export type Person = { name: string, displayName: string, userId: number }

type RedactData = {
	_names: { string }, -- longest first, so "Kitsune" does not break "KitsuneLife"
	_known: { [string]: boolean },
	_ids: { [string]: boolean },
}

local Redact = {}
Redact.__index = Redact

export type Redact = typeof(setmetatable({} :: RedactData, Redact))

local MIN_NAME = 3 -- the shortest name Roblox accepts
local MIN_ID = 1000 -- below this an id cannot be told from a count or a distance
local HEX = "%x"
local GUID = table.concat({ HEX:rep(8), HEX:rep(4), HEX:rep(4), HEX:rep(4), HEX:rep(12) }, "%-")
local TOKEN = ("[%w_%-]"):rep(32) .. "[%w_%-]*"
local LONG_NUMBER = ("%d"):rep(8) .. "%d*"
local ASSET = "rbxassetid://"

function Redact.new(): Redact
	return setmetatable({ _names = {}, _known = {}, _ids = {} } :: RedactData, Redact)
end

function Redact._learnName(self: Redact, name: any)
	if type(name) ~= "string" or #name < MIN_NAME or self._known[name] then
		return
	end
	self._known[name] = true
	table.insert(self._names, name)
	table.sort(self._names, function(a: string, b: string): boolean
		return #a > #b
	end)
end

-- Remembers a player for the rest of the session: a line may name someone who already left.
function Redact.learn(self: Redact, person: Person)
	self:_learnName(person.name)
	self:_learnName(person.displayName)
	if type(person.userId) == "number" and person.userId >= MIN_ID then
		self._ids[("%d"):format(person.userId)] = true
	end
end

local function isWordByte(byte: number?): boolean
	if not byte then
		return false
	end
	return byte >= 128 or byte == 95 or string.find(string.char(byte), "%w") ~= nil
end

local function maskName(text: string, name: string): string
	local from = string.find(text, name, 1, true)
	if not from then
		return text
	end
	local parts: { string } = {}
	local done = 1
	while from do
		local after = from + #name
		if isWordByte(string.byte(text, from - 1)) or isWordByte(string.byte(text, after)) then
			table.insert(parts, string.sub(text, done, from))
			done = from + 1
		else
			table.insert(parts, string.sub(text, done, from - 1))
			table.insert(parts, "[player]")
			done = after
		end
		from = string.find(text, name, done, true)
	end
	table.insert(parts, string.sub(text, done))
	return table.concat(parts)
end

function Redact.clean(self: Redact, text: string): string
	local cookie = string.find(text, "_|WARNING", 1, true)
	if cookie then
		text = string.sub(text, 1, cookie - 1) .. "[secret]"
	end
	for _, name in self._names do
		text = maskName(text, name)
	end
	if string.find(text, "[/\\]") then
		text = string.gsub(text, "(%a+://[^%s?#]*)[?#]%S*", "%1")
		text = string.gsub(text, "([Uu]sers[/\\]+)[^/\\%s]+", "%1[user]")
		text = string.gsub(text, "(/home/)[^/%s]+", "%1[user]")
	end
	if not string.find(text, "%d") and #text < 32 then
		return text
	end
	text = string.gsub(text, GUID, "[id]")
	text = string.gsub(text, TOKEN, "[secret]")
	text = string.gsub(text, "%f[%d]%d%d?%d?%.%d%d?%d?%.%d%d?%d?%.%d%d?%d?%f[^%d]", "[ip]")
	if next(self._ids) then
		text = string.gsub(text, "%d+", function(digits: string): string
			return if self._ids[digits] then "[id]" else digits
		end)
	end
	if string.find(text, LONG_NUMBER) then
		local source = text
		text = string.gsub(source, "()(" .. LONG_NUMBER .. ")", function(at: any, digits: any): string
			return if string.sub(source, at - #ASSET, at - 1) == ASSET then digits else "[id]"
		end :: any)
	end
	return text
end

return Redact
