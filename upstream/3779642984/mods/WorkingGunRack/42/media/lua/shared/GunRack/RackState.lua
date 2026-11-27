local Config = require "GunRack/Config"
local RackTiles = require "GunRack/RackTiles"

local RackState = {}

RackState.ROW_KEY = "GunRackRow"
RackState.SLOT_KEY = "GunRackSlot"
RackState.WIDTH_KEY = "GunRackWidth"
RackState.FLIP_KEY = "GunRackFlip"

local function near(a, b) return math.abs(a - b) < 0.01 end

function RackState.rackOn(square)
    if not square then return nil, nil end
    local objects = square:getObjects()
    for i = 0, objects:size() - 1 do
        local object = objects:get(i)
        local sprite = object:getSprite()
        local facing = sprite and RackTiles.facingOf(sprite:getName())
        if facing then
            return object, facing
        end
    end
    return nil, nil
end

function RackState.rackAmong(worldobjects)
    for i = 1, #worldobjects do
        local rack, facing = RackState.rackOn(worldobjects[i]:getSquare())
        if rack then return rack, facing end
    end
    return nil, nil
end

--- A gun counts as racked while it hangs where its tag says: the tag stays on
--- a gun taken back, so one dropped on the same square isn't racked. Only x
--- and y are checked - a gun an older version let a table knock down still
--- hangs over its slot, and RackRepair lifts it back.
function RackState.racked(square)
    local racked = {}
    local _, facing = RackState.rackOn(square)
    if not facing then return racked end

    local worldObjects = square:getWorldObjects()
    for i = 0, worldObjects:size() - 1 do
        local worldObject = worldObjects:get(i)
        local item = worldObject:getItem()
        local modData = item and item:getModData()
        local row = modData and modData[RackState.ROW_KEY]
        if row then
            local entry = {
                worldObject = worldObject,
                item = item,
                row = row,
                slot = modData[RackState.SLOT_KEY] or 1,
                width = modData[RackState.WIDTH_KEY] or 1,
            }
            local spot = RackTiles.slot(facing, entry.row, entry.slot, entry.width)
            if spot and near(worldObject:getOffX(), spot.x) and near(worldObject:getOffY(), spot.y) then
                racked[#racked + 1] = entry
            end
        end
    end

    table.sort(racked, function(a, b)
        if a.row ~= b.row then return a.row < b.row end
        return a.slot < b.slot
    end)
    return racked
end

local function occupancyOf(square)
    local taken = {}
    local racked = RackState.racked(square)
    for i = 1, #racked do
        local entry = racked[i]
        taken[entry.row] = taken[entry.row] or {}
        for slot = entry.slot, entry.slot + entry.width - 1 do
            taken[entry.row][slot] = true
        end
    end
    return taken
end

function RackState.freeSpotFor(square, item)
    if not square or not item then return nil end

    local width = RackTiles.slotsFor(item)
    local taken = occupancyOf(square)

    for row = 1, Config.ROW_COUNT do
        local inRow = taken[row] or {}
        local run = 0
        for slot = 1, Config.SLOTS_PER_ROW do
            if inRow[slot] then
                run = 0
            else
                run = run + 1
                if run == width then
                    return row, slot - width + 1, width
                end
            end
        end
    end
    return nil
end

function RackState.tag(item, row, slot, width)
    local modData = item:getModData()
    modData[RackState.ROW_KEY] = row
    modData[RackState.SLOT_KEY] = slot
    modData[RackState.WIDTH_KEY] = width
end

function RackState.untag(item)
    if item then
        local modData = item:getModData()
        modData[RackState.ROW_KEY] = nil
        modData[RackState.SLOT_KEY] = nil
        modData[RackState.WIDTH_KEY] = nil
        -- FLIP_KEY stays: it belongs to the gun's model, not to a slot
    end
end

--- Hang a tagged world item in its slot: offset, rotation, and pinned there.
--- The caller transmits.
function RackState.seat(worldObject, facing)
    local item = worldObject:getItem()
    local modData = item:getModData()
    local slot = RackTiles.slot(facing, modData[RackState.ROW_KEY] or 0, modData[RackState.SLOT_KEY] or 1,
        modData[RackState.WIDTH_KEY] or 1, modData[RackState.FLIP_KEY] == true)
    if not slot then return false end

    worldObject:setOffset(slot.x, slot.y, slot.z)
    item:setWorldXRotation(slot.rotX)
    item:setWorldYRotation(slot.rotY)
    item:setWorldZRotation(slot.rotZ)
    -- Adding or removing furniture on a square drops every world item there
    -- that isn't extended placement onto the nearest surface height
    -- (IsoGridSquare.fixPlacedItemRenderOffsets): a table under the rack
    -- would take every gun with it.
    worldObject:setExtendedPlacement(true)
    return true
end

return RackState
