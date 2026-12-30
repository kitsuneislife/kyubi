--!strict
-- What to do inside a job, one tick at a time: talk, take the way to the next zone, work on the
-- marked target, walk an ally out, or search when nothing is marked. Not a machine: auto-job
-- steps it. Everything it remembers belongs to one run, stage and life (R1), so a new stage
-- or a death never inherits a target that was set aside.

local JobDialogue = require("../decide/job-dialogue")
local JobTarget = require("../decide/job-target")

local HUNT_NEAR, HUNT_FAR = 260, 1000 -- studs (3.4)
local SAME_FLOOR = 22 -- studs of height (3.4)
local ROUTE_FOE = 180 -- a live foe this close on our floor comes before a door (3.4)
local PIN_FOES = 110 -- around a combat target (3.4)
local FOE_ASIDE, TARGET_ASIDE = 8, 10 -- seconds
local REPLY_AFTER, PAGE_EVERY = 0.5, 1.8 -- seconds in a talk (3.4)
local SPOT_REACH, SPOT_STAY = 8, 1.4 -- a hiding spot (3.4)
local EMPTY_AFTER = 8 -- seconds at a combat target with nothing there (design)
local BOSS_ROOM_AFTER, BOSS_ROOM_STAY = 2.8, 10 -- seconds (3.4, design)
local DOOR_OPENS = 3 -- seconds after a press before looking for another way (design)
local LEAD_SPEED = 38 -- studs a second an ally can follow (3.4)
local ESCORT = table.freeze({ exit = true, ally = true, help = true, onward = true } :: { [string]: boolean })

export type Services = { mission: any, place: any, hands: any, prompts: any }

local JobObjectives = {}
JobObjectives.__index = JobObjectives

type Data = {
	_s: Services,
	_book: JobDialogue.Book, -- lasts for the session
	_scope: string?,
	_life: any,
	_memory: any,
}
export type JobObjectives = typeof(setmetatable({} :: Data, JobObjectives))

local function newMemory(): any
	return {
		aside = {}, -- target or foe key to the time it may be tried again
		seen = {}, -- hiding spots searched
		tried = {}, -- doors that did not help
		idle = 0, -- seconds without progress: fighting, travelling to a target and leading do not count
		rung = "look",
		still = 0,
		waited = 0,
		nudges = 0,
		stood = 0, -- seconds at the current target
		pin = nil,
		changes = nil,
	}
end

function JobObjectives.new(services: Services): JobObjectives
	return setmetatable({ _s = services, _book = {}, _scope = nil, _life = nil, _memory = newMemory() } :: Data, JobObjectives)
end

function JobObjectives.reset(self: JobObjectives)
	self._scope = nil
	self._memory = newMemory()
end

function JobObjectives._sync(self: JobObjectives, job: any, me: any)
	local scope = `{job.run}|{job.jobId}|{job.stage}`
	if scope ~= self._scope or me.life ~= self._life then
		self._scope, self._life = scope, me.life
		self._memory = newMemory()
	end
end

-- The verb of the target in hand, for the state auto-job shows. Call before step.
function JobObjectives.look(self: JobObjectives, job: any, me: any, now: number, serverNow: number): string?
	self:_sync(job, me)
	local memory = self._memory
	if memory.changes ~= job.changes then
		if memory.changes ~= nil and memory.talk then
			JobDialogue.learn(self._book, memory.talk, "good")
		end
		memory.changes = job.changes
		memory.idle = 0
	end
	local mission = self._s.mission
	memory.carrying = mission.carrying(me.character)
	memory.pins = mission.pins(job, me.at)
	local before = memory.pin
	local pin, why = JobTarget.choose(memory.pins, {
		run = job.run,
		serverNow = serverNow,
		now = now,
		carrying = memory.carrying,
		current = before and before.key,
		aside = memory.aside,
	})
	if (pin and pin.key) ~= (before and before.key) then
		memory.stood = 0
	end
	memory.pin, memory.why = pin, why
	return if pin then JobTarget.verb(pin, memory.carrying) else nil
end

