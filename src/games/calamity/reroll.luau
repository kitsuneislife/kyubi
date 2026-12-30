-- Levels a character for special rerolls.
local RerollPlan = require("./decide/reroll-plan")

return function(ctx)
	local Workspace = game:GetService("Workspace")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local CollectionService = game:GetService("CollectionService")
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S
	local isAliveEpoch = ctx.isAliveEpoch
	local regConn = ctx.regConn
	local regTask = ctx.regTask
	local GameAdapter = ctx.GameAdapter

	-- ============================================================================
	-- FLUFFY (CALAMITY) - 09c REROLL FARM
	-- A perma death character earns a special reroll every 20 Curse levels (Specials.Config.RollsPerCurse),
	-- three by Curse 60. Its last death at Curse 20 or higher lets it start over once at level 1 with +1% EXP
	-- per level reached, keeping yen and items. So: level up, buy Double EXP, end the life, do it again.
	--
	-- The route copies a player's video step by step:
	--   1-40   map side quests only, all stat points into Intelligence, Curse Points into Heavenly Restriction
	--   ~20    buy a katana
	--   40-50  Ton Room raid
	--   50-60  map side quests again, Mei Mei on the way for the feathers of her axe
	--   60     Disciplinary Pit until 250,000 yen, lose every life, be reborn
	--   reborn Double EXP, open sealed objects, absorb cores and fragments, same route again
	--
	-- This runs while the goal is Reroll. The queue does the work, in the order of decide/reroll-plan.luau.
	-- Ending a life can't be undone: it needs its own toggle, off at every start, a perma death slot at Curse 60 and nothing in progress.
	-- ============================================================================
	local Reroll = { status = "Off" }
	ctx.RerollFarm = Reroll

	do (function()
		local Automation, Movement, kit = ctx.Automation, ctx.Movement, ctx.Automation.kit

		local BOOST_PRICE     = RerollPlan.BOOST_PRICE
		local LIFE_GAP_SEC    = 9           -- a death takes about 7 s to respawn
		local KATANA_FROM     = 20
		local KATANA_PRICE    = 14000       -- WeaponShop.Pool, sold in every town
		local FEATHERS        = RerollPlan.FEATHERS
		-- Wait after each use, a little over the item's own cooldown. Sealed objects may hold cores and fragments, so they go first
		local EXP_ITEMS       = { { "sealed_box", 5.5 }, { "special_fragment", 5.5 }, { "spirit_core", 3.2 }, { "curse_fragment", 3.2 } }
		local AXE             = { cursed_steel = 10, meimei_feather = 3, kukuru_steel = 6, mammoth_plate = 1 }
		local AXE_PRICE       = 24000
		local STEEL           = { iron_ore = 4, cursed_ichor = 3, wood = 4 } -- one cursed steel, 250 yen
		-- The first four are the video's picks in order, Limb Graft is the one it calls a must before the raid
		local SKILLS          = { "hr_body", "hr_stride", "hr_hide", "hr_body.bulwark", "hr_mend", "hr_mend.limb", "hr_tools", "hr_unread", "hr_breaker", "hr_killer" }

		local plan      = nil
		local ending    = false
		local diedAt    = 0
		local boostAt   = 0
		local eatingExp = false
		local told      = {}

		local function number(name) return tonumber(LocalPlayer:GetAttribute(name)) or 0 end
		-- Whether this is the second life, or nil. What the game shows on a fresh character is not known, so an
		-- absent or odd value never counts as 0: a life ended by mistake can't be given back
		local function isReborn(): boolean?
			local times = LocalPlayer:GetAttribute("Reincarnations")
			if type(times) ~= "number" or times < 0 or times % 1 ~= 0 then return nil end
			return times >= 1
		end
		local function isPerma() return LocalPlayer:GetAttribute("LifeMode") == "perma" end
		-- Items we carry, the drawn weapon included
		local function bag(id)
			local inventory = LocalPlayer:FindFirstChild("Inventory")
			return inventory and tonumber(inventory:GetAttribute(id)) or 0
		end
		local function hasAll(needs)
			for id, count in pairs(needs) do
				if bag(id) < count then return false end
			end
			return true
		end

		local function tellOnce(key, title, text)
			if told[key] then return end
			told[key] = true
			ctx.notify(title, text, 8)
		end

		local function isOn()
			return ctx.goals:running() and ctx.store:get("FarmGoal") == "reroll"
		end

		-- The consent is for one run of this goal
		local function withdraw() ctx.store:set("FarmRerollReincarnate", false) end
		ctx.store:onChanged("FarmGoal", withdraw)
		local wasOn = false
		-- Called by the loop and at each press of the window's button, so that a quick Pause and Start counts
		function Reroll.checkRun()
			local on = isOn()
			if wasOn and not on then withdraw() end
			wasOn = on
		end

		-- What the goal needs, for as long as it runs. The saved settings stay as they are
		local HELD = { "FarmBossTargets", "FarmAutoStats", "FarmAutoFood", "ParryEnabled" }

		local function usePlan(name)
			if plan == name then return end
			plan = name
			local idle = name == "done" or name == "end"
			ctx.settings.reapply(idle and HELD or { "FarmBossTargets" })
			if idle then return end
			for _, id in ipairs({ "FarmAutoStats", "FarmAutoFood", "ParryEnabled" }) do ctx.settings.hold(id, true) end
			if name == "boss" then ctx.settings.hold("FarmBossTargets", { mei = true }) end
		end

		local function isBusy() -- in a raid or a job
			return LocalPlayer:GetAttribute("InRaid") ~= nil or LocalPlayer:GetAttribute("MissionWith") ~= nil
				or LocalPlayer:GetAttribute("MissionCover") == true
		end
		-- Asked again before each step that can't be undone
		local function mayEndNow()
			return isAliveEpoch() and isOn() and S.farm.rerollReincarnate == true and isReborn() == false and not isBusy()
		end

		-- Nothing running that a death or a teleport would ruin
		local function isFree(char)
			return not isBusy() and LocalPlayer:GetAttribute("MissionCall") == nil and not Movement.isLocalInCombat(char)
		end

		local function boostActive()
			return number("BoostExpTill") > Workspace:GetServerTimeNow()
		end

		-- Paid with yen. "buy" is the Robux route and must never be sent
		local function buyBoost(now)
			if boostActive() or number("Yen") < BOOST_PRICE or now - boostAt < 60 then return end
			boostAt = now
			local store = kit.remote("Store", "RemoteEvent")
			if store then pcall(store.FireServer, store, "yen", "DoubleExp") end
		end

		local function absorbItems()
			local use = kit.remote("UseItem", "RemoteFunction")
			if eatingExp or not use then return end
			eatingExp = true
			regTask(task.spawn(function()
				for _, item in ipairs(EXP_ITEMS) do
					local id, gap = item[1], item[2]
					for _ = 1, 99 do
						if not (isAliveEpoch() and isOn() and boostActive()) or bag(id) < 1 then break end
						local _, _, hum = GameAdapter.getLocalCharacter()
						-- A special grade fragment takes a third of our health
						if id == "special_fragment" and not (hum and hum.Health > hum.MaxHealth * 0.7) then break end
						local ok, used = pcall(use.InvokeServer, use, id)
						if not ok or used ~= true then break end
						task.wait(gap)
					end
				end
				task.wait(120)
				eatingExp = false
			end))
		end

		-- ---------------------------------------------------------------- skills and weapon

		-- Called while we kneel at a shrine. Skills of the Heavenly Restriction branch only
		function Reroll.learn()
			local tree, buy = GameAdapter.SkillTree, kit.remote("TreeBuy", "RemoteFunction")
			if not (isOn() and tree and buy) then return end
			for _, id in ipairs(SKILLS) do
				local okCheck, reason = pcall(function() return tree.CheckAny(id, tree.ViewOf(LocalPlayer)) end)
				if okCheck and reason == nil then
					Reroll.lastSkill = id
					local ok, bought = pcall(buy.InvokeServer, buy, id)
					if not ok or bought ~= true then return end
					task.wait(0.4)
				elseif reason == "cp" then
					return -- save up for it instead of skipping ahead
				end
			end
		end

		local drawAt, errandAt, errandBusy = 0, 0, false

		local function drawBest(now)
			local best = bag("meimei_axe") > 0 and "meimei_axe" or bag("katana") > 0 and "katana" or nil
			if not best or now < drawAt or LocalPlayer:GetAttribute("WeaponItem") == best then return end
			drawAt = now + 15
			local use = kit.remote("UseItem", "RemoteFunction")
			if use then regTask(task.spawn(function() pcall(use.InvokeServer, use, best) end)) end
		end

		-- Same as standing at the counter and buying, or at the forge and holding E
		local function shopTask()
			if bag("meimei_axe") < 1 and number("Yen") >= AXE_PRICE + 2500 then
				local needs, steel = table.clone(AXE), {}
				local missing = math.max(AXE.cursed_steel - bag("cursed_steel"), 0)
				needs.cursed_steel = nil
				for id, count in pairs(STEEL) do steel[id] = count * missing end
				if hasAll(needs) and hasAll(steel) then
					return "Making Mei Mei's Axe", function()
						local craft = kit.remote("Crafting", "RemoteFunction")
						if missing > 0 then craft:InvokeServer("make", "cursed_steel", missing) task.wait(1) end
						craft:InvokeServer("make", "meimei_axe", 1)
					end
				end
			end
			if number("Level") >= KATANA_FROM and number("Yen") >= KATANA_PRICE and bag("katana") < 1 and bag("meimei_axe") < 1 then
				return "Buying a katana", function() kit.remote("WeaponShop", "RemoteFunction"):InvokeServer("buy", "katana") end
			end
			return nil
		end

		-- Returns true while it owns the character
		function Reroll.errand(char, hrp, dt, now)
			if not isOn() or ctx.PlaceRole ~= "gameplay" or not isFree(char) then return false end
			if errandBusy then return true end
			drawBest(now)
			if now < errandAt then return false end
			local label, act = shopTask()
			if not label then return false end

			local pins, target, best = ReplicatedStorage:FindFirstChild("ShopPins1129"), nil, math.huge
			for name, at in pairs(pins and pins:GetAttributes() or {}) do
				if typeof(at) == "Vector3" and name:match("^weapon_") and (at - hrp.Position).Magnitude < best then
					target, best = at, (at - hrp.Position).Magnitude
				end
			end
			if not target then return false end
			for _, keeper in ipairs(CollectionService:GetTagged("WeaponShop_Keeper")) do
				local pivot = keeper:IsA("Model") and keeper:IsDescendantOf(Workspace) and keeper:GetPivot()
				if pivot and (pivot.Position - target).Magnitude < 40 then target = pivot.Position + pivot.LookVector * 5 break end
			end
			ctx.Automation.activeTask = "Reroll Farm"
			if ctx.SideQuests.goTo(char, hrp, target, 5, dt, "the weapon shop") then
				kit.setStatus(label)
				errandBusy = true
				regTask(task.spawn(function()
					task.wait(1.5) -- right after arriving shops answer "far"
					pcall(act)
					task.wait(1)
					errandAt, drawAt = os.clock() + 120, 0
					errandBusy = false
				end))
			end
			return true
		end

		-- ---------------------------------------------------------------- ending a life

		local tengen = kit.remote("Tengen", "RemoteEvent")
		if tengen then
			regConn(tengen.OnClientEvent:Connect(function(kind, life)
				if kind ~= "Life" or type(life) ~= "table" or not ending then return end
				if life.Reincarnate ~= "open" then
					ending = false
					ctx.goals:stop("This life can't be reborn")
					ctx.notify("Your Choice", "This life can't be reborn. Choose at Tengen yourself.", 10)
					return
				end
				regTask(task.spawn(function()
					task.wait(6) -- let him finish talking
					if ending and mayEndNow() then
						pcall(tengen.FireServer, tengen, "Choose", "reincarnate")
						Reroll.status = "Being reborn"
					end
				end))
			end))
		end

		local function endLife(char, hum, now)
			ending = true
			Reroll.status = isBusy() and "Waiting for the raid or job to end" or ("Ending this life (%d left)"):format(number("Lives"))
			if now - diedAt < LIFE_GAP_SEC or not isFree(char) or not mayEndNow() then return end
			diedAt = now
			pcall(function()
				hum.Health = 0
				hum:ChangeState(Enum.HumanoidStateType.Dead)
			end)
			task.delay(3, function()
				if not mayEndNow() then return end
				local card = kit.remote("DeathCard", "RemoteEvent")
				if card then pcall(card.FireServer, card, "continue") end
			end)
		end

		-- ---------------------------------------------------------------- what to do next

		local function step()
			Reroll.checkRun()
			S.farm.rerollFarm = isOn() -- side quests and stat points read it
			if not S.farm.rerollFarm then
				if plan then
					ctx.settings.reapply(HELD) -- the player's own choices count again
					plan, ending = nil, false
					Reroll.status = "Off"
				end
				return
			end
			if ctx.StaffPaused or ctx.PlaceRole ~= "gameplay" then
				Reroll.status = "Paused"
				return
			end
			if LocalPlayer:GetAttribute("InTengen") == true or LocalPlayer:GetAttribute("TengenBound") == true then return end
			local char, _, hum = GameAdapter.getLocalCharacter()
			if not char or not hum or hum.Health <= 0 or number("Level") < 1 then return end

			if not isPerma() then
				tellOnce("infinite", "Infinite Lives", "This slot can level up, but only a perma death slot can be reborn for more rerolls.")
			end
			local reborn = isReborn()
			local action, text = RerollPlan.decide({
				level = number("Level"), perma = isPerma(), lives = number("Lives"), reborn = reborn,
				yen = number("Yen"), mayEnd = S.farm.rerollReincarnate == true,
				feathers = bag("meimei_axe") > 0 and FEATHERS or bag("meimei_feather"),
			})
			Reroll.status = text
			if reborn and isFree(char) then
				buyBoost(os.clock())
				if boostActive() then absorbItems() end
			end
			usePlan(action)
			if action == "end" then
				endLife(char, hum, os.clock())
				return
			end
			ending = false
			if action == "done" then
				tellOnce(text, "Reroll", text .. ".")
			end
		end

		-- For the window: what only the player can solve, how far this life is, and the settings it decides itself
		function Reroll.report()
			if not isOn() or not plan then return nil end
			local why, held = "Reroll sets this while it runs", {}
			if plan ~= "done" and plan ~= "end" then
				held.FarmAutoStats, held.FarmAutoFood, held.FarmFocusStat, held.ParryEnabled = why, why, why, why
				if plan == "boss" then held.FarmBossTargets = why end
				if plan == "raid" or plan == "pit" then held.FarmRaidArena, held.FarmRaidRuns = why, why end
			end
			return { needs = plan == "done" and Reroll.status or nil, held = held, order = (RerollPlan.runs(plan)) }
		end

		-- For the queue: what to run now, nothing until the character is there
		function Reroll.plan()
			if not plan and isOn() then step() end
			return RerollPlan.runs(plan or "done")
		end

		ctx.scheduler:add({ name = "RerollFarm", rate = 1, run = step })
	end)() end
end
