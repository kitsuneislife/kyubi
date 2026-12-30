--!strict
-- The export of the debug log: one readable text with everything a fault report needs. Pure. Every
-- part except `facts` goes through `clean` again, because a player may have been learned later.

export type Fact = { label: string, value: string }
export type Problem = { feature: string, message: string, count: number }
export type Job = { name: string, average: number, worst: number, errors: number } -- seconds
export type Input = {
	facts: { Fact },
	settings: { Fact }, -- only those that differ from the default
	problems: { Problem },
	jobs: { Job },
	lines: { string }, -- oldest first
	clean: (text: string) -> string,
	limit: number, -- bytes; the oldest lines are left out first
}

local MAX_JOBS = 5
local MAX_PROBLEMS = 30
local MAX_VALUE = 300

local LogReport = {}

local function short(text: string): string
	local line = string.gsub(text, "%c+", " ")
	return if #line > MAX_VALUE then string.sub(line, 1, MAX_VALUE) .. "..." else line
end

function LogReport.build(input: Input): string
	local out: { string } = { "Kyubi debug log. Names, ids and tokens were removed.", "" }
	local function section(title: string, lines: { string })
		table.insert(out, "== " .. title)
		if #lines == 0 then
			table.insert(out, "none")
		end
		table.move(lines, 1, #lines, #out + 1, out)
		table.insert(out, "")
	end

	for _, fact in input.facts do
		table.insert(out, ("%s: %s"):format(fact.label, short(fact.value)))
	end
	table.insert(out, "")

	local settings: { string } = {}
	for _, fact in input.settings do
		table.insert(settings, ("%s = %s"):format(fact.label, short(input.clean(fact.value))))
	end
	section("Settings you changed", settings)

	local problems: { string } = {}
	for index = #input.problems, math.max(1, #input.problems - MAX_PROBLEMS + 1), -1 do
		local problem = input.problems[index]
		table.insert(problems, short(input.clean(("%s: %s"):format(problem.feature, problem.message))) .. (" (x%d)"):format(problem.count))
	end
	section("Errors, newest first", problems)

	local slowest = table.clone(input.jobs)
	table.sort(slowest, function(a: Job, b: Job): boolean
		return a.worst > b.worst
	end)
	local jobs: { string } = {}
	for index = 1, math.min(MAX_JOBS, #slowest) do
		local job = slowest[index]
		table.insert(jobs, ("%s: %.2f ms average, %.2f ms worst, %d errors"):format(job.name, job.average * 1000, job.worst * 1000, job.errors))
	end
	section("Slowest work", jobs)

	local head = table.concat(out, "\n")
	local room = input.limit - #head - 100 -- the title of the last section
	local first = #input.lines + 1
	local kept: { string } = {}
	for index = #input.lines, 1, -1 do
		local line = input.clean(input.lines[index])
		room -= #line + 1
		if room < 0 then
			break
		end
		first = index
		table.insert(kept, line)
	end
	local size = #kept
	for i = 1, size // 2 do
		kept[i], kept[size - i + 1] = kept[size - i + 1], kept[i]
	end
	local title = if first > 1 then ("== Timeline, UTC (%d older lines left out)"):format(first - 1) else "== Timeline, UTC"
	return head .. "\n" .. title .. "\n" .. (if size > 0 then table.concat(kept, "\n") else "none") .. "\n"
end

return LogReport
