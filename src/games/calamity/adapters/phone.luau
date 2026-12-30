-- The phone: what it says, clocking in, and answering a call. answer() is called each step and never yields, so a
-- pause or a stop simply ends it.
return function(ctx)
	local farm = ctx.farm
	local LocalPlayer = ctx.LocalPlayer
	local LIMITS = ctx.AC_LIMITS.automation
	local CLOCK_EVERY = 8.5 -- seconds (3.4)
	local ANSWER_EVERY = 1.8
	local TALK_AFTER = 0.35 -- from the answer to the first tap
	local TAP_EVERY, MAX_TAPS, TALK_MAX = 0.28, 12, 4.5

	local Phone = {}
	ctx.Phone = Phone

	local eventState, note = nil, ""
	local clockedAt, answeredAt = -math.huge, -math.huge
	local ringing = nil -- { since, delay }
	local talking = nil -- { since, tapAt, taps, sent }

	local phoneEvent = farm.getRemote("Phone", "RemoteEvent")
	if phoneEvent then
		ctx.regConn(phoneEvent.OnClientEvent:Connect(function(kind, data)
			if kind ~= "State" or type(data) ~= "table" then return end
			if data.State ~= nil then eventState = tostring(data.State) end
			if eventState == "waiting" then
				note = ""
			elseif type(data.Note) == "string" and data.Note ~= "" then
				note = data.Note -- the reason stays until the phone works again
			end
		end))
	end

	local function send(name, ...)
		local remote = farm.getRemote(name, "RemoteEvent")
		return remote ~= nil and (pcall(remote.FireServer, remote, ...))
	end

	-- "waiting" once clocked in; anything else counts as off
	function Phone.state()
		return tostring(LocalPlayer:GetAttribute("PhoneState") or eventState or "off")
	end

	function Phone.note()
		return note
	end

	function Phone.clearNote()
		note = ""
	end

	function Phone.call()
		local call = LocalPlayer:GetAttribute("MissionCall")
		return (call == "ringing" or call == "talking") and call or nil
	end

	function Phone.clockIn(now)
		if now - clockedAt >= CLOCK_EVERY then
			clockedAt = now
			send("Phone", "In")
		end
	end

	local function pickUp()
		local scripts = LocalPlayer:FindFirstChild("PlayerScripts")
		local missions = scripts and scripts:FindFirstChild("Missions")
		local action = missions and missions:FindFirstChild("CallAction")
		if action and action:IsA("BindableEvent") then
			pcall(action.Fire, action, "answer") -- the game's own button
		else
			send("MissionAction", "answer")
		end
	end

	function Phone.answer(now)
		local call = Phone.call()
		if call == "ringing" then
			talking = nil
			ringing = ringing or {
				since = now,
				delay = LIMITS.phoneAnswerMinSec
					+ math.random() * (LIMITS.phoneAnswerMaxSec - LIMITS.phoneAnswerMinSec),
			}
			if now - ringing.since >= ringing.delay and now - answeredAt >= ANSWER_EVERY then
				answeredAt = now
				pickUp()
			end
			return
		end
		ringing = nil
		if call ~= "talking" then
			talking = nil
			return
		end
		talking = talking or { since = now, tapAt = now + TALK_AFTER, taps = 0, sent = false }
		if talking.taps < MAX_TAPS and now - talking.since < TALK_MAX then
			if now >= talking.tapAt then
				talking.tapAt = now + TAP_EVERY
				talking.taps = talking.taps + 1
				farm.tapKeyCodeSafe(Enum.KeyCode.E)
			end
		elseif not talking.sent then
			talking.sent = true
			send("MissionAction", "go")
		end
	end
end
