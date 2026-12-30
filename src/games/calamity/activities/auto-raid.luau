--!strict
-- Auto raid: go to the ring, start, fight the waves, collect, rest, vote, count it once.
-- decide/raid-flow says which state and which foe first. The entrance clock runs only while
-- we stand where the entrance should be (F1), and a start is one request per try (R2).

local Arbiter = require("../../../core/arbiter")
local Ladder = require("../../../core/ladder")
local Machine = require("../../../core/state-machine")
local RaidFlow = require("../decide/raid-flow")
local RaidList = require("../decide/raid-list")
local Readiness = require("../decide/readiness")

local ENTRANCE_WAIT = 6 -- seconds standing there without a ring (3.4)
local ANCHOR_REACH, RING_REACH = 18, 7 -- studs (3.4)
local RING_LEAVE = 8.5 -- navigation keeps "arrived" until reach + 1.5
local START_TIMEOUT = 10 -- one request and its answer (design)
local FROM_CENTRE = 36 -- studs: further out we walk back in (3.4)
local FOE_ASIDE = 8
local LOOT_REACH = 6

export type Services = {
	arbiter: Arbiter.Arbiter,
	raid: any,
	hands: any,
	prompts: any,
	inJob: () -> boolean,
	calling: () -> boolean,
	setting: (id: string) -> any,
}

local AutoRaid = {}
AutoRaid.__index = AutoRaid

type Data = {
	id: string,
	name: string,
	record: RaidFlow.Record,
	_s: Services,
	_machine: Machine.Machine,
	_facts: any,
	_me: any,
	_now: number,
	_arguments: any,
	_aside: { [string]: number },
	_foes: { any },
	_loot: any,
	_ring: any,
	_index: number?,
	_blocked: string?, -- why navigation gave the way up
	_picked: string?, -- the raid and grade the record is about
	_stoodAt: number, -- seconds at the anchor without a ring
	_loose: boolean, -- stood there long enough: a similar id will do
	_seen: { string }, -- ids of the entrances here
	_rested: number,
	_votedAt: number,
	_counted: boolean, -- this raid's result is in the record
	_wasIn: boolean,
	_yielded: boolean, -- its turn is over
	_begun: boolean, -- the last step was inside a raid
	_ready: Readiness.Memory,
	_readyText: string,
	_text: string,
}
export type AutoRaid = typeof(setmetatable({} :: Data, AutoRaid))

local function raidName(facts: any): string
	local raid = RaidList.byId(facts.inRaid or facts.chosen)
	return if raid then raid.name else tostring(facts.chosen)
end

local function wave(facts: any): string
	return RaidFlow.waveText(facts)
end

local function said(_facts: any, self: any): string
	return self._text
end

-- Back to the middle when we drifted off, else stand
local function hold(self: AutoRaid)
	local hands, arena = self._s.hands, self._s.raid.arena(self._now)
	if arena and hands.gap(arena.center) > FROM_CENTRE then
		hands.go({ kind = "point", key = "arena", label = "the middle of the arena", at = arena.center, reach = 8, lift = 0 })
	else
		hands.stay()
	end
end

