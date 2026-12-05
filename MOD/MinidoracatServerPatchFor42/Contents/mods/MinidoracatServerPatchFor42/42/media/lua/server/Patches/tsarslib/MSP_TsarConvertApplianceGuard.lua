--[[
MSP_TsarConvertApplianceGuard — Tsar's Common Library 家電轉換（物品欄右鍵「製作 運輸用…」）的伺服器端驗證

【上游】Tsar's Common Library（Workshop 3402491515，mod id tsarslib，核對版本 3.34；42.22 載入 `42.17/`，`42.23/` 要遊戲 42.23）。
upstream.json 有登記，Workshop 更新時 Action 會開 issue。

【缺陷】`42.17/media/lua/shared/TimedActions/TCISConvertAppliance.lua` 的 complete（:24-35）缺少伺服器端驗證。細節不寫在公開檔。
正常遊玩時這個動作只由物品欄右鍵選單排入（`42.17/…/client/CommonTemplates/Moveables/TCInvContextMovable.lua:90-112`）：
主物品欄裡、沒拿在手上、世界圖塊在選單表上的家具，換成表上列、物品 script 存在的運輸用物品。上游 3.34 的 `42.23/` 也有改動，42.22 不載入那個目錄。

【修法】在 OnInitGlobalModData（全部 Lua 已載入）包住 TCISConvertAppliance.complete：照選單的條件檢查，不合格就回 false、
不呼叫上游（原版把動作判為拒絕，玩家的物品不變，`ActionManager.java:74-101`）。轉換表用遊戲載入的上游版本選單用的那一張：
42.17/ 的選單表是客戶端檔裡的 local，伺服器拿不到，TRANSPORT 照抄。判斷規則與理由寫在本 repo 不公開的維護文件。
拒絕時每個玩家第 1、10、100…次各印一行（帳號、圖塊、物品名稱都換掉控制字元與換行類字元、截 80 字）。
已經是本補丁的包裝就不再包。執行期 reload 上游檔會回到上游原樣，直到重開；OnInitGlobalModData 再觸發時包新的那個。
只在 isServer()（專用服、合作主機）安裝。

【為什麼不改上游】tsarslib 是多個車輛 MOD 的前置函式庫，本服不重新發布他人 MOD；合格的轉換照原樣交給上游。

【軟依賴】不 require 上游。不是伺服器、或 getActivatedMods() 沒有 tsarslib 就直接 return：不註冊事件、不印 log。
tsarslib 在場但找不到 TCISConvertAppliance.complete 時印一行 NOT installed。

【上游更新時要重核】scripts/test_tsar_convert_appliance_guard.lua 比對選單表與 TRANSPORT、合格轉換與上游原樣的結果；
退場條件照 upstream.json 的 recheck 與維護文件，不只看上游有沒有改動。
]]

if not isServer() then return end
local mods = getActivatedMods()
if not (mods:contains("tsarslib") or mods:contains("\\tsarslib")) then return end

local PREFIX = "[MinidoracatServerPatchFor42][tsarslib]"

-- 與 42.17/media/lua/client/CommonTemplates/Moveables/TCInvContextMovable.lua:1-78 的 transportAppliance 相同（離線測試逐項比對）；
-- :7 沒有模組前綴的名稱原樣保留，與上游 42.23 的共用表一致
local OVEN, MICROWAVE, MEDICINE = { "ATA2.TransportOven" }, { "ATA2.TransportMicrowave" }, { "ATA2.TransportMedicine" }
local FRIDGE = { "ATA2.TransportFridge", "ATA2.TransportFreezer" }
local TRANSPORT = {
    fixtures_bathroom_01_28 = MEDICINE,
    fixtures_bathroom_01_29 = MEDICINE,
    fixtures_bathroom_01_37 = MEDICINE,
    fixtures_bathroom_01_38 = { "TransportMedicine" },
}
for i = 0, 31 do
    TRANSPORT["appliances_cooking_01_" .. i] = (i <= 15 or i >= 20 and i <= 23) and OVEN or i >= 24 and MICROWAVE or nil
