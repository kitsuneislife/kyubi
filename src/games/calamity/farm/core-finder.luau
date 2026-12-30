-- Boss cores after a kill.
return function(ctx)
	local hub = ctx.hub
	local farm = ctx.farm
	local Workspace = game:GetService("Workspace")
	local CollectionService = game:GetService("CollectionService")
	local print = hub.print
	local LocalPlayer = ctx.LocalPlayer
	local AC_LIMITS = ctx.AC_LIMITS
	local regConn = ctx.regConn
	local Automation = farm.Automation
	local Movement = ctx.Movement
	local myMissionRunId = farm.myMissionRunId
	local promptBlacklist = farm.promptBlacklist
	local findFirstEnabledPrompt = farm.findFirstEnabledPrompt

	-- ========================================================================
	-- AUTO PICK UP BOSS CORE
	-- The game's own name for the core is not known to this script, so nothing about it is hardcoded: a ProximityPrompt counts as the core
	-- when its ObjectText, ActionText, its own name, or its parent's or grandparent's name contains "core". The "Log Pickups Near Me" button
	-- lists every prompt around you (with what it matched) so the rule can be tightened to the real name.
	-- ========================================================================
	local CoreFinder = {
		pending   = {},                                   -- [prompt] = clock it appeared; judged once its text has settled
		cores     = setmetatable({}, { __mode = "k" }),   -- [prompt] = true once it matched the core rule
		since     = setmetatable({}, { __mode = "k" }),
		skipUntil = setmetatable({}, { __mode = "k" }),
		started   = false,
		nextSettle = 0,
		radius    = 150,
		settleSec = 0.35,
		giveUpSec = 25,
	}

	local function coreTextHas(v)
		return type(v) == "string" and v:lower():find("core", 1, true) ~= nil
	end

	function CoreFinder.isCore(pr)
		if pr:GetAttribute("ShopPrompt") or pr:GetAttribute("BountyPrompt") or pr:GetAttribute("ShrinePrompt") then return false end
		local owner = pr:FindFirstAncestorOfClass("Model")
		if owner and owner:FindFirstChildOfClass("Humanoid") then return false end
		if coreTextHas(pr.ObjectText) or coreTextHas(pr.ActionText) or coreTextHas(pr.Name) then return true end
		local par = pr.Parent
		if par then
			if coreTextHas(par.Name) then return true end
			local gp = par.Parent
			if gp and gp ~= Workspace and coreTextHas(gp.Name) then return true end
		end
		return false
	end

	-- Only prompts that appear after the farm starts are watched (a core spawns when the boss dies). Nothing walks the whole workspace.
	function CoreFinder.track(inst)
		if inst.ClassName == "ProximityPrompt" then
			CoreFinder.pending[inst] = os.clock()
		end
	end

	function CoreFinder.start()
		if CoreFinder.started then return end
		CoreFinder.started = true
		regConn(Workspace.DescendantAdded:Connect(CoreFinder.track))
	end

	-- judge the new prompts (at most every 0.1 s); the per-frame lookup below only touches prompts that already matched
	function CoreFinder.settle(now)
		if now < CoreFinder.nextSettle then return end
		CoreFinder.nextSettle = now + 0.1
		for pr, addedAt in pairs(CoreFinder.pending) do
			if not pr.Parent then
				CoreFinder.pending[pr] = nil
			elseif now - addedAt >= CoreFinder.settleSec then
				CoreFinder.pending[pr] = nil
				if CoreFinder.isCore(pr) then
					CoreFinder.cores[pr] = true
				end
			end
		end
	end

	-- nearest enabled core prompt within radius: prompt, position, distance
	function CoreFinder.nearest(myPos, now)
		CoreFinder.start()
		CoreFinder.settle(now)
		local best, bestPos, bestDist = nil, nil, CoreFinder.radius
		for pr in pairs(CoreFinder.cores) do
			if not pr.Parent then
				CoreFinder.cores[pr] = nil
			elseif pr.Enabled and (CoreFinder.skipUntil[pr] or 0) <= now then
				local p = Movement.getModelPos(pr.Parent)
				if p and p.Y >= AC_LIMITS.automation.voidFloorY then
					local d = (p - myPos).Magnitude
					if d < bestDist then
						best, bestPos, bestDist = pr, p, d
					end
				end
			end
		end
		if best then
			CoreFinder.since[best] = CoreFinder.since[best] or now
			if now - CoreFinder.since[best] > CoreFinder.giveUpSec then
				CoreFinder.skipUntil[best] = now + 90
				CoreFinder.since[best] = nil
				return nil
			end
		end
		return best, bestPos, bestDist
	end

	-- every prompt within 120 studs, printed and copied to the clipboard; returns how many. Walks the workspace once, only when the button is pressed.
	function CoreFinder.log()
		local char = LocalPlayer.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		if not hrp then return 0 end
		CoreFinder.start()
		local lines = {}
		for _, pr in ipairs(Workspace:GetDescendants()) do
			if pr.ClassName == "ProximityPrompt" and pr.Parent and pr.Enabled then
				local p = Movement.getModelPos(pr.Parent)
				if p and (p - hrp.Position).Magnitude <= 120 then
					local chain, cur = {}, pr.Parent
					for _ = 1, 3 do
						if cur and cur ~= Workspace then
							chain[#chain + 1] = cur.Name
							cur = cur.Parent
						end
					end
					lines[#lines + 1] = ("%s | action=%q object=%q hold=%s | %.0fm | matchedAsCore=%s"):format(
						table.concat(chain, " < "), tostring(pr.ActionText), tostring(pr.ObjectText), tostring(pr.HoldDuration),
						(p - hrp.Position).Magnitude, tostring(CoreFinder.isCore(pr)))
				end
			end
		end
		table.sort(lines)
		local text = table.concat(lines, "\n")
		print("[KyubiCalamity] prompts within 120 studs:\n" .. text)
		if type(setclipboard) == "function" then pcall(setclipboard, text) end
		return #lines
	end
	Automation.logNearbyPrompts = CoreFinder.log

	-- The claimable-loot list is gathered at most every 0.2 s (it walks every tagged drop and its prompts); each call only measures distances over that list.
	local lootCache = { at = -1, runId = nil, list = {} }

	local function gatherClaimableLoot(runId)
		local list = {}
		local function add(inst, prompt, label)
			if prompt then
				list[#list + 1] = { inst = inst, prompt = prompt, label = label }
			end
		end

		-- 1. Owned LootBags (EC-043)
		for _, bag in ipairs(CollectionService:GetTagged("LootBag")) do
			local forAttr = bag:GetAttribute("For")
			if forAttr == nil or forAttr == runId then
				add(bag, findFirstEnabledPrompt(bag, "LootPrompt") or findFirstEnabledPrompt(bag, nil), "Loot Bag")
			end
		end

		-- 2. Cursed Spirit Manipulation Orbs owned by LocalPlayer
		for _, orb in ipairs(CollectionService:GetTagged("CursedOrb")) do
			if orb:GetAttribute("OrbFor") == LocalPlayer.UserId then
				add(orb, findFirstEnabledPrompt(orb, nil), "Cursed Orb")
			end
		end

		-- 3. Dropped Yen / Items / Heads not yet Taken or Gone (EC-044)
		for _, drop in ipairs(CollectionService:GetTagged("Dropped")) do
			if not drop:GetAttribute("Taken") and not drop:GetAttribute("Gone") then
				local pr = findFirstEnabledPrompt(drop, nil)
				if pr and not pr:GetAttribute("ShopPrompt") and not pr:GetAttribute("BountyPrompt") and not pr:GetAttribute("ShrinePrompt") then
					add(drop, pr, "Dropped Loot")
				end
			end
		end

		-- 4. Severed Head Bounties
		for _, head in ipairs(CollectionService:GetTagged("SeveredHeadCopy")) do
			add(head, findFirstEnabledPrompt(head, nil), "Bounty Head")
		end
		return list
	end

	local function findNearestClaimableLoot(myPos, maxRadius)
		local now = os.clock()
		local runId = myMissionRunId()

		-- the boss core is not a prompt (see Automation.stepCore), so it is not looked for here

		if now - lootCache.at >= 0.2 or lootCache.runId ~= runId then
			lootCache.list = gatherClaimableLoot(runId)
			lootCache.at = now
			lootCache.runId = runId
		end

		local bestPrompt, bestPos, bestLabel, bestDist = nil, nil, nil, maxRadius or 95
		for _, c in ipairs(lootCache.list) do
			local prompt = c.prompt
			if prompt.Parent and prompt.Enabled then
				local exp = promptBlacklist[prompt]
				if not exp or now >= exp then
					local p = Movement.getModelPos(prompt.Parent) or Movement.getModelPos(c.inst)
					if p and p.Y >= AC_LIMITS.automation.voidFloorY then
						local d = (p - myPos).Magnitude
						if d < bestDist then
							bestDist = d
							bestPrompt = prompt
							bestPos = p
							bestLabel = c.label
						end
					end
				end
			end
		end

		return bestPrompt, bestPos, bestLabel, bestDist
	end

	farm.findNearestClaimableLoot = findNearestClaimableLoot
end
