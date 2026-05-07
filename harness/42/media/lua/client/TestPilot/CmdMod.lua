-- PZ Test Pilot — Mod Interaction Commands
-- run_lua, get_global, call_function, get_moddata, set_sandbox_var

local Log = require("TestPilot/Log")
local Registry = require("TestPilot/Registry")
local CmdMod = {}

local handlers = {}

--- run_lua: { code = "return getPlayer():getX()" }
---     or: { snippet = "mySnippetName" }
handlers.run_lua = function(params)
    -- Path 1: Named snippet from registry
    if params.snippet then
        local ok, result = Registry.runSnippet(params.snippet, params.args)
        if ok then
            return { result = result }
        end
        error("Snippet '" .. params.snippet .. "' failed: " .. tostring(result))
    end

    -- Path 2: Inline code via loadstring
    local code = params.code or error("run_lua requires 'code' or 'snippet'")

    if not Registry.hasLoadstring() then
        error("loadstring unavailable. Use 'snippet' or 'call_function' instead.")
    end

    -- Auto-wrap with "return" if the code looks like an expression
    local wrappedCode = code
    if not code:match("^%s*return%s")
        and not code:match("^%s*local%s")
        and not code:match("^%s*for%s")
        and not code:match("^%s*if%s")
        and not code:match("^%s*while%s")
        and not code:match("^%s*function%s") then
        wrappedCode = "return " .. code
    end

    local fn, compileErr = loadstring(wrappedCode)
    if not fn then
        -- Try without the return wrapper
        fn, compileErr = loadstring(code)
    end
    if not fn then
        error("Lua compile error: " .. tostring(compileErr))
    end

    local ok, result = pcall(fn)
    if not ok then
        error("Lua runtime error: " .. tostring(result))
    end

    -- Make result JSON-serializable
    local resultType = type(result)
    if resultType == "nil" or resultType == "boolean"
        or resultType == "number" or resultType == "string"
        or resultType == "table" then
        return { result = result }
    end
    return { result = tostring(result), resultType = resultType }
end

--- get_global: { path = "SandboxVars.MyMod.Setting1" }
handlers.get_global = function(params)
    local path = params.path or params.name or error("get_global requires 'path'")
    local parts = {}
    for part in path:gmatch("[^%.]+") do
        table.insert(parts, part)
    end

    local current = _G
    for _, part in ipairs(parts) do
        if type(current) ~= "table" then
            return { exists = false, path = path, error = "Non-table at '" .. part .. "'" }
        end
        current = current[part]
        if current == nil then
            return { exists = false, path = path }
        end
    end

    local valType = type(current)
    if valType == "table" then
        local keys = {}
        for k, v in pairs(current) do
            table.insert(keys, { key = tostring(k), type = type(v) })
        end
        return { exists = true, path = path, type = "table", keys = keys }
    elseif valType == "function" then
        return { exists = true, path = path, type = "function" }
    end
    return { exists = true, path = path, type = valType, value = current }
end

--- call_function: { path = "MyMod.doThing", args = [...] }
handlers.call_function = function(params)
    local path = params.path or params.name or error("call_function requires 'path'")
    local args = params.args or {}

    -- Check registry first
    local ok, result = Registry.call(path, args)
    if ok then
        return { result = result }
    end

    -- Try as a global function path
    local parts = {}
    for part in path:gmatch("[^%.]+") do
        table.insert(parts, part)
    end

    local current = _G
    for i = 1, #parts - 1 do
        current = current[parts[i]]
        if current == nil then
            error("Function path not found: " .. path)
        end
    end

    local fn = current[parts[#parts]]
    if type(fn) ~= "function" then
        error("'" .. path .. "' is not a function (type: " .. type(fn) .. ")")
    end

    local callOk, callResult
    if #args > 0 then
        callOk, callResult = pcall(fn, unpack(args))
    else
        callOk, callResult = pcall(fn)
    end

    if callOk then
        return { result = callResult }
    end
    error("Function call failed: " .. tostring(callResult))
end

--- get_moddata: { key = "MyMod" }
handlers.get_moddata = function(params)
    local key = params.key or error("get_moddata requires 'key'")
    local modData = getGameTime():getModData()
    local data = modData[key]
    if data == nil then
        return { exists = false, key = key }
    end
    return { exists = true, key = key, data = data }
end

--- set_sandbox_var: { var = "MyMod.MySetting", value = 42 }
handlers.set_sandbox_var = function(params)
    local varPath = params.var or error("set_sandbox_var requires 'var'")
    local value = params.value

    local parts = {}
    for part in varPath:gmatch("[^%.]+") do
        table.insert(parts, part)
    end
    if #parts ~= 2 then
        error("set_sandbox_var expects 'ModName.VarName' format, got: " .. varPath)
    end

    local modName, varName = parts[1], parts[2]
    if not SandboxVars[modName] then
        SandboxVars[modName] = {}
    end

    local oldValue = SandboxVars[modName][varName]
    SandboxVars[modName][varName] = value

    return { var = varPath, oldValue = oldValue, newValue = value }
end

function CmdMod.getHandlers()
    return handlers
end

return CmdMod
