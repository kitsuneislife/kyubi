--!strict
-- Keeps decisions from flickering when a reading is noisy (standards ARB-12).

local SWITCH_MARGIN = 1.25 -- a new target must score this much better (design)

local Hysteresis = {}

-- For a value that is bad when low, such as HP percent: turns on at `enterAt` or below and
-- stays on until `leaveAt` is reached. An unreadable value (NaN) changes nothing.
function Hysteresis.latch(active: boolean, value: number, enterAt: number, leaveAt: number): boolean
	if active then
		return not (value >= leaveAt)
	end
	return value <= enterAt
end

-- Whether to leave the current target for the best other one. Scores are positive and
-- higher is better. Pass nil for a current target that is dead or out of range.
function Hysteresis.shouldSwitch(currentScore: number?, bestScore: number): boolean
	if currentScore == nil then
		return true
	end
	return bestScore >= currentScore * SWITCH_MARGIN
end

return Hysteresis
