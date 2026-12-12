--[[
MSP_NeatBuildingReplaceObject — Neat Building 的商用玻璃牆蓋好後，其他玩家要重登才看得到窗

【上游】Neat Building（Workshop 3536052310，mod id Neat_Building，作者 Rocco、Afyrmo；42.22.2 載入 `42.22/`，42.23 有同內容的 `42.23/`）。
upstream.json 有登記（不留上游快照）。

【缺陷】6 種商用玻璃牆（entity_commercial_*glass*wall.txt）的 OnCreate 是 NB_BuildRecipeCode.WindowWall.OnCreate
（media/lua/server/buildrecipecode/nb_buildrecipecode.lua）：建一個 IsoWindow 加到格子上、把剛蓋好的牆框 thumpable 移掉，但沒有 return。
原版 ISBuildIsoEntity:create 收到 nil 就把 thumpable 送給客戶端（server/BuildingObjects/ISBuildIsoEntity.lua:748-771，42.22.2），
送的是已經移除的牆框，新窗沒送出去：其他玩家看不到窗，要重新載入那塊地圖才出現。
同檔的 BigGate.OnCreate（建 IsoDoor）同樣沒有 return，但目前沒有任何配方引用它。

【修法】包住上游函式：呼叫前記下格子上既有的 special objects，呼叫後上游自己回了值就原樣轉交；否則找出呼叫前不在、
型別對（WindowWall 是 IsoWindow、BigGate 是 IsoDoor）的物件，剛好一個就回 { replaceObject = true, object = 它 }，
讓原版送新物件。上游的錯誤不攔，照樣往上丟。格子要在呼叫前取：上游最後會把 thumpable 移出格子。
上游用 AddSpecialObject 加新物件，一定進 special objects（IsoGridSquare.java:5799-5809，getSpecialObjects 在 :9251）；
IsoObject 沒覆寫 equals／hashCode，Java 物件當 Lua 表鍵是身分比對。
安裝在 OnInitGlobalModData（GlobalModData.java:51-55）：在全部 Lua 載入之後、玩家能建造之前。
引擎用名字找 OnCreate 並快取（BaseCraftingLogic.callLuaObject，BaseCraftingLogic.java:716-725；LuaManager.java:1415-1417、1447），
第一次有人蓋之前就要換好。OnInitGlobalModData 再觸發一次時，函式已經是包裝就不再包。
單機在 perform、MP 在伺服器跑 OnCreate；MP 客戶端在 client/BuildingObjects/TimedActions/ISBuildAction.lua:215-220 就 return，不裝。

【為什麼不改上游】不改別人的 MOD 檔案；上游補上 return 之後，包裝直接轉交它的回傳值，沒有作用也無害。

【軟依賴】不 require 上游。MP 客戶端、或 getActivatedMods() 沒有 Neat_Building 就直接 return：不註冊事件、不印 log。
OnInitGlobalModData 時找不到 WindowWall.OnCreate 就印 NOT installed；BigGate.OnCreate 有就順手包，沒有不算失敗。

【E2E】MSP_NeatBuildingReplaceObject.original.WindowWall 是上游原函式；負對照在該場第一次建造之前放回（快取）。
正式服監控（scripts/remote/patch_status_watch.py）看 "window wall fix" 這行，改字樣要一起改。

【上游更新時要重核】見 upstream.json Neat_Building 那筆的 recheck；離線測試 scripts/test_neat_building_replace.lua 的「前提」FAIL＝上游改了。
]]

local PREFIX = "[MinidoracatServerPatchFor42][Neat_Building] window wall fix"

if isClient() then return end
local mods = getActivatedMods()
if not (mods:contains("Neat_Building") or mods:contains("\\Neat_Building")) then return end

local function wrap(original, javaClass)
    return function(params, ...)
        local thumpable = type(params) == "table" and params.thumpable or nil
        local square = thumpable and thumpable:getSquare()
        local before = {}
        if square then
            local list = square:getSpecialObjects()
            for i = 0, list:size() - 1 do before[list:get(i)] = true end
        end
        local result = original(params, ...)
        if result ~= nil or not square then return result end
        local found
        local list = square:getSpecialObjects()
        for i = 0, list:size() - 1 do
            local o = list:get(i)
            if not before[o] and instanceof(o, javaClass) then
                if found then return nil end
                found = o
            end
        end
        if found then return { replaceObject = true, object = found } end
        return nil
    end
end

local function install()
    local code = NB_BuildRecipeCode
    local windowWall = type(code) == "table" and type(code.WindowWall) == "table" and code.WindowWall
    if not (windowWall and type(windowWall.OnCreate) == "function") then
        print(PREFIX .. " NOT installed: NB_BuildRecipeCode.WindowWall.OnCreate not found; re-check upstream.json recheck notes")
        return
    end
    if MSP_NeatBuildingReplaceObject and windowWall.OnCreate == MSP_NeatBuildingReplaceObject.wrapper.WindowWall then return end
    local original = { WindowWall = windowWall.OnCreate }
    local wrapper = { WindowWall = wrap(original.WindowWall, "IsoWindow") }
    windowWall.OnCreate = wrapper.WindowWall
    local bigGate = type(code.BigGate) == "table" and code.BigGate
    if bigGate and type(bigGate.OnCreate) == "function" then
        original.BigGate = bigGate.OnCreate
        wrapper.BigGate = wrap(original.BigGate, "IsoDoor")
        bigGate.OnCreate = wrapper.BigGate
    end
    MSP_NeatBuildingReplaceObject = { original = original, wrapper = wrapper }
    print(PREFIX .. " installed (new windows" .. (wrapper.BigGate and " and gates" or "") .. " reach other players right away)")
end

Events.OnInitGlobalModData.Add(install)