end
for i = 0, 43 do
    if i <= 15 or i >= 22 and i <= 37 or i >= 40 then TRANSPORT["appliances_refrigeration_01_" .. i] = FRIDGE end
end

local function isPowerOfTen(n)
    local p = 1
    while p < n do p = p * 10 end
    return p == n
end

local function listed(list, name)
    if type(list) ~= "table" then return false end
    for _, allowed in ipairs(list) do
        if allowed == name then return true end
    end
    return false
end

-- 給 log 用：截 80 字、換掉控制字元（帳號、圖塊、名稱都可能來自客戶端）。Kahlua 的字串以 Java 字元為單位，%c 只含 0-31 與 127
-- （StringLib.java:1327-1328），C1 控制字元（含 U+0085）與 U+2028、U+2029 另外列；標準 Lua 的 string.char 不收 255 以上，只換 %c
local BAD = pcall(string.char, 0x2028) and ("[%c" .. string.char(0x80) .. "-" .. string.char(0x9F, 0x2028, 0x2029) .. "]") or "%c"
local function clip(s) return (tostring(s):sub(1, 80):gsub(BAD, "?")) end

-- 選單用的轉換表：上游 42.23/ 的選單讀共用表（同版的 TsarActionRules 有 canConvertAppliance），42.17/ 讀自己的 local 表
local function conversions(sprite)
    if type(TsarActionRules) == "table" and TsarActionRules.canConvertAppliance ~= nil then
        return type(TsarTransportAppliance) == "table" and TsarTransportAppliance[sprite] or nil
    end
    return TRANSPORT[sprite]
end

-- 回傳 nil＝放行（同選單的條件）；否則回固定的拒絕原因
local function refusal(self)
    local item, chr, container, name = self.item, self.character, self.container, self.newItemName
    if not instanceof(item, "Moveable") then return "not a movable" end
    if not instanceof(chr, "IsoPlayer") or container ~= chr:getInventory() then return "not in the main inventory" end
    if item:getContainer() ~= container or not container:contains(item) then return "item moved" end
    if chr:getPrimaryHandItem() == item or chr:getSecondaryHandItem() == item then return "item in hand" end
    if not listed(conversions(item:getWorldSprite()), name) then return "no conversion" end
    if getItem(name) == nil then return "unknown item" end
    return nil
end

local function install()
    local class = TCISConvertAppliance
    local current = type(class) == "table" and class.complete or nil
    local prev = MSP_TsarConvertApplianceGuard or {}
    if current ~= nil and current == prev.wrapper then return end
    if type(current) ~= "function" then
        print(PREFIX .. " appliance conversion guard NOT installed: TCISConvertAppliance.complete missing; re-check upstream.json recheck notes")
        return
    end
    local original = current
    local rejected = prev.rejected or {}

    local function wrapper(self)
        local why = refusal(self)
        if why == nil then return original(self) end
        local chr = self.character
        local who = instanceof(chr, "IsoPlayer") and chr:getUsername() or tostring(chr)
        local n = (rejected[who] or 0) + 1
        rejected[who] = n
        if isPowerOfTen(n) then
            if why == "no conversion" or why == "unknown item" then
                local name = self.newItemName
                why = why .. " " .. clip(self.item:getWorldSprite()) .. " -> " .. (type(name) == "string" and clip(name) or type(name))
            end
            print(PREFIX .. " appliance conversion rejected from " .. clip(who) .. ": " .. why .. " (" .. n .. " total)")
        end
        return false
    end

    class.complete = wrapper
    MSP_TsarConvertApplianceGuard = { original = original, wrapper = wrapper, rejected = rejected, TRANSPORT = TRANSPORT }
    print(PREFIX .. " appliance conversion guard installed")
end

Events.OnInitGlobalModData.Add(install)
