-- PZ Test Pilot — Inventory Commands

local Log = require("TestPilot/Log")
local CmdInventory = {}

local function getPlayer()
    local p = getSpecificPlayer(0)
    if not p then error("No player character found") end
    return p
end

local function getPlayerInventory()
    return getPlayer():getInventory()
end

local handlers = {}

--- spawn_item: { item = "Base.Hammer", count = 1 }
handlers.spawn_item = function(params)
    local inv = getPlayerInventory()
    local itemType = params.item or params.itemType or error("spawn_item requires 'item'")
    local count = params.count or 1
    local spawned = {}
    for i = 1, count do
        local item = inv:AddItem(itemType)
        if not item then
            error("Failed to spawn item: " .. itemType .. " (does the item type exist?)")
        end
        table.insert(spawned, {
            type = item:getFullType(),
            id = item:getID(),
        })
    end
    return { items = spawned, count = #spawned }
end

--- remove_item: { item = "Base.Hammer", count = 1 }
handlers.remove_item = function(params)
    local inv = getPlayerInventory()
    local itemType = params.item or params.itemType or error("remove_item requires 'item'")
    local count = params.count or 1
    local removed = 0
    for i = 1, count do
        local item = inv:getFirstTypeRecurse(itemType)
        if item then
            inv:Remove(item)
            removed = removed + 1
        else
            break
        end
    end
    return { removed = removed, requested = count }
end

--- clear_inventory: no params
handlers.clear_inventory = function(params)
    local inv = getPlayerInventory()
    local items = inv:getItems()
    local count = items:size()
    inv:clear()
    return { cleared = count }
end

--- get_inventory: { filter = "Base.Hammer" } (optional filter)
handlers.get_inventory = function(params)
    local inv = getPlayerInventory()
    local items = inv:getItems()
    local filter = params.filter
    local result = {}
    for i = 0, items:size() - 1 do
        local item = items:get(i)
        local fullType = item:getFullType()
        if not filter or fullType == filter then
            table.insert(result, {
                type = fullType,
                name = item:getName(),
                id = item:getID(),
                weight = item:getWeight(),
            })
        end
    end
    return { items = result, count = #result }
end

--- has_item: { item = "Base.Hammer", count = 1 }
handlers.has_item = function(params)
    local inv = getPlayerInventory()
    local itemType = params.item or params.itemType or error("has_item requires 'item'")
    local requiredCount = params.count or 1
    local found = 0
    local items = inv:getItems()
    for i = 0, items:size() - 1 do
        if items:get(i):getFullType() == itemType then
            found = found + 1
        end
    end
    return { has = found >= requiredCount, found = found, required = requiredCount }
end

function CmdInventory.getHandlers()
    return handlers
end

return CmdInventory
