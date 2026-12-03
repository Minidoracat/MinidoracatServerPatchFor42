--[[
MSP_AliceLegacyCleanupServer — Alice's Weapon Sling 在多人模式清舊版零件，伺服器端刪

【上游】Alice's Weapon Sling（Workshop 3775549570，mod id alicesWeaponSling，載入 `42/`，modversion 1.7）。upstream.json 有登記。

【缺陷】shared/AliceWeaponSling_Cleanup.lua 在 OnCreatePlayer、OnGameStart 當下與之後第 1、10、30、60 tick（:138-167）清掉角色
背包樹（含袋子）裡的舊版物品 Base.AliceWeaponSlingWeightReductionPart（上游已不產生，只剩更早的存檔可能有）。這兩個事件只在
客戶端與單機觸發（GameLoadingState.java:433、IngameState.java:766），專用伺服器從不跑，所以多人模式全由客戶端自己改物品：
- 散件：Remove 後 sendRemoveItemFromContainer（:87-91）。客戶端送出的刪除要 EditItem 權限，一般角色沒有，伺服器不刪；
  連線已完成時（AntiCheat.java:129-130）還會依 AntiCheatPermission 記錄或踢人。登入的清理在連線完成前就跑完，
  E2E 觀察輪（42.22.2、一般帳號）沒有反作弊紀錄、沒被踢。
- 裝在武器上的：detachWeaponPart 只改本機（HandWeapon.java:1814-1840，零件不放回任何容器），syncHandWeaponFields 只在伺服器送
  （LuaManager.java:12334-12342），伺服器那份零件還在。
兩種都是伺服器上的東西留著，客戶端看不到，重登又回來（E2E 觀察輪實見：伺服器 2 件散件、3 把槍的零件都在，客戶端 0）。

【修法】客戶端補丁（client/Patches/alicesWeaponSling/MSP_AliceLegacyCleanup.lua）在 MP 不動零件（只拿掉要清的武器的 modData 舊鍵，原因寫在該檔），看到背包樹裡有舊零件才送本指令；
這裡收到後對送的人呼叫上游原本的 AWS.cleanCharacter（伺服器載入時抓下來）：在伺服器上它的 Remove＋sendRemoveItemFromContainer 由
伺服器送給主人（GameServer.java:2487-2489），卸零件後 syncHandWeaponFields 由伺服器送出零件清單與數值（SyncHandWeaponFieldsPacket.java），
清的範圍與單機相同。指令沒有參數、只清送的人自己的背包。每個玩家 MIN_INTERVAL_MS 內只處理一次（正常客戶端一次登入會連送幾筆；
每次處理都要在 Lua 掃整個背包樹，不限次數就能被洗）；期間收到的指令合併成一筆，到期時（OnTick，有待辦才註冊）對還在線的人補做，
不然期間新拿到、掛上的武器要等下次登入。時間在呼叫上游前就記下，上游丟錯也不會被連續重試。上游丟錯印一行。
不在玩家連線時由伺服器主動清：伺服器沒有玩家登入的 Lua 事件（LuaEventManager 只有客戶端的 OnConnected），客戶端的上游清理
也一樣得攔。

【為什麼不改上游】上游沒有宣告授權（資料夾沒有 LICENSE、mod.info 與 Workshop 說明沒有寫），不轉載也不改它的檔案；
本補丁是自己寫的，只呼叫上游自己的清理函式。

【軟依賴】不 require 上游。不是伺服器、或 getActivatedMods() 沒有 alicesWeaponSling 就直接 return：不註冊事件、不印 log。
上游的 AliceWeaponSling.WeightReductionPart.cleanCharacter 不是函式時印一行 NOT installed、不註冊。

【E2E】MSP_AliceLegacyCleanupServer.onCommand 是註冊的處理器，last 是節流紀錄、pending 是待補做（都以 username 為鍵）。

【上游更新時要重核】見 upstream.json 3775549570 那筆的 recheck；離線測試 scripts/test_alice_legacy_cleanup.lua 的「前提」FAIL＝上游改了。
]]

local PREFIX = "[MinidoracatServerPatchFor42][alicesWeaponSling]"

if not isServer() or MSP_AliceLegacyCleanupServer then return end
local mods = getActivatedMods()
if not (mods:contains("alicesWeaponSling") or mods:contains("\\alicesWeaponSling")) then return end

local AWS = AliceWeaponSling and AliceWeaponSling.WeightReductionPart
local upstream = type(AWS) == "table" and AWS.cleanCharacter
if type(upstream) ~= "function" then
    print(PREFIX .. " legacy cleanup fix NOT installed: upstream changed shape")
    return
end

local MODULE, COMMAND = "MinidoracatServerPatchFor42", "aliceLegacyCleanup"
local MIN_INTERVAL_MS = 10000
local last, pending = {}, {}
local ticking = false

local function due(name, now)
    local t = last[name]
    -- 時鐘倒退就放行
    return t == nil or now < t or now - t >= MIN_INTERVAL_MS
end

local function run(player, name, now)
    last[name], pending[name] = now, nil
    local ok, err = pcall(upstream, player)
    if not ok then print(PREFIX .. " legacy cleanup failed for " .. tostring(name) .. ": " .. tostring(err)) end
end

local function onTick()
    local now, ready, waiting = getTimestampMs(), nil, false
    for name in pairs(pending) do
        if due(name, now) then
            ready = ready or {}
            ready[name] = true
        else
            waiting = true
        end
    end
    if ready then
        for name in pairs(ready) do pending[name] = nil end
        -- 離線的就不補，下次登入客戶端會再送
        local players = getOnlinePlayers()
        for i = 0, players:size() - 1 do
            local p = players:get(i)
            local name = p:getUsername()
            if ready[name] then run(p, name, now) end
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
    if due(name, now) then return run(player, name, now) end
    pending[name] = true
    if not ticking then
        ticking = true
        Events.OnTick.Add(onTick)
    end
end

MSP_AliceLegacyCleanupServer = { onCommand = onCommand, onTick = onTick, last = last, pending = pending, MODULE = MODULE, COMMAND = COMMAND }
Events.OnClientCommand.Add(onCommand)
print(PREFIX .. " legacy cleanup fix installed")
