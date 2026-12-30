-- The one arbiter of the script (standards ARB-1). Whoever moves, turns, attacks or blocks for the
-- user asks it first.
--
-- Its gate does not know about the staff pause: every consumer keeps its own check, because
-- Unlock All Shrines looks only between two shrines.
local Arbiter = require("../../core/arbiter")
local LogLines = require("./log-lines")

return function(ctx)
	local GameAdapter = ctx.GameAdapter

	local function gate()
		if not ctx.isAliveEpoch() then return false, "the script is closing" end
		if not GameAdapter.getLocalCharacter() then return false, "you are dead" end
		return true
	end

	ctx.arbiter = Arbiter.new({
		clock = os.clock,
		gate = gate,
		onError = function(owner, err)
			ctx.logEvent("Error", ("%s: %s"):format(tostring(owner), tostring(err)))
		end,
		onEvent = LogLines.arbiter(ctx.hub.recorder),
	})
end
