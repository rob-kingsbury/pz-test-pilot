-- PZ Test Pilot — Game State Commands

local Log = require("TestPilot/Log")
local Registry = require("TestPilot/Registry")
local CmdGameState = {}

local function getPlayer()
    local p = getSpecificPlayer(0)
    if not p then error("No player character found") end
    return p
end

local handlers = {}

--- get_status: comprehensive game state snapshot
handlers.get_status = function(params)
    local player = getPlayer()
    local gt = getGameTime()
    return {
        player = {
            x = player:getX(),
            y = player:getY(),
            z = player:getZ(),
            health = player:getBodyDamage():getOverallBodyHealth(),
            godmode = player:isGodMod(),
            invisible = player:isInvisible(),
        },
        world = {
            hour = gt:getTimeOfDay(),
            day = gt:getNightsSurvived(),
            month = gt:getMonth(),
            year = gt:getYear(),
        },
        harness = {
            version = "0.1.0",
            loadstring_available = Registry.hasLoadstring(),
            commands = require("TestPilot/CommandRouter").listCommands(),
        },
    }
end

--- set_godmode: { enabled = true }
handlers.set_godmode = function(params)
    local enabled = params.enabled
    if enabled == nil then enabled = true end
    getPlayer():setGodMod(enabled)
    return { godmode = enabled }
end

--- set_invisible: { enabled = true }
handlers.set_invisible = function(params)
    local enabled = params.enabled
    if enabled == nil then enabled = true end
    getPlayer():setInvisible(enabled)
    return { invisible = enabled }
end

--- advance_time: { hours = 6 }
handlers.advance_time = function(params)
    local hours = params.hours or error("advance_time requires 'hours'")
    local gt = getGameTime()
    local prevHour = gt:getTimeOfDay()
    local targetHour = prevHour + hours

    local newHour = targetHour % 24
    gt:setTimeOfDay(newHour)

    if targetHour >= 24 then
        local daysToAdd = math.floor(targetHour / 24)
        gt:setNightsSurvived(gt:getNightsSurvived() + daysToAdd)
    end

    return {
        previousHour = prevHour,
        newHour = gt:getTimeOfDay(),
        day = gt:getNightsSurvived(),
    }
end

function CmdGameState.getHandlers()
    return handlers
end

return CmdGameState
