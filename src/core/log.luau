-- The hub's print and warn, and the debug log behind them: hub.recorder (the last lines, in memory),
-- hub.logFiles (this session's folder) and hub.saveLog. Files stay on this computer (PRV-4).
local LogFiles = require("./log-files")
local Recorder = require("./recorder")
local Redact = require("./redact")

-- The console is OFF, so there is nothing for another script to read. Set it to true here (only here, no
-- getgenv switch) while debugging.
local HUB_OUTPUT = false
local SNAPSHOT_SECONDS = 300 -- how far back a snapshot goes
-- Files of older versions. They could hold names, so they go.
local OLD_FILES = { "KyubiHub_log.txt", "KyubiCalamity_events.log" }

return function(hub)
    local Players = game:GetService("Players")
    local rawPrint, rawWarn = print, warn
    local started = os.clock()
    local function clock() return os.clock() - started end
    -- env.luau's in-memory store is no disk: the log must not claim to be saved there
    local virtual = type(getgenv) == "function" and getgenv().KyubiVirtualFS == true
    local function available(fn) return not virtual and type(fn) == "function" and fn or nil end

    local redact = Redact.new()
    local seen = setmetatable({}, { __mode = "k" })
    local function learn(player)
        if player and not seen[player] then
            seen[player] = true
            redact:learn({ name = player.Name, displayName = player.DisplayName, userId = player.UserId })
        end
    end
    local function clean(text)
        learn(Players.LocalPlayer)
        for _, player in ipairs(Players:GetPlayers()) do learn(player) end
        return redact:clean(text)
    end

    local recorder = Recorder.new({ clock = clock, epoch = os.time(), clean = clean })
    local files = LogFiles.new({
        fs = {
            write = available(writefile),
            append = available(appendfile),
            list = available(listfiles),
            delete = available(delfile),
            deleteFolder = available(delfolder),
            makeFolder = available(makefolder),
            isFolder = available(isfolder),
            isFile = available(isfile),
        },
        clock = clock,
        stamp = os.date("!%Y-%m-%d_%H-%M-%S"),
    })

    if available(isfile) and available(delfile) then
        for _, path in ipairs(OLD_FILES) do
            pcall(function() if isfile(path) then delfile(path) end end) -- file functions may fail
        end
    end

    local function join(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
        return table.concat(parts, " ")
    end
    function hub.print(...)
        if HUB_OUTPUT then rawPrint(...) end
        recorder:log("info", "script", join(...))
    end
    function hub.warn(...)
        if HUB_OUTPUT then rawWarn(...) end
        recorder:log("warn", "script", join(...))
    end

    hub.recorder = recorder
    hub.logFiles = files
    hub.cleanText = clean
    hub.logClock = clock
    -- Writes what waits for the disk. Called about once a second; `now` skips the wait, for the end of a session.
    function hub.saveLog(now)
        files:add(recorder:drain())
        local kind, why = recorder:takeFlag()
        if kind and files:canSnapshot(kind) then
            local lines = recorder:lines({ since = clock() - SNAPSHOT_SECONDS })
            files:snapshot(kind, ("Snapshot (%s): %s\nThe last %d minutes, UTC\n\n%s\n"):format(
                kind, why, SNAPSHOT_SECONDS / 60, table.concat(lines, "\n")))
        end
        files:flush(now)
    end
end
