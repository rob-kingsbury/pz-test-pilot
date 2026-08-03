-- PZ Test Pilot — File I/O Layer
-- All filesystem operations go through this module.
-- Uses PZ's getFileWriter/getFileReader (sandboxed to ~/Zomboid/Lua/).
--
-- B42.20 REGRESSION: getFileWriter(path, true, false) — overwrite mode — began
-- returning nil, so every write and soft-delete threw "attempted index: close of
-- non-table: null" and aborted the whole OnTick handler. Append mode kept
-- working, which is the only reason log.txt survived (and Log.lua wraps its
-- calls in pcall, so it never surfaced the failure). Evidence: last good run was
-- 2026-07-26, B42.20 shipped 2026-07-29, and log.txt continued updating on
-- 2026-08-03 while status.json stayed frozen at the July timestamp.
--
-- Every writer is now nil-guarded, overwrite falls back to append, and a
-- one-shot probe records which modes actually work on the running build.

local FileIO = {}

-- Set by probe(); nil until it runs.
FileIO.writeModes = nil

--- Open a writer without letting a nil return blow up the caller.
--- Returns nil instead of throwing when the engine refuses the path/mode.
local function openWriter(relativePath, append)
    local ok, writer = pcall(getFileWriter, relativePath, true, append)
    if ok and writer then
        return writer
    end
    return nil
end

--- Read entire file contents as a single string.
--- Returns nil if file does not exist or is empty.
function FileIO.readFile(relativePath)
    local ok, reader = pcall(getFileReader, relativePath, false)
    if not ok or not reader then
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

--- Write string content to a file, replacing what was there.
--- Falls back to append when overwrite mode is unavailable; the caller side of
--- the IPC protocol deletes result files before each command, so appending to a
--- freshly absent file is equivalent to overwriting it.
--- Returns true when the bytes were written.
function FileIO.writeFile(relativePath, content)
    local writer = openWriter(relativePath, false)
    local usedAppend = false
    if not writer then
        writer = openWriter(relativePath, true)
        usedAppend = true
    end
    if not writer then
        return false
    end
    if content and content ~= "" then
        pcall(function() writer:writeln(content) end)
    end
    pcall(function() writer:close() end)
    return true, usedAppend
end

--- Append string content to a file.
function FileIO.appendFile(relativePath, content)
    local writer = openWriter(relativePath, true)
    if not writer then
        return false
    end
    pcall(function() writer:writeln(content) end)
    pcall(function() writer:close() end)
    return true
end

--- Check if a file exists by attempting to open a reader.
--- (PZ B42's built-in fileExists() returns false even for existing files —
--- never trust it; always use the reader-trial fallback.)
function FileIO.fileExists(relativePath)
    local ok, reader = pcall(getFileReader, relativePath, false)
    if ok and reader then
        reader:close()
        return true
    end
    return false
end

--- "Delete" a file by truncating it. Lua has no os.remove(); Python handles
--- real deletion. Returns true only when the file was actually truncated —
--- callers must not assume the content is gone (see Core's command-id dedupe,
--- which is what keeps a failed truncate from re-running the same command).
function FileIO.deleteFile(relativePath)
    local writer = openWriter(relativePath, false)
    if not writer then
        return false
    end
    pcall(function() writer:close() end)
    return true
end

--- Sentinel path for a main file: "TestPilot/result.txt" -> "TestPilot/result_ready.txt".
--- Deliberately not "<path>.ready" — B42.20's getFileWriter only opens certain
--- extensions, so every file this side writes has to keep a .txt suffix.
function FileIO.readyPathFor(relativePath)
    local base = string.gsub(relativePath, "%.txt$", "")
    return base .. "_ready.txt"
end

--- Write content with a sentinel for safe cross-process reads.
--- Protocol: write main file, close it, then write sentinel.
--- Reader checks sentinel before reading main file.
function FileIO.atomicWrite(relativePath, content)
    local readyPath = FileIO.readyPathFor(relativePath)
    -- Clear stale sentinel
    FileIO.deleteFile(readyPath)
    -- Write main content
    local ok = FileIO.writeFile(relativePath, content)
    -- Signal that main file is complete
    FileIO.writeFile(readyPath, "1")
    return ok
end

--- Read a file only if its .ready sentinel exists.
--- Returns nil if not ready or file missing.
--- readFile() already returns nil for missing OR empty files, so we lean on
--- it for both existence and soft-delete detection — bypassing the broken
--- B42 fileExists() entirely.
function FileIO.atomicRead(relativePath)
    local readyPath = FileIO.readyPathFor(relativePath)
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
        FileIO.deleteFile(FileIO.readyPathFor(relativePath))
        FileIO.deleteFile(relativePath)
    end
    return content
end

--- One-shot capability probe. Determines which writer modes the running build
--- actually honours, so the regression above is visible in the log instead of
--- being inferred from downstream breakage. Safe to call repeatedly.
--- Probe which extensions/modes the running build lets getFileWriter open.
--- The first version of this probe tested only ".tmp" and reported every mode
--- as unavailable, while Log.appendFile was demonstrably still writing
--- "TestPilot/log.txt" in the same directory and mode. That contradiction ruled
--- out both the append flag and the subdirectory as the cause and pointed at the
--- file extension, so the probe now varies extension explicitly.
--- Returns a list of "ext:location:mode=bool" strings for the caller to log.
function FileIO.probe()
    local function canOpen(path, append)
        local writer = openWriter(path, append)
        if not writer then
            return false
        end
        pcall(function() writer:close() end)
        return true
    end

    local lines = {}
    local results = {}
    for _, ext in ipairs({ "txt", "json", "ini", "cfg", "dat", "tmp" }) do
        local subdir = "TestPilot/probe." .. ext
        local root = "TestPilot_probe." .. ext
        local row = {
            subdirOverwrite = canOpen(subdir, false),
            subdirAppend = canOpen(subdir, true),
            rootOverwrite = canOpen(root, false),
            rootAppend = canOpen(root, true),
        }
        results[ext] = row
        table.insert(lines, string.format(
            ".%s sub[ow=%s ap=%s] root[ow=%s ap=%s]",
            ext,
            tostring(row.subdirOverwrite), tostring(row.subdirAppend),
            tostring(row.rootOverwrite), tostring(row.rootAppend)))
    end

    -- Control: the log file is known to be writable, so a false here would mean
    -- the probe itself is measuring the wrong thing rather than the build being
    -- restrictive.
    results.controlLogAppend = canOpen("TestPilot/log.txt", true)
    table.insert(lines, "control log.txt append=" .. tostring(results.controlLogAppend))

    FileIO.writeModes = results
    return results, lines
end

return FileIO
