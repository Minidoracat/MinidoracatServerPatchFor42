--[[
MSP_MapLootTables — 拿掉地圖 MOD 的自訂房 loot 表，房內容器改用原版 all 房的同類容器表

【上游】三張地圖各自判斷，沒裝的那張零行為（清單在下面的 MAPS）：
  Daisy County B42 version（Workshop 3390753141）、Greenleaf B42 version（3602388131）、Nettle Township B42 version（3391349130）。
upstream.json 各有登記（上游沒附授權，房表內容不進公開 repo，watch_files 留空，以本機副本比對）。

【缺陷】不是程式錯誤，是本服的平衡取捨：上游 media/lua/server/items/ 替自訂房各寫一張房表，載入時直接賦值
SuburbsDistributions.<房名>，房內容器每次生成與重生都用它（ItemPickerJava.java:570-600，42.23.0），量或種類遠超過原版同類房間。
  雛菊郡：28 張裡的 6 張（服主 2026-12-04 決定裝雛菊郡的前提）；其他 22 張、WorldFiller_Daisy.lua、bag/manghe_Items.lua 不動。
  綠葉鎮：只有 1 張（服主 2026-12-27 選「拿掉，改成一般掉落」）；背包內容物的外掛表 DamiaoBackPack_Items.lua 不動，沒有背包就用不到。
  蕁麻鎮：7 張全拿掉（同上）。Bianpao 在地上，Duanzao 地上與地下室都有，baizi、lingyin、qinxiang、xingye、yegong 只在
  隨機地下室（media/binmap/*.pzby；存檔已有 map_basements.bin 時不會替新地圖生成，Basements.java:113-127）。

【修法】OnPostDistributionMerge 時把這些鍵設成 nil。房名不在 ItemPickerJava.rooms 裡時，引擎改用 all 房同類容器的表
（ItemPickerJava.java:602-611），all 沒有那種容器就用 all 房的 other（:685-692，NO_GENERIC_LOOT_CONTAINERS 列的除外）。時機：專用伺服器在 doMinimumInit 載完全部 Lua
（GameServer.java:1476-1478）之後才 IsoWorld.init（:799）；init 依序觸發 OnPreDistributionMerge、OnDistributionMerge、
OnPostDistributionMerge（IsoWorld.java:1911-1913），之後才 ItemPickerJava.Parse 讀 SuburbsDistributions 重建 rooms
（:1926；ItemPickerJava.java:136-137、172-183）。單機與 MP 客戶端在 GameLoadingState.java:148 載 server/、:306 才 IsoWorld.init。
所以上游排在本 MOD 前後都一樣。原版在 OnDistributionMerge 合併 Distributions 外掛表（SuburbsDistributions.lua:138-150），
之後才清，經外掛表加回的同名鍵也清得掉。之後有人再呼叫 IsoWorld.parseDistributions()（IsoWorld.java:3261-3264），讀到的表一樣沒有這些鍵。
已經生成過的容器不會變；重生（LootRespawn）也走 ItemPickerJava，跟著用 all 的表。

【為什麼不改上游】這是上游刻意做的寶箱房，不是錯誤；只是本服不要這麼多資源（服主：「我並不想要資源過多」）。

【軟依賴】不 require 上游。getActivatedMods() 沒有那張地圖就不註冊事件、不印 log。

【上游更新時要重核】見 upstream.json 各筆的 recheck；離線測試 scripts/test_map_loot_tables.lua 的「前提」FAIL＝上游改了房表。
]]

local PREFIX = "[MinidoracatServerPatchFor42]"
local MAPS = {
    { id = "Daisy County B42 version", label = "[Daisy County]",
        rooms = { "Qiushengzhilu", "Bier", "Kaifazhe", "Laosiji", "Dachui", "Yinhang" } },
    { id = "Greenleaf B42 version", label = "[Greenleaf]", rooms = { "damiao" } },
    { id = "Nettle Township B42 version", label = "[Nettle Township]",
        rooms = { "Bianpao", "Duanzao", "baizi", "lingyin", "qinxiang", "xingye", "yegong" } },
}

local function removeTables(map)
    local missing = {}
    for _, room in ipairs(map.rooms) do
        if SuburbsDistributions[room] == nil then missing[#missing + 1] = room end
        SuburbsDistributions[room] = nil
    end
    local removed = #map.rooms - #missing
    if #missing == 0 then
        print(PREFIX .. map.label .. " removed " .. removed .. " custom room loot tables; those rooms use the \"all\" tables")
    else
        print(PREFIX .. map.label .. " removed " .. removed .. "/" .. #map.rooms .. " custom room loot tables; not found: "
            .. table.concat(missing, ", ") .. " (re-check upstream.json recheck notes)")
    end
end

local mods = getActivatedMods()
for _, map in ipairs(MAPS) do
    if mods:contains(map.id) or mods:contains("\\" .. map.id) then
        Events.OnPostDistributionMerge.Add(function() removeTables(map) end)
    end
end
