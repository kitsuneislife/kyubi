-- The Settings page. It also holds the config files and performance options that F4 moves out of the UI.
-- Over 800 lines: moved verbatim by the split (ARC-5 exception), deleted with src/legacy-ui.
return function(hub)
    local Players = game:GetService("Players")
    local RunService = game:GetService("RunService")
    local UserInputService = game:GetService("UserInputService")
    local okVim = hub.okVim
    local VIM = hub.VIM
    local Config = hub.Config
    local LocalPlayer = hub.LocalPlayer
    local Theme = hub.Theme
    local guiParent = hub.guiParent
    local track = hub.track
    local gui = hub.gui
    local main = hub.main
    local sidebar = hub.sidebar
    local navContainer = hub.navContainer
    local content = hub.content
    local topBar = hub.topBar
    local pageContainer = hub.pageContainer
    local createPage = hub.createPage
    local createNavButton = hub.createNavButton
    local createCard = hub.createCard
    local createToggle = hub.createToggle

    -- ===================== SETTINGS PAGE (every game) =====================
    -- The Settings tab of the Throw Food For Animals script, for every game's hub: Appearance (Transparency, Show User/FPS/Ping), Keybinds (Toggle UI, default RightShift),
    -- Misc (Anti AFK, Quick Interact), Performance (Hide Players, Reduce CPU Usage, FPS Cap) and Config (save / load / delete / auto load / export / import).
    -- The Anti Lag button is not included (it ran a downloaded script). Differences from the script, all because the hub is a different window:
    --   * Transparency is the hub window's panel background (default 0 = the hub as it looks today, the script's own default was 0.15).
    --   * Config saves THIS page's values (transparency, show user/FPS/ping, toggle key, Anti AFK, Quick Interact, Hide Players, Reduce CPU, FPS cap) to
    --     KyubiHub_configs/<name>.json. It does not save other hub features (their switches start loops, so they cannot be restored by writing a value).
    --   * Anti AFK has no Throw Food-only AFK_Rejoin hook.
    -- Not verified in game.
    ;(function()
        createNavButton("Settings", 99, "≡")
        local settingsPage = createPage("Settings")
        local VirtualUser = game:GetService("VirtualUser")
        local ProximityPromptService = game:GetService("ProximityPromptService")
        local HttpService = game:GetService("HttpService")
        local StarterGui = game:GetService("StarterGui")
        local S = { antiAfk = false, quick = false, hide = false, cpu = false, transp = 0, showUser = true, showFps = false, showPing = false, fps = 240 }
        -- Show User is remembered between runs in its own file (not in the named configs): only a click on the switch changes it
        local SHOWUSER_FILE = "EggzyHub_ShowUser.txt"
        local function readShowUserPref()
            local okR, raw = pcall(function() if isfile and readfile and isfile(SHOWUSER_FILE) then return readfile(SHOWUSER_FILE) end end)
            local d = okR and raw and tostring(raw):match("%d") or nil
            if d == "0" then return false elseif d == "1" then return true end
            return nil
        end
        local function writeShowUserPref(v) pcall(function() if writefile then writefile(SHOWUSER_FILE, v and "1" or "0") end end) end
        do local pref = readShowUserPref(); if pref ~= nil then S.showUser = pref end end
        local quickConn, blackGui
        local promptBackup = setmetatable({}, { __mode = "k" })
        local hiddenBillboards = setmetatable({}, { __mode = "k" })
        local ui = {} -- setters that bring a control in line with S after a config load

        local function notify(title, text)
            pcall(function() StarterGui:SetCore("SendNotification", { Title = title, Text = text, Duration = 3 }) end)
        end

        -- ---------------- Misc ----------------
        local function setAntiAfk(v)
            S.antiAfk = v
            if not v then return end
            task.spawn(function()
                while hub.Alive and S.antiAfk do
                    pcall(function()
                        VirtualUser:CaptureController()
                        VirtualUser:ClickButton2(Vector2.new())
                        if okVim and VIM then
                            VIM:SendKeyEvent(true, Enum.KeyCode.Space, false, game)
                            task.wait(0.1)
                            VIM:SendKeyEvent(false, Enum.KeyCode.Space, false, game)
                        end
                    end)
                    for _ = 1, 60 do
                        if not (hub.Alive and S.antiAfk) then break end
                        task.wait(0.5)
                    end
                end
            end)
        end
        local function setQuick(v)
            S.quick = v
            if quickConn then quickConn:Disconnect(); quickConn = nil end
            if v then
                quickConn = ProximityPromptService.PromptShown:Connect(function(prompt)
                    if not promptBackup[prompt] then promptBackup[prompt] = { hold = prompt.HoldDuration, line = prompt.RequiresLineOfSight } end
                    prompt.HoldDuration = 0
                    prompt.RequiresLineOfSight = false
                end)
            else
                for prompt, orig in pairs(promptBackup) do
                    pcall(function() prompt.HoldDuration = orig.hold; prompt.RequiresLineOfSight = orig.line end)
                end
                table.clear(promptBackup)
            end
        end

        -- ---------------- Performance ----------------
        local function applyHide(plr, on)
            local ch = plr.Character
            if not ch then return end
            for _, d in ipairs(ch:GetDescendants()) do
                if d:IsA("BasePart") or d:IsA("Decal") or d:IsA("Texture") then
                    d.LocalTransparencyModifier = on and 1 or 0
                elseif d:IsA("BillboardGui") or d:IsA("SurfaceGui") then
                    if on then
                        if hiddenBillboards[d] == nil then hiddenBillboards[d] = d.Enabled end
                        d.Enabled = false
                    elseif hiddenBillboards[d] ~= nil then
                        d.Enabled = hiddenBillboards[d]
                        hiddenBillboards[d] = nil
                    end
                end
            end
        end
        local function setHide(v)
            S.hide = v
            if v then
                task.spawn(function()
                    while hub.Alive and S.hide do
                        for _, plr in ipairs(Players:GetPlayers()) do
                            if plr ~= LocalPlayer then pcall(applyHide, plr, true) end
                        end
                        task.wait(1)
                    end
                end)
            else
                for _, plr in ipairs(Players:GetPlayers()) do
                    if plr ~= LocalPlayer then pcall(applyHide, plr, false) end
                end
            end
        end
        local function setCpu(v)
            S.cpu = v
            if v and not blackGui then
                blackGui = Instance.new("ScreenGui")
                blackGui.Name = "KyubiBlackScreen"
                blackGui.ResetOnSpawn = false
                blackGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
                blackGui.IgnoreGuiInset = true
                blackGui.DisplayOrder = -1 -- under the hub window so the hub stays usable
                local f = Instance.new("Frame")
                f.Size = UDim2.fromScale(1, 1)
                f.BackgroundColor3 = Color3.new(0, 0, 0)
                f.BorderSizePixel = 0
                f.Parent = blackGui
                blackGui.Parent = guiParent()
            end
            if blackGui then blackGui.Enabled = v end
        end
        local function setFps(v)
            S.fps = v
            pcall(function()
                local fn = setfpscap or setfps or (syn and syn.set_fps_cap)
                if fn then fn(v) end
            end)
        end

        -- ---------------- Appearance ----------------
        -- Every pixel of the window must be ONE translucent layer, otherwise the overlaps (window behind panels, top bar over the content, seam strips) show as darker bands.
        -- So above 0 the window frame, the content frame and the four seam strips go fully clear and the pages area draws its own rounded background instead; at 0 the original
        -- layout (opaque frames, square seams) is used.
        local seams = {}
        local function collectPanels()
            seams = {}
            for _, parent in ipairs({ sidebar, topBar, content }) do
                for _, child in ipairs(parent:GetChildren()) do
                    if child.Name:sub(1, 4) == "Seam" then seams[#seams + 1] = child end
                end
            end
            Instance.new("UICorner", pageContainer).CornerRadius = UDim.new(0, 12)
        end
        local function setTransparency(v)
            S.transp = v
            local flat = v <= 0.001
            main.BackgroundTransparency = flat and 0 or 1
            content.BackgroundTransparency = flat and 0 or 1
            sidebar.BackgroundTransparency = v
            topBar.BackgroundTransparency = v
            pageContainer.BackgroundColor3 = Theme.Background
            pageContainer.BackgroundTransparency = flat and 1 or v
            for _, f in ipairs(seams) do f.BackgroundTransparency = flat and 0 or 1 end
        end

        -- Show User: the player chip at the bottom of the sidebar
        local userChip
        local function setShowUser(v)
            S.showUser = v
            if v and not userChip then
                userChip = Instance.new("Frame")
                userChip.Name = "UserChip"
                userChip.Size = UDim2.new(1, -16, 0, 44)
                userChip.Position = UDim2.new(0, 8, 1, -52)
                userChip.BackgroundColor3 = Theme.Surface
                userChip.BackgroundTransparency = 0.15
                userChip.BorderSizePixel = 0
                userChip.Parent = sidebar
                Instance.new("UICorner", userChip).CornerRadius = UDim.new(0, 8)
                local avatar = Instance.new("ImageLabel")
                avatar.Size = UDim2.fromOffset(30, 30)
                avatar.Position = UDim2.fromOffset(7, 7)
                avatar.BackgroundColor3 = Theme.Off
                avatar.BorderSizePixel = 0
                avatar.Parent = userChip
                Instance.new("UICorner", avatar).CornerRadius = UDim.new(0, 15)
                task.spawn(function()
                    local okT, img = pcall(function() return Players:GetUserThumbnailAsync(LocalPlayer.UserId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size100x100) end)
                    if okT and img and avatar.Parent then avatar.Image = img end
                end)
                local nameLabel = Instance.new("TextLabel")
                nameLabel.Size = UDim2.new(1, -50, 0, 16)
                nameLabel.Position = UDim2.fromOffset(44, 6)
                nameLabel.BackgroundTransparency = 1
                nameLabel.Text = LocalPlayer.DisplayName
                nameLabel.TextColor3 = Theme.Text
                nameLabel.Font = Enum.Font.GothamBold
                nameLabel.TextSize = 12
                nameLabel.TextXAlignment = Enum.TextXAlignment.Left
                nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
                nameLabel.Parent = userChip
                local subLabel = Instance.new("TextLabel")
                subLabel.Size = UDim2.new(1, -50, 0, 14)
                subLabel.Position = UDim2.fromOffset(44, 22)
                subLabel.BackgroundTransparency = 1
                subLabel.Text = "@" .. LocalPlayer.Name
                subLabel.TextColor3 = Theme.TextDim
                subLabel.Font = Enum.Font.Gotham
                subLabel.TextSize = 10
                subLabel.TextXAlignment = Enum.TextXAlignment.Left
                subLabel.TextTruncate = Enum.TextTruncate.AtEnd
                subLabel.Parent = userChip
            end
            if userChip then userChip.Visible = v end
            navContainer.Size = v and UDim2.new(1, 0, 1, -118) or UDim2.new(1, 0, 1, -70)
        end

        -- Show FPS / Show Ping: pills in the top bar
        local pillHolder = Instance.new("Frame")
        pillHolder.Name = "StatPills"
        pillHolder.AnchorPoint = Vector2.new(1, 0.5)
        pillHolder.Position = UDim2.new(1, -188, 0.5, 0)
        pillHolder.Size = UDim2.fromOffset(0, 22)
        pillHolder.AutomaticSize = Enum.AutomaticSize.X
        pillHolder.BackgroundTransparency = 1
        pillHolder.ZIndex = 3
        pillHolder.Parent = topBar
        do
            local l = Instance.new("UIListLayout")
            l.FillDirection = Enum.FillDirection.Horizontal
            l.Padding = UDim.new(0, 6)
            l.SortOrder = Enum.SortOrder.LayoutOrder
            l.Parent = pillHolder
        end
        local function makePill(text, order)
            local pill = Instance.new("TextLabel")
            pill.Size = UDim2.fromOffset(0, 22)
            pill.AutomaticSize = Enum.AutomaticSize.X
            pill.BackgroundColor3 = Theme.Off
            pill.BorderSizePixel = 0
            pill.Text = text
            pill.TextColor3 = Theme.Accent
            pill.Font = Enum.Font.GothamBold
            pill.TextSize = 10
            pill.LayoutOrder = order
            pill.Visible = false
            pill.ZIndex = 3
            pill.Parent = pillHolder
            Instance.new("UICorner", pill).CornerRadius = UDim.new(0, 5)
            local pad = Instance.new("UIPadding", pill)
            pad.PaddingLeft = UDim.new(0, 8)
            pad.PaddingRight = UDim.new(0, 8)
            return pill
        end
        local fpsPill, pingPill = makePill("FPS: --", 1), makePill("Ping: --", 2)
        local frames, lastFpsT = 0, os.clock()
        track(RunService.RenderStepped:Connect(function()
            frames += 1
            local now = os.clock()
            if now - lastFpsT >= 0.5 then
                if fpsPill.Visible then fpsPill.Text = string.format("FPS: %d", math.floor(frames / (now - lastFpsT) + 0.5)) end
                frames, lastFpsT = 0, now
            end
        end))
        task.spawn(function()
            while hub.Alive do
                if pingPill.Visible then
                    local okP, ping = pcall(function() return game:GetService("Stats").Network.ServerStatsItem["Data Ping"]:GetValue() end)
                    if okP and type(ping) == "number" then pingPill.Text = string.format("Ping: %d ms", math.floor(ping + 0.5)) end
                end
                task.wait(1)
            end
        end)
        local function setShowFps(v) S.showFps = v; fpsPill.Visible = v end
        local function setShowPing(v) S.showPing = v; pingPill.Visible = v end

        hub.settingsStop = function()
            pcall(setAntiAfk, false)
            pcall(setQuick, false)
            pcall(setHide, false)
            pcall(function() if blackGui then blackGui:Destroy(); blackGui = nil end end)
        end

        -- ---------------- row builders (the hub's row style) ----------------
        local function baseRow(parent, order, height)
            local row = Instance.new("Frame")
            row.Size = UDim2.new(1, 0, 0, height or 36)
            row.BackgroundColor3 = Theme.Surface
            row.BackgroundTransparency = 0.15
            row.BorderSizePixel = 0
            row.LayoutOrder = order or 0
            row.Parent = parent
            Instance.new("UICorner", row).CornerRadius = UDim.new(0, 7)
            local rs = Instance.new("UIStroke")
            rs.Color = Theme.BorderSoft
            rs.Thickness = 1
            rs.Transparency = 0.6
            rs.Parent = row
            return row
        end
        local function rowLabel(row, text, widthOffset)
            local l = Instance.new("TextLabel")
            l.Size = UDim2.new(1, -(widthOffset or 140), 1, 0)
            l.Position = UDim2.fromOffset(12, 0)
            l.BackgroundTransparency = 1
            l.Text = text
            l.TextColor3 = Theme.Text
            l.Font = Enum.Font.GothamMedium
            l.TextSize = 12
            l.TextXAlignment = Enum.TextXAlignment.Left
            l.TextTruncate = Enum.TextTruncate.AtEnd
            l.Parent = row
            return l
        end
        local function createKeybindRow(parent, label, getKey, setKey, order)
            local row = baseRow(parent, order)
            rowLabel(row, label)
            local btn = Instance.new("TextButton")
            btn.Size = UDim2.fromOffset(110, 24)
            btn.Position = UDim2.new(1, -120, 0.5, -12)
            btn.BackgroundColor3 = Theme.Off
            btn.Text = getKey().Name
            btn.TextColor3 = Theme.Accent
            btn.Font = Enum.Font.GothamBold
            btn.TextSize = 11
            btn.AutoButtonColor = false
            btn.BorderSizePixel = 0
            btn.Parent = row
            Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 5)
            local waiting = false
            btn.MouseButton1Click:Connect(function() waiting = true; hub.keyCapture = true; btn.Text = "press a key..." end)
            track(UserInputService.InputBegan:Connect(function(input)
                if not waiting or input.UserInputType ~= Enum.UserInputType.Keyboard then return end
                waiting = false
                if input.KeyCode ~= Enum.KeyCode.Escape and input.KeyCode ~= Enum.KeyCode.Unknown then setKey(input.KeyCode) end
                btn.Text = getKey().Name
                task.delay(0.2, function() hub.keyCapture = false end) -- stays set a moment so the toggle handler for this same key press is skipped too
            end))
            return function() btn.Text = getKey().Name end
        end
        local function createSliderRow(parent, label, minV, maxV, step, decimals, get, set, order)
            local row = baseRow(parent, order, 54)
            rowLabel(row, label, 110).Size = UDim2.new(1, -110, 0, 28)
            local valBox = Instance.new("TextBox")
            valBox.Size = UDim2.fromOffset(78, 22)
            valBox.Position = UDim2.new(1, -90, 0, 4)
            valBox.BackgroundColor3 = Theme.Off
            valBox.TextColor3 = Theme.Accent
            valBox.Font = Enum.Font.GothamBold
            valBox.TextSize = 12
            valBox.ClearTextOnFocus = false
            valBox.BorderSizePixel = 0
            valBox.Parent = row
            Instance.new("UICorner", valBox).CornerRadius = UDim.new(0, 5)
            local bar = Instance.new("Frame")
            bar.Size = UDim2.new(1, -24, 0, 6)
            bar.Position = UDim2.new(0, 12, 0, 37)
            bar.BackgroundColor3 = Theme.Off
            bar.BorderSizePixel = 0
            bar.Parent = row
            Instance.new("UICorner", bar).CornerRadius = UDim.new(0, 3)
            local fill = Instance.new("Frame")
            fill.Size = UDim2.new(0, 0, 1, 0)
            fill.BackgroundColor3 = Theme.Accent
            fill.BorderSizePixel = 0
            fill.Parent = bar
            Instance.new("UICorner", fill).CornerRadius = UDim.new(0, 3)
            local knob = Instance.new("Frame")
            knob.Size = UDim2.fromOffset(12, 12)
            knob.AnchorPoint = Vector2.new(0.5, 0.5)
            knob.Position = UDim2.new(0, 0, 0.5, 0)
            knob.BackgroundColor3 = Theme.Accent
            knob.BorderSizePixel = 0
            knob.Parent = bar
            Instance.new("UICorner", knob).CornerRadius = UDim.new(0, 6)
            local function snap(x)
                x = math.clamp(x, minV, maxV)
                x = minV + math.floor((x - minV) / step + 0.5) * step
                local m = 10 ^ decimals
                return math.clamp(math.floor(x * m + 0.5) / m, minV, maxV)
            end
            local function render()
                local v = get()
                local f = maxV > minV and (v - minV) / (maxV - minV) or 0
                fill.Size = UDim2.new(f, 0, 1, 0)
                knob.Position = UDim2.new(f, 0, 0.5, 0)
                valBox.Text = string.format("%." .. decimals .. "f", v)
            end
            local function commit(x)
                x = tonumber(x)
                if x then set(snap(x)) end
                render()
            end
            local dragging = false
            local function fromInput(input)
                local w = bar.AbsoluteSize.X
                if w > 0 then commit(minV + math.clamp((input.Position.X - bar.AbsolutePosition.X) / w, 0, 1) * (maxV - minV)) end
            end
            bar.InputBegan:Connect(function(input)
                if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then dragging = true; fromInput(input) end
            end)
            track(UserInputService.InputChanged:Connect(function(input)
                if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then fromInput(input) end
            end))
            track(UserInputService.InputEnded:Connect(function(input)
                if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then dragging = false end
            end))
            valBox.FocusLost:Connect(function() commit(valBox.Text) end)
            render()
            return render
        end
        local function createInputRow(parent, label, placeholder, default, order)
            local row = baseRow(parent, order)
            rowLabel(row, label, 0).Size = UDim2.new(0.4, -12, 1, 0)
            local box = Instance.new("TextBox")
            box.Size = UDim2.new(0.6, -22, 0, 24)
            box.Position = UDim2.new(0.4, 4, 0.5, -12)
            box.BackgroundColor3 = Theme.Off
            box.BorderSizePixel = 0
            box.Text = default or ""
            box.PlaceholderText = placeholder or ""
            box.PlaceholderColor3 = Theme.TextMuted
            box.TextColor3 = Theme.Accent
            box.Font = Enum.Font.GothamMedium
            box.TextSize = 11
            box.ClearTextOnFocus = false
            box.TextXAlignment = Enum.TextXAlignment.Left
            box.TextTruncate = Enum.TextTruncate.AtEnd
            box.Parent = row
            Instance.new("UICorner", box).CornerRadius = UDim.new(0, 5)
            Instance.new("UIPadding", box).PaddingLeft = UDim.new(0, 8)
            return box
        end
        local function createButtonRow(parent, label, order, callback)
            local row = Instance.new("TextButton")
            row.Size = UDim2.new(1, 0, 0, 34)
            row.BackgroundColor3 = Theme.Surface
            row.BackgroundTransparency = 0.15
            row.BorderSizePixel = 0
            row.Text = ""
            row.AutoButtonColor = false
            row.LayoutOrder = order or 0
            row.Parent = parent
            Instance.new("UICorner", row).CornerRadius = UDim.new(0, 7)
            local rs = Instance.new("UIStroke")
            rs.Color = Theme.BorderSoft
            rs.Thickness = 1
            rs.Transparency = 0.6
            rs.Parent = row
            rowLabel(row, label, 48)
            local arrow = Instance.new("TextLabel")
            arrow.Size = UDim2.fromOffset(28, 34)
            arrow.Position = UDim2.new(1, -34, 0, 0)
            arrow.BackgroundTransparency = 1
            arrow.Text = ""
            arrow.TextColor3 = Theme.Accent
            arrow.Font = Enum.Font.GothamBold
            arrow.TextSize = 14
            arrow.Parent = row
            row.MouseEnter:Connect(function() row.BackgroundColor3 = Theme.SurfaceHover end)
            row.MouseLeave:Connect(function() row.BackgroundColor3 = Theme.Surface end)
            row.MouseButton1Click:Connect(function() task.spawn(function() pcall(callback) end) end)
        end
        -- single-choice dropdown: a header row that opens a list under it
        local function createDropdownRow(parent, label, order, getOptions, getSelected, onPick)
            local wrap = Instance.new("Frame")
            wrap.Size = UDim2.new(1, 0, 0, 0)
            wrap.AutomaticSize = Enum.AutomaticSize.Y
            wrap.BackgroundTransparency = 1
            wrap.LayoutOrder = order or 0
            wrap.Parent = parent
            local wl = Instance.new("UIListLayout", wrap)
            wl.Padding = UDim.new(0, 3)
            wl.SortOrder = Enum.SortOrder.LayoutOrder
            local head = Instance.new("TextButton")
            head.Size = UDim2.new(1, 0, 0, 36)
            head.BackgroundColor3 = Theme.Surface
            head.BackgroundTransparency = 0.15
            head.BorderSizePixel = 0
            head.Text = ""
            head.AutoButtonColor = false
            head.LayoutOrder = 0
            head.Parent = wrap
            Instance.new("UICorner", head).CornerRadius = UDim.new(0, 7)
            local hs = Instance.new("UIStroke")
            hs.Color = Theme.BorderSoft
            hs.Thickness = 1
            hs.Transparency = 0.6
            hs.Parent = head
            rowLabel(head, label, 0).Size = UDim2.new(0.4, -12, 1, 0)
            local summary = Instance.new("TextLabel")
            summary.Size = UDim2.new(0.6, -34, 1, 0)
            summary.Position = UDim2.new(0.4, 0, 0, 0)
            summary.BackgroundTransparency = 1
            summary.TextColor3 = Theme.Accent
            summary.Font = Enum.Font.GothamMedium
            summary.TextSize = 11
            summary.TextXAlignment = Enum.TextXAlignment.Right
            summary.TextTruncate = Enum.TextTruncate.AtEnd
            summary.Parent = head
            local arrow = Instance.new("TextLabel")
            arrow.Size = UDim2.fromOffset(24, 36)
            arrow.Position = UDim2.new(1, -28, 0, 0)
            arrow.BackgroundTransparency = 1
            arrow.Text = "v"
            arrow.TextColor3 = Theme.TextDim
            arrow.Font = Enum.Font.GothamBold
            arrow.TextSize = 12
            arrow.Parent = head
            local list = Instance.new("ScrollingFrame")
            list.Size = UDim2.new(1, 0, 0, 150)
            list.BackgroundColor3 = Theme.Surface
            list.BackgroundTransparency = 0.3
            list.BorderSizePixel = 0
            list.ScrollBarThickness = 3
            list.ScrollBarImageColor3 = Theme.Accent
            list.CanvasSize = UDim2.new()
            list.AutomaticCanvasSize = Enum.AutomaticSize.Y
            list.Visible = false
            list.LayoutOrder = 1
            list.Parent = wrap
            Instance.new("UICorner", list).CornerRadius = UDim.new(0, 6)
            local lp = Instance.new("UIPadding", list)
            lp.PaddingTop, lp.PaddingBottom, lp.PaddingLeft, lp.PaddingRight = UDim.new(0, 4), UDim.new(0, 4), UDim.new(0, 4), UDim.new(0, 4)
            local ll = Instance.new("UIListLayout", list)
            ll.Padding = UDim.new(0, 2)
            ll.SortOrder = Enum.SortOrder.LayoutOrder
            local open = false
            local function rebuild()
                for _, c in ipairs(list:GetChildren()) do
                    if c:IsA("TextButton") then c:Destroy() end
                end
                local options, selected = getOptions(), getSelected()
                for i, name in ipairs(options) do
                    local on = (name == selected)
                    local b = Instance.new("TextButton")
                    b.Size = UDim2.new(1, 0, 0, 26)
                    b.BackgroundColor3 = on and Theme.Picked or Theme.Surface
                    b.BorderSizePixel = 0
                    b.Text = name
                    b.TextColor3 = on and Theme.Accent or Theme.Text
                    b.Font = Enum.Font.GothamMedium
                    b.TextSize = 12
                    b.TextXAlignment = Enum.TextXAlignment.Left
                    b.AutoButtonColor = false
                    b.LayoutOrder = i
                    b.Parent = list
                    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 5)
                    Instance.new("UIPadding", b).PaddingLeft = UDim.new(0, 10)
                    b.MouseButton1Click:Connect(function()
                        onPick(name)
                        open = false
                        list.Visible = false
                        arrow.Text = "v"
                        rebuild()
                    end)
                end
                summary.Text = selected or "None"
            end
            head.MouseButton1Click:Connect(function()
                open = not open
                list.Visible = open
                arrow.Text = open and "^" or "v"
                if open then rebuild() end
            end)
            rebuild()
            return rebuild
        end

        -- ---------------- config files ----------------
        -- The EggzyHub_ file names predate the Kyubi name; renaming them would lose the settings players already saved.
        local CFG_DIR = "EggzyHub_configs"
        -- the "last config" and "auto load" markers live in the workspace root and each config is also kept as a flat file, so an executor whose folder functions are
        -- missing or odd (Delta) still saves and loads; the old in-folder marker files are still read
        local LAST_FILE, AUTO_FILE = "EggzyHub_LastConfig.txt", "EggzyHub_AutoLoad.txt"
        local OLD_LAST, OLD_AUTO = CFG_DIR .. "/LastConfig.txt", CFG_DIR .. "/AutoLoad.txt"
        local INDEX_FILE = "EggzyHub_cfg_index.json"
        local function flatPath(name) return "EggzyHub_cfg_" .. name .. ".json" end
        local function folderPath(name) return CFG_DIR .. "/" .. name .. ".json" end
        local function fileExists(path) local ok, r = pcall(function() return isfile and isfile(path) end) return ok and r == true end
        local function ensureDir()
            pcall(function()
                if not makefolder then return end
                if isfolder then
                    if not isfolder(CFG_DIR) then makefolder(CFG_DIR) end
                else
                    makefolder(CFG_DIR)
                end
            end)
        end
        local function readIndex()
            local okR, raw = pcall(function() if fileExists(INDEX_FILE) then return readfile(INDEX_FILE) end end)
            local okD, data = pcall(function() return HttpService:JSONDecode(raw) end)
            return (okR and okD and type(data) == "table") and data or {}
        end
        local function writeIndex(list) pcall(function() writefile(INDEX_FILE, HttpService:JSONEncode(list)) end) end
        local function indexAdd(name)
            local list = readIndex()
            for _, n in ipairs(list) do if n == name then return end end
            list[#list + 1] = name
            writeIndex(list)
        end
        local function indexRemove(name)
            local list, out = readIndex(), {}
            for _, n in ipairs(list) do if n ~= name then out[#out + 1] = n end end
            writeIndex(out)
        end
        local function cleanName(n) return (tostring(n or ""):gsub("[^%w_%- ]", ""):match("^%s*(.-)%s*$")) end
        local function listConfigs()
            local out = {}
            if listfiles then
                local okL, files = pcall(listfiles, CFG_DIR)
                if okL and type(files) == "table" then
                    for _, f in ipairs(files) do
                        local n = tostring(f):match("([^/\\]+)%.json$")
                        if n then out[#out + 1] = n end
                    end
                end
            end
            -- names the executor's listfiles cannot show (no listfiles, or flat files) come from the index
            local seen = {}
            for _, n in ipairs(out) do seen[n] = true end
            for _, n in ipairs(readIndex()) do
                if type(n) == "string" and not seen[n] and (fileExists(folderPath(n)) or fileExists(flatPath(n))) then out[#out + 1] = n; seen[n] = true end
            end
            table.sort(out)
            return out
        end
        local function collect()
            return {
                Transparency = S.transp, ShowUser = S.showUser, ShowFps = S.showFps, ShowPing = S.showPing,
                ToggleUI = Config.ToggleKey.Name, AntiAFK = S.antiAfk, QuickInteract = S.quick,
                HidePlayers = S.hide, ReduceCPU = S.cpu, FpsCap = S.fps,
                Features = (function()
                    local out = {}
                    for key, r in pairs(hub.cfgReg or {}) do
                        local okG, v = pcall(r.get)
                        if okG and (type(v) == "boolean" or type(v) == "number") then out[key] = v end
                    end
                    return out
                end)(),
            }
        end
        local function applyData(d)
            if type(d) ~= "table" then error("not a config") end
            if type(d.Transparency) == "number" then setTransparency(math.clamp(d.Transparency, 0, 1)) end
            if type(d.ShowUser) == "boolean" then setShowUser(d.ShowUser) end
            if type(d.ShowFps) == "boolean" then setShowFps(d.ShowFps) end
            if type(d.ShowPing) == "boolean" then setShowPing(d.ShowPing) end
            if type(d.ToggleUI) == "string" and Enum.KeyCode[d.ToggleUI] then Config.ToggleKey = Enum.KeyCode[d.ToggleUI] end
            if type(d.AntiAFK) == "boolean" and d.AntiAFK ~= S.antiAfk then setAntiAfk(d.AntiAFK) end
            if type(d.QuickInteract) == "boolean" and d.QuickInteract ~= S.quick then setQuick(d.QuickInteract) end
            if type(d.HidePlayers) == "boolean" and d.HidePlayers ~= S.hide then setHide(d.HidePlayers) end
            if type(d.ReduceCPU) == "boolean" then setCpu(d.ReduceCPU) end
            if type(d.FpsCap) == "number" then setFps(math.clamp(d.FpsCap, 10, 240)) end
            if type(d.Features) == "table" then
                -- every feature switch / number row of the hub pages, one per frame so a long list does not freeze the game
                task.spawn(function()
                    local applied = 0
                    for key, v in pairs(d.Features) do
                        local r = hub.cfgReg and hub.cfgReg[key]
                        if r then
                            pcall(function()
                                if r.kind == "bool" and type(v) == "boolean" then
                                    if r.get() ~= v then r.set(v); applied = applied + 1 end
                                elseif r.kind == "num" and type(v) == "number" then
                                    if r.min and r.max then v = math.clamp(v, math.min(r.min, r.max), math.max(r.min, r.max)) end
                                    if r.get() ~= v then r.set(v); applied = applied + 1 end
                                end
                            end)
                            task.wait()
                        end
                    end
                    if applied > 0 then notify("Config", "Applied " .. applied .. " feature settings") end
                end)
            end
            for _, refresh in pairs(ui) do pcall(refresh) end
        end
        local function readConfig(name)
            if not (isfile and readfile) then error("readfile is not available") end
            local path = folderPath(name)
            if not isfile(path) then path = flatPath(name) end
            if not isfile(path) then error("config file not found: " .. name) end
            return HttpService:JSONDecode(readfile(path))
        end

        -- ---------------- cards ----------------
        collectPanels()
        setShowUser(S.showUser) -- the player chip at the bottom of the sidebar; the Show User switch toggles it
        -- two columns like the Throw Food window's Settings tab: Appearance / Keybinds / Misc / Performance on the left, Config on the right
        local split = Instance.new("Frame")
        split.Name = "Columns"
        split.Size = UDim2.new(1, 0, 0, 0)
        split.AutomaticSize = Enum.AutomaticSize.Y
        split.BackgroundTransparency = 1
        split.LayoutOrder = 1
        split.Parent = settingsPage
        do
            local sl = Instance.new("UIListLayout", split)
            sl.FillDirection = Enum.FillDirection.Horizontal
            sl.Padding = UDim.new(0, 10)
            sl.SortOrder = Enum.SortOrder.LayoutOrder
            sl.VerticalAlignment = Enum.VerticalAlignment.Top
        end
        local function makeColumn(order)
            local col = Instance.new("Frame")
            col.Size = UDim2.new(0.5, -5, 0, 0)
            col.AutomaticSize = Enum.AutomaticSize.Y
            col.BackgroundTransparency = 1
            col.LayoutOrder = order
            col.Parent = split
            local cl = Instance.new("UIListLayout", col)
            cl.Padding = UDim.new(0, 10)
            cl.SortOrder = Enum.SortOrder.LayoutOrder
            return col
        end
        local colLeft, colRight = makeColumn(1), makeColumn(2)
        local cardApp, bodyApp = createCard(colLeft, "Appearance", 1)
        ui.transp = createSliderRow(bodyApp, "Transparency", 0, 1, 0.05, 2, function() return S.transp end, setTransparency, 2)
        createToggle(bodyApp, "Show User", 3, function() return S.showUser end, function(v) setShowUser(v); writeShowUserPref(v) end)
        createToggle(bodyApp, "Show FPS", 4, function() return S.showFps end, setShowFps)
        createToggle(bodyApp, "Show Ping", 5, function() return S.showPing end, setShowPing)

        -- Theme: recolours the open window by swapping every colour that equals an old Theme colour for the new one (colours that were tweened or set by a game page may stay).
        do
            local function sweepTheme(map)
                if not map or next(map) == nil or not gui then return end
                local key = Config.ThemeKey
                local function swap(inst, prop)
                    local okR, col = pcall(function() return inst[prop] end)
                    if okR and typeof(col) == "Color3" then
                        local n = map[key(col)]
                        if n then pcall(function() inst[prop] = n end) end
                    end
                end
                local count = 0
                for _, inst in ipairs(gui:GetDescendants()) do
                    if inst:IsA("GuiObject") then
                        swap(inst, "BackgroundColor3")
                        swap(inst, "BorderColor3")
                        if inst:IsA("TextLabel") or inst:IsA("TextButton") or inst:IsA("TextBox") then swap(inst, "TextColor3") end
                        if inst:IsA("TextBox") then swap(inst, "PlaceholderColor3") end
                        if inst:IsA("ImageLabel") or inst:IsA("ImageButton") then swap(inst, "ImageColor3") end
                        if inst:IsA("ScrollingFrame") then swap(inst, "ScrollBarImageColor3") end
                    elseif inst:IsA("UIStroke") then
                        swap(inst, "Color")
                    end
                    count = count + 1
                    if count % 400 == 0 then task.wait() end
                end
            end
            createDropdownRow(bodyApp, "Theme", 7,
                function() return Config.ThemeNames end,
                function() return Config.ThemeName end,
                function(name)
                    task.spawn(function()
                        local map = Config.ThemeSet(name)
                        sweepTheme(map)
                        notify("Theme", tostring(name))
                    end)
                end)
        end

        local cardKeys, bodyKeys = createCard(colLeft, "Keybinds", 2)
        ui.key = createKeybindRow(bodyKeys, "Toggle UI", function() return Config.ToggleKey end, function(k) Config.ToggleKey = k end, 1)

        local cardMisc, bodyMisc = createCard(colLeft, "Misc", 3)
        createToggle(bodyMisc, "Anti AFK", 1, function() return S.antiAfk end, setAntiAfk)

        local cardPerf, bodyPerf = createCard(colLeft, "Performance", 4)
        createToggle(bodyPerf, "Hide Players", 1, function() return S.hide end, setHide)
        createToggle(bodyPerf, "Reduce CPU Usage", 2, function() return S.cpu end, setCpu)
        ui.fps = createSliderRow(bodyPerf, "FPS Cap", 10, 240, 10, 0, function() return S.fps end, setFps, 3)

        local cardCfg, bodyCfg = createCard(colRight, "Config", 5)
        local nameBox = createInputRow(bodyCfg, "Config Name", "KyubiHub", "KyubiHub", 1)
        local selected
        local function currentName() local n = cleanName(nameBox.Text); return n ~= "" and n or "KyubiHub" end
        local function saveConfig(name, data)
            if not writefile then error("writefile is not available") end
            local text = HttpService:JSONEncode(data)
            ensureDir()
            local okF = pcall(writefile, folderPath(name), text)
            if not (okF and fileExists(folderPath(name))) then
                -- the folder write did not work on this executor: keep it as a flat file in the workspace root
                local okFlat, errFlat = pcall(writefile, flatPath(name), text)
                if not okFlat then error("could not write the config: " .. tostring(errFlat)) end
            end
            indexAdd(name)
            pcall(writefile, LAST_FILE, name)
        end
        local refreshList
        createButtonRow(bodyCfg, "Save Config", 2, function()
            local name = currentName()
            local okS, errS = pcall(saveConfig, name, collect())
            if not okS then notify("Config", "Save failed: " .. tostring(errS):sub(1, 90)) return end
            selected = name
            if refreshList then refreshList() end
            notify("Config", "Saved " .. name)
        end)
        refreshList = createDropdownRow(bodyCfg, "Select Config", 3,
            function() local l = listConfigs(); if #l == 0 then return { "No configs found" } end return l end,
            function() return selected or (#listConfigs() == 0 and "No configs found" or nil) end,
            function(n) if n ~= "No configs found" then selected = n end end)
        createButtonRow(bodyCfg, "Refresh Config List", 4, function() refreshList(); notify("Config", "Refreshed") end)
        createButtonRow(bodyCfg, "Load Selected Config", 5, function()
            if not selected then notify("Config", "No config selected") return end
            local okL, errL = pcall(function() applyData(readConfig(selected)) end)
            if not okL then notify("Config", "Load failed: " .. tostring(errL):sub(1, 90)) return end
            pcall(function() writefile(LAST_FILE, selected) end)
            notify("Config", "Loaded " .. selected)
        end)
        createButtonRow(bodyCfg, "Delete Selected Config", 6, function()
            if not selected then notify("Config", "No config selected") return end
            local removed = false
            for _, path in ipairs({ folderPath(selected), flatPath(selected) }) do
                if delfile and fileExists(path) and pcall(delfile, path) then removed = true end
            end
            indexRemove(selected)
            if not removed then notify("Config", "Could not delete the file for " .. selected .. " (removed from the list)") else notify("Config", "Deleted " .. selected) end
            selected = nil
            refreshList()
        end)
        local autoLoad = false
        pcall(function() autoLoad = fileExists(AUTO_FILE) or fileExists(OLD_AUTO) end)
        createToggle(bodyCfg, "Enable Auto Load", 7, function() return autoLoad end, function(v)
            autoLoad = v
            if v then
                pcall(writefile, AUTO_FILE, "1")
            elseif delfile then
                for _, f in ipairs({ AUTO_FILE, OLD_AUTO }) do pcall(function() if fileExists(f) then delfile(f) end end) end
            end
        end)
        local function loadLast()
            local okR, last = pcall(function()
                if fileExists(LAST_FILE) then return readfile(LAST_FILE) end
                if fileExists(OLD_LAST) then return readfile(OLD_LAST) end
            end)
            last = okR and last and cleanName(last) or nil
            if not last or last == "" then return false, "No last config" end
            applyData(readConfig(last))
            return true, last
        end
        createButtonRow(bodyCfg, "Load Last Config", 8, function()
            local okLL, okL, info = pcall(loadLast)
            if not okLL then notify("Config", "Load failed: " .. tostring(okL):sub(1, 90)) return end
            notify("Config", okL and ("Loaded " .. info) or info)
        end)
        createButtonRow(bodyCfg, "Export Config", 9, function()
            local text = HttpService:JSONEncode(collect())
            if setclipboard then setclipboard(text); notify("Config", "Exported to clipboard") else notify("Config", "No clipboard function in this executor") end
        end)
        local importBox = createInputRow(bodyCfg, "Import Config", "Paste exported...", "", 10)
        createButtonRow(bodyCfg, "Import Config", 11, function()
            local raw = importBox.Text
            if raw == "" then notify("Config", "Paste an exported config first") return end
            local okD, data = pcall(function() return HttpService:JSONDecode(raw) end)
            if not okD then notify("Config", "Invalid config") return end
            local okA, errA = pcall(applyData, data)
            if not okA then notify("Config", "Import failed: " .. tostring(errA):sub(1, 90)) return end
            local name = currentName()
            pcall(saveConfig, name, collect())
            selected = name
            refreshList()
            notify("Config", "Imported and loaded as " .. name)
        end)
        ui.cfgList = refreshList
        -- FPS / ping pills for the windows that have no top bar of their own: one small floating label pair at the top centre
        local statGui, statFps, statPing, statConn
        local function core_setStat(kind, on)
            if on and not statGui then
                statGui = Instance.new("ScreenGui")
                statGui.Name = "KyubiStatPills"
                statGui.ResetOnSpawn = false
                statGui.DisplayOrder = 50
                local holder = Instance.new("Frame")
                holder.Size = UDim2.fromOffset(0, 22)
                holder.AutomaticSize = Enum.AutomaticSize.X
                holder.AnchorPoint = Vector2.new(0.5, 0)
                holder.Position = UDim2.new(0.5, 0, 0, 6)
                holder.BackgroundTransparency = 1
                holder.Parent = statGui
                local hl = Instance.new("UIListLayout", holder)
                hl.FillDirection = Enum.FillDirection.Horizontal
                hl.Padding = UDim.new(0, 6)
                hl.SortOrder = Enum.SortOrder.LayoutOrder
                local function pill(text, order)
                    local l = Instance.new("TextLabel")
                    l.Size = UDim2.fromOffset(0, 22)
                    l.AutomaticSize = Enum.AutomaticSize.X
                    l.BackgroundColor3 = Color3.fromRGB(20, 20, 26)
                    l.BackgroundTransparency = 0.15
                    l.BorderSizePixel = 0
                    l.TextColor3 = Color3.fromRGB(235, 235, 240)
                    l.Font = Enum.Font.GothamBold
                    l.TextSize = 11
                    l.Text = text
                    l.LayoutOrder = order
                    l.Visible = false
                    Instance.new("UICorner", l).CornerRadius = UDim.new(0, 5)
                    local p = Instance.new("UIPadding", l)
                    p.PaddingLeft, p.PaddingRight = UDim.new(0, 8), UDim.new(0, 8)
                    l.Parent = holder
                    return l
                end
                statFps, statPing = pill("FPS: --", 1), pill("Ping: --", 2)
                pcall(function() statGui.Parent = guiParent() end)
                local frames, last = 0, os.clock()
                statConn = game:GetService("RunService").RenderStepped:Connect(function()
                    frames = frames + 1
                    local now = os.clock()
                    if now - last < 0.5 then return end
                    if statFps.Visible then statFps.Text = string.format("FPS: %d", math.floor(frames / (now - last) + 0.5)) end
                    if statPing.Visible then
                        local okP, ping = pcall(function() return game:GetService("Stats").Network.ServerStatsItem["Data Ping"]:GetValue() end)
                        if okP and type(ping) == "number" then statPing.Text = string.format("Ping: %d ms", math.floor(ping + 0.5)) end
                    end
                    frames, last = 0, now
                end)
            end
            if statGui then
                local p = kind == "fps" and statFps or statPing
                p.Visible = on and true or false
            end
        end
        -- removes the FPS/ping pills; called from the hub unload
        hub.settingsCleanup = function() if statConn then statConn:Disconnect() statConn = nil end if statGui then statGui:Destroy() statGui = nil end end

        if autoLoad then
            task.defer(function()
                pcall(loadLast)
                local pref = readShowUserPref() -- the remembered Show User choice wins over the auto-loaded config
                if pref ~= nil then setShowUser(pref); for _, refresh in pairs(ui) do pcall(refresh) end end
            end)
        end
    end)()
end
