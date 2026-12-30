-- The table of known places. Run: luau tests/places_spec.luau
local Places = require("../src/games/calamity/places")

local passed, failed = 0, 0
local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end
local function eq(actual: any, expected: any, what: string?)
	if actual ~= expected then
		error((what or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
	end
end

test("ids are unique and found", function()
	local seen: { [string]: boolean } = {}
	for _, place in Places.LIST do
		eq(seen[place.id], nil, place.id)
		seen[place.id] = true
		eq(Places.get(place.id), place)
	end
	eq(Places.get("nowhere"), nil)
end)

test("every place can be found somehow", function()
	for _, place in Places.LIST do
		eq(#place.finders > 0 or place.fallback ~= nil, true, place.id)
	end
end)

test("every stored position names its source", function()
	for _, place in Places.LIST do
		eq((place.fallback ~= nil) == (place.fallbackSource ~= nil), true, place.id)
	end
end)

test("labels and reach are usable", function()
	for _, place in Places.LIST do
		eq(place.label ~= "", true, place.id)
		eq(place.reach >= 3.2, true, place.id)
	end
end)

print(string.format("places_spec: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("places_spec failed", 0)
end
