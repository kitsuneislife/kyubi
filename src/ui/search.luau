--!strict
-- Finds settings by the words a player would type. Pure.
local Model = require("./model")

type Entry = { row: Model.Row, at: number, name: string, rest: string }

local Search = {}

function Search.index(model: Model.Model, optionsOf: (id: string) -> { any }): { Entry }
	local index = {}
	for i, row in model.rows do
		-- Keys are found through their toggle, the order through the Farm page.
		if not model.keyOf[row.id] and row.id ~= model.order and row.id ~= model.on then
			local words = { row.desc or "", model.path[row.id] }
			for _, need in row.needs or {} do
				table.insert(words, model.byId[need].label)
			end
			for _, option in if row.options then optionsOf(row.id) else {} do
				table.insert(words, option.label)
			end
			table.insert(index, {
				row = row,
				at = i,
				name = string.lower(row.label),
				rest = string.lower(table.concat(words, " ")),
			})
		end
	end
	return index
end

-- Words found in the name, or nil when some word is nowhere in the entry.
local function score(entry: Entry, words: { string }): number?
	local points = 0
	for _, word in words do
		if string.find(entry.name, word, 1, true) then
			points += if word == "" then 0 else 1
		elseif not string.find(entry.rest, word, 1, true) then
			return nil
		end
	end
	return points
end

-- Name matches come first, then the order on screen.
function Search.find(index: { Entry }, query: string): { Model.Row }
	local words = string.split(string.lower(query), " ")
	local hits: { { entry: Entry, points: number } } = {}
	for _, entry in index do
		local points = score(entry, words)
		if points then
			table.insert(hits, { entry = entry, points = points })
		end
	end
	table.sort(hits, function(a: any, b: any)
		if a.points ~= b.points then
			return a.points > b.points
		end
		return a.entry.at < b.entry.at
	end)
	local out = {}
	for i, hit: any in hits do
		out[i] = hit.entry.row
	end
	return out
end

return Search
