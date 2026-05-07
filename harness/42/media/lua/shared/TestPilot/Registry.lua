-- PZ Test Pilot — Function Registry
-- Named function storage + loadstring-based snippet compilation.
-- Serves as both the call_function backend and the loadstring fallback.

local Log = require("TestPilot/Log")
local Registry = {}

local functions = {}
local snippets = {}

--- Register a callable function by name.
function Registry.register(name, fn)
    if type(fn) ~= "function" then
        Log.warn("Registry.register: '" .. name .. "' is not a function")
        return false
    end
    functions[name] = fn
    Log.info("Registry: registered '" .. name .. "'")
    return true
end

--- Unregister a function.
function Registry.unregister(name)
    functions[name] = nil
end

--- Call a registered function by name.
--- Returns ok, result.
function Registry.call(name, args)
    local fn = functions[name]
    if not fn then
        return false, "No registered function: " .. tostring(name)
    end
    return pcall(fn, args)
end

--- Pre-compile a Lua code string into a callable snippet.
function Registry.registerSnippet(name, code)
    if not Registry.hasLoadstring() then
        return false, "loadstring unavailable"
    end
    local fn, err = loadstring(code)
    if fn then
        snippets[name] = fn
        Log.info("Registry: compiled snippet '" .. name .. "'")
        return true
    end
    Log.warn("Registry: failed to compile '" .. name .. "': " .. tostring(err))
    return false, err
end

--- Execute a named snippet.
function Registry.runSnippet(name, args)
    local fn = snippets[name]
    if not fn then
        return false, "No registered snippet: " .. tostring(name)
    end
    return pcall(fn, args)
end

--- Check if loadstring is available.
function Registry.hasLoadstring()
    return type(loadstring) == "function"
end

--- List all registered names (for debugging).
function Registry.list()
    local names = {}
    for name, _ in pairs(functions) do
        table.insert(names, name)
    end
    for name, _ in pairs(snippets) do
        table.insert(names, "snippet:" .. name)
    end
    return names
end

return Registry
