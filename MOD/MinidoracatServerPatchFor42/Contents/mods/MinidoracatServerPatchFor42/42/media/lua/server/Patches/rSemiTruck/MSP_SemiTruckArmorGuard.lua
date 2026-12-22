--[[
MSP_SemiTruckArmorGuard — W900 卡車裝甲補回零件耐久時的伺服器端驗證

【上游】rSemiTruck（Workshop 3409472393，mod id rSemiTruck；檔案在 common/）。upstream.json 有登記，Workshop 更新時 Action 會開 issue。

【缺陷】卡車裝甲由客戶端判斷要補回多少耐久，伺服器端（common/media/lua/server/W900Commands.lua:209-229）的檢查涵蓋不足。
細節不寫在公開檔。

【修法】在 OnInitGlobalModData 包住 rSemiTruck.ArmorSync.applyVehiclePartCondition（shared/rSemiTruck/ArmorSync.lua:30-61）：
上游的指令處理器執行時才從這張表取函式，伺服器上只有它呼叫。伺服器依車輛腳本的 table armor 核對零件、防護件與數值，
通過才交給上游套用；防護件的磨損改由伺服器在補回後計算（比例同上游 client/rSemiTruck.lua 的 ARMOR_GUARD_WEAR_RATE，
不足 1 點的累積在防護件的 modData）。引擎不再由防撞桿補回（使用者 2026-12-22 裁定）：引擎蓋沒裝或壞掉時，防撞桿不替引擎擋傷害；
其他裝甲零件照舊。判斷規則與理由寫在本 repo 不公開的維護文件。
沒套用、而且正常遊玩很少出現的請求，每個玩家第 1、10、100…次各印一行 armor repair not applied；包裝裡拿不到玩家，由排在上游後面的
OnClientCommand 處理器補上（同一事件依註冊順序呼叫，Event.java:52-64；OnInitGlobalModData 在 Lua 全部載入後才觸發）。
API：VehiclePart.getTable 回傳腳本表的副本（VehiclePart.java:135-142）、VehiclePart.getModData（:103-109）、
BaseVehicle.getSqlId 和存檔 vehicles.db 的 id 相同（BaseVehicle.java:465-467）。

【為什麼不改上游】他人的 Workshop MOD，本服不重新發布；只在上游套用耐久之前核對，套用與同步都由上游執行。

【軟依賴】不 require 上游。不是伺服器、或 getActivatedMods() 沒有 rSemiTruck 就直接 return：不註冊事件、不印 log。
上游在場但沒有這個函式時印一行 NOT installed，上游原樣。

【上游更新時要重核】離線測試 scripts/test_semitruck_armor_guard.lua 載入上游的指令處理器、客戶端裝甲程式與車輛腳本的裝甲表原樣跑；
照 upstream.json 的 recheck。
]]

if not isServer() then return end
local mods = getActivatedMods()
if not (mods:contains("rSemiTruck") or mods:contains("\\rSemiTruck")) then return end

local PREFIX = "[MinidoracatServerPatchFor42][rSemiTruck]"
local WEAR_KEY = "msp:armorWear" -- 防護件 modData：還沒扣掉的補回量（0～9）
local REPAIR_PER_WEAR = 10 -- 上游 ARMOR_GUARD_WEAR_RATE 0.10：補回 10 點，防護件扣 1 點

local function armorOf(part)
    local t = part:getTable("armor")
    if type(t) == "table" and (t.logic == "RotatorsLib" or t.logic == "rLib") then return t end
    return nil
end

local function guardId(armor) return type(armor.needs) == "table" and armor.needs.part or nil end

local function isGuard(v, id)
    for i = 0, v:getPartCount() - 1 do
        local armor = armorOf(v:getPartByIndex(i))
        if armor and guardId(armor) == id then return true end
    end
    return false
end

