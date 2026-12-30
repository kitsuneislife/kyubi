-- Colours and presets of the current window. Deleted with src/legacy-ui once the new UI is wired.
return function(hub)
    local Config = hub.Config

    -- ===================== THEME =====================
    local Theme = {
        Background   = Color3.fromRGB(10, 10, 12),
        Sidebar      = Color3.fromRGB(14, 14, 17),
        Surface      = Color3.fromRGB(18, 18, 22),
        SurfaceHover = Color3.fromRGB(28, 26, 18),
        Card         = Color3.fromRGB(16, 16, 20),
        Accent       = Color3.fromRGB(255, 196, 0),
        AccentDim    = Color3.fromRGB(180, 130, 0),
        Text         = Color3.fromRGB(235, 235, 240),
        TextDim      = Color3.fromRGB(120, 120, 135),
        TextMuted    = Color3.fromRGB(80, 80, 95),
        Off          = Color3.fromRGB(28, 28, 34),
        On           = Color3.fromRGB(200, 150, 0),
        Success      = Color3.fromRGB(60, 200, 120),
        Border       = Color3.fromRGB(42, 40, 30),
        BorderSoft   = Color3.fromRGB(32, 30, 24),
        Selected     = Color3.fromRGB(32, 28, 14),
        Picked       = Color3.fromRGB(45, 38, 18),
    }

    -- Box title to icon: first plain-text match wins (checked before the older keyword list). Keys are NavIconData names.
    Config.CardIconRules = {
        { "parry", "Shield" },
        { "auto block", "Shield" },
        { "defense", "Shield" },
        { "guard", "Shield" },
        { "survival & movement", "Movement" },
        { "survival", "Shield" },
        { "safety", "Shield" },
        { "police", "Shield" },
        { "instant kill", "Bosses" },
        { "insta kill", "Bosses" },
        { "instakill", "Bosses" },
        { "insta-kill", "Bosses" },
        { "event boss", "Bosses" },
        { "boss", "Monster" },
        { "mobs", "Monster" },
        { "raid", "Blade" },
        { "dungeon", "Chess" },
        { "floor", "Chess" },
        { "weapon", "Gun" },
        { "firing", "Gun" },
        { "sheriff", "Gun" },
        { "murderer", "Combat" },
        { "aim", "Crosshair" },
        { "crosshair", "Crosshair" },
        { "range", "Crosshair" },
        { "lock", "Crosshair" },
        { "target", "Crosshair" },
        { "alert", "Bell" },
        { "webhook", "Chat" },
        { "discord", "Chat" },
        { "chat", "Chat" },
        { "server", "Globe" },
        { "world", "Globe" },
        { "fish", "Fish" },
        { "chop", "Tree" },
        { "tree", "Tree" },
        { "mine", "Pickaxe" },
        { "ore", "Pickaxe" },
        { "pick up", "Farm" },
        { "pickup", "Farm" },
        { "loot", "Farm" },
        { "collect", "Farm" },
        { "tame", "Pets" },
        { "mount", "Pets" },
        { "feed", "Pets" },
        { "pet", "Pets" },
        { "cow", "Meat" },
        { "eat", "Drumstick" },
        { "quest", "Flag" },
        { "mission", "Flag" },
        { "job", "Flag" },
        { "progress", "Bars" },
        { "stat", "Bars" },
        { "level", "Bars" },
        { "rank", "Bars" },
        { "order", "Orders" },
        { "deliver", "Orders" },
        { "market", "Market" },
        { "buy", "Market" },
        { "atm", "Farm" },
        { "coin", "Farm" },
        { "richest", "Farm" },
        { "reward", "Rewards" },
        { "timer", "Clock" },
        { "timing", "Clock" },
        { "afk", "Clock" },
        { "when done", "Gear" },
        { "fly", "Wings" },
        { "flight", "Wings" },
        { "glide", "Wings" },
        { "high speed", "Bolt" },
        { "speed", "Bolt" },
        { "dash", "Movement" },
        { "movement", "Movement" },
        { "walk", "Movement" },
        { "teleport", "Teleport" },
        { "travel", "Travel" },
        { "destination", "Travel" },
        { "curse", "Curses" },
        { "esp", "ESP" },
        { "radar", "ESP" },
        { "view", "ESP" },
        { "trait", "Player" },
        { "finder", "Player" },
        { "lighting", "Bulb" },
        { "camera", "Bulb" },
        { "fps", "Bulb" },
        { "visual", "Visual" },
        { "appearance", "Sliders" },
        { "menu", "Sliders" },
        { "interface", "Sliders" },
        { "control", "Sliders" },
        { "keybind", "Keyboard" },
        { "command", "Command" },
        { "log", "List" },
        { "priority", "List" },
        { "debug", "Command" },
        { "performance", "Pc" },
        { "low-power", "Pc" },
        { "multi-account", "Pc" },
        { "config", "Settings" },
        { "build", "Settings" },
        { "shrine", "Summon" },
        { "meteor", "Meteor" },
        { "scroll", "Scroll" },
        { "reroll", "Dice" },
        { "spinner", "Dice" },
        { "attack", "Combat" },
        { "attach", "Combat" },
        { "combat", "Combat" },
        { "skill", "Combat" },
        { "trick", "Combat" },
        { "character", "Player" },
        { "player", "Player" },
        { "status", "Bars" },
        { "current", "Flag" },
        { "setup", "Settings" },
        { "selection", "List" },
        { "heal", "Shield" },
        { "kyubi hub", "Home" },
        { "drive", "Auto Drive" },
        { "vehicle", "Vehicle" },
        { "fling", "Fling" },
        { "mentor", "Sage" },
        { "sub-ability", "Scroll2" },
        { "sub ability", "Scroll2" },
        { "auto mode", "Saiyan" },
        { "client", "Client" },
        { "coordinates", "Travel" },
        { "misc", "Box" },
    }

    -- ===================== THEMES (colour presets, chosen on the Settings page) =====================
    -- Mutates Theme in place so every later read picks the preset up; Config.ThemeSet returns an old-colour to new-colour map for recolouring a window that is already open.
    -- The choice is remembered in KyubiHub_Theme.txt. Not verified in game.
    do
        local c = Color3.fromRGB
        local base = {}
        for k, v in pairs(Theme) do base[k] = v end
        local P = {
            ["Kyubi Gold"] = {},
            ["Cyan"] = { Background = c(6, 12, 15), Sidebar = c(8, 16, 20), Surface = c(11, 22, 28), SurfaceHover = c(12, 34, 42), Card = c(9, 19, 24), Accent = c(0, 229, 255), AccentDim = c(0, 150, 175), Off = c(20, 34, 40), On = c(0, 170, 200), Border = c(18, 56, 68), BorderSoft = c(14, 42, 52), Selected = c(8, 36, 46), Picked = c(12, 52, 66) },
            ["Ocean"] = { Background = c(8, 10, 14), Sidebar = c(11, 14, 19), Surface = c(15, 19, 26), SurfaceHover = c(18, 26, 38), Card = c(13, 17, 23), Accent = c(64, 160, 255), AccentDim = c(30, 100, 180), Off = c(26, 30, 38), On = c(30, 120, 210), Border = c(30, 40, 56), BorderSoft = c(24, 32, 46), Selected = c(14, 26, 42), Picked = c(20, 36, 58) },
            ["Crimson"] = { Background = c(12, 8, 9), Sidebar = c(16, 11, 12), Surface = c(22, 15, 16), SurfaceHover = c(34, 20, 22), Card = c(18, 12, 13), Accent = c(235, 64, 72), AccentDim = c(160, 36, 44), Off = c(34, 26, 28), On = c(190, 40, 50), Border = c(52, 30, 32), BorderSoft = c(40, 24, 26), Selected = c(34, 16, 18), Picked = c(50, 22, 26) },
            ["Emerald"] = { Background = c(8, 12, 10), Sidebar = c(11, 16, 13), Surface = c(15, 22, 18), SurfaceHover = c(18, 34, 26), Card = c(13, 19, 15), Accent = c(52, 211, 153), AccentDim = c(20, 140, 100), Off = c(26, 34, 30), On = c(24, 160, 112), Border = c(28, 52, 40), BorderSoft = c(22, 40, 31), Selected = c(14, 34, 24), Picked = c(20, 50, 36) },
            ["Violet"] = { Background = c(10, 8, 14), Sidebar = c(14, 11, 19), Surface = c(20, 15, 27), SurfaceHover = c(30, 20, 42), Card = c(16, 13, 22), Accent = c(167, 112, 255), AccentDim = c(110, 70, 190), Off = c(30, 26, 38), On = c(130, 80, 220), Border = c(44, 32, 62), BorderSoft = c(34, 26, 48), Selected = c(26, 16, 40), Picked = c(38, 24, 60) },
            ["Rose"] = { Background = c(13, 8, 11), Sidebar = c(18, 11, 15), Surface = c(25, 15, 20), SurfaceHover = c(40, 20, 31), Card = c(20, 12, 16), Accent = c(255, 105, 180), AccentDim = c(190, 60, 125), Off = c(36, 26, 31), On = c(220, 70, 140), Border = c(58, 30, 46), BorderSoft = c(44, 24, 36), Selected = c(40, 16, 30), Picked = c(58, 22, 44) },
            ["Sunset"] = { Background = c(14, 10, 7), Sidebar = c(19, 13, 9), Surface = c(26, 18, 12), SurfaceHover = c(40, 26, 14), Card = c(21, 15, 10), Accent = c(255, 138, 31), AccentDim = c(190, 95, 10), Off = c(36, 29, 24), On = c(220, 105, 15), Border = c(60, 40, 22), BorderSoft = c(46, 31, 17), Selected = c(40, 24, 10), Picked = c(58, 36, 16) },
            ["Slate"] = { Background = c(10, 10, 11), Sidebar = c(14, 14, 15), Surface = c(19, 19, 21), SurfaceHover = c(30, 30, 33), Card = c(16, 16, 18), Accent = c(220, 220, 230), AccentDim = c(140, 140, 152), Off = c(28, 28, 32), On = c(150, 150, 165), Border = c(46, 46, 50), BorderSoft = c(36, 36, 40), Selected = c(28, 28, 31), Picked = c(40, 40, 44) },
        }
        local FILE = "KyubiHub_Theme.txt"
        local function key(col) return string.format("%d,%d,%d", math.floor(col.R * 255 + 0.5), math.floor(col.G * 255 + 0.5), math.floor(col.B * 255 + 0.5)) end
        Config.ThemeNames = { "Kyubi Gold", "Cyan", "Ocean", "Crimson", "Emerald", "Violet", "Rose", "Sunset", "Slate" }
        Config.ThemeName = "Kyubi Gold"
        Config.ThemeKey = key
        function Config.ThemeSet(name, noSave)
            local pal = P[name]
            if not pal then return nil end
            local new, map = {}, {}
            for k, v in pairs(base) do new[k] = pal[k] or v end
            for k, v in pairs(Theme) do
                local nv = new[k]
                if nv and key(v) ~= key(nv) then map[key(v)] = nv end
            end
            for k, v in pairs(new) do Theme[k] = v end
            Config.ThemeName = name
            if not noSave then pcall(function() if writefile then writefile(FILE, name) end end) end
            return map
        end
        pcall(function()
            if isfile and readfile and isfile(FILE) then
                local n = tostring(readfile(FILE)):gsub("%s+$", "")
                if P[n] then Config.ThemeSet(n, true) end
            end
        end)
    end

    hub.Theme = Theme
end
