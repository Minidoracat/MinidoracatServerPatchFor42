--[[
MSP_AliceLegacyCleanupServer — Alice's Weapon Sling 在多人模式清舊版零件，伺服器端刪

【上游】Alice's Weapon Sling（Workshop 3775549570，mod id alicesWeaponSling，載入 `42/`，modversion 1.7）。upstream.json 有登記。

【缺陷】shared/AliceWeaponSling_Cleanup.lua 在 OnCreatePlayer、OnGameStart 當下與之後第 1、10、30、60 tick（:138-167）清掉角色
背包樹（含袋子）裡的舊版物品 Base.AliceWeaponSlingWeightReductionPart（上游已不產生，只剩更早的存檔可能有）。這兩個事件只在
客戶端與單機觸發（GameLoadingState.java:433、IngameState.java:766），專用伺服器從不跑，所以多人模式全由客戶端自己改物品：
- 散件：Remove 後 sendRemoveItemFromContainer（:87-91）。客戶端送出的刪除要 EditItem 權限，一般角色沒有，伺服器不刪；
  連線完成後（AntiCheat.java:129-130）還會依 AntiCheatPermission 記錄或踢人。登入當下那次掃描在連線完成前跑（E2E 觀察輪沒被踢），
  之後第 1、10、30、60 tick 的掃描在連線之後，那時本機還有散件才會走到權限檢查。
- 裝在武器上的：detachWeaponPart 只改本機（HandWeapon.java:1814-1840，零件不放回任何容器），syncHandWeaponFields 只在伺服器送
  （LuaManager.java:12334-12342），伺服器那份零件還在。
兩種都是伺服器上的東西留著，客戶端看不到，重登又回來。

【修法】客戶端補丁（client/Patches/alicesWeaponSling/MSP_AliceLegacyCleanup.lua）在 MP 不動零件，看到背包樹裡有舊零件才送本指令；
這裡收到後對送的人呼叫上游原本的 AWS.cleanCharacter（伺服器載入時抓下來）：在伺服器上它的 Remove＋sendRemoveItemFromContainer 由
伺服器送給主人（GameServer.java:2487-2489），卸零件後 syncHandWeaponFields 由伺服器送出零件清單與數值（SyncHandWeaponFieldsPacket.java），
清的範圍與單機相同。指令沒有參數、只清送的人自己的背包。另外三件事：
- 等角色的 square 欄位有值才做：袋子裡的東西，刪除與同步封包用角色的 square 標出容器（ContainerID.java:150-158），是 nil 就
  NullPointerException、送不出去（E2E 實見：伺服器刪了，客戶端漏掉袋子裡那兩筆）。登入後第一筆指令可能比這早到。getSquare()
  先回 current（IsoMovingObject.java:553-555），收到玩家位置就先設 current（NetworkPlayerAI.java:555），square 要等角色更新才設
  （IsoGameCharacter.java:9236、IsoMovingObject.java:1019），不能拿來判斷；getMovingObjectIndex() 讀的就是 square 欄位
  （IsoObject.java:4877-4879），是 -1 就等。
- 上游會動到舊零件或舊鍵的武器，先在 modData 放一個標記 MARKER 再讓上游清：modData 空了的武器，同步封包不帶 modData，客戶端每個
  連線重用同一個封包物件、沒帶就沿用上一包的（SyncHandWeaponFieldsPacket.java:185-194、222-229，PacketsCache.java:38-39），本機
  那把還有舊鍵（hasModData 為真）就會被換成上一把槍的 modData。放了標記，上游這次同步、之後原版的同步（例如上彈）都帶 modData，
  不論到達順序，modData 都不會串到別把槍。只有舊鍵、沒有零件的武器上游清鍵後不同步，伺服器那份也留著標記，下一次原版同步就蓋掉
  客戶端的舊鍵。標記留著不拿掉（一個布林值）。呼叫上游期間暫換 AWS.remove（上游每次都經表呼叫），呼叫完換回。
  已知限制（原版武器同步不保序，SyncHandWeaponFieldsPacket.java:24-30 是 RELIABLE）：清理那包晚到時，客戶端的彈量等欄位可能回到
  清理當下的值；剛搬進背包的舊槍，同步比加入物品的封包早到時，客戶端那把留著舊零件。兩者伺服器都是對的，下一次開火、上彈或重登就蓋回。
  另一個限制：送給主人只到袋中袋 15 層以內（主背包算第 0 層；最外層袋子掛在 hotbar 時少一層）。ItemContainer.getCharacter 只往上找
  16 層（ItemContainer.java:3327-3345），第 16 層起更深的散件伺服器照刪、客戶端到重登前還看得到；第 18 層起更深的武器，伺服器同步在
  ContainerID.set 找不到最外層容器而 NullPointerException（SyncHandWeaponFieldsPacket.java:82），客戶端那把這次連線留著舊零件。
- 每個玩家 MIN_INTERVAL_MS 內只處理一次（正常客戶端一次登入會連送幾筆；每次處理都要在 Lua 掃整個背包樹，不限次數就能被洗）。
  期間收到的指令合併成一筆，到期時（OnTick，有待辦才註冊）補做，不然期間新拿到、掛上的武器要等下次登入。補做只對送指令的那個
  角色、而且還在線、沒死；離線、死了或換了角色就丟，下次登入客戶端會再送。時間在呼叫上游前就記下，上游丟錯也不會被連續重試。上游丟錯印一行。
不在玩家連線時由伺服器主動清：伺服器沒有玩家登入的 Lua 事件（LuaEventManager 只有客戶端的 OnConnected），客戶端的上游清理
也一樣得攔。

【為什麼不改上游】上游沒有宣告授權（資料夾沒有 LICENSE、mod.info 與 Workshop 說明沒有寫），不轉載也不改它的檔案；
本補丁是自己寫的，只呼叫上游自己的清理函式。

【軟依賴】不 require 上游。不是伺服器、或 getActivatedMods() 沒有 alicesWeaponSling 就直接 return：不註冊事件、不印 log。
上游的 AliceWeaponSling.WeightReductionPart 沒有 cleanCharacter、remove 函式，或 MODDATA_KEY、PART_TYPE、PART_FULL_TYPE 不是字串時
印一行 NOT installed、不註冊。

【E2E】MSP_AliceLegacyCleanupServer.onCommand 是註冊的處理器，last 是節流紀錄、pending 是待做（都以 username 為鍵，pending 的值是送指令的角色）。

【上游更新時要重核】見 upstream.json 3775549570 那筆的 recheck；離線測試 scripts/test_alice_legacy_cleanup.lua 的「前提」FAIL＝上游改了。
]]

