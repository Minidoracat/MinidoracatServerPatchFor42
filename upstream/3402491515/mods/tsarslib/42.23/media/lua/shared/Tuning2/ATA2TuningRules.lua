-- Tuning 2.0 requirements, shared by the timed actions (client, and server in MP), ATA.consumeItems and the
-- tuning window (ISVehicleTuning2:IsRecipeValid uses checkState).
-- Before 42.23 only the tuning window checked recipes, skills, materials, tools and required parts:
-- the actions (and so the server) accepted any request.
require "ATA2TuningTable"

ATA2TuningRules = ATA2TuningRules or {}
local R = ATA2TuningRules

-- "BlowTorch", "base:wrench", "weldingmask"... -> ItemTag or nil (same lookup as the tuning window)
function R.getTag(name)
    if not name or name == "" then return nil end
    local ok, tag = pcall(function() return ItemTag.get(ResourceLocation.of(name)) end)
    if ok then return tag end
    return nil
end

-- "MetalPipe" -> "Base.MetalPipe", "Base__Wrench" -> "Base.Wrench"; a tag ("base:wrench") is returned as is
function R.fullType(name)
    name = name:gsub("__", ".")
    if not name:find("%.") and not name:find(":") then name = "Base." .. name end
    return name
end

-- every item of the container (recursive) matching the type, then the items carrying the tag of the same name
function R.findItems(container, name)
    local list, seen = {}, {}
    local key = name:gsub("__", ".")
    local arr = container:getAllTypeRecurse(R.fullType(key))
    for i = 0, arr:size() - 1 do
        local it = arr:get(i)
        seen[it] = true
        list[#list + 1] = it
    end
    local tag = R.getTag(key)
    if tag then
        local tarr = container:getAllTagRecurse(tag, ArrayList.new())
        for i = 0, tarr:size() - 1 do
            local it = tarr:get(i)
            if not seen[it] then
                seen[it] = true
                list[#list + 1] = it
            end
        end
    end
    return list
end

-- available amount: uses for drainables, items otherwise
function R.available(container, name)
    local n = 0
    for _, it in ipairs(R.findItems(container, name)) do
        if it:IsDrainable() then n = n + it:getCurrentUses() else n = n + 1 end
    end
    return n
end

function R.getModel(vehicle, part, modelName)
    local vt = ATA2TuningTable[vehicle:getScript():getName()]
    local pt = vt and vt.parts[part:getId()]
    return pt and modelName and pt[modelName]
end

function R.isCheating(chr)
    return ISVehicleMechanics and ISVehicleMechanics.cheat or (chr and chr.isMechanicsCheat and chr:isMechanicsCheat())
end

-- model being tested by ISInstallTuningVehiclePart:isValid -> vehicle:canInstallPart -> ATATuning2.InstallTest.Tuning
-- (a plain Lua field: before 42.23 the model went through the character's modData, saved with the player)
R.installModel = nil

-- Rules that depend on the vehicle and the character, not on the items: ok, reason, code.
-- code (for the tuning window): "alreadyInstalled", "requireModel", "notInstalled", "notEmpty", "recipe", "skill",
-- "requireInstalled", "requireUninstalled", "unknownModel".
function R.checkState(chr, vehicle, part, modelName, action)
    if not (chr and vehicle and part) then return false, "missing character, vehicle or part", "unknownModel" end
    local model = R.getModel(vehicle, part, modelName)
    if not model then return false, "unknown model " .. tostring(modelName), "unknownModel" end
    local t = model[action]
    if type(t) ~= "table" then return false, "no " .. action .. " table", "unknownModel" end
    local md = part:getModData().tuning2

    if action == "install" then
        if t.requireModel and t.requireModel ~= "" then
            if md and md.model ~= t.requireModel then return false, "requires model " .. t.requireModel, "requireModel" end
        elseif part:getInventoryItem() then
            return false, "already installed", "alreadyInstalled"
        end
    else
        if not part:getInventoryItem() then return false, "not installed", "notInstalled" end
        if round(part:getContainerContentAmount(), 3) > 0 then return false, "container not empty", "notEmpty" end
    end

    for _, recipe in ipairs(t.recipes or {}) do
        if not chr:isRecipeKnown(recipe) then return false, "recipe " .. tostring(recipe), "recipe" end
    end
    for perkName, level in pairs(t.skills or {}) do
        local perk = Perks.FromString(perkName)
        if perk and chr:getPerkLevel(perk) < level then return false, "skill " .. perkName, "skill" end
    end
    for _, partId in ipairs(t.requireInstalled or {}) do
        local p = vehicle:getPartById(partId)
        if p and not p:getInventoryItem() then return false, "requires installed " .. partId, "requireInstalled" end
    end
    for _, partId in ipairs(t.requireUninstalled or {}) do
        local p = vehicle:getPartById(partId)
        if p and p:getInventoryItem() then return false, "requires uninstalled " .. partId, "requireUninstalled" end
    end
    return true
end

-- materials (use) and tools of an install/uninstall table, looked for in a list of containers
-- (the inventory for the actions; the inventory and the nearby containers for the tuning window)
function R.checkItems(t, containers)
    for name, count in pairs(t.use or {}) do
        local n = 0
        for _, c in ipairs(containers) do n = n + R.available(c, name) end
        if n < count then return false, "material " .. name end
    end
    for _, name in pairs(t.tools or {}) do
        local found = false
        for _, c in ipairs(containers) do
            if #R.findItems(c, name) > 0 then found = true break end
        end
        if not found then return false, "tool " .. name end
    end
    return true
end

-- ok, reason. action = "install" | "uninstall". Used by the timed actions (client, and server in MP).
function R.check(chr, vehicle, part, modelName, action)
    if not (chr and vehicle and part) then return false, "missing character, vehicle or part" end
    if R.isCheating(chr) then return true end
    local ok, reason = R.checkState(chr, vehicle, part, modelName, action)
    if not ok then return false, reason end
    return R.checkItems(R.getModel(vehicle, part, modelName)[action], { chr:getInventory() })
end

-- a vanilla part kept by an installed tuning protection (protectionRequireUninstalled) -> name of that protection
function R.lockedBy(vehicle, part)
    local md = part and part:getModData().tuning2
    for protId, on in pairs(md and md.protectionRequireUninstalled or {}) do
        local prot = on and vehicle:getPartById(protId)
        if prot and prot:getInventoryItem() then return protId end
    end
    return nil
end
