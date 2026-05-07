-- PZ Test Pilot — World / Tile Commands

local Log = require("TestPilot/Log")
local CmdWorld = {}

local function getPlayer()
    local p = getSpecificPlayer(0)
    if not p then error("No player character found") end
    return p
end

local handlers = {}

--- teleport: { x = 10000, y = 10000, z = 0 }
handlers.teleport = function(params)
    local x = params.x or error("teleport requires 'x'")
    local y = params.y or error("teleport requires 'y'")
    local z = params.z or 0
    local player = getPlayer()
    player:setX(x)
    player:setY(y)
    player:setZ(z)
    -- Set "last known" position to prevent anti-rubberband snap-back
    player:setLx(x)
    player:setLy(y)
    player:setLz(z)
    return { x = x, y = y, z = z }
end

--- teleport_offset: { dx = 5, dy = -3 }
handlers.teleport_offset = function(params)
    local player = getPlayer()
    local x = player:getX() + (params.dx or 0)
    local y = player:getY() + (params.dy or 0)
    local z = player:getZ() + (params.dz or 0)
    player:setX(x)
    player:setY(y)
    player:setZ(z)
    player:setLx(x)
    player:setLy(y)
    player:setLz(z)
    return { x = x, y = y, z = z }
end

--- get_tile: { x = 10000, y = 10000, z = 0 }
handlers.get_tile = function(params)
    local x = params.x or error("get_tile requires 'x'")
    local y = params.y or error("get_tile requires 'y'")
    local z = params.z or 0
    local sq = getCell():getGridSquare(x, y, z)
    if not sq then
        return { exists = false, x = x, y = y, z = z }
    end
    local objects = {}
    for i = 0, sq:getObjects():size() - 1 do
        local obj = sq:getObjects():get(i)
        local spriteName = nil
        if obj:getSprite() and obj:getSprite().getName then
            spriteName = obj:getSprite():getName()
        end
        table.insert(objects, {
            sprite = spriteName,
            name = obj:getName() or nil,
            type = tostring(obj):match("^(%w+)") or tostring(obj),
        })
    end
    return {
        exists = true,
        x = x, y = y, z = z,
        objects = objects,
        objectCount = #objects,
    }
end

--- get_tile_offset: { dx = 1, dy = 0 } (relative to player)
handlers.get_tile_offset = function(params)
    local player = getPlayer()
    local x = math.floor(player:getX()) + (params.dx or 0)
    local y = math.floor(player:getY()) + (params.dy or 0)
    local z = math.floor(player:getZ()) + (params.dz or 0)
    return handlers.get_tile({ x = x, y = y, z = z })
end

--- place_object: { x = 10000, y = 10000, z = 0, sprite = "sprite_name" }
handlers.place_object = function(params)
    local x = params.x or error("place_object requires 'x'")
    local y = params.y or error("place_object requires 'y'")
    local z = params.z or 0
    local sprite = params.sprite or error("place_object requires 'sprite'")
    local sq = getCell():getGridSquare(x, y, z)
    if not sq then
        error("Grid square not loaded at " .. x .. "," .. y .. "," .. z)
    end
    local obj = IsoObject.new(getCell(), sq, sprite)
    sq:AddTileObject(obj)
    return { placed = true, sprite = sprite, x = x, y = y, z = z }
end

--- remove_object: { x, y, z, index = 0 } or { x, y, z, sprite = "name" }
handlers.remove_object = function(params)
    local x = params.x or error("remove_object requires 'x'")
    local y = params.y or error("remove_object requires 'y'")
    local z = params.z or 0
    local sq = getCell():getGridSquare(x, y, z)
    if not sq then
        error("Grid square not loaded at " .. x .. "," .. y .. "," .. z)
    end

    if params.index then
        local obj = sq:getObjects():get(params.index)
        if obj then
            sq:RemoveTileObject(obj)
            return { removed = true }
        end
        return { removed = false, error = "No object at index " .. params.index }
    elseif params.sprite then
        -- Iterate backwards to avoid index shifting
        for i = sq:getObjects():size() - 1, 0, -1 do
            local obj = sq:getObjects():get(i)
            if obj:getSprite() and obj:getSprite():getName() == params.sprite then
                sq:RemoveTileObject(obj)
                return { removed = true, sprite = params.sprite }
            end
        end
        return { removed = false, error = "No object with sprite " .. params.sprite }
    else
        error("remove_object requires 'index' or 'sprite'")
    end
end

function CmdWorld.getHandlers()
    return handlers
end

return CmdWorld
