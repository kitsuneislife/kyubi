-- Stops the hub and undoes what it changed.
return function(hub)
    local print = hub.print
    local connections = hub.connections
    local forceReleaseInputs = hub.forceReleaseInputs
    local gui = hub.gui
    -- The mark of the loader run that started this copy (src/loader.luau); nil when the bundle ran without the loader.
    local okMark, loaderMark = pcall(function() return getgenv().KyubiLoaded end)

    hub.unloadHub = function(reason)
        hub.Alive = false
        pcall(function() getgenv().KyubiHubStopped = true end) -- an early-queued reload (Volt) must not bring a closed hub back
        pcall(function() if hub.settingsCleanup then hub.settingsCleanup() end end) -- removes the FPS/ping pills
        pcall(hub.settingsStop) -- Settings page: restores hidden players / prompts, removes the black screen
        pcall(forceReleaseInputs) -- calls executor input functions
        pcall(function() getgenv().KyubiPanic = nil end)
        pcall(function() if getgenv().KyubiHubUnload == hub.unloadHub then getgenv().KyubiHubUnload = nil end end)
        for _, conn in ipairs(connections) do
            if typeof(conn) == "RBXScriptConnection" then
                pcall(conn.Disconnect, conn) -- one that fails must not keep the rest connected
            end
        end
        pcall(function()
            gui:Destroy()
        end)
        -- Last, when nothing of this copy runs any more: the loader may start a new one. Only our own mark, never a newer copy's.
        pcall(function()
            if okMark and loaderMark and getgenv().KyubiLoaded == loaderMark then getgenv().KyubiLoaded = nil end
        end)
        print("[KyubiHub] Unloaded completely.")
    end

    pcall(function() getgenv().KyubiHubUnload = hub.unloadHub; getgenv().KyubiHubJobId = game.JobId end)
end
