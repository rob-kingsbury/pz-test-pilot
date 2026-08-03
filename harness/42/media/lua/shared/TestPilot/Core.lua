-- PZ Test Pilot — Core Poll Loop
-- The engine: polls for commands, dispatches, writes results, heartbeat.

local FileIO = require("TestPilot/FileIO")
local Json = require("TestPilot/Json")
local Log = require("TestPilot/Log")
local CommandRouter = require("TestPilot/CommandRouter")
local Registry = require("TestPilot/Registry")

local Core = {}

-- IPC paths (relative to ~/Zomboid/Lua/).
-- These are .txt, not .json: on B42.20 getFileWriter refuses to open .json (and
-- .tmp) while .txt continues to work, which is what broke the harness. The
-- contents are still JSON; only the extension changed. Sentinels are
-- "<name>_ready.txt" rather than "<name>.txt.ready" so that every file the Lua
-- side writes ends in .txt.
local COMMAND_PATH = "TestPilot/command.txt"
local RESULT_PATH  = "TestPilot/result.txt"
local STATUS_PATH  = "TestPilot/status.txt"

-- Poll configuration
local POLL_INTERVAL   = 5     -- Check every N ticks (~6 polls/sec at 30 TPS)
local STATUS_INTERVAL = 200   -- Heartbeat every ~7 seconds
local tickCounter     = 0
local statusCounter   = 0
local active          = false
local VERSION         = "0.1.0"

-- Truncating a consumed command file can fail (see the B42.20 note in FileIO),
-- which would otherwise make the poll loop re-dispatch the same command every
-- interval forever. Tracking the last id makes consumption idempotent whether
-- or not the file was actually cleared.
local lastCommandId   = nil

-- Pending wait state (for wait_ticks, wait_seconds, wait_condition)
local pendingWait = nil

--- Initialize the harness. Called once from Init.lua on OnGameStart.
function Core.start()
    if active then return end
    active = true
    Log.info("PZ Test Pilot v" .. VERSION .. " starting")
    Log.info("loadstring available: " .. tostring(Registry.hasLoadstring()))

    -- B42.20 broke getFileWriter for the IPC files; record exactly which
    -- extensions/modes this build allows so a future regression shows up here
    -- rather than as silent IPC failure.
    local _, probeLines = FileIO.probe()
    for _, line in ipairs(probeLines) do
        Log.info("probe " .. line)
    end

    -- Clean stale IPC files from prior session
    FileIO.deleteFile(COMMAND_PATH)
    FileIO.deleteFile(FileIO.readyPathFor(COMMAND_PATH))
    FileIO.deleteFile(RESULT_PATH)
    FileIO.deleteFile(FileIO.readyPathFor(RESULT_PATH))

    -- Write initial status
    Core.writeStatus("ready")
    Log.info("Harness ready. Polling " .. COMMAND_PATH)
end

--- Stop the harness.
function Core.stop()
    active = false
    Core.writeStatus("stopped")
    Log.info("Harness stopped")
end

--- The main OnTick handler.
function Core.onTick()
    if not active then return end

    tickCounter = tickCounter + 1
    statusCounter = statusCounter + 1

    -- Process pending wait every tick (not just on poll interval)
    if pendingWait then
        local done = Core.processPendingWait()
        if not done then return end
    end

    -- Heartbeat
    if statusCounter >= STATUS_INTERVAL then
        statusCounter = 0
        Core.writeStatus("ready")
    end

    -- Poll for commands
    if tickCounter >= POLL_INTERVAL then
        tickCounter = 0
        Core.pollCommand()
    end
end

--- Poll for and process a command file.
function Core.pollCommand()
    local raw = FileIO.atomicConsume(COMMAND_PATH)
    if not raw then return end

    Log.debug("Raw command: " .. raw)

    local commandTable, err = Json.decode(raw)
    if not commandTable then
        Log.error("Failed to decode command JSON: " .. tostring(err))
        Core.writeResult({
            id = "unknown",
            command = "unknown",
            status = "error",
            error = "Invalid JSON: " .. tostring(err),
        })
        return
    end

    if commandTable.id and commandTable.id == lastCommandId then
        return
    end
    lastCommandId = commandTable.id

    local result = CommandRouter.dispatch(commandTable)

    -- If the command set up a pending wait, defer the result
    if pendingWait then
        pendingWait.resultTemplate = result
        return
    end

    Core.writeResult(result)
end

--- Write a result file using the sentinel protocol.
function Core.writeResult(resultTable)
    local tick = 0
    if getGameTime then
        local gt = getGameTime()
        if gt and gt.getWorldAgeHours then
            tick = gt:getWorldAgeHours()
        end
    end
    resultTable.tick = tick

    local jsonStr, err = Json.encode(resultTable)
    if not jsonStr then
        Log.error("Failed to encode result: " .. tostring(err))
        jsonStr = '{"status":"error","error":"JSON encode failed"}'
    end
    FileIO.atomicWrite(RESULT_PATH, jsonStr)
    Log.debug("Result written for: " .. tostring(resultTable.command))
end

--- Write a status heartbeat.
function Core.writeStatus(state)
    local player = getSpecificPlayer and getSpecificPlayer(0) or nil
    local playerPos = nil
    if player then
        playerPos = {
            x = player:getX(),
            y = player:getY(),
            z = player:getZ(),
        }
    end

    local tick = 0
    if getGameTime then
        local gt = getGameTime()
        if gt and gt.getWorldAgeHours then
            tick = gt:getWorldAgeHours()
        end
    end

    local statusTable = {
        status = state,
        version = VERSION,
        loadstring = Registry.hasLoadstring(),
        commands = CommandRouter.listCommands(),
        tick = tick,
        player_pos = playerPos,
    }
    local jsonStr = Json.encode(statusTable) or '{"status":"' .. state .. '"}'
    FileIO.atomicWrite(STATUS_PATH, jsonStr)
end

--- Process a pending wait. Returns true when wait is complete.
function Core.processPendingWait()
    local w = pendingWait
    if not w then return true end

    if w.type == "ticks" then
        w.remaining = w.remaining - 1
        if w.remaining <= 0 then
            local result = w.resultTemplate
            result.status = "ok"
            result.data = { waited = w.total }
            Core.writeResult(result)
            pendingWait = nil
            return true
        end
        return false

    elseif w.type == "seconds" then
        w.ticksRemaining = w.ticksRemaining - 1
        if w.ticksRemaining <= 0 then
            local result = w.resultTemplate
            result.status = "ok"
            result.data = { waited_seconds = w.seconds }
            Core.writeResult(result)
            pendingWait = nil
            return true
        end
        return false

    elseif w.type == "condition" then
        w.ticksRemaining = w.ticksRemaining - 1
        -- Try evaluating the condition
        if w.conditionFn then
            local ok, condResult = Registry.call(w.conditionFn, w.conditionArgs)
            if ok and condResult then
                local result = w.resultTemplate
                result.status = "ok"
                result.data = { condition_met = true }
                Core.writeResult(result)
                pendingWait = nil
                return true
            end
        end
        if w.ticksRemaining <= 0 then
            local result = w.resultTemplate
            result.status = "error"
            result.error = "wait_condition timed out after " .. w.timeoutSeconds .. "s"
            Core.writeResult(result)
            pendingWait = nil
            return true
        end
        return false
    end

    -- Unknown wait type — clear it
    pendingWait = nil
    return true
end

--- Called by timing command handlers to set up a pending wait.
function Core.setPendingWait(waitSpec)
    pendingWait = waitSpec
end

return Core
