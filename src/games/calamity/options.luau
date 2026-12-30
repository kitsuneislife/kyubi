-- The options page.
-- Over 800 lines: moved verbatim by the split (ARC-5 exception).
return function(ctx)
	local hub = ctx.hub
	local RunService = game:GetService("RunService")
	local warn = hub.warn
	local print = hub.print
	local LocalPlayer = ctx.LocalPlayer
	local AC_LIMITS = ctx.AC_LIMITS
	local S = ctx.S
	local isAliveEpoch = ctx.isAliveEpoch
	local regConn = ctx.regConn
	local spawnLoop = ctx.spawnLoop

	-- ============================================================================
	-- FLUFFY (CALAMITY) — 11 HUMANIZED MINIMALIST UI BUILDER (5 TABS, ZERO BLOAT)
	-- ============================================================================
	do (function()
		_G.__ClientPreUIId = type(getthreadidentity) == "function" and getthreadidentity() or -1
		if type(setthreadidentity) == "function" then
			pcall(setthreadidentity, 8)
		end
		_G.__ClientUIErr = nil

		local okUI, errUI = xpcall(function()
			local Library      = ctx.Library
			local ThemeManager = ctx.ThemeManager
			local SaveManager  = ctx.SaveManager
			local GameAdapter  = ctx.GameAdapter
			local ParryEngine  = ctx.ParryEngine
			local Minigames    = ctx.Minigames
			local Guards       = ctx.Guards
			local Movement     = ctx.Movement
			local Automation   = ctx.Automation
			local InstaKill    = ctx.InstaKill
			local notify       = ctx.notify

			-- Always enforce built-in smart combat rules (no clutter toggles needed)
			S.parry.aimPerfectParry   = true
			S.parry.cancelOnFeint     = true
			S.parry.feintOwnSwing     = true
			S.parry.directionalRoll   = true
			S.parry.respectCounters   = true
			S.parry.pingComp          = true
			S.parry.pingWeight        = 0.92
			S.parry.humanizerJitterMs = 10
			S.parry.holdMs            = 195
			S.parry.extraRange        = 4.2
			S.parry.showHitboxes      = S.parry.showHitboxes == true
			S.qte.clashMinMs          = 145
			S.qte.clashMaxMs          = 205
			S.qte.veilMinMs           = 140
			S.qte.veilMaxMs           = 200
			S.qte.momentumOffsetMs    = 68

			local curFps = 60
			if ctx.UIFpsConnection then ctx.UIFpsConnection:Disconnect() end
			ctx.UIFpsConnection = regConn(RunService.RenderStepped:Connect(function(dt)
				if dt > 0.001 then
					curFps = curFps * 0.9 + (1 / dt) * 0.1
				end
			end))

			local versionBadge = "v" .. tostring(S.version)

			local Window = Library:CreateWindow({
				Title                  = "Fluffy",
				Version                = "Calamity",
				TabLayout              = "Side",
				SideTabsWidth          = 172,
				IconRail               = false,
				ExpandIconRail         = false,
				ModuleAccents          = false,
				AdaptiveColumns        = true,
				ShowProfile            = true,
				Username               = true,
				Badge                  = versionBadge,
				ScriptStatus           = true,
				ScriptHeartbeatTimeout = 12,
				GlobalSearch           = true,
				Footer                 = "",
				FooterLeft             = "Fluffy · Calamity",
				FooterRight            = versionBadge,
				Size                   = UDim2.fromOffset(740, 540),
				Center                 = true,
				AutoShow               = true,
				CornerRadius           = 10,
				ToggleButtonIcon       = "shield",
				Resizable              = true,
				NotifySide             = "Right",
				ToggleKeybind          = Enum.KeyCode.RightShift,
				Animations             = {
					ToggleWindow = true,
					TabSwitch    = true,
					Groupbox     = true,
					Dropdown     = true,
					KeyPicker    = true,
					ScriptPulse  = false,
				},
			})
			ctx.Window = Window

			if Library.ScreenGui then
				pcall(function() Library.ScreenGui:SetAttribute("FluffyOwner", "Calamity") end)
			end
			if Library.OverlayScreenGui then
				pcall(function() Library.OverlayScreenGui:SetAttribute("FluffyOwner", "Calamity") end)
			end
			if type(Window.SetProfile) == "function" then
				pcall(Window.SetProfile, Window, {
					Name = S.ui.hideName and "Hidden" or LocalPlayer.DisplayName,
					Game = "Calamity",
				})
			end
			pcall(function() Window:SetScriptStatus("Idle", "Calamity") end)

			if type(Library.OnUnload) == "function" then
				Library:OnUnload(function()
					if not ctx.Unloaded and not ctx.Unloading then
						pcall(ctx.Unload)
					end
				end)
			end

			-- Hide My Name (Stream Privacy)
			local origNameLabels = {}
			local function applyHideName(on)
				S.ui.hideName = on and true or false
				if Window then
					if type(Window.SetUsername) == "function" then
						pcall(Window.SetUsername, Window, S.ui.hideName and "Hidden" or LocalPlayer.Name)
					end
					if type(Window.SetProfile) == "function" then
						pcall(Window.SetProfile, Window, {
							Name = S.ui.hideName and "Hidden" or LocalPlayer.DisplayName,
							Game = "Calamity",
						})
					end
				end
				local gui = Library and Library.ScreenGui
				local pName = type(LocalPlayer.Name) == "string" and LocalPlayer.Name or ""
				local pDisp = type(LocalPlayer.DisplayName) == "string" and LocalPlayer.DisplayName or ""
				if (pName ~= "" or pDisp ~= "") and gui and type(gui.GetDescendants) == "function" then
					local ok, desc = pcall(gui.GetDescendants, gui)
					if ok and type(desc) == "table" then
						for _, obj in ipairs(desc) do
							if obj:IsA("TextLabel") then
								local cur = obj.Text
								if S.ui.hideName then
									if (pName ~= "" and cur:find(pName, 1, true)) or (pDisp ~= "" and cur:find(pDisp, 1, true)) then
										if origNameLabels[obj] == nil then origNameLabels[obj] = cur end
										local masked = cur
										if pDisp ~= "" then masked = masked:gsub(pDisp, "Hidden") end
										if pName ~= "" then masked = masked:gsub(pName, "Hidden") end
										obj.Text = masked
									end
								elseif origNameLabels[obj] ~= nil then
									obj.Text = origNameLabels[obj]
									origNameLabels[obj] = nil
								end
							end
						end
					end
				end
			end

			-- Minimized Top Bar visibility
			local islandBtnRef = nil
			local islandGuardHooked = false
			local function findIslandButton()
				if islandBtnRef and islandBtnRef.Parent then return islandBtnRef end
				local ov = Library and Library.OverlayScreenGui
				if not (ov and type(ov.GetChildren) == "function") then return nil end
				for _, ch in ipairs(ov:GetChildren()) do
					if ch:IsA("TextButton") and ch.ZIndex == 50 and ch:FindFirstChildOfClass("UICorner") then
						for _, d in ipairs(ch:GetChildren()) do
							if d:IsA("TextLabel") then
								local txt = tostring(d.Text or "")
								if txt:find("Fluffy", 1, true) or txt:find("restore", 1, true) then
									islandBtnRef = ch
									return ch
								end
							end
						end
					end
				end
				return nil
			end

			local function applyIslandVisibility(show)
				S.ui.showIsland = (show ~= false)
				local btn = findIslandButton()
				if not btn then return end
				if not islandGuardHooked then
					islandGuardHooked = true
					regConn(btn:GetPropertyChangedSignal("Visible"):Connect(function()
						if not isAliveEpoch() then return end
						if S.ui.showIsland == false and btn.Visible then
							btn.Visible = false
						end
					end))
				end
				if S.ui.showIsland == false then
					btn.Visible = false
				elseif Library and Library.Minimized then
					btn.Visible = true
				end
			end
			ctx.applyIslandVisibility = applyIslandVisibility
			task.defer(function()
				if isAliveEpoch() then applyIslandVisibility(S.ui.showIsland ~= false) end
			end)

			-- Multi-select helper supporting 1-to-many field mappings cleanly
			local function bindGroupedFlags(box, id, text, targetTbl, specs, tooltip)
				local values, defaults = {}, {}
				for _, sp in ipairs(specs) do
					local label, fields = sp[1], sp[2]
					values[#values + 1] = label
					if targetTbl[fields[1]] == true then
						defaults[#defaults + 1] = label
					end
				end
				local ready = false
				local opt = box:AddDropdown(id, {
					Text = text, Values = values, Default = defaults, Multi = true, AllowNull = true, Tooltip = tooltip,
					Callback = function(selected)
						if not ready then return end
						local sel = type(selected) == "table" and selected or {}
						for _, sp in ipairs(specs) do
							local on = (sel[sp[1]] == true)
							for _, f in ipairs(sp[2]) do
								targetTbl[f] = on
							end
						end
					end,
				})
				ready = true
				return opt
			end

			-- Multi-select helper binding directly to a boolean key map (e.g. S.farm.activities / S.farm.skills)
			local function bindBooleanMap(box, id, text, targetMap, orderedValues, tooltip)
				local defaults = {}
				for _, label in ipairs(orderedValues) do
					if targetMap[label] == true then
						defaults[#defaults + 1] = label
					end
				end
				local ready = false
				local opt = box:AddDropdown(id, {
					Text = text, Values = orderedValues, Default = defaults, Multi = true, AllowNull = true, Tooltip = tooltip,
					Callback = function(selected)
						if not ready then return end
						local sel = type(selected) == "table" and selected or {}
						for _, label in ipairs(orderedValues) do
							targetMap[label] = (sel[label] == true)
						end
					end,
				})
				ready = true
				return opt
			end

			local ui = {}

			-- ====================================================================
			-- 5 CLEAN TOP-LEVEL TABS (COMBAT · AUTOMATION · MOVEMENT · VISUALS · SETTINGS)
			-- ====================================================================
			local catMain  = (type(Window.AddCategory) == "function") and Window:AddCategory({ Name = "Main",  Order = 1 }) or Window
			local catOther = (type(Window.AddCategory) == "function") and Window:AddCategory({ Name = "Other", Order = 2 }) or Window

			if type(Window.AddHomeTemplate) == "function" then
				Window:AddHomeTemplate({
					Name     = "Home",
					Icon     = "home",
					Order    = 0,
					Category = catMain,
					Version  = versionBadge,
					Stats    = false,
					Changes  = {
						"Dusty Rose warm velvet redesign",
						"172px sidebar and 740x540 canvas",
						"Same modules, same option ids",
					},
				})
			end

			local tabCombat   = catMain:AddTab({ Name = "Combat",     Icon = "swords",     Description = "Parry, insta kill, clashes" })
			local modAuto     = catMain:AddTab({ Name = "Automation", Icon = "bot",        Description = "Farms, bosses, raids, jobs" })
			local tabMovement = catMain:AddTab({ Name = "Movement",   Icon = "navigation", Description = "Fly, speed, fast travel" })
			local tabVisuals  = catMain:AddTab({ Name = "Visuals",    Icon = "eye",        Description = "Quest arrow, ESP, lighting" })
			local modSettings = catOther:AddTab({ Name = "Settings",   Icon = "settings",   Description = "Safety, themes, configs" })

			-- Each tab (and each Automation sub-tab) is built on its own: one failing line costs that part only, the rest of the menu still loads,
			-- and the reason is printed and shown as a notice.
			local function restoreIdentity()
				-- "lacking capability Plugin" means this thread's permission level dropped part-way through the build; put it back before each section.
				for _, fn in ipairs({ setthreadidentity, set_thread_identity, setidentity, setthreadcontext, set_thread_context, syn and syn.set_thread_identity }) do
					if type(fn) == "function" then pcall(fn, 8) end
				end
			end
			local function safeSection(name, build)
				restoreIdentity()
				local function handler(e) return tostring(e) .. " [identity " .. tostring((getthreadidentity and getthreadidentity()) or (syn and syn.get_thread_identity and syn.get_thread_identity()) or "?") .. "] @ " .. string.gsub(tostring(debug.traceback("", 2)), "%s+", " "):sub(1, 220) end
				local okSection, errSection = xpcall(build, handler)
				if not okSection and string.find(tostring(errSection), "capability", 1, true) then
					task.wait(0.3)
					restoreIdentity()
					okSection, errSection = xpcall(build, handler)
				end
				if not okSection then
					print("[KyubiCalamity] " .. name .. " failed to load: " .. tostring(errSection))
					pcall(function()
						Library:Notify({ Title = "Calamity: " .. name .. " did not load", Description = tostring(errSection):sub(1, 330), Duration = 25 })
					end)
				end
			end

			-- ====================================================================
			-- TAB 1: COMBAT (LEFT: AUTO PARRY | RIGHT: AUTO MINIGAMES & COMBAT LOG)
			-- ====================================================================
			safeSection("Combat tab", function()
				local gbParry = tabCombat:AddGroupbox({
					Side        = "Left",
					Name        = "Auto Parry",
					IconName    = "shield",

				})
				local gbInsta = tabCombat:AddGroupbox({
					Side        = "Right",
					Name        = "Insta Kill",
					IconName    = "skull",

				})
				local gbQte = tabCombat:AddGroupbox({
					Side        = "Right",
					Name        = "Auto Minigames",
					IconName    = "zap",

				})

				local tgParry = gbParry:AddToggle("ParryEnabled", {
					Text    = "Auto Parry",
					Default = S.parry.enabled,
					Tooltip = "Automatically blocks, parries, and dodges incoming swings, ranged shots, and skills.",
					Callback = function(v)
						S.parry.enabled = v
						if not v then
							GameAdapter.releaseBlock("toggle_off")
						end
					end,
				})
				ctx.Toggles.ParryEnabled = tgParry
				tgParry:AddKeyPicker("ParryKey", { Default = "None", Mode = "Toggle", SyncToggleState = true, Text = "Auto Parry" })

				gbParry:AddDropdown("ParryMode", {
					Text    = "Defense Style",
					Default = S.parry.mode,
					Values  = { "Smart (Parry+Dodge)", "Parry Only", "Dodge Only" },
					Tooltip = "Smart parries normal swings and rolls away from unblockable skills or grabs.",
					Callback = function(v) S.parry.mode = v end,
				})

				gbParry:AddSlider("ParryChance", {
					Text     = "Parry Chance",
					Default  = S.parry.parryChance,
					Min      = 1,
					Max      = 100,
					Rounding = 0,
					Suffix   = "%",
					Tooltip  = "Lower slightly below 100% if you want occasional natural misses.",
					Callback = function(v) S.parry.parryChance = v end,
				})

				gbParry:AddSlider("ParryLeadMs", {
					Text     = "Timing Adjustment",
					Default  = S.parry.leadMs,
					Min      = -25,
					Max      = 60,
					Rounding = 0,
					Suffix   = "ms",
					Tooltip  = "Fine-tune reaction timing (raise slightly if your ping fluctuates).",
					Callback = function(v) S.parry.leadMs = v end,
				})

				bindGroupedFlags(gbParry, "ParryTargets", "Block Attacks From", S.parry, {
					{ "Players",              { "parryPlayers" } },
					{ "Sorcerers & Bosses",   { "parryNpcs" } },
					{ "Curses & Summons",     { "parryCurses", "parryShikigami" } },
					{ "Projectiles & Skills", { "parryProjectiles", "parryAoE" } },
				}, "Choose which enemies and attack types trigger automatic defense.")

				gbParry:AddToggle("ParryAutoFace", {
					Text    = "Face Attacker",
					Default = S.parry.autoFace,
					Tooltip = "Guard only covers the front, so this turns you toward the attack first.",
					Callback = function(v) S.parry.autoFace = v end,
				})

				gbParry:AddToggle("ParryComboBreaker", {
					Text    = "Combo Breaker",
					Default = S.parry.comboBreaker,
					Tooltip = "Uses Burst when you are stuck in a combo or your guard breaks. Needs the Burst skill, rejoin after learning it.",
					Callback = function(v) S.parry.comboBreaker = v end,
				})

				gbParry:AddToggle("ParryShowHitboxes", {
					Text    = "Show Attack Ranges",
					Default = S.parry.showHitboxes,
					Tooltip = "Draws live 3D attack lanes, rings, and incoming shots around your character.",
					Callback = function(v)
						S.parry.showHitboxes = v
						if not v and ctx.HitboxMath then
							ctx.HitboxMath.clearVisualizer()
						end
					end,
				})

				gbParry:AddToggle("ParryThreatHud", {
					Text    = "On-Screen Status Bar",
					Default = S.parry.threatHud,
					Tooltip = "Shows a compact draggable defense bar on screen.",
					Callback = function(v) S.parry.threatHud = v end,
				})

				local tgInsta = gbInsta:AddToggle("InstaKillEnabled", {
					Text    = "Insta Kill",
					Default = S.farm.instaKill,
					Tooltip = "Kills damaged enemies your game controls (green). Red ones are run by the server, so they get finished once they're down.",
					Callback = function(v)
						S.farm.instaKill = v
						if not v and InstaKill and type(InstaKill.reset) == "function" then
							InstaKill.reset()
						end
					end,
				})
				ctx.Toggles.InstaKillEnabled = tgInsta
				tgInsta:AddKeyPicker("InstaKillKey", { Default = "None", Mode = "Toggle", SyncToggleState = true, Text = "Insta Kill" })

				gbInsta:AddSlider("InstaKillThreshold", {
					Text     = "HP Threshold",
					Default  = S.farm.instaKillThreshold,
					Min      = 5,
					Max      = 100,
					Rounding = 0,
					Suffix   = "%",
					Tooltip  = "Enemy HP percentage where Insta Kill finishes them off (bosses always require at least one hit for drop credit).",
					Callback = function(v) S.farm.instaKillThreshold = v end,
				})

				gbInsta:AddSlider("InstaKillRange", {
					Text     = "Kill Range",
					Default  = S.farm.instaKillRange,
					Min      = 15,
					Max      = 250,
					Rounding = 0,
					Suffix   = "m",
					Tooltip  = "Maximum distance around your character to finish damaged enemies.",
					Callback = function(v) S.farm.instaKillRange = v end,
				})

				ui.lblInstaKillStatus = gbInsta:AddLabel("Status: Off", true)

				gbQte:AddToggle("QteAutoClash", {
					Text    = "Auto Clash",
					Default = S.qte.autoClash,
					Tooltip = "Automatically presses the screen keys to win weapon and fist clashes.",
					Callback = function(v) S.qte.autoClash = v end,
				})

				gbQte:AddToggle("QteAutoVeil", {
					Text    = "Auto Barrier Chant",
					Default = S.qte.autoVeilChant,
					Tooltip = "Automatically presses the chant keys when raising a barrier.",
					Callback = function(v) S.qte.autoVeilChant = v end,
				})

				gbQte:AddToggle("QteAutoMomentum", {
					Text    = "Auto Beat Combo",
					Default = S.qte.autoMomentum,
					Tooltip = "Automatically hits timed skill combo rings.",
					Callback = function(v) S.qte.autoMomentum = v end,
				})

				-- Combat Log moved to its own page: Combat stays at three cards.
				local tabLog = (type(tabCombat.AddSubTab) == "function")
					and tabCombat:AddSubTab("Combat Log", "activity", "Session parry, dodge, block and hit counters")
					or tabCombat
				local gbLog = tabLog:AddGroupbox({
					Side        = "Left",
					Name        = "Combat Log",
					IconName    = "activity",
				})

				ui.lblCombatStats = gbLog:AddLabel("Parry: 0 · Dodge: 0 · Block: 0 · Hit: 0", true)
				ui.lblLastEvent   = gbLog:AddLabel("Last: Idle", true)

				gbLog:AddButton({
					Text    = "Copy Combat Log",
					Tooltip = "Copy session combat log to clipboard.",
					Func    = function()
						local jsonStr, meta = ParryEngine.exportCombatLog(false)
						if jsonStr and meta and meta.copied then
							notify("Combat Log Copied", ("Copied %d entries to clipboard."):format(meta.count or 0), 3)
						elseif jsonStr then
							notify("Clipboard Unavailable", "Use Save Log to File on this executor.", 3.5)
						else
							notify("Copy Failed", "Could not export combat log.", 3)
						end
					end,
				})

				gbLog:AddButton({
					Text    = "Save Log to File",
					Tooltip = "Save combat log to your workspace folder.",
					Func    = function()
						local jsonStr, meta = ParryEngine.exportCombatLog(true)
						if jsonStr and meta and meta.savedFile then
							notify("Combat Log Saved", ("Saved %d entries to file."):format(meta.count or 0), 3.5)
						elseif jsonStr and meta and meta.copied then
							notify("Combat Log Copied", "File write unavailable, copied to clipboard instead.", 3.5)
						else
							notify("Save Failed", "Could not write combat log file.", 3)
						end
					end,
				})

				gbLog:AddButton({
					Text    = "Clear Log",
					Tooltip = "Reset session counters and log history.",
					Func    = function()
						ParryEngine.resetCombatLog()
						ParryEngine.lastHudSummary = "Log cleared"
						notify("Log Cleared", "Session counters and combat log reset.", 2.5)
					end,
				})
			end)

			-- ====================================================================
			-- TAB 2: AUTOMATION (5 MODULAR SUB-TABS: PRIORITY QUEUE · BOSSES · RAIDS · JOBS · STATS)
			-- ====================================================================
			do
				local PRIORITY_OPTIONS = {
					"Boss Farm",
					"Phone Jobs",
					"Raids",
					"Wanted Bounties",
					"Side Quests",
					"Cursed Grounds",
					"Nearby Enemies",
					"None",
				}

				local syncFarmStopCleanup = function() end

				safeSection("Priority Queue", function()
				-- 2A. PRIORITY QUEUE
				local subQueue = modAuto:AddSubTab("Priority Queue", "list-ordered", "Run selected farms in order")
				local gbQueue = subQueue:AddGroupbox({
					Side        = "Left",
					Name        = "Auto Farm & Order",
					IconName    = "flame",

				})
				local gbCombat = subQueue:AddGroupbox({
					Side        = "Right",
					Name        = "Combat & Status",
					IconName    = "crosshair",

				})

				function syncFarmStopCleanup()
					local anyOn = (Automation and type(Automation.isFarmRunning) == "function" and Automation.isFarmRunning())
						or S.farm.enabled or S.farm.autoBoss or S.farm.autoRaid or S.farm.autoPhoneJobs or S.farm.autoClanQuests
					if not anyOn then
						if Automation and type(Automation.dismountUnderneath) == "function" then
							Automation.dismountUnderneath()
						end
						Movement.setFarmDriving(false)
						GameAdapter.setHoldAction("Charge", false)
						if Automation then
							Automation.status = "Idle"
							Automation.activeTask = "None"
							Automation.queueNote = "Auto Farm off"
						end
					end
				end

				local tgFarm = gbQueue:AddToggle("FarmEnabled", {
					Text    = "Priority Queue Auto Farm",
					Default = S.farm.enabled,
					Tooltip = "Runs Priority 1 to 5 in order (automatically falls through when bosses are on cooldown). Leave off if you prefer using a single tab's dedicated Auto toggle.",
					Callback = function(v)
						S.farm.enabled = v
						if not v then syncFarmStopCleanup() end
					end,
				})
				ctx.Toggles.FarmEnabled = tgFarm
				tgFarm:AddKeyPicker("FarmKey", { Default = "None", Mode = "Toggle", SyncToggleState = true, Text = "Priority Queue" })

				for slotIdx = 1, 5 do
					local idxCopy = slotIdx
					gbQueue:AddDropdown("FarmPriority" .. idxCopy, {
						Text    = "Priority " .. idxCopy,
						Default = (type(S.farm.priority) == "table" and S.farm.priority[idxCopy]) or "None",
						Values  = PRIORITY_OPTIONS,
						Tooltip = (idxCopy == 1)
							and "Highest priority activity. If all selected bosses are on cooldown, Priority Queue runs Priority 2 automatically."
							or ("Fallback activity #" .. idxCopy .. " when higher priorities are on cooldown or unavailable."),
						Callback = function(v)
							if type(S.farm.priority) ~= "table" then S.farm.priority = {} end
							S.farm.priority[idxCopy] = v
						end,
					})
				end

				gbCombat:AddDropdown("FarmCombatStyle", {
					Text    = "Combat Style",
					Default = S.farm.style,
					Values  = { "Stay Behind", "Stay Below", "Hover Above", "Circle Around" },
					Tooltip = "Choose how your character positions during fights (Stay Below keeps you underneath enemies out of frontal swings).",
					Callback = function(v)
						S.farm.style = v
						if v ~= "Stay Below" and Automation and type(Automation.dismountUnderneath) == "function" then
							Automation.dismountUnderneath()
						end
					end,
				})

				gbCombat:AddSlider("FarmDistance", {
					Text     = "Keep Distance",
					Default  = S.farm.distance,
					Min      = 3,
					Max      = 14,
					Rounding = 0,
					Suffix   = "m",
					Tooltip  = "Distance to your target. 5 hits fastest with Stay Below.",
					Callback = function(v) S.farm.distance = v end,
				})

				gbCombat:AddToggle("FarmLowHpSafe", {
					Text    = "Safe Retreat on Low HP",
					Default = S.farm.lowHpSafe == true,
					Tooltip = "Hides underground below 35% HP and bandages until 70%. Side quests always retreat on their own.",
					Callback = function(v) S.farm.lowHpSafe = v end,
				})

				bindBooleanMap(gbCombat, "FarmSkills", "Use Skills", S.farm.skills, {
					"Slot 1",
					"Slot 2",
					"Slot 3",
					"Slot 4",
					"Slot 5",
					"Slot 6",
					"Slot 7",
					"Slot 8",
				}, "Choose which hotbar skill slots Auto Farm weaves between weapon combos.")

				gbCombat:AddDivider("Live Progress")
				ui.lblFarmStatus = gbCombat:AddLabel("Status: Idle", true)
				ui.lblQueueNote  = gbCombat:AddLabel("Queue: Auto Farm off", true)
				ui.lblFarmStats  = gbCombat:AddLabel("Session: 0 Kills · 0 Jobs · 0 Loot · 0 Pts", true)
				end)

				safeSection("Boss Farm", function()
				-- 2B. BOSS FARM
				local subBoss = modAuto:AddSubTab("Boss Farm", "skull", "Boss farming and server timers")
				local gbBossCfg = subBoss:AddGroupbox({
					Side        = "Left",
					Name        = "Boss Selection",
					IconName    = "target",

				})
				local gbBossLive = subBoss:AddGroupbox({
					Side        = "Right",
					Name        = "Live Boss Timers",
					IconName    = "clock",

				})

				local tgAutoBoss = gbBossCfg:AddToggle("FarmAutoBoss", {
					Text    = "Auto Boss Farm",
					Default = false,
					Tooltip = "Farm selected bosses directly.",
					Callback = function(v)
						S.farm.autoBoss = v
						if not v then syncFarmStopCleanup() end
					end,
				})
				ctx.Toggles.FarmAutoBoss = tgAutoBoss
				tgAutoBoss:AddKeyPicker("AutoBossKey", { Default = "None", Mode = "Toggle", SyncToggleState = true, Text = "Auto Boss Farm" })

				gbBossCfg:AddToggle("FarmAutoCore", {
					Text    = "Auto Pick Up Core",
					Default = true,
					Tooltip = "After a boss dies, go to its core and pick it up so the drops count. Works inside every auto farm. Finds the core by the word 'core' in the pickup's text or name.",
					Callback = function(v)
						S.farm.autoCore = v
					end,
				})

				gbBossCfg:AddButton({
					Text    = "Log Pickups Near Me",
					Tooltip = "Lists every pickup prompt within 120 studs (and copies it) so the core's real name can be checked.",
					Func    = function()
						local n = (type(Automation.logNearbyPrompts) == "function") and Automation.logNearbyPrompts() or 0
						notify("Pickups Near Me", ("%d prompts listed in the console and clipboard."):format(n), 3)
					end,
				})

				do
					-- The newest names were given by the user. Every other boss the game's own journal lists is added too, so a boss the
					-- game adds later shows up here without an update. Names that match one already listed are not repeated.
					local bossLabels = {
						"Choso", "Naoya Zenin", "Jogo", "Hanami", "Toji Fushiguro", "Yuta Okkotsu", "Mei Mei", "Maki Zen'in",
						"Higuruma", "Sukuna", "Gojo", "Yago", "Megumi",
					}
					-- Reads the journal's plain boss table only. Calling the boss scanner while the menu is being built lowered the thread's
					-- permission level, which broke this section and every one after it.
					local listed = nil
					pcall(function()
						if JournalMod and type(JournalMod.Bosses) == "table" then listed = JournalMod.Bosses end
					end)
					if type(listed) == "table" then
						for _, b in ipairs(listed) do
							local nm = (type(b) == "table") and tostring(b.Name or b.Key or "") or ""
							local low = nm:lower()
							local known = (low == "")
							for _, have in ipairs(bossLabels) do
								local hl = have:lower()
								if hl == low or hl:find(low, 1, true) or low:find(hl, 1, true) then
									known = true
									break
								end
							end
							if not known then
								bossLabels[#bossLabels + 1] = nm
							end
						end
					end
					bindBooleanMap(gbBossCfg, "FarmBossTargets", "Target Bosses", S.farm.bossTargets, bossLabels,
						"Select which bosses to farm. Bosses the game lists are added automatically; new ones start off.")
				end

				gbBossCfg:AddToggle("FarmBossSkipRewardCd", {
					Text    = "Skip Reward Cooldown",
					Default = false,
					Tooltip = "Skip bosses while their reward cooldown is active.",
					Callback = function(v) S.farm.bossSkipRewardCd = v end,
				})

				ui.lblBossTimers = gbBossLive:AddLabel("Checking timers...", true)
				gbBossLive:AddDivider("Bosses")
				ui.lblBossBoard  = gbBossLive:AddLabel("Scanning...", true)
				end)

				safeSection("Raids", function()
				-- 2C. RAIDS
				local subRaid = modAuto:AddSubTab("Raids", "swords", "Wave raids and auto skip")
				local gbRaidCfg = subRaid:AddGroupbox({
					Side        = "Left",
					Name        = "Raid Setup",
					IconName    = "swords",

				})
				local gbRaidLive = subRaid:AddGroupbox({
					Side        = "Right",
					Name        = "Raid Status",
					IconName    = "activity",

				})

				local tgAutoRaid = gbRaidCfg:AddToggle("FarmAutoRaid", {
					Text    = "Auto Raid",
					Default = false,
					Tooltip = "Enter and clear your selected raid arena.",
					Callback = function(v)
						S.farm.autoRaid = v
						if not v then syncFarmStopCleanup() end
					end,
				})
				ctx.Toggles.FarmAutoRaid = tgAutoRaid
				tgAutoRaid:AddKeyPicker("AutoRaidKey", { Default = "None", Mode = "Toggle", SyncToggleState = true, Text = "Auto Raid" })

				gbRaidCfg:AddToggle("FarmRaidAutoSkip", {
					Text    = "Auto Skip Wave",
					Default = false,
					Tooltip = "Auto vote skip during the rest timer between raid waves.",
					Callback = function(v) S.farm.raidAutoSkip = v end,
				})

				gbRaidCfg:AddDropdown("FarmRaidArena", {
					Text    = "Raid Location",
					Default = S.farm.raidArena,
					Values  = { "Disciplinary Pit (Endless)", "Cursed Warehouse", "Ton Room" },
					Tooltip = "Choose which raid arena to run (Ton Room requires Lv.40+).",
					Callback = function(v) S.farm.raidArena = v end,
				})

				gbRaidCfg:AddDropdown("FarmRaidGrade", {
					Text    = "Raid Grade",
					Default = S.farm.raidGrade,
					Values  = {
						"Auto Match My Power",
						"Grade 4",
						"Grade 3",
						"Grade 2",
						"Semi-Grade 1",
						"Grade 1",
						"Special Grade",
					},
					Tooltip = "Auto Match picks a safe difficulty for your stats.",
					Callback = function(v) S.farm.raidGrade = v end,
				})

				ui.lblRaidStatus = gbRaidLive:AddLabel("Status: Outside raid", true)
				end)

				safeSection("Jobs and Quests", function()
				-- 2D. JOBS & QUESTS
				local subJobs = modAuto:AddSubTab("Jobs & Quests", "phone", "Phone jobs, clan work, quests")
				local gbJobsCfg = subJobs:AddGroupbox({
					Side        = "Left",
					Name        = "Jobs & Quests",
					IconName    = "phone-call",

				})
				local gbJobsLive = subJobs:AddGroupbox({
					Side        = "Right",
					Name        = "Current Job",
					IconName    = "car",

				})

				local tgAutoJobs = gbJobsCfg:AddToggle("FarmAutoPhoneJobs", {
					Text    = "Auto Phone Jobs",
					Default = false,
					Tooltip = "Clock in, answer calls, board pickup car, and finish phone jobs.",
					Callback = function(v)
						S.farm.autoPhoneJobs = v
						if not v then syncFarmStopCleanup() end
					end,
				})
				ctx.Toggles.FarmAutoPhoneJobs = tgAutoJobs
				tgAutoJobs:AddKeyPicker("AutoJobsKey", { Default = "None", Mode = "Toggle", SyncToggleState = true, Text = "Auto Phone Jobs" })

				local tgAutoQuests = gbJobsCfg:AddToggle("FarmAutoClanQuests", {
					Text    = "Auto Side Quests",
					Default = false,
					Tooltip = "Takes the best paid side quests, then bounties and clan work. Fastest XP.",
					Callback = function(v)
						S.farm.autoClanQuests = v
						if not v then syncFarmStopCleanup() end
					end,
				})
				ctx.Toggles.FarmAutoClanQuests = tgAutoQuests
				tgAutoQuests:AddKeyPicker("AutoQuestsKey", { Default = "None", Mode = "Toggle", SyncToggleState = true, Text = "Auto Side Quests" })

				ctx.Toggles.FarmAutoFood = gbJobsCfg:AddToggle("FarmAutoFood", {
					Text    = "Auto Buy Food",
					Default = false,
					Tooltip = "Buys rice balls (50 yen each) when you're hungry and have nothing left to eat. Food you carry is eaten either way.",
					Callback = function(v) S.farm.autoFood = v end,
				})

				gbJobsCfg:AddToggle("FarmJobWaitEnemies", {
					Text    = "Clear Nearby While Waiting",
					Default = false,
					Tooltip = "Fight nearby enemies while clocked in waiting for a call.",
					Callback = function(v) S.farm.jobWaitEnemies = v end,
				})

				ui.lblJobStatus = gbJobsLive:AddLabel("No active job", true)
				ui.lblXpRate    = gbJobsLive:AddLabel("XP: 0", true)

				local gbReroll = subJobs:AddGroupbox({
					Side        = "Right",
					Name        = "Reroll Farm",
					IconName    = "refresh-cw",
				})
				local tgReroll = gbReroll:AddToggle("FarmReroll", {
					Text    = "Reroll Farm",
					Default = false,
					Tooltip = "One click. Map side quests to 40, Ton Room raid to 50, side quests to 60. Fills Intelligence first, learns Heavenly Restriction skills and buys a katana. A special reroll comes every 20 Curse levels.",
					Callback = function(v) S.farm.rerollFarm = v end,
				})
				ctx.Toggles.FarmReroll = tgReroll
				tgReroll:AddKeyPicker("RerollKey", { Default = "None", Mode = "Toggle", SyncToggleState = true, Text = "Reroll Farm" })
				gbReroll:AddToggle("FarmRerollReincarnate", {
					Text    = "Auto Reincarnate at 60",
					Default = false,
					Tooltip = "Can't be undone. Uses up every life at Curse 60 with 250,000 yen saved, then starts over at level 1. You lose your level and skill tree, and keep yen and items.",
					Callback = function(v) S.farm.rerollReincarnate = v end,
				})
				ui.lblReroll = gbReroll:AddLabel("Status: Off", true)
				end)

				safeSection("Stats and Shrines", function()
				-- 2E. STATS & SHRINES
				local subStats = modAuto:AddSubTab("Stats & Shrines", "award", "Stat upgrades and shrines")
				local gbStatCfg = subStats:AddGroupbox({
					Side        = "Left",
					Name        = "Stat Upgrades",
					IconName    = "award",

				})
				local gbShrineUtil = subStats:AddGroupbox({
					Side        = "Right",
					Name        = "Shrines & Points",
					IconName    = "sparkles",

				})

				local tgStats = gbStatCfg:AddToggle("FarmAutoStats", {
					Text    = "Auto Spend Stat Points",
					Default = S.farm.autoStats,
					Tooltip = "Visits the nearest Shrine out of combat, kneels, upgrades your chosen stat, and stands back up automatically.",
					Callback = function(v) S.farm.autoStats = v end,
				})
				ctx.Toggles.FarmAutoStats = tgStats

				gbStatCfg:AddDropdown("FarmFocusStat", {
					Text    = "Focus Stat",
					Default = S.farm.focusStat,
					Values  = { "Strength", "Defense", "Agility", "Intelligence", "Barrier" },
					Tooltip = "Primary stat to level up first (automatically rolls into backup stats when capped).",
					Callback = function(v) S.farm.focusStat = v end,
				})

				gbStatCfg:AddSlider("FarmStatBatch", {
					Text     = "Visit Shrine At",
					Default  = S.farm.statBatch,
					Min      = 1,
					Max      = 15,
					Rounding = 0,
					Suffix   = " pts",
					Tooltip  = "Waits until you have at least this many unspent points before visiting a Shrine.",
					Callback = function(v) S.farm.statBatch = v end,
				})

				ui.lblStatPoints = gbShrineUtil:AddLabel("Unspent Points: 0", true)
				gbShrineUtil:AddButton({
					Text    = "Unlock All Shrines",
					Tooltip = "Visits every undiscovered Shrine once out of combat to unlock in-game Shrine travel.",
					Func    = function()
						if Automation and type(Automation.unlockAllShrines) == "function" then
							Automation.unlockAllShrines()
						end
					end,
				})
				end)
			end

			-- ====================================================================
			-- TAB 3: MOVEMENT (LEFT: FLIGHT & SPEED | RIGHT: FAST TRAVEL)
			-- ====================================================================
			safeSection("Movement tab", function()
				local movLimits = AC_LIMITS.movement
				local gbMove = tabMovement:AddGroupbox({
					Side        = "Left",
					Name        = "Flight & Speed",
					IconName    = "wind",

				})
				local gbTravel = tabMovement:AddGroupbox({
					Side        = "Right",
					Name        = "Fast Travel",
					IconName    = "map-pin",

				})

				local tgFly = gbMove:AddToggle("MoveFly", {
					Text    = "Fly",
					Default = S.move.flyEnabled,
					Tooltip = "Camera-guided flight (WASD + Space / LeftCtrl) with soft landing.",
					Callback = function(v) S.move.flyEnabled = v end,
				})
				ctx.Toggles.MoveFly = tgFly
				tgFly:AddKeyPicker("MoveFlyKey", { Default = "None", Mode = "Toggle", SyncToggleState = true, Text = "Fly" })

				gbMove:AddSlider("MoveFlySpeed", {
					Text     = "Fly Speed",
					Default  = S.move.flySpeed,
					Min      = 20,
					Max      = movLimits.safeFlyMaxSpeed,
					Rounding = 0,
					Suffix   = " st/s",
					Tooltip  = "Capped within safe in-game flight speed limits.",
					Callback = function(v) S.move.flySpeed = v end,
				})

				local tgNoclip = gbMove:AddToggle("MoveNoclip", {
					Text    = "Noclip",
					Default = S.move.noclipEnabled,
					Tooltip = "Walk or fly cleanly through walls, cliffs, and buildings.",
					Callback = function(v) S.move.noclipEnabled = v end,
				})
				ctx.Toggles.MoveNoclip = tgNoclip
				tgNoclip:AddKeyPicker("MoveNoclipKey", { Default = "None", Mode = "Toggle", SyncToggleState = true, Text = "Noclip" })

				gbMove:AddDivider("Ground Speed")

				local tgSpeed = gbMove:AddToggle("MoveSpeedBoost", {
					Text    = "Speed Boost",
					Default = S.move.speedEnabled,
					Tooltip = "Smooth running speed boost while moving on foot.",
					Callback = function(v) S.move.speedEnabled = v end,
				})
				ctx.Toggles.MoveSpeedBoost = tgSpeed
				tgSpeed:AddKeyPicker("MoveSpeedKey", { Default = "None", Mode = "Toggle", SyncToggleState = true, Text = "Speed Boost" })

				gbMove:AddSlider("MoveWalkSpeed", {
					Text     = "Run Speed",
					Default  = S.move.walkSpeed,
					Min      = 24,
					Max      = movLimits.safeWalkBoostMax,
					Rounding = 0,
					Suffix   = " st/s",
					Tooltip  = "Capped within safe sprint speed limits.",
					Callback = function(v) S.move.walkSpeed = v end,
				})

				local initDestList = (Movement and type(Movement.refreshDestinations) == "function")
					and Movement.refreshDestinations()
					or { "[Quest] Current Objective" }

				local ddDest = gbTravel:AddDropdown("MoveTravelTarget", {
					Text       = "Destination",
					Values     = initDestList,
					Default    = Movement.getTravelTarget(),
					Searchable = true,
					Tooltip    = "Pick your current quest, Black Market broker, shopkeeper, story NPC, or shrine.",
					Callback   = function(v)
						if type(v) == "string" and v ~= "" then
							Movement.setTravelTarget(v)
						end
					end,
				})

				gbTravel:AddDropdown("MoveTravelMode", {
					Text     = "Travel Mode",
					Default  = S.move.travelMode,
					Values   = { "Teleport", "Fly" },
					Tooltip  = "Teleport jumps straight there. Fly is slower. Farms use this too.",
					Callback = function(v) S.move.travelMode = v end,
				})

				gbTravel:AddSlider("MoveTravelSpeed", {
					Text     = "Travel Speed",
					Default  = Movement.getTravelSpeed(),
					Min      = 30,
					Max      = Movement.getTravelSpeedLimit(),
					Rounding = 0,
					Suffix   = " st/s",
					Tooltip  = "Used for short trips and when Travel Mode is Fly.",
					Callback = function(v) Movement.setTravelSpeed(v) end,
				})

				gbTravel:AddButton({
					Text    = "Go There",
					Tooltip = "Travels to the chosen destination.",
					Func    = function()
						if Movement and type(Movement.startTravel) == "function" then
							Movement.startTravel(Movement.getTravelTarget())
						end
					end,
				})

				gbTravel:AddButton({
					Text    = "Stop",
					Tooltip = "Stops travel immediately and restores normal movement.",
					Func    = function()
						if Movement and type(Movement.stopTravel) == "function" then
							Movement.stopTravel("Stopped")
						end
					end,
				})

				gbTravel:AddButton({
					Text    = "Refresh List",
					Tooltip = "Rescan nearby NPCs, shops, and shrines.",
					Func    = function()
						if Movement and type(Movement.refreshDestinations) == "function" then
							local updated = Movement.refreshDestinations()
							if ddDest and type(ddDest.SetValues) == "function" then
								pcall(ddDest.SetValues, ddDest, updated)
								if ddDest.Value == nil and updated[1] and type(ddDest.SetValue) == "function" then
									pcall(ddDest.SetValue, ddDest, updated[1])
								end
							end
							notify("Destinations Updated", ("Found %d destinations."):format(#updated), 2.5)
						end
					end,
				})

				gbTravel:AddDivider("Travel Status")
				ui.lblTravelStatus = gbTravel:AddLabel("Status: Idle", true)
			end)

			-- ====================================================================
			-- TAB 4: VISUALS (LEFT: QUEST HELPER & BRIGHTNESS | RIGHT: ESP)
			-- ====================================================================
			safeSection("Visuals tab", function()
				local gbQuest = tabVisuals:AddGroupbox({
					Side        = "Left",
					Name        = "Quest Helper",
					IconName    = "compass",

				})
				local gbEsp = tabVisuals:AddGroupbox({
					Side        = "Right",
					Name        = "ESP",
					IconName    = "eye",

				})

				local tgQuest = gbQuest:AddToggle("QuestArrowEnabled", {
					Text    = "Quest Arrow",
					Default = false,
					Tooltip = "Points to your active quest or job target.",
					Callback = function(v) S.quest.enabled = v end,
				})
				ctx.Toggles.QuestArrowEnabled = tgQuest
				tgQuest:AddKeyPicker("QuestArrowKey", { Default = "None", Mode = "Toggle", SyncToggleState = true, Text = "Quest Arrow" })

				gbQuest:AddDropdown("QuestTrackMode", {
					Text    = "Track",
					Default = S.quest.mode,
					Values  = {
						"Active Quest & Mission",
						"Tracked Quest Only",
						"All Active Quests",
						"Nearby Quest Givers",
					},
					Tooltip = "Pick which objectives the arrow tracks.",
					Callback = function(v) S.quest.mode = v end,
				})

				bindGroupedFlags(gbQuest, "QuestDisplay", "Display", S.quest, {
					{ "Footprint Trail", { "showTrail" } },
					{ "Goal Beacon",     { "showBeacon" } },
				}, "Choose which quest markers appear in world.")

				gbQuest:AddDivider("Current Objective")
				ui.lblQuestTarget = gbQuest:AddLabel("Off", true)

				local gbLight = tabVisuals:AddGroupbox({
					Side        = "Left",
					Name        = "Lighting & FPS",
					IconName    = "sun",

				})

				gbLight:AddToggle("WorldFullbright", {
					Text    = "Bright Map",
					Default = S.world.fullbright,
					Tooltip = "Makes dark nights, caves, and indoor rooms easy to see.",
					Callback = function(v) S.world.fullbright = v end,
				})

				gbLight:AddToggle("WorldNoFog", {
					Text    = "Clear Fog & Snow",
					Default = S.world.noFog,
					Tooltip = "Removes thick mist, snow haze, and distance fog.",
					Callback = function(v) S.world.noFog = v end,
				})

				gbLight:AddToggle("WorldDisablePostFx", {
					Text    = "Boost FPS (Low Effects)",
					Default = S.world.disablePostFx,
					Tooltip = "Turns off heavy shadows, blur, and glare for smoother FPS.",
					Callback = function(v) S.world.disablePostFx = v end,
				})

				local tgEsp = gbEsp:AddToggle("EspEnabled", {
					Text    = "Show ESP",
					Default = S.esp.enabled,
					Tooltip = "Highlights players, bosses, curses, shops, story NPCs, shrines, and loot.",
					Callback = function(v) S.esp.enabled = v end,
				})
				ctx.Toggles.EspEnabled = tgEsp
				tgEsp:AddKeyPicker("EspKey", { Default = "None", Mode = "Toggle", SyncToggleState = true, Text = "Show ESP" })

				bindGroupedFlags(gbEsp, "EspCategories", "Show On Screen", S.esp, {
					{ "Players",            { "showPlayers" } },
					{ "Bosses & Sorcerers", { "showBosses" } },
					{ "Curse Spirits",      { "showCurses" } },
					{ "Shops & Story NPCs", { "showNpcs" } },
					{ "Loot & Drops",       { "showLoot" } },
					{ "Shrines",            { "showShrines" } },
				}, "Pick which characters, NPCs, and items show up on screen.")

				bindGroupedFlags(gbEsp, "EspDetails", "Details", S.esp, {
					{ "Corner Box",              { "showBoxes" } },
					{ "Health & Posture Bars",   { "showBars" } },
					{ "Weapon, Grade & Clan",    { "showWeapon" } },
					{ "Counter & Hidden Alerts", { "showAlerts" } },
					{ "Character Glow",          { "showChams" } },
				}, "Customize boxes, bars, and player build info.")

				gbEsp:AddSlider("EspMaxDist", {
					Text     = "Max View Distance",
					Default  = S.esp.maxDistance,
					Min      = 100,
					Max      = 1500,
					Rounding = 0,
					Suffix   = "m",
					Callback = function(v) S.esp.maxDistance = v end,
				})
			end)

			-- ====================================================================
			-- TAB 5A: SETTINGS -> GENERAL
			-- ====================================================================
			safeSection("Settings: General", function()
				local tabGen = modSettings:AddSubTab("General", "sliders", "Safety, alerts, FPS")
				local gbSafe = tabGen:AddGroupbox({
					Side        = "Left",
					Name        = "Safety & Alerts",
					IconName    = "shield-alert",

				})
				local gbPerf = tabGen:AddGroupbox({
					Side        = "Right",
					Name        = "Menu & FPS",
					IconName    = "cpu",

				})

				gbSafe:AddToggle("GuardStaff", {
					Text    = "Mod Protection",
					Default = false,
					Tooltip = "Pause or switch servers when a game mod joins.",
					Callback = function(v)
						S.guard.staffGuard = v
						Guards.refreshStaffAction()
					end,
				})

				gbSafe:AddDropdown("GuardStaffAction", {
					Text    = "If Mod Joins",
					Default = S.guard.staffAction,
					Values  = { "Pause", "Notify", "Hop" },
					Callback = function(v)
						S.guard.staffAction = v
						Guards.refreshStaffAction()
					end,
				})

				gbSafe:AddToggle("GuardPermaProtect", {
					Text    = "Protect Perma-Death Slot",
					Default = false,
					Tooltip = "Sky-evade and server hop on low HP (perma-death slots only).",
					Callback = function(v)
						S.guard.permaProtect = v
						if not v and Movement then
							Movement.permaEvading = false
						end
					end,
				})

				gbSafe:AddToggle("GuardAntiAfk", {
					Text    = "Anti-AFK",
					Default = false,
					Tooltip = "Prevents idle kick.",
					Callback = function(v) S.guard.antiAfk = v end,
				})

				gbSafe:AddToggle("UiAutoReexec", {
					Text    = "Auto Reload on Teleport",
					Default = S.ui.autoReexec,
					Tooltip = "Reloads Fluffy with your settings when switching servers or entering Ranked. Always on for raids.",
					Callback = function(v)
						S.ui.autoReexec = v
						if v and type(ctx.setupAutoReexec) == "function" then
							ctx.setupAutoReexec()
						end
					end,
				})

				gbSafe:AddButton({
					Text = "Switch Server",
					Func = function() Guards.serverHop() end,
				})

				gbSafe:AddDivider("Server Status")
				ui.lblStaffStatus = gbSafe:AddLabel("Mod Protection: Clear", true)

				ui.lblProfileInfo = gbPerf:AddLabel("Character: Loading...", true)

				gbPerf:AddToggle("UiHideName", {
					Text    = "Hide My Name",
					Default = false,
					Tooltip = "Hides your username on the menu.",
					Callback = function(v) applyHideName(v) end,
				})

				gbPerf:AddToggle("PerfLowPower", {
					Text    = "Background Saver (25 FPS)",
					Default = false,
					Callback = function(v)
						S.perf.lowPower = v
						ctx.applyPerf()
					end,
				})

				gbPerf:AddSlider("PerfFpsCap", {
					Text     = "FPS Limit (0 = Uncapped)",
					Default  = S.perf.fpsCap,
					Min      = 0,
					Max      = 240,
					Rounding = 0,
					Suffix   = " fps",
					Callback = function(v)
						S.perf.fpsCap = v
						ctx.applyPerf()
					end,
				})

				gbPerf:AddButton({
					Text  = "Close Script",
					Risky = true,
					Func  = function() ctx.Unload() end,
				})
			end)

			-- ====================================================================
			-- TAB 5B: SETTINGS -> THEMES & CONFIGS
			-- ====================================================================
			safeSection("Settings: Themes and Configs", function()
				local subAppear = modSettings:AddSubTab("Themes & Configs", "palette", "Themes and saved configs")
				if ThemeManager then
					pcall(function()
						ThemeManager:SetLibrary(Library)
						ThemeManager:SetFolder("Fluffy")
						ThemeManager:ApplyToTab(subAppear, "palette")
					end)
				end
				if SaveManager then
					pcall(function()
						SaveManager:SetLibrary(Library)
						SaveManager:IgnoreThemeSettings()
						SaveManager:SetIgnoreIndexes({ "MenuKeybind", "KeybindMenuOpen" })
						SaveManager:SetFolder("Fluffy/Calamity")
						SaveManager:BuildConfigSection(subAppear, "folder-cog")
						-- Every activity is still off here, so no loop has acted on a default yet
						SaveManager:LoadAutoloadConfig()
						-- Fresh start on every execute, except right after a teleport
						if getgenv().__FluffyResume then
							getgenv().__FluffyResume = nil
							SaveManager:Load("Teleport")
						end
					end)
				end
			end)

			applyHideName(S.ui.hideName)
			if type(ctx.setupAutoReexec) == "function" then
				ctx.setupAutoReexec()
			end

			-- ====================================================================
			-- LIVE UI HEARTBEAT
			-- ====================================================================
			local lastFooterRight = ""
			local lastPulseState  = ""
			local lastPulseDetail = ""
			local lastBeatClock   = 0
			local function setLbl(lbl, txt)
				if lbl and lbl.Text ~= txt then
					pcall(lbl.SetText, lbl, txt)
				end
			end

			ctx.UIHeartbeatThread = spawnLoop("UIHeartbeat", function()
				if not isAliveEpoch() then return end
				local uiOpen = Library and Library.Toggled == true
				local pingMs = ctx.getPingMs()
				local fpsInt = math.floor(curFps + 0.5)

				pcall(function()
					if uiOpen then
						local logTbl = ParryEngine.CombatLog
						local st = logTbl.stats
						local qteTotal = Minigames.stats.clashSolved + Minigames.stats.veilSolved + Minigames.stats.momentumSolved
						setLbl(ui.lblCombatStats, ("Parry: %d · Dodge: %d · Block: %d · Hit: %d (Miss: %d) · Clash: %d"):format(
							st.parry, st.perfectDodge, st.block, st.hit + st.guardbreak, st.unhandledHit or 0, qteTotal
						))
						setLbl(ui.lblLastEvent, ("Last: %s (%d logs)"):format(
							tostring(ParryEngine.lastHudSummary or "Idle"),
							#(logTbl.logs or {})
						))

						if InstaKill then
							setLbl(ui.lblInstaKillStatus, "Status: " .. tostring(InstaKill.status or "Off"))
						end

						if Automation then
							setLbl(ui.lblFarmStatus, "Status: " .. tostring(Automation.status or "Idle"))
							setLbl(ui.lblQueueNote, "Queue: " .. tostring(Automation.queueNote or "Idle"))
							setLbl(ui.lblJobStatus, tostring(Automation.jobSummary or "No active job"))
							local side = ctx.SideQuests
							setLbl(ui.lblXpRate, ("XP: %d earned · %dk per hour · %d quests"):format(side.xp, math.floor(side.xpPerHour() / 1000 + 0.5), side.done))
							setLbl(ui.lblReroll, "Status: " .. ctx.RerollFarm.status)
							setLbl(ui.lblRaidStatus, "Status: " .. tostring(Automation.raidSummary or "Outside raid"))
							local ast = Automation.stats
							setLbl(ui.lblFarmStats, ("Session: %d Kills · %d Jobs · %d Loot · %d Pts"):format(
								ast.kills or 0, ast.missions or 0, ast.loots or 0, ast.statsSpent or 0
							))
						end
						if Movement and type(Movement.getBossStatuses) == "function" then
							Movement.getBossStatuses(false)
							setLbl(ui.lblBossTimers, tostring(Movement.bossSummary or "Checking timers..."))
							setLbl(ui.lblBossBoard, tostring(Movement.bossDetailLines or "Scanning..."))
						end
						setLbl(ui.lblStatPoints, ("Unspent Points: %d (Cap %d)"):format(
							tonumber(LocalPlayer:GetAttribute("InvestmentPoints")) or 0,
							tonumber(LocalPlayer:GetAttribute("StatCap")) or 100
						))

						if S.quest.enabled then
							setLbl(ui.lblQuestTarget, tostring(ctx.QuestState and ctx.QuestState.summary or "Scanning..."))
						else
							setLbl(ui.lblQuestTarget, "Off")
						end

						if ui.lblTravelStatus and Movement and type(Movement.getTravelStatus) == "function" then
							setLbl(ui.lblTravelStatus, "Status: " .. tostring(Movement.getTravelStatus()))
						end

						local staffNames = {}
						for _, label in pairs(ctx.ActiveStaff) do
							staffNames[#staffNames + 1] = label
						end
						if #staffNames == 0 then
							setLbl(ui.lblStaffStatus, "Mod Protection: Clear")
						else
							setLbl(ui.lblStaffStatus, ("Moderator in Server: %s"):format(table.concat(staffNames, ", ")))
						end

						local clan = tostring(LocalPlayer:GetAttribute("Clan") or "-")
						local lv = tostring(LocalPlayer:GetAttribute("Level") or 1)
						local grade = tostring(LocalPlayer:GetAttribute("Grade") or "-")
						local myChar = LocalPlayer.Character
						local wpn = myChar and tostring(myChar:GetAttribute("Weapon") or "Fist") or "-"
						setLbl(ui.lblProfileInfo, ("Lv.%s · %s · %s · %s"):format(lv, clan, grade, wpn))

						local footerStr = ("%s · %dfps · %dms"):format(versionBadge, fpsInt, pingMs)
						if footerStr ~= lastFooterRight then
							lastFooterRight = footerStr
							Window:SetFooterRight(footerStr)
						end
					end

					local activeTags = {}
					if ctx.StaffPaused then
						activeTags[#activeTags + 1] = "Paused"
					else
						if S.parry.enabled then activeTags[#activeTags + 1] = "Parry" end
						if S.farm.instaKill then activeTags[#activeTags + 1] = "InstaKill" end
						if S.farm.enabled then
							activeTags[#activeTags + 1] = "Queue"
						else
							if S.farm.autoBoss then activeTags[#activeTags + 1] = "Boss" end
							if S.farm.autoRaid then activeTags[#activeTags + 1] = "Raid" end
							if S.farm.autoPhoneJobs then activeTags[#activeTags + 1] = "Jobs" end
							if S.farm.autoClanQuests then activeTags[#activeTags + 1] = "Quests" end
						end
						if S.qte.autoClash or S.qte.autoVeilChant or S.qte.autoMomentum then
							activeTags[#activeTags + 1] = "Clash"
						end
						if Movement and Movement.isTraveling and Movement.isTraveling() then
							activeTags[#activeTags + 1] = "Travel"
						elseif S.move.flyEnabled then
							activeTags[#activeTags + 1] = "Fly"
						elseif S.move.speedEnabled then
							activeTags[#activeTags + 1] = "Speed"
						end
						if S.move.noclipEnabled then activeTags[#activeTags + 1] = "Noclip" end
						if S.quest.enabled then activeTags[#activeTags + 1] = "Quest" end
						if S.esp.enabled then activeTags[#activeTags + 1] = "ESP" end
					end

					local now = os.clock()
					if #activeTags > 0 then
						local summary = table.concat(activeTags, " + ") .. (" · %dfps · %dms"):format(fpsInt, pingMs)
						if lastPulseState ~= "Running" or summary ~= lastPulseDetail or (now - lastBeatClock) >= 1.8 then
							lastPulseState = "Running"
							lastPulseDetail = summary
							lastBeatClock = now
							if type(Window.ReportScriptHeartbeat) == "function" then
								Window:ReportScriptHeartbeat(summary)
							else
								Window:SetScriptStatus("Running", summary)
							end
						end
					else
						local detail = ("%dfps · %dms"):format(fpsInt, pingMs)
						if lastPulseState ~= "Idle" or detail ~= lastPulseDetail then
							lastPulseState = "Idle"
							lastPulseDetail = detail
							Window:SetScriptStatus("Idle", detail)
						end
					end
				end)
				task.wait(uiOpen and 0.5 or 1.0)
			end)

			ctx.UIReady = true
		end, function(err)
			local tb = debug and debug.traceback and debug.traceback(tostring(err), 2) or tostring(err)
			return tb
		end)

		if not okUI then
			_G.__ClientUIErr = errUI
			warn("[Fluffy Calamity UI ERROR] " .. tostring(errUI))
		end
	end)() end
end
