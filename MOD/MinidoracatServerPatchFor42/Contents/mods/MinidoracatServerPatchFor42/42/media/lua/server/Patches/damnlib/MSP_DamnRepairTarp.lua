--[[
MSP_DamnRepairTarp — damnlib 的「修補防水布」改到別塊、而且不看技工等級

【上游】that DAMN Library（Workshop 3171167894，mod id damnlib，作者 KI5／bikinihorst；42.22.2 載入 `42.20/`）。
upstream.json 有登記（上游宣告 On Lockdown，repo 不留上游快照）。

【缺陷】配方 damnCraftRepairTarpSmall／damnCraftRepairTarpLarge（42.20/media/scripts/damnCraft/fixing_damnCraft.txt:154-192；
Large 也修軟頂 damnSoftTop）的 OnCreate 是 DAMN.OnCreate.RepairTarp（42.20/media/lua/server/Crafting/DAMN_damnCraft.lua:651-667）：
- :653、:655 的 item、skill 沒加 local，只在全域是 nil 時才設。伺服器開機後第一次修補把全域 item 設成那塊防水布，
  之後所有人的修補都加在那一塊上：手上那塊不變，膠帶照扣（2026-12-03 MP 實測重現）。
- :655 查 Perks.Mechanical，引擎只有 Perks.Mechanics（PerkFactory.java:355）；getPerkLevel(nil) 回 0（IsoGameCharacter.java:4793-4796），
  所以每次只加 ZombRand(2, 5)＝2～4，技工等級不算。
正式服的其他 MOD 都沒有寫全域 item／skill（2026-12-03 luac -l 掃過），所以重開後第一次修補改的是對的那塊。

【修法】包住上游函式，不換公式：每次呼叫前先取這個玩家的 Perks.Mechanics 等級，再把全域 item 設成 nil（上游自己查這一次的
防水布，:653）、skill 設成那個等級，呼叫完把兩個全域還原成呼叫前的值（別的 MOD 外漏的值不歸本補丁管），上游的錯誤照樣丟出去
（Kahlua 的 pcall 第三個回傳值是堆疊、error 的第二參數收堆疊字串：KahluaThread.java:1456-1463、BaseLib.java:248-256，42.22.2；離線 Lua 沒有第三值走 level 0）。
修復量照上游原意：L 級加 ZombRand(2+5L, 5+10L)，1 級 7～14、10 級 52～104，最多到耐久上限。
安裝在 OnInitGlobalModData：上游檔載入時重建整張 DAMN.OnCreate（:10），Lua 檔照 Mods= 逐 MOD 載入（LuaManager.java:1151-1193），
載入時就換可能被蓋掉；單機的 server/ 到進存檔才載入（GameLoadingState.java:149），OnGameBoot 早就過了。
OnInitGlobalModData（GlobalModData.java:51-55）在兩端都排在全部 Lua 載入之後、玩家能製作之前。
引擎用名字找 OnCreate 並快取（LuaManager.java:1415-1417、1447），第一次有人做這條配方之前就要換好。之後有 Lua 檔被執行時
快取清空（:1378），重查拿到的還是包裝；但執行期 reload 上游 DAMN_damnCraft.lua 會重建 DAMN.OnCreate，回到上游原樣直到重開。
OnInitGlobalModData 再觸發一次時，函式已經是包裝就不再包。
單機在 perform、MP 在伺服器的 complete 跑配方（ISHandcraftAction.lua:195-196、214-216，:237 傳入 character），MP 客戶端不裝。

【為什麼不改上游】上游宣告 On Lockdown（不得修改、重新打包或散布其檔案）。本補丁不含上游內容，只在呼叫前後設定上游讀的兩個全域。
上游把兩個變數改成 local、技能改查 Mechanics 之後，這層包裝沒有作用也無害。

【軟依賴】不 require 上游。MP 客戶端、或 getActivatedMods() 沒有 damnlib 就直接 return：不註冊事件、不印 log。
OnInitGlobalModData 時找不到 DAMN.OnCreate.RepairTarp 就印 NOT installed，上游原樣。

【E2E】MSP_DamnRepairTarp.original 是上游原函式；負對照要在該伺服器第一次修補之前把它放回 DAMN.OnCreate.RepairTarp（快取）。

【上游更新時要重核】見 upstream.json damnlib 那筆的 recheck；離線測試 scripts/test_damn_repair_tarp.lua 的「前提」FAIL＝上游改了。
]]

local PREFIX = "[MinidoracatServerPatchFor42][damnlib]"

if isClient() then return end
local mods = getActivatedMods()
if not (mods:contains("damnlib") or mods:contains("\\damnlib")) then return end

local function install()
    local onCreate = DAMN and DAMN.OnCreate
    local original = type(onCreate) == "table" and onCreate.RepairTarp
    if type(original) ~= "function" then
        print(PREFIX .. " repair tarp fix NOT installed: DAMN.OnCreate.RepairTarp not found; re-check upstream.json recheck notes")
        return
    end
    if MSP_DamnRepairTarp and original == MSP_DamnRepairTarp.wrapper then return end
    local function repairTarp(data, character)
        local level = character and character:getPerkLevel(Perks.Mechanics)
        local savedItem, savedSkill = item, skill
        item, skill = nil, level
        local ok, err, trace = pcall(original, data, character)
        item, skill = savedItem, savedSkill
        if not ok then error(err, trace or 0) end
    end
    onCreate.RepairTarp = repairTarp
    MSP_DamnRepairTarp = { original = original, wrapper = repairTarp }
    print(PREFIX .. " repair tarp fix installed (each repair uses its own tarp and the player's Mechanics level)")
end

Events.OnInitGlobalModData.Add(install)
