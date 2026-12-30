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
		if value == 0 and string.find(setting.desc or "", "0 means no limit", 1, true) then
			return "No limit"
		end
		return Format.number(value) .. (setting.unit or "")
	elseif kind == "choice" then
		return names(options, value)[1] or tostring(value)
	elseif kind == "set" then
		local list = names(options, value)
		if #list == 0 then
			return "None"
		elseif #list == #options then
			return "All " .. #options
		end
		return if #list < 3 then table.concat(list, ", ") else #list .. " of " .. #options .. " chosen"
	elseif kind == "key" then
		return Format.key(value)
	end
	return tostring(value)
end

-- Reasons come from several modules; on screen each one ends like a sentence.
function Format.sentence(text: string): string
	return if string.find(text, "[%.%?!]$") then text else text .. "."
end

return Format
