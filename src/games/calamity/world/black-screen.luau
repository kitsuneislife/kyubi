-- Black screen: for long runs. The game is not drawn, a plain screen says what the script does. Everything goes on
-- running, and the kyubi window stays on top.
local Make = require("../../../ui/make")
local Status = require("../../../ui/status")

return function(ctx)
	local RunService = game:GetService("RunService")
	local gui, stop = nil, nil

	local function draw(on)
		pcall(function() RunService:Set3dRenderingEnabled(on) end)
	end

	local function close()
		if not gui then return end
		stop()
		gui:Destroy()
		gui, stop = nil, nil
		draw(true)
	end

	local function open()
		if gui then return end
		ctx.elevateThread()
		gui = Make.new("ScreenGui", {
			Name = "kyubi black screen",
			ResetOnSpawn = false,
			IgnoreGuiInset = true,
			DisplayOrder = 190, -- over the overlays, under the window
			Parent = ctx.getOverlayParent(),
		})
		-- Not Active: clicks still reach the game, as they do without it
		local screen = Make.new("Frame", {
			Name = "BlackScreen",
			BackgroundColor3 = Color3.new(0, 0, 0),
			Size = UDim2.fromScale(1, 1),
			Parent = gui,
		})
		local column = Make.box(screen, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.8, 0),
		})
		Make.list(column, 8, { HorizontalAlignment = Enum.HorizontalAlignment.Center })
		local function line(name, style)
			return Make.text(column, "", style, { Name = name, TextXAlignment = Enum.TextXAlignment.Center })
		end
		local state = line("State", { size = 14, color = "mute" })
		local headline = line("Headline", { size = 20, weight = "Bold" })
		local why = line("Why", { size = 14, color = "mute" })
		local out = Make.button(column, "Show the game", { size = 14, back = "control" }, { Size = UDim2.fromOffset(160, 44) })
		out.Activated:Connect(function() ctx.store:set("PerfBlackScreen", false) end)
		stop = ctx.status:onChange(function(raw)
			local status = Status.fill(raw)
			state.Text, headline.Text, why.Text = status.word, status.headline, status.why
		end)
		draw(false)
	end

	function ctx.setBlackScreen(on)
		if on then open() else close() end
	end
	ctx.regCleanup(close)
end
