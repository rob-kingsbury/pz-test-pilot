-- PZ Test Pilot — Client Initialization
-- Hooks into PZ events, loads command modules, starts the harness.

local Core = require("TestPilot/Core")
local CommandRouter = require("TestPilot/CommandRouter")
local Log = require("TestPilot/Log")

local CmdInventory = require("TestPilot/CmdInventory")
local CmdWorld = require("TestPilot/CmdWorld")
local CmdGameState = require("TestPilot/CmdGameState")
local CmdMod = require("TestPilot/CmdMod")
local CmdDeadwireSmoke = require("TestPilot/CmdDeadwireSmoke")

local function onGameStart()
    Log.info("Client Init: registering command handlers")

    CommandRouter.registerHandlers(CmdInventory.getHandlers())
    CommandRouter.registerHandlers(CmdWorld.getHandlers())
    CommandRouter.registerHandlers(CmdGameState.getHandlers())
    CommandRouter.registerHandlers(CmdMod.getHandlers())
    CommandRouter.registerHandlers(CmdDeadwireSmoke.getHandlers())

    Core.start()
end

local function onTick()
    Core.onTick()
end

Events.OnGameStart.Add(onGameStart)
Events.OnTick.Add(onTick)

Log.info("PZ Test Pilot client module loaded")