local STATES: { [string]: Machine.State } = {
	Check = {
		text = function(_facts, self: AutoRaid)
			return self._readyText
		end,
		timeout = 600,
		onTimeout = "Check",
		enter = function(self: AutoRaid)
			self._ready = Readiness.new()
		end,
		step = function(self: AutoRaid)
			if not self._s.hands.defend() then
				self._s.hands.stay()
			end
		end,
	},
	Travel = {
		text = said,
		timeout = 240,
		onTimeout = Machine.RETRY,
		enter = function(self: AutoRaid)
			self._stoodAt = 0
			self._loose = false
			self._blocked = nil
			self._text = "Going to the raid"
		end,
		step = function(self: AutoRaid, facts: any, dt: number)
			local hands, raid = self._s.hands, self._s.raid
			if hands.defend() then -- asked every frame: the first hit only shows against the health before it
				self._stoodAt = 0
				self._text = "Fighting back before the raid"
				return
			end
			local ring = self._ring
			local anchor = raid.anchors[facts.chosen]
			local label = "the " .. raidName(facts)
			local status, text = hands.go(if ring
				then { kind = "point", key = "ring", label = label, at = ring, reach = RING_REACH, height = 2.5, lift = 24 }
				else { kind = "point", key = "anchor", label = label, at = anchor, reach = ANCHOR_REACH, height = 4, lift = 26 })
			if status == "arrived" and not ring then
				self._stoodAt += dt
				self._text = `Waiting: the entrance of {label} to load`
			else
				self._stoodAt = 0
				self._text = text or `Going to {label}`
				self._blocked = if status == "aside" then self._text else nil
			end
		end,
	},
	Start = {
		text = function(facts)
			return `Starting {raidName(facts)}, {facts.grade or facts.chosenGrade}`
		end,
		timeout = START_TIMEOUT,
		onTimeout = Machine.RETRY,
		enter = function(self: AutoRaid)
			self._s.hands.stay()
			if self._index then
				self._s.raid.beginStart(self._index, self._now)
			end
		end,
		step = function(self: AutoRaid)
			self._s.raid.stepStart(self._now)
		end,
		exit = function(self: AutoRaid)
			self._s.raid.endStart()
		end,
	},
	WaitStart = { text = "Waiting: the next wave", timeout = 600, onTimeout = "WaitStart", checkpoint = true, step = hold },
	Fight = {
		text = wave,
		why = said,
		timeout = 900,
		onTimeout = "Fight",
		checkpoint = true,
		step = function(self: AutoRaid)
			for _, foe in self._foes do
				local keep, text = self._s.hands.fight(foe)
				if keep then
					self._text = text or "Fighting"
					return
				end
				self._aside[foe.key] = self._now + FOE_ASIDE
			end
			self._text = "Looking for the rest of the wave"
			hold(self)
		end,
	},
	Collect = {
		text = "Collecting what they dropped",
		timeout = 20,
		onTimeout = "Rest",
		step = function(self: AutoRaid)
			local hands, loot = self._s.hands, self._loot
			if self._s.prompts.busy(self._now) or not loot then
				hands.stay()
				return
			end
			local status = hands.go({
				kind = "prompt", key = "loot", label = tostring(loot.name or "the loot"), at = loot.at, reach = LOOT_REACH,
				height = 2.4, lift = 0,
			})
			if status == "arrived" then
				hands.stay()
				hands.press(loot.prompt)
			end
		end,
		exit = function(self: AutoRaid)
			self._s.prompts.release()
		end,
	},
	Rest = {
		text = function(facts)
			return if facts.health < facts.returnHealth
				then `Healing between waves, {math.floor(facts.health)}%`
				else "Waiting: the next wave"
		end,
		timeout = 600,
		onTimeout = "WaitStart",
		enter = function(self: AutoRaid)
			self._rested = 0
		end,
		step = function(self: AutoRaid, facts: any, dt: number)
			self._rested += dt
			hold(self)
			local live = self._s.raid.live()
			if live.votes < live.votesNeed
				and RaidFlow.shouldVote(facts, self._s.setting("FarmRaidAutoSkip") == true, self._rested, self._now - self._votedAt)
			then
				self._votedAt = self._now
				self._s.raid.vote()
			end
		end,
	},
	Downed = {
		text = "Down. Waiting: a teammate to help",
		timeout = 600,
		onTimeout = "Downed",
		step = function(self: AutoRaid)
			self._s.hands.stay()
		end,
	},
	Finished = {
		text = function(facts, self: AutoRaid)
			local over = `{raidName(facts)} {facts.live}`
			return if self._rested >= RaidFlow.EXIT_SECONDS
				then over .. ". Leave it from the game's menu"
				else over .. ". Waiting to go home"
		end,
		timeout = RaidFlow.EXIT_SECONDS + 5,
		onTimeout = "SetAside",
		step = function(self: AutoRaid, _facts, dt: number)
			self._rested += dt -- goes on when the state starts over
			self._s.hands.stay()
		end,
	},
	Done = { terminal = "done", text = "Finished the raids" },
	SetAside = { terminal = "setAside", text = "The raid could not be started or left" },
}
AutoRaid.states = STATES

