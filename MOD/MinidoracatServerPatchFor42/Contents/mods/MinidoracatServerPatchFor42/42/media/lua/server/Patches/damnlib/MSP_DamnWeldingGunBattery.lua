--[[
MSP_DamnWeldingGunBattery — damnlib 的「從塑膠焊槍拆電池」不扣焊槍電量、電池一定滿電

【上游】that DAMN Library（Workshop 3171167894，mod id damnlib，作者 KI5／bikinihorst；42.22.2 載入 `42.20/`）。
upstream.json 有登記（上游宣告 On Lockdown，repo 不留上游快照）。

【缺陷】配方 damnCraftRemoveBatteryFromPlasticWeldingGun（42.20/media/scripts/damnCraft/recipes_damnCraft.txt:220-237）的
OnCreate 是 DAMN.OnCreate.PlasticWeldingGunBatteryRemoval，但上游把這個函式整段註解掉了（42.20/media/lua/server/Crafting/
DAMN_damnCraft.lua:570-584）。引擎用名字查不到就不呼叫（CraftRecipeData.java:414-431），配方照做：焊槍 mode:keep 不扣電，
產出的 Base.Battery 是新物品、滿電。2026-12-03 MP 實測：焊槍 556 次（0.5004）拆完仍是 556 次，電池 142 次（滿）。
同檔的裝電池配方（:239-256，OnCreate 也被註解）永遠做不了：焊槍輸入 flags[IsEmpty] 沒有 ItemCount，要從 0 次的焊槍拿 1 次
（CraftRecipeData.java:1037），實測 cannot perform；本補丁不補它。焊槍有 base:usesbattery，原版 RemoveBattery／InsertBattery
（recipes_electrical.txt:3-35）本來就適用焊槍、電量轉移正確（同日實測）。

【修法】上游沒有這個函式時，補上一個照引擎 InheritUsesAndEmpty（CraftRecipeData.java:1440-1444）做的 OnCreate：電池的次數照
焊槍的比例換算（setCurrentUsesFrom，InventoryItem.java:2603-2606；556/1111 → 71/142，滿電 1111 → 142），焊槍歸 0，同步電池。
焊槍是 keep 輸入，引擎在 OnCreate 之後自己同步（CraftRecipeData.java:544、569）。焊槍已經是 0 次、或沒有產出物時什麼都不做
（上游改用 InheritUsesAndEmpty 時，OnCreate 看到的焊槍已是 0，不能再把電池抄成 0）。
新電池在 OnCreate 之前已加進背包（背包超重時放到腳下）並送給客戶端（ISHandcraftAction.lua:227-237），之後的 syncItemFields
才改它的電量；原版拆解手電筒（dismantleFlashlight，RecipeCodeOnCreate.java:133-143）也是先加再同步。OnCreate 掛不到更早：
原版 RemoveBattery 的 InheritUsesAndEmpty 在送出前就設好，配方旗標又改不了（見下）。已知限制：伺服器的結算正確，客戶端那顆電池的
剩餘次數可能和伺服器不同，客戶端照電量篩選的操作（例：電燈開關的裝電池選單只列電量大於 0 的）跟著受影響。電池的 syncItemFields
在背包送 SyncItemFields 再送 ItemStats、在腳下只送 ItemStats（DrainableComboItem.java:388-398、InventoryItem.java:4421-4439）；
ItemStats 用 uses×UseDelta 換算、客戶端乘回最大次數再截斷，常比伺服器少 1 次，伺服器 1 次的電池在客戶端是 0（ItemStatsPacket.java:162、567）。
修正封包和新增封包不在同一個排序串流（修正是 RELIABLE，不保證順序），修正先到會被客戶端丟掉、那顆電池顯示滿電（MP 實測沒發生，不代表協定保證；原版 OnBreak.lua:156-166 同一模式）。
安裝在 OnInitGlobalModData：上游檔載入時重建整張 DAMN.OnCreate（DAMN_damnCraft.lua:10），載入時就補會被蓋掉；單機的 server/
到進存檔才載入（GameLoadingState.java:149）。引擎查不到的名字不快取（LuaManager.java:1440-1447），補上後下一次製作就生效。
執行期 reload 上游 DAMN_damnCraft.lua 會重建 DAMN.OnCreate，回到上游原樣直到重開。
單機在 perform、MP 在伺服器的 complete 跑配方（ISHandcraftAction.lua:195-196、214-216），MP 客戶端不裝。

【為什麼不改上游】上游宣告 On Lockdown（不得修改、重新打包或散布其檔案）。本補丁不含上游內容，只在上游缺這個函式時補一個。
配方旗標改不了（InputScript.flags 沒有 setter，InputScript.java:80、156-158），整條配方重寫等於照抄上游。
上游自己補回同名函式時，本補丁不覆蓋，印一行 NOT installed 提醒退場。

【軟依賴】不 require 上游。MP 客戶端、或 getActivatedMods() 沒有 damnlib 就直接 return：不註冊事件、不印 log。

【E2E】MSP_DamnWeldingGunBattery.handler 是補上的函式；負對照另開一輪（expect=bug），在那一場第一次拆電池前把
DAMN.OnCreate.PlasticWeldingGunBatteryRemoval 設成 nil。查到的函式會被引擎快取，所以不能在拆過之後才設。

【上游更新時要重核】見 upstream.json damnlib 那筆的 recheck；離線測試 scripts/test_damn_welding_gun_battery.lua 的「前提」FAIL＝上游改了。
]]

local PREFIX = "[MinidoracatServerPatchFor42][damnlib]"

if isClient() then return end
local mods = getActivatedMods()
if not (mods:contains("damnlib") or mods:contains("\\damnlib")) then return end

local function removeBattery(data)
    local gun = data:getFirstInputItemWithFlag("NotEmpty")
    local created = data:getAllCreatedItems()
    if not gun or gun:getCurrentUses() <= 0 or created:size() == 0 then return end
    local battery = created:get(0)
    battery:setCurrentUsesFrom(gun)
    gun:setCurrentUsesFloat(0)
    battery:syncItemFields()
end

local function install()
    local onCreate = DAMN and DAMN.OnCreate
    if type(onCreate) ~= "table" then
        print(PREFIX .. " welding gun battery fix NOT installed: DAMN.OnCreate not found; re-check upstream.json recheck notes")
        return
    end
    local existing = onCreate.PlasticWeldingGunBatteryRemoval
    if MSP_DamnWeldingGunBattery and existing == MSP_DamnWeldingGunBattery.handler then return end
    if existing ~= nil then
        print(PREFIX .. " welding gun battery fix NOT installed: upstream defines DAMN.OnCreate.PlasticWeldingGunBatteryRemoval"
            .. " (retire this patch)")
        return
    end
    onCreate.PlasticWeldingGunBatteryRemoval = removeBattery
    MSP_DamnWeldingGunBattery = { handler = removeBattery }
    print(PREFIX .. " welding gun battery fix installed (removing the battery moves the gun's charge into it)")
end

Events.OnInitGlobalModData.Add(install)
