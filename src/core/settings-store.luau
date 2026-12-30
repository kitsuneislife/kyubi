--!strict
-- Decides which saved values may go back into the controls. The file is written by other versions of
-- the script and edited by hand, so nothing in it is trusted: a value that does not fit its control
-- is ignored and the default stays. Pure, so it is tested without the game.
local SettingsStore = {}

export type Control = {
	Type: string,
	Multi: boolean?,
	Values: { string }?,
	Min: number?,
	Max: number?,
	Rounding: number?,
}

-- These start something or move the character. A fresh start does nothing until asked, so they are
-- neither saved nor restored; a value an older version saved for them is ignored.
local ACTIVITY_IDS: { [string]: boolean } = {
	FarmEnabled = true,
	FarmAutoBoss = true,
	FarmAutoRaid = true,
	FarmAutoPhoneJobs = true,
	FarmAutoClanQuests = true,
	FarmAutoStats = true,
	FarmReroll = true,
	FarmRerollReincarnate = true,
	ParryEnabled = true,
	InstaKillEnabled = true,
	MoveFly = true,
	MoveNoclip = true,
	MoveSpeedBoost = true,
}

function SettingsStore.startsActivity(id: string): boolean
	return ACTIVITY_IDS[id] == true
end

-- Returns the saved table, or an empty one and true when the text is not a settings file.
function SettingsStore.decode(text: string, jsonDecode: (string) -> any): ({ [string]: any }, boolean)
	local ok, data = pcall(jsonDecode, text)
	if not ok or type(data) ~= "table" then
		return {}, true
	end
	return data, false
end

local function checkNumber(control: Control, value: any): number?
	if type(value) ~= "number" or value ~= value then
		return nil
	end
	local mult = 10 ^ (control.Rounding or 0)
	local clamped = math.clamp(value, control.Min or -math.huge, control.Max or math.huge)
	return math.floor(clamped * mult + 0.5) / mult
end

local function checkSet(control: Control, value: any): { string }?
	if type(value) ~= "table" then
		return nil
	end
	local known: { string } = {}
	for _, name in value do
		if type(name) == "string" and table.find(control.Values or {}, name) and not table.find(known, name) then
			table.insert(known, name)
		end
	end
	-- An empty set is a choice; a set in which nothing is known any more is not.
	if #known == 0 and next(value) ~= nil then
		return nil
	end
	return known
end

-- Returns the value to apply, or nil to keep the control's default.
function SettingsStore.check(control: Control, value: any): any
	if control.Type == "Toggle" then
		return if type(value) == "boolean" then value else nil
	elseif control.Type == "Slider" then
		return checkNumber(control, value)
	elseif control.Type == "Dropdown" then
		if control.Multi then
			return checkSet(control, value)
		end
		return if type(value) == "string" and table.find(control.Values or {}, value) then value else nil
	elseif control.Type == "Input" then
		return if type(value) == "string" then value else nil
	end
	return nil
end

return SettingsStore
