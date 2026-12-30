-- JSON for the fake HttpService.
local Json = {}

local ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
local UNESCAPES = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ["/"] = "/", ['"'] = '"', ["\\"] = "\\" }

local function quote(s: string): string
	return '"'
		.. string.gsub(s, '[%c"\\]', function(c)
			return ESCAPES[c] or string.format("\\u%04x", string.byte(c))
		end)
		.. '"'
end

function Json.encode(v): string
	local t = type(v)
	if v == nil then
		return "null"
	elseif t == "string" then
		return quote(v)
	elseif t == "boolean" then
		return tostring(v)
	elseif t == "number" then
		return if v % 1 == 0 and math.abs(v) < 1e15 then string.format("%d", v) else string.format("%.17g", v)
	elseif t == "table" and type(getmetatable(v)) ~= "string" then
		local parts = {}
		if #v > 0 or next(v) == nil then
			for i = 1, #v do
				parts[i] = Json.encode(v[i])
			end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		for key, item in v do
			table.insert(parts, quote(tostring(key)) .. ":" .. Json.encode(item))
		end
		table.sort(parts)
		return "{" .. table.concat(parts, ",") .. "}"
	end
	return "null" -- what Roblox writes for a value JSON cannot hold
end

function Json.decode(s: string)
	local pos = 1
	local value
	local function fail(): never
		error("Can't parse JSON", 0)
	end
	local function skip()
		pos = string.find(s, "%S", pos) or #s + 1
	end
	local function str()
		local out = {}
		pos += 1
		while true do
			local a = string.find(s, '["\\]', pos) or fail()
			table.insert(out, string.sub(s, pos, a - 1))
			if string.sub(s, a, a) == '"' then
				pos = a + 1
				return table.concat(out)
			end
			local c = string.sub(s, a + 1, a + 1)
			if c == "u" then
				table.insert(out, utf8.char(tonumber(string.sub(s, a + 2, a + 5), 16) or fail()))
				pos = a + 6
			else
				table.insert(out, UNESCAPES[c] or fail())
				pos = a + 2
			end
		end
	end
	local function list(close: string, item)
		pos += 1
		skip()
		if string.sub(s, pos, pos) == close then
			pos += 1
			return
		end
		while true do
			item()
			skip()
			local c = string.sub(s, pos, pos)
			pos += 1
			if c == close then
				return
			elseif c ~= "," then
				fail()
			end
		end
	end
	function value()
		skip()
		local c = string.sub(s, pos, pos)
		if c == "{" then
			local out = {}
			list("}", function()
				skip()
				if string.sub(s, pos, pos) ~= '"' then
					fail()
				end
				local key = str()
				skip()
				if string.sub(s, pos, pos) ~= ":" then
					fail()
				end
				pos += 1
				out[key] = value()
			end)
			return out
		elseif c == "[" then
			local out = {}
			local n = 0
			list("]", function()
				n += 1
				out[n] = value()
			end)
			return out
		elseif c == '"' then
			return str()
		end
		for word, v in { ["true"] = true, ["false"] = false } do
			if string.sub(s, pos, pos + #word - 1) == word then
				pos += #word
				return v
			end
		end
		if string.sub(s, pos, pos + 3) == "null" then
			pos += 4
			return nil
		end
		local a, b = string.find(s, "^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
		local n = a and tonumber(string.sub(s, a, b))
		if not n then
			return fail()
		end
		pos = b + 1
		return n
	end
	local out = value()
	skip()
	if pos <= #s then
		fail()
	end
	return out
end

return Json
