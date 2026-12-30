-- Listens to the game for kills, rewards and boss rooms.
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
	local getRemote = farm.getRemote
	local isFarmRunning = farm.isFarmRunning

	-- ========================================================================
	-- PROGRESSION & BOSS ROOM / CHALLENGE EVENT LISTENERS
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
				farm.postKillLootUntil = math.max(farm.postKillLootUntil, os.clock() + AC_LIMITS.automation.postKillLootHoldSec)
				local title = (type(payload) == "table" and tostring(payload.Title or payload.Name or "Job Completed")) or "Job Completed"
				ctx.logEvent("Job completed", ("Finished %s (Session total: %d)."):format(title, Automation.stats.missions))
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
	end
end
