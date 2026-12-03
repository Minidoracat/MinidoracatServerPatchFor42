--[[
MSP_AliceLegacyCleanup — Alice's Weapon Sling 在多人模式清舊版零件，改由伺服器刪（客戶端）

【上游】Alice's Weapon Sling（Workshop 3775549570，mod id alicesWeaponSling，載入 `42/`，modversion 1.7）。upstream.json 有登記。

【缺陷】shared/AliceWeaponSling_Cleanup.lua 清舊版物品 Base.AliceWeaponSlingWeightReductionPart（上游已不產生）都在客戶端做：
背包樹裡的散件 Remove 後 sendRemoveItemFromContainer（:87-91）、裝在武器上的 detachWeaponPart（AWS.remove，:34-68）。
詳見伺服器檔 server/Patches/alicesWeaponSling/MSP_AliceLegacyCleanupServer.lua。

【修法】只在 MP 客戶端（isClient()）：把上游表 AliceWeaponSling.WeightReductionPart 的 cleanCharacter 與 remove 換掉，
上游的登入排程（:127、:141）、背包樹清理（:93、:109、:114）與 hotbar 用的 removeLegacyWeaponPart（:70-72）都經這兩個欄位呼叫。
換上的版本不動零件，只讀判斷：背包樹（containsEvalRecurse，含袋子）有散件、或武器的 Sling 槽裝著它，就送
MinidoracatServerPatchFor42.aliceLegacyCleanup（沒有參數）請伺服器清。onlineID 還是 -1 時不送：OnCreatePlayer、OnGameStart
當下還沒連上，sendClientCommand 只在本機觸發（LuaManager.java:8872-8884、IngameState.java:766-778）；上游第 1、10、30、60 tick
的排程會再呼叫一次，那時才送得到。兩個欄位都要換：原版 hotbar 在 OnCreatePlayer 當下就 refresh，上游的 attachItem 掛上武器後
就經 removeLegacyWeaponPart 在本機拆掉零件（client/AliceWeaponSling_ISHotbar.lua:320-329），之後就判斷不到。
收到伺服器的 aliceLegacyDetached（參數 onlineID、ids）就對那個本機玩家背包樹裡的那幾把武器呼叫上游原本的 remove，在本機照樣卸：
伺服器卸完零件後 modData 空了的武器不走原版同步（原因寫在伺服器檔「修法」）。上游 remove 只拆 Sling 槽的舊零件、清舊鍵，
在客戶端它的 syncHandWeaponFields 不送任何東西（LuaManager.java:12334-12342），重複收到也不會多做。
單機（isClient() 是 false）照上游原樣：沒有網路，本機刪就對了。

【為什麼不改上游】同伺服器檔。

【軟依賴】不 require 上游。不是 MP 客戶端、或 getActivatedMods() 沒有 alicesWeaponSling 就直接 return：不換函式、不印 log。
上游表的形狀不符（cleanCharacter、remove 不是函式，或 PART_FULL_TYPE、PART_TYPE 不是字串）印一行 NOT installed、不換。

【E2E】負對照把 MSP_AliceLegacyCleanup.enabled 設成 false（兩個欄位都照上游原樣）。
]]

if not isClient() or MSP_AliceLegacyCleanup then return end
local mods = getActivatedMods()
if not (mods:contains("alicesWeaponSling") or mods:contains("\\alicesWeaponSling")) then return end

local AWS = AliceWeaponSling and AliceWeaponSling.WeightReductionPart
if type(AWS) ~= "table" or type(AWS.cleanCharacter) ~= "function" or type(AWS.remove) ~= "function"
    or type(AWS.PART_FULL_TYPE) ~= "string" or type(AWS.PART_TYPE) ~= "string" then
    print("[MinidoracatServerPatchFor42][alicesWeaponSling] legacy cleanup fix NOT installed: upstream changed shape")
    return
end

local MODULE, COMMAND, DETACHED = "MinidoracatServerPatchFor42", "aliceLegacyCleanup", "aliceLegacyDetached"
local upstreamClean, upstreamRemove = AWS.cleanCharacter, AWS.remove

local function hasLegacyPart(weapon)
    if weapon == nil or not instanceof(weapon, "HandWeapon") then return false end
    local part = weapon:getWeaponPart(AWS.PART_TYPE)
    return part ~= nil and part:getFullType() == AWS.PART_FULL_TYPE
end

local function isLegacy(item) return item:getFullType() == AWS.PART_FULL_TYPE or hasLegacyPart(item) end

local function request(character)
    if character:getOnlineID() ~= -1 then sendClientCommand(character, MODULE, COMMAND, {}) end
end

local function clean(character)
    if not MSP_AliceLegacyCleanup.enabled then return upstreamClean(character) end
    if character and character:getInventory():containsEvalRecurse(isLegacy) then request(character) end
end

-- 上游的呼叫者都不看回傳值
local function remove(character, weapon)
    if not MSP_AliceLegacyCleanup.enabled then return upstreamRemove(character, weapon) end
    if character and hasLegacyPart(weapon) then request(character) end
    return false
end

local function onServerCommand(module, command, args)
    if module ~= MODULE or command ~= DETACHED or type(args) ~= "table" or type(args.ids) ~= "table" then return end
    for p = 0, getNumActivePlayers() - 1 do
        local player = getSpecificPlayer(p)
        if player and player:getOnlineID() == args.onlineID then
            local inventory = player:getInventory()
            for _, id in ipairs(args.ids) do
                local weapon = inventory:getItemWithIDRecursiv(id)
                if weapon then upstreamRemove(player, weapon) end
            end
        end
    end
end

MSP_AliceLegacyCleanup = {
    enabled = true, clean = clean, remove = remove, onServerCommand = onServerCommand,
    upstreamClean = upstreamClean, upstreamRemove = upstreamRemove,
}
AWS.cleanCharacter, AWS.remove = clean, remove
Events.OnServerCommand.Add(onServerCommand)
