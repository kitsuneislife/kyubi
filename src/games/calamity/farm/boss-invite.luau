--!strict
-- Which boss room invitation to answer. An invitation carries only its id, so it is ours when we are
-- standing at the boss the farm chose. Pure, so it is tested without the game.
local BossInvite = {}

local AT_GATE_SECONDS = 5 -- the answer may come a little after the prompt

-- atGateAt is when the boss farm last stood at its chosen boss
function BossInvite.accepts(atGateAt: number?, now: number, inJobOrRaid: boolean): boolean
	return not inJobOrRaid and atGateAt ~= nil and now - atGateAt <= AT_GATE_SECONDS
end

return BossInvite