function AutoRaid.new(services: Services): AutoRaid
	local self: AutoRaid = setmetatable({
		id = "raid",
		name = "Raids",
		record = RaidFlow.newRecord(),
		_s = services,
		_machine = nil :: any,
		_facts = nil,
		_me = nil,
		_now = 0,
		_arguments = {},
		_aside = {},
		_foes = {},
		_loot = nil,
		_ring = nil,
		_index = nil,
		_blocked = nil,
		_picked = nil,
		_stoodAt = 0,
		_loose = false,
		_seen = {},
		_rested = 0,
		_votedAt = -math.huge,
		_counted = false,
		_wasIn = false,
		_yielded = false,
		_begun = false,
		_ready = Readiness.new(),
		_readyText = "Getting ready for a raid",
		_text = "Going to the raid",
	} :: Data, AutoRaid)
	self._machine = Machine.new({
		name = "Auto raid",
		rung = Ladder.ACTIVITY,
		initial = "Check",
		setAside = "SetAside",
		states = STATES,
		next = function(state: string, facts: any, elapsed: number): (string?, string?)
			if state == "Travel" and not facts.inRaid and self._loose and self._stoodAt >= ENTRANCE_WAIT then
				local seen = if #self._seen > 0 then `. Here: {table.concat(self._seen, ", ", 1, math.min(#self._seen, 4))}` else ""
				return "SetAside", "Raid entrance not found" .. seen
			elseif state == "Travel" and not facts.inRaid and self._blocked then
				return "SetAside", self._blocked
			end
			return RaidFlow.next(state, facts, elapsed)
		end,
		derive = RaidFlow.derive,
	}, services.arbiter, self)
	return self
end

function AutoRaid.newRun(self: AutoRaid)
	self.record = RaidFlow.newRecord()
	self._yielded = false
end

-- Another activity had its go, so raids may run again.
function AutoRaid.newTurn(self: AutoRaid)
	if self._yielded then
		self:newRun()
	end
end

local function count(self: AutoRaid, id: string?, live: any)
	if id then
		self._wasIn = true
		if not self._counted and (live.state == "won" or live.state == "lost") then
			self._counted = true
			RaidFlow.count(self.record, live.state, live.wave)
		elseif self._counted and live.state ~= "won" and live.state ~= "lost" then
			self._counted = false -- another raid began without going home
		end
	elseif self._wasIn then
		if not self._counted then
			RaidFlow.count(self.record, "ended", live.wave)
		end
		self._wasIn, self._counted = false, false
		self._rested = 0
		table.clear(self._aside)
	end
end

