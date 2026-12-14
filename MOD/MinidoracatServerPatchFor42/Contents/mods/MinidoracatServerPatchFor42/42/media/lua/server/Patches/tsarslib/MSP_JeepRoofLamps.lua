-- tsarslib (3402491515) + ATA_Jeep (3407042038)：一代側、後燈距離只有 0.1，車頂燈開關要等遊戲分鐘更新。
-- 客戶端加寬前燈、補足側後光束，伺服器只同步開關，不改存檔裡的照射參數。
-- 直接改上游共用範本會波及其他車，訂閱更新也會覆蓋，故只外掛到本服三款 Jeep。
-- 冷車無人時新裝的燈泡和原廠頭燈一樣等車輛喚醒，不改零件計時。
if not isClient() and not isServer() then return end
local mods = getActivatedMods()
local function enabled(id)
    return mods:contains(id) or mods:contains("\\" .. id)
end
if not enabled("tsarslib") or not enabled("ATA_Jeep") then return end

local jeeps = { ["Base.ATAJeepArcher"] = true, ["Base.ATAJeepRubicon"] = true, ["Base.ATAJeepClassic"] = true }
local function hasJeep()
    local scripts = getScriptManager()
    for name in pairs(jeeps) do
        if scripts:getVehicle(name) then return true end
    end
end
if not hasJeep() then return end

-- 橫、縱偏移（半車寬／半車長）、距離、強度、光錐。引擎只有 Rear 會轉向，左右用偏移和近距廣角補側面。
local beams = {
    ATARoofLampFront = { 0, 1.3, 28, 0.75, 0.55 },
    ATARoofLampLeft = { 1.45, -0.85, 8, 0.68, -0.45 },
    ATARoofLampRight = { -1.45, -0.85, 8, 0.68, -0.45 },
    ATARoofLampRear = { 0, -1.25, 10, 0.65, 0.25 },
}

if isClient() then
    Events.OnSpawnVehicleEnd.Add(function(vehicle)
        if not jeeps[vehicle:getScriptName()] then return end
        for id, b in pairs(beams) do
            local part = vehicle:getPartById(id)
            -- 燈表已按零件編好，只改原物件，不新增燈，也不重跑會清空燈泡的 Create。
            if part and part:getLight() then part:createSpotLight(b[1], b[2], b[3], b[4], b[5], 0) end
        end
    end)
    return
end

local tracked = {}
local function sync(vehicle, lamps)
    local on = vehicle:getHeadlightsOn() and vehicle:getBatteryCharge() > 0
    if not on and not lamps.wasOn then return end
    lamps.wasOn = on
    -- 休眠時引擎只巡已亮的燈。不要喚醒一盞久未更新的燈，否則會補扣停車期間的電。
    local awake = on and (vehicle:needPartsUpdate() or vehicle:isAlarmActive())
    for i = 1, #lamps do
        local part = lamps[i]
        local active = on and part:getInventoryItem() ~= nil
        if not active or awake then part:setLightActive(active) end
    end
end

Events.OnSpawnVehicleEnd.Add(function(vehicle)
    -- 重載腳本可能保留同一台車，卻換掉車種或零件。
    if tracked[vehicle] then tracked[vehicle] = nil end
    if not jeeps[vehicle:getScriptName()] then return end
    local lamps = { wasOn = true }
    for id in pairs(beams) do
        local part = vehicle:getPartById(id)
        if part and part:getLight() then lamps[#lamps + 1] = part end
    end
    if #lamps > 0 then tracked[vehicle] = lamps end
end)

Events.OnInitGlobalModData.Add(function()
    -- 在原版命令之後讀車上的結果，不用客戶端提供的值，也不另跑耗電回呼。
    Events.OnClientCommand.Add(function(module, command, player)
        if module ~= "vehicle" or command ~= "setHeadlightsOn" then return end
        local vehicle = player:getVehicle()
        local lamps = vehicle and tracked[vehicle]
        if lamps and vehicle:getDriver() == player then sync(vehicle, lamps) end
    end)
    -- 警報、燈泡裝拆和電池耗盡不經過開燈命令。只巡已載入的目標車。
    local ticks, removed = 0, {}
    Events.OnTick.Add(function()
        ticks = ticks + 1
        if ticks < 2 then return end
        ticks = 0
        for vehicle, lamps in pairs(tracked) do
            if vehicle:isRemovedFromWorld() then
                removed[#removed + 1] = vehicle
            else
                sync(vehicle, lamps)
            end
        end
        for i = #removed, 1, -1 do
            tracked[removed[i]] = nil
            removed[i] = nil
        end
    end)
    print("[MinidoracatServerPatchFor42][tsarslib] Jeep roof lamps installed")
end)
