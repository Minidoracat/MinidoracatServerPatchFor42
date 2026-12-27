--[[
MSP_DaisyLootTables — 雛菊郡 6 種自訂房的 loot 表拿掉，房內容器改用原版 all 房的同類容器表

【上游】Daisy County B42 version（Workshop 3390753141，mod id `Daisy County B42 version`）。upstream.json 有登記
（房表內容不進公開 repo，watch_files 留空，以本機副本比對）。

【缺陷】不是程式錯誤，是本服的平衡取捨：上游 media/lua/server/items/ 替 28 種自訂房各寫一張房表，載入時直接賦值
SuburbsDistributions.<房名>，表裡只有 all，房內每個容器每次生成與重生都用它（ItemPickerJava.java:570-600，42.22.2）。
其中 Qiushengzhilu、Bier、Kaifazhe、Laosiji、Dachui、Yinhang 六張的量遠超過原版同類房間（大量武器、彈藥與現金）。
服主 2026-12-04 決定正式服裝雛菊郡，前提是拿掉這 6 張表；其他 22 張房表、WorldFiller_Daisy.lua、bag/manghe_Items.lua 不動。

【修法】OnPostDistributionMerge 時把這 6 個鍵設成 nil。房名不在 ItemPickerJava.rooms 裡時，引擎改用 all 房同類容器的表
（ItemPickerJava.java:602-611）。時機：專用伺服器在 doMinimumInit 載完全部 Lua（GameServer.java:1509-1511）之後才
IsoWorld.init（:798）；init 依序觸發 OnPreDistributionMerge、OnDistributionMerge、OnPostDistributionMerge（IsoWorld.java:1899-1901），
之後才 ItemPickerJava.Parse 讀 SuburbsDistributions 重建 rooms（:1914；ItemPickerJava.java:136-137、172-173）。
單機與 MP 客戶端在 GameLoadingState.java:149 載 server/、:307 才 IsoWorld.init。所以上游排在本 MOD 前後都一樣。
原版在 OnDistributionMerge 合併 Distributions 外掛表（SuburbsDistributions.lua:138-150），之後才清，經外掛表加回的同名鍵也清得掉。
之後有人再呼叫 IsoWorld.parseDistributions()（IsoWorld.java:3338-3341），讀到的表一樣沒有這些鍵。
已經生成過的容器不會變；重生（LootRespawn）也走 ItemPickerJava，跟著用 all 的表。

【為什麼不改上游】這是上游刻意做的寶箱房，不是錯誤；只是本服不要這麼多資源（服主：「我並不想要資源過多」）。

【軟依賴】不 require 上游。getActivatedMods() 沒有雛菊郡就直接 return：不註冊事件、不印 log。

【上游更新時要重核】見 upstream.json 3390753141 的 recheck；離線測試 scripts/test_daisy_loot_tables.lua 的「前提」FAIL＝上游改了房表。
]]

local PREFIX = "[MinidoracatServerPatchFor42][Daisy County]"
local MOD_ID = "Daisy County B42 version"
local ROOMS = { "Qiushengzhilu", "Bier", "Kaifazhe", "Laosiji", "Dachui", "Yinhang" }

local mods = getActivatedMods()
if not (mods:contains(MOD_ID) or mods:contains("\\" .. MOD_ID)) then return end

local function removeTables()
    local missing = {}
    for _, room in ipairs(ROOMS) do
        if SuburbsDistributions[room] == nil then missing[#missing + 1] = room end
        SuburbsDistributions[room] = nil
    end
    local removed = #ROOMS - #missing
    if #missing == 0 then
        print(PREFIX .. " removed " .. removed .. " custom room loot tables; those rooms use the \"all\" tables")
    else
        print(PREFIX .. " removed " .. removed .. "/" .. #ROOMS .. " custom room loot tables; not found: "
            .. table.concat(missing, ", ") .. " (re-check upstream.json recheck notes)")
    end
end

Events.OnPostDistributionMerge.Add(removeTables)
