--!strict
-- Remembers for a moment that a model is not a target. Each scan mode keeps its own answer: a normal
-- enemy is rejected by "bosses only" and is still fine for the others.
local RejectionMemo = {}
RejectionMemo.__index = RejectionMemo

function RejectionMemo.new(seconds: number)
	return setmetatable({ seconds = seconds, untilByMode = setmetatable({}, { __mode = "k" }) :: any }, RejectionMemo)
end

-- mode: true (bosses only), "none" (no challenge bosses), or false/nil (anything)
function RejectionMemo.isRejected(self: any, model: any, mode: any, now: number): boolean
	local byMode = self.untilByMode[model]
	local rejectedUntil = byMode and byMode[mode or false]
	return rejectedUntil ~= nil and now < rejectedUntil
end

function RejectionMemo.reject(self: any, model: any, mode: any, now: number)
	local byMode = self.untilByMode[model]
	if not byMode then
		byMode = {}
		self.untilByMode[model] = byMode
	end
	byMode[mode or false] = now + self.seconds
end

return RejectionMemo
