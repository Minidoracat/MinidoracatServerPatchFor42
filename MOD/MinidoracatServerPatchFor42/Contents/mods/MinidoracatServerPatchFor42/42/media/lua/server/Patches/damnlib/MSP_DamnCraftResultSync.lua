--[[
MSP_DamnCraftResultSync — damnlib 八個製作回呼改了產物卻沒同步給客戶端；打包觀察窗把廢金屬算進平均耐久

【上游】that DAMN Library（Workshop 3171167894，mod id damnlib，作者 KI5／bikinihorst；42.22.2 載入 `42.20/`）。
upstream.json 有登記（上游宣告 On Lockdown，repo 不留上游快照）。

【缺陷】42.20/media/lua/server/Crafting/DAMN_damnCraft.lua 的 DAMN.OnCreate 這八個函式改了產物，但都沒呼叫 syncItemFields：
PackStuff、UnpackStuff、PassSecondCond、CombineFirstTwo、CombineFirstFour（:16-100，設耐久）、MakePlasterMold、
RemoveOldPartFromMold、PourPasteInMold（:671-727，設名稱與 modData）。手工製作先把產物加進背包（超重放到腳下）並送出新增封包，
之後才呼叫 OnCreate（ISHandcraftAction.lua:227-237）：產物由 performCurrentRecipe 建好但還不在容器裡（HandcraftLogic.java:139-145、
194-200），Actions.addOrDropItem 加進背包後 sendAddItemToContainer 當場把物品序列化送出（LuaManager.java:12356-12359 →
GameServer.java:2427-2429 → INetworkPacket.java:59-76、148-155；AddInventoryItemToContainerPacket.java:54-58），掉到腳下時
AddWorldInventoryItem 也當場送 AddItemToMap（IsoGridSquare.java:6050-6052、6108-6109）；OnCreate（CraftRecipeData.java:459-465）
之後引擎只對消耗品送 ItemStats（:529-570），不再送產物。所以 MP 客戶端看到的是新物品的預設值（耐久滿、沒有 modData），
伺服器才是真的值（2026-12-03 MP 負對照：打包伺服器 82、客戶端 100）。
另外 PackStuff（:16-34）平均全部消耗的物品；USMIL 兩條打包配方（42.20/media/scripts/USMIL/recipes_USMIL.txt
USMILPackSmallViewports、USMILPackLargeViewports）的消耗清單含 1 個 Base.ScrapMetal（耐久上限預設 10，Item.java:133），
4 片耐久 100 的觀察窗打包成 82，拆開（UnpackStuff 照包的耐久）4 片都是 82，每打包一次掉 18%。
damnlib 其他含材料的合併配方都用 CombineFirstTwo／CombineFirstFour 只算零件，這兩條是唯二把材料一起平均的。

【修法】八個函式都包成「呼叫上游，再對 getAllCreatedItems() 的每一件 syncItemFields()」，上游公式原樣跑。
syncItemFields 在背包送 SyncItemFields（帶耐久、modData，SyncItemFieldsPacket.java:127、172；客戶端 :471、:522、:580-596
整份換掉 modData），在地上只送 ItemStats（帶耐久，不帶 modData；InventoryItem.java:4421-4439、ItemStatsPacket.java:160）。
所以石膏模三個函式的同步是為了把 modData（damnOriginalItemType 等）帶給背包裡的產物，掉在地上的仍不帶。
名稱不跟著同步：上游只呼叫 setName，沒設 customName 旗標（InventoryItem.java:2499-2505、:3273-3280），SyncItemFields 只在
isCustomName 時才帶名稱（SyncItemFieldsPacket.java:135-136、215-216、481-484），本補丁不修；伺服器存檔照樣寫入改過的名稱
（名稱和原名不同就寫，InventoryItem.java:1715-1717）。
PackStuff 再內包一層：消耗清單排除 Base.ScrapMetal 後，把「只回這份清單與原產物」的代理 data 交給上游，上游的平均與上限照舊；
清單裡沒有廢金屬、或全是廢金屬時傳原 data。代理只提供上游 PackStuff 用到的 getAllConsumedItems、getAllCreatedItems，
上游改用別的方法時離線測試的前提會 FAIL。已打包的舊物品不回溯。
修正封包（RELIABLE，不保證順序）可能先於新增物品封包（RELIABLE_ORDERED）到達，物品還不存在時客戶端會丟掉修正
（SyncItemFieldsPacket.java:624-626）；本機 E2E 沒遇到，不代表協定保證。原版 OnBreak.lua:156-166 用同一模式。發生時那件物品退回補丁前的顯示，重登修正。
安裝在 OnInitGlobalModData：上游檔載入時重建整張 DAMN.OnCreate（:10），單機的 server/ 到進存檔才載入（GameLoadingState.java:149）。
引擎用名字找 OnCreate 並快取（LuaManager.java:1415-1417、1447），第一次有人做這些配方之前就要換好；執行期 reload 上游
DAMN_damnCraft.lua 會重建 DAMN.OnCreate，回到上游原樣直到重開。OnInitGlobalModData 再觸發時，已經是包裝的就不再包。
單機在 perform、MP 在伺服器的 complete 跑配方（ISHandcraftAction.lua:195-196、214-216），MP 客戶端不裝。

【為什麼不改上游】上游宣告 On Lockdown（不得修改、重新打包或散布其檔案）。本補丁不含上游內容，只在呼叫後同步產物，
PackStuff 只換上游看到的消耗清單、不換公式。上游自己同步產物後，多送的封包無害，照 recheck 退場。

【軟依賴】不 require 上游。MP 客戶端、或 getActivatedMods() 沒有 damnlib 就直接 return：不註冊事件、不印 log。
OnInitGlobalModData 時逐一安裝，缺的函式各印一行 NOT installed，其餘照裝。

【E2E】MSP_DamnCraftResultSync.originals[name] 是上游原函式（只有裝上的那些鍵）；負對照要在該伺服器第一次做那條配方之前
把它放回 DAMN.OnCreate[name]（快取）。

【上游更新時要重核】見 upstream.json damnlib 那筆的 recheck；離線測試 scripts/test_damn_craft_result_sync.lua 的「前提」FAIL＝上游改了。
]]

