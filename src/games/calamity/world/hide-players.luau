-- Hide players: other players are not drawn on this screen. Only how they look here changes, never where they are
-- or what they hold, so nothing that aims or defends reads anything else.
return function(ctx)
	local Players = game:GetService("Players")
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S

	local hidden = {} -- player to { char, was = { [instance] = { property, its value } } }

	local function restore(inst, was)
		pcall(function() inst[was[1]] = was[2] end) -- it may be destroyed
	end

	local function show(player)
		for inst, was in pairs(hidden[player].was) do restore(inst, was) end
		hidden[player] = nil
	end

	local function hide(player, char)
		local entry = hidden[player] or { char = char, was = {} }
		hidden[player] = entry
		for inst, was in pairs(entry.was) do
			if not inst:IsDescendantOf(char) then -- a dropped weapon
				restore(inst, was)
				entry.was[inst] = nil
			end
		end
		for _, inst in ipairs(char:GetDescendants()) do
			local property, off = nil, nil
			if inst:IsA("BasePart") or inst:IsA("Decal") then
				property, off = "LocalTransparencyModifier", 1
			elseif inst:IsA("BillboardGui") or inst:IsA("SurfaceGui") then
				property, off = "Enabled", false
			end
			if property and inst[property] ~= off then
				if not entry.was[inst] then entry.was[inst] = { property, inst[property] } end
				inst[property] = off
			end
		end
	end

	-- Someone Auto Parry may answer has to be seen
	local function mayFight(char)
		if S.parry.enabled and S.parry.parryPlayers then return true end
		local mine = LocalPlayer.Character
		return char:GetAttribute("Sparring") ~= nil or (mine ~= nil and mine:GetAttribute("Sparring") ~= nil)
	end

	local function update()
		local wanted = {}
		if S.perf.hidePlayers then
			for _, player in ipairs(Players:GetPlayers()) do
				local char = player.Character
				if player ~= LocalPlayer and char and not mayFight(char) then wanted[player] = char end
			end
		end
		for player, entry in pairs(hidden) do
			if wanted[player] ~= entry.char then show(player) end
		end
		for player, char in pairs(wanted) do hide(player, char) end
	end
	ctx.updateHiddenPlayers = update

	ctx.scheduler:add({ name = "hide players", rate = 2, run = update })
	ctx.regCleanup(function()
		for player in pairs(hidden) do show(player) end
	end)
end
