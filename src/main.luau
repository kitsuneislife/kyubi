-- ============================================================================
-- KyubiHub.lua (client-side Luau): the Kyubi hub for Calamity.
-- Update log and feature list: CHANGELOG.md in the repository.
-- ============================================================================
-- Entry. Runs the modules in load order. Each gets the hub table, reads what earlier modules put there and adds its own.
local hub = {}

local function run(modules)
    for _, start in ipairs(modules) do start(hub) end
end

run({
    require("./core/env"),
    require("./core/replace-old-copy"),
    require("./core/log"),
    require("./core/config"),
    require("./core/lifecycle"),
    require("./core/detect"),
    require("./core/input"),
    require("./core/anti-afk"),
    require("./core/reload"),
})

-- getgenv().KyubiStopAt = "game" stops the load here, to tell a problem of the hub from one of the game's part.
local env = getgenv and getgenv()
if env and env.KyubiStopAt == "game" then return end
if hub.Config.Game == "calamity" then require("./games/calamity/init").start(hub) end
run({ require("./core/unload") })
