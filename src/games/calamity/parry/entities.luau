-- Who is a threat, who is an ally, and what each one is doing.
return function(ctx)
	local parry = ctx.parry
	local Players = game:GetService("Players")
	local CollectionService = game:GetService("CollectionService")
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S
	local ParryEngine = parry.ParryEngine
	local GameAdapter = ctx.GameAdapter
	local FRIENDLY_TAGS = parry.FRIENDLY_TAGS
	local SHIKIGAMI_PATTERNS = parry.SHIKIGAMI_PATTERNS

	-- ========================================================================
	-- ENTITY CLASSIFICATION, OWN-SUMMON / PARTY / FRIENDLY FILTER & SCALE
	-- ========================================================================
	function ParryEngine.isInCounterStance(model, now)
		if not model then return false end
		if model:GetAttribute("ShadowStance") == true then
			return true
		end
		local exp = ParryEngine.activeCounters[model]
		if not exp then return false end
		if (now or os.clock()) <= exp then
			return true
		end
		ParryEngine.activeCounters[model] = nil
		return false
	end

	local function isTruthyAttr(v)
		return v ~= nil and v ~= false and v ~= ""
	end

	local function isPartyAllyOwner(ownerVal, myChar)
		if ownerVal == nil then return false end
		local myParty = LocalPlayer:GetAttribute("PartyId") or LocalPlayer:GetAttribute("Party")
		if not isTruthyAttr(myParty) then return false end
		if myChar and isTruthyAttr(myChar:GetAttribute("Sparring")) then return false end
		for _, plr in ipairs(Players:GetPlayers()) do
			if plr ~= LocalPlayer and (ownerVal == plr.UserId or ownerVal == plr.Name) then
				local pChar = plr.Character
				local theirParty = plr:GetAttribute("PartyId") or plr:GetAttribute("Party") or (pChar and pChar:GetAttribute("PartyId"))
				local sparring = pChar and isTruthyAttr(pChar:GetAttribute("Sparring"))
				if theirParty == myParty and not sparring then
					return true
				end
			end
		end
		return false
	end

	-- Detect client-cloned Workspace.Rika belonging to LocalPlayer (Rika/init.luau sets NO owner attr on clone!)
	local function isLocalPlayersRikaClone(model, myChar)
		if not myChar or myChar:GetAttribute("RikaDrawn") ~= true then return false end
		if model.Name ~= "Rika" then return false end
		local rRoot = GameAdapter.getModelRoot(model)
		local myRoot = GameAdapter.getModelRoot(myChar)
		if not rRoot or not myRoot then return true end
		local myDist = (rRoot.Position - myRoot.Position).Magnitude
		for _, plr in ipairs(Players:GetPlayers()) do
			if plr ~= LocalPlayer and plr.Character and plr.Character:GetAttribute("RikaDrawn") == true then
				local oRoot = GameAdapter.getModelRoot(plr.Character)
				if oRoot and (rRoot.Position - oRoot.Position).Magnitude + 2.0 < myDist then
					return false
				end
			end
		end
		return myDist <= 42
	end

	-- The game never says who an NPC is after, so take it to be the closest player.
	local function npcIsAfterMe(npc)
		local root = npc and GameAdapter.getModelRoot(npc)
		if not root or Players:GetPlayerFromCharacter(npc) then return false end
		local mine, closest = nil, math.huge
		for _, p in ipairs(Players:GetPlayers()) do
			local r = p.Character and p.Character:FindFirstChild("HumanoidRootPart")
			local d = r and (r.Position - root.Position).Magnitude
			if d and p == LocalPlayer then mine = d end
			if d and d < closest then closest = d end
		end
		return mine ~= nil and mine <= closest
	end

	local function getModelScaleFactor(model)
		if not model then return 1.0 end
		if model:GetAttribute("Mammoth") == nil and model:GetAttribute("SpecialEncounter") == nil then
			return 1.0
		end
		local ok, sc = pcall(function() return model:GetScale() end)
		local s = (ok and type(sc) == "number" and sc > 1.2) and math.clamp(sc, 1.0, 5.5) or 4.2
		return 1.0 + (s - 1.0) * 0.55
	end

	function ParryEngine.classifyEntity(model, isAttacking)
		if typeof(model) ~= "Instance" or not model:IsA("Model") then
			return nil, false
		end
		local mName = model.Name
		if mName == "MammothCopy" or mName == "MammothFlight" then
			return "visual_clone", false
		end
		local myChar = LocalPlayer.Character
		if model == myChar then
			return "self", false
		end

		-- BossFight instance isolation (BossFight.Apart)
		if myChar then
			local myFight = myChar:GetAttribute("InBossFight")
			local theirFight = model:GetAttribute("InBossFight")
			if (myFight ~= nil or theirFight ~= nil) and myFight ~= theirFight then
				return "other_instance", false
			end
		end

		-- Owned Shikigami / Full Summon / Rika belonging to LocalPlayer or non-sparring party ally
		local ownerId = model:GetAttribute("SummonOf")
			or model:GetAttribute("FullOf")
			or model:GetAttribute("OwnerId")
			or model:GetAttribute("OwnerUserId")
			or model:GetAttribute("Owner")
		local summoner = model:GetAttribute("Summoner")
		if ownerId == LocalPlayer.UserId or ownerId == LocalPlayer.Name or summoner == LocalPlayer.Name or summoner == LocalPlayer.UserId then
			return "ally_summon", false
		end
		if mName == ("Rika_" .. LocalPlayer.Name) or isLocalPlayersRikaClone(model, myChar) then
			return "ally_summon", false
		end
		if isPartyAllyOwner(ownerId, myChar) or isPartyAllyOwner(summoner, myChar) then
			return "ally_summon", false
		end

		local plr = Players:GetPlayerFromCharacter(model)
		if plr then
			if plr == LocalPlayer then return "self", false end
			local myParty = LocalPlayer:GetAttribute("PartyId") or LocalPlayer:GetAttribute("Party")
			local theirParty = plr:GetAttribute("PartyId") or plr:GetAttribute("Party") or model:GetAttribute("PartyId")
			local sparring = (myChar and isTruthyAttr(myChar:GetAttribute("Sparring"))) or isTruthyAttr(model:GetAttribute("Sparring"))
			if isTruthyAttr(myParty) and myParty == theirParty and not sparring then
				return "party_ally", false
			end
			return "player", S.parry.parryPlayers == true
		end
		-- What a player summoned counts as that player, and so does a summon whose owner can't be told
		local owner = GameAdapter.ownerOf(model)
		if owner == "player" or (owner == "unknown" and model:GetAttribute("RaidFoe") == nil) then
			return "player_summon", S.parry.parryPlayers == true
		end

		-- Filter out friendly NPCs, shops, civilians, escorts, witnesses & peaceful Kaisen townsfolk
		for _, tag in ipairs(FRIENDLY_TAGS) do
			if CollectionService:HasTag(model, tag) then
				return "friendly_npc", false
			end
		end
		local faction = tostring(model:GetAttribute("Faction") or "")
		if faction == "Ally" or faction == "Civilian" or faction == "Friendly"
			or model:GetAttribute("Ally") == true
			or model:GetAttribute("Friendly") == true
			or model:GetAttribute("EscortAlly") == true
			or model:GetAttribute("Escort") ~= nil
			or model:GetAttribute("EscortOf") ~= nil
			or model:GetAttribute("MissionEscort") ~= nil
			or model:GetAttribute("Witness") == true
			or model:GetAttribute("StoryPerson") ~= nil
			or model:GetAttribute("Assessor") ~= nil
		then
			return "friendly_npc", false
		end
		if model:GetAttribute("Civilian") == true
			and model:GetAttribute("Disguised") ~= true
			and model:GetAttribute("CurseUser") ~= true
		then
			return "friendly_npc", false
		end
		if model:GetAttribute("KaisenFolk") == true or faction == "Kaisen" then
			local kState = tostring(model:GetAttribute("KaisenState") or "")
			if kState == "escort" then
				return "friendly_npc", false
			end
			if not isAttacking then
				local kAggro = model:GetAttribute("KaisenAggro")
				local isHostileKaisen = (kState == "fight")
					or (kAggro ~= nil and kAggro ~= 0 and kAggro ~= false)
					or (model:GetAttribute("InCombat") == true)
					or (model:GetAttribute("HasWeapon") == true)
				if not isHostileKaisen then
					return "friendly_npc", false
				end
			end
		end

		local isBossModel = CollectionService:HasTag(model, "Boss")
			or CollectionService:HasTag(model, "MahoragaBoss")
			or CollectionService:HasTag(model, "OgiBoss")
			or model:GetAttribute("Boss") ~= nil
			or model:GetAttribute("BossId") ~= nil
			or model:GetAttribute("ChallengeBoss") ~= nil

		-- Explicit CurseUsers / Raid humanoid foes BEFORE "Curse" substring check
		if model:GetAttribute("CurseUser") == true
			or model:GetAttribute("CurseUserGrade") ~= nil
			or faction == "CurseUser"
			or model:GetAttribute("RaidFoe") ~= nil
		then
			return "npc", S.parry.parryNpcs == true
		end

		local parentName = model.Parent and model.Parent.Name or ""
		local isShikigami = (parentName == "TenShadows")
			or (model:GetAttribute("Shikigami") ~= nil and model:GetAttribute("Shikigami") ~= false)
			or (model:GetAttribute("FullSummon") ~= nil)
		if not isShikigami then
			for _, pat in ipairs(SHIKIGAMI_PATTERNS) do
				if mName:find(pat, 1, true) then
					isShikigami = true
					break
				end
			end
		end
		if isShikigami and os.clock() < (ParryEngine.ownSummonUntil[mName:sub(1, 6)] or 0) then
			return "ally_summon", false
		end
		if isShikigami then
			return "shikigami", (S.parry.parryShikigami == true) or (isBossModel and S.parry.parryNpcs == true)
		end

		if CollectionService:HasTag(model, "Beast")
			or model:GetAttribute("Beast") ~= nil
			or model:GetAttribute("CurseGrade") ~= nil
			or model:GetAttribute("Vengeful") == "Spirit"
			or model:GetAttribute("SpecialEncounter") ~= nil
			or model:GetAttribute("CursePersona") ~= nil
			or model:GetAttribute("Curse") == true
			or model:GetAttribute("Mammoth") ~= nil
			or mName:find("Curse", 1, true)
		then
			return "curse", (S.parry.parryCurses == true) or (isBossModel and S.parry.parryNpcs == true)
		end

		return "npc", S.parry.parryNpcs == true
	end

	local function isAttackerIncapacitated(model)
		if not model or not model.Parent then return true end
		local hum = model:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health <= 0 then return true end
		-- Not Limp: it is still set when an enemy gets up swinging, and those hits landed unanswered
		if model:GetAttribute("Died") or model:GetAttribute("Ragdolled") == true then
			return true
		end
		local st = tostring(model:GetAttribute("state") or "")
		if st == "Stun" or st == "Guardbreak" or st == "Ragdoll" or st == "Dead" then
			return true
		end
		return false
	end

	local function hasRuntimeUnparryable(model, props)
		if type(props) == "table" then
			if props.Unparryable == true or props.MUnparry == true then
				return true
			end
		end
		if model then
			if model:GetAttribute("MUnparry") == true or model:GetAttribute("Unparryable") == true then
				return true
			end
		end
		return false
	end

	parry.npcIsAfterMe = npcIsAfterMe
	parry.getModelScaleFactor = getModelScaleFactor
	parry.isAttackerIncapacitated = isAttackerIncapacitated
	parry.hasRuntimeUnparryable = hasRuntimeUnparryable
end
