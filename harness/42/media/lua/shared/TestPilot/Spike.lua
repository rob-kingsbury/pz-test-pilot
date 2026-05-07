-- PZ Test Pilot — Phase 1 Spike
-- Tests core assumptions: file I/O, JSON, loadstring
-- DELETE THIS FILE after verification

local function runSpike()
    local results = {}

    -- Test 1: getFileWriter exists
    results.getFileWriter = type(getFileWriter) == "function"
    print("[TestPilot Spike] getFileWriter available: " .. tostring(results.getFileWriter))

    -- Test 2: getFileReader exists
    results.getFileReader = type(getFileReader) == "function"
    print("[TestPilot Spike] getFileReader available: " .. tostring(results.getFileReader))

    -- Test 3: fileExists exists
    results.fileExists = type(fileExists) == "function"
    print("[TestPilot Spike] fileExists available: " .. tostring(results.fileExists))

    -- Test 4: Write a file
    local writeOk = false
    local writeErr = nil
    local ok, err = pcall(function()
        local writer = getFileWriter("TestPilot/spike_test.txt", true, false)
        writer:writeln("hello from TestPilot spike")
        writer:close()
        writeOk = true
    end)
    if not ok then writeErr = tostring(err) end
    results.writeFile = writeOk
    results.writeError = writeErr
    print("[TestPilot Spike] Write file: " .. tostring(writeOk) .. (writeErr and (" error: " .. writeErr) or ""))

    -- Test 5: Read the file back
    local readOk = false
    local readContent = nil
    local readErr = nil
    ok, err = pcall(function()
        local reader = getFileReader("TestPilot/spike_test.txt", false)
        if reader then
            readContent = reader:readLine()
            reader:close()
            readOk = true
        else
            readErr = "getFileReader returned nil"
        end
    end)
    if not ok then readErr = tostring(err) end
    results.readFile = readOk
    results.readContent = readContent
    results.readError = readErr
    print("[TestPilot Spike] Read file: " .. tostring(readOk) .. " content: " .. tostring(readContent))

    -- Test 6: fileExists check
    local existsOk = false
    ok, err = pcall(function()
        existsOk = fileExists("TestPilot/spike_test.txt")
    end)
    results.fileExistsCheck = existsOk
    print("[TestPilot Spike] fileExists check: " .. tostring(existsOk))

    -- Test 7: Json module
    local jsonOk = false
    local jsonEncoded = nil
    local jsonDecoded = nil
    local jsonErr = nil
    ok, err = pcall(function()
        local Json = require("Json")
        results.jsonModuleType = type(Json)
        jsonEncoded = Json.Encode({test = true, number = 42})
        local decoded = Json.Decode(jsonEncoded)
        jsonDecoded = decoded and decoded.number == 42
        jsonOk = true
    end)
    if not ok then jsonErr = tostring(err) end
    results.jsonModule = jsonOk
    results.jsonEncoded = jsonEncoded
    results.jsonDecoded = jsonDecoded
    results.jsonError = jsonErr
    print("[TestPilot Spike] Json module: " .. tostring(jsonOk) .. " encoded: " .. tostring(jsonEncoded))

    -- Test 8: loadstring
    local loadstringOk = false
    local loadstringResult = nil
    local loadstringErr = nil
    ok, err = pcall(function()
        if type(loadstring) ~= "function" then
            loadstringErr = "loadstring is not a function, type: " .. type(loadstring)
            return
        end
        local fn, compileErr = loadstring("return 42")
        if fn then
            loadstringResult = fn()
            loadstringOk = (loadstringResult == 42)
        else
            loadstringErr = "compile error: " .. tostring(compileErr)
        end
    end)
    if not ok then loadstringErr = tostring(err) end
    results.loadstring = loadstringOk
    results.loadstringResult = loadstringResult
    results.loadstringError = loadstringErr
    print("[TestPilot Spike] loadstring: " .. tostring(loadstringOk) .. " result: " .. tostring(loadstringResult))

    -- Test 9: Overwrite-as-delete (soft delete)
    local deleteOk = false
    ok, err = pcall(function()
        local writer = getFileWriter("TestPilot/spike_test.txt", true, false)
        writer:close()
        -- Check if the file still "exists" but is empty
        local reader = getFileReader("TestPilot/spike_test.txt", false)
        if reader then
            local line = reader:readLine()
            reader:close()
            deleteOk = (line == nil) -- empty file should return nil on first readLine
        end
    end)
    results.softDelete = deleteOk
    print("[TestPilot Spike] Soft delete (overwrite empty): " .. tostring(deleteOk))

    -- Write results as JSON
    ok, err = pcall(function()
        local Json = require("Json")
        local jsonStr = Json.Encode(results)
        local writer = getFileWriter("TestPilot/spike_result.json", true, false)
        writer:writeln(jsonStr)
        writer:close()
        print("[TestPilot Spike] Results written to TestPilot/spike_result.json")
    end)
    if not ok then
        print("[TestPilot Spike] ERROR writing results: " .. tostring(err))
    end

    -- Summary
    local allPass = results.getFileWriter and results.getFileReader and results.writeFile
        and results.readFile and results.jsonModule and results.loadstring and results.softDelete
    print("[TestPilot Spike] ========================================")
    print("[TestPilot Spike] ALL TESTS PASSED: " .. tostring(allPass))
    print("[TestPilot Spike] ========================================")
end

Events.OnGameStart.Add(runSpike)
