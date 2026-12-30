-- Connects the engine to entities, packets and Heartbeat.
return function(ctx)
	local hub = ctx.hub
	local parry = ctx.parry
	local RunService = game:GetService("RunService")
	local warn = hub.warn
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S
	local isAliveEpoch = ctx.isAliveEpoch
	local regConn = ctx.regConn
	local regCleanup = ctx.regCleanup
	local ParryEngine = parry.ParryEngine
	local GameAdapter = ctx.GameAdapter
	local Telemetry = parry.Telemetry
	local engineState = parry.engineState
	local detachEntity = parry.detachEntity
	local setupWorldEntityWatchers = parry.setupWorldEntityWatchers
	local bindHollowNukeRemote = parry.bindHollowNukeRemote
	local recordServerOutcome = parry.recordServerOutcome
	local stepEngine = parry.stepEngine

	-- ========================================================================
	-- BIND SIGNALS & HEARTBEAT
	-- ========================================================================
	setupWorldEntityWatchers()
	bindHollowNukeRemote()

	local function hasActiveDotAttribute(char)
		if not char then return false end
		for k, v in pairs(char:GetAttributes()) do
			if type(k) == "string" and v ~= nil and v ~= false and v ~= "" then
				if k:find("Burn", 1, true) or k:find("Bleed", 1, true) or k:find("Poison", 1, true) or k == "LightCrosses" then
					return true
				end
			end
		end
		return false
	end

	local function hookLocalHealthDiagnostics(char)
		if not char then return end
		task.spawn(function()
			local hum = char:FindFirstChildOfClass("Humanoid") or char:WaitForChild("Humanoid", 5)
			if not hum or not isAliveEpoch() then return end
			local prevHp = hum.Health
			local lastTickAt = 0
			regConn(hum.HealthChanged:Connect(function(newHp)
				if not isAliveEpoch() then return end
				ctx.elevateThread()
				local drop = prevHp - newHp
				prevHp = newHp
				if drop >= 1.5 and S.parry.enabled then
					local now = os.clock()
					local dtTick = now - lastTickAt
					lastTickAt = now
					if drop <= 7.5 and (hasActiveDotAttribute(char) or (dtTick >= 0.42 and dtTick <= 0.62)) then
						return
					end
					task.delay(0.14, function()
						if not isAliveEpoch() then return end
						ctx.elevateThread()
						if (os.clock() - engineState.lastOutcomeClock) > 0.22 then
							recordServerOutcome("HIT", "?", ("HealthDrop(-%.1f)"):format(drop))
						end
					end)
				end
			end))
		end)
	end
	if LocalPlayer.Character then
		hookLocalHealthDiagnostics(LocalPlayer.Character)
	end
	regConn(LocalPlayer.CharacterAdded:Connect(function(ch)
		if isAliveEpoch() then hookLocalHealthDiagnostics(ch) end
	end))

	regConn(GameAdapter.connectVisualPacket(function(packet)
		if not isAliveEpoch() then return end
		-- NEVER call ctx.elevateThread() here: VisualPacket runs on Networker.Task's coroutine pool,
		-- and leaving identity 8 breaks Replicator:OnQueue() require() calls across the entire game!
		local ok, err = pcall(ParryEngine.handleVisualPacket, packet)
		if not ok then
			warn("[Fluffy Calamity][VisualPacket] " .. tostring(err))
		end
	end))

	regCleanup(function()
		local toDetach = {}
		for model in pairs(ParryEngine.watchedEntities) do
			toDetach[#toDetach + 1] = model
		end
		for _, model in ipairs(toDetach) do
			detachEntity(model)
		end
		table.clear(ParryEngine.watchedEntities)
		table.clear(ParryEngine.activeThreats)
		table.clear(ParryEngine.activeProjectiles)
		table.clear(ParryEngine.activeCounters)
		table.clear(ParryEngine.visualThreats)
		table.clear(Telemetry.recentPackets)
		table.clear(engineState.bloodPackPos)
		table.clear(engineState.mahoRitualPos)
		table.clear(engineState.judgementScale)
		table.clear(engineState.thrownToolPos)
		engineState.lastSerpentErupt = nil
	end)

	if GameAdapter.Remotes then
		local cf = GameAdapter.Remotes:FindFirstChild("CombatFeedback")
		if cf and cf:IsA("RemoteEvent") then
			regConn(cf.OnClientEvent:Connect(function(state)
				if not isAliveEpoch() then return end
				if state == "parry" or state == "block" or state == "guardbroken" then
					ctx.Character.guardMemory:worked()
				end
				if state == "parry" then
					GameAdapter.onParryOutcome(os.clock())
				elseif state == "block" then
					GameAdapter.serverParryReadyAt = 0
				elseif state == "guardbroken" then
					GameAdapter.onHitOutcome(os.clock())
				end
			end))
		end
	end

	regConn(RunService.Heartbeat:Connect(function()
		if not isAliveEpoch() then return end
		ctx.elevateThread()
		local memory = ctx.Character.guardMemory
		if memory.attempt then
			memory:step(GameAdapter.isGuardShown(), os.clock())
		end
		local ok, err = pcall(stepEngine)
		if not ok then
			warn("[Fluffy Calamity][ParryEngine] " .. tostring(err))
		end
	end))
end
