--[[
MSP_AliceSlingToggleServer — Alice's Weapon Sling 在多人模式切換沒穿著的背帶外觀，伺服器端換物品

【上游】Alice's Weapon Sling（Workshop 3775549570，mod id alicesWeaponSling，載入 `42/`，modversion 1.7）。upstream.json 有登記。

【缺陷】client/AliceWeaponSling_TextureToggle.lua 的背包右鍵選單「Hide/Show Sling Texture」（:158-173）對沒穿著的背帶
在客戶端直接換物品（replaceUnwornItem，:98-118）：Remove 舊的再 sendRemoveItemFromContainer、AddItem 新的再 sendAddItemToContainer。
客戶端的 sendAddItemToContainer 不送任何東西（只有伺服器送，LuaManager.java:12356-12360），sendRemoveItemFromContainer 會送出刪除
（:12404-12411）；刪除封包要 EditItem 權限。2026-12-03 MP E2E：一般帳號被 anti-cheat（AntiCheatPermission）以
「SyncItemDelete: no capability」踢出；管理員帳號則伺服器上的背帶不見、客戶端多一條伺服器沒有的隱藏版。
穿著的背帶走原版 ISClothingExtraAction（伺服器 complete），沒有這個問題。

【修法】客戶端補丁（client/Patches/alicesWeaponSling/MSP_AliceSlingToggle.lua）把沒穿著時那個選項的動作換成送本指令；
這裡在伺服器驗證後換物品：
- args.id 是整數、args.show 是 boolean；物品要在送的人背包樹裡（getItemWithIDRecursiv，含袋子，ItemContainer.java:3125-3150），
  而且所在容器往上找到的主人就是送的人（ItemContainer.getCharacter，:3327-3345）；
- 型別是 NAMES 的四種背帶（Base. 或 AliceSlings. 前綴，帶或不帶 _Hidden），目標型別由伺服器照上游對照表的規則決定
  （TextureToggle.lua:14-56：可見→AliceSlings.<名>_Hidden、隱藏→AliceSlings.<名>；已經是要的外觀就不做，同上游）；
- 沒穿著（穿著的走上游原路）、不在主手或副手、instanceItem 生得出來。
換法照原版 ISClothingExtraAction:complete（shared/TimedActions/ISClothingExtraAction.lua:121-127）：copyClothingItem（:62-64）
複製外觀、耐久、最愛、modData；先 AddItem 新的，回傳的是新物品才 sendAddItemToContainer、再 Remove 舊的＋
sendRemoveItemFromContainer（AddItem 遇到容器已有相同 ID 會回傳既有的那件、加不進去回 nil，ItemContainer.java:515-524；
這時不動舊的）。物品在袋子裡也一樣（伺服器送給背包的主人）。驗證不過就不做，每個玩家第 1、10、100…次各印一行。

【為什麼不改上游】上游沒有宣告授權（資料夾沒有 LICENSE、mod.info 與 Workshop 說明沒有寫），不轉載也不改它的檔案；
本補丁是自己寫的，只用到上游的物品名稱與選單文字鍵。

【軟依賴】不 require 上游。不是伺服器、或 getActivatedMods() 沒有 alicesWeaponSling 就直接 return：不註冊事件、不印 log。

【E2E】MSP_AliceSlingToggleServer.onCommand 是註冊的處理器，負對照用 Events.OnClientCommand.Remove 暫時拿掉。

【上游更新時要重核】見 upstream.json 3775549570 那筆的 recheck；離線測試 scripts/test_alice_sling_toggle.lua 的「前提」FAIL＝上游改了。
]]

local PREFIX = "[MinidoracatServerPatchFor42][alicesWeaponSling]"

if not isServer() or MSP_AliceSlingToggleServer then return end
local mods = getActivatedMods()
if not (mods:contains("alicesWeaponSling") or mods:contains("\\alicesWeaponSling")) then return end

local MODULE, COMMAND = "MinidoracatServerPatchFor42", "aliceSlingToggle"
local NAMES = { AliceWeaponSling = true, AliceWeaponSlingAlt = true, AliceWeaponSlingAlt2 = true, AliceWeaponSlingBack = true }

-- 背帶的基本名與是不是隱藏版；不是背帶回 nil
local function parse(fullType)
    local module, name = fullType:match("^(%w+)%.(.+)$")
    if module ~= "Base" and module ~= "AliceSlings" then return nil end
    local base = name:match("^(.+)_Hidden$")
    if NAMES[base or name] then return base or name, base ~= nil end
    return nil
end

-- 要換成的型別；不是背帶或已經是要的外觀（顯示可見版、隱藏隱藏版）回 nil
local function target(fullType, show)
    local base, hidden = parse(fullType)
    if base == nil or show ~= hidden then return nil end
    return "AliceSlings." .. base .. (show and "" or "_Hidden")
end

-- Kahlua 數字都是 double，用乘法找 10 的次方，不靠 tostring 的格式
local function isPowerOfTen(n)
    local p = 1
    while p < n do p = p * 10 end
    return p == n
end

local rejected = {}
local function reject(player, why)
    local name = player:getUsername()
    local n = (rejected[name] or 0) + 1
    rejected[name] = n
    if isPowerOfTen(n) then
        print(PREFIX .. " sling toggle rejected a request from " .. tostring(name) .. ": " .. why .. " (" .. n .. " total)")
    end
end

local function onCommand(module, command, player, args)
    if module ~= MODULE or command ~= COMMAND or player == nil then return end
    if type(args) ~= "table" or type(args.id) ~= "number" or args.id ~= math.floor(args.id) or type(args.show) ~= "boolean" then
        return reject(player, "bad arguments")
    end
    local item = player:getInventory():getItemWithIDRecursiv(args.id)
    if item == nil then return reject(player, "item not in inventory") end
    local container = item:getContainer()
    if container == nil or container:getCharacter() ~= player then return reject(player, "not carried by sender") end
    local fullType = item:getFullType()
    if parse(fullType) == nil then return reject(player, "not a sling: " .. fullType) end
    local to = target(fullType, args.show)
    if to == nil then return end
    if player:isEquippedClothing(item) then return reject(player, "worn") end
    if player:getPrimaryHandItem() == item or player:getSecondaryHandItem() == item then return reject(player, "in hands") end
    local newItem = instanceItem(to)
    if newItem == nil then return reject(player, "no item " .. to) end
    copyClothingItem(item, newItem)
    if container:AddItem(newItem) ~= newItem then return reject(player, "could not add " .. to) end
    sendAddItemToContainer(container, newItem)
    container:Remove(item)
    sendRemoveItemFromContainer(container, item)
end

MSP_AliceSlingToggleServer = { onCommand = onCommand, target = target, rejected = rejected, MODULE = MODULE, COMMAND = COMMAND }
Events.OnClientCommand.Add(onCommand)
print(PREFIX .. " sling toggle fix installed")
