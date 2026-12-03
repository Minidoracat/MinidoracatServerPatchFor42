--[[
MSP_AliceSlingToggle — Alice's Weapon Sling 在多人模式切換沒穿著的背帶外觀，改由伺服器換物品（客戶端）

【上游】Alice's Weapon Sling（Workshop 3775549570，mod id alicesWeaponSling，載入 `42/`，modversion 1.7）。upstream.json 有登記。

【缺陷】背包右鍵選單「Hide/Show Sling Texture」（client/AliceWeaponSling_TextureToggle.lua:158-173）對沒穿著的背帶在客戶端
直接換物品（:98-118）；客戶端的新增封包不會送出、刪除封包要 EditItem 權限，一般帳號會被 anti-cheat 踢出。
詳見伺服器檔 server/Patches/alicesWeaponSling/MSP_AliceSlingToggleServer.lua。

【修法】只在 MP 客戶端（isClient()）：OnGameStart 才註冊 OnFillInventoryObjectContextMenu，排在上游（:201，載入時註冊）之後，
事件照註冊順序呼叫（Event.java:52-56）。用選單文字（上游取法 getTextOrNull(鍵) or 英文，:10-12、:169、:171）找到上游的選項，
把動作換成本檔的 onSelect、上游的動作放進 param3（選單點選時照 target、param1…param10 呼叫，ISUI/ISContextMenu.lua:66-70）。
點選當下才判斷（選單開著時可能穿上或脫下）：穿著的照上游走原版 ISClothingExtraAction；沒穿著的照上游寫偏好（:82-84，
玩家 modData），送 MinidoracatServerPatchFor42.aliceSlingToggle（物品 ID、要顯示還是隱藏）給伺服器，客戶端不動物品。
伺服器不會換的（不在自己的背包或身上的袋子裡、在手上）選單就設成不能點（notAvailable），點選時也再檢查一次、不寫偏好。
單機（isClient() 是 false）照上游原樣：沒有網路，本機換物品就對了。

【為什麼不改上游】同伺服器檔。

【軟依賴】不 require 上游。不是 MP 客戶端、或 getActivatedMods() 沒有 alicesWeaponSling 就直接 return：不註冊事件。
上游沒加選項（例如 nattachments 啟用時上游整檔 return，:1）就找不到選項，什麼都不做。

【E2E】負對照把 MSP_AliceSlingToggle.enabled 設成 false（選單照上游原樣）。
]]

if not isClient() or MSP_AliceSlingToggle then return end
local mods = getActivatedMods()
if not (mods:contains("alicesWeaponSling") or mods:contains("\\alicesWeaponSling")) then return end

local MODULE, COMMAND = "MinidoracatServerPatchFor42", "aliceSlingToggle"
local PREF_KEY = "AliceWeaponSling_ShowTexture"
local LABELS = {
    { "ContextMenu_AliceWeaponSling_HideTexture", "Hide Sling Texture" },
    { "ContextMenu_AliceWeaponSling_ShowTexture", "Show Sling Texture" },
}

-- 和伺服器的檢查一致：在自己的背包樹（含身上的袋子）、不在主手或副手
local function canSend(playerObj, item)
    local container = item:getContainer()
    return container ~= nil and container:getCharacter() == playerObj
        and playerObj:getInventory():getItemWithIDRecursiv(item:getID()) == item
        and playerObj:getPrimaryHandItem() ~= item and playerObj:getSecondaryHandItem() ~= item
end

local function onSelect(playerObj, item, showTexture, upstream)
    if playerObj:isEquippedClothing(item) then return upstream(playerObj, item, showTexture) end
    if not canSend(playerObj, item) then return end
    playerObj:getModData()[PREF_KEY] = showTexture == true
    sendClientCommand(playerObj, MODULE, COMMAND, { id = item:getID(), show = showTexture == true })
end

local function onFill(playerNum, context, items)
    if not MSP_AliceSlingToggle.enabled then return end
    for _, label in ipairs(LABELS) do
        local opt = context:getOptionFromName(getTextOrNull(label[1]) or label[2])
        local playerObj, item = opt and opt.target, opt and opt.param1
        if playerObj and instanceof(playerObj, "IsoPlayer") and item and instanceof(item, "InventoryItem")
            and type(opt.onSelect) == "function" and opt.onSelect ~= onSelect then
            opt.param3 = opt.onSelect
            opt.onSelect = onSelect
            if not playerObj:isEquippedClothing(item) and not canSend(playerObj, item) then opt.notAvailable = true end
        end
    end
end

MSP_AliceSlingToggle = { enabled = true, onFill = onFill, onSelect = onSelect }
Events.OnGameStart.Add(function() Events.OnFillInventoryObjectContextMenu.Add(onFill) end)
