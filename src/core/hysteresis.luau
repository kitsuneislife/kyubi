--!strict
-- Keeps decisions from flickering when a reading is noisy (standards ARB-12).

local SWITCH_MARGIN = 1.25 -- a new target must score this much better (design)

local Hysteresis = {}

-- For a value that is bad when low, such as HP percent: turns on at `enterAt` or below and
-- stays on until `leaveAt` is reached. With `enterAt` above `leaveAt` it is bad when high,
-- such as enemies nearby. An unreadable value (NaN) changes nothing.
function Hysteresis.latch(active: boolean, value: number, enterAt: number, leaveAt: number): boolean
	if enterAt > leaveAt then
		value, enterAt, leaveAt = -value, -enterAt, -leaveAt
	end
	if active then
		return not (value >= leaveAt)
	end
	return value <= enterAt
end

-- Whether to leave the current target for the best other one. Scores are positive; higher is
-- better unless `lowerIsBetter`, as for a distance or a cost. Pass nil for a current target that is dead or out of range.
function Hysteresis.shouldSwitch(currentScore: number?, bestScore: number, lowerIsBetter: boolean?): boolean
	if currentScore == nil then
		return true
	elseif lowerIsBetter then
		return bestScore * SWITCH_MARGIN <= currentScore
	end
	return bestScore >= currentScore * SWITCH_MARGIN
end

return Hysteresis
