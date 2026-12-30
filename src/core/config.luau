-- Hub constants (version, keys, reload file) and the local player.
return function(hub)
    local Players = game:GetService("Players")

    -- ===================== CONFIG =====================
    local Config = {
        BuildNote = "v1.7.350-anticheat-evasion",
        -- Shown on the Home page: every 100 tweaks = 1 on the left of the dot, the whole tweak count on the right, 3 digits or more (111 tweaks -> 1.111, 213 -> 2.213, 1250 -> 12.1250).
        -- Counting continues from the old tweak count; add 1 to Tweaks for each tweak made to the hub.
        Version = { Tweaks = 890 },
        ReloadFile = "KyubiHub.lua", -- executor workspace file the hub reloads from after a teleport (see hub.findReloadLoader)
        PanicKey = Enum.KeyCode.End,
        ToggleKey = Enum.KeyCode.RightShift,
        BackupToggleKey = Enum.KeyCode.Insert,
    }

    local LocalPlayer = Players.LocalPlayer

    hub.Config = Config
    hub.LocalPlayer = LocalPlayer
end
