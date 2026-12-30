-- ============================================================================
-- KyubiHub.lua (client-side Luau): the Kyubi hub for Calamity.
-- Update log and feature list: CHANGELOG.md in the repository.
-- ============================================================================
-- Entry. Runs the modules in load order. Each gets the hub table, reads what earlier modules put there and adds its own.
local hub = {}

local function run(modules)
    for _, start in ipairs(modules) do start(hub) end
end

-- getgenv().KyubiStopAt = "gui" or "settings" stops the load before that step, to bisect a problem in a game.
local function stopBefore(step)
    local env = getgenv and getgenv()
    return env and env.KyubiStopAt == step
end

run({
    require("./core/env"),
    require("./core/replace-old-copy"),
    require("./core/log"),
    require("./core/config"),
    require("./legacy-ui/theme"),
    require("./core/lifecycle"),
    require("./core/detect"),
    require("./core/input"),
    require("./core/anti-afk"),
    require("./core/reload"),
})

if stopBefore("gui") then return end
run({
    require("./legacy-ui/window"),
    require("./legacy-ui/icons"),
    require("./legacy-ui/components"),
    require("./legacy-ui/home"),
})

if stopBefore("settings") then return end
run({ require("./legacy-ui/settings") })
if hub.Config.Game == "calamity" then require("./games/calamity/init").start(hub) end
run({
    require("./core/unload"),
    require("./legacy-ui/chrome"),
})
