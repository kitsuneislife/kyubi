--!strict
-- Takes names, ids, tokens and addresses out of a text before the debug log keeps it (PRV-4).
-- It knows the players it was told about; the rest it finds by shape. When in doubt it removes:
-- a log that lost a word is still useful, a log with someone's name in it is not.

export type Person = { name: string, displayName: string, userId: number }

type Name = { text: string, account: boolean }
type RedactData = {
	_names: { Name }, -- longest first, so "Kitsune" does not break "KitsuneLife"
	_known: { [string]: Name },
	_ids: { [string]: boolean },
}

local Redact = {}
Redact.__index = Redact

export type Redact = typeof(setmetatable({} :: RedactData, Redact))

local MIN_NAME = 3 -- the shortest name Roblox accepts
local MIN_INSIDE = 5 -- an account name this long is also taken out of a longer word, such as an instance name
local MIN_ID = 1000 -- below this an id cannot be told from a count or a distance
local HEX = "%x"
local GUID = table.concat({ HEX:rep(8), HEX:rep(4), HEX:rep(4), HEX:rep(4), HEX:rep(12) }, "%-")
local TOKEN = ("[%w_%-]"):rep(32) .. "[%w_%-]*"
local LONG_NUMBER = ("%d"):rep(8) .. "%d*"
local ASSET = "rbxassetid://"
local SECRETS = { "token", "secret", "password", "authorization", "cookie", "apikey", "api_key", "api-key" }

function Redact.new(): Redact
	return setmetatable({ _names = {}, _known = {}, _ids = {} } :: RedactData, Redact)
end

-- An account name is found in any capitals. A display name can be an ordinary word, so only as written.
function Redact._learnName(self: Redact, name: any, account: boolean)
	if type(name) ~= "string" or #name < MIN_NAME then
		return
	end
	local text = if account then string.lower(name) else name
	local known = self._known[text]
	if known then
		known.account = known.account or account
		return
	end
	local new: Name = { text = text, account = account }
	self._known[text] = new
	table.insert(self._names, new)
	table.sort(self._names, function(a: Name, b: Name): boolean
		return #a.text > #b.text
	end)
end

-- Remembers a player for the rest of the session: a line may name someone who already left.
function Redact.learn(self: Redact, person: Person)
	self:_learnName(person.name, true)
	self:_learnName(person.displayName, false)
	if type(person.userId) == "number" and person.userId >= MIN_ID then
		self._ids[("%d"):format(person.userId)] = true
	end
end

-- Letters and digits only: "_" and what is not ASCII (quotes, dashes, emoji) also end a name.
local function isWordByte(byte: number?): boolean
	return byte ~= nil and string.find(string.char(byte), "%w") ~= nil
end

-- `shown` is `text`, in lower case for an account name.
local function maskName(text: string, shown: string, name: Name): string
	local from = string.find(shown, name.text, 1, true)
	local inside = name.account and #name.text >= MIN_INSIDE
	local parts: { string } = {}
	local done = 1
	while from do
		local after = from + #name.text
		if not inside and (isWordByte(string.byte(text, from - 1)) or isWordByte(string.byte(text, after))) then
			table.insert(parts, string.sub(text, done, from))
			done = from + 1
		else
			table.insert(parts, string.sub(text, done, from - 1))
			table.insert(parts, "[player]")
			done = after
		end
		from = string.find(shown, name.text, done, true)
	end
	table.insert(parts, string.sub(text, done))
	return table.concat(parts)
end

-- Only the host stays: a path can be a webhook or hold a key.
local function maskLink(scheme: string, rest: string): string
	if string.find(scheme, "^rbx") then
		return scheme .. "://" .. (string.match(rest, "^[^?#]*") :: string)
	end
	local host = string.match(rest, "^[^/\\?#]*") :: string
	return scheme .. "://" .. string.gsub(host, "^.*@", "") .. (if #host < #rest then "/..." else "")
end

-- What follows "token=", "password: " and the like, up to a space, quote or separator.
local function maskSecret(text: string, word: string): string
	local parts: { string } = {}
	local done = 1
	while true do
		local shown = string.lower(text)
		local at = string.find(shown, word, done, true)
		if not at then
			break
		end
		local last = at + #word - 1
		local _, start = string.find(shown, "^[\"']?%s*[=:]%s*[\"']?", last + 1)
		if start then
			local _, bearer = string.find(shown, "^%a+%s+", start + 1)
			local from = if bearer and word == "authorization" then bearer + 1 else start + 1
			local stop = string.find(text, "[%s\"',;&]", from) or #text + 1
			table.insert(parts, string.sub(text, done, start) .. "[secret]")
			done = stop
		else
			table.insert(parts, string.sub(text, done, last))
			done = last + 1
		end
	end
	table.insert(parts, string.sub(text, done))
	return table.concat(parts)
end

function Redact.clean(self: Redact, text: string): string
	local cookie = string.find(text, "_|WARNING", 1, true)
	if cookie then
		text = string.sub(text, 1, cookie - 1) .. "[secret]"
	end
	local lower = string.lower(text)
	for _, name in self._names do
		local shown = if name.account then lower else text
		if string.find(shown, name.text, 1, true) then
			text = maskName(text, shown, name)
			lower = string.lower(text)
		end
	end
	if string.find(text, "[/\\]") then
		text = string.gsub(text, "(%a+)://([^%s\"'<>]+)", maskLink :: any)
		text = string.gsub(text, "(discord%w*%.%a+)/%S+", "%1/...")
		-- an account name may hold spaces: up to the next slash, else one word
		text = string.gsub(text, "([Uu]sers[/\\]+)([^/\\:*?\"<>|]+)([/\\]?)", function(before: any, name: any, slash: any): string
			return before .. "[user]" .. (if slash ~= "" then slash else string.match(name, "%s.*$") or "")
		end :: any)
		text = string.gsub(text, "(/home/)[^/%s]+", "%1[user]")
	end
	if string.find(text, "@", 1, true) then
		text = string.gsub(text, "[%w%._%+%-]+@[%w%-]+%.[%w%.%-]+", "[mail]")
	end
	for _, word in SECRETS do
		if string.find(lower, word, 1, true) then
			text = maskSecret(text, word)
		end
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