-- The job was lost: the last answer was a bad one.
function JobObjectives.lost(self: JobObjectives)
	local talk = self._memory.talk
	if talk then
		JobDialogue.learn(self._book, talk, "bad")
	end
end

function JobObjectives._talk(self: JobObjectives, job: any, dt: number): string
	local mission, hands, memory = self._s.mission, self._s.hands, self._memory
	hands.stay()
	local talk = job.talk
	local name = talk and talk.name or "the witness"
	memory.paged = (memory.paged or PAGE_EVERY) + dt
	if not (talk and talk.ask and talk.choices) then
		if memory.paged >= PAGE_EVERY then
			memory.paged = 0
			mission.advanceTalk(memory.skipped ~= true) -- Q finishes the line, E turns the page
			memory.skipped = memory.skipped ~= true
		end
		return `Listening to {name}`
	end
	local ask = tostring(talk.ask)
	if not memory.talk or memory.talk.ask ~= ask or memory.talkName ~= name then
		memory.talk = JobDialogue.begin(tostring(job.jobId), ask)
		memory.talkName = name
		memory.heard = 0
	end
	if memory.choices ~= talk.choices then
		memory.choices, memory.heard = talk.choices, 0
	end
	memory.heard += dt
	if memory.heard >= REPLY_AFTER then
		local choice = JobDialogue.pick(memory.talk, talk.choices, self._book)
		if choice then
			mission.reply(talk.ask, choice.Id)
			JobDialogue.given(memory.talk, choice)
		end
		memory.heard = 0
		mission.endTalk() -- the next question arrives as a new event
	end
	return `Questioning {name}`
end

function JobObjectives._fight(self: JobObjectives, foe: any, now: number): string?
	local keep, text = self._s.hands.fight(foe)
	if keep then
		self._memory.fought = true
		return text or `Fighting {foe.name}`
	end
	self._memory.aside[foe.key] = now + FOE_ASIDE
	return nil
end

-- Goes there. When the way is blocked, the door nearest to it is tried before giving up (M2).
function JobObjectives._go(self: JobObjectives, goal: any, now: number): (boolean, string?)
	local memory = self._memory
	if memory.viaDoor ~= goal.key then
		local status, text = self._s.hands.go(goal)
		if status == "arrived" then
			return true, nil
		elseif status ~= "waiting" and status ~= "aside" then
			memory.moving = true
			return false, text
		end
		memory.viaDoor = goal.key -- the door is seen through before the target is asked for again
	end
	local text = self:_door(goal.at, now)
	if not text or memory.doorTaken then
		memory.viaDoor = nil
		memory.blocked = text == nil
		return false, text
	end
	memory.moving = true
	return false, text
end

-- Walks to the nearest door and opens it. Nil when there is none left to try.
function JobObjectives._door(self: JobObjectives, near: any, now: number): string?
	local memory, place, hands = self._memory, self._s.place, self._s.hands
	memory.doorTaken = false
	if now < (memory.doorUntil or 0) then
		hands.stay() -- it is opening, or the lift is riding
		return "Going through the door"
	end
	local door = place.door(memory.info, near, memory.tried, now)
	if not door then
		return nil
	end
	local status, text = hands.go({
		kind = "prompt", key = "door:" .. door.id, label = door.label, at = door.at, reach = 5, height = 2, lift = 0,
	})
	if status == "arrived" then
		hands.stay()
		if hands.press(door.prompt) then
			place.usedDoor(door.prompt, now)
			memory.doorUntil = now + (door.wait or DOOR_OPENS)
			memory.doorTaken = true
		end
		return `Taking {door.label}`
	elseif status == "waiting" or status == "aside" then
		memory.tried[door.id] = true
		return nil
	end
	return text
end

-- The game says the next zone is behind a door. Never leaves a live foe of this floor behind.
function JobObjectives._route(self: JobObjectives, job: any, me: any, foes: { any }, now: number): string?
	local route = job.route
	if not route or not route.ok or route.via == nil then
		return nil
	end
	for _, foe in foes do
		if foe.distance <= ROUTE_FOE and math.abs(foe.at.Y - me.at.Y) <= SAME_FLOOR then
			return nil
		end
	end
	local at = self._s.place.routePoint(self._memory.info, route) or me.at
	return self:_door(at, now)
