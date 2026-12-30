-- Listens to the game for kills, rewards and phone calls.
return function(ctx)
	local BossInvite = require("./boss-invite")
	local farm = ctx.farm
	local Workspace = game:GetService("Workspace")
	local LocalPlayer = ctx.LocalPlayer
	local AC_LIMITS = ctx.AC_LIMITS
	local isAliveEpoch = ctx.isAliveEpoch
	local regConn = ctx.regConn
	local regTask = ctx.regTask
	local Automation = farm.Automation
	local GameAdapter = ctx.GameAdapter
	local rng = farm.rng
	local tapKeyCodeSafe = farm.tapKeyCodeSafe
	local getRemote = farm.getRemote
	local isFarmRunning = farm.isFarmRunning
	local isPhoneJobsRequested = farm.isPhoneJobsRequested
	local missionState = farm.missionState

	-- ========================================================================
	-- PROGRESSION & BOSS ROOM / CHALLENGE / MISSION EVENT LISTENERS
	-- ========================================================================
	do
		-- Level and grade changes go to the local event log
		local prevLevel = tonumber(LocalPlayer:GetAttribute("Level")) or 1
		local prevGrade = tostring(LocalPlayer:GetAttribute("Grade") or "")

		regConn(LocalPlayer:GetAttributeChangedSignal("Level"):Connect(function()
			if not isAliveEpoch() then return end
			local lv = tonumber(LocalPlayer:GetAttribute("Level")) or prevLevel
			if lv > prevLevel then
				prevLevel = lv
				farm.cappedAtStatCap = -1
				ctx.logEvent("Level up", ("Reached level %d (%d points to spend)"):format(
					lv, tonumber(LocalPlayer:GetAttribute("InvestmentPoints")) or 0
				))
			end
		end))

		regConn(LocalPlayer:GetAttributeChangedSignal("Grade"):Connect(function()
			if not isAliveEpoch() then return end
			local gr = tostring(LocalPlayer:GetAttribute("Grade") or "")
			if gr ~= "" and gr ~= prevGrade then
				prevGrade = gr
				farm.cappedAtStatCap = -1
				ctx.logEvent("Grade promoted", ("Promoted to %s"):format(gr))
			end
		end))

		-- Auto-confirm the chosen boss's room invite & cutscenes (EC-087, EC-088)
		local function wantsBossRoom()
			local busy = farm.RaidHelper.isActive() or farm.isInActiveMission() or farm.getActivePickupCar() ~= nil
			return BossInvite.accepts(farm.atChosenBossAt, os.clock(), busy)
		end
		local bossRoomRem = getRemote("BossRoom", "RemoteEvent")
		if bossRoomRem then
			regConn(bossRoomRem.OnClientEvent:Connect(function(opts)
				if not isAliveEpoch() or ctx.StaffPaused or type(opts) ~= "table" then return end
				if not isFarmRunning() then return end
				if opts.K == "Ask" and opts.Id ~= nil then
					task.delay(0.45, function()
						if isAliveEpoch() and isFarmRunning() and not ctx.StaffPaused and wantsBossRoom() then
							pcall(function()
								bossRoomRem:FireServer({ K = "Answer", Id = opts.Id, Yes = true })
							end)
						end
					end)
				elseif opts.K == "Cutscene" and opts.Id ~= nil then
					task.delay(0.8, function()
						if isAliveEpoch() and isFarmRunning() and not ctx.StaffPaused then
							pcall(function()
								bossRoomRem:FireServer({ K = "Done", Id = opts.Id })
							end)
						end
					end)
				end
			end))
		end

		-- Auto-ready Challenge Boss arena after floor raycast settles (EC-089)
		local challengeRem = getRemote("Challenge", "RemoteEvent")
		if challengeRem then
			regConn(challengeRem.OnClientEvent:Connect(function(opts)
				if not isAliveEpoch() or ctx.StaffPaused or type(opts) ~= "table" then return end
				if not isFarmRunning() then return end
				if opts.K == "There" and typeof(opts.At) == "Vector3" then
					regTask(task.spawn(function()
						local t0 = os.clock()
						local rp = RaycastParams.new()
						rp.FilterType = Enum.RaycastFilterType.Exclude
						while isAliveEpoch() and (os.clock() - t0) < 5.0 do
							local ch, hrp = GameAdapter.getLocalCharacter()
							if ch and hrp then
								rp.FilterDescendantsInstances = { ch }
								if (hrp.Position - opts.At).Magnitude < 12
									and Workspace:Raycast(opts.At + Vector3.new(0, 2, 0), Vector3.new(0, -14, 0), rp)
								then
									break
								end
							end
							task.wait(0.08)
						end
						if isAliveEpoch() and isFarmRunning() and not ctx.StaffPaused then
							pcall(function() challengeRem:FireServer("Ready") end)
						end
					end))
				end
			end))
		end

		-- Auto-pick Cursed Spirit Manipulation absorption cards & track Mission Completion
		local csRem = getRemote("CursedSpirits", "RemoteEvent")
		if csRem then
			regConn(csRem.OnClientEvent:Connect(function(kind, token, cards)
				if not isAliveEpoch() or ctx.StaffPaused or not isFarmRunning() then return end
				if type(token) == "string" and type(cards) == "table" and #cards > 0 then
					local first = cards[1]
					local pickId = type(first) == "table" and (first.id or first.Id) or first
					if pickId then
						task.delay(0.35, function()
							if isAliveEpoch() and isFarmRunning() and not ctx.StaffPaused then
								pcall(function() csRem:FireServer("Pick", token, pickId) end)
							end
						end)
					end
				end
			end))
		end

		local compRem = getRemote("Completion", "RemoteEvent")
		if compRem then
			regConn(compRem.OnClientEvent:Connect(function(payload)
				if not isAliveEpoch() then return end
				Automation.stats.missions = Automation.stats.missions + 1
				farm.lastMissionDoneAt = os.clock()
				farm.postKillLootUntil = math.max(farm.postKillLootUntil, os.clock() + AC_LIMITS.automation.postKillLootHoldSec)
				local title = (type(payload) == "table" and tostring(payload.Title or payload.Name or "Job Completed")) or "Job Completed"
				ctx.logEvent("Job completed", ("Finished %s (Session total: %d)."):format(title, Automation.stats.missions))
			end))
		end

		local phoneListen = getRemote("Phone", "RemoteEvent")
		if phoneListen then
			regConn(phoneListen.OnClientEvent:Connect(function(kind, payload)
				if not isAliveEpoch() then return end
				if kind == "State" and type(payload) == "table" then
					if type(payload.State) == "string" then
						missionState.phoneState = payload.State
					end
					if type(payload.Note) == "string" and payload.Note ~= "" then
						missionState.phoneNote = payload.Note
					elseif payload.State == "waiting" then
						missionState.phoneNote = nil
					end
				end
			end))
		end

		local exorciseRem = getRemote("CurseExorcised", "RemoteEvent")
		if exorciseRem then
			regConn(exorciseRem.OnClientEvent:Connect(function(info)
				if not isAliveEpoch() then return end
				Automation.stats.kills = Automation.stats.kills + 1
				farm.postKillLootUntil = math.max(farm.postKillLootUntil, os.clock() + AC_LIMITS.automation.postKillLootHoldSec)
				if type(info) == "table" and (info.Boss or info.Kind == "Boss") then
					ctx.logEvent("Boss exorcised", ("Defeated %s"):format(tostring(info.Name or info.Boss or "Boss")))
				end
			end))
		end

		-- Rebuild friendly NPC lookup from server mission pins (never swing at witnesses/allies/bodies!)
		local function rebuildMissionFriendlies(pins)
			table.clear(missionState.friendlyModels)
			if type(pins) ~= "table" then return end
			for _, pin in ipairs(pins) do
				if type(pin) == "table" and typeof(pin.Model) == "Instance" and pin.Model:IsA("Model") then
					local k = tostring(pin.Kind or "")
					if k == "talk" or k == "ally" or k == "help" or k == "body" then
						missionState.friendlyModels[pin.Model] = true
					end
				end
			end
		end

		-- Smart Witness / Case dialogue responder (Missions.luau:781-888, Crowd/Case.luau)
		local missionEv  = getRemote("MissionEvent", "RemoteEvent")
		local missionAct = getRemote("MissionAction", "RemoteEvent")
		local pickupEv   = getRemote("PickupEvent", "RemoteEvent")

		local function scheduleMissionTalkResponse(ev)
			if not isFarmRunning() or ctx.StaffPaused or not missionAct then return end
			local askId = (type(ev.Ask) == "string" and ev.Ask ~= "") and ev.Ask or nil
			local choices = (type(ev.Choices) == "table" and #ev.Choices > 0) and ev.Choices or nil
			local npcName = tostring(ev.Name or "witness")
			local talkStamp = os.clock()
			missionState.pendingTalk = { ask = askId, choices = choices, name = npcName, at = talkStamp }

			regTask(task.spawn(function()
				task.wait(0.38 + rng:NextNumber() * 0.22)
				if not isAliveEpoch() or not isFarmRunning() or ctx.StaffPaused then return end
				if not missionState.pendingTalk or missionState.pendingTalk.at ~= talkStamp then return end

				if askId and choices then
					local bestChoice = nil
					local bestScore = -999
					for _, ch in ipairs(choices) do
						if type(ch) == "table" and ch.Id ~= nil then
							local cid = tostring(ch.Id)
							local low = cid:lower()
							local wordLow = tostring(ch.Word or ""):lower()
							local seenKey = npcName .. ":" .. cid
							local already = (missionState.askedTalks[seenKey] == true)
							local score = 0
							if low == "leave" or low == "back" or low == "no" then
								score = -100
							elseif low == "noproof" or wordLow:find("no proof", 1, true) then
								score = -50
							elseif low == "accuse" or low == "yes" then
								score = already and -30 or 5 -- Gather clues/stories first before accusing
							elseif low == "more" then
								score = already and -20 or 15
							else
								score = already and -10 or 50 -- Investigative / proof choices first
							end
							if score > bestScore then
								bestScore = score
								bestChoice = ch
							end
						end
					end

					if bestChoice and tostring(bestChoice.Id):lower() ~= "leave" and bestScore > -80 then
						local cid = tostring(bestChoice.Id)
						missionState.askedTalks[npcName .. ":" .. cid] = true
						pcall(function() missionAct:FireServer("talk", askId, cid) end)
						return
					end
				end

				-- Pure text dialogue or only "leave" left -> advance/close cleanly so ProximityPrompts re-enable
				if LocalPlayer:GetAttribute("InDialogue") == true then
					tapKeyCodeSafe(Enum.KeyCode.Q)
					task.wait(0.18)
					if LocalPlayer:GetAttribute("InDialogue") == true then
						tapKeyCodeSafe(Enum.KeyCode.E)
					end
				end
				missionState.pendingTalk = nil
			end))
		end

		-- Phone incoming call handler (PlayerScripts/Missions.luau:175-306 -> CallAction:Fire("answer"))
		local function handlePhoneCall()
			if farm.phoneRingPending or not isPhoneJobsRequested() or ctx.StaffPaused then return end
			local callState = LocalPlayer:GetAttribute("MissionCall")
			if callState ~= "ringing" and callState ~= "talking" then return end
			local now = os.clock()
			if now - farm.lastPhoneAnswerAt < 1.8 then return end
			farm.phoneRingPending = true
			farm.lastPhoneAnswerAt = now

			regTask(task.spawn(function()
				local lim = AC_LIMITS.automation
				if LocalPlayer:GetAttribute("MissionCall") == "ringing" then
					local delaySec = lim.phoneAnswerMinSec + rng:NextNumber() * (lim.phoneAnswerMaxSec - lim.phoneAnswerMinSec)
					task.wait(delaySec)
					if not isAliveEpoch() or not isPhoneJobsRequested() or ctx.StaffPaused then
						farm.phoneRingPending = false
						return
					end
					-- Prefer Missions.luau's own CallAction BindableEvent so ringtone & UI state sync cleanly!
					local ps = LocalPlayer:FindFirstChild("PlayerScripts")
					local mScript = ps and ps:FindFirstChild("Missions")
					local callAction = mScript and mScript:FindFirstChild("CallAction")
					if callAction and callAction:IsA("BindableEvent") then
						pcall(function() callAction:Fire("answer") end)
					elseif missionAct then
						pcall(function() missionAct:FireServer("answer") end)
					end
					task.wait(0.35)
				end

				-- While talking, step through lines cleanly via E (Missions.luau MissionPhone binding)
				-- so Missions.luau itself sends MissionAction("go") and hides the phone UI!
				local talkStart = os.clock()
				local taps = 0
				while isAliveEpoch() and isPhoneJobsRequested() and not ctx.StaffPaused
					and LocalPlayer:GetAttribute("MissionCall") == "talking"
					and (os.clock() - talkStart) < 4.5
					and taps < 12
				do
					taps = taps + 1
					tapKeyCodeSafe(Enum.KeyCode.E)
					task.wait(0.28)
				end

				-- Fallback only if VIM wasn't available and call is still open in talking state
				if isAliveEpoch() and isPhoneJobsRequested() and LocalPlayer:GetAttribute("MissionCall") == "talking" and missionAct then
					pcall(function() missionAct:FireServer("go") end)
				end
				farm.phoneRingPending = false
			end))
		end

		regConn(LocalPlayer:GetAttributeChangedSignal("MissionCall"):Connect(function()
			if not isAliveEpoch() then return end
			local st = LocalPlayer:GetAttribute("MissionCall")
			if st == "ringing" or st == "talking" then
				handlePhoneCall()
			end
		end))

		-- MissionEvent.OnClientEvent sends a SINGLE table argument `ev` with `ev.Kind` (verified v1301)
		if missionEv then
			regConn(missionEv.OnClientEvent:Connect(function(ev)
				if not isAliveEpoch() or type(ev) ~= "table" then return end
				local kind = tostring(ev.Kind or "")
				if kind == "Call" then
					task.delay(0.15, function()
						if isAliveEpoch() then handlePhoneCall() end
					end)
				elseif kind == "Drive" or kind == "Depart" or kind == "Return" then
					local nowT = os.clock()
					local isBack = (kind == "Return") or (kind == "Drive" and ev.Back == true)
					if isBack then
						missionState.returning = true
						missionState.traveling = true
						missionState.travelingSince = nowT
						missionState.active = false
						missionState.rawPins = {}
						table.clear(missionState.friendlyModels)
					else
						local alreadyHere = missionState.active
							and LocalPlayer:GetAttribute("MissionCover") ~= true
							and (nowT - (missionState.arriveAt or 0)) < 12.0
						if not alreadyHere then
							missionState.traveling = true
							missionState.travelingSince = nowT
							missionState.returning = false
						end
						if kind == "Depart" then
							missionState.rawPins = {}
							table.clear(missionState.friendlyModels)
						end
					end
					missionState.pendingTalk = nil
					missionState.route = nil
				elseif kind == "Arrive" then
					missionState.active = true
					missionState.traveling = false
					missionState.travelingSince = 0
					missionState.returning = false
					missionState.completePending = false
					missionState.completeSince = 0
					missionState.arriveAt = os.clock()
					missionState.jobId = ev.Id or missionState.jobId
					missionState.place = ev.Place or missionState.place
					missionState.phase = tostring(ev.Stage or "investigate")
					missionState.stage = 1
					missionState.rows = type(ev.List) == "table" and ev.List or {}
					missionState.rawPins = type(ev.Pins) == "table" and ev.Pins or {}
					missionState.route = nil
					missionState.bossSpotArrived = 0
					missionState.pendingTalk = nil
					table.clear(missionState.askedTalks)
					table.clear(missionState.doorUseCooldown)
					missionState.fsm.state = "OBJECTIVE"
					missionState.fsm.objKind = nil
					missionState.fsm.objKey = nil
					missionState.fsm.stuckStage = 0
					missionState.fsm.bestDist = math.huge
					rebuildMissionFriendlies(missionState.rawPins)
				elseif kind == "Objectives" then
					missionState.active = true
					if LocalPlayer:GetAttribute("MissionCover") ~= true then
						missionState.traveling = false
					end
					if type(ev.List) == "table" then missionState.rows = ev.List end
					if type(ev.Pins) == "table" then
						missionState.rawPins = ev.Pins
						rebuildMissionFriendlies(missionState.rawPins)
					end
					if type(ev.Stage) == "string" then missionState.phase = ev.Stage end
				elseif kind == "Stage" then
					if type(ev.Stage) == "number" then missionState.stage = ev.Stage end
					missionState.route = nil
				elseif kind == "Route" then
					missionState.route = {
						key    = ev.Key,
						ok     = ev.Ok == true,
						via    = ev.Via,
						points = type(ev.Points) == "table" and ev.Points or nil,
						walk   = ev.Walk,
						at     = os.clock(),
					}
				elseif kind == "Door" then
					-- Server teleporting us through a mission door / freight elevator (Missions.luau:1873 doorFade)
					missionState.doorFadeUntil = os.clock() + (tonumber(ev.In) or 0.22) + 0.65
					missionState.route = nil
				elseif kind == "Talk" then
					scheduleMissionTalkResponse(ev)
				elseif kind == "Complete" then
					missionState.completePending = true
					missionState.completeSince = os.clock()
					missionState.rawPins = {}
					missionState.route = nil
					missionState.pendingTalk = nil
					table.clear(missionState.friendlyModels)
					farm.lastMissionDoneAt = os.clock()
				elseif kind == "Failed" or kind == "Home" then
					missionState.active = false
					missionState.traveling = false
					missionState.travelingSince = 0
					missionState.returning = false
					missionState.completePending = false
					missionState.completeSince = 0
					missionState.rawPins = {}
					missionState.rows = {}
					missionState.route = nil
					missionState.bossSpotArrived = 0
					missionState.pendingTalk = nil
					missionState.pickupCar = nil
					table.clear(missionState.friendlyModels)
					table.clear(missionState.askedTalks)
					table.clear(missionState.doorUseCooldown)
					missionState.fsm.state = "IDLE"
					missionState.fsm.objKind = nil
					missionState.fsm.objKey = nil
					missionState.fsm.stuckStage = 0
					missionState.fsm.bestDist = math.huge
				end
			end))
		end

		-- PickupEvent.OnClientEvent mirrors MissionPickup._cars so we ALWAYS catch our ride (verified v1301)
		if pickupEv then
			regConn(pickupEv.OnClientEvent:Connect(function(ev)
				if not isAliveEpoch() or type(ev) ~= "table" then return end
				if ev.K == "Come" and type(ev.Plan) == "table" and ev.Plan.Lead == LocalPlayer.UserId then
					missionState.pickupCar = {
						id      = ev.Plan.Id,
						plan    = ev.Plan,
						mine    = true,
						boardAt = nil,
						leaving = false,
						gone    = false,
					}
				elseif ev.K == "Board" and missionState.pickupCar and missionState.pickupCar.id == ev.Id then
					missionState.pickupCar.boardAt = ev.At or os.clock()
				elseif (ev.K == "Leave" or ev.K == "Gone") and missionState.pickupCar and missionState.pickupCar.id == ev.Id then
					missionState.pickupCar = nil
				end
			end))
		end
	end
end
