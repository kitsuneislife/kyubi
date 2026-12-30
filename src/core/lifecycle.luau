-- Connection tracking, the alive flag and the GUI parent.
return function(hub)
    local function guiParent()
        if typeof(gethui) == "function" then return gethui() end
        return game:GetService("CoreGui")
    end

    local connections = {}
    local function track(c) connections[#connections + 1] = c; return c end
    hub.Alive = true

    hub.guiParent = guiParent
    hub.connections = connections
    hub.track = track
end
