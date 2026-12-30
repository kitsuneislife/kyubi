--!strict
-- Rules for entering a raid: only the chosen one, and a limit on asking. Pure, so they are tested
-- without the game.
local RaidStart = {}

local RAID_IDS: { [string]: string } = {
	["Disciplinary Pit (Endless)"] = "pit",
	["Cursed Warehouse"] = "vault",
	["Ton Room"] = "ton",
}
local TON_ROOM_LEVEL = 40 -- EC-063

-- Seconds to wait after each start request, then the raid is set aside so the queue goes on (FSM-3 [design]).
-- Never under 3.8 s between requests: EC-064.
local START_WAITS = { 4, 5, 15 }
local ASIDE_SECONDS = 120
local ENTRANCE_WAIT_SECONDS = 6 -- the compound streams in after we arrive
local FORGET_SECONDS = 30 -- tries this old belong to an earlier attempt

export type Attempts = {
	choice: string?,
	tries: number,
	nextAt: number,
	arrivedAt: number?,
	asideUntil: number,
	reason: string,
}

-- Returns the raid's id, or nil and the reason to show
function RaidStart.chosen(arena: any, level: number): (string?, string?)
	local id = RAID_IDS[tostring(arena)]
	if not id then
		return nil, "No raid chosen"
	elseif id == "ton" and level < TON_ROOM_LEVEL then
		return nil, "Ton Room needs level 40"
	end
	return id, nil
end

-- zoneName is the entrance's own raid attribute, or its instance name
function RaidStart.isEntranceOf(zoneName: any, id: string): boolean
	return string.find(string.lower(tostring(zoneName or "")), id, 1, true) ~= nil
end

function RaidStart.newAttempts(choice: string?): Attempts
	return { choice = choice, tries = 0, nextAt = 0, arrivedAt = nil, asideUntil = 0, reason = "" }
end

local function setAside(attempts: Attempts, reason: string, now: number)
	attempts.tries = 0
	attempts.arrivedAt = nil
	attempts.asideUntil = now + ASIDE_SECONDS
	attempts.reason = reason
end

-- The reason to show while the raid is set aside, or nil
function RaidStart.asideReason(attempts: Attempts, now: number): string?
	if now >= attempts.asideUntil then
		return nil
	end
	return string.format("%s, next try in %d s", attempts.reason, math.ceil(attempts.asideUntil - now))
end

-- True when a start request may be sent now, and counts it. Sets the raid aside after the last wait.
function RaidStart.mayAsk(attempts: Attempts, now: number): boolean
	if now < attempts.nextAt then
		return false
	end
	if attempts.tries > 0 and now - attempts.nextAt > FORGET_SECONDS then
		attempts.tries = 0
	end
	if attempts.tries >= #START_WAITS then
		setAside(attempts, "Raid did not start", now)
		return false
	end
	attempts.tries += 1
	attempts.nextAt = now + START_WAITS[attempts.tries]
	return true
end

-- Called while standing at the compound without a loaded entrance. False once it was given time.
function RaidStart.waitForEntrance(attempts: Attempts, now: number): boolean
	local arrivedAt = attempts.arrivedAt or now
	attempts.arrivedAt = arrivedAt
	if now - arrivedAt < ENTRANCE_WAIT_SECONDS then
		return true
	end
	setAside(attempts, "Raid entrance not found", now)
	return false
end

return RaidStart
