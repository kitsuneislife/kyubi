--!strict
-- What stops the next grade, and which activity fixes it. The game's own promotion record
-- (Promo) is the truth; the level advice only picks work and explains.
-- Only the school route is known. The others are shown, never guessed at.

local ADVICE = table.freeze({ -- level usually needed for each grade (docs: notes, game.md)
	["Grade 3"] = 10,
	["Grade 2"] = 20,
	["Semi-Grade 1"] = 30,
	["Grade 1"] = 40,
	["Special Grade"] = 50,
} :: { [string]: number })
local GRADES = table.freeze({ "Grade 4", "Grade 3", "Grade 2", "Semi-Grade 1", "Grade 1", "Special Grade" })
local DEFAULT_VOUCH = 4 -- Semi-Grade 1, when the game does not say (3.4)
local EXAM_HEALTH = 95 -- percent (design)
local EXAM_HUNGER = 50
local VOUCH_AGAIN, VOUCH_REFUSED = 300, 60 -- seconds before asking the same person again (3.4)
local MAX_ASKED = 3 -- people who did not vouch before we stop (design)

export type Promo = {
	Route: string?,
	Full: boolean?,
	Ready: boolean?,
	Assessing: boolean?,
	Have: number?,
	Count: number?,
	Min: string?,
}

export type Facts = {
	promo: Promo?,
	grade: string?, -- the player's grade
	exp: number,
	expNeed: number, -- 0 when the game gives none
	vouchNote: boolean, -- the phone is blocked until we are vouched for
	inTrial: boolean, -- GradeTrial is set
	level: number,
	points: number,
	spendPoints: boolean, -- FarmAutoStats
	prepared: boolean,
	prepareText: string,
	vouch: boolean, -- FarmAutoVouch
	asked: number, -- people asked without Have going up
	hasPerson: boolean, -- someone to ask is known
	assess: boolean, -- FarmAutoAssess
	canStart: boolean, -- the call that starts an assessment is known
	failedGrade: string?, -- the grade whose assessment we failed
	health: number,
	hunger: number?,
	busy: string?, -- a fight, call, job, raid, scene or menu in the way
	canFight: boolean,
}

-- needs: what only the player can solve
export type Blocker = { state: string, text: string, needs: ("vouch" | "assessment" | "level")? }

export type Person = { id: string, grade: number, distance: number, state: string, name: string, guided: boolean }

local GradeGate = {}

local function commas(value: number): string
	local text = tostring(math.floor(value))
	local count = 1
	while count > 0 do
		text, count = string.gsub(text, "^(%d+)(%d%d%d)", "%1,%2")
	end
	return text
end

function GradeGate.gradeNumber(name: string?): number?
	return if name then table.find(GRADES, name) else nil
end

function GradeGate.nextGrade(grade: string?): string?
	local index = GradeGate.gradeNumber(grade)
	return if index then GRADES[index + 1] else nil
end

-- May the assessment be started this very moment? Every condition, each with its reason.
function GradeGate.canAssess(facts: Facts): (boolean, string?)
	local promo = facts.promo
	if not facts.assess then
		return false, "Take the assessment is off"
	elseif not facts.canStart then
		return false, "the call that starts it is not known yet"
	elseif not promo or promo.Ready ~= true then
		return false, "the game does not say you are ready"
	elseif facts.failedGrade ~= nil and facts.failedGrade == GradeGate.nextGrade(facts.grade) then
		return false, "the last one failed. Check your build, then turn this on again"
	elseif facts.points > 0 then
		return false, `{facts.points} points are unspent`
	elseif facts.health < EXAM_HEALTH then
		return false, "you are hurt"
	elseif facts.hunger and facts.hunger < EXAM_HUNGER then
		return false, "you are hungry"
	elseif facts.busy then
		return false, facts.busy
	elseif not facts.canFight then
		return false, "your build has nothing ready to fight with"
	end
	return true, nil
end

-- The first thing in the way, in the order it is worth fixing.
function GradeGate.blocker(facts: Facts): Blocker
	local promo = facts.promo
	local target = GradeGate.nextGrade(facts.grade)
	local name = target or "Next grade"
	if facts.inTrial or (promo and promo.Assessing) then
		return { state = "Assess", text = "In the assessment" }
	elseif facts.grade == GRADES[#GRADES] then
		return { state = "Done", text = "Top grade reached" }
	elseif promo and promo.Route ~= nil and promo.Route ~= "school" then
		return {
			state = "Done",
			text = `Your route is {promo.Route}, and ranking up there is not automatic. `
				.. "Freelancers kill a curse of the next grade; curse users work for Kagemura",
		}
	elseif not facts.vouchNote and not (promo and promo.Full) and facts.expNeed > 0 and facts.exp < facts.expNeed then
		return {
			state = "FillExp",
			text = `{name}: {commas(facts.exp)} of {commas(facts.expNeed)} grade EXP. Doing a job`,
		}
	elseif not promo then
		return { state = "Check", text = "Checking the next grade" }
	end

	local have, count = promo.Have or 0, promo.Count or 1
	if not promo.Ready and have < count then
		local minimum = promo.Min or "Semi-Grade 1"
		if not facts.vouch then
			return {
				state = "Done",
				text = `Vouches: {have} of {count}. Turn on Get vouched, or ask a {minimum}`,
				needs = "vouch",
			}
		elseif facts.asked >= MAX_ASKED then
			return { state = "SetAside", text = "Nobody vouched. They may want more from you first", needs = "vouch" }
		elseif not facts.hasPerson then
			return { state = "GetVouch", text = `Needs a vouch from {minimum} or higher. Looking for one` }
		end
		return { state = "GetVouch", text = `Vouches: {have} of {count}. Asking for one` }
	end

	local advised = if target then ADVICE[target] else nil
	if not promo.Ready then
		if advised and facts.level < advised then
			return { state = "GainLevel", text = `Level {facts.level}. {name} usually needs {advised}`, needs = "level" }
		end
		return {
			state = "SetAside",
			text = `the game wants something else (Full {tostring(promo.Full)}, vouches {have} of {count})`,
		}
	elseif facts.points > 0 and facts.spendPoints then
		return { state = "SpendPoints", text = `Spending {facts.points} points before the assessment` }
	elseif not facts.prepared then
		return { state = "Prepare", text = facts.prepareText }
	end
	local text = "Assessment ready. Take it from the phone (N)"
	if facts.points > 0 then
		text = `{facts.points} points unspent. Spend them, then take the assessment from the phone (N)`
	end
	return { state = "Ready", text = text, needs = "assessment" }
end

-- Someone to ask for a vouch: the game's own guide first, then the nearest of enough grade.
function GradeGate.person(people: { Person }, minimum: string?, tried: { [string]: number }, now: number): Person?
	local need = GradeGate.gradeNumber(minimum) or DEFAULT_VOUCH
	local best: Person? = nil
	for _, person in people do
		local again = tried[person.id]
		local able = person.guided or person.grade >= need
		if able and person.state ~= "dead" and person.state ~= "fight" and (again == nil or now >= again) then
			local better = best == nil
				or (person.guided and not best.guided)
				or (person.guided == best.guided and person.distance < best.distance)
			if better then
				best = person
			end
		end
	end
	return best
end

function GradeGate.askAgainAfter(vouched: boolean): number
	return if vouched then VOUCH_AGAIN else VOUCH_REFUSED
end

return GradeGate
