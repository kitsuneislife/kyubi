-- Connections, notifications, ping and unload.
return function(ctx)
	local hub = ctx.hub
	local HttpService = game:GetService("HttpService")
	local RunService = game:GetService("RunService")
	local Stats = game:GetService("Stats")
	local ResumeRecord = require("./resume-record")
	local Settings = require("./settings")
	local warn = hub.warn
	local ENV = ctx.ENV
	local EPOCH = ctx.EPOCH
	local LocalPlayer = ctx.LocalPlayer
	local Library = ctx.Library
	local S = ctx.S

	-- ============================================================================
	-- LIFECYCLE, PING, NOTIFICATIONS & CLEAN UNLOAD
	-- ============================================================================
	local function isAliveEpoch()
		return (not ctx.Unloading) and (not ctx.Unloaded) and ENV.__FluffyCalamityEpoch == EPOCH
	end
	ctx.isAliveEpoch = isAliveEpoch

	local function isConnStillAlive(c)
		if not c then return false end
		local t = type(c)
		if t == "function" then
			return true
		end
		if t == "table" then
			-- Custom Lua signals (e.g. VisualPacket.OnClientEvent) have :Disconnect() without a .Connected boolean!
			if c.Connected == false then return false end
			return type(c.Disconnect) == "function" or c.Connected == true
		end
		local ok, alive = pcall(function() return c.Connected == true end)
		return ok and alive
	end

	local function regConn(conn)
		if conn then
			local list = ctx.Connections
			if #list >= 256 then
				local writeIdx = 0
				for i = 1, #list do
					local c = list[i]
					if isConnStillAlive(c) then
						writeIdx = writeIdx + 1
						list[writeIdx] = c
					end
				end
				for i = #list, writeIdx + 1, -1 do
					list[i] = nil
				end
			end
			list[#list + 1] = conn
		end
		return conn
	end
	ctx.regConn = regConn

	local function regTask(th)
		if th then
			local list = ctx.Threads
			if #list >= 128 then
				local writeIdx = 0
				for i = 1, #list do
					local cur = list[i]
					if cur and coroutine.status(cur) ~= "dead" then
						writeIdx = writeIdx + 1
						list[writeIdx] = cur
					end
				end
				for i = #list, writeIdx + 1, -1 do
					list[i] = nil
				end
			end
			list[#list + 1] = th
		end
		return th
	end
	ctx.regTask = regTask

	local function regCleanup(fn)
		if type(fn) == "function" then table.insert(ctx.Cleanups, fn) end
		return fn
	end
	ctx.regCleanup = regCleanup

	local function spawnLoop(name, fn)
		local th = task.spawn(function()
			while isAliveEpoch() do
				local ok, err = pcall(fn)
				if not ok then
					warn(("[Fluffy Calamity][%s] %s"):format(tostring(name), tostring(err)))
					task.wait(0.5)
				end
			end
		end)
		return regTask(th)
	end
	ctx.spawnLoop = spawnLoop

	local function notify(title, text, duration)
		if Library and type(Library.Notify) == "function" then
			pcall(Library.Notify, Library, {
				Title = tostring(title or "Fluffy"),
				Description = tostring(text or ""),
				Time = tonumber(duration) or 3,
			})
		end
	end
	ctx.notify = notify

	local smoothPingMs = 55
	local smoothWireRttMs = 55
	local pingInitialized = false
	local lastPingRead = 0
	local function refreshPingSamples()
		local t = os.clock()
		if (t - lastPingRead) < 0.25 and pingInitialized then
			return
		end
		lastPingRead = t
		local dataPingMs = nil
		local wireRttMs = nil
		pcall(function()
			local net = Stats:FindFirstChild("Network")
			local srv = net and net:FindFirstChild("ServerStatsItem")
			local dp = srv and srv:FindFirstChild("Data Ping")
			if dp and type(dp.GetValue) == "function" then
				local v = tonumber(dp:GetValue())
				if v and v > 0 and v < 2000 then dataPingMs = v end
			end
		end)
		pcall(function()
			-- LocalPlayer:GetNetworkPing() returns one-way latency in seconds -> RTT ms = v * 2000
			local v = LocalPlayer:GetNetworkPing()
			if type(v) == "number" and v > 0 and v < 2 then
				wireRttMs = v * 2000
			end
		end)

		local effectiveMs = nil
		if wireRttMs and dataPingMs then
			-- Clamp Data Ping replication-queue inflation against true wire RTT (+25% + 12ms server tick margin)
			effectiveMs = math.min(dataPingMs, wireRttMs * 1.25 + 12)
		elseif wireRttMs then
			effectiveMs = wireRttMs
		elseif dataPingMs then
			effectiveMs = dataPingMs
		end

		if effectiveMs then
			if not pingInitialized then
				smoothPingMs = effectiveMs
				smoothWireRttMs = wireRttMs or effectiveMs
				pingInitialized = true
			else
				smoothPingMs = smoothPingMs * 0.65 + effectiveMs * 0.35
				if wireRttMs then
					smoothWireRttMs = smoothWireRttMs * 0.65 + wireRttMs * 0.35
				else
					smoothWireRttMs = smoothPingMs
				end
			end
		end
	end

	local function getPingMs()
		refreshPingSamples()
		return math.clamp(math.floor(smoothPingMs + 0.5), 10, 800)
	end
	ctx.getPingMs = getPingMs

	local function getWireRttMs()
		refreshPingSamples()
		return math.clamp(math.floor(smoothWireRttMs + 0.5), 10, 800)
	end
	ctx.getWireRttMs = getWireRttMs

	local function getOneWayPingSec()
		refreshPingSamples()
		return math.clamp(smoothWireRttMs * 0.0005, 0.005, 0.40)
	end
	ctx.getOneWayPingSec = getOneWayPingSec

	function ctx.applyPerf()
		pcall(function()
			if type(setfpscap) == "function" then
				if S.perf.lowPower then
					setfpscap(25)
				elseif tonumber(S.perf.fpsCap) and S.perf.fpsCap > 0 then
					setfpscap(S.perf.fpsCap)
				else
					setfpscap(0)
				end
			end
		end)
		pcall(function()
			RunService:Set3dRenderingEnabled(not S.perf.disable3d)
		end)
	end

	-- Local event log: the last 200 events in memory, and one line each in a workspace file. Nothing leaves the machine.
	local EVENT_LOG_FILE = "KyubiCalamity_events.log"
	ctx.events = {}
	function ctx.logEvent(title, description)
		local entry = { at = os.time(), title = tostring(title), text = tostring(description or "") }
		local events = ctx.events
		events[#events + 1] = entry
		if #events > 200 then table.remove(events, 1) end
		if type(appendfile) ~= "function" then return end
		local line = ("%s  %s: %s\n"):format(os.date("%Y-%m-%d %H:%M:%S", entry.at), entry.title, entry.text)
		task.spawn(pcall, function()
			if type(isfile) == "function" and type(writefile) == "function" and not isfile(EVENT_LOG_FILE) then
				writefile(EVENT_LOG_FILE, "")
			end
			appendfile(EVENT_LOG_FILE, line)
		end)
	end

	-- Restarting the script in the next server is the loader's work (src/core/reload when it runs without
	-- one). Here is only the note of what was running, one file per account.
	local RESUME_FILE = "KyubiResume-" .. LocalPlayer.UserId .. ".json"
	local OWN_TELEPORT_WINDOW = 30 -- seconds from our request to the teleport starting [design]
	ctx.lastServerSwitchAt = 0

	-- A raid runs on its own server: getting there and back is ours while a farm is on
	local function isOwnTeleport()
		if ctx.StaffPaused then return false end
		if LocalPlayer:GetAttribute("InRaid") ~= nil then return true end
		local function recent(at) return at > 0 and os.clock() - at <= OWN_TELEPORT_WINDOW end
		return recent((ctx.farm and ctx.farm.lastRaidStartAt) or 0)
			or (S.ui.autoReexec == true and recent(ctx.lastServerSwitchAt))
	end

	function ctx.watchTeleports()
		regConn(LocalPlayer.OnTeleport:Connect(function(state)
			pcall(function()
				local record = nil
				if state ~= Enum.TeleportState.Failed and isOwnTeleport() then
					record = ResumeRecord.build(function(id)
						if id == "FarmGoal" then return ctx.goals:running() end
						if Settings.schema.byId[id] then return ctx.store:get(id) == true end
						local toggle = ctx.Toggles[id]
						return toggle ~= nil and toggle.Value == true
					end, game.JobId, os.time())
				end
				ctx.store:flush() -- the next server reads the goal from it
				if record then
					writefile(RESUME_FILE, HttpService:JSONEncode(record))
				elseif isfile(RESUME_FILE) then
					delfile(RESUME_FILE)
				end
			end)
		end))
	end

	-- Switches on what our own teleport interrupted, once
	function ctx.resumeActivities()
		local ok, record = pcall(function()
			if not isfile(RESUME_FILE) then return nil end
			local text = readfile(RESUME_FILE)
			delfile(RESUME_FILE)
			return HttpService:JSONDecode(text)
		end)
		if not ok then return end
		local activities = ResumeRecord.accept(record, game.JobId, os.time())
		if #activities == 0 then return end
		-- The old switches only show the goal again: which one it is, the settings already say
		ctx.Library:WithoutSaving(function()
			for _, id in ipairs(activities) do
				local toggle = ctx.Toggles[id]
				if Settings.schema.byId[id] and id ~= "FarmGoal" then
					ctx.store:set(id, true)
				elseif toggle then
					pcall(toggle.SetValue, toggle, true)
				end
			end
		end)
		if table.find(activities, "FarmGoal") then ctx.goals:start() end
		ctx.notify("Kyubi", "Carrying on after the teleport.", 6)
	end

	function ctx.Unload(opts)
		if ctx.Unloaded or ctx.Unloading then return end
		ctx.Unloading = true
		S.parry.enabled = false
		S.qte.autoClash = false
		S.qte.autoVeilChant = false
		S.qte.autoMomentum = false
		S.farm.enabled = false
		S.farm.rerollFarm = false
		S.farm.rerollReincarnate = false
		S.farm.autoBoss = false
		S.farm.autoRaid = false
		S.farm.autoPhoneJobs = false
		S.farm.autoClanQuests = false
		S.farm.instaKill = false
		S.farm.autoStats = false
		S.quest.enabled = false
		S.esp.enabled = false
		S.move.flyEnabled = false
		S.move.noclipEnabled = false
		S.move.speedEnabled = false
		S.world.fullbright = false
		S.world.noFog = false
		S.world.disablePostFx = false
		local isReexec = (type(opts) == "table" and opts.isReexec == true)
		pcall(function() RunService:Set3dRenderingEnabled(true) end)
		if not isReexec then
			pcall(function() if type(setfpscap) == "function" then setfpscap(0) end end)
		end
		for i = #ctx.Cleanups, 1, -1 do
			pcall(ctx.Cleanups[i])
		end
		for _, th in ipairs(ctx.Threads) do
			pcall(task.cancel, th)
		end
		for _, conn in ipairs(ctx.Connections) do
			if type(conn) == "function" then
				pcall(conn)
			elseif conn then
				pcall(function() conn:Disconnect() end)
			end
		end
		table.clear(ctx.Cleanups)
		table.clear(ctx.Threads)
		table.clear(ctx.Connections)
		if Library then
			if Library.Unloaded ~= true and type(Library.Unload) == "function" then
				pcall(Library.Unload, Library)
			end
			if type(Library.Signals) == "table" then
				for i = #Library.Signals, 1, -1 do
					local c = Library.Signals[i]
					Library.Signals[i] = nil
					if c then pcall(function() c:Disconnect() end) end
				end
			end
		end
		ctx.Library = nil
		ctx.ThemeManager = nil
		ctx.SaveManager = nil
		ctx.Window = nil
		if ENV.__FluffyCalamityCtx == ctx then
			ENV.__FluffyCalamityCtx = nil
		end
		if _G.__FluffyCalamityCtx == ctx then
			_G.__FluffyCalamityCtx = nil
		end
		ctx.Unloaded = true
		ctx.Unloading = false
	end
end
