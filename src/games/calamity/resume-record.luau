--!strict
-- Decides what carries on after the script itself changed server. The record is written when that
-- teleport starts and used once on arrival, so nothing starts after a teleport the user made, after
-- a manual run, or from an old file. Pure, so it is tested without the game.
local ResumeRecord = {}

-- The new server is loaded well within this [design]; an older record is from another session.
local MAX_AGE_SECONDS = 180

local FARM_IDS = {
	"FarmGoal", -- the goal in the settings runs; the others are the old menu's switches
	"FarmEnabled",
	"FarmAutoBoss",
	"FarmAutoRaid",
	"FarmAutoPhoneJobs",
	"FarmAutoClanQuests",
}
-- Run beside a farm, and never bring it back by themselves
local COMPANION_IDS = { "FarmAutoStats", "ParryEnabled", "InstaKillEnabled" }

export type Record = { jobId: string, at: number, activities: { string } }

-- isOn answers whether a toggle is on, and for FarmGoal whether a goal runs. Returns nil when there is nothing to carry on.
function ResumeRecord.build(isOn: (string) -> boolean, jobId: string, now: number): Record?
	local activities: { string } = {}
	if isOn("FarmReroll") then
		-- It sets the other toggles itself. Reincarnating can't be undone, so its consent is not carried over.
		table.insert(activities, "FarmReroll")
	else
		for _, id in FARM_IDS do
			if isOn(id) then
				table.insert(activities, id)
			end
		end
		if #activities == 0 then
			return nil
		end
		for _, id in COMPANION_IDS do
			if isOn(id) then
				table.insert(activities, id)
			end
		end
	end
	return { jobId = jobId, at = now, activities = activities }
end

-- Returns what to switch on, empty when the record is not from the teleport that just ended.
function ResumeRecord.accept(record: any, jobId: string, now: number): { string }
	local accepted: { string } = {}
	if type(record) ~= "table" or type(record.at) ~= "number" or type(record.activities) ~= "table" then
		return accepted
	end
	local age = now - record.at
	if record.jobId == jobId or not (age >= 0 and age <= MAX_AGE_SECONDS) then
		return accepted
	end
	for _, list in { { "FarmReroll" }, FARM_IDS, COMPANION_IDS } do
		for _, id in list do
			if table.find(record.activities, id) then
				table.insert(accepted, id)
			end
		end
	end
	return accepted
end

return ResumeRecord
