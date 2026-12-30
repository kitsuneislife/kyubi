--!strict
-- Notices a trip that gets nowhere and a server that keeps moving the character back.
-- It only reports. Being sent back ends the trip; nothing here looks for a way around it.

local Route = require("./route")

type Point = Route.Point

export type Step = "retarget" | "around" | "failed"

export type Progress = {
	best: number, -- closest distance to the end of the leg so far
	idle: number, -- seconds without progress
	level: number, -- stuck steps already reported
	wrote: Point?, -- where the last frame put the character
	sentBack: { number }, -- clock of each time it was not there
}

local GAIN = 2.5 -- studs closer that count as progress (FSM-4)
local RETARGET_AT = 5.5 -- seconds (FSM-4)
local AROUND_AT = 10.5
local FAILED_AT = 16
local SENT_BACK_DISTANCE = 14 -- studs (farm/insta-kill.luau, combat guard)
local SENT_BACK_COUNT = 3
local SENT_BACK_WINDOW = 10 -- seconds
local GAME_TELEPORT = 60 -- studs; a jump this long is the game moving us

local Progress = {}

function Progress.new(): Progress
	return { best = math.huge, idle = 0, level = 0, wrote = nil, sentBack = {} }
end

-- A new leg or a target that moved: measure from here, but keep the time already lost.
function Progress.rebase(self: Progress)
	self.best = math.huge
end

-- After a door, a pause or a teleport nothing before it says the trip is stuck.
function Progress.restart(self: Progress)
	self.best = math.huge
	self.idle = 0
	self.level = 0
	self.wrote = nil
end

-- Call only for frames in which the character was free to move.
function Progress.watch(self: Progress, dt: number, distance: number): Step?
	if self.best == math.huge then
		self.best = distance
	elseif distance <= self.best - GAIN then
		self.best = distance
		self.idle = 0
		self.level = 0
		return nil
	end
	self.idle += dt
	if self.idle >= FAILED_AT then
		return "failed"
	elseif self.idle >= AROUND_AT and self.level < 2 then
		self.level = 2
		return "around"
	elseif self.idle >= RETARGET_AT and self.level < 1 then
		self.level = 1
		return "retarget"
	end
	return nil
end

function Progress.wrote(self: Progress, at: Point?)
	self.wrote = at
end

-- Compares the last write with where the character is now.
function Progress.seen(self: Progress, now: number, at: Point): "sent_back" | "teleported" | nil
	local wrote = self.wrote
	self.wrote = nil
	if not wrote then
		return nil
	end
	local distance = Route.distance(wrote, at)
	if distance > GAME_TELEPORT then
		return "teleported"
	end
	if distance < SENT_BACK_DISTANCE then
		return nil
	end
	local recent: { number } = { now }
	for _, moment in self.sentBack do
		if now - moment <= SENT_BACK_WINDOW then
			table.insert(recent, moment)
		end
	end
	self.sentBack = recent
	return if #recent >= SENT_BACK_COUNT then "sent_back" else nil
end

return Progress
