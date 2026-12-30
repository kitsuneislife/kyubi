--!strict
-- The three activities of the grade goal: get vouched, spend points before the assessment, and
-- the assessment. decide/grade-gate names what is in the way; each one works only when it is
-- its turn. No call that starts an assessment was ever seen, so starting it stays with the
-- player: once it runs, the script fights in it.

local Arbiter = require("../../../core/arbiter")
local Ladder = require("../../../core/ladder")
local Machine = require("../../../core/state-machine")
local GradeGate = require("../decide/grade-gate")

local TALK_REACH, SETTLE = 9.5, 0.6 -- studs, seconds: the server must see us stand there (3.4)
local TRIAL_RANGE = 120 -- studs around the assessment (design)
local STATS_AGAIN = 60
local STATS_MAX, STATS_MOVED = 60, 4 -- seconds on one spot (studs) without a point spent (design)
local TALK_MAX = 32 -- seconds: just over the limit of the request itself
local TRIAL_WAIT = 60 -- seconds without a trial or an opponent

export type Services = {
	arbiter: Arbiter.Arbiter,
	promotion: any,
	phone: any,
	hands: any,
	foes: (radius: number) -> { any }, -- hostile NPCs around us
	spendPoints: () -> boolean, -- one tick at a shrine; false when it cannot now
	setting: (id: string) -> any,
	busy: () -> string?, -- a call, job, raid or scene in the way
}

local AutoGrade = {}

export type Gate = { refresh: (now: number) -> (), blocker: () -> GradeGate.Blocker, facts: () -> GradeGate.Facts, person: () -> any }

-- What the three share: one look at the promotion per frame.
local function newGate(s: Services): any
	local gate: any = { asked = 0, have = nil, now = 0 }
	function gate.refresh(now: number)
		if gate.now == now and gate.facts then
			return
		end
		gate.now = now
		local me, progress = s.hands.me(), s.promotion.progress()
		local vouchNote = string.find(string.lower(s.phone.note()), "vouch", 1, true) ~= nil
		local full = progress.expNeed > 0 and progress.exp >= progress.expNeed
		-- the record is asked for only when it matters, as 3.4 did
		local promo = if full or vouchNote or progress.trial then s.promotion.record(now) else nil
		if promo and promo.Have ~= gate.have then
			gate.have, gate.asked = promo.Have, 0
		end
		gate.person = if promo and not promo.Ready then s.promotion.person(me.at, promo.Min, now) else nil
		if promo and vouchNote and (promo.Ready or promo.Assessing) then
			s.phone.clearNote()
		end
		local facts: GradeGate.Facts = {
			promo = promo,
			grade = progress.grade,
			exp = progress.exp,
			expNeed = progress.expNeed,
			vouchNote = vouchNote,
			inTrial = progress.trial ~= nil,
			level = progress.level,
			points = progress.points,
			spendPoints = s.setting("FarmAutoStats") == true,
			prepared = not me.inCombat,
			prepareText = "Waiting: combat to end",
			vouch = s.setting("FarmAutoVouch") ~= false,
			asked = gate.asked,
			hasPerson = gate.person ~= nil,
			assess = s.setting("FarmAutoAssess") == true,
			canStart = false,
			failedGrade = nil,
			health = me.health,
			hunger = nil,
			busy = s.busy(),
			canFight = true,
		}
		gate.facts, gate.trial = facts, progress.trial
		gate.blocker = GradeGate.blocker(facts)
	end
	return gate
end

