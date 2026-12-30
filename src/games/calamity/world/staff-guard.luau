-- Reacts to staff in the server. Moved untouched (PRV-5).
return function(ctx)
	local scene = ctx.scene
	local Players = game:GetService("Players")
	local HttpService = game:GetService("HttpService")
	local TeleportService = game:GetService("TeleportService")
	local LocalPlayer = ctx.LocalPlayer
	local STAFF_META = ctx.STAFF_META
	local S = ctx.S
	local isAliveEpoch = ctx.isAliveEpoch
	local regConn = ctx.regConn
	local Guards = scene.Guards
	local Movement = scene.Movement
	local GameAdapter = ctx.GameAdapter

	-- ========================================================================
	-- 1. SERVER HOPPER & MODERATOR PROTECTION
	-- ========================================================================
	-- A switch that failed must not leave Guards.hopping set: it blocks every later one, also from the
	-- button. Nothing is asked again here. The reason is shown by src/core/reload.luau.
	local SWITCH_LIMIT = 25 -- seconds (design)
	local failures = 0
	local function switchFailed()
		failures += 1
		ctx.lastServerSwitchAt = 0
		task.delay(6, function()
			Guards.hopping = false
		end)
	end
	regConn(TeleportService.TeleportInitFailed:Connect(function(player)
		if player == LocalPlayer and Guards.hopping then switchFailed() end
	end))

	function Guards.serverHop()
		if Guards.hopping then return false end
		Guards.hopping = true
		ctx.notify("Server Hop", "Finding a new public server...", 4)

		task.spawn(function()
			local targetJob = nil
			pcall(function()
				local url = ("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&limit=100"):format(game.PlaceId)
				local raw = game:HttpGet(url)
				local decoded = HttpService:JSONDecode(raw)
				if type(decoded) == "table" and type(decoded.data) == "table" then
					for _, srv in ipairs(decoded.data) do
						if type(srv) == "table"
							and type(srv.id) == "string"
							and srv.id ~= game.JobId
							and tonumber(srv.playing or 0) < tonumber(srv.maxPlayers or 16) - 1
							and tonumber(srv.playing or 0) >= 1
						then
							targetJob = srv.id
							break
						end
					end
				end
			end)

			if targetJob then
				local ok = pcall(function()
					TeleportService:TeleportToPlaceInstance(game.PlaceId, targetJob, LocalPlayer)
				end)
				if ok then
					local before = failures
					for _ = 1, SWITCH_LIMIT do
						task.wait(1)
						if not isAliveEpoch() or failures ~= before then return end
					end
					ctx.notify("Server Hop", ("Could not change server: no answer in %d s."):format(SWITCH_LIMIT), 6)
					switchFailed()
					return
				end
			end
			pcall(function()
				TeleportService:Teleport(game.PlaceId, LocalPlayer)
			end)
			task.delay(6, function()
				Guards.hopping = false
			end)
		end)
		return true
	end

	function Guards.refreshStaffAction()
		local count = 0
		local names = {}
		for _, label in pairs(ctx.ActiveStaff) do
			count = count + 1
			names[#names + 1] = label
		end

		if not S.guard.staffGuard or count == 0 then
			if ctx.StaffPaused then
				ctx.StaffPaused = false
				ctx.notify("Mod Protection", "Server is clear, resumed.", 3.5)
			end
			return
		end

		local action = S.guard.staffAction or "Pause"
		local joinedList = table.concat(names, ", ")
		if action == "Pause" then
			if not ctx.StaffPaused then
				ctx.StaffPaused = true
				GameAdapter.releaseBlock("staff_pause")
				if type(Movement.stopTween) == "function" then
					Movement.stopTween("Paused (Staff in server)")
				end
				if ctx.Automation and type(ctx.Automation.onStaffPause) == "function" then
					ctx.Automation.onStaffPause()
				end
				ctx.logEvent("Staff Alert", "Moderator joined: " .. joinedList .. " (paused).")
				ctx.notify("Mod Protection", "Moderator in server (" .. joinedList .. "), paused.", 6)
			end
		elseif action == "Hop" then
			ctx.StaffPaused = true
			GameAdapter.releaseBlock("staff_hop")
			if type(Movement.stopTween) == "function" then
				Movement.stopTween("Switching servers")
			end
			if ctx.Automation and type(ctx.Automation.onStaffPause) == "function" then
				ctx.Automation.onStaffPause()
			end
			ctx.logEvent("Staff Hop", "Moderator joined: " .. joinedList .. " (switching server).")
			ctx.notify("Mod Protection", "Moderator detected (" .. joinedList .. "), switching server.", 6)
			Guards.serverHop()
		else
			ctx.StaffPaused = false
			ctx.notify("Staff Alert", "Moderator in server: " .. joinedList, 6)
		end
	end

	local function evaluatePlayerForStaff(plr)
		if not plr or plr == LocalPlayer then return end
		local uid = plr.UserId
		if STAFF_META.knownDevs[uid] then
			ctx.ActiveStaff[uid] = plr.DisplayName
			Guards.refreshStaffAction()
			return
		end

		task.spawn(function()
			local ok, rank = pcall(plr.GetRankInGroup, plr, STAFF_META.groupId)
			if not isAliveEpoch() or not plr.Parent then return end
			if ok and type(rank) == "number" and rank >= STAFF_META.minStaffRank then
				ctx.ActiveStaff[uid] = plr.DisplayName
				Guards.refreshStaffAction()
			end
		end)
	end

	for _, plr in ipairs(Players:GetPlayers()) do
		evaluatePlayerForStaff(plr)
	end
	regConn(Players.PlayerAdded:Connect(function(plr)
		if isAliveEpoch() then evaluatePlayerForStaff(plr) end
	end))
	regConn(Players.PlayerRemoving:Connect(function(plr)
		if not isAliveEpoch() or not plr then return end
		if ctx.ActiveStaff[plr.UserId] then
			ctx.ActiveStaff[plr.UserId] = nil
			Guards.refreshStaffAction()
		end
	end))
end
