--[[
MSP_DamnEngineSalvage — 有裝甲程式的車拿取引擎零件時的伺服器端處理

【上游】that DAMN Library（Workshop 3171167894，mod id damnlib，作者 KI5／bikinihorst），以及 MSP_DamnArmorCommandGuard 的
ARMOR 表那些 KI5 車輛 MOD 的客戶端裝甲程式；拿零件的動作是原版 shared/Vehicles/TimedActions/ISTakeEngineParts.lua（42.23.0）。
upstream.json 的 damnlib 那筆登記本補丁，照它的 recheck 重核（上游宣告 On Lockdown，repo 不留上游快照）。

【缺陷】有裝甲程式的車，裝甲程式補回引擎耐久的方式和原版「拿取引擎零件」沒有配合，同一具引擎拿到的零件會比它實際剩下的多。
細節不寫在公開檔。

【修法】在 OnInitGlobalModData 包住 ISTakeEngineParts.complete（伺服器在動作時間到時呼叫，NetTimedAction.java:131-139）。
只處理 ARMOR 表車種的引擎；其他車原樣交給內層、只多記下面那行 log；不是引擎的零件或參數型別不對的請求原樣交給內層（修正包在那裡檢查並節流 log）。
拿完零件後重設 damnlib 存在引擎上的耐久基準、送給客戶端，並丟掉裝甲守衛記的舊基準；
引擎記一個標記，之後再拿時依 FLOOR 表調整可拿的耐久，不足時回 false（不給零件、不給經驗，客戶端收到拒絕，ActionManager.java:74-101）。
內層沒有把引擎歸 0（拒絕，或在歸 0 之前丟錯）時，暫扣的耐久放回原值；歸 0 之後才丟錯照拿成處理，錯誤照樣往外丟。
判斷規則與理由寫在本 repo 不公開的維護文件。
ARMOR、FLOOR 表與舊基準在呼叫當下從 MSP_DamnArmorCommandGuard 讀（同一資料夾的裝甲守衛）；讀不到就照其他車處理，第一次印一行 inactive。
拒絕時每個玩家第 1、10、100…次各印一行。已經是本補丁的包裝就不再包。只在 isServer()（專用服、合作主機）安裝。
每次拿成（引擎從有耐久變 0，不分車種）記一行 engine parts taken：車種、車輛編號、拿之前的引擎耐久、實際拿到幾個、玩家
（其他車不包 pcall，內層丟錯就不記）。
原版的動作紀錄由客戶端送來，沒有車輛編號與數量（ISLogSystem.lua:39-72）。車輛編號是 getSqlId()，和存檔 vehicles.db 的 id 相同
（BaseVehicle.java:465-467、VehiclesDB2.java:304-306、1078）；數量是主背包拿之前、之後的差（ItemContainer.getCountType，ItemContainer.java:1455-1460）。
API：VehiclePart.setCondition 夾在 0～100、不送封包（VehiclePart.java:870-896）、BaseVehicle.transmitPartModData 只在伺服器標記下次送出
（BaseVehicle.java:8264-8271）、VehiclePart.getModData（VehiclePart.java:103-109）、instanceof 遇到 nil 回 false（LuaManager.java:3082-3086）。

【為什麼不改上游】上游宣告 On Lockdown（不得修改、重新打包或散布其檔案）；拿零件的動作是原版。本補丁不含上游內容，只換一個方法。

【軟依賴】不 require 上游。不是伺服器、或 getActivatedMods() 沒有 damnlib 就直接 return：不註冊事件、不印 log。

【E2E】MSP_DamnEngineSalvage.inner 是包上去時的 complete；負對照要拿掉本補丁時，用 ServerPatch 上一版跑（車管在開服後才包在外層，
換回類別上的方法會連它一起拿掉）。

【上游更新時要重核】離線測試 scripts/test_damn_engine_salvage.lua 載入原版 ISTakeEngineParts.lua 與 damnlib 的伺服器裝甲處理器原樣跑；
原版 complete 的開頭或算零件的方式改了、damnlib 存耐久基準的欄位改了，照它印出的差異改這裡。
]]

local PREFIX = "[MinidoracatServerPatchFor42][damnlib]"

