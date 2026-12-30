-- Holds proximity prompts.
return function(ctx)
	local farm = ctx.farm
	local AC_LIMITS = ctx.AC_LIMITS
	local VIM = farm.VIM
	local promptAttempts = farm.promptAttempts
	local promptBlacklist = farm.promptBlacklist
	local missionState = farm.missionState
	local releaseActivePromptHold = farm.releaseActivePromptHold

	-- ========================================================================
	-- UNIVERSAL PROXIMITYPROMPT & LOOT / CURSED ORB HARVESTER (EC-043..EC-050)
	-- ========================================================================
	local firePromptFn = (type(fireproximityprompt) == "function" and fireproximityprompt) or nil

	local function triggerPromptSafe(prompt, now)
		if not prompt or not prompt.Parent or not prompt:IsA("ProximityPrompt") or not prompt.Enabled then
			return false
		end
		-- Never cancel or restart our own in-progress hold prompt!
		if missionState.activeHoldPrompt == prompt and now < farm.activePromptHoldTo then
			return true
		end
		local exp = promptBlacklist[prompt]
		if exp and now < exp then return false end
		if (now - farm.lastPromptAt) < AC_LIMITS.automation.promptCooldownSec then
			return false
		end

		local isCritical = (prompt:GetAttribute("MissionPrompt") == true)
			or (prompt:GetAttribute("StoryPrompt") == true)
			or (prompt.Name == "Door")
			or (prompt.Name == "ItemPrompt")
			or (prompt.Name == "Gather")
			or (prompt.Name == "EscortUp")

		local tries = (promptAttempts[prompt] or 0) + 1
		promptAttempts[prompt] = tries
		if not isCritical then
			if tries > 3 then
				promptBlacklist[prompt] = now + 25.0
				return false
			end
		elseif tries > 6 then
			promptAttempts[prompt] = 0
			promptBlacklist[prompt] = now + 2.5
			return false
		end

		farm.lastPromptAt = now
		local holdDur = math.clamp(tonumber(prompt.HoldDuration) or 0, 0, 6.0)

		-- Fast-path: try fireproximityprompt on attempt 1 (works instantly even for HoldDuration=1.0 ItemPrompt!)
		if firePromptFn and (holdDur <= 0.15 or tries == 1) then
			local ok = pcall(firePromptFn, prompt)
			if ok then
				if holdDur > 0.15 then
					farm.activePromptHoldTo = now + 0.22
					missionState.activeHoldPrompt = prompt
				end
				return true
			end
		end

		-- Fallback / real hold prompts (e.g. Lacquered box Seal it = 3.0s, Gather = 0.4..1.6s, Revive):
		-- Perform an authentic locked InputHoldBegin + VIM key hold so the server accepts the full hold!
		if holdDur > 0.05 then
			releaseActivePromptHold()
			farm.activePromptHoldTo = now + holdDur + 0.30
			missionState.activeHoldPrompt = prompt
		end
		local kc = prompt.KeyboardKeyCode
		if kc == Enum.KeyCode.Unknown then kc = Enum.KeyCode.E end
		pcall(function()
			prompt:InputHoldBegin()
			if holdDur > 0.15 and VIM and kc then
				missionState.activeHoldKey = kc
				VIM:SendKeyEvent(true, kc, false, game)
			end
			task.delay(holdDur + 0.18, function()
				if prompt and prompt.Parent then
					pcall(function() prompt:InputHoldEnd() end)
				end
				if VIM and kc and missionState.activeHoldKey == kc then
					missionState.activeHoldKey = nil
					pcall(function() VIM:SendKeyEvent(false, kc, false, game) end)
				end
				if missionState.activeHoldPrompt == prompt then
					missionState.activeHoldPrompt = nil
				end
				if holdDur > 0.15 and firePromptFn and prompt and prompt.Parent and prompt.Enabled then
					pcall(firePromptFn, prompt)
				end
			end)
		end)
		return true
	end

	local function findFirstEnabledPrompt(rootInst, requiredAttr)
		if not rootInst then return nil end
		for _, d in ipairs(rootInst:GetDescendants()) do
			if d:IsA("ProximityPrompt") and d.Enabled then
				if not requiredAttr or d:GetAttribute(requiredAttr) == true then
					local exp = promptBlacklist[d]
					if not exp or os.clock() >= exp then
						return d
					end
				end
			end
		end
		return nil
	end

	farm.triggerPromptSafe = triggerPromptSafe
	farm.findFirstEnabledPrompt = findFirstEnabledPrompt
end
