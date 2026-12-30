-- The window: src/ui with this game's settings, live rows and buttons. Loaded last, because opening it starts what
-- was saved. Features listen to ctx.store and never to the window.
local Layout = require("./ui-layout")
local Scope = require("../../core/scope")
local Settings = require("./settings")
local UI = require("../../ui/init")

return function(ctx)
	local hub = ctx.hub
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S
	local ParryEngine, Minigames = ctx.ParryEngine, ctx.Minigames
	local Automation, Movement = ctx.Automation, ctx.Movement

	-- Closing the window closes everything, and closing everything closes the window
	local scope = Scope.new("window", { cancel = task.cancel })
	scope:add(function()
		if hub.unloadHub then hub.unloadHub("closed") else ctx.Unload() end
	end)
	ctx.regCleanup(function()
		scope:clean()
		ctx.window = nil
	end)
	hub.gameUnload = ctx.Unload

	local function open()
		ctx.elevateThread() -- some executors give the menu's parent only to a raised thread
		local tweaks = hub.Config.Version.Tweaks
		local win = UI.window({
			game = "Calamity",
			version = ("%d.%03d"):format(tweaks // 100, tweaks),
			settings = Settings.schema,
			store = ctx.store,
			layout = Layout,
			scope = scope,
			onAction = function(id) ctx.status:press(id) end,
		})
		ctx.window = win
		for _, notice in ipairs(ctx.waitingNotices) do win:notify(notice) end
		table.clear(ctx.waitingNotices)

		-- -------------------------------------------------------------- live rows

		local function attribute(name, other)
			return tostring(LocalPlayer:GetAttribute(name) or other)
		end
		local INFOS = {
			FightCounts = function()
				local st, qte = ParryEngine.CombatLog.stats, Minigames.stats
				return ("%d parried, %d dodged, %d blocked, %d hits taken (%d not seen), %d timed keys\nLast: %s (%d in the log)"):format(
					st.parry, st.perfectDodge, st.block, st.hit + st.guardbreak, st.unhandledHit or 0,
					qte.clashSolved + qte.veilSolved + qte.momentumSolved,
					tostring(ParryEngine.lastHudSummary or "nothing yet"), #(ParryEngine.CombatLog.logs or {})
				)
			end,
			InstaKillNow = function() return tostring(ctx.InstaKill.status or "Off") end,
			JobNow = function() return tostring(Automation.jobSummary or "No active job") end,
			GradeNow = function() return attribute("Grade", "-") end,
			RaidNow = function() return tostring(Automation.raidSummary or "Outside raid") end,
			RerollNow = function() return tostring(ctx.RerollFarm.status) end,
			BossBoard = function()
				local char, root = ctx.GameAdapter.getLocalCharacter()
				if not char then return "Shown while your character is alive." end
				local rows = ctx.farm.bossBoard(char, root.Position, os.clock())
				return #rows > 0 and table.concat(rows, "\n") or "None of your chosen bosses is known yet."
			end,
			StatPoints = function()
				return ("%s (limit per stat: %s)"):format(attribute("InvestmentPoints", 0), attribute("StatCap", 100))
			end,
			QuestNow = function() return S.quest.enabled and tostring(ctx.QuestState.summary) or "Off" end,
			TravelNow = function() return tostring(Movement.getTravelStatus()) end,
			StaffNow = function()
				local names = {}
				for _, name in pairs(ctx.ActiveStaff) do names[#names + 1] = tostring(name) end
				table.sort(names)
				return #names > 0 and table.concat(names, ", ") or "None"
			end,
			BuildSummary = function()
				local char = LocalPlayer.Character
				return ("Level %s, %s, %s, %s"):format(attribute("Level", 1), attribute("Clan", "no clan"),
					attribute("Grade", "no grade"), char and tostring(char:GetAttribute("Weapon") or "Fist") or "-")
			end,
			ServerVersion = function() return tostring(game.PlaceVersion) end,
			LastError = function()
				local entries = ctx.errorLog:entries()
				local last = entries[#entries]
				return last and last.feature .. ": " .. last.message or "none"
			end,
		}
		for id, read in pairs(ctx.debugPage.infos) do INFOS[id] = read end
		local shown = {}
		local function refresh()
			if win.state ~= "open" then return end
			for id, read in pairs(INFOS) do
				local ok, text = pcall(read)
				if not ok then
					ctx.errorLog:report("row " .. id, text)
					text = "Can't be read"
				end
				if shown[id] ~= text then
					shown[id] = text
					win:info(id, text)
				end
			end
		end
		refresh()
		ctx.scheduler:add({ name = "window rows", rate = 2, run = refresh })

		-- -------------------------------------------------------------- buttons

		win:onPress("FightLogCopy", function()
			local text, meta = ParryEngine.exportCombatLog(false)
			if text and meta and meta.copied then
				ctx.notify("Fight log", ("Copied %d entries."):format(meta.count or 0))
			else
				ctx.notify("Fight log", "Your executor can't copy. Save the log instead.")
			end
		end)
		win:onPress("FightLogSave", function()
			local text, meta = ParryEngine.exportCombatLog(true)
			if text and meta and meta.savedFile then
				ctx.notify("Fight log", ("Saved %d entries."):format(meta.count or 0))
			elseif text and meta and meta.copied then
				ctx.notify("Fight log", "Your executor can't write files, so the log was copied.")
			else
				ctx.notify("Fight log", "The log could not be saved.")
			end
		end)
		win:onPress("FightLogClear", function()
			ParryEngine.resetCombatLog()
			ParryEngine.lastHudSummary = "Log cleared"
		end)
		win:onPress("TravelGo", function() Movement.startTravel(Movement.getTravelTarget()) end)
		win:onPress("TravelStop", function() Movement.stopTravel("Stopped") end)
		win:onPress("TravelRefresh", function()
			ctx.notify("Travel", ("Found %d destinations."):format(ctx.settings.refreshDestinations() or 0))
		end)
		win:onPress("UnlockShrines", function() Automation.unlockAllShrines() end)
		win:onPress("SwitchServer", function()
			ctx.lastServerSwitchAt = os.clock()
			ctx.Guards.serverHop()
		end)

		for id, press in pairs(ctx.debugPage.actions) do win:onPress(id, press) end

		ctx.status:onChange(function(raw) win:status(raw) end)
	end

	local ok, err = xpcall(open, function(err) return debug.traceback(tostring(err), 2) end)
	if not ok then
		_G.__ClientUIErr = err
		hub.warn("[kyubi] the window did not open: " .. tostring(err))
	end
	-- also without a window, so the hide key and what was saved are not lost
	ctx.settings.begin()
	ctx.resumeActivities()
	ctx.watchTeleports()
	ctx.UIReady = ok
end
