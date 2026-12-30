-- Tells the settings store what the game offers now: bosses, moves, stats and destinations. It only reads what is
-- already loaded, asks the server for nothing, and an empty answer keeps the list there was.
local BossNames = require("./farm/boss-names")
local Settings = require("./settings")

local STATS = { "Strength", "Defense", "Agility", "Intelligence", "Barrier" }
local OBJECTIVE = "[Quest] Current Objective"

return function(ctx)
	local store, settings, Movement = ctx.store, ctx.settings, ctx.Movement
	local LocalPlayer = ctx.LocalPlayer
	local offered = {}

	local function offer(id, options)
		if #options == 0 then return end
		store:setLiveOptions(id, options)
		local names = {}
		for index, option in ipairs(options) do names[index] = option.key .. "=" .. option.label end
		local text = table.concat(names, "\0")
		if offered[id] == text then return end
		offered[id] = text
		settings.reapply({ id }) -- the game code goes by the new names
	end

	local function bosses()
		local journal = ctx.scene.JournalMod and ctx.scene.JournalMod.Bosses
		if type(journal) ~= "table" then return end
		local options = {}
		for _, boss in ipairs(journal) do
			local key = tostring(boss.Key or boss.Name or "")
			local was = {}
			for _, option in ipairs(Settings.schema.byId.FarmBossTargets.options) do
				if BossNames.fromLabel(journal, option.label) == boss then
					was[#was + 1] = option.label
				end
			end
			options[#options + 1] = { key = key, label = tostring(boss.Name or key), was = was }
		end
		offer("FarmBossTargets", options)
	end

	local function moves()
		local options = {}
		for _, move in ipairs(ctx.Character.profile().moves) do
			options[#options + 1] = {
				key = move.name,
				label = move.name,
				was = move.slot and move.bar == 1 and { "Slot " .. move.slot } or nil,
				place = ("%d %d %s"):format(move.bar or 9, move.slot or 9, move.name),
			}
		end
		table.sort(options, function(a, b) return a.place < b.place end)
		offer("FarmMovePicks", options)
	end

	local function stats()
		local options = {}
		for _, name in ipairs(STATS) do
			if LocalPlayer:GetAttribute(name) ~= nil then
				options[#options + 1] = { key = string.lower(name), label = name }
			end
		end
		offer("FarmFocusStat", options)
	end

	-- Looks through the map, so not while a goal runs
	local function destinations()
		local options = {}
		for _, name in ipairs(Movement.refreshDestinations()) do
			if name == OBJECTIVE then
				options[#options + 1] = { key = "objective", label = "Current objective", was = { OBJECTIVE } }
			else
				options[#options + 1] = { key = name, label = name }
			end
		end
		offer("MoveTravelTarget", options)
		settings.reapply({ "MoveTravelTarget" }) -- the scan drops a target that is out of sight
		return #options
	end
	settings.refreshDestinations = destinations

	-- Game parts we have not found yet [unverified in game]
	store:setMissingHook("assessment", "Not available yet: this part of the game is not known.")
	store:setMissingHook("stat-output", "Not available yet: this stat is not known.")
	if type(setfpscap) ~= "function" then store:setMissingHook("fps-cap", "Your executor can't limit the frame rate.") end
	store:setMissingHook("stat-reserves", "Not available yet: this stat is not known.")

	for name, job in pairs({ bosses = bosses, moves = moves, stats = stats }) do
		ctx.errorLog:run("list of " .. name, job)
		ctx.scheduler:add({ name = "list of " .. name, rate = 1 / 5, run = job })
	end
	ctx.errorLog:run("list of destinations", destinations)
	ctx.scheduler:add({
		name = "list of destinations",
		rate = 1 / 30,
		run = function()
			if not ctx.goals:running() then destinations() end
		end,
	})
end
