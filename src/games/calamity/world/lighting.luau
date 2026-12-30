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

	local function restoreWorldVisuals()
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
			Lighting.Brightness = 2.4
			Lighting.ClockTime = 13.5
			Lighting.ExposureCompensation = 0.22
			Lighting.Ambient = Color3.fromRGB(178, 180, 188)
			Lighting.OutdoorAmbient = Color3.fromRGB(178, 180, 188)
		end

		if nf then
			Lighting.FogStart = 100000
			Lighting.FogEnd = 100000
			local atmos = Lighting:FindFirstChildOfClass("Atmosphere")
			if atmos then
				atmos.Density = 0
				atmos.Haze = 0
				atmos.Glare = 0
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