local PREFIX = "[MinidoracatServerPatchFor42][alicesWeaponSling]"

if not isServer() or MSP_AliceLegacyCleanupServer then return end
local mods = getActivatedMods()
if not (mods:contains("alicesWeaponSling") or mods:contains("\\alicesWeaponSling")) then return end

local AWS = AliceWeaponSling and AliceWeaponSling.WeightReductionPart
local upstream = type(AWS) == "table" and AWS.cleanCharacter
if type(upstream) ~= "function" or type(AWS.remove) ~= "function" or type(AWS.MODDATA_KEY) ~= "string"
    or type(AWS.PART_TYPE) ~= "string" or type(AWS.PART_FULL_TYPE) ~= "string" then
    print(PREFIX .. " legacy cleanup fix NOT installed: upstream changed shape")
    return
end

local MODULE, COMMAND, MARKER = "MinidoracatServerPatchFor42", "aliceLegacyCleanup", "MSP_AliceLegacyCleaned"
local MIN_INTERVAL_MS = 10000
local last, pending = {}, {}
local ticking = false

local function due(name, now)
    local t = last[name]
    -- 時鐘倒退就放行
    return t == nil or now < t or now - t >= MIN_INTERVAL_MS
end

local function ready(player) return player:getMovingObjectIndex() >= 0 end

local function mark(weapon)
    if weapon == nil or not instanceof(weapon, "HandWeapon") then return end
    local data, part = weapon:getModData(), weapon:getWeaponPart(AWS.PART_TYPE)
    if data[AWS.MODDATA_KEY] ~= nil or (part ~= nil and part:getFullType() == AWS.PART_FULL_TYPE) then data[MARKER] = true end
end

local function run(player, name, now)
    last[name], pending[name] = now, nil
    local remove = AWS.remove
    AWS.remove = function(character, weapon)
        mark(weapon)
        return remove(character, weapon)
    end
    local ok, err = pcall(upstream, player)
    AWS.remove = remove
    if not ok then print(PREFIX .. " legacy cleanup failed for " .. tostring(name) .. ": " .. tostring(err)) end
end

local function onTick()
    local now, names, online, waiting = getTimestampMs(), {}, {}, false
    for name in pairs(pending) do names[#names + 1] = name end
    local players = getOnlinePlayers()
    for i = 0, players:size() - 1 do online[players:get(i)] = true end
    for _, name in ipairs(names) do
        local player = pending[name]
        if not online[player] or player:isDead() then
            pending[name] = nil
        elseif due(name, now) and ready(player) then
            run(player, name, now)
        else
            waiting = true
        end
    end
    if not waiting then
        Events.OnTick.Remove(onTick)
        ticking = false
    end
end

local function onCommand(module, command, player)
    if module ~= MODULE or command ~= COMMAND or player == nil then return end
    local name, now = player:getUsername(), getTimestampMs()
    if due(name, now) and ready(player) then return run(player, name, now) end
    pending[name] = player
    if not ticking then
        ticking = true
        Events.OnTick.Add(onTick)
    end
end

MSP_AliceLegacyCleanupServer = {
    onCommand = onCommand, onTick = onTick, last = last, pending = pending,
    MODULE = MODULE, COMMAND = COMMAND, MARKER = MARKER,
}
Events.OnClientCommand.Add(onCommand)
print(PREFIX .. " legacy cleanup fix installed")
