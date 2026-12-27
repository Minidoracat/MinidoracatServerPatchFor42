--[[
MSP_WardrobeVisionRefresh — Mirage Wardrobe 換回真衣物後，視力還停在「戴著外觀眼鏡」，沒近視的人畫面變糊

【上游】幻装衣橱：联机幻化 / Mirage Wardrobe [B42]（Workshop 3770186452，mod id MirageWardrobe42，
核對版本為 upstream.json 的 acked_time_updated）。upstream.json 有登記，Workshop 更新時 Action 會開 issue。

【缺陷】
上游在 OnTick 把本機玩家的 WornItems 換成外觀用的複製品（`beginAppearanceRenderBridge`，`MirageWardrobeCore.lua:5371`），
畫完世界再換回真衣物（`restoreAppearanceRenderBridge`，:5326）。這段期間人物模型要重畫時（喊叫、近戰、被打、沾血…），
引擎會呼叫 `OnClothingUpdated()`（ModelManager.java:886），照「當下的穿戴清單」重算視力（IsoGameCharacter.java:15573-15581、
15645-15654，42.23.0），看到的是外觀眼鏡。換回真衣物時上游沒有再算一次，結果就留著：
- 沒近視、外觀設成有度數的眼鏡：算成「戴錯眼鏡」，畫面變糊；
- 有近視、真的戴著眼鏡、外觀把眼鏡藏起來：算成「沒戴眼鏡」，畫面一樣變糊。
要等到下一次換穿衣物或別的原因重算才恢復（變糊每次更新走 10%、變清楚只走 1%，:15569-15571）。
2026-12-26 E2E：7 秒內模糊最高 0.72～1.00（0＝清楚、1＝最糊），有一輪 7 秒都沒恢復。

【修法】
包 `MirageWardrobeCore.endAppearanceRenderBridges`：這次真的把本機玩家的穿戴換回來了，就補呼叫一次引擎的
`player:OnClothingUpdated()`，用真衣物重算。引擎的模糊值在 IsoPlayer 更新時才往目標走（IsoPlayer.java:2165），
那時早已重算完，所以不會先糊一下。真的該糊的（近視沒戴眼鏡、沒近視戴了度數眼鏡）照原版糊。
- 每次換回都算，不看模型有沒有重畫：重畫有好幾條路，漏一條就會糊住；成本是每幀一次、只算本機玩家。
- `OnClothingUpdated()` 只從頭重算跑速、視力、不適、視野、聽力的數值，不送封包，也不會觸發同名的 Lua 事件。
- 其他玩家換的是 ItemVisuals（`remoteTouched`），不影響自己的畫面，不處理。

【已知限制】
上游有兩個出錯時的出口（:5571、:5596）直接換回、不經過這個函式；下一幀正常換回時就會補算。

【為什麼不改上游】
他人的 Workshop MOD，本服不重新發布；作者沒回應 2026-08-16 的回報（MSP_WardrobeBridgeFilter 檔頭）。本補丁只在客戶端
多算一次，不改上游的開橋、快照、網路協定或存檔。

【軟依賴】
不 require MirageWardrobe42。上游缺席時什麼都不註冊、不印 log。上游在、函式卻不見時，印一行 NOT installed、不動作。

【上游更新時要重核】
每個收橋的地方（OnTick 開頭、OnPostRender、OnPreUIDraw、OnRenderTick、存檔、離開遊戲）是否仍在執行時經
`MirageWardrobeCore.endAppearanceRenderBridges` 呼叫；`appearanceRenderBridges[玩家].wornTouched` 是否仍代表換過本機的
WornItems。上游換回後自己呼叫 `OnClothingUpdated()`，本補丁退場。
]]

local PREFIX = "[MinidoracatServerPatchFor42][MirageWardrobe42]"
local stats = { refreshes = 0 }
local installed, warned = false, false

-- 這一幀換過穿戴的本機玩家（上游每幀只替一位開橋）。不用 getPlayer()：分割畫面時收橋與開橋的那位可能不同
local function bridgedLocalPlayer(bridges)
    for i = 0, getNumActivePlayers() - 1 do
        local player = getSpecificPlayer(i)
        local bridge = player and bridges[player]
        if bridge and bridge.wornTouched then return player end
    end
    return nil
end

local function wrapEnd(core, original)
    return function(...)
        local player = bridgedLocalPlayer(core.appearanceRenderBridges) -- 上游換回時會清掉紀錄，要先問
        local restored, count = original(...)
        if player then
            player:OnClothingUpdated()
            stats.refreshes = stats.refreshes + 1
        end
        return restored, count
    end
end

local function install(final)
    if installed then return end
    local core = MirageWardrobeCore
    if type(core) ~= "table" then return end -- 上游缺席：零行為
    if core.MSP_visionRefreshEnd ~= nil and core.MSP_visionRefreshEnd == core.endAppearanceRenderBridges then
        installed = true -- 重複載入不疊
        return
    end
    if type(core.beginAppearanceRenderBridge) ~= "function" or type(core.endAppearanceRenderBridges) ~= "function" or
            type(core.appearanceRenderBridges) ~= "table" then
        if final and not warned then
            warned = true
            print(PREFIX .. " vision refresh NOT installed: MirageWardrobeCore shape changed; re-check upstream.json recheck notes")
        end
        return
    end
    local original = core.endAppearanceRenderBridges
    core.MSP_visionRefreshEnd = wrapEnd(core, original)
    core.endAppearanceRenderBridges = core.MSP_visionRefreshEnd
    MSP_WardrobeVisionRefresh.original = original
    installed = true
    print(PREFIX .. " vision refresh installed (cosmetic glasses no longer blur the screen)")
end

-- 離線測試（scripts/test_wardrobe_vision_refresh.lua）與 E2E 讀；遊戲內不會有人引用
MSP_WardrobeVisionRefresh = { stats = stats, install = install, installed = function() return installed end }

install(false)
if not installed and type(MirageWardrobeCore) == "table" and Events and Events.OnGameBoot then
    Events.OnGameBoot.Add(function() install(true) end)
end
