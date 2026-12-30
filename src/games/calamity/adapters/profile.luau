-- Reads the raw facts of the player's character and keeps the profile that every system asks (ctx.Character).
return function(ctx)
	local Workspace = game:GetService("Workspace")
	local Guard = require("../decide/guard")
	local MoveRules = require("../decide/move-rules")
	local Profile = require("../decide/profile")
	local LocalPlayer = ctx.LocalPlayer
	local GameAdapter = ctx.GameAdapter
	local S = ctx.S

	local REFRESH_SEC = 0.25
	local BARS = { "HotbarSlot", "HotbarSlot2", "HotbarSlot3" }
	-- A status without the St_ prefix must match exactly: a word search would also find a resistance
	local BARE_STATUSES = { sealed = true, confiscated = true, burntout = true, burnout = true, brokenarm = true, armbroken = true }

	-- guardMemory: the parry engine reports its guards here, and the profile asks whether they work
	local Character = { guardMemory = Guard.guardMemory() }
	ctx.Character = Character

	local cached, cachedAt = nil, 0
	-- Energy in this life: the most seen, the last seen, and whether it ever rose
	local highestEnergy, lastEnergy, energyRose = nil, nil, false
	local loggedStatuses = {}

	-- The settings store is opened by the new UI; until then the old rows decide
	local function setting(id)
		return ctx.store and ctx.store:get(id)
	end

	local function readStatuses(char)
		local found = {}
		for _, owner in ipairs({ LocalPlayer, char }) do
			for name, value in pairs(owner:GetAttributes()) do
				local plain = name:lower():gsub("[^%a]", "")
				if name:sub(1, 3) == "St_" or BARE_STATUSES[plain] then
					-- A number this large can only be the server time at which the status ends
					if type(value) == "number" and value > 1e6 then
						value = value > Workspace:GetServerTimeNow()
					end
					found[name] = value
				end
			end
		end
		return found
	end

	-- Bar and slot of a move: the lit bar first, since that is where it can be fired
	local function readSlot(tool, lit)
		local slot = tonumber(tool:GetAttribute(BARS[lit])) or (lit == 1 and tonumber(tool:GetAttribute("BarPlaceNow")))
		if slot then return lit, slot end
		for bar, attribute in ipairs(BARS) do
			slot = tonumber(tool:GetAttribute(attribute))
			if slot then return bar, slot end
		end
		return nil, nil
	end

	local function readMove(tool, lit)
		local bar, slot = readSlot(tool, lit)
		local zoneNeed = tonumber(tool:GetAttribute("ZoneNeed"))
		-- Guards and heals are fired by name from any bar; an attack must be on one
		local isAttack = MoveRules.ATTACK_KINDS[MoveRules.ruleFor(tool.Name, zoneNeed).kind]
		if isAttack and not slot then return nil end
		local ready, why = GameAdapter.isAbilityToolReady(tool, false)
		if GameAdapter.isUntamed(tool) then
			ready, why = false, "untamed"
		end
		return {
			name = tool.Name,
			bar = bar,
			slot = slot,
			onLitBar = not isAttack or bar == lit,
			holdKey = tool:GetAttribute("HoldKey") == true,
			zoneNeed = zoneNeed,
			cost = GameAdapter.getSkillCastCost(tool.Name),
			ready = ready,
			why = why,
			tool = tool,
		}
	end

	local function readMoves(char)
		local moves, seen = {}, {}
		local barNow = tonumber(LocalPlayer:GetAttribute("BarNow"))
		local lit = (barNow == 2 or barNow == 3) and barNow or 1
		-- A held tool leaves the backpack for the character
		for _, container in pairs({ LocalPlayer:FindFirstChildOfClass("Backpack"), char }) do
			for _, tool in ipairs(container:GetChildren()) do
				if tool:IsA("Tool") and tool:GetAttribute("WeaponClass") ~= nil and not seen[tool.Name] then
					seen[tool.Name] = true
					moves[#moves + 1] = readMove(tool, lit)
				end
			end
		end
		return moves
	end

	-- nil when the inventory can't be read, which is not the same as empty
	local function readItems()
		local inventory = LocalPlayer:FindFirstChild("Inventory")
		if not inventory then return nil end
		local items = {}
		for name, value in pairs(inventory:GetAttributes()) do
			items[name] = tonumber(value)
		end
		return items
	end

	-- A reader that errors leaves its fact unread
	local function try(reader, ...)
		local ok, value = pcall(reader, ...)
		return ok and value or nil
	end

	-- The attribute of the character, else of the player
	local function readNumber(char, name)
		return tonumber(char:GetAttribute(name)) or tonumber(LocalPlayer:GetAttribute(name))
	end

	local function readFacts()
		local char = GameAdapter.getLocalCharacter()
		if not char then return { alive = false } end
		local energyNow = readNumber(char, "CursedEnergy")
		if energyNow then
			energyRose = energyRose or (lastEnergy ~= nil and energyNow > lastEnergy)
			highestEnergy, lastEnergy = math.max(highestEnergy or 0, energyNow), energyNow
		end
		return {
			alive = true,
			energyAttr = LocalPlayer:GetAttribute("Energy"),
			energyNow = energyNow,
			-- No note confirms MaxCursedEnergy: without it, the most seen in this life, which is only a
			-- maximum once the energy has risen to it and gone down again
			energyMax = readNumber(char, "MaxCursedEnergy")
				or (energyRose and energyNow and energyNow < highestEnergy and highestEnergy or nil),
			reservesCap = tonumber(LocalPlayer:GetAttribute("ReservesCap")),
			defenseCap = tonumber(LocalPlayer:GetAttribute("DefenseCap")),
			technique = LocalPlayer:GetAttribute("Technique"),
			weapon = char:GetAttribute("Weapon"),
			level = tonumber(LocalPlayer:GetAttribute("Level")),
			grade = LocalPlayer:GetAttribute("Grade"),
			nodes = try(GameAdapter.getOwnedSkillNodes),
			moves = try(readMoves, char),
			items = try(readItems),
			statuses = try(readStatuses, char),
			lives = tonumber(LocalPlayer:GetAttribute("Lives")),
			perma = LocalPlayer:GetAttribute("LifeMode") == "perma",
		}
	end

	-- The current profile, at most REFRESH_SEC old
	function Character.profile()
		local now = os.clock()
		if cached and now - cachedAt < REFRESH_SEC then return cached end
		cached = Profile.build(
			readFacts(),
			{ energy = setting("BuildEnergy"), fight = setting("BuildFight") },
			{ guardRefused = Character.guardMemory:state(now) == "refused" }
		)
		cachedAt = now
		for _, name in ipairs(cached.unknownStatuses) do
			if not loggedStatuses[name] then
				loggedStatuses[name] = true
				ctx.hub.print("[KyubiCalamity] status effect not known yet: " .. name)
			end
		end
		return cached
	end

	-- The line for the player and the notes under it
	function Character.describe()
		return Profile.describe(Character.profile())
	end

	-- What the farm may use. The old rows choose hotbar slots, so the names on them are the picks
	function Character.moveSettings()
		local mode = setting("FarmMoves")
		if mode then return { mode = mode, picks = setting("FarmMovePicks") } end
		local picks = {}
		for _, move in ipairs(Character.profile().moves) do
			if move.slot and S.farm.skills["Slot " .. move.slot] == true then
				picks[move.name] = true
			end
		end
		return { mode = "picks", picks = picks }
	end

	-- A new life starts with nothing learned
	ctx.regConn(LocalPlayer.CharacterAdded:Connect(function()
		cached, highestEnergy, lastEnergy, energyRose = nil, nil, nil, false
		Character.guardMemory = Guard.guardMemory()
	end))
end
