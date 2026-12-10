--[[
MSP_WardrobeBridgeLast — Mirage Wardrobe 在 OnTick 把穿戴清單換成畫圖用的複製品，排在它後面的 OnTick 回呼都讀到複製品

【上游】幻装衣橱：联机幻化 / Mirage Wardrobe [B42]（Workshop 3770186452，mod id MirageWardrobe42，
核對版本為 upstream.json 的 acked_time_updated）。upstream.json 有登記，Workshop 更新時 Action 會開 issue。

【缺陷】
`MirageWardrobeCore.lua:7809` 在檔案載入時把 `onAppearanceBeforeModelUpdate`（:7623）掛在 OnTick。它最後呼叫
`beginAppearanceRenderBridge`（:5371），在 :5519 用 `replaceWornItems`（:4671，先 clear 再逐筆 setItem）把本機玩家
真的 WornItems 換成快照：快照的每一件都是 `instanceItem` 新做的複製品（:1291，編號和真物品不同、不在任何容器），
戴帽外套與戴帽連帽衫還放在畫圖用的部位（:123 `HOODIE_RENDER_SLOT_REPLACEMENTS`：jackethat_bulky→jacket_bulky、
sweaterhat→sweater、jackethat→jacket_down）。到 OnPostRender（:7661）才換回。上游註解說這段只給原生模型重建與繪製用
（IngameState 在 OnTick 之後呼叫 ModelManager.update，IngameState.java:1562、:1633），但 OnTick 是同一個事件：
同一份清單裡排在上游後面的回呼（Mods= 排在 Mirage 之後的 MOD 在檔案載入時註冊的，以及執行中才 Add 的）全都讀到複製品。
穿著戴帽外套或戴帽連帽衫就會開這座橋（`shouldTrackAppearance` → `hasRenderCompatibilityItem`，:5673、:4223），
沒設任何幻化也一樣。
後果：這些回呼用穿戴清單排脫衣動作時，送給伺服器的是伺服器找不到的物品編號，伺服器的動作拿到 nil，
`ISUnequipAction.lua:118` 丟 `isTwoHandWeapon of non-table`、動作卡住；讀到的部位也和伺服器（jackethat_bulky／
sweaterhat，原版腳本 clothing.txt:5601 的定義）對不上。2026-12-10 9950 A/B（ServerAnalyze frk 情境，OnTick 執行）
只差 Mods= 有沒有 Mirage：有的那輪兩邊部位不同、脫衣逾時、伺服器丟這個錯 10 行，沒有的那輪全過。

【修法】
讓上游的 OnTick 回呼永遠排在 OnTick 清單最後：第一次 OnTickEvenPaused 時（全部 Lua 已載入、本 MOD 的
MSP_WardrobeBridgeFilter 已在檔案載入或 OnGameBoot 換好包裝），把當時的 `MirageWardrobeCore.onAppearanceBeforeModelUpdate`
從 OnTick 拿掉，改掛本補丁的轉呼叫；之後每一幀的 OnTickEvenPaused 把轉呼叫 Remove 再 Add 到清單最後。
OnTickEvenPaused 在 OnTick 之前（IngameState.java:1346 vs :1653），事件依註冊順序呼叫（Event.java:52-64、:98），
所以檔案載入時註冊的回呼，以及在 UI 事件（滑鼠、鍵盤、UIManager.update，GameWindow.java:324）裡才 Add 的回呼，
都排在上游前面、讀到真清單；開橋之後只剩引擎的 ModelManager.update、TransactionManager／ActionManager.update
（客戶端的 NetTimedAction.update 是空的）與世界繪製，模型照舊用幻化外觀重建。上游自己的呼叫內容不變，每 tick 照舊只呼叫一次。
不在 OnTick 分派途中由轉呼叫自己 Remove＋Add：Event.java:61 只在回呼被拿掉時退一格，原本排在它後面的回呼那一輪會被跳過。

【已知限制】
OnTickEvenPaused 之後才 Add 的回呼（IsoWorld.update 期間，例如計時動作或 OnPlayerUpdate 裡；或 OnTick 分派途中），
那一幀排在上游後面、仍讀到複製品，下一幀起才排到前面。只跑一次的延後回呼（Add 後執行一次就 Remove 自己）若在這兩段時間 Add，
就一直讀到複製品。

【為什麼不改上游】
他人的 Workshop MOD，本服不重新發布；作者沒回應 2026-08-16 的回報（MSP_WardrobeBridgeFilter 檔頭）。本補丁只調整
客戶端 OnTick 回呼的先後，不改上游的開橋、快照、網路協定或存檔。

【軟依賴】
不 require MirageWardrobe42。上游 `shared/MirageWardrobeNetwork.lua:1` 先建 `MirageWardrobeCore` 表，shared 全部早於
client 載入：本檔載入時沒有這張表＝上游缺席，什麼都不註冊。表在但第一次 OnTickEvenPaused 時沒有
`onAppearanceBeforeModelUpdate`（上游改了形狀），印一行 NOT installed、拿掉自己，不動 OnTick。

【上游更新時要重核】
`onAppearanceBeforeModelUpdate` 是否仍在檔案載入時掛 OnTick（:7809）、仍以 `MirageWardrobeCore` 表上的同一個函式註冊；
開橋是否仍在這個回呼裡、仍只在 OnPostRender／OnPreUIDraw／OnRenderTick 收；上游若自己改成在別處開橋，或讓遊戲邏輯
讀到真清單（例如把整個開橋移到 OnTick 之外），本補丁退場。
]]

local PREFIX = "[MinidoracatServerPatchFor42][MirageWardrobe42]"
local core = MirageWardrobeCore
if type(core) ~= "table" or core.MSP_bridgeLastInstalled ~= nil then return end -- 上游缺席：零行為；重複載入不疊
local onTick = Events and Events.OnTick
local evenPaused = Events and Events.OnTickEvenPaused
if not (onTick and evenPaused and type(onTick.Add) == "function" and type(onTick.Remove) == "function" and
        type(evenPaused.Add) == "function" and type(evenPaused.Remove) == "function") then
    print(PREFIX .. " bridge last NOT installed: Events.OnTick/OnTickEvenPaused API unavailable")
    return
end

local stats = { frames = 0 } -- E2E 讀：把轉呼叫移到最後的次數
local late = nil -- 掛在 OnTick 上的轉呼叫

local function keepLast()
    if late then
        onTick.Remove(late)
        onTick.Add(late)
        stats.frames = stats.frames + 1
        return
    end
    local upstream = core.onAppearanceBeforeModelUpdate
    if type(upstream) ~= "function" then
        evenPaused.Remove(keepLast)
        print(PREFIX .. " bridge last NOT installed: MirageWardrobeCore.onAppearanceBeforeModelUpdate missing; re-check upstream.json recheck notes")
        return
    end
    onTick.Remove(upstream)
    late = function(...) upstream(...) end
    onTick.Add(late)
    core.MSP_bridgeLastInstalled = true
    print(PREFIX .. " bridge last installed (render bridge opens after every other OnTick callback)")
end

core.MSP_bridgeLastInstalled = false
evenPaused.Add(keepLast)

-- 離線測試（scripts/test_wardrobe_bridge_last.lua）與 E2E 讀；遊戲內不會有人引用
MSP_WardrobeBridgeLast = { stats = stats, installed = function() return late ~= nil end }
