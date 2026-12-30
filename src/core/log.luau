-- The hub's print and warn. Silent unless HUB_OUTPUT is true.
return function(hub)
    -- Output is OFF: nothing the hub prints reaches the console or a file, so there is nothing for another script to read.
    -- Set HUB_OUTPUT = true here (only here, no getgenv switch) while debugging: console plus KyubiHub_log.txt (last 400 lines).
    local HUB_OUTPUT = false
    local rawPrint = print
    local warn = HUB_OUTPUT and warn or function() end -- same switch as print: nothing from the hub reaches the console unless HUB_OUTPUT is true
    local LOG_FILE = "KyubiHub_log.txt"
    local logBuf = {}
    if isfile and readfile and isfile(LOG_FILE) then
        if HUB_OUTPUT then
            local okR, old = pcall(readfile, LOG_FILE)
            if okR and type(old) == "string" then
                for line in old:gmatch("[^\n]+") do logBuf[#logBuf + 1] = line end
                while #logBuf > 300 do table.remove(logBuf, 1) end
            end
        elseif delfile then
            pcall(delfile, LOG_FILE)
        elseif writefile then
            pcall(writefile, LOG_FILE, "")
        end
    end
    local function print(...)
        if not HUB_OUTPUT then return end
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
        local text = table.concat(parts, " ")
        rawPrint(text)
        logBuf[#logBuf + 1] = os.date("%X") .. " " .. text
        while #logBuf > 400 do table.remove(logBuf, 1) end
        if writefile then pcall(writefile, LOG_FILE, table.concat(logBuf, "\n")) end
    end
    print("---- KyubiHub started | place " .. tostring(game.PlaceId) .. " | job " .. tostring(game.JobId))

    hub.warn = warn
    hub.print = print
end
