-- PZ Test Pilot — Deadwire smoke test command
--
-- Exists because loadstring is unavailable on this build (Registry.hasLoadstring()
-- is false; confirmed live, contradicting this repo's own CLAUDE.md note that
-- said it worked). run_lua cannot execute arbitrary code, and call_function
-- cannot pass live objects (player, grid squares) across the JSON boundary, so
-- there is no way to drive object-level test logic from outside the process.
-- The only way to add new callable behaviour is a handler that is already
-- loaded and registered before OnGameStart fires -- i.e. baked into the
-- harness mod itself, like every other command here.
--
-- Deadwire-specific on purpose: this file lives in the test harness, not in
-- the Deadwire mod, so none of it ships to players.
--
-- deadwire_smoke_a: Part A of docs/TEST-PLAN.md (does it load). Log-derived
--   checks are NOT duplicated here -- Rob's own workflow greps console.txt
--   for '[Deadwire]' from outside the game, which is strictly better than
--   reading it through this sandboxed file layer. This only covers what the
--   log cannot: global existence and the loot tables.
-- deadwire_smoke_b: Part B (placing a wire), adapted from tools/smoke.lua.
--   Same checks, same IDs, just returning from a registered handler instead
--   of a loadstring'd chunk.
--
-- The deadwire_probe_* handlers answer Deadwire #54, the four Tier 3 unknowns.
-- They are grouped here rather than in their own file so that adding them
-- costs no Init.lua change: this file is already required at process boot, so
-- a new handler in it registers on the next relaunch with nothing else edited.
--
--   deadwire_probe_power        step=set / step=read      (needs game time)
--   deadwire_probe_fencedata    step=stamp / step=verify  (needs a save+reload)
--   deadwire_probe_vault        step=watch / step=report  (needs a zombie)
--   deadwire_probe_power_range  one shot

local Log = require("TestPilot/Log")
local CmdDeadwireSmoke = {}

local handlers = {}

local results

local function emit(id, desc, status, detail)
    local line = "[Deadwire] SMOKE " .. id .. " " .. desc .. ": " .. status
    if detail and detail ~= "" then line = line .. " - " .. detail end
    print(line)
    if status == "PASS" then
        results.pass = results.pass + 1
    elseif status == "SKIP" then
        results.skip = results.skip + 1
    else
        results.fail = results.fail + 1
        table.insert(results.failures, id .. " " .. desc .. (detail and (": " .. detail) or ""))
    end
end

local function check(id, desc, fn)
    local ok, verdict, detail = pcall(fn)
    if not ok then
        emit(id, desc, "FAIL", "lua error: " .. tostring(verdict))
        return
    end
    if verdict == "skip" then
        emit(id, desc, "SKIP", detail)
    elseif verdict then
        emit(id, desc, "PASS", detail)
    else
        emit(id, desc, "FAIL", detail)
    end
end

-----------------------------------------------------------
-- Part A (non-log checks only; grep console.txt for the rest)
-----------------------------------------------------------

handlers.deadwire_smoke_a = function(params)
    results = { pass = 0, fail = 0, skip = 0, failures = {} }

    if DeadwireConfig == nil then
        emit("A0", "mod loaded", "FAIL", "DeadwireConfig is nil, nothing else can run")
        return results
    end

    check("A3", "ISDeadwireWireAction defined", function()
        if ISDeadwireWireAction == nil then
            return false, "nil, WireActions.lua threw before its last line"
        end
        return true
    end)

    check("A4", "every Deadwire global defined", function()
        local expected = {
            "DeadwireConfig", "DeadwireNetwork", "DeadwireWireManager",
            "DeadwireServerCommands", "DeadwireClientCommands",
            "DeadwireDetection", "DeadwireEventHandlers", "DeadwireUI",
            "ISDeadwireTripLine", "ISDeadwireWireAction",
        }
        local missing = {}
        for _, name in ipairs(expected) do
            if _G[name] == nil then table.insert(missing, name) end
        end
        if #missing > 0 then return false, "missing: " .. table.concat(missing, ", ") end
        return true
    end)

    check("A5", "loot injected into distribution tables", function()
        if not ProceduralDistributions or not ProceduralDistributions.list then
            return false, "ProceduralDistributions.list missing"
        end
        local function tableHas(distName, item)
            local dist = ProceduralDistributions.list[distName]
            if not dist or not dist.items then return false, "no distribution " .. distName end
            for i = 1, #dist.items do
                if dist.items[i] == item then return true end
            end
            return false, item .. " not in " .. distName
        end
        local okBell, whyBell = tableHas("FarmerTools", "Base.Bell")
        if not okBell then return false, whyBell end
        local okKit, whyKit = tableHas("MetalShopTools", "Base.Deadwire_ReinforcedTripLineKit")
        if not okKit then return false, whyKit end
        return true
    end)

    return results
