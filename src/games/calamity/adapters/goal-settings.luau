-- One way for the goals to read settings: ctx.setting(id), with the ids of settings.luau. Until the settings store
-- is connected the old menu still writes ctx.S.farm, so what it means is worked out here, as settings-migration does
-- for saved files. Reads only.
return function(ctx)
	local Settings = require("../settings")
	local ACTIVITY = {
		["Boss Farm"] = "boss", ["Raids"] = "raid", ["Phone Jobs"] = "jobs", ["Side Quests"] = "quests",
		["Clan & Quests"] = "quests", ["Wanted Bounties"] = "bounties", ["Cursed Grounds"] = "grounds",
		["Nearby Enemies"] = "nearby",
	}
	-- The old switches, in the order their loops ran
	local SWITCHES = {
		{ field = "autoBoss", activity = "boss", goal = "boss" },
		{ field = "autoRaid", activity = "raid", goal = "raid" },
		{ field = "autoPhoneJobs", activity = "jobs", goal = "job" },
		{ field = "autoClanQuests", activity = "quests", goal = "custom" },
	}
	local byId = Settings.schema.byId
	local old = ctx.S.farm

	local function order()
		local list = {}
		if old.enabled then
			for _, name in ipairs(type(old.priority) == "table" and old.priority or {}) do
				local id = ACTIVITY[tostring(name)]
				if id and not table.find(list, id) then table.insert(list, id) end
			end
			return list
		end
		for _, switch in ipairs(SWITCHES) do
			if old[switch.field] == true then table.insert(list, switch.activity) end
		end
		return list
	end

	local function goal()
		if old.enabled then return "custom" end
		local found, count = "off", 0
		for _, switch in ipairs(SWITCHES) do
			if old[switch.field] == true then found, count = switch.goal, count + 1 end
		end
		-- Reroll turns these switches on and off itself: one goal the whole time, so nothing starts over
		return (count > 1 or (count == 1 and old.rerollFarm == true)) and "custom" or found
	end

	local function keyOf(id, label)
		for _, option in ipairs(byId[id].options) do
			if option.label == label or (option.was and table.find(option.was, label)) then return option.key end
		end
		return byId[id].default
	end

	local OLD = {
		FarmGoal = goal,
		FarmQueue = order,
		FarmQueueOn = function()
			local on = {}
			for _, id in ipairs(order()) do on[id] = true end
			return on
		end,
		FarmFiller = function() return "none" end,
		FarmRaidRuns = function() return 0 end, -- the old switch had no limit
		FarmRaidArena = function() return keyOf("FarmRaidArena", old.raidArena) end,
		FarmRaidGrade = function() return keyOf("FarmRaidGrade", old.raidGrade) end,
		FarmRaidAutoSkip = function() return old.raidAutoSkip == true end,
		FarmJobWaitEnemies = function() return old.jobWaitEnemies == true end,
		FarmAutoStats = function() return old.autoStats == true end,
	}

	function ctx.setting(id)
		if ctx.store then return ctx.store:get(id) end
		local read = OLD[id]
		if read then return read() end
		return byId[id].default
	end
end
