--!strict
-- Turns values into the words a player reads. Pure.
local Schema = require("../core/settings-schema")

local Format = {}

-- 250000 reads "250,000"; 0.50 reads "0.5".
function Format.number(n: number): string
	local whole, rest = string.match(string.format("%.2f", math.abs(n)), "^(%d+)(%.%d+)$")
	local grouped = string.reverse((string.gsub(string.reverse(whole :: string), "(%d%d%d)", "%1,")))
	local decimals = string.gsub(string.gsub(rest :: string, "0+$", ""), "%.$", "")
	return (if n < 0 then "-" else "") .. string.gsub(grouped, "^,", "") .. decimals
end

function Format.key(name: string?): string
	if name == nil or name == Schema.NO_KEY then
		return "No key"
	end
	return (string.gsub(name, "(%l)(%u)", "%1 %2"))
end

local function names(options: { any }, value: any): { string }
	local list = {}
	for _, option in options do
		if value == option.key or (type(value) == "table" and value[option.key]) then
			table.insert(list, option.label)
		end
	end
	return list
end

-- options: the ones on offer now, when they are not the declared ones.
function Format.value(setting: any, value: any, offered: { any }?): string
	local kind = setting.type
	local options = offered or setting.options
	if kind == "toggle" then
		return if value then "On" else "Off"
	elseif kind == "number" then
		local unit = setting.unit
		if not unit then
			return Format.number(value)
		end
		return Format.number(value) .. (if string.sub(unit, 1, 1) == "%" then "" else " ") .. unit
	elseif kind == "choice" then
		return names(options, value)[1] or tostring(value)
	elseif kind == "set" then
		local count = #names(options, value)
		if count == 0 then
			return "None"
		end
		return if count == #options then "All" else count .. " of " .. #options
	elseif kind == "key" then
		return Format.key(value)
	end
	return tostring(value)
end

-- "Default: 5 studs." Short lists are spelled out, since "2 of 6" does not say which.
function Format.default(setting: any): string?
	if setting.default == nil then
		return nil
	end
	local value = Schema.validate(setting, setting.default)
	local text = Format.value(setting, value)
	if setting.type == "set" then
		local list = names(setting.options, value)
		if #list > 0 and #list < 4 and #list < #setting.options then
			text = table.concat(list, ", ")
		end
	end
	if setting.type == "toggle" or text == "All" or text == "None" or text == "No key" then
		text = string.lower(text)
	end
	return "Default: " .. text .. "."
end

-- Reasons come from several modules; on screen each one ends like a sentence.
function Format.sentence(text: string): string
	return if string.find(text, "[%.%?!]$") then text else text .. "."
end

function Format.duration(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	if s >= 3600 then
		return string.format("%d:%02d:%02d", s // 3600, s // 60 % 60, s % 60)
	end
	return string.format("%d:%02d", s // 60, s % 60)
end

function Format.escape(text: string): string
	local out = string.gsub(text, "&", "&amp;")
	out = string.gsub(out, "<", "&lt;")
	return (string.gsub(out, ">", "&gt;"))
end

return Format