local function newVouch(s: Services, gate: any): any
	local self: any = { id = "vouch", name = "Get vouched", _settled = 0 }
	local def: Machine.Definition = {
		name = "Get vouched",
		rung = Ladder.ACTIVITY,
		initial = "Go",
		setAside = "SetAside",
		states = {
			Go = {
				text = function()
					return self._text or "Going to a sorcerer"
				end,
				timeout = 240,
				onTimeout = Machine.RETRY,
				enter = function()
					self._settled = 0
				end,
				step = function(_ctx, _snapshot, dt: number)
					local person = gate.person
					if not person then
						return
					end
					local status, text = s.hands.go({
						kind = "point", key = "vouch:" .. person.id, label = person.name, at = person.at,
						reach = TALK_REACH - 1.5, height = 2, lift = 16,
					})
					self._text = text
					if status == "aside" then
						s.promotion.passOver(person.id, gate.now)
					end
					self._settled = if status == "arrived" then self._settled + dt else 0
				end,
			},
			Ask = {
				text = "Asking for a vouch",
				timeout = 35,
				onTimeout = Machine.RETRY,
				enter = function()
					s.hands.stay()
					self._answered = false
					local person = gate.person
					self._asked = person and person.id
					local started = person and s.promotion.askForVouch(person.id, gate.now, function(vouched: boolean)
						self._answered = true
						if vouched then
							s.phone.clearNote()
						else
							gate.asked += 1
						end
					end)
					self._failed = not started
				end,
			},
			Done = { terminal = "done", text = "Asked for a vouch" },
			SetAside = { terminal = "setAside", text = "Nobody could be asked for a vouch" },
		},
		next = function(state: string, _snapshot, elapsed: number)
			if state == "Go" then
				if not gate.person then
					return "Done", "nobody left to ask"
				end
				return if self._settled >= SETTLE then "Ask" else nil, "arrived"
			elseif state == "Ask" then
				if self._failed then
					return Machine.RETRY, "the talk did not open"
				elseif not self._answered and elapsed >= TALK_MAX then
					s.promotion.passOver(self._asked, gate.now)
					return Machine.RETRY, "the talk got no answer"
				end
				return if self._answered then "Done" else nil, "answered"
			end
			return nil, nil
		end,
	}
	self.definition = def
	local machine = Machine.new(def, s.arbiter, self)
	function self.refresh(_self: any, now: number)
		gate.refresh(now)
	end
	function self.newRun()
		gate.asked = 0
	end
	function self.ready(): (boolean, string?)
		local blocker = gate.blocker
		if gate.facts.busy then
			return false, gate.facts.busy
		elseif blocker.state ~= "GetVouch" then
			return false, blocker.text
		elseif not gate.person then
			return false, blocker.text
		end
		return true, nil
	end
	function self.needs(): any
		local blocker = gate.blocker
		return if blocker and blocker.needs then { kind = blocker.needs, text = blocker.text } else nil
	end
	function self.busy(): boolean
		return machine:status().state == "Ask" and machine:status().phase == "running"
	end
	function self.start()
		machine:start()
	end
	function self.step(_self: any, dt: number): Machine.Status
		return machine:step({}, dt)
	end
	function self.stop(_self: any, why: string?)
		machine:stop(why)
	end
	return self
end

local function newStats(s: Services, gate: any): any
	local self: any = { id = "stats", name = "Spend points", _again = -math.huge }
	function self.refresh(_self: any, now: number)
		gate.refresh(now)
	end
	function self.ready(): (boolean, string?)
		if gate.facts.busy then
			return false, gate.facts.busy
		elseif gate.blocker.state ~= "SpendPoints" then
			return false, "No points to spend for an assessment"
		elseif gate.now < self._again then
			return false, "The shrine did not work. Trying again soon"
		end
		return true, nil
	end
	function self.busy(): boolean
		return false
	end
	function self.start()
		self._at = nil
	end
	function self.stop() end
	function self.step(): Machine.Status
		local at, points = s.hands.me().at, gate.facts.points
		if self._at == nil or points ~= self._points or s.hands.between(at, self._at) > STATS_MOVED then
			self._at, self._points, self._since = at, points, gate.now
		end
		if not s.spendPoints() or gate.now - self._since >= STATS_MAX then
			self._again, self._at = gate.now + STATS_AGAIN, nil
		end
		return { phase = "running", state = "SpendPoints", text = gate.blocker.text }
	end
	return self
end

local function newAssess(s: Services, gate: any): any
	local self: any = { id = "assess", name = "Assessment", _aside = {} }
	function self.refresh(_self: any, now: number)
		gate.refresh(now)
	end
	function self.ready(): (boolean, string?)
		if gate.blocker.state == "Assess" then
			return true, nil
		end
		return false, gate.blocker.text
	end
	function self.busy(): boolean
		return gate.trial ~= nil
	end
	function self.start()
		self._aside = {}
		self._seen = gate.now
	end
	function self.stop() end
	function self.step(): Machine.Status
		local status: Machine.Status = { phase = "running", state = "Assess", text = "In the assessment" }
		for _, foe in s.foes(TRIAL_RANGE) do
			if gate.now >= (self._aside[foe.key] or 0) then
				local keep, text = s.hands.fight(foe)
				if keep then
					self._seen = gate.now
					status.text = text or status.text
					return status
				end
				self._aside[foe.key] = gate.now + 8
			end
		end
		local at = gate.trial and gate.trial.at
		if at then
			local _, text = s.hands.go({ kind = "point", key = "trial", label = "the assessment", at = at, reach = 8, lift = 16 })
			status.text = text or status.text
		else
			s.hands.stay()
			status.text = "Waiting: the assessment's opponent"
			if not gate.trial and gate.now - self._seen >= TRIAL_WAIT then
				status.phase, status.why = "setAside", "the assessment has not begun"
			end
		end
		return status
	end
	return self
end

function AutoGrade.new(s: Services): { vouch: any, stats: any, assess: any, gate: any }
	local gate = newGate(s)
	return { gate = gate, vouch = newVouch(s, gate), stats = newStats(s, gate), assess = newAssess(s, gate) }
end

return AutoGrade
