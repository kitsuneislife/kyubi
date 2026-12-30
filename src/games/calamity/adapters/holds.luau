-- Everything the script holds down has an end: the guard, held keys such as Charge, and a block the server
-- forgot. This runs apart from the parry engine, so a guard ends also when the engine stopped.
return function(ctx)
	local RunService = game:GetService("RunService")
	local UserInputService = game:GetService("UserInputService")
	local GameAdapter = ctx.GameAdapter
	local allowPacketNow = GameAdapter.allowPacketNow

	-- All ours, not values of the game
	local UNOWNED_SEC = 0.25 -- past its release time a guard has no owner any more
	local RENEW_SEC = 1.5 -- a held key that nobody asks for again is let go
	local STRAY_SEC = 1 -- a block that is not ours, and the time between two releases of it

	local renewedAt: { [string]: number } = {}
	local straySince: number? = nil

	local function sendRelease()
		pcall(function() GameAdapter.EntityPacket.Input:Fire("Block", false, {}) end)
	end

	-- Holds an action such as "Charge". Call it again while it is needed.
	function GameAdapter.setHoldAction(actionName, wantDown)
		GameAdapter.init()
		local down = wantDown == true
		if down then renewedAt[actionName] = os.clock() end
		if (GameAdapter.heldActions[actionName] == true) == down then return true end
		if down and not allowPacketNow() then return false end
		GameAdapter.heldActions[actionName] = down
		local vk = GameAdapter.VirtualKeys
		if vk and type(vk.Press) == "function" then
			pcall(vk.Press, actionName, down)
			return true
		end
		local ep = GameAdapter.EntityPacket
		if ep and ep.Input then
			pcall(function() ep.Input:Fire(actionName, down, {}) end)
			return true
		end
		return false
	end

	-- Only what we pressed: the player's own keys stay down
	function GameAdapter.releaseHoldActions()
		for name, held in GameAdapter.heldActions do
			if held then GameAdapter.setHoldAction(name, false) end
		end
	end

	-- The server drops a release that arrives while we are stunned and keeps us blocking, which blocks
	-- dodges and new parries. Send it again until the block is really gone.
	local function confirmRelease(now: number, blocking: boolean)
		local since = now - GameAdapter.releaseSentAt
		if not blocking then
			if since > 0.4 then GameAdapter.releaseSentAt = nil end
		elseif since > ctx.getWireRttMs() / 1000 + 0.05 and allowPacketNow() then
			GameAdapter.releaseSentAt = now
			sendRelease()
		end
	end

	-- A block left behind keeps us busy: no weapon, no server change. Only while farming, since otherwise
	-- the player may hold it with a pad or a screen button.
	local function endStray(now: number, blocking: boolean)
		local Automation = ctx.Automation
		if not blocking or ctx.StaffPaused or not (Automation and Automation.isFarmRunning()) then
			straySince = nil
			return
		end
		straySince = straySince or now
		if now - straySince > STRAY_SEC and allowPacketNow() then
			straySince = now
			sendRelease()
		end
	end

	ctx.regConn(RunService.Heartbeat:Connect(function()
		if not ctx.isAliveEpoch() then return end
		local now = os.clock()
		for name, held in GameAdapter.heldActions do
			if held and now - (renewedAt[name] or 0) > RENEW_SEC then
				GameAdapter.setHoldAction(name, false)
			end
		end
		if GameAdapter.ourBlockHeld then
			straySince = nil
			if now > GameAdapter.ourBlockReleaseAt + UNOWNED_SEC then
				GameAdapter.releaseBlock("unowned")
			end
			return
		end
		local behavior = GameAdapter.getLocalBehavior()
		local blocking = behavior ~= nil and behavior:GetBehavior("Blocking") ~= nil
			and not UserInputService:IsKeyDown(Enum.KeyCode.F)
		if GameAdapter.releaseSentAt then
			confirmRelease(now, blocking)
		else
			endStray(now, blocking)
		end
	end))
end
