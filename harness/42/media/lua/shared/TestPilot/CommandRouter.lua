-- PZ Test Pilot — Command Router
-- Central dispatch: command name → handler function → result.

local Log = require("TestPilot/Log")
local CommandRouter = {}

local handlers = {}

--- Register a single command handler.
--- Handler signature: function(params) -> resultTable
function CommandRouter.registerHandler(commandName, handlerFn)
    handlers[commandName] = handlerFn
    Log.debug("Router: registered '" .. commandName .. "'")
end

--- Register multiple handlers from a table { name = fn, ... }.
function CommandRouter.registerHandlers(handlerTable)
    for name, fn in pairs(handlerTable) do
        CommandRouter.registerHandler(name, fn)
    end
end

--- Dispatch a command table to its handler.
--- Returns a result table with id, status, data/error fields.
function CommandRouter.dispatch(commandTable)
    local action = commandTable.action or commandTable.command
    local cmdId = commandTable.id or "unknown"
    local params = commandTable.params or {}

    Log.info("Dispatch: " .. tostring(action) .. " (id=" .. cmdId .. ")")

    local response = {
        id = cmdId,
        command = action,
    }

    local handler = handlers[action]
    if not handler then
        response.status = "error"
        response.error = "Unknown command: " .. tostring(action)
        Log.error("Unknown command: " .. tostring(action))
        return response
    end

    local ok, result = pcall(handler, params)
    if ok then
        response.status = "ok"
        response.data = result
    else
        response.status = "error"
        response.error = tostring(result)
        Log.error("Command " .. tostring(action) .. " failed: " .. tostring(result))
    end

    return response
end

--- List all registered command names.
function CommandRouter.listCommands()
    local names = {}
    for name, _ in pairs(handlers) do
        table.insert(names, name)
    end
    table.sort(names)
    return names
end

return CommandRouter