end

local function nearestTo(self: JobObjectives, foes: { any }, at: any, radius: number): any
	local best, bestGap = nil, radius
	for _, foe in foes do
		local gap = self._s.hands.between(foe.at, at)
		if gap <= bestGap then
			best, bestGap = foe, gap
		end
	end
	return best
end

-- The one being fought when it is there too, so that a crowd does not turn us from one to the next
local function oneNear(self: JobObjectives, foes: { any }, at: any, radius: number): any
	for _, foe in foes do
		if foe.current and self._s.hands.between(foe.at, at) <= radius then
			return foe
		end
	end
	return nearestTo(self, foes, at, radius)
end

function JobObjectives._press(self: JobObjectives, pin: any, radii: { number }, now: number, dt: number): string?
	local memory, hands = self._memory, self._s.hands
	local prompt: any = nil
	for _, radius in radii do
		prompt = prompt or self._s.place.promptNear(memory.info, pin.model, pin.at, radius, now)
	end
	local at, reach = pin.at, 4.5
	if prompt then
		at = self._s.place.promptAt(prompt) or at
		reach = math.clamp(prompt.MaxActivationDistance - 2, 3.2, 4.5)
	end
	local there, text = self:_go({
		kind = "prompt", key = pin.key, label = pin.name, at = at, reach = reach, height = 2, lift = 0,
	}, now)
	if not there then
		return text
	end
	hands.stay()
	memory.stood += dt
	if prompt then
		hands.press(prompt)
	elseif pin.kind == "body" or pin.kind == "item" or pin.kind == "ally" then
		self._s.mission.carry(now)
	elseif memory.stood >= EMPTY_AFTER then
		memory.blocked = true
	end
	return `Working on {pin.name}`
end

function JobObjectives._combat(self: JobObjectives, pin: any, verb: string, foes: { any }, dt: number, now: number): string?
	local memory, hands = self._memory, self._s.hands
	local foe = nil
	for _, other in foes do
		if pin.model ~= nil and other.model == pin.model then
			foe = other
		end
	end
	foe = foe or oneNear(self, foes, pin.at, PIN_FOES)
	if foe then
		local text = self:_fight(foe, now)
		if text then
			return text
		end
	end
	local at = pin.at
	if verb == "boss" and memory.stood >= BOSS_ROOM_AFTER then
		at = self._s.place.bossRoom(memory.info) or at
	end
	local there, text = self:_go({
		kind = "point", key = pin.key .. (if at == pin.at then "" else ":room"), label = pin.name, at = at,
		reach = if verb == "boss" then 4.5 else 7.5, height = 2, lift = 0,
	}, now)
	if not there then
		return text
	end
	hands.stay()
	memory.stood += dt
	self._s.mission.sense(now)
	local prompt = self._s.place.promptNear(memory.info, pin.model, pin.at, 18, now)
	if prompt then
		hands.press(prompt)
	elseif memory.stood >= EMPTY_AFTER then
		memory.blocked = true
	end
	return `Waiting: {pin.name} to appear`
end

