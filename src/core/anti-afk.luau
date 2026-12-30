-- Resets Roblox's idle timer so the client is not kicked.
return function(hub)
    local VirtualUser = game:GetService("VirtualUser")
    local print = hub.print
    local LocalPlayer = hub.LocalPlayer
    local track = hub.track

    -- ===================== ANTI-AFK (always on, no toggle) =====================
    -- Roblox's client kicks after about 20 minutes without input. LocalPlayer.Idled fires when that timer runs low; a VirtualUser click resets it.
    -- This only resets Roblox's own idle timer. A game-side AFK check, if Shindo Life has one, is not covered.
    local AntiAfk = { Resets = 0, LastReset = 0, BackupInterval = 300 }
    local function antiAfkReset(reason)
        local ok = pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:ClickButton2(Vector2.new())
        end)
        if ok then
            AntiAfk.Resets = AntiAfk.Resets + 1
            AntiAfk.LastReset = os.clock()
            print("[KyubiAntiAFK] idle timer reset (" .. tostring(reason) .. "), total " .. AntiAfk.Resets)
        else
            print("[KyubiAntiAFK] reset failed (" .. tostring(reason) .. ")")
        end
    end

    do
        local okConn, conn = pcall(function()
            return LocalPlayer.Idled:Connect(function() antiAfkReset("Idled") end)
        end)
        if okConn and conn then track(conn) else print("[KyubiAntiAFK] could not connect to LocalPlayer.Idled, backup loop only") end
        task.spawn(function()
            while hub.Alive do
                task.wait(5) -- short, so the loop ends soon after unload
                if hub.Alive and os.clock() - AntiAfk.LastReset >= AntiAfk.BackupInterval then antiAfkReset("backup") end
            end
        end)
        print("[KyubiAntiAFK] armed")
    end
end