-- 回傳要套用的耐久與要磨損的防護件；nil＝不套用，第三個值是要記 log 的原因（正常客戶端也會送的沒有原因）
local function judge(v, part, want)
    local armor, id = armorOf(part), part:getId()
    if not armor then
        -- 正常客戶端會送防護件磨損後的耐久，同一輪補兩個零件時還會比伺服器剛扣完的高；磨損由伺服器算，都不套用
        if isGuard(v, id) then return nil end
        return nil, nil, "no armor on this part"
    end
    if type(want) ~= "number" then return nil, nil, "not a number" end
    local n = math.floor(want + 0.5) -- 四捨五入同上游
    if not (n > part:getCondition()) or id == "Engine" then return nil end -- NaN 比大小都是 false
    if n > (tonumber(armor.condition) or 0) then return nil, nil, "above the armor limit" end
    local lua = type(armor.lua) == "table" and armor.lua or {}
    if not lua.check and not part:getInventoryItem() then return nil, nil, "part not installed" end
    local need, guard = guardId(armor), nil
    if need then
        guard = v:getPartById(need)
        if not guard or not guard:getInventoryItem() or guard:getCondition() < (tonumber(armor.needs.condition) or 0) then
            return nil, nil, "armor plate missing or worn out"
        end
    end
    return n, lua.repair and guard or nil -- 上游只有設了 repair 回呼的零件會磨損防護件
end

-- Kahlua 數字都是 double，用乘法找 10 的次方，不靠 tostring 的格式
local function isPowerOfTen(n)
    local p = 1
    while p < n do p = p * 10 end
    return p == n
end

-- 帳號可以含換行等控制字元，寫進 log 前換掉；寫法同 tsarslib/MSP_TsarConvertApplianceGuard.lua 的 clip
local BAD = pcall(string.char, 0x2028) and ("[%c" .. string.char(0x80) .. "-" .. string.char(0x9F, 0x2028, 0x2029) .. "]") or "%c"

local refused = nil -- 這一則指令沒套用的原因，等 onCommand 補上玩家

local function onCommand(module, command, player)
    local why = refused
    if why == nil then return end
    refused = nil
    if module ~= "W900" or command ~= "applyArmorRepair" then return end
    local counts, name = MSP_SemiTruckArmorGuard.refused, tostring(player:getUsername())
    local n = (counts[name] or 0) + 1
    counts[name] = n
    if isPowerOfTen(n) then print(PREFIX .. " armor repair not applied: " .. why .. " by " .. name:gsub(BAD, "?") .. " (" .. n .. " total)") end
end

local function install()
    local sync = type(rSemiTruck) == "table" and rSemiTruck.ArmorSync
    local inner = type(sync) == "table" and sync.applyVehiclePartCondition
    local prev = MSP_SemiTruckArmorGuard
    if prev ~= nil and inner == prev.wrapper then return end
    if type(inner) ~= "function" then
        print(PREFIX .. " armor guard NOT installed: rSemiTruck.ArmorSync.applyVehiclePartCondition missing; re-check upstream.json recheck notes")
        return
    end

    local function wrapper(v, part, condition)
        refused = nil
        if not v or not part then return inner(v, part, condition) end
        local n, guard, why = judge(v, part, condition)
        local before = part:getCondition()
        if n == nil then
            if why then
                refused = v:getScript():getFullName() .. " vehicle=" .. v:getSqlId() .. " " .. part:getId() .. " " .. before .. " -> "
                    .. (type(condition) == "number" and condition or type(condition)) .. " (" .. why .. ")"
            end
            return false
        end
        local result = inner(v, part, n)
        if guard then
            local md = guard:getModData()
            local sum = (tonumber(md[WEAR_KEY]) or 0) + part:getCondition() - before
            local wear = math.floor(sum / REPAIR_PER_WEAR)
            md[WEAR_KEY] = sum - wear * REPAIR_PER_WEAR
            if wear > 0 then inner(v, guard, guard:getCondition() - wear) end -- 上游夾在 0～100
        end
        return result
    end

    sync.applyVehiclePartCondition = wrapper
    if prev == nil then Events.OnClientCommand.Add(onCommand) end
    MSP_SemiTruckArmorGuard = { inner = inner, wrapper = wrapper, refused = prev and prev.refused or {} }
    print(PREFIX .. " armor guard installed")
end

Events.OnInitGlobalModData.Add(install)
