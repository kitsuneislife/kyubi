-- Cards, rows, toggles and inputs of the current window.
return function(hub)
    local Config = hub.Config
    local Theme = hub.Theme
    local navContainer = hub.navContainer
    local pageContainer = hub.pageContainer
    local pages = hub.pages
    local navButtons = hub.navButtons
    local setPage = hub.setPage
    local navIconAsset = hub.navIconAsset

    local function createNavButton(name, order, icon)
        local btn = Instance.new("TextButton")
        btn.Name = name
        btn.Size = UDim2.new(1, 0, 0, 34)
        btn.BackgroundColor3 = Theme.Sidebar
        btn.BackgroundTransparency = 0
        btn.Text = name
        btn.TextColor3 = Theme.TextDim
        btn.Font = Enum.Font.GothamMedium
        btn.TextSize = 13
        btn.TextXAlignment = Enum.TextXAlignment.Left
        btn.AutoButtonColor = false
        btn.BorderSizePixel = 0
        btn.LayoutOrder = order
        btn.Visible = true
        btn.Parent = navContainer
        Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 7)
        local textPad = Instance.new("UIPadding", btn)
        textPad.PaddingLeft = UDim.new(0, 40)

        local asset = navIconAsset(name)
        if asset then
            local img = Instance.new("ImageLabel")
            img.Name = "Icon"
            img.AnchorPoint = Vector2.new(0, 0.5)
            img.Position = UDim2.new(0, -28, 0.5, 0) -- inside the 40 px padding: 12 px from the button's left edge
            img.Size = UDim2.fromOffset(18, 18)
            img.BackgroundTransparency = 1
            img.Image = asset
            img.ImageColor3 = Theme.Accent
            img.Parent = btn
        else
            local glyph = Instance.new("TextLabel")
            glyph.Name = "Icon"
            glyph.AnchorPoint = Vector2.new(0, 0.5)
            glyph.Position = UDim2.new(0, -28, 0.5, 0)
            glyph.Size = UDim2.fromOffset(18, 18)
            glyph.BackgroundTransparency = 1
            glyph.Text = icon or "•"
            glyph.TextColor3 = Theme.Accent
            glyph.Font = Enum.Font.GothamMedium
            glyph.TextSize = 14
            glyph.Parent = btn
        end

        local accent = Instance.new("Frame")
        accent.Name = "Accent"
        accent.Size = UDim2.fromOffset(3, 16)
        accent.Position = UDim2.fromOffset(-40, 9) -- the button's text padding is 40, so -40 is its real left edge
        accent.BackgroundColor3 = Theme.Accent
        accent.BorderSizePixel = 0
        accent.Visible = false
        accent.Parent = btn
        Instance.new("UICorner", accent).CornerRadius = UDim.new(0, 2)

        btn.MouseEnter:Connect(function()
            if hub.currentPage ~= name then
                btn.BackgroundColor3 = Theme.SurfaceHover
            end
        end)
        btn.MouseLeave:Connect(function()
            if hub.currentPage ~= name then
                btn.BackgroundColor3 = Theme.Sidebar
            end
        end)
        btn.MouseButton1Click:Connect(function()
            setPage(name)
        end)

        if Config.__navRegister then Config.__navRegister(btn, order) end
        navButtons[name] = btn
        return btn
    end

    local function createCard(parent, title, order)
        local card = Instance.new("Frame")
        card.Name = title
        card.Size = UDim2.new(1, 0, 0, 0)
        card.AutomaticSize = Enum.AutomaticSize.Y
        card.BackgroundColor3 = Theme.Card
        card.BorderSizePixel = 0
        card.LayoutOrder = order or 0
        card.Parent = parent
        Instance.new("UICorner", card).CornerRadius = UDim.new(0, 9)

        local stroke = Instance.new("UIStroke")
        stroke.Color = Theme.Border
        stroke.Thickness = 1
        stroke.Transparency = 0.7
        stroke.Parent = card

        local header = Instance.new("Frame")
        header.Name = "Header"
        header.Size = UDim2.new(1, 0, 0, 34)
        header.BackgroundTransparency = 1
        header.Parent = card

        local titleLabel = Instance.new("TextLabel")
        titleLabel.Size = UDim2.new(1, -24, 1, 0)
        titleLabel.Position = UDim2.fromOffset(14, 0)
        titleLabel.BackgroundTransparency = 1
        titleLabel.Text = title
        titleLabel.TextColor3 = Theme.Text
        titleLabel.Font = Enum.Font.GothamBold
        titleLabel.TextSize = 13
        titleLabel.TextXAlignment = Enum.TextXAlignment.Left
        titleLabel.Parent = header

        local body = Instance.new("Frame")
        body.Name = "Body"
        body.Position = UDim2.fromOffset(0, 34)
        body.Size = UDim2.new(1, 0, 0, 0)
        body.AutomaticSize = Enum.AutomaticSize.Y
        body.BackgroundTransparency = 1
        body.Parent = card

        local bodyPad = Instance.new("UIPadding", body)
        bodyPad.PaddingTop = UDim.new(0, 2)
        bodyPad.PaddingBottom = UDim.new(0, 12)
        bodyPad.PaddingLeft = UDim.new(0, 12)
        bodyPad.PaddingRight = UDim.new(0, 12)

        local bodyLayout = Instance.new("UIListLayout", body)
        bodyLayout.Padding = UDim.new(0, 6)
        bodyLayout.SortOrder = Enum.SortOrder.LayoutOrder

        return card, body
    end

    -- Two-column boxes (the Link Start / Fluffy look): the cards of every page are laid out in pairs, left and right. A card gets an optional 4th argument,
    -- a one-line description shown under its title. Turn off with getgenv().KyubiTwoColumn = false before running. The Home and Chess pages stay one column.
    do
        local baseCard = createCard
        local openRow = {}
        local noColumns = { Home = true }
        Config.__closeRow = function(p) openRow[p] = nil end
        local function rebalance(st)
            local cards = {}
            for i = 1, 2 do
                for _, c in ipairs(st.cols[i]:GetChildren()) do
                    if c:IsA("Frame") then cards[#cards + 1] = c end
                end
            end
            if #cards < 3 then return end
            for _, c in ipairs(cards) do
                if c.AbsoluteSize.Y <= 0 then return end
            end
            table.sort(cards, function(x, y) return x.LayoutOrder < y.LayoutOrder end)
            local h = { 0, 0 }
            for _, c in ipairs(cards) do
                local i = (h[1] <= h[2]) and 1 or 2
                c.Parent = st.cols[i]
                h[i] = h[i] + c.AbsoluteSize.Y + 10
            end
        end
        createCard = function(parent, title, order, desc)
            local card, body = baseCard(parent, title, order)
            if type(desc) == "string" and desc ~= "" then
                pcall(function()
                    local header, titleLabel
                    for _, c in ipairs(card:GetChildren()) do
                        if c:IsA("Frame") then header = c break end
                    end
                    titleLabel = header and header:FindFirstChildWhichIsA("TextLabel")
                    if header and titleLabel and body then
                        header.Size = UDim2.new(1, 0, 0, 48)
                        titleLabel.Size = UDim2.new(1, -24, 0, 26)
                        local d = Instance.new("TextLabel")
                        d.Size = UDim2.new(1, -24, 0, 16)
                        d.Position = UDim2.fromOffset(14, 26)
                        d.BackgroundTransparency = 1
                        d.Text = desc
                        d.TextColor3 = Theme.TextDim
                        d.Font = Enum.Font.Gotham
                        d.TextSize = 11
                        d.TextXAlignment = Enum.TextXAlignment.Left
                        d.TextTruncate = Enum.TextTruncate.AtEnd
                        d.Parent = header
                        body.Position = UDim2.fromOffset(0, 48)
                    end
                end)
            end
            -- Icon square + collapse arrow on every box header.
            pcall(function()
                local header
                for _, c in ipairs(card:GetChildren()) do
                    if c:IsA("Frame") then header = c break end
                end
                if not header or not body then return end
                local tall = header.AbsoluteSize.Y > 40 or header.Size.Y.Offset > 40
                local low = string.lower(tostring(title))
                local glyph = "\226\151\135"
                local keys = {
                    { "parry", "\226\155\168" }, { "shield", "\226\155\168" }, { "guard", "\226\155\168" }, { "block", "\226\155\168" }, { "defen", "\226\155\168" }, { "combat", "\226\151\134" }, { "attack", "\226\151\134" }, { "kill", "\226\151\134" }, { "aim", "\226\151\134" },
                    { "farm", "\226\134\187" }, { "auto", "\226\134\187" }, { "loop", "\226\134\187" },
                    { "esp", "\226\151\142" }, { "visual", "\226\151\142" }, { "view", "\226\151\142" }, { "camera", "\226\151\142" }, { "light", "\226\151\142" },
                    { "move", "\226\158\164" }, { "speed", "\226\158\164" }, { "fly", "\226\158\164" }, { "walk", "\226\158\164" }, { "teleport", "\226\158\164" },
                    { "player", "\226\151\136" }, { "character", "\226\151\136" }, { "self", "\226\151\136" },
                    { "boss", "\226\156\154" }, { "raid", "\226\156\154" }, { "dungeon", "\226\156\154" }, { "heal", "\226\156\154" },
                    { "setting", "\226\137\161" }, { "config", "\226\137\161" }, { "save", "\226\137\161" }, { "key", "\226\137\161" },
                    { "kyubi", "i" }, { "status", "i" }, { "info", "i" },
                }
                for _, kv in ipairs(keys) do
                    if string.find(low, kv[1], 1, true) then glyph = kv[2] break end
                end
                for _, c in ipairs(header:GetChildren()) do
                    if c:IsA("TextLabel") and c.Position.X.Offset == 14 then
                        c.Position = UDim2.fromOffset(46, c.Position.Y.Offset)
                        c.Size = UDim2.new(1, -78, c.Size.Y.Scale, c.Size.Y.Offset)
                    end
                end
                local div = Instance.new("Frame")
                div.Name = "HeaderLine"
                div.Size = UDim2.new(1, -24, 0, 1)
                div.Position = UDim2.new(0, 12, 1, -1)
                div.BackgroundColor3 = Theme.Border
                div.BackgroundTransparency = 0.65
                div.BorderSizePixel = 0
                div.Parent = header
                local sq = Instance.new("Frame")
                sq.Name = "IconSquare"
                sq.Size = UDim2.fromOffset(24, 24)
                sq.Position = UDim2.fromOffset(12, tall and 2 or 5)
                sq.BackgroundColor3 = Theme.Accent
                sq.BackgroundTransparency = 0.84
                sq.BorderSizePixel = 0
                sq.Parent = header
                Instance.new("UICorner", sq).CornerRadius = UDim.new(0, 7)
                local sqs = Instance.new("UIStroke")
                sqs.Color = Theme.Accent
                sqs.Transparency = 0.6
                sqs.Thickness = 1
                sqs.Parent = sq
                local iconKeys = { ["\226\151\134"] = "Combat", ["\226\134\187"] = "Auto", ["\226\151\142"] = "ESP", ["\226\158\164"] = "Movement",
                    ["\226\151\136"] = "Player", ["\226\156\154"] = "Blade", ["\226\137\161"] = "Settings", ["\226\151\135"] = "Client", ["\226\155\168"] = "Shield" }
                local special = {
                    { "kyubi hub", "Home" }, { "home", "Home" }, { "status", "Bolt" }, { "movement", "Movement" }, { "combat", "Combat" },
                    { "lighting", "Bulb" }, { "coordinates", nil, "XYZ" }, { "visual", "Visual" }, { "crosshair", "Crosshair" },
                    { "meteor", "Meteor" }, { "farm ores", "Pickaxe" }, { "ore types", "Pickaxe" }, { "cow", "Meat" }, { "reroll", "Dice" },
                    { "auto eat", "Drumstick" }, { "coin", "Farm" }, { "collect", "Farm" }, { "auto buy", "Farm" }, { "when done", "Gear" },
                    { "aim", "Gun", nil, true }, { "sheriff", "Gun" }, { "murderer", "Combat" }, { "fling", "Fling" },
                    { "quest", "Barn" }, { "farm", "Barn" }, { "auto mode", "Saiyan" }, { "rank up", "Player" }, { "mentor", "Sage" },
                    { "boss", "Monster" }, { "dungeon", "Kunai" }, { "sub-ability", "Scroll2" }, { "sub ability", "Scroll2" }, { "scroll", "Scroll" },
                    { "spinner", "Dice" }, { "discord", "Chat" }, { "teleport", nil, "TP" }, { "appearance", "Shirt" }, { "misc", "Box" }, { "performance", "Pc" },
                }
                local sp, spText
                if not string.find(low, "leveler", 1, true) and not string.find(low, "parry", 1, true) then
                    for _, e in ipairs(special) do
                        if (e[4] and low == e[1]) or (not e[4] and string.find(low, e[1], 1, true)) then sp = e break end
                    end
                end
                local asset = nil
                local ruleKey
                for _, e in ipairs(Config.CardIconRules or {}) do
                    if string.find(low, e[1], 1, true) then ruleKey = e[2] break end
                end
                local ruleAsset = ruleKey and navIconAsset(ruleKey) or nil
                if ruleAsset then sp = nil end
                if ruleAsset then
                    asset = ruleAsset
                elseif sp then
                    if sp[2] then asset = navIconAsset(sp[2]) end
                    spText = sp[3]
                else
                    asset = iconKeys[glyph] and navIconAsset(iconKeys[glyph]) or nil
                end
                if asset then
                    local img = Instance.new("ImageLabel")
                    img.AnchorPoint = Vector2.new(0.5, 0.5)
                    img.Position = UDim2.fromScale(0.5, 0.5)
                    img.Size = UDim2.fromOffset(16, 16)
                    img.BackgroundTransparency = 1
                    img.Image = asset
                    img.ImageColor3 = Theme.Accent
                    img.Parent = sq
                else
                    local g = Instance.new("TextLabel")
                    g.Size = UDim2.fromScale(1, 1)
                    g.BackgroundTransparency = 1
                    g.Text = spText or ((glyph == "i") and "\240\159\165\154" or glyph)
                    g.TextColor3 = Theme.Accent
                    g.Font = Enum.Font.GothamBold
                    g.TextSize = spText and 10 or ((glyph == "i") and 14 or 13)
                    g.Parent = sq
                end
                local arrow = Instance.new("TextLabel")
                arrow.Name = "Arrow"
                arrow.AnchorPoint = Vector2.new(1, 0)
                arrow.Position = UDim2.new(1, -12, 0, tall and 5 or 10)
                arrow.Size = UDim2.fromOffset(14, 14)
                arrow.BackgroundTransparency = 1
                arrow.Text = "v"
                arrow.TextColor3 = Theme.TextDim
                arrow.Font = Enum.Font.GothamBold
                arrow.TextSize = 11
                arrow.Parent = header
                local hit = Instance.new("TextButton")
                hit.Name = "Collapse"
                hit.Size = UDim2.fromScale(1, 1)
                hit.BackgroundTransparency = 1
                hit.Text = ""
                hit.AutoButtonColor = false
                hit.Parent = header
                local collapsed = false
                hit.MouseButton1Click:Connect(function()
                    collapsed = not collapsed
                    arrow.Text = collapsed and ">" or "v"
                    body.Visible = not collapsed
                    body.AutomaticSize = collapsed and Enum.AutomaticSize.None or Enum.AutomaticSize.Y
                    if collapsed then body.Size = UDim2.new(1, 0, 0, 0) end
                end)
            end)
            pcall(function()
                if getgenv().KyubiTwoColumn == false then return end
                if not parent or pages[parent.Name] ~= parent or noColumns[parent.Name] then return end
                local st = openRow[parent]
                if not (st and st.row.Parent == parent) then
                    local row = Instance.new("Frame")
                    row.Name = "Row"
                    row.Size = UDim2.new(1, 0, 0, 0)
                    row.AutomaticSize = Enum.AutomaticSize.Y
                    row.BackgroundTransparency = 1
                    row.BorderSizePixel = 0
                    row.LayoutOrder = order or 0
                    local rl = Instance.new("UIListLayout")
                    rl.FillDirection = Enum.FillDirection.Horizontal
                    rl.Padding = UDim.new(0, 10)
                    rl.SortOrder = Enum.SortOrder.LayoutOrder
                    rl.VerticalAlignment = Enum.VerticalAlignment.Top
                    rl.Parent = row
                    local cols = {}
                    for i = 1, 2 do
                        local col = Instance.new("Frame")
                        col.Name = "Col" .. i
                        col.Size = UDim2.new(0.5, -5, 0, 0)
                        col.AutomaticSize = Enum.AutomaticSize.Y
                        col.BackgroundTransparency = 1
                        col.BorderSizePixel = 0
                        col.LayoutOrder = i
                        local cl = Instance.new("UIListLayout")
                        cl.Padding = UDim.new(0, 10)
                        cl.SortOrder = Enum.SortOrder.LayoutOrder
                        cl.Parent = col
                        col.Parent = row
                        cols[i] = col
                    end
                    row.Parent = parent
                    st = { row = row, cols = cols, n = 0, min = order or 0 }
                    openRow[parent] = st
                    local mine = st
                    task.spawn(function()
                        for _ = 1, 400 do
                            task.wait(0.5)
                            if not mine.row.Parent then return end
                            if mine.row.AbsoluteSize.Y > 0 then
                                task.wait(0.4)
                                pcall(rebalance, mine)
                                task.wait(2.5)
                                pcall(rebalance, mine)
                                return
                            end
                        end
                    end)
                end
                st.n = st.n + 1
                if order and order < st.min then st.min = order st.row.LayoutOrder = order end
                card.Size = UDim2.new(1, 0, 0, 0)
                card.LayoutOrder = (order or 0) * 100 + st.n
                card.Parent = st.cols[(st.n % 2 == 1) and 1 or 2]
            end)
            return card, body
        end
    end

    -- Blox Fruits-style ON/OFF switch (gold slider with a white knob). It sits on top of the old ON/OFF pill: the pill is hidden while its text is ON or OFF and stays visible for PREMIUM / GATED.
    hub.switchLook = function(status)
        pcall(function()
            local track = Instance.new("Frame")
            track.Name = "Switch"
            track.AnchorPoint = Vector2.new(1, 0.5)
            track.Position = UDim2.new(1, 0, 0.5, 0)
            track.Size = UDim2.fromOffset(38, 20)
            track.BorderSizePixel = 0
            track.Visible = false
            track.ZIndex = status.ZIndex + 1
            track.Parent = status
            Instance.new("UICorner", track).CornerRadius = UDim.new(1, 0)
            local knob = Instance.new("Frame")
            knob.Size = UDim2.fromOffset(14, 14)
            knob.AnchorPoint = Vector2.new(0, 0.5)
            knob.BackgroundColor3 = Color3.new(1, 1, 1)
            knob.BorderSizePixel = 0
            knob.ZIndex = track.ZIndex + 1
            knob.Parent = track
            Instance.new("UICorner", knob).CornerRadius = UDim.new(1, 0)
            local function sync()
                local txt = status.Text
                if txt == "ON" or txt == "OFF" then
                    status.BackgroundTransparency = 1
                    status.TextTransparency = 1
                    track.Visible = true
                    track.BackgroundColor3 = status.BackgroundColor3
                    knob.Position = txt == "ON" and UDim2.new(1, -17, 0.5, 0) or UDim2.new(0, 3, 0.5, 0)
                else
                    track.Visible = false
                    status.BackgroundTransparency = 0
                    status.TextTransparency = 0
                end
            end
            status:GetPropertyChangedSignal("Text"):Connect(sync)
            status:GetPropertyChangedSignal("BackgroundColor3"):Connect(sync)
            sync()
        end)
    end

    local function createToggle(parent, label, order, getState, setState, desc, labelColor)
        local row = Instance.new("TextButton")
        row.Name = label
        row.Size = UDim2.new(1, 0, 0, desc and 52 or 36)
        row.BackgroundColor3 = Theme.Surface
        row.BackgroundTransparency = 0.15
        row.Text = ""
        row.AutoButtonColor = false
        row.BorderSizePixel = 0
        row.LayoutOrder = order or 0
        row.Parent = parent
        Instance.new("UICorner", row).CornerRadius = UDim.new(0, 7)

        local rowStroke = Instance.new("UIStroke")
        rowStroke.Color = Theme.BorderSoft
        rowStroke.Thickness = 1
        rowStroke.Transparency = 0.6
        rowStroke.Parent = row

        local nameLabel = Instance.new("TextLabel")
        nameLabel.Size = UDim2.new(1, -80, 1, 0)
        nameLabel.Position = UDim2.fromOffset(12, 0)
        nameLabel.BackgroundTransparency = 1
        nameLabel.Text = label
        nameLabel.TextColor3 = labelColor or Theme.Text
        nameLabel.Font = Enum.Font.GothamMedium
        nameLabel.TextSize = 12
        nameLabel.TextXAlignment = Enum.TextXAlignment.Left
        nameLabel.TextWrapped = true
        nameLabel.Parent = row
        if desc then
            nameLabel.Size = UDim2.new(1, -80, 0, 20)
            nameLabel.Position = UDim2.fromOffset(12, 7)
            local descLabel = Instance.new("TextLabel")
            descLabel.Size = UDim2.new(1, -80, 0, 18)
            descLabel.Position = UDim2.fromOffset(12, 27)
            descLabel.BackgroundTransparency = 1
            descLabel.Text = desc
            descLabel.TextColor3 = Theme.TextDim
            descLabel.Font = Enum.Font.Gotham
            descLabel.TextSize = 10
            descLabel.TextXAlignment = Enum.TextXAlignment.Left
            descLabel.TextWrapped = true
            descLabel.Parent = row
        end

        local status = Instance.new("TextLabel")
        status.Name = "Status"
        status.Size = UDim2.fromOffset(56, 22)
        status.Position = UDim2.new(1, -66, 0.5, -11)
        status.BackgroundColor3 = Theme.Off
        status.Text = "OFF"
        status.TextColor3 = Theme.TextDim
        status.Font = Enum.Font.GothamBold
        status.TextSize = 10
        status.BorderSizePixel = 0
        status.Parent = row
        Instance.new("UICorner", status).CornerRadius = UDim.new(0, 5)
        hub.switchLook(status)

        local function render()
            local on = getState()
            nameLabel.TextColor3 = labelColor or Theme.Text
            if on then
                status.Text = "ON"
                status.BackgroundColor3 = Theme.On
                status.TextColor3 = Color3.fromRGB(255, 255, 255)
            else
                status.Text = "OFF"
                status.BackgroundColor3 = Theme.Off
                status.TextColor3 = Theme.TextDim
            end
        end

        row.MouseButton1Click:Connect(function()
            local newVal = not getState()
            setState(newVal)
            render()
        end)
        row.MouseEnter:Connect(function()
            row.BackgroundColor3 = Theme.SurfaceHover
        end)
        row.MouseLeave:Connect(function()
            row.BackgroundColor3 = Theme.Surface
        end)

        task.spawn(function()
            while row.Parent and hub.Alive do
                render()
                task.wait(0.5)
            end
        end)

        render()
        return render, getState
    end

    local function createInfoRow(parent, label, value, order)
        local row = Instance.new("Frame")
        row.Size = UDim2.new(1, 0, 0, 28)
        row.BackgroundTransparency = 1
        row.LayoutOrder = order or 0
        row.Parent = parent

        local left = Instance.new("TextLabel")
        left.Size = UDim2.new(0.45, 0, 1, 0)
        left.BackgroundTransparency = 1
        left.Text = label
        left.TextColor3 = Theme.TextDim
        left.Font = Enum.Font.Gotham
        left.TextSize = 12
        left.TextXAlignment = Enum.TextXAlignment.Left
        left.Name = "Label"
        left.Parent = row

        local right = Instance.new("TextLabel")
        right.Name = "Value"
        right.Size = UDim2.new(0.55, 0, 1, 0)
        right.Position = UDim2.new(0.45, 0, 0, 0)
        right.BackgroundTransparency = 1
        right.Text = value
        right.TextColor3 = Theme.Text
        right.Font = Enum.Font.GothamMedium
        right.TextSize = 12
        right.TextXAlignment = Enum.TextXAlignment.Right
        right.Parent = row

        return right
    end

    local function createValueRow(parent, label, getValue, setValue, step, minV, maxV, order)
        local row = Instance.new("Frame")
        row.Size = UDim2.new(1, 0, 0, 36)
        row.BackgroundColor3 = Theme.Surface
        row.BackgroundTransparency = 0.15
        row.BorderSizePixel = 0
        row.LayoutOrder = order or 0
        row.Parent = parent
        Instance.new("UICorner", row).CornerRadius = UDim.new(0, 7)

        local stroke = Instance.new("UIStroke")
        stroke.Color = Theme.BorderSoft
        stroke.Thickness = 1
        stroke.Transparency = 0.6
        stroke.Parent = row

        local nameLabel = Instance.new("TextLabel")
        nameLabel.Size = UDim2.new(1, -140, 1, 0)
        nameLabel.Position = UDim2.fromOffset(12, 0)
        nameLabel.BackgroundTransparency = 1
        nameLabel.Text = label
        nameLabel.TextColor3 = Theme.Text
        nameLabel.Font = Enum.Font.GothamMedium
        nameLabel.TextSize = 12
        nameLabel.TextXAlignment = Enum.TextXAlignment.Left
        nameLabel.Parent = row

        local function formatVal(v)
            if math.abs(v - math.floor(v + 0.0001)) < 0.001 then
                return tostring(math.floor(v + 0.0001))
            end
            return ((string.format("%.2f", v):gsub("0+$", ""):gsub("%.$", "")))
        end

        local valBox = Instance.new("TextBox")
        valBox.Size = UDim2.fromOffset(52, 22)
        valBox.Position = UDim2.new(1, -118, 0.5, -11)
        valBox.BackgroundColor3 = Theme.Off
        valBox.Text = formatVal(getValue())
        valBox.TextColor3 = Theme.Accent
        valBox.Font = Enum.Font.GothamBold
        valBox.TextSize = 12
        valBox.ClearTextOnFocus = false
        valBox.BorderSizePixel = 0
        valBox.Parent = row
        Instance.new("UICorner", valBox).CornerRadius = UDim.new(0, 5)

        local function commit(raw)
            local n = tonumber(raw)
            if not n then
                valBox.Text = formatVal(getValue())
                return
            end
            if n < minV then n = minV end
            if n > maxV then n = maxV end
            if step >= 1 then
                n = math.floor(n + 0.5)
            end
            setValue(n)
            valBox.Text = formatVal(n)
        end

        valBox.FocusLost:Connect(function(enter)
            commit(valBox.Text)
        end)

        local function makeBtn(text, xOff, delta)
            local b = Instance.new("TextButton")
            b.Size = UDim2.fromOffset(26, 22)
            b.Position = UDim2.new(1, xOff, 0.5, -11)
            b.BackgroundColor3 = Theme.Off
            b.Text = text
            b.TextColor3 = Theme.Text
            b.Font = Enum.Font.GothamBold
            b.TextSize = 14
            b.AutoButtonColor = false
            b.BorderSizePixel = 0
            b.Parent = row
            Instance.new("UICorner", b).CornerRadius = UDim.new(0, 5)
            b.MouseButton1Click:Connect(function()
                local v = getValue() + delta
                if v < minV then v = minV end
                if v > maxV then v = maxV end
                setValue(v)
                valBox.Text = formatVal(v)
            end)
            return b
        end

        makeBtn("−", -80, -step)
        makeBtn("+", -48, step)

        return valBox
    end

    -- Config registry: every on/off switch and number row built by createToggle / createValueRow is recorded under "<page>|<label>", so a saved config can hold
    -- every feature (Money Grind, ESP, farms, ...) and not just the Settings page. Saved by collect() and applied by applyData() in the Settings page.
    do
        local registry, perKey = {}, {}
        hub.cfgReg = registry
        local function pageOf(parent)
            local p = parent
            while p and p.Parent do
                if p.Parent == pageContainer then return p.Name end
                p = p.Parent
            end
            return "?"
        end
        local function register(parent, label, entry)
            local key = pageOf(parent) .. "|" .. tostring(label)
            perKey[key] = (perKey[key] or 0) + 1
            if perKey[key] > 1 then key = key .. "#" .. perKey[key] end
            registry[key] = entry
        end
        local origToggle, origValue = createToggle, createValueRow
        createToggle = function(parent, label, order, getState, setState, desc, labelColor)
            register(parent, label, { kind = "bool", get = getState, set = setState })
            return origToggle(parent, label, order, getState, setState, desc, labelColor)
        end
        createValueRow = function(parent, label, getValue, setValue, step, minV, maxV, order)
            register(parent, label, { kind = "num", get = getValue, set = setValue, min = minV, max = maxV })
            return origValue(parent, label, getValue, setValue, step, minV, maxV, order)
        end
    end

    hub.createNavButton = createNavButton
    hub.createCard = createCard
    hub.createToggle = createToggle
    hub.createInfoRow = createInfoRow
    hub.createValueRow = createValueRow
end
