-- Stops the hub and undoes what it changed.
return function(hub)
    local print = hub.print
    local connections = hub.connections
    local forceReleaseInputs = hub.forceReleaseInputs
    local gui = hub.gui

    hub.unloadHub = function(reason)
        hub.Alive = false
        pcall(function() getgenv().KyubiHubStopped = true end) -- an early-queued reload (Volt) must not bring a closed hub back
        pcall(function() if hub.settingsCleanup then hub.settingsCleanup() end end) -- removes the FPS/ping pills
        pcall(hub.settingsStop) -- Settings page: restores hidden players / prompts, removes the black screen
        forceReleaseInputs()
        pcall(function() getgenv().KyubiPanic = nil end)
        pcall(function() if getgenv().KyubiHubUnload == hub.unloadHub then getgenv().KyubiHubUnload = nil end end)
        for _, conn in ipairs(connections) do
            if typeof(conn) == "RBXScriptConnection" then
                conn:Disconnect()
            end
        end
        pcall(function()
            gui:Destroy()
        end)
        print("[KyubiHub] Unloaded completely.")
    end

    pcall(function() getgenv().KyubiHubUnload = hub.unloadHub; getgenv().KyubiHubJobId = game.JobId end)
end
