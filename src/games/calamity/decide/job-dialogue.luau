--!strict
-- Which answer to give in a job's talk. Questions and proof first, the accusation after
-- them, an accusation without proof only when nothing else is left. Leaving is never
-- picked: `pick` returns nil and the caller closes the talk.
-- The book remembers, per job and question, which answers were followed by progress.

local MAX_ANSWERS = 12 -- per talk (design): 3.4 could repeat for ever
local LEAVE = table.freeze({ leave = true, back = true, no = true } :: { [string]: boolean })

export type Choice = { Id: any, Word: string? }
export type Book = { [string]: { [string]: "good" | "bad" } }
export type Talk = {
	job: string,
	ask: string,
	used: { [string]: boolean }, -- answers already given to this person
	count: number,
	last: string?, -- the answer waiting for its result
}

local JobDialogue = {}

function JobDialogue.begin(job: string, ask: string): Talk
	return { job = job, ask = ask, used = {}, count = 0, last = nil }
end

local function bookKey(talk: Talk): string
	return talk.job .. "|" .. talk.ask
end

local function score(choice: Choice, id: string, known: "good" | "bad" | nil): number
	local low = string.lower(id)
	local word = string.lower(tostring(choice.Word or ""))
	local value = 50
	if low == "noproof" or string.find(word, "no proof", 1, true) then
		value = -50
	elseif low == "accuse" or low == "yes" then
		value = 5
	elseif low == "more" then
		value = 15
	end
	return if known == "good" then value + 100 elseif known == "bad" then value - 100 else value
end

-- The best answer, or nil when the talk should be closed.
function JobDialogue.pick(talk: Talk, choices: { Choice }, book: Book): Choice?
	if talk.count >= MAX_ANSWERS then
		return nil
	end
	local page = book[bookKey(talk)] or {}
	local best: Choice?, bestScore = nil, -math.huge
	local more: Choice? = nil
	for _, choice in choices do
		if type(choice) == "table" and choice.Id ~= nil then
			local id = tostring(choice.Id)
			if LEAVE[string.lower(id)] then
				continue
			elseif talk.used[id] then
				-- only "more" may be asked twice: it turns the page
				more = if string.lower(id) == "more" then choice else more
				continue
			end
			local value = score(choice, id, page[id])
			if value > bestScore then
				best, bestScore = choice, value
			end
		end
	end
	return best or more
end

function JobDialogue.given(talk: Talk, choice: Choice)
	local id = tostring(choice.Id)
	talk.used[id] = true
	talk.count += 1
	talk.last = id
end

-- Writes what the last answer led to: the job moved on, or the job was lost.
function JobDialogue.learn(book: Book, talk: Talk, result: "good" | "bad")
	local last = talk.last
	if last then
		local key = bookKey(talk)
		local page = book[key] or {}
		page[last] = result
		book[key] = page
		talk.last = nil
	end
end

return JobDialogue
