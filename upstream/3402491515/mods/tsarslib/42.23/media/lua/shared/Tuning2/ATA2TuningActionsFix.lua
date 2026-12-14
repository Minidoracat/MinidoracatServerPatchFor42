-- 42.23 fixes around the Tuning 2.0 actions.
-- 1. ATA.consumeItems: the tuning window accepts an item by type OR by tag (a blowtorch of another mod tagged
--    base:blowtorch), the old consumption only looked for the exact type and crashed on nil (item:IsDrainable()).
--    Now: exact type first, then the tag of the same name; nothing missing -> nothing crashes; keys in a fixed order.
-- 2. A vanilla part kept by an installed tuning protection (Windshield under its grille...) could be uninstalled by
--    the vanilla action: only the mechanics window greyed the option. The action now refuses it too.
-- Note: on a dedicated server a client's timed action is rebuilt with new() and only complete() runs (no
-- isValid, see NetTimedAction): every rule is therefore checked in complete() as well.
require "ATAActionsTools"
require "Tuning2/ATA2TuningRules"
require "Vehicles/TimedActions/ISUninstallVehiclePart"

ATA = ATA or {}

local function ReduceUses(inventoryItem, consumedUses)
    if not inventoryItem then return end
    inventoryItem:setUsedDelta(inventoryItem:getCurrentUsesFloat() - inventoryItem:getUseDelta() * consumedUses)
    if inventoryItem:getCurrentUses() < 0 then inventoryItem:setUsedDelta(0) end
    sendItemStats(inventoryItem)
    if inventoryItem:getCurrentUsesFloat() <= 0.0001 then
        inventoryItem:UseAndSync()
    end
end

function ATA.consumeItems(use, character)
    local firstCondition = nil
    if not use then return firstCondition end
    local inventory = character:getInventory()
    local names = {}
    for name in pairs(use) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        local num = use[name]
        local items = ATA2TuningRules.findItems(inventory, name)
        if #items == 0 then
            print('ERROR ATA.consumeItems no item matches ' .. tostring(name) .. ' (type or tag) at consumption time.')
        else
            if not firstCondition then
                local best = nil
                for _, it in ipairs(items) do
                    if not best or it:getCondition() > best:getCondition() then best = it end
                end
                firstCondition = best:getCondition()
            end
            for _, item in ipairs(items) do
                if num <= 0 then break end
                if item:IsDrainable() then
                    local availableUses = item:getCurrentUses()
                    if availableUses > 0 then
                        local used = math.min(availableUses, num)
                        ReduceUses(item, used)
                        num = num - used
                    end
                else
                    character:removeFromHands(item)
                    local container = item:getContainer()
                    if container then
                        container:Remove(item)
                        sendRemoveItemFromContainer(container, item)
                    end
                    num = num - 1
                end
            end
            if num > 0 then
                print('ERROR ATA.consumeItems ' .. tostring(name) .. ': ' .. tostring(num) .. ' missing at consumption time.')
            end
        end
    end
    return firstCondition
end

-- 3. The tuning actions enforce the tuning window rules (recipes, skills, materials, tools, required parts):
--    before, isValid only tested "slot empty", so the server accepted any request. Wrapped here rather than
--    edited in the action files: other mods ship those files (tsarslibb42fix replaces them by path), and the
--    require below loads whichever file wins, so the wrap always applies to the final class.
require "TimedActions/ISInstallTuningVehiclePart"
require "TimedActions/ISUninstallTuningVehiclePart"

local function wrapRules(class, action)
    if class.ata2RulesWrapped then return end
    class.ata2RulesWrapped = true
    local baseIsValid, baseComplete = class.isValid, class.complete
    class.isValid = function(self)
        if not ATA2TuningRules.isCheating(self.character)
                and not ATA2TuningRules.check(self.character, self.vehicle, self.part, self.modelName, action) then
            return false
        end
        return baseIsValid(self)
    end
    class.complete = function(self)
        if not ATA2TuningRules.isCheating(self.character) then
            local ok, reason = ATA2TuningRules.check(self.character, self.vehicle, self.part, self.modelName, action)
            if not ok then
                print("ATA2 tuning: " .. action .. " of " .. tostring(self.part and self.part:getId()) .. "/" .. tostring(self.modelName) .. " refused: " .. tostring(reason))
                return false
            end
        end
        return baseComplete(self)
    end
end
wrapRules(ISInstallTuningVehiclePart, "install")
wrapRules(ISUninstallTuningVehiclePart, "uninstall")

local vanillaUninstallIsValid = ISUninstallVehiclePart.isValid
function ISUninstallVehiclePart:isValid()
    if not vanillaUninstallIsValid(self) then return false end
    if ATA2TuningRules.isCheating(self.character) then return true end
    if self.vehicle and self.part and ATA2TuningRules.lockedBy(self.vehicle, self.part) then return false end
    return true
end

-- a dedicated server rebuilds a client's timed action and only runs new() then complete(), never isValid():
-- the lock must be checked in complete() too
local vanillaUninstallComplete = ISUninstallVehiclePart.complete
function ISUninstallVehiclePart:complete()
    if not ATA2TuningRules.isCheating(self.character) and self.vehicle and self.part then
        local by = ATA2TuningRules.lockedBy(self.vehicle, self.part)
        if by then
            print("ATA2 tuning: uninstall of " .. tostring(self.part:getId()) .. " refused, kept by " .. tostring(by))
            return false
        end
    end
    return vanillaUninstallComplete(self)
end

-- 4. (S1) The model under test no longer goes through the character's modData: drop the key left by older versions.
Events.OnCreatePlayer.Add(function(_, player)
    local md = player and player:getModData()
    if md and md.tryInstallTuning2Model ~= nil then md.tryInstallTuning2Model = nil end
end)