local PREFIX = "[MinidoracatServerPatchFor42][damnlib]"

if isClient() then return end
local mods = getActivatedMods()
if not (mods:contains("damnlib") or mods:contains("\\damnlib")) then return end

local NAMES = { "PackStuff", "UnpackStuff", "PassSecondCond", "CombineFirstTwo", "CombineFirstFour",
    "MakePlasterMold", "RemoveOldPartFromMold", "PourPasteInMold" }
local FILLER = "Base.ScrapMetal"

local function synced(original)
    return function(data, character)
        original(data, character)
        local created = data:getAllCreatedItems()
        for i = 0, created:size() - 1 do created:get(i):syncItemFields() end
    end
end

-- 打包的材料不算進平均；上游其他合併配方用 CombineFirstTwo／Four 只算零件
local function partsOnly(original)
    return function(data, character)
        local all, hasFiller = data:getAllConsumedItems(), false
        for i = 0, all:size() - 1 do
            if all:get(i):getFullType() == FILLER then hasFiller = true; break end
        end
        if not hasFiller then return original(data, character) end
        local parts = ArrayList.new()
        for i = 0, all:size() - 1 do
            local it = all:get(i)
            if it:getFullType() ~= FILLER then parts:add(it) end
        end
        if parts:size() == 0 then return original(data, character) end
        original({
            getAllConsumedItems = function() return parts end,
            getAllCreatedItems = function() return data:getAllCreatedItems() end,
        }, character)
    end
end

local function install()
    local onCreate = type(DAMN) == "table" and DAMN.OnCreate
    local prev = MSP_DamnCraftResultSync
    local state, n, fresh = { originals = {}, wrappers = {} }, 0, false
    for _, name in ipairs(NAMES) do
        local fn = type(onCreate) == "table" and onCreate[name]
        if prev and fn and fn == prev.wrappers[name] then
            state.originals[name], state.wrappers[name], n = prev.originals[name], fn, n + 1
        elseif type(fn) ~= "function" then
            print(PREFIX .. " craft result sync fix NOT installed: " .. name .. " missing; re-check upstream.json recheck notes")
        else
            local wrapper = synced(name == "PackStuff" and partsOnly(fn) or fn)
            onCreate[name] = wrapper
            state.originals[name], state.wrappers[name], n, fresh = fn, wrapper, n + 1, true
        end
    end
    if n == 0 then return end
    MSP_DamnCraftResultSync = state
    if fresh then print(PREFIX .. " craft result sync fix installed (" .. n .. " handlers)") end
end

Events.OnInitGlobalModData.Add(install)
