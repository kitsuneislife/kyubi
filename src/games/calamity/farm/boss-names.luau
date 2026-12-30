--!strict
-- Tells which boss of the game's journal a name means, so a choice never spills onto another boss
-- that merely shares some letters. Entries come from ReplicatedStorage.Titan.Journal.Bosses.
local BossNames = {}

type Boss = { Name: any, Key: any }

local function plain(name: any): string
	return (string.gsub(string.lower(tostring(name or "")), "[^%w]", ""))
end

local function firstWord(name: any): string
	return plain(string.match(tostring(name or ""), "%S+"))
end

-- The entry with exactly this name or key
function BossNames.find(bosses: { Boss }, name: any): Boss?
	local wanted = plain(name)
	if wanted == "" then
		return nil
	end
	for _, boss in bosses do
		if plain(boss.Key) == wanted or plain(boss.Name) == wanted then
			return boss
		end
	end
	return nil
end

-- The entry a chosen label means. A label may carry another surname than the journal ("Toji
-- Fushiguro" for "Toji"); then its first word decides, if it fits one boss only.
function BossNames.fromLabel(bosses: { Boss }, label: string): Boss?
	local exact = BossNames.find(bosses, label)
	local word = firstWord(label)
	if exact or word == "" then
		return exact
	end
	local found: Boss? = nil
	for _, boss in bosses do
		if plain(boss.Key) == word or firstWord(boss.Name) == word then
			if found then
				return nil
			end
			found = boss
		end
	end
	return found
end

-- The names to choose from: the journal's, or the fallback list while the journal can't be read
function BossNames.labels(bosses: { Boss }, fallback: { string }): { string }
	local labels: { string } = {}
	for _, boss in bosses do
		local label = tostring(boss.Name or boss.Key or "")
		if label ~= "" and not table.find(labels, label) then
			table.insert(labels, label)
		end
	end
	return if #labels > 0 then labels else table.clone(fallback)
end

-- selected maps label to true; nameOrKey comes from the journal or from a boss model's attribute
function BossNames.isSelected(bosses: { Boss }, selected: { [string]: boolean }, nameOrKey: any): boolean
	local boss = BossNames.find(bosses, nameOrKey)
	local wanted = plain(nameOrKey)
	if wanted == "" then
		return false
	end
	for label, on in selected do
		if on == true then
			if boss then
				if BossNames.fromLabel(bosses, label) == boss then
					return true
				end
			elseif plain(label) == wanted or (#bosses == 0 and firstWord(label) == wanted) then
				return true
			end
		end
	end
	return false
end

return BossNames