function AutoRaid.refresh(self: AutoRaid, now: number, dt: number)
	local s, raid = self._s, self._s.raid
	local me, id, live = s.hands.me(), raid.id(), raid.live()
	self._now, self._me = now, me
	count(self, id, live)

	local chosen = self._arguments.arena or s.setting("FarmRaidArena") or "pit"
	self._foes, self._loot, self._ring = {}, nil, nil
	local atZone = false
	if id then
		local arena = raid.arena(now)
		local entry = RaidList.byId(id)
		-- the point to defend is the middle until the objects' own mark is known
		local guards = entry ~= nil and entry.guards ~= nil
		for _, foe in raid.foes(me.character, me.at, if guards and arena then arena.center else nil, now) do
			local untilTime = self._aside[foe.key]
			if untilTime == nil or now >= untilTime then
				table.insert(self._foes, foe)
			end
		end
		self._foes = RaidFlow.order(self._foes, guards)
		if live.state == "rest" then
			self._loot = raid.loot(me.at, now)
		end
	else
		self._loose = self._loose or self._stoodAt >= ENTRANCE_WAIT
		local ring, distance, seen = raid.zone(chosen, me.at, self._loose)
		self._ring, self._seen = ring, seen or {}
		atZone = ring ~= nil and distance <= RING_LEAVE
	end

	local returnHealth = tonumber(s.setting("FarmReturnHp")) or 70
	local ready = Readiness.step(self._ready, {
		health = me.health, hunger = nil, hasFood = false, canBuyFood = false, points = 0, inCombat = me.inCombat,
	}, {
		returnHealth = returnHealth,
		retreatHealth = tonumber(s.setting("FarmRetreatHp")) or 35,
		buyFood = false,
		pointsBatch = 0,
	}, dt)
	self._readyText = if ready.action == "go" then "Getting ready for a raid" else ready.text
	local choice = s.setting("FarmRaidGrade") or "auto"
	local grade, index = raid.grade(choice)
	local picked = `{chosen} {choice}`
	if picked ~= self._picked and not id then
		self._picked = picked
		self._loose, self._stoodAt = false, 0
		self.record.lostInRow = 0 -- the losses were in another raid or grade
	end
	self._index = index
	self._facts = {
		chosen = chosen,
		grade = grade,
		chosenGrade = raid.gradeLabels[choice] or tostring(choice),
		level = me.level,
		inRaid = id,
		live = live.state,
		wave = live.wave,
		of = live.of,
		left = live.left,
		down = raid.down(),
		mateDown = raid.mateDown(),
		foes = #self._foes,
		loot = if self._loot then 1 else 0,
		health = me.health,
		returnHealth = returnHealth,
		inJob = s.inJob(),
		call = s.calling(),
		inCombat = me.inCombat,
		prepared = ready.action == "go",
		atZone = atZone,
		wanted = tonumber(self._arguments.runs) or 0,
		record = self.record,
	}
end

function AutoRaid.committed(self: AutoRaid): boolean
	return self._facts ~= nil and self._facts.inRaid ~= nil
end

function AutoRaid.setArguments(self: AutoRaid, arguments: any)
	self._arguments = arguments or {}
end

function AutoRaid.ready(self: AutoRaid): (boolean, string?)
	local facts = self._facts
	if not facts then
		return false, "Looking at the raids"
	end
	local ok, reason = RaidFlow.ready(facts)
	if not ok and self._arguments.turn and facts.wanted > 0 and self.record.done >= facts.wanted then
		self._yielded = true
		return false, "Its turn is over"
	end
	return ok, reason
end

-- The level the chosen raid asks for, when it is missing.
function AutoRaid.needs(self: AutoRaid): any
	local raid = self._facts and not self._facts.inRaid and RaidList.byId(self._facts.chosen)
	if raid and raid.level and self._facts.level < raid.level then
		return { kind = "level", text = select(2, RaidFlow.ready(self._facts)) }
	end
	return nil
end

function AutoRaid.busy(self: AutoRaid): boolean
	return self:committed() or self._machine:status().state == "Start"
end

function AutoRaid.start(self: AutoRaid)
	self._machine:start()
end

function AutoRaid.step(self: AutoRaid, dt: number): Machine.Status
	local committed = self:committed()
	if committed and not self._begun and self._machine:status().phase == "retrying" then
		self._machine:stop("it began meanwhile") -- no waiting out a retry with enemies around
		self._machine:start()
	end
	self._begun = committed
	return self._machine:step(self._facts, dt)
end

function AutoRaid.stop(self: AutoRaid, why: string?)
	self._machine:stop(why)
end

function AutoRaid.status(self: AutoRaid): Machine.Status
	return self._machine:status()
end

return AutoRaid
