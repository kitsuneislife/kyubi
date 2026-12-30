-- The current window: frame, sidebar, pages. Deleted with src/legacy-ui once the new UI is wired.
return function(hub)
    local Config = hub.Config
    local Theme = hub.Theme
    local guiParent = hub.guiParent

    -- ===================== GUI SETUP =====================
    local gui = Instance.new("ScreenGui")
    gui.Name = "KyubiHub"
    gui.ResetOnSpawn = false
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    gui.Parent = guiParent()

    local main = Instance.new("Frame")
    main.Name = "Main"
    main.Visible = false -- shown after game detection below, so the hub window never flashes first
    main.Size = UDim2.fromOffset(720, 480)
    main.Position = UDim2.fromOffset(80, 80)
    main.BackgroundColor3 = Theme.Background
    main.BorderSizePixel = 0
    main.ClipsDescendants = true
    main.Parent = gui
    Instance.new("UICorner", main).CornerRadius = UDim.new(0, 12)

    do
    local mainStroke = Instance.new("UIStroke")
    mainStroke.Color = Theme.Border
    mainStroke.Thickness = 1
    mainStroke.Transparency = 0.3
    mainStroke.Parent = main
    end

    local sidebar = Instance.new("Frame")
    sidebar.Name = "Sidebar"
    sidebar.Size = UDim2.new(0, 180, 1, 0)
    sidebar.BackgroundColor3 = Theme.Sidebar
    sidebar.BorderSizePixel = 0
    sidebar.Parent = main

    do
    local sideStroke = Instance.new("UIStroke")
    sideStroke.Color = Theme.BorderSoft
    sideStroke.Thickness = 1
    sideStroke.Transparency = 0.5
    sideStroke.Parent = sidebar
    end

    local logoFrame = Instance.new("Frame")
    logoFrame.Size = UDim2.new(1, 0, 0, 56)
    logoFrame.BackgroundTransparency = 1
    logoFrame.Parent = sidebar

    do
    local logoEgg = Instance.new("TextLabel")
    logoEgg.Size = UDim2.fromOffset(32, 32)
    logoEgg.Position = UDim2.fromOffset(12, 12)
    logoEgg.BackgroundTransparency = 1
    logoEgg.Text = "🥚"
    logoEgg.TextSize = 24
    logoEgg.Font = Enum.Font.GothamBold
    logoEgg.TextXAlignment = Enum.TextXAlignment.Center
    logoEgg.Parent = logoFrame

    local logoTitle = Instance.new("TextLabel")
    logoTitle.Size = UDim2.new(1, -52, 0, 22)
    logoTitle.Position = UDim2.fromOffset(48, 10)
    logoTitle.BackgroundTransparency = 1
    logoTitle.Text = "KYUBI"
    logoTitle.TextColor3 = Theme.Text
    logoTitle.Font = Enum.Font.GothamBold
    logoTitle.TextSize = 16
    logoTitle.TextXAlignment = Enum.TextXAlignment.Left
    logoTitle.Parent = logoFrame

    local logoSub = Instance.new("TextLabel")
    logoSub.Size = UDim2.new(1, -52, 0, 14)
    logoSub.Position = UDim2.fromOffset(48, 30)
    logoSub.BackgroundTransparency = 1
    logoSub.Text = "HUB"
    logoSub.TextColor3 = Theme.Accent
    logoSub.Font = Enum.Font.GothamMedium
    logoSub.TextSize = 11
    logoSub.TextXAlignment = Enum.TextXAlignment.Left
    logoSub.Parent = logoFrame
    end

    local navContainer = Instance.new("ScrollingFrame")
    navContainer.Name = "Nav"
    navContainer.Position = UDim2.fromOffset(0, 60)
    navContainer.Size = UDim2.new(1, 0, 1, -70)
    navContainer.BackgroundTransparency = 1
    navContainer.BorderSizePixel = 0
    navContainer.ScrollBarThickness = 2
    navContainer.ScrollBarImageColor3 = Theme.Accent
    navContainer.CanvasSize = UDim2.new()
    navContainer.AutomaticCanvasSize = Enum.AutomaticSize.Y
    navContainer.Parent = sidebar

    do
    local navLayout = Instance.new("UIListLayout", navContainer)
    navLayout.Padding = UDim.new(0, 2)
    navLayout.SortOrder = Enum.SortOrder.LayoutOrder

    local navPad = Instance.new("UIPadding", navContainer)
    navPad.PaddingTop = UDim.new(0, 4)
    navPad.PaddingLeft = UDim.new(0, 8)
    navPad.PaddingRight = UDim.new(0, 8)
    navPad.PaddingBottom = UDim.new(0, 8)

    -- Sidebar sections ("Main" / "Other"): collapsible headers. Pages with order >= 90 (Settings) go
    -- under Other, everything else under Main. Hidden pages stay hidden when a section is reopened.
    local navSecs = {}
    local function navSection(key, label, order)
        local s = { items = {}, collapsed = false }
        local hdr = Instance.new("TextButton")
        hdr.Name = "Section_" .. key
        hdr.Size = UDim2.new(1, 0, 0, 24)
        hdr.BackgroundTransparency = 1
        hdr.AutoButtonColor = false
        hdr.BorderSizePixel = 0
        hdr.Text = label
        hdr.TextColor3 = Theme.TextDim
        hdr.Font = Enum.Font.GothamMedium
        hdr.TextSize = 11
        hdr.TextXAlignment = Enum.TextXAlignment.Left
        hdr.LayoutOrder = order
        hdr.Parent = navContainer
        local hp = Instance.new("UIPadding", hdr)
        hp.PaddingLeft = UDim.new(0, 6)
        hp.PaddingRight = UDim.new(0, 6)
        local arrow = Instance.new("TextLabel")
        arrow.AnchorPoint = Vector2.new(1, 0.5)
        arrow.Position = UDim2.new(1, 0, 0.5, 0)
        arrow.Size = UDim2.fromOffset(14, 14)
        arrow.BackgroundTransparency = 1
        arrow.Text = "v"
        arrow.TextColor3 = Theme.TextDim
        arrow.Font = Enum.Font.GothamBold
        arrow.TextSize = 11
        arrow.Parent = hdr
        hdr.MouseButton1Click:Connect(function()
            s.collapsed = not s.collapsed
            arrow.Text = s.collapsed and ">" or "v"
            for _, b in ipairs(s.items) do
                if s.collapsed then
                    b:SetAttribute("KyubiWasVisible", b.Visible)
                    b.Visible = false
                else
                    b.Visible = b:GetAttribute("KyubiWasVisible") ~= false
                end
            end
        end)
        navSecs[key] = s
    end
    navSection("main", "Main", 0)
    navSection("other", "Other", 90)
    Config.__navRegister = function(btn, order)
        local s = (order or 0) >= 90 and navSecs.other or navSecs.main
        s.items[#s.items + 1] = btn
        if s.collapsed then
            btn:SetAttribute("KyubiWasVisible", btn.Visible)
            btn.Visible = false
        end
    end
    end

    local content = Instance.new("Frame")
    content.Name = "Content"
    content.Position = UDim2.fromOffset(180, 0)
    content.Size = UDim2.new(1, -180, 1, 0)
    content.BackgroundColor3 = Theme.Background
    content.BorderSizePixel = 0
    content.Parent = main

    local topBar = Instance.new("Frame")
    topBar.Name = "TopBar"
    topBar.Size = UDim2.new(1, 0, 0, 48)
    topBar.BackgroundColor3 = Theme.Sidebar
    topBar.BorderSizePixel = 0
    topBar.Parent = content

    do
    local topStroke = Instance.new("UIStroke")
    topStroke.Color = Theme.BorderSoft
    topStroke.Thickness = 1
    topStroke.Transparency = 0.5
    topStroke.Parent = topBar
    end

    -- Round every panel of the main window: Roblox does not clip children to a rounded parent, so the sidebar, content and top bar are rounded themselves and
    -- four thin strips (ZIndex 0, under the real controls) square off the inner seams.
    Instance.new("UICorner", sidebar).CornerRadius = UDim.new(0, 12)
    Instance.new("UICorner", content).CornerRadius = UDim.new(0, 12)
    Instance.new("UICorner", topBar).CornerRadius = UDim.new(0, 12)
    do
        local function seam(name, parent, color, size, pos)
            local f = Instance.new("Frame")
            f.Name = name
            f.Size = size
            f.Position = pos
            f.BackgroundColor3 = color
            f.BorderSizePixel = 0
            f.ZIndex = 0
            f.Parent = parent
        end
        seam("SeamSidebar", sidebar, Theme.Sidebar, UDim2.new(0, 12, 1, 0), UDim2.new(1, -12, 0, 0))
        seam("SeamTopLeft", topBar, Theme.Sidebar, UDim2.new(0, 12, 1, 0), UDim2.new(0, 0, 0, 0))
        seam("SeamTopBottom", topBar, Theme.Sidebar, UDim2.new(1, 0, 0, 12), UDim2.new(0, 0, 1, -12))
        seam("SeamContentLeft", content, Theme.Background, UDim2.new(0, 12, 1, -48), UDim2.fromOffset(0, 48))
    end

    local pageTitle = Instance.new("TextLabel")
    pageTitle.Name = "PageTitle"
    pageTitle.Size = UDim2.new(0.6, 0, 1, 0)
    pageTitle.Position = UDim2.fromOffset(18, 0)
    pageTitle.BackgroundTransparency = 1
    pageTitle.Text = "Home"
    pageTitle.TextColor3 = Theme.Text
    pageTitle.Font = Enum.Font.GothamBold
    pageTitle.TextSize = 15
    pageTitle.TextXAlignment = Enum.TextXAlignment.Left
    pageTitle.Parent = topBar

    do
    local hideHint = Instance.new("TextLabel")
    hideHint.Size = UDim2.fromOffset(140, 48)
    hideHint.Position = UDim2.new(1, -214, 0, 0) -- clear of the minimize and close buttons
    hideHint.BackgroundTransparency = 1
    hideHint.Text = "RShift/Insert hide"
    hideHint.TextColor3 = Theme.TextMuted
    hideHint.Font = Enum.Font.Gotham
    hideHint.TextSize = 11
    hideHint.TextXAlignment = Enum.TextXAlignment.Right
    hideHint.Parent = topBar
    end

    local pageContainer = Instance.new("Frame")
    pageContainer.Name = "Pages"
    pageContainer.Position = UDim2.fromOffset(0, 48)
    pageContainer.Size = UDim2.new(1, 0, 1, -48)
    pageContainer.BackgroundTransparency = 1
    pageContainer.ClipsDescendants = true
    pageContainer.Parent = content

    local pages = {}
    hub.currentPage = nil
    local navButtons = {}

    main.Visible = true

    local function setPage(name)
        if hub.currentPage == name then return end
        for id, page in pairs(pages) do
            page.Visible = (id == name)
        end
        for id, btn in pairs(navButtons) do
            local selected = (id == name)
            btn.BackgroundColor3 = selected and Theme.Selected or Theme.Sidebar
            btn.TextColor3 = selected and Theme.Text or Theme.TextDim
            local accent = btn:FindFirstChild("Accent")
            if accent then accent.Visible = selected end
        end
        pageTitle.Text = (navButtons[name] and name:sub(1, 3) == "LS ") and navButtons[name].Text or name
        hub.currentPage = name
    end

    local function createPage(name)
        local page = Instance.new("ScrollingFrame")
        page.Name = name
        page.Size = UDim2.fromScale(1, 1)
        page.BackgroundTransparency = 1
        page.BorderSizePixel = 0
        page.ScrollBarThickness = 3
        page.ScrollBarImageColor3 = Theme.Accent
        page.CanvasSize = UDim2.new()
        page.AutomaticCanvasSize = Enum.AutomaticSize.Y
        page.Visible = false
        page.Parent = pageContainer

        local pad = Instance.new("UIPadding", page)
        pad.PaddingTop = UDim.new(0, 14)
        pad.PaddingBottom = UDim.new(0, 16)
        pad.PaddingLeft = UDim.new(0, 16)
        pad.PaddingRight = UDim.new(0, 16)

        local layout = Instance.new("UIListLayout", page)
        layout.Padding = UDim.new(0, 10)
        layout.SortOrder = Enum.SortOrder.LayoutOrder

        pages[name] = page
        return page
    end

    hub.gui = gui
    hub.main = main
    hub.sidebar = sidebar
    hub.logoFrame = logoFrame
    hub.navContainer = navContainer
    hub.content = content
    hub.topBar = topBar
    hub.pageContainer = pageContainer
    hub.pages = pages
    hub.navButtons = navButtons
    hub.setPage = setPage
    hub.createPage = createPage
end
