-- PZ Test Pilot — File I/O Layer
-- All filesystem operations go through this module.
-- Uses PZ's getFileWriter/getFileReader (sandboxed to ~/Zomboid/Lua/).

local FileIO = {}

--- Read entire file contents as a single string.
--- Returns nil if file does not exist or is empty.
function FileIO.readFile(relativePath)
    local reader = getFileReader(relativePath, false)
    if not reader then
        return nil
    end
    local lines = {}
    local line = reader:readLine()
    while line ~= nil do
        table.insert(lines, line)
        line = reader:readLine()
    end
    reader:close()
    if #lines == 0 then
        return nil
    end
    return table.concat(lines, "\n")
end

--- Write string content to a file (overwrites).
function FileIO.writeFile(relativePath, content)
    local writer = getFileWriter(relativePath, true, false)
    if content and content ~= "" then
        writer:writeln(content)
    end
    writer:close()
end

--- Append string content to a file.
function FileIO.appendFile(relativePath, content)
    local writer = getFileWriter(relativePath, true, true)
    writer:writeln(content)
    writer:close()
end

--- Check if a file exists by attempting to open a reader.
--- (PZ B42's built-in fileExists() returns false even for existing files —
--- never trust it; always use the reader-trial fallback.)
function FileIO.fileExists(relativePath)
    local reader = getFileReader(relativePath, false)
    if reader then
        reader:close()
        return true
    end
    return false
end

--- "Delete" a file by overwriting with empty content.
--- Lua has no os.remove(); Python handles real deletion.
function FileIO.deleteFile(relativePath)
    local writer = getFileWriter(relativePath, true, false)
    writer:close()
end

--- Write content with a .ready sentinel for safe cross-process reads.
--- Protocol: write main file, close it, then write sentinel.
--- Reader checks sentinel before reading main file.
function FileIO.atomicWrite(relativePath, content)
    local readyPath = relativePath .. ".ready"
    -- Clear stale sentinel
    FileIO.deleteFile(readyPath)
    -- Write main content
    FileIO.writeFile(relativePath, content)
    -- Signal that main file is complete
    FileIO.writeFile(readyPath, "1")
end

--- Read a file only if its .ready sentinel exists.
--- Returns nil if not ready or file missing.
--- readFile() already returns nil for missing OR empty files, so we lean on
--- it for both existence and soft-delete detection — bypassing the broken
--- B42 fileExists() entirely.
function FileIO.atomicRead(relativePath)
    local readyPath = relativePath .. ".ready"
    local sentinel = FileIO.readFile(readyPath)
    if not sentinel or sentinel == "" then
        return nil
    end
    return FileIO.readFile(relativePath)
end

--- Read then consume: read file, soft-delete both sentinel and main file.
function FileIO.atomicConsume(relativePath)
    local content = FileIO.atomicRead(relativePath)
    if content then
        FileIO.deleteFile(relativePath .. ".ready")
        FileIO.deleteFile(relativePath)
    end
    return content
end

return FileIO
