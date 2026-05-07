-- PZ Test Pilot — Logging
-- Console + file logging with in-memory ring buffer for get_log command.

local FileIO = require("TestPilot/FileIO")
local Log = {}

local LOG_PATH = "TestPilot/log.txt"
local BUFFER_MAX = 500
local buffer = {}
local bufferIndex = 0

local LEVELS = { DEBUG = 0, INFO = 1, WARN = 2, ERROR = 3 }
Log.level = LEVELS.INFO

function Log.setLevel(levelName)
    Log.level = LEVELS[levelName] or LEVELS.INFO
end

local function doLog(levelName, msg)
    local levelVal = LEVELS[levelName] or 0
    if levelVal < Log.level then return end

    local entry = "[TestPilot][" .. levelName .. "] " .. tostring(msg)

    -- Console
    print(entry)

    -- File (append)
    pcall(FileIO.appendFile, LOG_PATH, entry)

    -- Ring buffer
    bufferIndex = (bufferIndex % BUFFER_MAX) + 1
    buffer[bufferIndex] = { line = entry, index = bufferIndex }
end

function Log.debug(msg) doLog("DEBUG", msg) end
function Log.info(msg)  doLog("INFO", msg) end
function Log.warn(msg)  doLog("WARN", msg) end
function Log.error(msg) doLog("ERROR", msg) end

--- Return the last N log entries.
function Log.getRecent(count)
    count = count or BUFFER_MAX
    local result = {}
    local total = math.min(count, #buffer)
    for i = 1, total do
        local idx = ((bufferIndex - total + i - 1) % BUFFER_MAX) + 1
        if buffer[idx] then
            table.insert(result, buffer[idx].line)
        end
    end
    return result
end

--- Clear the log file and buffer.
function Log.clear()
    buffer = {}
    bufferIndex = 0
    pcall(FileIO.writeFile, LOG_PATH, "")
end

return Log
