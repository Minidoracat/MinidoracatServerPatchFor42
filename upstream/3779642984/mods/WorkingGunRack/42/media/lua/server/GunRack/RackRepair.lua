if isClient() then return end

local RackState = require "GunRack/RackState"

-- Guns racked before 0.2.0 aren't pinned (extended placement), so the first
-- furniture added to or removed from their square knocked them down onto it
-- (IsoGridSquare.fixPlacedItemRenderOffsets). They still hang over their
-- slots; lift them back and pin them as the square loads, before any client
-- gets it.
local RackRepair = {}

--- Seat every racked gun on the square that isn't pinned yet. Returns the
--- world objects it moved; the caller syncs them (syncExtendedPlacement) if
--- clients already hold the square.
function RackRepair.repair(square)
    local moved = {}
    local _, facing = RackState.rackOn(square)
    if not facing then return moved end
    for _, entry in ipairs(RackState.racked(square)) do
        if not entry.worldObject:isExtendedPlacement() then
            RackState.seat(entry.worldObject, facing)
            moved[#moved + 1] = entry.worldObject
        end
    end
    return moved
end

function RackRepair.onLoadGridsquare(square)
    -- every square in every chunk passes through here
    if square:getWorldObjects():isEmpty() then return end
    RackRepair.repair(square)
end

Events.LoadGridsquare.Add(RackRepair.onLoadGridsquare)

return RackRepair
