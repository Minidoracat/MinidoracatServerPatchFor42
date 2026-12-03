--[[
MSP_DamnWeldingGunCharge — damnlib 的塑膠焊槍電量低於單次消耗量時，修塑膠、做輪胎橡膠不扣電

【上游】that DAMN Library（Workshop 3171167894，mod id damnlib，作者 KI5／bikinihorst；42.22.2 載入 `42.20/`）。
upstream.json 有登記（上游宣告 On Lockdown，repo 不留上游快照）。

【缺陷】配方 damnCraftRepairPlatic（42.20/media/scripts/damnCraft/fixing_damnCraft.txt:130-150）的 OnCreate
DAMN.OnCreate.RepairPlastic，與 damnCraftMakeTireRubberNewSmall／NewLarge（recipes_damnCraft.txt:773-838）的
DAMN.OnCreate.GunRubberCrafting（42.20/media/lua/server/Crafting/DAMN_damnCraft.lua:600-647）只在焊槍電量不低於這次的消耗量時
才扣電；焊槍是 mode:keep、配方本身不扣，所以電量還有、但低於單次消耗量時，配方照做、電量不變。

【修法】包住上游兩個函式，不抄消耗量：呼叫前記下 keep 輸入裡每支 damnCraft.PlasticWeldingGun 的剩餘次數，呼叫上游後，
原本大於 0、次數卻沒變的焊槍（＝電量不夠這一次）歸 0；上游有扣的照上游，0 次與其他 keep 物品不動。上游丟錯照丟、不歸零。
不用自己同步：OnCreate 之後 ISHandcraftAction.lua:237-238 呼叫 processDestroyAndUsedItems，keep 輸入在那裡 syncItemFields
並 sendItemStats（42.22.2 CraftRecipeData.java:529、544、1318、569）。焊槍 UseDelta 0.0009（items_damnCraft.txt:447），
setCurrentUsesFloat 夾在 0～1 再四捨五入成次數（DrainableComboItem.java:83-87）。
安裝在 OnInitGlobalModData：上游檔載入時重建整張 DAMN.OnCreate（DAMN_damnCraft.lua:10），載入時就換可能被蓋掉；
單機的 server/ 到進存檔才載入（GameLoadingState.java:149）。引擎用名字找 OnCreate 並快取（LuaManager.java:1415-1417、1447），
第一次有人做這兩類配方之前就要換好；執行期 reload 上游 DAMN_damnCraft.lua 會回到上游原樣直到重開。
逐一函式安裝：找不到的印一行 NOT installed，另一個照裝；已經是本補丁的包裝就不再包。
單機在 perform、MP 在伺服器的 complete 跑配方（ISHandcraftAction.lua:195-196、214-216），MP 客戶端不裝。

【為什麼不改上游】上游宣告 On Lockdown（不得修改、重新打包或散布其檔案）。本補丁不含上游內容，只在上游跑完後補一次歸零。
擋下電量不足的配方要改上游配方物件、每格物品都要檢查，介面也不會說明原因，所以選「做完並用光剩餘電量」。
上游改成電量不足也會扣（或自己擋下）時，次數有變或配方根本沒做，這層包裝沒有作用也無害。

【軟依賴】不 require 上游。MP 客戶端、或 getActivatedMods() 沒有 damnlib 就直接 return：不註冊事件、不印 log。

【E2E】MSP_DamnWeldingGunCharge.originals[name] 是上游原函式；負對照另開一輪（expect=bug），在那一場第一次製作前把
DAMN.OnCreate[name] 設回它（引擎會快取 OnCreate，不能在做過之後才換）。

【上游更新時要重核】見 upstream.json damnlib 那筆的 recheck（上游若改成設計上完全不扣電，本補丁會誤歸零，要先退場）；
離線測試 scripts/test_damn_welding_gun_charge.lua 的「前提」FAIL＝上游改了。
]]

local PREFIX = "[MinidoracatServerPatchFor42][damnlib]"

if isClient() then return end
local mods = getActivatedMods()
if not (mods:contains("damnlib") or mods:contains("\\damnlib")) then return end

local GUN = "damnCraft.PlasticWeldingGun"
local NAMES = { "RepairPlastic", "GunRubberCrafting" }

local function wrap(original)
    return function(data, character)
        local kept, before = data:getAllKeepInputItems(), {}
        for i = 0, kept:size() - 1 do
            local it = kept:get(i)
            before[i] = it:getFullType() == GUN and it:getCurrentUses() or 0
        end
        original(data, character)
        for i = 0, kept:size() - 1 do
            -- 上游只在電量夠時扣；還有電卻沒扣＝低於這次的消耗量，用完剩下的
            if before[i] > 0 and kept:get(i):getCurrentUses() == before[i] then kept:get(i):setCurrentUsesFloat(0) end
        end
    end
end

local function install()
    local onCreate = DAMN and DAMN.OnCreate
    local state = MSP_DamnWeldingGunCharge or { originals = {}, wrappers = {} }
    local installed = {}
    for _, name in ipairs(NAMES) do
        local fn = type(onCreate) == "table" and onCreate[name]
        if type(fn) ~= "function" then
            print(PREFIX .. " welding gun charge fix NOT installed: " .. name .. " missing; re-check upstream.json recheck notes")
        elseif fn ~= state.wrappers[name] then
            state.originals[name], state.wrappers[name] = fn, wrap(fn)
            onCreate[name] = state.wrappers[name]
            installed[#installed + 1] = name
        end
    end
    if #installed == 0 then return end
    MSP_DamnWeldingGunCharge = state
    print(PREFIX .. " welding gun charge fix installed (" .. table.concat(installed, ", ") .. ")")
end

Events.OnInitGlobalModData.Add(install)
