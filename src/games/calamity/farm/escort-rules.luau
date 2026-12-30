--!strict
-- Whose escort it is, and when to wait for it or go back. Pure, so it is tested without the game.
local EscortRules = {}

local GAP_WAIT = 42 -- studs behind before we stop
local GAP_OK = 22 -- close enough to walk on, or to leave together
local GAP_FETCH = 90
local WAIT_SECONDS = 8

export type Move = "lead" | "wait" | "fetch" | "leave"

-- Other players' escorts, and allies in general, are never ours
function EscortRules.isOwn(missionEscort: any, escortOf: any, runId: number): boolean
	return missionEscort == runId or escortOf == runId
end

function EscortRules.isBehind(gap: number, wasWaiting: boolean, atExit: boolean): boolean
	return gap > (if wasWaiting or atExit then GAP_OK else GAP_WAIT)
end

-- "leave" is standing at the exit with the ally close
function EscortRules.move(gap: number, behind: boolean, waited: number, atExit: boolean): Move
	if behind then
		return if gap > GAP_FETCH or waited > WAIT_SECONDS then "fetch" else "wait"
	end
	return if atExit then "leave" else "lead"
end

return EscortRules
