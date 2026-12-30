-- Unloads the copy of the hub that is already running, so two never run side by side.
return function(hub)
    -- A second run used to leave the first copy alive next to the new one (two sets of loops, and the old copy's X-Ray kept applying). Unload the old copy first.
    do
        local okOld, oldUnload = pcall(function() return getgenv().KyubiHubUnload end)
        local okJob, oldJob = pcall(function() return getgenv().KyubiHubJobId end)
        if okOld and type(oldUnload) == "function" then
            if okJob and oldJob == game.JobId then
                pcall(oldUnload, "replace")
                task.wait(0.3)
            else
                -- the old copy belongs to a server that is gone (its instances, connections and hooks are dead): running its unload against the new server crashed some executors on the second server, so it is only dropped
                pcall(function() getgenv().KyubiHubUnload = nil end)
            end
        end
    end
end