if not isServer() then return end
local mods = getActivatedMods()
if not (mods:contains("damnlib") or mods:contains("\\damnlib")) then return end

local MARK = "msp:engineHarvested"
local MIN_LEFT = 10 -- 原版選單：引擎耐久超過 10 才給拿零件（client/Vehicles/ISUI/ISVehicleMechanics.lua:325-326）
local PARTS = "Base.EngineParts" -- 原版 complete 加進主背包的物品（ISTakeEngineParts.lua:47）

-- Kahlua 數字都是 double，用乘法找 10 的次方，不靠 tostring 的格式
local function isPowerOfTen(n)
    local p = 1
    while p < n do p = p * 10 end
    return p == n
end

local function install()
    local prev = MSP_DamnEngineSalvage
    local current = type(ISTakeEngineParts) == "table" and ISTakeEngineParts.complete or nil
    if prev ~= nil and current == prev.wrapper then return end
    if type(current) ~= "function" then
        print(PREFIX .. " engine salvage guard NOT installed: ISTakeEngineParts.complete missing; re-check upstream.json recheck notes")
        return
    end
    local inner = current
    local rejected = prev and prev.rejected or {}
    local warned = false

    local function refuse(self, script, id, cond, floor)
        local name = self.character and self.character:getUsername() or "?"
        local n = (rejected[name] or 0) + 1
        rejected[name] = n
        if isPowerOfTen(n) then
            print(PREFIX .. " engine salvage refused " .. script .. " " .. id .. " " .. cond .. " (floor " .. floor .. ") by "
                .. tostring(name) .. " (" .. n .. " total)")
        end
        return false
    end

    local function logTaken(self, v, script, cond, had)
        print(PREFIX .. " engine parts taken: " .. script .. " vehicle=" .. v:getSqlId() .. " engine=" .. cond .. " parts="
            .. (self.character:getInventory():getCountType(PARTS) - had) .. " by " .. tostring(self.character:getUsername()))
    end

    local function wrapper(self)
        local part, v, guard = self.part, self.vehicle, MSP_DamnArmorCommandGuard
        if self.item == nil or not instanceof(part, "VehiclePart") or part:getId() ~= "Engine" or not instanceof(v, "BaseVehicle") then
            return inner(self)
        end
        local script, cond = v:getScript():getFullName(), part:getCondition()
        local had = self.character:getInventory():getCountType(PARTS)
        local ready = type(guard) == "table" and type(guard.ARMOR) == "table" and type(guard.FLOOR) == "table"
        if not ready and not warned then
            warned = true
            print(PREFIX .. " engine salvage guard inactive: MSP_DamnArmorCommandGuard missing; armored engines are taken like vanilla")
        end
        if not ready or not guard.ARMOR[script] then
            local result = inner(self)
            if cond > 0 and part:getCondition() == 0 then logTaken(self, v, script, cond, had) end
            return result
        end
        local id, md = "Engine", part:getModData()
        local floor = md[MARK] and guard.FLOOR[script] and guard.FLOOR[script][id]
        local cut = nil
        if type(floor) == "number" and floor > 0 then
            if cond - floor <= MIN_LEFT then return refuse(self, script, id, cond, floor) end
            cut = cond - floor
            part:setCondition(cut) -- 不送出：同一次呼叫裡拿完是 0，沒拿成就放回
        end
        local ok, result, trace = pcall(inner, self)
        local after = part:getCondition()
        if cut ~= nil and after == cut then
            part:setCondition(cond)
        elseif after == 0 and (cut or cond) > 0 then
            md.saveCond = 0
            md["damn:savedCondition"] = 0
            md[MARK] = true
            v:transmitPartModData(part)
            local r = guard.recent and guard.recent[v]
            if r then r.parts[id] = nil end
            logTaken(self, v, script, cond, had)
        end
        if not ok then error(result, trace or 0) end
        return result
    end

    ISTakeEngineParts.complete = wrapper
    MSP_DamnEngineSalvage = { inner = inner, wrapper = wrapper, rejected = rejected, MARK = MARK, MIN_LEFT = MIN_LEFT }
    print(PREFIX .. " engine salvage guard installed")
end

Events.OnInitGlobalModData.Add(install)
