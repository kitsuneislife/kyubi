-- Fullbright, no fog and post effects.
return function(ctx)
	local scene = ctx.scene
	local Workspace = game:GetService("Workspace")
	local Lighting = game:GetService("Lighting")
	local S = ctx.S

	-- ========================================================================
	-- 4C. ZERO-FLICKER LIGHTING & FPS BOOSTER (Runs after WorldSky RenderPriority.First)
	-- ========================================================================
	local savedLightingState = {
		shadowsOverridden = false,
		origShadows       = true,
		cloudsOverridden  = false,
		origCloudsEnabled = true,
		postFxOverridden  = false,
		postFxStates      = {},
	}

	-- Values as they were before the first override, per instance; put back when the option goes off.
	local fullbright: { [Instance]: { [string]: any } } = {}
	local noFog: { [Instance]: { [string]: any } } = {}

	local function override(saved, inst, values)
		local before = saved[inst]
		if not before then
			before = {}
			for name in values do
				before[name] = inst[name]
			end
			saved[inst] = before
		end
		for name, value in values do
			if inst[name] ~= value then
				inst[name] = value
			end
		end
	end

	local function putBack(saved)
		for inst, before in saved do
			for name, value in before do
				pcall(function() inst[name] = value end)
			end
		end
		table.clear(saved)
	end

	local FULLBRIGHT = {
		Brightness = 2.4,
		ClockTime = 13.5,
		ExposureCompensation = 0.22,
		Ambient = Color3.fromRGB(178, 180, 188),
		OutdoorAmbient = Color3.fromRGB(178, 180, 188),
	}
	local NO_FOG = { FogStart = 100000, FogEnd = 100000 }
	local CLEAR_AIR = { Density = 0, Haze = 0, Glare = 0 }

	local function restoreWorldVisuals()
		putBack(fullbright)
		putBack(noFog)
		if savedLightingState.shadowsOverridden then
			pcall(function() Lighting.GlobalShadows = savedLightingState.origShadows end)
			savedLightingState.shadowsOverridden = false
		end
		if savedLightingState.cloudsOverridden then
			local clouds = Workspace.Terrain and Workspace.Terrain:FindFirstChildOfClass("Clouds")
			if clouds then
				pcall(function() clouds.Enabled = savedLightingState.origCloudsEnabled end)
			end
			savedLightingState.cloudsOverridden = false
		end
		if savedLightingState.postFxOverridden then
			for inst, origEn in pairs(savedLightingState.postFxStates) do
				if typeof(inst) == "Instance" and inst.Parent then
					pcall(function() inst.Enabled = origEn end)
				end
			end
			table.clear(savedLightingState.postFxStates)
			savedLightingState.postFxOverridden = false
		end
	end

	local function applyWorldVisualsFrame()
		local fb = (S.world.fullbright == true)
		local nf = (S.world.noFog == true)
		local dp = (S.world.disablePostFx == true)

		if fb or dp then
			if not savedLightingState.shadowsOverridden then
				savedLightingState.origShadows = Lighting.GlobalShadows
				savedLightingState.shadowsOverridden = true
			end
			if Lighting.GlobalShadows then
				Lighting.GlobalShadows = false
			end
		elseif savedLightingState.shadowsOverridden then
			pcall(function() Lighting.GlobalShadows = savedLightingState.origShadows end)
			savedLightingState.shadowsOverridden = false
		end

		if fb then
			override(fullbright, Lighting, FULLBRIGHT)
		elseif next(fullbright) then
			putBack(fullbright)
		end

		if not nf and next(noFog) then
			putBack(noFog)
		end
		if nf then
			override(noFog, Lighting, NO_FOG)
			local atmos = Lighting:FindFirstChildOfClass("Atmosphere")
			if atmos then
				override(noFog, atmos, CLEAR_AIR)
			end
			local clouds = Workspace.Terrain and Workspace.Terrain:FindFirstChildOfClass("Clouds")
			if clouds then
				if not savedLightingState.cloudsOverridden then
					savedLightingState.origCloudsEnabled = clouds.Enabled
					savedLightingState.cloudsOverridden = true
				end
				if clouds.Enabled then clouds.Enabled = false end
			end
		elseif savedLightingState.cloudsOverridden then
			local clouds = Workspace.Terrain and Workspace.Terrain:FindFirstChildOfClass("Clouds")
			if clouds then
				pcall(function() clouds.Enabled = savedLightingState.origCloudsEnabled end)
			end
			savedLightingState.cloudsOverridden = false
		end

		if dp then
			savedLightingState.postFxOverridden = true
			for _, eff in ipairs(Lighting:GetChildren()) do
				if eff:IsA("BloomEffect") or eff:IsA("DepthOfFieldEffect") or eff:IsA("SunRaysEffect") or eff:IsA("BlurEffect") then
					if savedLightingState.postFxStates[eff] == nil then
						savedLightingState.postFxStates[eff] = eff.Enabled
					end
					if eff.Enabled then eff.Enabled = false end
				end
			end
		elseif savedLightingState.postFxOverridden then
			for inst, origEn in pairs(savedLightingState.postFxStates) do
				if typeof(inst) == "Instance" and inst.Parent then
					pcall(function() inst.Enabled = origEn end)
				end
			end
			table.clear(savedLightingState.postFxStates)
			savedLightingState.postFxOverridden = false
		end
	end

	scene.restoreWorldVisuals = restoreWorldVisuals
	scene.applyWorldVisualsFrame = applyWorldVisualsFrame
end
