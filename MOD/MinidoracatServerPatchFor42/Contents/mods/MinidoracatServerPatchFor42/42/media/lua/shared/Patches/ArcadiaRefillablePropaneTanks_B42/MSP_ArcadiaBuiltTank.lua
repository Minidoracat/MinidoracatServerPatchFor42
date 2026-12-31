--[[
MSP_ArcadiaBuiltTank — 避免自建的大型丙烷儲罐被當成地圖補充站

【上游】Arcadia Refillable Propane Tanks（Workshop 3786849936，mod id ArcadiaRefillablePropaneTanks_B42；載入 `42/`）。
upstream.json 有登記，Workshop 更新時 Action 會開 issue。

【缺陷】上游以圖塊名認補充站（shared/ArcadiaRefillablePropane_Shared.lua:55-108、:344-360）。[B42] Machinery
（Workshop 3780027195）的建造配方用同一組工業丙烷儲罐圖塊，玩家自己蓋的那座也會被認成地圖補充站。

【修法】包 `Depot.getSpriteName`（同檔 :344-347）：上游認補充站、找儲罐錨點、右鍵選單與每個動作開頭的檢查都經過這個欄位。
照配方蓋出來、又沒有上游存量紀錄的儲罐回 nil，上游就不把它當補充站；其餘一律回上游的結果。
地圖原有的物件是 IsoObject（`CellLoader.java:317-321`），照配方蓋的是可拆的 IsoThumpable（`ISBuildUtil.lua:372`），類別與旗標
都跟著存檔與封包走（`IsoObject.java:573-577`、`IsoThumpable.java:466,673`）。已經有存量紀錄的照舊能用、數字不動。

【為什麼不改上游】他人的 Workshop MOD，本服不重新發布。包一個欄位，補充站的規則與數值仍全部由上游決定。

【軟依賴】不 require 上游。`getActivatedMods()` 沒有該 MOD 就直接 return，不註冊事件、不印 log。客戶端（選單）與伺服器（存量）
都要裝。安裝時先確認上游的存量鍵、錨點分組沒變，也真的先經過 `getSpriteName`；不符就印一行 NOT installed，上游原樣運作。
上游載入時的圖塊分派與退回用的逐格掃描都先問 `Depot.isPersistentAnchorObject`，兩條路都會經過這裡。

【上游更新時要重核】見 upstream.json 的 recheck；離線測試 scripts/test_arcadia_built_tank.lua。
]]

local PREFIX = "[MinidoracatServerPatchFor42][ArcadiaRefillablePropaneTanks_B42]"
local MOD_ID = "ArcadiaRefillablePropaneTanks_B42"
local AMOUNT = "ArcadiaRefillablePropaneAmount" -- 上游 MODDATA_AMOUNT（:52）

local mods = getActivatedMods()
if not (mods:contains(MOD_ID) or mods:contains("\\" .. MOD_ID)) then return end

-- 自建儲罐四個朝向的圖塊 → 這一格的存量紀錄放在哪個錨點 { dx, dy, 錨點圖塊 }；SELF＝自己就是錨點。
-- 排列見 Machinery 的 machinery_propane_storage.txt:13-48，錨點分組同上游 SHARED_TANK_ANCHORS（:139-149）
local SELF = {}
local OWN = {
    industry_02_64 = SELF,
    industry_02_65 = { -1, 0, "industry_02_64" },
    industry_02_68 = { 0, 1, "industry_02_64" },
    industry_02_69 = { -1, 1, "industry_02_64" },
    industry_02_66 = SELF,
    industry_02_67 = { -1, 0, "industry_02_66" },
    industry_02_70 = { 0, 1, "industry_02_66" },
    industry_02_71 = { -1, 1, "industry_02_66" },
    industry_02_281 = SELF,
    industry_02_280 = { 1, 0, "industry_02_281" },
    industry_02_282 = { -1, 0, "industry_02_281" },
    industry_02_283 = { -2, 0, "industry_02_281" },
}
-- 朝東的後排與朝北、朝南：上游 1.9.9 不認；先列著，上游日後加進來時自建的一樣不算
for n = 284, 303 do OWN["industry_02_" .. n] = SELF end

-- 要呼叫的先看型別：Kahlua 的 pcall 接住錯誤前已經印了堆疊、錯誤計數加一（KahluaThread.java:878-880）
local function shaped(Depot)
    if type(Depot) ~= "table" or Depot.MODDATA_AMOUNT ~= AMOUNT then return false end
    for _, key in ipairs({ "SPRITES", "PERSISTENT_ANCHOR_SPRITES", "SHARED_TANK_ANCHORS" }) do
        if type(Depot[key]) ~= "table" then return false end
    end
    for _, key in ipairs({ "getSpriteName", "isDepotObject", "isPersistentAnchorObject", "resolveDepotObject" }) do
        if type(Depot[key]) ~= "function" then return false end
    end
    local anchors, Server = Depot.SHARED_TANK_ANCHORS, ArcadiaRefillablePropaneServer
    for name, own in pairs(OWN) do
        if (anchors[name] or name) ~= (own[3] or name) then return false end
    end
    return isClient() or type(Server) == "table" and type(Server.ensureDepot) == "function"
end

-- 假物件自己沒有圖塊：上游若改成不經 getSpriteName、直接讀物件，結果就不符
local function nothing() end
local function routed(Depot)
    local original, name, asked = Depot.getSpriteName, "industry_02_64", false
    local probe = { getSprite = nothing, getSquare = nothing, transmitModData = nothing, getModData = function() return {} end }
    Depot.getSpriteName = function(object)
        if object ~= probe then return nil end -- 上游若改成 Depot:getSpriteName(物件)，第一個參數就不是物件
        asked = true
        return name
    end
    local ok, result = pcall(function()
        if not (Depot.isDepotObject(probe) and Depot.isPersistentAnchorObject(probe)
            and Depot.resolveDepotObject(probe) == probe) then return false end
        name = nil
        if Depot.isDepotObject(probe) or Depot.isPersistentAnchorObject(probe) or Depot.resolveDepotObject(probe) then
            return false
        end
        asked = false
        return isClient() or not ArcadiaRefillablePropaneServer.ensureDepot(probe) and asked
    end)
    Depot.getSpriteName = original
    return ok and result
end

-- OnInitGlobalModData：單機到這時才載完 server/；早於世界區塊載入（IsoWorld.java:2093,2211）
local function install()
    if MSP_ArcadiaBuiltTank then return end
    local Depot = ArcadiaRefillablePropane
    if not (shaped(Depot) and routed(Depot)) then
        print(PREFIX .. " built tank check NOT installed: upstream shape changed; re-check upstream.json recheck notes")
        return
    end
    local original = Depot.getSpriteName

    local function built(object)
        return instanceof(object, "IsoThumpable") and object:isDismantable()
    end
    local function recorded(object)
        return object:hasModData() and object:getModData()[AMOUNT] ~= nil
    end

    Depot.getSpriteName = function(object)
        local name = original(object)
        local own = name and OWN[name]
        if not own or not built(object) or recorded(object) then return name end
        local square = own ~= SELF and object:getSquare()
        square = square and getCell():getGridSquare(square:getX() + own[1], square:getY() + own[2], square:getZ())
        local objects = square and square:getObjects()
        for i = 0, (objects and objects:size() or 0) - 1 do
            local anchor = objects:get(i)
            if original(anchor) == own[3] and built(anchor) and recorded(anchor) then return name end
        end
        return nil
    end
    MSP_ArcadiaBuiltTank = true
    print(PREFIX .. " built tank check installed")
end

Events.OnInitGlobalModData.Add(install)
