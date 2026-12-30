-- What every feature shares: the error log, the one loop for slow work, and the settings store.
--
-- ctx.store is the one source of the settings. The old modules read ctx.S and the old menu has controls of its own;
-- ctx.settings keeps both in step with the store, here and nowhere else. A new window needs only ctx.store.
local ErrorLog = require("../../core/error-log")
local Scheduler = require("../../core/scheduler")
local SettingsStore = require("../../core/settings-store")
local LegacySettings = require("./legacy-settings")
local Settings = require("./settings")

local PATH = "KyubiCalamity.json"
local OLD_COPY = "KyubiCalamity.old.json" -- the old hub's file, as it was before the migration

-- These fight, move or can't be undone, so each run starts with them off; only our own teleport brings them back.
local OFF_AT_START = {
	"FarmAutoStats", "FarmRerollReincarnate", "ParryEnabled", "InstaKillEnabled", "MoveFly", "MoveNoclip", "MoveSpeedBoost",
}

return function(ctx)
	local HttpService = game:GetService("HttpService")
	local RunService = game:GetService("RunService")
	local S = ctx.S
	local schema = Settings.schema

	-- ------------------------------------------------------------------ errors and slow work

	ctx.errorLog = ErrorLog.new({
		clock = os.clock,
		onNew = function(entry) ctx.logEvent("Error", ("%s: %s"):format(entry.feature, entry.message)) end,
		onStop = function(feature, message)
			ctx.logEvent("Stopped", ("%s kept failing: %s"):format(feature, message))
			ctx.notify("Kyubi", feature .. " kept failing and was stopped. The rest goes on.", 8)
		end,
	})
	ctx.scheduler = Scheduler.new({
		clock = os.clock,
		connect = function(step) return RunService.Heartbeat:Connect(step) end,
		log = ctx.errorLog,
		cancel = task.cancel,
	})
	ctx.regCleanup(function() ctx.scheduler:destroy() end)

	-- ------------------------------------------------------------------ the store

	local files = nil
	if type(isfile) == "function" and type(readfile) == "function" and type(writefile) == "function" then
		files = { exists = isfile, read = readfile, write = writefile }
	end
	local before = nil
	if files then
		pcall(function() before = isfile(PATH) and readfile(PATH) or nil end)
	end
	local store, report = SettingsStore.open({
		schema = schema,
		path = PATH,
		version = Settings.version,
		migrations = Settings.migrations,
		files = files,
		json = {
			encode = function(value) return HttpService:JSONEncode(value) end,
			decode = function(text) return HttpService:JSONDecode(text) end,
		},
		clock = os.clock,
		onError = function(id, err) ctx.errorLog:report("setting " .. id, err) end,
	})
	ctx.store = store
	if report.status == "migrated" and before then
		pcall(function()
			if not isfile(OLD_COPY) then writefile(OLD_COPY, before) end
		end)
	end
	for _, id in ipairs(OFF_AT_START) do store:set(id, false) end

	local lastFailure = nil
	ctx.scheduler:add({
		name = "settings",
		rate = 4,
		run = function()
			local saved, why = store:step()
			if not saved and why ~= lastFailure then ctx.logEvent("Settings", "Not saved: " .. tostring(why)) end
			lastFailure = why
		end,
	})
	ctx.regCleanup(function() store:flush() end)

	-- ------------------------------------------------------------------ what a change does besides its value

	local function dismount(style)
		if style ~= "below" then ctx.Automation.dismountUnderneath() end
	end
	local function perf() ctx.applyPerf() end
	local function staff() ctx.Guards.refreshStaffAction() end
	local EFFECTS = {
		ParryEnabled = function(on) if not on then ctx.GameAdapter.releaseBlock("toggle_off") end end,
		ParryShowHitboxes = function(on) if not on then ctx.HitboxMath.clearVisualizer() end end,
		InstaKillEnabled = function(on) if not on then ctx.InstaKill.reset() end end,
		FarmCombatStyle = dismount,
		GuardStaff = staff,
		GuardStaffAction = staff,
		GuardPermaProtect = function(on) if not on then ctx.Movement.permaEvading = false end end,
		UiHideName = function(on) ctx.applyHideName(on) end,
		PerfLowPower = perf,
		PerfFpsCap = perf,
	}

	-- ------------------------------------------------------------------ ctx.S and the old menu

	local settings = {}
	ctx.settings = settings
	local started = false
	local refreshing = false
	local applied = 0

	local function runEffect(id, value)
		if EFFECTS[id] then ctx.errorLog:run("setting " .. id, EFFECTS[id], value) end
	end

	local function same(a, b)
		if type(a) ~= "table" or type(b) ~= "table" then return a == b end
		for key, on in pairs(a) do if on and not b[key] then return false end end
		for key, on in pairs(b) do if on and not a[key] then return false end end
		return true
	end

	-- Shows a value on an old control without treating it as the player's change
	local function show(control, value)
		if not control or same(control.Value, value) then return end
		refreshing = true
		pcall(control.SetValue, control, value)
		refreshing = false
	end

	local function refreshControl(id)
		local library = ctx.Library
		if not library then return end
		if id == "FarmQueue" or id == "FarmQueueOn" then
			local priorities = LegacySettings.priorities(store, schema)
			for index = 1, 5 do show(library.Options["FarmPriority" .. index], priorities[index]) end
			return
		end
		show(library.Toggles[id] or library.Options[id], LegacySettings.controlValue(store, schema, id))
	end

	local function apply(id)
		if ctx.Unloading or ctx.Unloaded then return end
		applied += 1
		LegacySettings.write(S, store, schema, id)
		if started then runEffect(id, store:get(id)) end
		refreshControl(id)
	end

	for _, entry in ipairs(schema.entries) do
		LegacySettings.write(S, store, schema, entry.id)
		store:onChanged(entry.id, function() apply(entry.id) end)
	end

	-- From an old control. `held`: the script moved it (the reroll plan), so it counts for this run and is not saved.
	function settings.fromControl(id, value, held)
		if refreshing or value == nil or ctx.Unloading or ctx.Unloaded then return end
		local priority = tonumber(string.match(id, "^FarmPriority(%d)$"))
		if priority then
			local order, on = LegacySettings.withPriority(store, schema, priority, value)
			store:set("FarmQueue", order)
			store:set("FarmQueueOn", on)
			refreshControl("FarmQueue")
			return
		end
		if not schema.byId[id] then return end
		if held then
			LegacySettings.write(S, store, schema, id, value)
			runEffect(id, value)
			return
		end
		local count = applied
		store:set(id, LegacySettings.fromControl(store, schema, id, value))
		-- the same value again still ends what the script had put in its place
		if applied == count then apply(id) end
	end

	-- Gives settings that the script had changed for a while their own value back
	function settings.reapply(ids)
		for _, id in ipairs(ids) do apply(id) end
	end

	function settings.labels(id)
		return LegacySettings.labels(store, schema, id)
	end

	function settings.controlValue(id)
		return LegacySettings.controlValue(store, schema, id)
	end

	-- Called once every module is there: what was saved takes effect
	function settings.begin()
		started = true
		for id in pairs(EFFECTS) do
			if store:get(id) ~= schema.byId[id].default then runEffect(id, store:get(id)) end
		end
		-- the loader has already told that nothing can be saved
		if report.message and files then ctx.notify("Kyubi", report.message, 10) end
	end

	-- One old farm switch was pressed. Once the goals run the farm, the switches together choose one.
	function settings.switchFarm()
		local goals = ctx.goals
		if not goals then return end
		local goal, activities = LegacySettings.goalFor(function(id)
			local toggle = ctx.Toggles[id]
			return toggle ~= nil and toggle.Value == true
		end)
		if goal == "reroll" then
			-- its plan has no way into the goals yet, and it must not end a life while nothing levels the character
			goals:stop("Off")
			ctx.Toggles.FarmReroll:SetValue(false)
			ctx.notify("Reroll Farm", "Not available in this version yet.", 8)
			return
		elseif not goal then
			goals:stop("Off")
			return
		end
		if store:set("FarmGoal", goal) ~= goal then return end -- not a goal (yet): start nothing else in its place
		if activities then store:set("FarmQueueOn", activities) end
		goals:start()
	end
end
