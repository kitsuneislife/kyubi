-- Runs the hub again after a teleport.
return function(hub)
    local Config = hub.Config
    local LocalPlayer = hub.LocalPlayer
    local track = hub.track

    -- Teleporting to another server destroys this script; queue_on_teleport re-runs the hub there.
    -- It always downloads the published file, so a player gets the newest version on every server.
    -- getgenv().KyubiHubReloadUrl points a fork or a test branch somewhere else.
    local PUBLISHED = "https://raw.githubusercontent.com/kitsuneislife/kyubi/refs/heads/main/calamity"
    function hub.findReloadLoader()
        if hub.loader then return hub.loader, hub.loaderNote end
        local okE, genv = pcall(getgenv)
        local url = okE and genv and genv.KyubiHubReloadUrl
        if type(url) == "string" and url ~= "" then
            -- the reloaded hub must know its own reload source too, otherwise the NEXT hop finds none
            hub.loader, hub.loaderNote = string.format("getgenv().KyubiHubReloadUrl = %q\nloadstring(game:HttpGet(%q))()", url, url), "url"
        else
            hub.loader, hub.loaderNote = string.format("loadstring(game:HttpGet(%q))()", PUBLISHED), "published file"
        end
        return hub.loader, hub.loaderNote
    end

    -- Reload after ANY teleport, whatever feature is on. Before, the hub queued its reload only inside one feature (when a teleport started), the Mentor fight and the Universal tab,
    -- so Money Grind and the rest never came back after a teleport. The queued script has the same shape as the test that worked on Delta (DeltaReloadTest.lua):
    -- wait for the game, then the hub's own reload loader (getgenv().KyubiHubReloadUrl, or the published file). It is queued when a teleport starts, and not while a feature with its own resume payload is on.
    -- Skipped when src/loader.luau started the hub (getgenv().KyubiLoaded; it re-runs the hub itself) or getgenv().KyubiNoAutoReload is set. The payload shares the KyubiPayloadJob guard with the Mentor payload.
    local lastQ = -100
    local armed = false -- arm() queued a reload for a teleport that has not happened yet
    local earlyCode = nil -- the early reload in the queue (Volt, below)
    ;(function()
        local q = queue_on_teleport or queueonteleport or (syn and syn.queue_on_teleport)
        if not q then return end
        local function rnote(t) -- diagnostics (Tweaks 633): says on screen what the reload did at the start of a teleport
            pcall(function() game:GetService("StarterGui"):SetCore("SendNotification", { Title = "Kyubi reload", Text = t, Duration = 4 }) end)
        end
        local function arm()
            if os.clock() - lastQ < 3 then return end
            local okG, genv = pcall(getgenv)
            if okG and genv and genv.KyubiLoaded then return end -- the loader queued itself
            if okG and genv and genv.KyubiNoAutoReload then rnote("not queued: the KyubiNoAutoReload flag is set") return end
            local loader, whyL = hub.findReloadLoader()
            if not loader then rnote("not queued: " .. tostring(whyL)) return end
            lastQ = os.clock()
            local code = table.concat({
                "if getgenv().KyubiPayloadJob == game.JobId then return end",
                "getgenv().KyubiPayloadJob = game.JobId",
                "repeat task.wait() until game:IsLoaded() and game:GetService(\"Players\").LocalPlayer",
                "task.wait(2)",
                "local ok, err = pcall(function()",
                loader,
                "end)",
                "if not ok then warn(\"[KyubiReload] hub launch failed: \" .. tostring(err)) end",
            }, "\n")
            -- an executor that also runs the hub from autoexec already has a hub in the new server: starting a second one would unload the first, so wait and do nothing then
            local guard = "repeat task.wait() until game:IsLoaded()\nlocal t0 = os.clock()\nwhile os.clock() - t0 < 8 do\n    local okH, g = pcall(getgenv)\n    if okH and g and g.KyubiHubJobId == game.JobId and g.KyubiHubUnload then return end\n    task.wait(0.5)\nend\n"
            local okQ, errQ = pcall(q, guard .. code)
            armed = armed or okQ
            rnote(okQ and "queued for the next server" or ("queue call failed: " .. tostring(errQ):sub(1, 80)))
        end
        track(LocalPlayer.OnTeleport:Connect(function(st)
            if st == Enum.TeleportState.Started then arm() end
        end))
    end)()

    -- A teleport that failed: take our reload out of the queue and say why. Clearing drops every entry, so it happens only when arm() queued one,
    -- and the early reload goes back in. Without a clear function the entry stays; KyubiPayloadJob lets only one start per server.
    track(game:GetService("TeleportService").TeleportInitFailed:Connect(function(player, result, message)
        if player ~= LocalPlayer then return end
        local clear = clear_teleport_queue or clearteleportqueue
        if armed and clear and pcall(clear) then
            local q = queue_on_teleport or queueonteleport or (syn and syn.queue_on_teleport)
            if earlyCode and q then pcall(q, earlyCode) end
        end
        armed = false
        lastQ = -100
        local reason = type(message) == "string" and message ~= "" and message or (typeof(result) == "EnumItem" and result.Name) or "unknown reason"
        pcall(function()
            game:GetService("StarterGui"):SetCore("SendNotification", { Title = "Kyubi", Text = "Could not change server: " .. reason, Duration = 8 })
        end)
    end))

    -- Volt (Tweaks 630): your VoltReloadTest worked because it queued the script well BEFORE the teleport. The generic reload above queues when the teleport has already started;
    -- ASSUMED: Volt reads its queue before that point, so that late queue is lost there. On Volt (or with getgenv().KyubiEarlyQueue = true) the reload is queued early instead,
    -- a few seconds after the hub starts, once per hub start. It does nothing when the hub was closed with its X (getgenv().KyubiHubStopped) or KyubiNoAutoReload is set.
    -- The payload waits up to 8 s for a hub that a feature's own resume payload started, so it does not replace a resume.
    ;(function()
        local okG, genv = pcall(getgenv)
        if not (okG and genv) then return end
        genv.KyubiHubStopped = nil
        local okN, exName = pcall(function() return identifyexecutor() end)
        local isVolt = okN and string.find(string.lower(tostring(exName)), "volt", 1, true) ~= nil
        if not (isVolt or genv.KyubiEarlyQueue) then return end
        local q = queue_on_teleport or queueonteleport or (syn and syn.queue_on_teleport)
        if not q then return end
        task.spawn(function()
            for attempt = 1, 6 do
                task.wait(attempt == 1 and 5 or 20)
                if not hub.Alive then return end
                if genv.KyubiLoaded or genv.KyubiNoAutoReload then return end
                local loader = hub.findReloadLoader()
                if loader then
                    local guard = "repeat task.wait() until game:IsLoaded()\nlocal t0 = os.clock()\nwhile os.clock() - t0 < 8 do\n    local okH, g = pcall(getgenv)\n    if okH and g and g.KyubiHubJobId == game.JobId and g.KyubiHubUnload then return end\n    task.wait(0.5)\nend\n"
                    local code = table.concat({
                        "if getgenv().KyubiHubStopped then return end",
                        "if getgenv().KyubiPayloadJob == game.JobId then return end",
                        "getgenv().KyubiPayloadJob = game.JobId",
                        "repeat task.wait() until game:IsLoaded() and game:GetService(\"Players\").LocalPlayer",
                        "task.wait(2)",
                        "local ok, err = pcall(function()",
                        loader,
                        "end)",
                        "if not ok then warn(\"[KyubiReload] hub launch failed: \" .. tostring(err)) end",
                    }, "\n")
                    local okQ = pcall(q, guard .. code)
                    if okQ then
                        earlyCode = guard .. code
                        pcall(function()
                            game:GetService("StarterGui"):SetCore("SendNotification", { Title = "Kyubi", Text = "Reload queued for the next teleport", Duration = 3 })
                        end)
                    end
                    return
                end
            end
        end)
    end)()
end
