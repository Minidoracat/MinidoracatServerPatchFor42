--[[
    Runtime sandbox settings reader.

    Project Zomboid registers the options from media/sandbox-options.txt.
    This helper deliberately reads SandboxVars every time it is called instead
    of caching values, so live admin/server changes affect new pings and active
    marker rendering immediately.
]]

require "WorldPing/WorldPing_Shared"

WorldPing.Settings = WorldPing.Settings or {}

if WorldPing.Settings._loaded then
    return
end

WorldPing.Settings._loaded = true

local VISIBILITY_VALUES = {
    [1] = 15,
    [2] = 30,
    [3] = 50,
    [4] = 50, -- Value is ignored when unlimitedVisibility is true.
}

local COOLDOWN_VALUES = {
    [1] = 0,
    [2] = 1,
    [3] = 2,
    [4] = 5,
}

local function enumIndex(value, defaultValue, maximum)
    local number = WorldPing.toFiniteNumber(value, defaultValue)
    number = math.floor(number + 0.5)
    return WorldPing.clamp(number, 1, maximum)
end

local function booleanValue(value, defaultValue)
    if value == nil then
        return defaultValue
    end

    if value == true or value == 1 or value == "true" or value == "1" then
        return true
    end

    if value == false or value == 0 or value == "false" or value == "0" then
        return false
    end

    return defaultValue
end

function WorldPing.Settings.read()
    local raw = nil

    if SandboxVars then
        raw = SandboxVars.WorldPingSystem
    end

    raw = raw or {}

    local visibilityIndex = enumIndex(raw.PingVisibilityRange, 2, 4)
    local cooldownIndex = enumIndex(raw.PingCooldown, 2, 4)
    local duration = WorldPing.toFiniteNumber(raw.PingDuration, 3)
    duration = WorldPing.clamp(math.floor(duration + 0.5), 2, 10)

    return {
        visibilityOption = visibilityIndex,
        visibilityRange = VISIBILITY_VALUES[visibilityIndex],
        unlimitedVisibility = visibilityIndex == 4,
        pingDuration = duration,
        pingCooldown = COOLDOWN_VALUES[cooldownIndex],
        restrictToFaction = booleanValue(raw.RestrictToFaction, false),
    }
end
