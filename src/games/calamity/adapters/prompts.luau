-- Presses proximity prompts for the job, raid and grade loops, one at a time. Nothing yields: whoever holds a
-- prompt calls busy() each step, which lets go in time, and release() when it leaves.
return function(ctx)
	local farm = ctx.farm
	local REPEAT = ctx.AC_LIMITS.automation.promptCooldownSec
	local EXTRA_HOLD = 0.18 -- after the prompt's own time (3.4)
	local TRIES = { normal = 3, critical = 6 }
	local ASIDE = { normal = 25, critical = 2.5 } -- seconds
	-- Marks of prompts that open menus or take fights nobody asked for
	local NEVER = { "ShopPrompt", "ShrinePrompt", "BountyPrompt" }
	local CRITICAL = { Door = true, ItemPrompt = true, Gather = true, EscortUp = true }

	local Prompts = {}
	ctx.Prompts = Prompts

	local held = nil -- { prompt, key?, releaseAt, freeAt, done }
	local lastAt = -math.huge
	local tries = setmetatable({}, { __mode = "k" })
	local asideUntil = setmetatable({}, { __mode = "k" })

	local function fire(prompt)
		if type(fireproximityprompt) == "function" then
			pcall(fireproximityprompt, prompt)
			return true
		end
		return false
	end

	local function letGo()
		if held and not held.done then
			held.done = true
			local prompt, key = held.prompt, held.key
			pcall(function() prompt:InputHoldEnd() end)
			if key and farm.VIM then
				pcall(function() farm.VIM:SendKeyEvent(false, key, false, game) end)
			end
		end
	end

	function Prompts.usable(prompt, now)
		if prompt == nil or prompt.Parent == nil or not prompt.Enabled or now < (asideUntil[prompt] or 0) then
			return false
		end
		for _, mark in ipairs(NEVER) do
			if prompt:GetAttribute(mark) then return false end
		end
		return true
	end

	-- True while a press is going on. Also ends a hold whose time is up.
	function Prompts.busy(now)
		if not held then return false end
		if not held.done and (now >= held.releaseAt or not held.prompt.Parent) then
			local prompt = held.prompt
			letGo()
			if prompt.Parent and prompt.Enabled and prompt.HoldDuration > 0.15 then fire(prompt) end
		end
		if now < held.freeAt then return true end
		letGo()
		held = nil
		return false
	end

	function Prompts.release()
		letGo()
		held = nil
	end

	-- Presses it, or goes on holding it. False when it cannot be pressed now.
	function Prompts.trigger(prompt, now)
		if Prompts.busy(now) then return held.prompt == prompt end
		if not Prompts.usable(prompt, now) or now - lastAt < REPEAT then return false end
		local critical = prompt:GetAttribute("MissionPrompt") == true or prompt:GetAttribute("StoryPrompt") ~= nil
			or CRITICAL[prompt.Name] == true
		local class = critical and "critical" or "normal"
		local count = (tries[prompt] or 0) + 1
		tries[prompt] = count
		lastAt = now
		if count > TRIES[class] then
			tries[prompt] = nil
			asideUntil[prompt] = now + ASIDE[class]
			return false
		end

		local hold = math.clamp(tonumber(prompt.HoldDuration) or 0, 0, 6)
		if (count == 1 or hold <= 0.15) and fire(prompt) then
			held = { prompt = prompt, releaseAt = now, freeAt = now + (hold > 0.15 and 0.22 or 0), done = true }
			return true
		end
		held = { prompt = prompt, releaseAt = now + hold + EXTRA_HOLD, freeAt = now + hold + 0.3, done = false }
		pcall(function() prompt:InputHoldBegin() end)
		if hold > 0.15 and farm.VIM then
			local key = prompt.KeyboardKeyCode
			if key == Enum.KeyCode.Unknown then key = Enum.KeyCode.E end
			held.key = key
			pcall(function() farm.VIM:SendKeyEvent(true, key, false, game) end)
		end
		return true
	end

	ctx.regCleanup(Prompts.release)
end
