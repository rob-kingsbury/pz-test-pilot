-- PZ Test Pilot — Server Initialization
-- Placeholder for future multiplayer/dedicated server support.

local Log = require("TestPilot/Log")

local function onServerStarted()
    Log.info("PZ Test Pilot server module loaded (passive mode)")
end

Events.OnServerStarted.Add(onServerStarted)
