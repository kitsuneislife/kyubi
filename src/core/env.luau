-- Fills in executor functions a weaker executor lacks, so the rest can call them without checks.
return function(hub)
    -- ===== Executor compatibility layer (Tweaks 419) =====
    -- Fills in functions a weaker executor lacks, using aliases and safe fallbacks. It never replaces a function the executor already has.
    -- Cannot be faked (the dependent feature turns itself off with a log line): hookfunction, getnamecallmethod, checkcaller, firetouchinterest, loadstring.
    pcall(function()
        if type(getgenv) ~= "function" then return end
        local genv = getgenv()
        if type(genv) ~= "table" then return end
        local shimmed = {}
        local function need(name) return type(genv[name]) ~= "function" end
        local function set(name, fn) genv[name] = fn shimmed[#shimmed + 1] = name end
        local function alias(name, ...)
            if not need(name) then return end
            for _, src in ipairs({ ... }) do
                if type(src) == "function" then set(name, src) return end
            end
        end
        local function field(tbl, key) return type(tbl) == "table" and tbl[key] or nil end

        alias("request", genv.http_request, field(genv.syn, "request"), field(genv.fluxus, "request"), field(genv.http, "request"))
        alias("http_request", genv.request)
        alias("setclipboard", genv.toclipboard, genv.set_clipboard, field(genv.Clipboard, "set"))
        alias("queue_on_teleport", genv.queueonteleport, field(genv.syn, "queue_on_teleport"), field(genv.fluxus, "queue_on_teleport"))
        alias("getconnections", genv.get_signal_cons)
        alias("identifyexecutor", genv.getexecutorname)
        if need("identifyexecutor") then set("identifyexecutor", function() return "Unknown", "?" end) end
        if need("cloneref") then set("cloneref", function(x) return x end) end
        if need("newcclosure") then set("newcclosure", function(f) return f end) end
        if need("islclosure") and type(genv.iscclosure) == "function" then
            set("islclosure", function(f) return not genv.iscclosure(f) end)
        end

        -- files: an in-memory store when the executor has no file functions at all (settings then last for this session only)
        if need("writefile") and need("readfile") then
            local store, folders = {}, {}
            set("writefile", function(p, d) store[tostring(p)] = tostring(d) end)
            set("appendfile", function(p, d) p = tostring(p) store[p] = (store[p] or "") .. tostring(d) end)
            set("readfile", function(p)
                local v = store[tostring(p)]
                if v == nil then error("file does not exist or is not a regular file", 2) end
                return v
            end)
            set("isfile", function(p) return store[tostring(p)] ~= nil end)
            set("delfile", function(p) store[tostring(p)] = nil end)
            set("makefolder", function(p) folders[tostring(p)] = true end)
            set("isfolder", function(p) return folders[tostring(p)] == true end)
            genv.KyubiVirtualFS = true
        else
            if need("isfile") and type(genv.readfile) == "function" then
                set("isfile", function(p) return (pcall(genv.readfile, p)) end)
            end
            if need("isfolder") and type(genv.listfiles) == "function" then
                set("isfolder", function(p) return (pcall(genv.listfiles, p)) end)
            end
            if need("makefolder") then set("makefolder", function() end) end
        end
        -- One write, read and delete now, so the player learns early that settings will be lost. Fails with the in-memory store, a missing function or a folder without permission.
        local saves = not genv.KyubiVirtualFS and pcall(function()
            local probe, text = "KyubiProbe.txt", tostring(os.time())
            genv.writefile(probe, text)
            local back = genv.readfile(probe)
            if type(genv.delfile) == "function" then pcall(genv.delfile, probe) end
            assert(back == text)
        end)
        if not saves and not genv.KyubiSaveWarned then
            genv.KyubiSaveWarned = true
            task.spawn(function()
                for _ = 1, 10 do -- SetCore throws until Roblox's own interface is ready
                    local shown = pcall(function()
                        game:GetService("StarterGui"):SetCore("SendNotification", {
                            Title = "Kyubi",
                            Text = "This executor cannot save files. Your settings last until you leave.",
                            Duration = 10,
                        })
                    end)
                    if shown then return end
                    task.wait(1)
                end
            end)
        end

        -- metatable hook built from the lower-level functions, when only hookmetamethod itself is missing
        if need("hookmetamethod") and type(genv.getrawmetatable) == "function" and (type(genv.setreadonly) == "function" or type(genv.make_writeable) == "function") then
            set("hookmetamethod", function(obj, name, fn)
                local mt = genv.getrawmetatable(obj)
                local old = rawget(mt, name)
                if type(genv.setreadonly) == "function" then genv.setreadonly(mt, false) else genv.make_writeable(mt) end
                rawset(mt, name, fn)
                if type(genv.setreadonly) == "function" then genv.setreadonly(mt, true) elseif genv.make_readonly then genv.make_readonly(mt) end
                return old
            end)
        end

        -- signals through connection lists
        if need("firesignal") and type(genv.getconnections) == "function" then
            set("firesignal", function(sig, ...)
                local args = table.pack(...)
                for _, c in ipairs(genv.getconnections(sig)) do
                    if c.Fire then pcall(c.Fire, c, table.unpack(args, 1, args.n))
                    elseif c.Function then task.spawn(c.Function, table.unpack(args, 1, args.n)) end
                end
            end)
        end
        if need("fireclickdetector") and type(genv.firesignal) == "function" then
            set("fireclickdetector", function(cd)
                pcall(genv.firesignal, cd.MouseClick, game:GetService("Players").LocalPlayer)
            end)
        end

        genv.KyubiCompatShims = shimmed
    end)
end
