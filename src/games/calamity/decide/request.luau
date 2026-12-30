--!strict
-- One question to the server at a time. A remote call can hang for ever or answer after we
-- have given up: only the answer to the newest question, in time, counts.

local DEADLINE = 8 -- seconds (design)

export type Request = { token: number, since: number?, deadline: number }

local Request = {}

function Request.new(deadline: number?): Request
	return { token = 0, since = nil, deadline = deadline or DEADLINE }
end

function Request.pending(request: Request, now: number): boolean
	local since = request.since
	return since ~= nil and now - since < request.deadline
end

-- The token to hand back with the answer, or nil while a question is still open.
function Request.begin(request: Request, now: number): number?
	if Request.pending(request, now) then
		return nil
	end
	request.token += 1
	request.since = now
	return request.token
end

-- True when this answer may be used.
function Request.finish(request: Request, token: number, now: number): boolean
	if token ~= request.token or not Request.pending(request, now) then
		return false
	end
	request.since = nil
	return true
end

-- Whoever asked has left: a late answer is dropped.
function Request.cancel(request: Request)
	request.token += 1
	request.since = nil
end

return Request
