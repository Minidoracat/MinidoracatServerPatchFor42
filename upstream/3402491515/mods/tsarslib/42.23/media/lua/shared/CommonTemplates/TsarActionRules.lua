-- 42.23: server-side rules of tsarslib timed actions and commands.
-- A dedicated server rebuilds a client's timed action with new() and only runs complete() (never isValid), with the
-- new() arguments the client sent: every check that protects the server must run in complete().
require "ATA2WreckerTable"

TsarActionRules = TsarActionRules or {}
local R = TsarActionRules

function R.isCheating(chr)
    return ISVehicleMechanics and ISVehicleMechanics.cheat or (chr and chr.isMechanicsCheat and chr:isMechanicsCheat())
end

-- appliances a Moveable can be converted into (world sprite -> transport items); moved from the client menu
TsarTransportAppliance = TsarTransportAppliance or {}
TsarTransportAppliance["fixtures_bathroom_01_28"] = {"ATA2.TransportMedicine",}
TsarTransportAppliance["fixtures_bathroom_01_29"] = {"ATA2.TransportMedicine",}
TsarTransportAppliance["fixtures_bathroom_01_28"] = {"ATA2.TransportMedicine",}
TsarTransportAppliance["fixtures_bathroom_01_37"] = {"ATA2.TransportMedicine",}
TsarTransportAppliance["fixtures_bathroom_01_38"] = {"TransportMedicine",}
TsarTransportAppliance["appliances_cooking_01_0"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_1"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_2"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_3"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_4"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_5"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_6"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_7"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_8"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_9"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_10"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_11"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_12"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_13"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_14"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_15"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_20"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_21"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_22"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_23"] = {"ATA2.TransportOven",}
TsarTransportAppliance["appliances_cooking_01_24"] = {"ATA2.TransportMicrowave",}
TsarTransportAppliance["appliances_cooking_01_25"] = {"ATA2.TransportMicrowave",}
TsarTransportAppliance["appliances_cooking_01_26"] = {"ATA2.TransportMicrowave",}
TsarTransportAppliance["appliances_cooking_01_27"] = {"ATA2.TransportMicrowave",}
TsarTransportAppliance["appliances_cooking_01_28"] = {"ATA2.TransportMicrowave",}
TsarTransportAppliance["appliances_cooking_01_29"] = {"ATA2.TransportMicrowave",}
TsarTransportAppliance["appliances_cooking_01_30"] = {"ATA2.TransportMicrowave",}
TsarTransportAppliance["appliances_cooking_01_31"] = {"ATA2.TransportMicrowave",}
TsarTransportAppliance["appliances_refrigeration_01_0"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_1"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_2"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_3"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_4"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_5"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_6"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_7"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_8"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_9"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_10"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_11"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_12"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_13"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_14"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_15"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_22"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_23"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_24"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_25"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_26"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_27"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_28"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_29"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_30"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_31"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_32"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_33"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_34"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_35"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_36"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_37"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_40"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_41"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_42"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}
TsarTransportAppliance["appliances_refrigeration_01_43"] = {"ATA2.TransportFridge", "ATA2.TransportFreezer"}

-- TCISConvertAppliance: the item is a movable appliance still in its container, and the new item is one of its conversions
function R.canConvertAppliance(chr, item, container, newItemName)
    if not (item and container and newItemName) then return false, "missing item" end
    if not instanceof(item, "Moveable") then return false, "not a movable" end
    if item:getContainer() ~= container then return false, "item moved" end
    local list = TsarTransportAppliance[item:getWorldSprite()]
    for _, name in ipairs(list or {}) do
        if name == newItemName then return true end
    end
    return false, "no conversion " .. tostring(item:getWorldSprite()) .. " -> " .. tostring(newItemName)
end

local function halfLength(v)
    local shape = v:getScript():getPhysicsChassisShape()
    return shape and shape:z() / 2 or 2
end

local function dist(ax, ay, bx, by)
    return math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by))
end

function R.wrecker(trailer)
    return trailer and (trailer:getPartById("ATA2VehicleWrecker") or trailer:getPartById("ATAVehicleWrecker"))
end

-- the vehicle may ride this trailer (same rule as ATA_ISVehicleMenu.getVehicleAtRearOfTrailer)
function R.isWreckerCompatible(trailer, vehicle)
    local trailerName = trailer:getScript():getName()
    local tlcConf = vehicle:getPartById("TCLConfig")
    local tlcTable = tlcConf and tlcConf:getTable("TCLConfig")
    if tlcTable and tlcTable.wreckerName == trailerName then return true end
    local wt = ATA2WreckerTable and ATA2WreckerTable[trailerName]
    return wt ~= nil and wt[vehicle:getScript():getName()] == true
end

-- ATAISLoadVehicle
function R.canLoadVehicle(chr, trailer, vehicle)
    if not (chr and trailer and vehicle) or trailer == vehicle then return false, "missing trailer or vehicle" end
    if trailer:isRemovedFromWorld() or vehicle:isRemovedFromWorld() then return false, "removed from the world" end
    local w = R.wrecker(trailer)
    if not w then return false, "no wrecker part" end
    if w:getInventoryItem() then return false, "trailer already loaded" end
    if not R.isWreckerCompatible(trailer, vehicle) then return false, "vehicle not allowed on this trailer" end
    for seat = 0, vehicle:getMaxPassengers() - 1 do
        if vehicle:getCharacter(seat) then return false, "vehicle occupied" end
    end
    if trailer:getCharacter(0) then return false, "trailer occupied" end
    local hl = halfLength(trailer)
    if dist(chr:getX(), chr:getY(), trailer:getX(), trailer:getY()) > hl + 4 then return false, "player too far from the trailer" end
    if dist(vehicle:getX(), vehicle:getY(), trailer:getX(), trailer:getY()) > hl + halfLength(vehicle) + 9 then
        return false, "vehicle too far from the trailer"
    end
    return true
end

-- ATAISLaunchVehicle: loaded trailer near the player, and the square is the menu's spot behind the trailer
function R.canLaunchVehicle(chr, trailer, square)
    if not (chr and trailer and square) then return false, "missing trailer or square" end
    if trailer:isRemovedFromWorld() then return false, "trailer removed" end
    local w = R.wrecker(trailer)
    if not (w and w:getInventoryItem() and w:getModData().scriptName) then return false, "trailer not loaded" end
    local hl = halfLength(trailer)
    if dist(chr:getX(), chr:getY(), trailer:getX(), trailer:getY()) > hl + 4 then return false, "player too far from the trailer" end
    local info = w:getTable("ATAVehicleWrecker")
    local spawnDist = info and tonumber(info.spawnDist) or 2
    local point = trailer:getWorldPos(0, 0, -hl - spawnDist, Vector3f.new())
    if dist(square:getX() + 0.5, square:getY() + 0.5, point:x(), point:y()) > 3 then return false, "launch square not behind the trailer" end
    return true
end
