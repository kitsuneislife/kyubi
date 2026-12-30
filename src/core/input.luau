-- Simulated input, key helpers, cleanup after respawn and the panic key.
return function(hub)
    local UserInputService = game:GetService("UserInputService")
    local Workspace = game:GetService("Workspace")
    local VirtualUser = game:GetService("VirtualUser")
    local print = hub.print
    local Config = hub.Config
    local LocalPlayer = hub.LocalPlayer
    local track = hub.track

    local okVim, VIM = pcall(game.GetService, game, "VirtualInputManager")

    -- ===================== INPUT HELPERS =====================
    local heldKeys = {}
    local mouseHeld = false

    -- WrenchKeyTest on this game: VirtualInputManager and VirtualUser key presses were NOT seen by the game, keypress/keyrelease were. A press asked for
    -- with real = true goes through keypress/keyrelease (letters, digits and space only, Windows virtual-key = uppercase ASCII); everything else is unchanged.
    local realHeld = {}
    local function virtualKeyFor(keyCode)
        local v = keyCode.Value
        if v >= 97 and v <= 122 then return v - 32 end
        if v == 32 or (v >= 48 and v <= 57) then return v end
        return nil
    end
    -- Letter keys (A-Z) go straight to the game's own key remote, Players.<you>.Character.combat.update, the same way you showed for V:
    --   key down -> update:FireServer("key", "v")        key up -> update:FireServer("key", "vend")
    -- The same pattern is assumed for every other letter (Q -> "q" / "qend"): only "v"/"vend" came from you, and "key","space" was seen in your TrainingWatch log. UNVERIFIED for Q.
    -- Space and the mouse are not sent this way (the client's own scripts do the tree jump work, the remote is only their message to the server).
    -- If the remote does not exist (no character yet, other game), the old keypress/VirtualInputManager path is used. Config.KeyRemote.Enabled = false turns this off.
    local KeyRemote = { Enabled = true, logged = {} }
    Config.KeyRemote = KeyRemote
    local remoteHeld = {}
    local function gameKeyRemote()
        local char = LocalPlayer.Character
        local combat = char and char:FindFirstChild("combat")
        local update = combat and combat:FindFirstChild("update")
        if update and update:IsA("RemoteEvent") then return update end
        return nil
    end
    local function gameKeyName(keyCode)
        local v = keyCode.Value
        if v >= 97 and v <= 122 then return string.char(v) end
        return nil
    end
    local function sendKey(down, keyCode, real)
        local gameName = KeyRemote.Enabled and gameKeyName(keyCode) or nil
        if gameName then
            if down then
                local update = gameKeyRemote()
                if update and pcall(update.FireServer, update, "key", gameName) then
                    remoteHeld[keyCode] = true
                    if not KeyRemote.logged[gameName] then
                        KeyRemote.logged[gameName] = true
                        print(string.format('[KyubiKey] %s goes through combat.update ("key", "%s") / ("key", "%send")', gameName:upper(), gameName, gameName))
                    end
                    return
                end
            elseif remoteHeld[keyCode] then
                remoteHeld[keyCode] = nil
                local update = gameKeyRemote()
                if update then pcall(update.FireServer, update, "key", gameName .. "end") end
                return
            end
        end
        if type(keypress) == "function" and type(keyrelease) == "function" then
            local vk = virtualKeyFor(keyCode)
            if vk and down and real then
                realHeld[keyCode] = true
                keypress(vk)
                return
            elseif vk and not down and realHeld[keyCode] then
                realHeld[keyCode] = nil
                keyrelease(vk)
                return
            end
        end
        if okVim and VIM then
            VIM:SendKeyEvent(down, keyCode, false, game)
        elseif down then
            VirtualUser:KeyDown(keyCode)
        else
            VirtualUser:KeyUp(keyCode)
        end
    end

    -- M1 = left mouse button. Clicks at the viewport centre (not the cursor) so a click can never
    -- land on the hub's own buttons.
    local function sendMouse(down)
        local cam = Workspace.CurrentCamera
        if okVim and VIM then
            local vp = cam and cam.ViewportSize or Vector2.new(800, 600)
            VIM:SendMouseButtonEvent(vp.X / 2, vp.Y / 2, 0, down, game, 0)
        elseif down then
            VirtualUser:Button1Down(Vector2.zero, cam and cam.CFrame or CFrame.new())
        else
            VirtualUser:Button1Up(Vector2.zero, cam and cam.CFrame or CFrame.new())
        end
    end

    local function forceReleaseInputs()
        for keyCode in pairs(heldKeys) do
            heldKeys[keyCode] = nil
            pcall(sendKey, false, keyCode)
        end
        if mouseHeld then
            mouseHeld = false
            pcall(sendMouse, false)
        end
    end

    -- ===================== CHARACTER RESPAWN CLEANUP =====================
    track(LocalPlayer.CharacterAdded:Connect(function(newChar)
        task.spawn(function()
            local hum = newChar:WaitForChild("Humanoid", 5)
            local root = newChar:WaitForChild("HumanoidRootPart", 5)
            if hum then
                hum.PlatformStand = false
            end
            forceReleaseInputs()
        end)
    end))

    -- release held inputs when the window loses focus
    track(UserInputService.WindowFocusReleased:Connect(function()
        forceReleaseInputs()
    end))

    -- ===================== INPUT PANIC =====================
    local function panic()
        forceReleaseInputs()
        pcall(function()
            local tb = UserInputService:GetFocusedTextBox()
            if tb then tb:ReleaseFocus() end
            UserInputService.MouseBehavior = Enum.MouseBehavior.Default
            UserInputService.MouseIconEnabled = true
        end)
    end

    track(UserInputService.InputBegan:Connect(function(input)
        if input.KeyCode == Config.PanicKey then
            panic()
        end
    end))

    pcall(function()
        getgenv().KyubiPanic = panic
    end)

    hub.okVim = okVim
    hub.VIM = VIM
    hub.forceReleaseInputs = forceReleaseInputs
end
