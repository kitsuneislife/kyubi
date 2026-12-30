-- What the game says about the next grade, who can vouch, and asking them. Reads only, except askForVouch().
return function(ctx)
	local HttpService = game:GetService("HttpService")
	local Workspace = game:GetService("Workspace")
	local GradeGate = require("../decide/grade-gate")
	local Request = require("../decide/request")
	local farm = ctx.farm
	local LocalPlayer = ctx.LocalPlayer
	local ASK_EVERY = 25 -- seconds between two looks at the promotion record (3.4)

	local Promotion = {}
	ctx.Promotion = Promotion

	local info = Request.new()
	local askedAt, promo = -math.huge, nil
	local vouch = Request.new(30) -- a talk of up to four replies
	local tried = {} -- person id to the time they may be asked again

	-- The last promotion record, or nil until it arrives. Asks again in the background.
	function Promotion.record(now)
		if now - askedAt >= ASK_EVERY then
			local remote = farm.getRemote("Job", "RemoteFunction")
			local token = remote and Request.begin(info, now)
			if token then
				askedAt = now
				ctx.regTask(task.spawn(function()
					local ok, reply = pcall(remote.InvokeServer, remote, "Info")
					if Request.finish(info, token, os.clock()) and ok and type(reply) == "table" then
						promo = type(reply.Promo) == "table" and reply.Promo or nil
					end
				end))
			end
		end
		return promo
	end

	-- The route of the last record: "school" is the only value seen. Nil until something asked for the record.
	function Promotion.route()
		return promo and promo.Route or nil
	end

	-- Something changed on the server: look again now. The old record stays readable meanwhile.
	function Promotion.refresh()
		askedAt = -math.huge
	end

	function Promotion.progress()
		return {
			grade = LocalPlayer:GetAttribute("Grade"),
			exp = tonumber(LocalPlayer:GetAttribute("GradeExp")) or 0,
			expNeed = tonumber(LocalPlayer:GetAttribute("GradeExpNext")) or 0,
			points = tonumber(LocalPlayer:GetAttribute("InvestmentPoints")) or 0,
			level = tonumber(LocalPlayer:GetAttribute("Level")) or 0,
			trial = Promotion.trial(),
		}
	end

	local function point(value)
		if type(value) == "table" and #value == 3 then
			return Vector3.new(tonumber(value[1]) or 0, tonumber(value[2]) or 0, tonumber(value[3]) or 0)
		end
		return nil
	end

	local function decode(name)
		local raw = LocalPlayer:GetAttribute(name)
		if type(raw) ~= "string" or raw == "" then return nil end
		local ok, value = pcall(HttpService.JSONDecode, HttpService, raw)
		return ok and type(value) == "table" and value or nil
	end

	-- The assessment going on, with its place when the game marks one
	function Promotion.trial()
		local trial = decode("GradeTrial")
		return trial and { data = trial, at = point(trial.Pin) } or nil
	end

	-- Who the game's own guide points at for a vouch; known even when the person is not loaded
	local function guided()
		for _, entry in ipairs(decode("GuideNext") or {}) do
			if type(entry) == "table" then
				local words = string.lower(tostring(entry.Text or "") .. " " .. tostring(entry.Sub or "")
					.. " " .. tostring(entry.Id or ""))
				local at = point(entry.Pin)
				local id = string.match(tostring(entry.PinModel or ""), "^kaisen:(.+)$")
				if at and id and string.find(words, "vouch", 1, true) then
					return id, at, tostring(entry.PinName or entry.Text or "a sorcerer")
				end
			end
		end
		return nil
	end

	-- The best person to ask, with `at`, or nil
	function Promotion.person(from, minimum, now)
		local places, people = {}, {}
		local guideId, guideAt, guideName = guided()
		if guideId then
			places[guideId] = guideAt
			table.insert(people, { id = guideId, grade = 0, distance = (guideAt - from).Magnitude, state = "",
				name = guideName, guided = true })
		end
		local world = Workspace:FindFirstChild("World")
		local entities = world and world:FindFirstChild("Entities")
		for _, model in ipairs(entities and entities:GetChildren() or {}) do
			local id = model:IsA("Model") and model:GetAttribute("Kaisen")
			local at = id and ctx.Movement.getModelPos(model)
			if at then
				id = tostring(id)
				local state = tostring(model:GetAttribute("KaisenState") or "")
				if id == guideId then
					places[id] = at
					people[1].state = state
				else
					places[id] = at
					table.insert(people, { id = id, grade = tonumber(model:GetAttribute("KaisenGrade")) or 0,
						distance = (at - from).Magnitude, state = state,
						name = tostring(model:GetAttribute("KaisenName") or "a sorcerer"), guided = false })
				end
			end
		end
		local best = GradeGate.person(people, minimum, tried, now)
		return best and { id = best.id, name = best.name, at = places[best.id] } or nil
	end

	-- Asks once. done(vouched) comes later; false when the talk could not start.
	function Promotion.askForVouch(id, now, done)
		local token = Request.begin(vouch, now)
		if not token then return false end
		local started = ctx.SideQuests ~= nil and ctx.SideQuests.askKaisen(id, function(choices, picked)
			for _, choice in ipairs(choices) do
				if choice.Option == "vouch" and not picked.vouch then return "vouch" end
			end
			return nil
		end, function(picked)
			local at = os.clock()
			local said = picked.vouch == true
			tried[id] = at + GradeGate.askAgainAfter(said)
			if Request.finish(vouch, token, at) then
				if said then Promotion.refresh() end
				done(said)
			end
		end)
		if not started then Request.cancel(vouch) end
		return started
	end

	-- Leaves someone we could not reach or talk to alone for a while, so that the next one is asked
	function Promotion.passOver(id, now)
		tried[id] = now + GradeGate.askAgainAfter(true)
	end

	function Promotion.asking(now)
		return Request.pending(vouch, now)
	end
end
