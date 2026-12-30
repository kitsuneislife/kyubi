-- Watches animators and turns attack animations into threats.
return function(ctx)
	local parry = ctx.parry
	local Workspace = game:GetService("Workspace")
	local CollectionService = game:GetService("CollectionService")
	local LocalPlayer = ctx.LocalPlayer
	local S = ctx.S
	local isAliveEpoch = ctx.isAliveEpoch
	local regConn = ctx.regConn
	local ParryEngine = parry.ParryEngine
	local engineState = parry.engineState
	local WATCH_TAGS = parry.WATCH_TAGS
	local ingestAnimationTrack = parry.ingestAnimationTrack

	-- ========================================================================
	-- ENTITY WATCHER (World.Entities + Missions + TenShadows + Workspace + Tags)
	-- ========================================================================
	local function findAnimatorsInModel(model)
		local found = {}
		local seen = {}
		local function add(a)
			if a and a:IsA("Animator") and not seen[a] then
				seen[a] = true
				found[#found + 1] = a
			end
		end
		-- Prioritize nested Beast rig first (FlyHead/Spider/Mantis/Centipede/Serpent play attacks here, NOT on root Humanoid!)
		local beastChild = model:FindFirstChild("Beast")
		if beastChild then
			local bAc = beastChild:FindFirstChildOfClass("AnimationController")
			local bHum = beastChild:FindFirstChildOfClass("Humanoid")
			if bAc then add(bAc:FindFirstChildOfClass("Animator")) end
			if bHum then add(bHum:FindFirstChildOfClass("Animator")) end
			add(beastChild:FindFirstChildOfClass("Animator"))
		end
		local hum = model:FindFirstChildOfClass("Humanoid")
		local ac  = model:FindFirstChildOfClass("AnimationController")
		if hum then add(hum:FindFirstChildOfClass("Animator")) end
		if ac then add(ac:FindFirstChildOfClass("Animator")) end
		add(model:FindFirstChildOfClass("Animator"))
		-- Check any other direct child Model with an AnimationController (e.g. Encounters / Shikigami / Rika)
		for _, ch in ipairs(model:GetChildren()) do
			if ch:IsA("Model") and ch ~= beastChild then
				local cAc = ch:FindFirstChildOfClass("AnimationController")
				if cAc then add(cAc:FindFirstChildOfClass("Animator")) end
			end
		end
		if #found == 0 then
			add(model:FindFirstChildWhichIsA("Animator", true))
		end
		return found
	end

	local detachEntity

	local function attachEntity(model)
		if not model or not model:IsA("Model") or ParryEngine.watchedEntities[model] then return end
		if model == LocalPlayer.Character then return end
		if model.Name == "MammothCopy" or model.Name == "MammothFlight" then return end

		local rec = { conns = {}, animator = nil, animators = {}, watchedContainers = {}, soloModel = nil }
		ParryEngine.watchedEntities[model] = rec

		local function bindAnimator(animator)
			if not animator or rec.animators[animator] then return end
			rec.animators[animator] = true
			rec.animator = animator
			local c = animator.AnimationPlayed:Connect(function(track)
				if not isAliveEpoch() or (not S.parry.enabled and not S.parry.showHitboxes) then return end
				-- Every play event is a new swing. A feint replays the same track in the same instant, so the
				-- old swing has to let go of the track or the real one is taken for "already answered".
				engineState.triggeredTracks[track] = nil
				local answered = {}
				for k, th in pairs(ParryEngine.activeThreats) do
					if th.track == track then
						ParryEngine.activeThreats[k] = nil
						if th.triggered then
							th.track = nil
							answered[#answered + 1] = th
						end
					end
				end
				ingestAnimationTrack(model, track, os.clock(), false)
				for _, th in ipairs(answered) do
					th.key = th.key .. "@replayed"
					ParryEngine.activeThreats[th.key] = th
				end
			end)
			rec.conns[#rec.conns + 1] = c
		end

		local function watchAnimatorContainer(container)
			if not container or rec.watchedContainers[container] then return end
			rec.watchedContainers[container] = true
			local existing = container:FindFirstChildOfClass("Animator")
			if existing then
				bindAnimator(existing)
			end
			local acConn
			acConn = container.ChildAdded:Connect(function(ch)
				if not isAliveEpoch() then return end
				if ch:IsA("Animator") then
					bindAnimator(ch)
				end
			end)
			rec.conns[#rec.conns + 1] = acConn
		end

		local function watchNestedBeast(subModel)
			if not subModel or not subModel:IsA("Model") or rec.watchedContainers[subModel] then return end
			rec.watchedContainers[subModel] = true
			local subAc = subModel:FindFirstChildOfClass("AnimationController")
			local subHum = subModel:FindFirstChildOfClass("Humanoid")
			local directAnim = subModel:FindFirstChildOfClass("Animator")
			if subAc then watchAnimatorContainer(subAc) end
			if subHum then watchAnimatorContainer(subHum) end
			if directAnim then bindAnimator(directAnim) end
			local subConn = subModel.ChildAdded:Connect(function(ch)
				if not isAliveEpoch() then return end
				if ch:IsA("Animator") then
					bindAnimator(ch)
				elseif ch:IsA("AnimationController") or ch:IsA("Humanoid") then
					watchAnimatorContainer(ch)
				end
			end)
			rec.conns[#rec.conns + 1] = subConn
		end

		local function watchSoloBody(objVal)
			if not objVal or not objVal:IsA("ObjectValue") then return end
			local function syncSolo()
				local prev = rec.soloModel
				local cur = (objVal.Value and objVal.Value:IsA("Model")) and objVal.Value or nil
				if prev and prev ~= cur then
					detachEntity(prev)
				end
				rec.soloModel = cur
				if cur then attachEntity(cur) end
			end
			syncSolo()
			local vc = objVal:GetPropertyChangedSignal("Value"):Connect(function()
				if isAliveEpoch() then syncSolo() end
			end)
			rec.conns[#rec.conns + 1] = vc
		end

		-- Bind ALL existing Animators (root Humanoid + nested Beast/AnimationController) — NEVER stop at empty root Humanoid!
		for _, a in ipairs(findAnimatorsInModel(model)) do
			bindAnimator(a)
		end
		local hum = model:FindFirstChildOfClass("Humanoid")
		local ac  = model:FindFirstChildOfClass("AnimationController")
		if hum then watchAnimatorContainer(hum) end
		if ac then watchAnimatorContainer(ac) end
		local beastChild = model:FindFirstChild("Beast")
		if beastChild and beastChild:IsA("Model") then
			watchNestedBeast(beastChild)
		end

		watchSoloBody(model:FindFirstChild("RikaSoloBody"))

		-- Unconditionally catch late-attached Beast rigs, AnimationControllers, and Animators (even when root Humanoid exists!)
		local childConn = model.ChildAdded:Connect(function(ch)
			if not isAliveEpoch() then return end
			if ch:IsA("Animator") then
				bindAnimator(ch)
			elseif ch:IsA("Humanoid") or ch:IsA("AnimationController") then
				watchAnimatorContainer(ch)
			elseif ch:IsA("Model") and (ch.Name == "Beast" or ch:FindFirstChildOfClass("AnimationController") ~= nil) then
				watchNestedBeast(ch)
			end
			if ch.Name == "RikaSoloBody" and ch:IsA("ObjectValue") then
				watchSoloBody(ch)
			end
		end)
		rec.conns[#rec.conns + 1] = childConn
		rec.bindAnimator = bindAnimator
		rec.watchNestedBeast = watchNestedBeast
	end

	detachEntity = function(model)
		local rec = ParryEngine.watchedEntities[model]
		if not rec then return end
		for _, c in ipairs(rec.conns) do
			pcall(function() c:Disconnect() end)
		end
		ParryEngine.watchedEntities[model] = nil
		ParryEngine.activeCounters[model] = nil
	end

	local function setupWorldEntityWatchers()
		local function watchFolder(folder, watchDeepModels)
			if not folder then return end
			for _, ch in ipairs(folder:GetChildren()) do
				if ch:IsA("Model") then attachEntity(ch) end
			end
			if watchDeepModels then
				for _, d in ipairs(folder:GetDescendants()) do
					if d:IsA("Model") and (d:FindFirstChildOfClass("Humanoid") or d:FindFirstChildOfClass("AnimationController")) then
						attachEntity(d)
					end
				end
				regConn(folder.DescendantAdded:Connect(function(d)
					if not isAliveEpoch() then return end
					if d:IsA("Animator") then
						local mdl = d:FindFirstAncestorOfClass("Model")
						if mdl then attachEntity(mdl) end
					elseif d:IsA("Model") and (d:FindFirstChildOfClass("Humanoid") or d:FindFirstChildOfClass("AnimationController")) then
						attachEntity(d)
					end
				end))
				regConn(folder.DescendantRemoving:Connect(function(d)
					if d:IsA("Model") and ParryEngine.watchedEntities[d] then
						detachEntity(d)
					end
				end))
			else
				regConn(folder.ChildAdded:Connect(function(ch)
					if isAliveEpoch() and ch:IsA("Model") then
						attachEntity(ch)
					end
				end))
			end
			regConn(folder.ChildRemoved:Connect(function(ch)
				detachEntity(ch)
			end))
		end

		for _, tagName in ipairs(WATCH_TAGS) do
			for _, inst in ipairs(CollectionService:GetTagged(tagName)) do
				if inst:IsA("Model") then
					attachEntity(inst)
				elseif inst:IsA("BasePart") and inst.Parent and inst.Parent:IsA("Model") then
					attachEntity(inst.Parent)
				end
			end
			regConn(CollectionService:GetInstanceAddedSignal(tagName):Connect(function(inst)
				if not isAliveEpoch() then return end
				if inst:IsA("Model") then
					attachEntity(inst)
				elseif inst:IsA("BasePart") and inst.Parent and inst.Parent:IsA("Model") then
					attachEntity(inst.Parent)
				end
			end))
			regConn(CollectionService:GetInstanceRemovedSignal(tagName):Connect(function(inst)
				if inst:IsA("Model") and not inst.Parent then
					detachEntity(inst)
				end
			end))
		end

		local world = Workspace:FindFirstChild("World")
		if world then
			watchFolder(world:FindFirstChild("Entities"), false)
			watchFolder(world:FindFirstChild("Missions"), true)
			regConn(world.ChildAdded:Connect(function(ch)
				if not isAliveEpoch() then return end
				if ch.Name == "Entities" then
					watchFolder(ch, false)
				elseif ch.Name == "Missions" then
					watchFolder(ch, true)
				end
			end))
		end
		watchFolder(Workspace:FindFirstChild("TenShadows"), true)

		local function maybeAttachWorkspaceModel(ch)
			if not ch:IsA("Model") or ch == LocalPlayer.Character then return end
			if ch.Name == "MammothCopy" or ch.Name == "MammothFlight" then return end
			if ch.Name:find("Rika", 1, true)
				or ch.Name:find("Mahoraga", 1, true)
				or ch.Name:find("Nue", 1, true)
				or ch:FindFirstChildOfClass("Humanoid")
				or ch:FindFirstChildOfClass("AnimationController")
			then
				attachEntity(ch)
			end
		end

		-- Scan existing top-level Workspace models on startup (catches already-spawned Rika/summons!)
		for _, ch in ipairs(Workspace:GetChildren()) do
			maybeAttachWorkspaceModel(ch)
		end

		regConn(Workspace.ChildAdded:Connect(function(ch)
			if not isAliveEpoch() then return end
			if ch.Name == "World" then
				task.defer(function()
					if not isAliveEpoch() then return end
					local ent = ch:FindFirstChild("Entities")
					if ent then watchFolder(ent, false) end
					local mis = ch:FindFirstChild("Missions")
					if mis then watchFolder(mis, true) end
				end)
			elseif ch.Name == "TenShadows" then
				watchFolder(ch, true)
			else
				maybeAttachWorkspaceModel(ch)
			end
		end))
		regConn(Workspace.ChildRemoved:Connect(function(ch)
			if ch:IsA("Model") and ParryEngine.watchedEntities[ch] then
				detachEntity(ch)
			end
		end))
	end

	parry.findAnimatorsInModel = findAnimatorsInModel
	parry.detachEntity = detachEntity
	parry.setupWorldEntityWatchers = setupWorldEntityWatchers
end