-- Walks our ally out. Nil hands the tick back to the target.
function JobObjectives._escort(self: JobObjectives, job: any, me: any, pin: any, foes: { any }, dt: number, now: number): string?
	local memory, hands = self._memory, self._s.hands
	local ally = self._s.mission.ally(job.run)
	if not ally or not ally.alive then
		return nil
	end
	local moved = memory.allyAt == nil or hands.between(ally.at, memory.allyAt) > 1
	if moved then
		memory.allyAt = ally.at
		memory.still = 0
	else
		memory.still += dt
	end
	local exit = if pin and pin.kind == "exit" then pin else nil
	local nearAlly = nearestTo(self, foes, ally.at, math.huge)
	local nearSelf = nearestTo(self, foes, me.at, math.huge)
	local action = JobTarget.escort({
		found = true,
		alive = true,
		down = ally.lift ~= nil,
		gap = hands.gap(ally.at),
		foeNearAlly = nearAlly and hands.between(nearAlly.at, ally.at),
		foeNearSelf = nearSelf and nearSelf.distance,
		waited = memory.waited,
		still = memory.still,
		nudges = memory.nudges,
		exitDistance = exit and exit.distance,
	})
	if action ~= "wait" then
		memory.waited = 0
	end
	if action == "guard" then
		local foe = oneNear(self, foes, ally.at, 32) or nearSelf
		return foe and self:_fight(foe, now)
	elseif action == "wait" then
		hands.stay()
		memory.waited += dt
		return "Waiting: the ally to catch up"
	elseif action == "lift" or action == "fetch" or action == "nudge" then
		local there, text = self:_go({
			kind = "entity", key = "ally", label = "the ally", at = ally.at, reach = 4, height = 2, lift = 0,
			find = function()
				return { position = ally.at, alive = true }
			end,
		}, now)
		if there then
			hands.stay()
			if ally.lift then
				hands.press(ally.lift)
				return "Helping the ally up"
			end
			memory.still = 0
			memory.nudges += 1
		end
		return text or "Fetching the ally"
	elseif action == "stuck" then
		hands.stay()
		return "The ally is stuck. Walk it out by hand"
	elseif action == "lead" and exit then
		local there, text = self:_go({
			kind = "point", key = "lead", label = exit.name, at = exit.at, reach = 4.5, mode = "walk", speed = LEAD_SPEED,
		}, now)
		memory.leading = not there
		return text or "Leading the ally out"
	end
	return nil -- exit, or an ally with no way out marked yet
end

function JobObjectives._target(self: JobObjectives, job: any, me: any, pin: any, foes: { any }, dt: number, now: number): string?
	local memory = self._memory
	local verb = JobTarget.verb(pin, memory.carrying)
	if not memory.carrying and ESCORT[pin.kind] then
		local text = self:_escort(job, me, pin, foes, dt, now)
		if text then
			return text
		end
	end
	if verb == "fight" or verb == "boss" then
		return self:_combat(pin, verb, foes, dt, now)
	elseif verb == "deliver" then
		return self:_press(pin, { 14, 32 }, now, dt)
	elseif verb == "sense" then
		local foe = oneNear(self, foes, me.at, 60)
		local text = foe and self:_fight(foe, now)
		if text then
			return text
		end
		local there, going = self:_go({
			kind = "point", key = pin.key, label = pin.name, at = pin.at, reach = 14, height = 2, lift = 0,
		}, now)
		if not there then
			return going
		end
		memory.stood += dt
		self._s.mission.sense(now)
		local prompt = self._s.place.promptNear(memory.info, pin.model, pin.at, 16, now)
		if prompt then
			return self:_press(pin, { 16 }, now, dt)
		end
		self._s.hands.stay()
		if memory.stood >= EMPTY_AFTER then
			memory.blocked = true
		end
		return `Sensing {pin.name}`
	end
	if not memory.carrying and pin.kind ~= "help" then
		local careful = pin.kind == "item" or pin.kind == "body"
		local foe = oneNear(self, foes, me.at, if careful then 52 else 22)
		local text = foe and self:_fight(foe, now)
		if text then
			return text
		end
	end
	return self:_press(pin, { 24, 55 }, now, dt)
end

function JobObjectives._sweep(self: JobObjectives, job: any, me: any, dt: number, now: number): string?
	local memory, hands = self._memory, self._s.hands
	local spot = memory.spot
	if not spot or memory.seen[spot] then
		spot = self._s.place.nextSpot(memory.info, job.stage, me.at, memory.seen)
		memory.spot, memory.spotFor = spot, 0
	end
	if not spot then
		return nil
	end
	local there, text = self:_go({
		kind = "point", key = "spot", label = "a hiding spot", at = spot.Position, reach = SPOT_REACH, height = 2.5,
		lift = 0,
	}, now)
	if memory.blocked then
		memory.blocked = false
		memory.seen[spot] = true
	elseif there then
		hands.stay()
		self._s.mission.sense(now)
		memory.spotFor += dt
		if memory.spotFor >= SPOT_STAY then
			memory.seen[spot] = true
		end
	end
	return text or "Searching the hiding spots"