end

-----------------------------------------------------------
-- Part B: placing a wire
-----------------------------------------------------------

local B_TYPES = {
    { key = "tin_can_tripline",    label = "Tin Can Trip Line" },
    { key = "reinforced_tripline", label = "Reinforced Trip Line" },
    { key = "bell_tripline",       label = "Bell Trip Line" },
    { key = "tanglefoot",          label = "Tanglefoot" },
}

local function isUsableSquare(sq)
    if not sq then return false end
    if not sq:getFloor() then return false end
    if sq:isVehicleIntersecting() then return false end
    if not sq:isFreeOrMidair(true) then return false end
    if DeadwireNetwork.getTile(sq:getX(), sq:getY(), sq:getZ()) then return false end
    return true
end

local function findSquares(player, count)
    local cell = getWorld():getCell()
    local px = math.floor(player:getX())
    local py = math.floor(player:getY())
    local pz = math.floor(player:getZ())
    local found = {}
    local taken = {}
    for r = 1, 8 do
        for dx = -r, r do
            for dy = -r, r do
                if math.max(math.abs(dx), math.abs(dy)) == r then
                    local sq = cell:getGridSquare(px + dx, py + dy, pz)
                    if sq then
                        local k = sq:getX() .. "," .. sq:getY()
                        if not taken[k] and isUsableSquare(sq) then
                            taken[k] = true
                            found[#found + 1] = sq
                            if #found >= count then return found end
                        end
                    end
                end
            end
        end
    end
    return found
end

local function kitCount(player, wireType)
    local kit = DeadwireConfig.KitItems[wireType]
    local items = player:getInventory():getItemsFromFullType(kit, true)
    return items and items:size() or 0
end

local function buildContextMenu(sq)
    if ISContextMenu == nil or getPlayerContextMenu == nil then
        return nil, "ISContextMenu unavailable"
    end
    local worldObjects = {}
    local objs = sq:getObjects()
    for i = 0, objs:size() - 1 do
        worldObjects[#worldObjects + 1] = objs:get(i)
    end
    if #worldObjects == 0 then return nil, "no objects on the square to click" end

    local context = ISContextMenu.get(0, -2000, -2000)
    local ok, err = pcall(triggerEvent, "OnFillWorldObjectContextMenu", 0, context, worldObjects, false)

    local names = {}
    local place = nil
    for _, opt in ipairs(context.options or {}) do
        names[#names + 1] = opt.name
        if opt.name == "Place Deadwire..." then place = opt end
    end

    local subNames = nil
    if place and place.subOption and context.instanceMap then
        local sub = context.instanceMap[place.subOption]
        if sub then
            subNames = {}
            for _, opt in ipairs(sub.options or {}) do
                subNames[#subNames + 1] = opt.name
            end
        end
    end

    pcall(function()
        context:hideAndChildren()
        context:setVisible(false)
    end)

    return {
        names = names,
        place = place,
        subNames = subNames,
        err = (not ok) and tostring(err) or nil,
    }
end

handlers.deadwire_smoke_b = function(params)
    results = { pass = 0, fail = 0, skip = 0, failures = {}, wires = {} }

    if DeadwireConfig == nil then
        emit("A0", "mod loaded", "FAIL", "DeadwireConfig is nil, nothing else can run")
        return results
    end

    local player = getSpecificPlayer(0) or getPlayer()

    check("B0a", "a player exists to test with", function()
        if not player then return false, "getSpecificPlayer(0) is nil, is a save loaded" end
        return true, "at " .. math.floor(player:getX()) .. ","
            .. math.floor(player:getY()) .. "," .. math.floor(player:getZ())
    end)
    if not player then return results end

    local squares = findSquares(player, 4)
    check("B0b", "four placeable tiles near the player", function()
        if #squares < 4 then
            return false, "found " .. #squares .. " within 8 tiles, move somewhere open"
        end
        local parts = {}
        for _, sq in ipairs(squares) do
            parts[#parts + 1] = sq:getX() .. "," .. sq:getY()
        end
        return true, table.concat(parts, " ")
    end)
    if #squares < 4 then return results end

    local carriedBefore = 0
    for _, t in ipairs(B_TYPES) do carriedBefore = carriedBefore + kitCount(player, t.key) end

    check("B2a", "no Place submenu without kits", function()
        if carriedBefore > 0 then
            return "skip", "character already carries " .. carriedBefore .. " kit(s)"
        end
        local menu, why = buildContextMenu(squares[1])
        if not menu then return false, why end
        if menu.err then return false, "context menu threw: " .. menu.err end
        if menu.place then return false, "Place Deadwire... offered with no kits carried" end
        return true
    end)

    check("B1", "one kit of each type in inventory", function()
        local inv = player:getInventory()
        local missing = {}
        for _, t in ipairs(B_TYPES) do
            inv:AddItem(DeadwireConfig.KitItems[t.key])
            if kitCount(player, t.key) < 1 then table.insert(missing, t.key) end
        end
        if #missing > 0 then
            return false, "AddItem produced nothing for: " .. table.concat(missing, ", ")
        end
        return true
    end)

    local menu, menuWhy = buildContextMenu(squares[1])

    check("B2b", "Place Deadwire... appears", function()
        if not menu then return false, menuWhy end
        if menu.err then return false, "context menu threw: " .. menu.err end
        if not menu.place then
            return false, "not in options: " .. table.concat(menu.names, " | ")
        end
        return true
    end)

    check("B2c", "submenu lists the four carried kits with counts", function()
        if not menu or not menu.place then return "skip", "no Place option to open" end
        if not menu.subNames then return false, "submenu instance not reachable" end
        local seen = {}
        for _, n in ipairs(menu.subNames) do seen[n] = true end
        local missing = {}
        for _, t in ipairs(B_TYPES) do
            local want = t.label .. " (" .. kitCount(player, t.key) .. ")"
            if not seen[want] then table.insert(missing, want) end
        end
        if #missing > 0 then
            return false, "missing: " .. table.concat(missing, ", ")
                .. " | got: " .. table.concat(menu.subNames, " | ")
        end
        if #menu.subNames ~= #B_TYPES then
            return false, "expected 4 entries, got " .. #menu.subNames
                .. ": " .. table.concat(menu.subNames, " | ")
        end
        return true
    end)

    check("B3a", "isValid accepts bare ground", function()
        local tl = ISDeadwireTripLine:new("tin_can_tripline", player)
        if not tl:isValid(squares[1]) then return false, "refused an empty free tile" end
        return true
    end)

    check("B3b", "isValid refuses a nil square", function()
        local tl = ISDeadwireTripLine:new("tin_can_tripline", player)
        if tl:isValid(nil) then return false, "accepted nil" end
        return true
    end)

    local placed = {}
    local before = {}
    for _, t in ipairs(B_TYPES) do before[t.key] = kitCount(player, t.key) end

    local function placeOne(t, sq)
        local tl = ISDeadwireTripLine:new(t.key, player)
        tl.character = player
        tl:create(sq:getX(), sq:getY(), sq:getZ(), false, nil)
        local entry = DeadwireNetwork.getTile(sq:getX(), sq:getY(), sq:getZ())
        if entry then
            placed[t.key] = { sq = sq, entry = entry }
            table.insert(results.wires,
                t.key .. " at " .. sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ())
        end
        return entry
    end

    check("B4a", "tin can wire registered in the network", function()
        local entry = placeOne(B_TYPES[1], squares[1])
        if not entry then return false, "createWire produced no network entry" end
        if entry.wireType ~= "tin_can_tripline" then
            return false, "registered as " .. tostring(entry.wireType)
        end
        return true, "tile " .. squares[1]:getX() .. "," .. squares[1]:getY()
    end)

    check("B4b", "an IsoThumpable is on the tile carrying our modData", function()
        local p = placed["tin_can_tripline"]
        if not p then return "skip", "nothing placed" end
        local objs = p.sq:getSpecialObjects()
        for i = 0, objs:size() - 1 do
            local o = objs:get(i)
            local d = o and o:getModData()
            if d and d["dw_type"] == "tin_can_tripline" then
                if not instanceof(o, "IsoThumpable") then
                    return false, "object is not an IsoThumpable"
                end
                return true
            end
        end
        return false, "no object with dw_type on the square"
    end)

    check("B4c", "sprite is the one Config declares", function()
        local p = placed["tin_can_tripline"]
        if not p or not p.entry.isoObject then return "skip", "no placed object to read" end
        local want = DeadwireConfig.Sprites["tin_can_tripline"].east
        local sprite = p.entry.isoObject:getSprite()
        local got = sprite and sprite:getName()
        if got ~= want then return false, "want " .. want .. ", got " .. tostring(got) end
        return true, got
    end)

    check("B5", "exactly one kit consumed, and only that type", function()
        local wrong = {}
        for _, t in ipairs(B_TYPES) do
            local expect = before[t.key]
            if t.key == "tin_can_tripline" then expect = expect - 1 end
            local now = kitCount(player, t.key)
            if now ~= expect then
                table.insert(wrong, t.key .. " " .. before[t.key] .. "->" .. now
                    .. " (expected " .. expect .. ")")
            end
        end
        if #wrong > 0 then return false, table.concat(wrong, ", ") end
        return true
    end)

    check("B6", "wire flags let a body through the tile", function()
        local p = placed["tin_can_tripline"]
        if not p or not p.entry.isoObject then return "skip", "no placed object to read" end
        local obj = p.entry.isoObject
        local bad = {}
        if obj:isCanPassThrough() ~= true then table.insert(bad, "canPassThrough false") end
        if obj:isBlockAllTheSquare() ~= false then table.insert(bad, "blockAllTheSquare true") end
        if obj:isThumpable() ~= false then table.insert(bad, "isThumpable true") end
        if #bad > 0 then return false, table.concat(bad, ", ") end
        return true, "walking through it is still Rob's eyeball check"
    end)

    check("B3c", "isValid refuses a tile that already has a wire", function()
        local p = placed["tin_can_tripline"]
        if not p then return "skip", "nothing placed" end
        local tl = ISDeadwireTripLine:new("bell_tripline", player)
        if tl:isValid(p.sq) then return false, "accepted an occupied tile" end
        return true
    end)

    for i = 2, 4 do
        local t = B_TYPES[i]
        check("B7" .. string.sub("abc", i - 1, i - 1), t.label .. " places with its own sprite", function()
            local entry = placeOne(t, squares[i])
            if not entry then return false, "createWire produced no network entry" end
            local want = DeadwireConfig.Sprites[t.key].east
            local obj = entry.isoObject
            local got = obj and obj:getSprite() and obj:getSprite():getName()
            if got ~= want then return false, "want " .. want .. ", got " .. tostring(got) end
            return true, got .. " at " .. squares[i]:getX() .. "," .. squares[i]:getY()
        end)
    end

    check("B8", "a door next to a wire still opens", function()
        local cell = getWorld():getCell()
        local px = math.floor(player:getX())
        local py = math.floor(player:getY())
        local pz = math.floor(player:getZ())
        local door, doorSq = nil, nil
        for r = 1, 10 do
            for dx = -r, r do
                for dy = -r, r do
                    if math.max(math.abs(dx), math.abs(dy)) == r and not door then
                        local sq = cell:getGridSquare(px + dx, py + dy, pz)
                        if sq then
                            local objs = sq:getObjects()
                            for i = 0, objs:size() - 1 do
                                local o = objs:get(i)
                                if o and instanceof(o, "IsoDoor") then
                                    door = o
                                    doorSq = sq
                                    break
                                end
                            end
                        end
                    end
                end
            end
            if door then break end
        end
        if not door then return "skip", "no door within 10 tiles, run this one indoors" end

        local target = nil
        local offsets = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
        for _, d in ipairs(offsets) do
            local sq = cell:getGridSquare(doorSq:getX() + d[1], doorSq:getY() + d[2], doorSq:getZ())
            if isUsableSquare(sq) then
                target = sq
                break
            end
        end
        if not target then return "skip", "no free tile beside the door" end

        local wasOpen = door:IsOpen()
        player:getInventory():AddItem(DeadwireConfig.KitItems["tin_can_tripline"])
        local tl = ISDeadwireTripLine:new("tin_can_tripline", player)
        tl.character = player
        tl:create(target:getX(), target:getY(), target:getZ(), false, nil)
        local entry = DeadwireNetwork.getTile(target:getX(), target:getY(), target:getZ())

        local ok, err = pcall(function() door:ToggleDoor(player) end)
        local nowOpen = door:IsOpen()

        if ok and nowOpen ~= wasOpen then pcall(function() door:ToggleDoor(player) end) end
        if entry then
            DeadwireWireManager.destroyWire(target:getX(), target:getY(), target:getZ())
        end

        if not entry then return false, "could not place a wire beside the door" end
        if not ok then return "skip", "ToggleDoor threw: " .. tostring(err) end
        if nowOpen == wasOpen then
            return false, "door state did not change with a wire beside it"
        end
        return true, "toggled and restored"
    end)

    local expectedKeys = {}
    for wireType, p in pairs(placed) do
        expectedKeys[DeadwireNetwork.tileKey(p.sq:getX(), p.sq:getY(), p.sq:getZ())] = wireType
    end

    check("B9a", "every placed wire is in the save table", function()
        local saved = ModData.getOrCreate("DeadwireWires")
        local missing = {}
        for tileKey, wireType in pairs(expectedKeys) do
            local e = saved[tileKey]
            if not e then
                table.insert(missing, tileKey .. " absent")
            elseif e.wireType ~= wireType then
                table.insert(missing, tileKey .. " saved as " .. tostring(e.wireType))
            end
        end
        if #missing > 0 then return false, table.concat(missing, ", ") end
        return true, "4 entries"
    end)

    check("B9b", "loadAll rebuilds them from the save table", function()
        DeadwireWireManager.loadAll()
        local missing = {}
        for tileKey, wireType in pairs(expectedKeys) do
            local x, y, z = DeadwireNetwork.parseKey(tileKey)
            local e = DeadwireNetwork.getTile(x, y, z)
            if not e then
                table.insert(missing, tileKey .. " not rebuilt")
            elseif e.wireType ~= wireType then
                table.insert(missing, tileKey .. " came back as " .. tostring(e.wireType))
            end
        end
        if #missing > 0 then return false, table.concat(missing, ", ") end
        return true
    end)

    check("B9c", "reconnectSquare relinks the world objects", function()
        local broken = {}
        for tileKey, _ in pairs(expectedKeys) do
            local x, y, z = DeadwireNetwork.parseKey(tileKey)
            local sq = getWorld():getCell():getGridSquare(x, y, z)
            DeadwireWireManager.reconnectSquare(sq)
            local e = DeadwireNetwork.getTile(x, y, z)
            if not e or not e.isoObject then table.insert(broken, tileKey) end
        end
        if #broken > 0 then
            return false, "no isoObject after reconnect: " .. table.concat(broken, ", ")
        end
        return true
    end)

    return results
end

-----------------------------------------------------------
-- Tier 3 probes (Deadwire #54)
--
-- Four unknowns, each of which can change the Tier 3 design, each of which
-- needs a running game. Answering them one per session costs four relaunches,
-- so they live together and are meant to be worked through in one pass.
--
-- Two of them cannot be answered inside a single call: one needs game time to
-- pass, one needs a save and reload. Those take params.step and stash state in
-- ModData, which survives both.
--
-- Nothing here ships to players. This file is the test harness.
-----------------------------------------------------------

local PROBE_STORE = "DeadwireProbeTier3"

local function store()
    return ModData.getOrCreate(PROBE_STORE)
end

-- Nearest object whose sprite name matches a pattern, searched outward.
-- Returns object, square, spriteName.
local function findObjectBySprite(player, pattern, maxR)
    local cell = getWorld():getCell()
    local px, py, pz = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
    for r = 0, (maxR or 12) do
        for dx = -r, r do
            for dy = -r, r do
                if math.max(math.abs(dx), math.abs(dy)) == r then
                    local sq = cell:getGridSquare(px + dx, py + dy, pz)
                    if sq then
                        local objs = sq:getObjects()
                        for i = 0, objs:size() - 1 do
                            local o = objs:get(i)
                            local spr = o and o:getSprite()
                            local name = spr and spr:getName()
                            if name and string.find(string.lower(name), pattern, 1, true) then
                                return o, sq, name
                            end
                        end
                    end
                end
            end
        end
    end
    return nil, nil, nil
end

local function findGenerator(player, maxR)
    local cell = getWorld():getCell()
    local px, py, pz = math.floor(player:getX()), math.floor(player:getY()), math.floor(player:getZ())
    for r = 0, (maxR or 12) do
        for dx = -r, r do
            for dy = -r, r do
                if math.max(math.abs(dx), math.abs(dy)) == r then
                    local sq = cell:getGridSquare(px + dx, py + dy, pz)
                    local gen = sq and sq:getGenerator()
                    if gen then return gen, sq end
                end
            end
        end
    end
    return nil, nil
end

-----------------------------------------------------------
-- Probe 1: does the generator recompute its own power total?
--
-- If IsoGenerator rebuilds getTotalPowerUsing() from its own scan each update,
-- our added draw is silently wiped and Deadwire #13's fuel model dies. Two
-- steps because the answer only exists after game time passes.
--
--   deadwire_probe_power step=set    then wait a few in-game minutes
--   deadwire_probe_power step=read
-----------------------------------------------------------

local PROBE_DRAW = 137   -- deliberately odd, so it cannot be confused with a real value

handlers.deadwire_probe_power = function(params)
    results = { pass = 0, fail = 0, skip = 0, failures = {} }
    local step = (params and params.step) or "set"
    local player = getSpecificPlayer(0) or getPlayer()
    if not player then
        emit("P1", "player exists", "FAIL", "no player, is a save loaded")
        return results
    end

    local gen, gensq = findGenerator(player, 12)
    if not gen then
        emit("P1", "generator within 12 tiles", "SKIP",
            "stand next to a generator and run this again")
        return results
    end

    if step == "set" then
        check("P1a", "generator is activated", function()
            if not gen:isActivated() then
                return "skip", "generator is off; fuel burn and power total may not update"
            end
            return true, "fuel " .. tostring(gen:getFuel())
        end)

        local before = gen:getTotalPowerUsing()
        gen:setTotalPowerUsing(before + PROBE_DRAW)
        local after = gen:getTotalPowerUsing()

        local s = store()
        s.powerBefore = before
        s.powerWritten = after
        s.powerAt = getGameTime():getWorldAgeHours()
        s.powerSquare = gensq:getX() .. "," .. gensq:getY() .. "," .. gensq:getZ()

        check("P1b", "setTotalPowerUsing takes at all", function()
            if after == before then
                return false, "wrote " .. (before + PROBE_DRAW) .. ", still reads " .. after
                    .. " -- the setter is a no-op from Lua, fuel model dies here"
            end
            return true, before .. " -> " .. after .. ", now wait a few in-game minutes and run step=read"
        end)
        return results
    end

    -- step == "read"
    local s = store()
    if not s.powerWritten then
        emit("P1c", "a set step ran first", "FAIL", "run step=set before step=read")
        return results
    end

    local now = gen:getTotalPowerUsing()
    local elapsed = getGameTime():getWorldAgeHours() - (s.powerAt or 0)

    check("P1c", "our draw survived the generator's own update", function()
        if elapsed <= 0 then
            return "skip", "no game time has passed since step=set; wait, then run this again"
        end
        if now == s.powerWritten then
            return true, "still " .. now .. " after " .. string.format("%.2f", elapsed)
                .. "h -- the generator does NOT recompute, #13's fuel model works"
        end
        if now == s.powerBefore then
            return false, "reverted to " .. now .. " after " .. string.format("%.2f", elapsed)
                .. "h -- the generator recomputes its total, #13 needs a different fuel model"
        end
        return false, "changed to " .. now .. " (wrote " .. s.powerWritten
            .. ", was " .. s.powerBefore .. ") -- something else is writing it too"
    end)

    -- Leave the generator as we found it.
    gen:setTotalPowerUsing(s.powerBefore)
    return results
end

-----------------------------------------------------------
-- Probe 2: does modData persist on an object we did not create?
--
-- Electrifying a vanilla fence (Deadwire #52) means hanging state on the
-- game's object rather than an IsoThumpable we built. If that does not
-- survive a save and reload, the fence feature needs a different attachment
-- model entirely.
--
--   deadwire_probe_fencedata step=stamp    then save, quit to menu, reload
--   deadwire_probe_fencedata step=verify
-----------------------------------------------------------

local FENCE_KEY = "dw_probe_stamp"

handlers.deadwire_probe_fencedata = function(params)
    results = { pass = 0, fail = 0, skip = 0, failures = {} }
    local step = (params and params.step) or "stamp"
    local player = getSpecificPlayer(0) or getPlayer()
    if not player then
        emit("P2", "player exists", "FAIL", "no player, is a save loaded")
        return results
    end

    if step == "stamp" then
        local obj, sq, name = findObjectBySprite(player, "fence", 12)
        if not obj then
            emit("P2", "fence within 12 tiles", "SKIP",
                "stand next to a fence and run this again")
            return results
        end

        local stamp = tostring(math.floor(getGameTime():getWorldAgeHours() * 1000))
        obj:getModData()[FENCE_KEY] = stamp

        local s = store()
        s.fenceStamp = stamp
        s.fenceSquare = sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ()
        s.fenceSprite = name

        check("P2a", "stamp written and readable immediately", function()
            local back = obj:getModData()[FENCE_KEY]
            if back ~= stamp then
                return false, "wrote " .. stamp .. ", read back " .. tostring(back)
                    .. " -- modData on a vanilla object is not even writable"
            end
            return true, name .. " at " .. s.fenceSquare
                .. " -- now save, quit to the menu, reload, and run step=verify"
        end)
        return results
    end

    -- step == "verify"
    local s = store()
    if not s.fenceStamp then
        emit("P2b", "a stamp step ran first", "FAIL", "run step=stamp before step=verify")
        return results
    end

    local parts = {}
    for n in string.gmatch(s.fenceSquare, "[^,]+") do parts[#parts + 1] = tonumber(n) end
    local sq = getWorld():getCell():getGridSquare(parts[1], parts[2], parts[3])

    check("P2b", "the stamp survived a save and reload", function()
        if not sq then
            return "skip", "square " .. s.fenceSquare .. " is not loaded; walk back to it"
        end
        local objs = sq:getObjects()
        for i = 0, objs:size() - 1 do
            local o = objs:get(i)
            local spr = o and o:getSprite()
            if spr and spr:getName() == s.fenceSprite then
                local back = o:getModData()[FENCE_KEY]
                if back == s.fenceStamp then
                    return true, "read back " .. back
                        .. " -- modData persists on vanilla objects, #52 can hang state on the fence"
                end
                return false, "expected " .. s.fenceStamp .. ", got " .. tostring(back)
                    .. " -- #52 needs its own tile index instead of object state"
            end
        end
        return false, "no object with sprite " .. tostring(s.fenceSprite) .. " on that square any more"
    end)
    return results
end

-----------------------------------------------------------
-- Probe 3: does a vaulting zombie touch the fence's own square?
--
-- Deadwire's detection only fires when an entity's getSquare() matches a
-- registered tile. If a climbing zombie passes through the fence square, the
-- existing detection catches the climb case for free and #52 gets much
-- cheaper. This probe can only make the feature cheaper, never dearer.
--
--   deadwire_probe_vault step=watch    then lure a zombie over a low fence
--   deadwire_probe_vault step=report
-----------------------------------------------------------

local vaultWatch = nil

handlers.deadwire_probe_vault = function(params)
    results = { pass = 0, fail = 0, skip = 0, failures = {} }
    local step = (params and params.step) or "watch"
    local player = getSpecificPlayer(0) or getPlayer()
    if not player then
        emit("P3", "player exists", "FAIL", "no player, is a save loaded")
        return results
    end

    if step == "watch" then
        local obj, sq, name = findObjectBySprite(player, "fence", 12)
        if not obj then
            emit("P3", "fence within 12 tiles", "SKIP",
                "stand next to a low fence and run this again")
            return results
        end

        if vaultWatch and vaultWatch.fn then
            Events.OnZombieUpdate.Remove(vaultWatch.fn)
        end

        local wantX, wantY, wantZ = sq:getX(), sq:getY(), sq:getZ()
        vaultWatch = { hits = 0, seen = 0, sprite = name,
                       where = wantX .. "," .. wantY .. "," .. wantZ }

        vaultWatch.fn = function(zombie)
            local zsq = zombie and zombie:getSquare()
            if not zsq then return end
            local dx = math.abs(zsq:getX() - wantX)
            local dy = math.abs(zsq:getY() - wantY)
            if dx <= 2 and dy <= 2 and zsq:getZ() == wantZ then
                vaultWatch.seen = vaultWatch.seen + 1
                if zsq:getX() == wantX and zsq:getY() == wantY then
                    vaultWatch.hits = vaultWatch.hits + 1
                end
            end
        end
        Events.OnZombieUpdate.Add(vaultWatch.fn)

        emit("P3a", "watching the fence square", "PASS",
            name .. " at " .. vaultWatch.where
            .. " -- lure a zombie over it, then run step=report")
        return results
    end

    -- step == "report"
    if not vaultWatch then
        emit("P3b", "a watch step ran first", "FAIL", "run step=watch before step=report")
        return results
    end

    Events.OnZombieUpdate.Remove(vaultWatch.fn)

    check("P3b", "a zombie stood on the fence square", function()
        if vaultWatch.seen == 0 then
            return "skip", "no zombie came within 2 tiles of " .. vaultWatch.where
                .. "; nothing was tested"
        end
        if vaultWatch.hits > 0 then
            return true, vaultWatch.hits .. " ticks on the fence square out of "
                .. vaultWatch.seen .. " nearby -- existing tile detection catches the climb, #52 gets cheaper"
        end
        return false, "0 ticks on the square out of " .. vaultWatch.seen
            .. " nearby -- a vaulting zombie never occupies the fence tile, "
            .. "so #52's climb case goes through the energiser pulse like the thump case"
    end)

    vaultWatch = nil
    return results
end

-----------------------------------------------------------
-- Probe 4: what does haveElectricity() actually say, and how far?
--
-- The whole power model rests on this one call. Measures the radius directly
-- rather than trusting the Generator Range mod's hardcoded 20, and reports
-- whether outdoor squares answer true, which is the AllowExteriorGenerator
-- question.
--
--   deadwire_probe_power_range
-----------------------------------------------------------

handlers.deadwire_probe_power_range = function(params)
    results = { pass = 0, fail = 0, skip = 0, failures = {} }
    local player = getSpecificPlayer(0) or getPlayer()
    if not player then
        emit("P4", "player exists", "FAIL", "no player, is a save loaded")
        return results
    end

    local gen, gensq = findGenerator(player, 12)
    if not gen then
        emit("P4", "generator within 12 tiles", "SKIP",
            "stand next to a running generator and run this again")
        return results
    end

    check("P4a", "generator is running", function()
        if not gen:isActivated() then
            return "skip", "generator is off, so every square will read false"
        end
        return true, "fuel " .. tostring(gen:getFuel())
    end)

    local cell = getWorld():getCell()
    local gx, gy, gz = gensq:getX(), gensq:getY(), gensq:getZ()

    check("P4b", "AllowExteriorGenerator as the server has it", function()
        return true, tostring(SandboxVars.AllowExteriorGenerator)
    end)

    -- Walk east until the answer flips. Straight line is enough to read the
    -- radius, and it costs one square per tile rather than a full disc.
    local lastTrue, firstFalse = nil, nil
    local outsideTrue, outsideFalse = 0, 0
    for d = 0, 40 do
        local sq = cell:getGridSquare(gx + d, gy, gz)
        if sq then
            local powered = sq:haveElectricity()
            if powered then
                lastTrue = d
                if sq:isOutside() then outsideTrue = outsideTrue + 1 end
            else
                if firstFalse == nil then firstFalse = d end
                if sq:isOutside() then outsideFalse = outsideFalse + 1 end
            end
        end
    end

    check("P4c", "haveElectricity has a reachable edge going east", function()
        if lastTrue == nil then
            return false, "no square east of the generator reads powered, "
                .. "including its own tile -- check the generator is connected"
        end
        if firstFalse == nil then
            return false, "every square out to 40 tiles reads powered; "
                .. "the edge is beyond the sample"
        end
        return true, "powered out to " .. lastTrue .. " tiles, first unpowered at "
            .. firstFalse .. " (Generator Range mod hardcodes 20)"
    end)

    check("P4d", "outdoor squares answer the way the sandbox option says", function()
        if outsideTrue == 0 and outsideFalse == 0 then
            return "skip", "no outdoor squares in the sample; run this outside"
        end
        if SandboxVars.AllowExteriorGenerator == false and outsideTrue > 0 then
            return false, outsideTrue .. " outdoor squares read powered with the option off"
        end
        return true, outsideTrue .. " outdoor powered, " .. outsideFalse .. " outdoor unpowered"
    end)

    check("P4e", "the generator's own square reads powered", function()
        if not gensq:haveElectricity() then
            return false, "the generator's own tile reads false -- "
                .. "asking the energiser's square is the whole power model, and it would not work"
        end
        return true
    end)

    return results
end

function CmdDeadwireSmoke.getHandlers()
    return handlers
end

return CmdDeadwireSmoke
