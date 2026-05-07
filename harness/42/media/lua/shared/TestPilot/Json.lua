-- PZ Test Pilot — JSON (pure Lua, Kahlua-safe)
-- Self-contained encoder/decoder. PZ's built-in Json module is unavailable in B42.

local Json = {}

local function encodeString(s)
    s = s:gsub("\\", "\\\\")
    s = s:gsub('"', '\\"')
    s = s:gsub("\b", "\\b")
    s = s:gsub("\f", "\\f")
    s = s:gsub("\n", "\\n")
    s = s:gsub("\r", "\\r")
    s = s:gsub("\t", "\\t")
    return '"' .. s .. '"'
end

local encodeValue

local function isArray(t)
    local n = 0
    for k, _ in pairs(t) do
        if type(k) ~= "number" then return false end
        n = n + 1
    end
    if n == 0 then return false end
    for i = 1, n do
        if t[i] == nil then return false end
    end
    return true, n
end

encodeValue = function(v)
    local tv = type(v)
    if v == nil then return "null" end
    if tv == "boolean" then return v and "true" or "false" end
    if tv == "number" then
        if v ~= v then return "null" end
        if v == math.huge or v == -math.huge then return "null" end
        if v == math.floor(v) and math.abs(v) < 1e15 then
            return tostring(math.floor(v))
        end
        return tostring(v)
    end
    if tv == "string" then return encodeString(v) end
    if tv == "table" then
        local arr, n = isArray(v)
        if arr then
            local parts = {}
            for i = 1, n do parts[i] = encodeValue(v[i]) end
            return "[" .. table.concat(parts, ",") .. "]"
        end
        local parts = {}
        for k, val in pairs(v) do
            if type(k) == "string" or type(k) == "number" then
                parts[#parts + 1] = encodeString(tostring(k)) .. ":" .. encodeValue(val)
            end
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    return encodeString(tostring(v))
end

function Json.encode(value)
    local ok, result = pcall(encodeValue, value)
    if ok then return result end
    return nil, tostring(result)
end

-- Decoder
local pos
local src

local function skipWs()
    local _, e = src:find("^[ \t\r\n]+", pos)
    if e then pos = e + 1 end
end

local decodeValue

local function decodeString()
    pos = pos + 1
    local out = {}
    while pos <= #src do
        local c = src:sub(pos, pos)
        if c == '"' then
            pos = pos + 1
            return table.concat(out)
        elseif c == "\\" then
            local n = src:sub(pos + 1, pos + 1)
            if n == '"' then out[#out + 1] = '"'
            elseif n == "\\" then out[#out + 1] = "\\"
            elseif n == "/" then out[#out + 1] = "/"
            elseif n == "b" then out[#out + 1] = "\b"
            elseif n == "f" then out[#out + 1] = "\f"
            elseif n == "n" then out[#out + 1] = "\n"
            elseif n == "r" then out[#out + 1] = "\r"
            elseif n == "t" then out[#out + 1] = "\t"
            elseif n == "u" then
                local hex = src:sub(pos + 2, pos + 5)
                local code = tonumber(hex, 16) or 0
                if code < 128 then
                    out[#out + 1] = string.char(code)
                else
                    out[#out + 1] = "?"
                end
                pos = pos + 4
            else
                error("bad escape \\" .. n)
            end
            pos = pos + 2
        else
            out[#out + 1] = c
            pos = pos + 1
        end
    end
    error("unterminated string")
end

local function decodeNumber()
    local s, e = src:find("^%-?%d+%.?%d*[eE]?[%+%-]?%d*", pos)
    if not s then error("bad number at " .. pos) end
    local n = tonumber(src:sub(s, e))
    pos = e + 1
    return n
end

local function decodeArray()
    pos = pos + 1
    skipWs()
    local out = {}
    if src:sub(pos, pos) == "]" then pos = pos + 1; return out end
    while true do
        skipWs()
        out[#out + 1] = decodeValue()
        skipWs()
        local c = src:sub(pos, pos)
        if c == "," then pos = pos + 1
        elseif c == "]" then pos = pos + 1; return out
        else error("expected , or ] at " .. pos) end
    end
end

local function decodeObject()
    pos = pos + 1
    skipWs()
    local out = {}
    if src:sub(pos, pos) == "}" then pos = pos + 1; return out end
    while true do
        skipWs()
        if src:sub(pos, pos) ~= '"' then error("expected string key at " .. pos) end
        local k = decodeString()
        skipWs()
        if src:sub(pos, pos) ~= ":" then error("expected : at " .. pos) end
        pos = pos + 1
        skipWs()
        out[k] = decodeValue()
        skipWs()
        local c = src:sub(pos, pos)
        if c == "," then pos = pos + 1
        elseif c == "}" then pos = pos + 1; return out
        else error("expected , or } at " .. pos) end
    end
end

decodeValue = function()
    skipWs()
    local c = src:sub(pos, pos)
    if c == '"' then return decodeString() end
    if c == "{" then return decodeObject() end
    if c == "[" then return decodeArray() end
    if c == "t" and src:sub(pos, pos + 3) == "true" then pos = pos + 4; return true end
    if c == "f" and src:sub(pos, pos + 4) == "false" then pos = pos + 5; return false end
    if c == "n" and src:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil end
    if c == "-" or (c >= "0" and c <= "9") then return decodeNumber() end
    error("unexpected char '" .. c .. "' at " .. pos)
end

function Json.decode(str)
    if not str or str == "" then return nil, "empty input" end
    src = str
    pos = 1
    local ok, result = pcall(decodeValue)
    if ok then return result end
    return nil, tostring(result)
end

return Json