end

-- Nothing is marked: foes first, then every spot, then the next door, then the boss's room.
function JobObjectives._hunt(self: JobObjectives, job: any, me: any, foes: { any }, dt: number, now: number): string
	local memory, hands, place = self._memory, self._s.hands, self._s.place
	for _, foe in foes do
		if math.abs(foe.at.Y - me.at.Y) <= SAME_FLOOR then
			local text = self:_fight(foe, now)
			if text then
				return text
			end
		end
	end
	local far = JobTarget.foes(
		self._s.mission.foes(me.character, me.at, HUNT_FAR, memory.info, now), job.run, memory.aside, now)
	if far[1] then
		local text = self:_fight(far[1], now)
		if text then
			return text
		end
	end
	local boss = self._s.mission.bossPin(me.at)
	if boss and hands.gap(boss.at) > 10 then
		local _, text = self:_go({ kind = "point", key = "boss-pin", label = boss.name, at = boss.at, reach = 10, lift = 16 }, now)
		if text then
			return text
		end
		memory.blocked = false
	end
	if memory.rung == "look" or memory.rung == "sweep" then
		local text = self:_sweep(job, me, dt, now)
		if text then
			return text
		end
	end
	if memory.rung ~= "exit" then
		local text = self:_door(me.at, now)
		if text then
			return text
		end
	end
	local room = place.bossRoom(memory.info)
	if room then
		local there, text = self:_go({ kind = "point", key = "boss-room", label = "the last room", at = room, reach = 5,
			height = 2, lift = 0 }, now)
		memory.blocked = false
		if not there and text then
			return text
		end
	end
	hands.stay()
	self._s.mission.sense(now)
	memory.roomFor = (memory.roomFor or 0) + dt
	if memory.roomFor >= BOSS_ROOM_STAY then
		memory.roomFor = 0
		table.clear(memory.seen)
		table.clear(memory.tried)
	end
	return "Searching with cursed sense"
end

function JobObjectives._work(self: JobObjectives, job: any, me: any, dt: number, now: number): string
	local memory, hands = self._memory, self._s.hands
	if job.fading then
		hands.stay()
		return "Entering the next room"
	elseif self._s.prompts.busy(now) then
		hands.stay()
		memory.moving = true -- holding a prompt is progress
		return "Interacting"
	elseif job.talk or job.window then
		return self:_talk(job, dt)
	end
	local foes = JobTarget.foes(
		self._s.mission.foes(me.character, me.at, HUNT_NEAR, memory.info, now), job.run, memory.aside, now)
	local text = self:_route(job, me, foes, now)
	if text then
		return text
	end
	memory.blocked = false
	local pin = memory.pin
	if pin then
		text = self:_target(job, me, pin, foes, dt, now)
		if memory.blocked then
			memory.blocked = false
			memory.aside[pin.key] = now + TARGET_ASIDE
		end
		if text then
			return text
		end
	end
	text = self:_hunt(job, me, foes, dt, now)
	memory.moving = false -- a search that finds nothing is not progress
	return text :: string
end

-- One tick of the job. Call look first.
function JobObjectives.step(self: JobObjectives, job: any, me: any, dt: number, now: number): string
	local memory = self._memory
	memory.info = self._s.place.get(job.jobId, now)
	memory.fought, memory.moving, memory.leading = false, false, false
	local text = self:_work(job, me, dt, now)
	if memory.fought then
		memory.idle = 0
	elseif not (memory.moving or memory.leading or job.fading) then
		memory.idle += dt
	end
	local rung = JobTarget.ladder(memory.idle)
	if rung ~= memory.rung then
		memory.rung = rung
		if memory.pin and rung ~= "look" then
			memory.aside[memory.pin.key] = now + JobTarget.STEP_SECONDS
		end
	end
	if rung == "stuck" then
		return "Can't find what this job wants. Finish it by hand"
	end
	return text
end

return JobObjectives
