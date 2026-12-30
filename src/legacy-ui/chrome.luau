-- Window fit, drag, toggle key, chat command, minimize and close.
return function(hub)
    local UserInputService = game:GetService("UserInputService")
    local Workspace = game:GetService("Workspace")
    local Config = hub.Config
    local LocalPlayer = hub.LocalPlayer
    local Theme = hub.Theme
    local track = hub.track
    local gui = hub.gui
    local main = hub.main
    local logoFrame = hub.logoFrame
    local topBar = hub.topBar
    local setPage = hub.setPage

    setPage("Home")

    -- Window fit and drag. The window is 720x480 at scale 1; a UIScale shrinks it to fit small screens (phones), and it is kept fully on screen after a drag, a
    -- resize or a rotation. Dragging works with the mouse and with a finger (touch).
    ;(function()
        local BASE_W, BASE_H = 720, 480
        local scaler = Instance.new("UIScale")
        scaler.Name = "FitScale"
        scaler.Parent = main
        local function area()
            local sz = gui.AbsoluteSize
            if sz.X < 50 or sz.Y < 50 then
                local cam = Workspace.CurrentCamera
                sz = cam and cam.ViewportSize or Vector2.new(1280, 720)
            end
            return sz
        end
        local function clampMain()
            local sz = area()
            local w, h = BASE_W * scaler.Scale, BASE_H * scaler.Scale
            local px = math.max(0, math.min(main.Position.X.Offset, sz.X - w))
            local py = math.max(0, math.min(main.Position.Y.Offset, sz.Y - h))
            main.Position = UDim2.fromOffset(px, py)
        end
        local function fit()
            local sz = area()
            scaler.Scale = math.max(0.35, math.min(1, (sz.X - 16) / BASE_W, (sz.Y - 16) / BASE_H))
            clampMain()
        end
        do -- first placement: centred
            local sz = area()
            scaler.Scale = math.max(0.35, math.min(1, (sz.X - 16) / BASE_W, (sz.Y - 16) / BASE_H))
            main.Position = UDim2.fromOffset((sz.X - BASE_W * scaler.Scale) / 2, (sz.Y - BASE_H * scaler.Scale) / 2)
        end
        track(gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit))
        pcall(function()
            local cam = Workspace.CurrentCamera
            if cam then track(cam:GetPropertyChangedSignal("ViewportSize"):Connect(fit)) end
        end)

        local dragging, startPos, startInput = false, nil, nil
        local function isPress(i) return i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch end
        local function begin(i)
            if isPress(i) then dragging, startPos, startInput = true, main.Position, i.Position end
        end
        topBar.InputBegan:Connect(begin)
        logoFrame.InputBegan:Connect(begin)
        track(UserInputService.InputChanged:Connect(function(i)
            if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
                local d = i.Position - startInput
                main.Position = UDim2.fromOffset(startPos.X.Offset + d.X, startPos.Y.Offset + d.Y)
                clampMain()
            end
        end))
        track(UserInputService.InputEnded:Connect(function(i)
            if isPress(i) then dragging = false end
        end))
    end)()

    track(UserInputService.InputBegan:Connect(function(i, gp)
        if hub.keyCapture then return end -- a key is being bound on the Settings page: do not open/close the window
        if i.KeyCode == Config.ToggleKey or i.KeyCode == Config.BackupToggleKey then
            main.Visible = not main.Visible
        end
    end))

    track(LocalPlayer.Chatted:Connect(function(msg)
        if msg:lower() == "!ui" then
            main.Visible = not main.Visible
        end
    end))

    local closeBtn = Instance.new("TextButton")
    closeBtn.Size = UDim2.fromOffset(28, 22)
    closeBtn.Position = UDim2.new(1, -38, 0, 13)
    closeBtn.BackgroundColor3 = Theme.Surface
    closeBtn.BackgroundTransparency = 0.2
    closeBtn.Text = "×"
    closeBtn.TextColor3 = Theme.Text
    closeBtn.Font = Enum.Font.GothamBold
    closeBtn.TextSize = 16
    closeBtn.ZIndex = 5
    closeBtn.Parent = topBar
    Instance.new("UICorner", closeBtn).CornerRadius = UDim.new(0, 5)

    -- Minimize ("-" left of the X): hides the hub window and leaves a small KYUBI button on screen that brings it back (the toggle key and !ui also work)
    do
        local minBtn = Instance.new("TextButton")
        minBtn.Name = "MinimizeHub"
        minBtn.Size = UDim2.fromOffset(28, 22)
        minBtn.Position = UDim2.new(1, -72, 0, 13)
        minBtn.BackgroundColor3 = Theme.Surface
        minBtn.BackgroundTransparency = 0.2
        minBtn.Text = "-"
        minBtn.TextColor3 = Theme.Text
        minBtn.Font = Enum.Font.GothamBold
        minBtn.TextSize = 18
        minBtn.AutoButtonColor = false
        minBtn.ZIndex = 5
        minBtn.Parent = topBar
        Instance.new("UICorner", minBtn).CornerRadius = UDim.new(0, 5)

        local restore = Instance.new("TextButton")
        restore.Name = "RestoreHub"
        restore.Size = UDim2.fromOffset(74, 30)
        restore.Position = UDim2.new(0, 10, 0.5, -15)
        restore.BackgroundColor3 = Theme.Surface
        restore.BackgroundTransparency = 0.1
        restore.Text = "KYUBI"
        restore.TextColor3 = Theme.Accent
        restore.Font = Enum.Font.GothamBold
        restore.TextSize = 13
        restore.AutoButtonColor = false
        restore.Visible = false
        restore.ZIndex = 50
        restore.Parent = gui
        Instance.new("UICorner", restore).CornerRadius = UDim.new(0, 8)
        local rStroke = Instance.new("UIStroke")
        rStroke.Color = Theme.Accent
        rStroke.Thickness = 1
        rStroke.Transparency = 0.4
        rStroke.Parent = restore

        local minimized = false
        local function sync() restore.Visible = minimized and not main.Visible end
        minBtn.MouseButton1Click:Connect(function()
            minimized = true
            main.Visible = false
            sync()
        end)
        restore.MouseButton1Click:Connect(function()
            minimized = false
            main.Visible = true
            sync()
        end)
        track(main:GetPropertyChangedSignal("Visible"):Connect(function()
            if main.Visible then minimized = false end -- opened by the key, !ui or the restore button: the chip goes away
            sync()
        end))
    end

    -- Minimized hub button: a draggable square with an egg in the middle. The original "KYUBI" chip stays as the invisible state holder; this button mirrors its visibility and opens the hub.
    do
        local old = gui:FindFirstChild("RestoreHub")
        if old then
            old.BackgroundTransparency = 1
            old.Text = ""
            old.Size = UDim2.fromOffset(0, 0)
            old.Active = false
            for _, c in ipairs(old:GetChildren()) do if c:IsA("UIStroke") then c.Enabled = false end end
            local chip = Instance.new("TextButton")
            chip.Name = "RestoreHubEgg"
            chip.Size = UDim2.fromOffset(46, 46)
            chip.Position = UDim2.new(0, 10, 0.5, -23)
            chip.BackgroundColor3 = Theme.Surface
            chip.BackgroundTransparency = 0.05
            chip.Text = ""
            chip.AutoButtonColor = false
            chip.Visible = old.Visible
            chip.ZIndex = 60
            chip.Parent = gui
            Instance.new("UICorner", chip).CornerRadius = UDim.new(0, 8)
            local cs = Instance.new("UIStroke")
            cs.Color = Theme.Accent
            cs.Thickness = 1.5
            cs.Transparency = 0.2
            cs.Parent = chip
            local egg = Instance.new("TextLabel")
            egg.Size = UDim2.fromScale(1, 1)
            egg.BackgroundTransparency = 1
            egg.Text = "🥚"
            egg.TextSize = 26
            egg.Font = Enum.Font.GothamBold
            egg.ZIndex = 61
            egg.Parent = chip
            track(old:GetPropertyChangedSignal("Visible"):Connect(function() chip.Visible = old.Visible end))

            local dragging, moved, startMouse, startPos
            local function absPos()
                local p, s = chip.Position, gui.AbsoluteSize
                return Vector2.new(p.X.Scale * s.X + p.X.Offset, p.Y.Scale * s.Y + p.Y.Offset)
            end
            track(chip.InputBegan:Connect(function(input)
                if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                    dragging, moved = true, false
                    startMouse = Vector2.new(input.Position.X, input.Position.Y)
                    startPos = absPos()
                end
            end))
            track(UserInputService.InputChanged:Connect(function(input)
                if not dragging then return end
                if input.UserInputType ~= Enum.UserInputType.MouseMovement and input.UserInputType ~= Enum.UserInputType.Touch then return end
                local d = Vector2.new(input.Position.X, input.Position.Y) - startMouse
                if not moved and d.Magnitude < 5 then return end
                moved = true
                local s = gui.AbsoluteSize
                local x = math.clamp(startPos.X + d.X, 0, math.max(0, s.X - 46))
                local y = math.clamp(startPos.Y + d.Y, 0, math.max(0, s.Y - 46))
                chip.Position = UDim2.fromOffset(x, y)
            end))
            track(UserInputService.InputEnded:Connect(function(input)
                if not dragging then return end
                if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then return end
                dragging = false
                if not moved then main.Visible = true end -- a plain click opens the hub; the Visible handler above clears the chip
            end))
        end
    end

    closeBtn.MouseButton1Click:Connect(hub.unloadHub)
end
