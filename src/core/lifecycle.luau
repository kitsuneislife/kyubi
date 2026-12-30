-- Connection tracking and the alive flag.
return function(hub)
    local connections = {}
    local function track(c) connections[#connections + 1] = c; return c end
    hub.Alive = true

    hub.connections = connections
    hub.track = track
end
