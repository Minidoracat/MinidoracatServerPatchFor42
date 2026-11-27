local Config = require "GunRack/Config"

local RackTiles = {}

RackTiles.SPRITES = {
    ["location_shop_generic_01_110"] = "S",
    ["location_shop_generic_01_111"] = "E",
}

RackTiles.GEOMETRY = {
    S = {
        depth = 0.10,
        rowTop = 0.75,
        rowSpacing = 0.10,
        rowFrom = 0.00,
        rowTo = 1.00,
        rotX = 270,
        rotY = 0,
        rotZ = 0,
    },
    E = {
        depth = 0.07,
        rowTop = 0.75,
        rowSpacing = 0.10,
        rowFrom = 1.00,
        rowTo = 0.00,
        rotX = 270,
        rotY = 270,
        rotZ = 0,
    },
}

function RackTiles.slotsFor(item)
    if item and item:isRequiresEquippedBothHands() then
        return Config.SLOTS_PER_ROW
    end
    return 1
end

function RackTiles.facingOf(spriteName)
    if not spriteName then return nil end
    return RackTiles.SPRITES[spriteName]
end

local function alongRow(geometry, first, count)
    local width = (geometry.rowTo - geometry.rowFrom) / Config.SLOTS_PER_ROW
    return geometry.rowFrom + width * (first - 1 + count / 2)
end

--- Where a gun hangs. flipped turns it 180 degrees about its barrel, for a
--- modded gun whose model hangs upside down. A weapon is drawn as
--- Rx(rotX) Ry(rotZ) Rz(rotY) * weapon fix * model, and the weapon fix
--- (ItemModelRenderer.init, bWeaponFix) lays the barrel along X, so the turn
--- is a trailing Rx(180): Rx(a) Ry(b) Rz(c) Rx(180) = Rx(a + 180) Ry(-b) Rz(-c).
function RackTiles.slot(facing, row, first, count, flipped)
    local geometry = RackTiles.GEOMETRY[facing]
    if not geometry then return nil end

    count = count or 1
    if row < 1 or row > Config.ROW_COUNT then return nil end
    if first < 1 or count < 1 then return nil end
    if first + count - 1 > Config.SLOTS_PER_ROW then return nil end

    local along = alongRow(geometry, first, count)
    local x, y
    if facing == "S" then
        x, y = along, geometry.depth
    else
        x, y = geometry.depth, along
    end

    local rotX, rotY, rotZ = geometry.rotX, geometry.rotY, geometry.rotZ
    if flipped then
        rotX, rotY, rotZ = (rotX + 180) % 360, (360 - rotY) % 360, (360 - rotZ) % 360
    end

    return {
        x = x,
        y = y,
        z = geometry.rowTop - geometry.rowSpacing * (row - 1),
        rotX = rotX,
        rotY = rotY,
        rotZ = rotZ,
    }
end

function RackTiles.slots(facing, count)
    count = count or 1
    local slots = {}
    for row = 1, Config.ROW_COUNT do
        for first = 1, Config.SLOTS_PER_ROW - count + 1, count do
            slots[#slots + 1] = RackTiles.slot(facing, row, first, count)
        end
    end
    return slots
end

return RackTiles
