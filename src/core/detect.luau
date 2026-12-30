-- Finds out which game is running and sets Config.Game.
return function(hub)
    local Workspace = game:GetService("Workspace")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local print = hub.print
    local Config = hub.Config
    local LocalPlayer = hub.LocalPlayer

    -- Tweak 467: the game is detected here, before the game-specific code below, so code for another game is never started.
    Config.Games = {
        {
            key = "calamity", name = "Calamity",
            placeIds = { 92364864530407, 106602008843053, 113191753203169 }, -- Game, Ranked and Menu places, FROM the attached Calamity script's SUPPORTED_PLACES; not checked in game
            gameIds = { 10771959469 }, -- FROM the same script's own GameId check; not checked in game
            names = { "calamity" },
            nameContains = "calamity", -- ASSUMPTION: the place title contains this; not checked
            replicatedPaths = { "Networking/Networker", "Titan/Config" }, -- fingerprint (used when the ids above do not match): the ReplicatedStorage modules the Calamity script says it reads (ReplicatedStorage.Networking.Networker, ReplicatedStorage.Titan.Config). getgenv().KyubiGame = "calamity" forces it
        },
    }

    local function listHas(list, value)
        if type(list) ~= "table" then return false end
        for _, v in ipairs(list) do
            if v == value then return true end
        end
        return false
    end

    -- pure: returns the entry and how it matched ("GameId", "PlaceId" or "name"), or nil
    local function findGameEntry(games, placeId, gameId, placeName)
        for _, g in ipairs(games) do
            if listHas(g.gameIds, gameId) then return g, "GameId" end
        end
        for _, g in ipairs(games) do
            if listHas(g.placeIds, placeId) then return g, "PlaceId" end
        end
        if type(placeName) == "string" then
            local lname = placeName:lower():match("^%s*(.-)%s*$")
            for _, g in ipairs(games) do
                if listHas(g.names, lname) then return g, "name" end
            end
            -- lowest priority: a loose "the place name contains this word" match
            for _, g in ipairs(games) do
                if type(g.nameContains) == "string" and g.nameContains ~= "" and lname:find(g.nameContains, 1, true) then
                    return g, "name contains"
                end
            end
        end
        return nil
    end

    Config.Game = "unknown"
    do
        -- pure: true when parent has every named child (false for an empty or missing list)
        local function hasAllChildren(parent, names)
            if not parent or type(names) ~= "table" or #names == 0 then return false end
            for _, n in ipairs(names) do
                if not parent:FindFirstChild(n) then return false end
            end
            return true
        end
        -- pure: true when every "A/B/C" path resolves below root (false for an empty or missing list)
        local function hasAllPaths(root, paths)
            if not root or type(paths) ~= "table" or #paths == 0 then return false end
            for _, path in ipairs(paths) do
                local node = root
                for part in string.gmatch(path, "[^/]+") do
                    node = node and node:FindFirstChild(part)
                end
                if not node then return false end
            end
            return true
        end
        local override
        pcall(function() override = getgenv().KyubiGame end)
        local placeId, gameId = game.PlaceId, game.GameId
        if type(override) == "string" and override ~= "" then
            Config.Game = override:lower()
            print(string.format("[KyubiHub] game: %s (forced by getgenv().KyubiGame), PlaceId %s, GameId %s", Config.Game, tostring(placeId), tostring(gameId)))
        else
            local g, how = findGameEntry(Config.Games, placeId, gameId, nil)
            local placeName
            if not g then
                -- not matched by id: ask Roblox for the place's name. Was 4s -- the whole GUI (nav
                -- buttons, pages) is built AFTER this block finishes, so every second here is a second
                -- of a blank window for the player. Cut to 1.5s.
                local done = false
                task.spawn(function()
                    local okN, info = pcall(function() return game:GetService("MarketplaceService"):GetProductInfo(placeId) end)
                    if okN and type(info) == "table" then placeName = info.Name end
                    done = true
                end)
                local t0 = os.clock()
                while not done and os.clock() - t0 < 1.5 do task.wait(0.05) end
                Config.PlaceName = placeName -- real Roblox place name, shown on the Home page's Game row
                g, how = findGameEntry(Config.Games, placeId, gameId, placeName)
            end
            if not g then
                -- not matched by id or name: look at what the local player holds. Was 3s, same reasoning
                -- as above -- cut to 1s.
                local t1 = os.clock()
                repeat
                    for _, entry in ipairs(Config.Games) do
                        local byWorld = hasAllChildren(Workspace, entry.workspaceChildren)
                        if byWorld and entry.replicatedChildren then byWorld = hasAllChildren(ReplicatedStorage, entry.replicatedChildren) end
                        if not byWorld and entry.replicatedPaths then byWorld = hasAllPaths(ReplicatedStorage, entry.replicatedPaths) end
                        if hasAllChildren(LocalPlayer, entry.playerChildren) or byWorld then
                            g, how = entry, "player fingerprint"
                            break
                        end
                    end
                    if not g then task.wait(0.1) end
                until g or os.clock() - t1 > 6 -- startevent / statz can reach LocalPlayer several seconds after the join (the open world was missed with 1 s)
            end
            if g then
                Config.Game = g.key
                print(string.format("[KyubiHub] game: %s, matched by %s (PlaceId %s, GameId %s)", g.name, how, tostring(placeId), tostring(gameId)))
                if how == "player fingerprint" then
                    print(string.format("[KyubiHub] this place is not in Config.Games[%s].placeIds, add PlaceId %s to skip the fingerprint wait", g.key, tostring(placeId)))
                end
            else
                task.delay(3, function()
                    pcall(function()
                        game:GetService("StarterGui"):SetCore("SendNotification", { Title = "Kyubi", Text = "Kyubi supports Calamity only. PlaceId " .. tostring(placeId) .. ", GameId " .. tostring(gameId) .. ", name: " .. tostring(placeName), Duration = 15 })
                    end)
                end)
                print(string.format("[KyubiHub] game: unknown (PlaceId %s, GameId %s, place name %s): no entry in Config.Games (Kyubi supports Calamity only)", tostring(placeId), tostring(gameId), tostring(placeName)))
            end
        end
    end
end
