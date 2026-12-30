-- The Home page.
return function(hub)
    local Config = hub.Config
    local Theme = hub.Theme
    local createPage = hub.createPage
    local createNavButton = hub.createNavButton
    local createCard = hub.createCard
    local createInfoRow = hub.createInfoRow

    createNavButton("Home", 1, "⌂")
    local homePage = createPage("Home")

    -- Home: the Hub card (version, status, game).
    ;(function()
        local card, body = createCard(homePage, "Kyubi Hub", 1)
        local versionRight = createInfoRow(body, "Version", string.format("%d.%03d", Config.Version.Tweaks // 100, Config.Version.Tweaks), 0)
        versionRight.TextColor3 = Theme.Accent
        local statusRight = createInfoRow(body, "Status", "Active", 1)
        statusRight.TextColor3 = Theme.Success
        local gameNames = { calamity = "Calamity" }
        -- A game the hub has its own pages for keeps its fixed name; anything else shows the real Roblox
        -- place name. If the early lookup timed out (Config.PlaceName nil) it is fetched again here in the
        -- background and the row updates when it returns; "Unknown" only if Roblox gives no name at all.
        local gameRight = createInfoRow(body, "Game", gameNames[Config.Game] or Config.PlaceName or "Detecting...", 2)
        gameRight.TextColor3 = Theme.Accent
        if not gameNames[Config.Game] and not Config.PlaceName then
            task.spawn(function()
                local okN, info = pcall(function() return game:GetService("MarketplaceService"):GetProductInfo(game.PlaceId) end)
                local nm = okN and type(info) == "table" and type(info.Name) == "string" and info.Name ~= "" and info.Name or nil
                Config.PlaceName = nm
                if gameRight and gameRight.Parent then gameRight.Text = nm or "Unknown" end
            end)
        end
    end)()
end
