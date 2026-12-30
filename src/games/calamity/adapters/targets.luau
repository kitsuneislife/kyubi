-- Reads who a model is and whom it belongs to, for the hostility rule (decide/targets).
return function(ctx)
	local CollectionService = game:GetService("CollectionService")
	local Players = game:GetService("Players")
	local Workspace = game:GetService("Workspace")
	local Targets = require("../decide/targets")
	local LocalPlayer = ctx.LocalPlayer
	local GameAdapter = ctx.GameAdapter

	local OWNER_ATTRIBUTES = { "SummonOf", "FullOf", "OwnerId", "OwnerUserId", "Owner", "Summoner" }
	local PLAYERS_REFRESH_SEC = 1

	-- Ids and names of everyone here. Someone who just joined is "unknown" for a second, which is also refused
	local playersHere, playersAt = {}, -math.huge
	local function getPlayersHere()
		local now = os.clock()
		if now - playersAt >= PLAYERS_REFRESH_SEC then
			playersHere, playersAt = {}, now
			for _, player in ipairs(Players:GetPlayers()) do
				playersHere[player.UserId] = true
				playersHere[player.Name] = true
			end
		end
		return playersHere
	end

	local function isNpc(owner)
		local id = tonumber(owner)
		if id then return id < 0 end -- accounts are positive
		local world = Workspace:FindFirstChild("World")
		local entities = world and world:FindFirstChild("Entities")
		return entities ~= nil and entities:FindFirstChild(tostring(owner)) ~= nil
	end

	-- nil (no summon), "mine", "player", "npc" or "unknown"
	function GameAdapter.ownerOf(model)
		local me = { [LocalPlayer.UserId] = true, [LocalPlayer.Name] = true }
		-- Allies of a shared job carry the id of its host
		local host = LocalPlayer:GetAttribute("MissionWith")
		if type(host) == "number" then me[host] = true end
		local players = getPlayersHere()

		local found = nil
		for _, name in ipairs(OWNER_ATTRIBUTES) do
			local owner = Targets.resolveOwner(model:GetAttribute(name), me, players, isNpc)
			if owner == "mine" or owner == "player" then return owner end
			found = (owner == "unknown" and owner) or found or owner
		end
		local rikaOf = model.Name:match("^Rika_(.+)$")
		if rikaOf and (me[rikaOf] or players[rikaOf]) then
			return me[rikaOf] and "mine" or "player"
		end
		return found
	end

	-- The facts Targets.isHostile asks for
	function GameAdapter.describeEntity(model, friendly)
		return {
			attr = function(name) return model:GetAttribute(name) end,
			hasTag = function(name) return CollectionService:HasTag(model, name) end,
			isPlayer = Players:GetPlayerFromCharacter(model) ~= nil,
			owner = GameAdapter.ownerOf(model),
			friendly = friendly,
			userId = LocalPlayer.UserId,
		}
	end
end
