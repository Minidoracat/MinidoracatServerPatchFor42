--[[
MSP_UnequipMissingItemProbe — 脫下請求在伺服器找不到物品時，記下是誰、當時身上與手上有什麼（只記 log，不改行為）

【上游】Mirage Wardrobe（Workshop 3770186452，mod id MirageWardrobe42）。本檔不包上游函式，只在上游啟用時安裝，
唯讀上游的全域 ModData（鍵 MirageWardrobeCore.APPEARANCE_MODDATA_KEY，shared/MirageWardrobeNetwork.lua:7；
每位玩家一筆，欄位見 copyState :464-474）與連帽部位名單（client/MirageWardrobeCore.lua:123 的
HOODIE_RENDER_SLOT_REPLACEMENTS）。

【缺陷】正式服持續出現 attempted index: isTwoHandWeapon of non-table: null（原版 ISUnequipAction.lua:118／:124），
0.6.9 的 MSP_WardrobeBridgeLast 上線後仍有。客戶端送脫下請求時物品以「容器＋編號」傳
（PZNetKahluaTableImpl.java:278-297）；伺服器只在那個容器用 getItemWithID 找（:516-521，ItemContainer.java:3164
不往包裡找），找不到就以 item=nil 照樣建動作（NetTimedAction.java:142-176 的 parse）。原版 complete 沒檢查 item：
主手空在 :118 出錯、主手有副手空在 :124 出錯，雙手都有東西時整段跑完、什麼都沒脫也不留 log（引擎細節見知識庫
api-sources.md）。出錯後衣服留在身上，重按一樣失敗。伺服器 log 不記是誰、哪件，無法分辨客戶端拿的是 Mirage
換穿戴清單期間的複製品、伺服器不認得的物品，還是容器對不上。

【修法】只在伺服器給 ISUnequipAction 加 serverStart：伺服器接受脫下請求、確認是這位玩家本人送的之後才呼叫它
（NetTimedActionPacket.java:68-72 → ActionManager.start → NetTimedAction.start :94-103，每次用 rawget 沿類別查、
不快取），所以只記伺服器接受、開始執行的請求；之後玩家取消或斷線就不會跑到 complete，outcome 是依開始當下
雙手狀態的預測。原版與其他 MOD 的 serverStart 照樣先跑，動作本身不碰。
item 是 nil 時印一行 log，記玩家名、時間長度、原因分類、雙手物品、預測結果（:118／:124／done-noop）、是否睡著、
伺服器端穿戴清單（! 標出不在主背包的，繃帶傷口只計件數）、連帽部位、Mirage 存的這位玩家狀態摘要
（idle＝沒有任何會讓上游開橋的設定，MirageWardrobeCore.lua:5673-5685；只有客戶端知道的條件看不到，所以 idle 且
沒有連帽仍不是百分之百不開橋；兩張對照表照上游送給客戶端前的讀法算件數〔copyStringMap，Network :77-113〕，
沒有 transmogTable 的舊格式照上游把整張表當物品對照讀，Network :441-442）。
之後該玩家下一次找得到物品的脫下請求補一行：sameCharacter=false 是角色物件換了（重登或死亡後的新角色；比的是引擎給每個物件的
編號，不留角色物件本身），afterMs 是距上次找不到多久；它只表示那次請求的物品找得到，脫下有沒有完成要另看動作
結果。客戶端送來的 reason 只印分類、時間長度只印範圍內的整數。每位玩家每 10 分鐘缺件行、找到行各最多 8 行，
每次開服兩種合計最多 60 行，印完第 60 行就丟掉所有玩家狀態。記錄在 pcall 裡，第一次出錯印一行說明後停用記錄。

【上一次成功的脫下】缺件行最後另印同一個角色最近一次探針看到成功的脫下／放下，平常不印：
  last=<類型>#<編號> lastHeavy=<是不是會強制落地的重物> lastStartAgoMs=<ms> lastDoneAgoMs=<ms>；沒看到就 last=none。
lastStartAgoMs 是上一次「開始」到這次缺件開始（和找到行的 afterMs 同基準），lastDoneAgoMs 是上一次「完成」到這次缺件
開始；系統時鐘倒退時兩欄都印 clock-backward。「成功」是本檔包住的 complete 第一個回傳值為 true，引擎也只認這個
（NetTimedAction.java:131-139、KahluaThread.java:1305-1323）；取消、失敗、出錯的不算，也不蓋掉前一筆。
所以多包一層 complete：serverStart 記下「這個動作開始了」，complete 認得同一個動作才在原函式回傳後記一筆，參數、
回傳值、錯誤照原樣傳；開始時就缺件或沒有對應 serverStart 的呼叫直接尾呼叫原函式，不多一層堆疊。
每個連線位置只留一筆，換角色就清掉，離線的每 10 遊戲分鐘清一次，印完第 60 行或記錄出錯後不再記。成功的那筆只存
文字與數字；取消的動作表會留到同一人下次脫下或離線清理，每人最多一張。
它不能證明：缺的就是前一筆那件（伺服器收到時已經是空的，PZNetKahluaTableImpl.java:516-521）；lastHeavy=true 不代表
那次真的落地（reason 是 drop／place 時由別的動作放）；別的 MOD 又包在外面時，它改掉的結果、或整支不呼叫本檔的那次都
看不到，所以 last=none 是「沒看到」，印出來的也可能不是真正最近的一次。

【為什麼不改上游】這是查原因用的記錄，不修行為；原版與 Mirage 的檔都不碰。

【軟依賴】不 require 上游。不是伺服器、或 getActivatedMods() 沒有 MirageWardrobe42 就 return：不裝、不印 log。
ISUnequipAction 不在就印 NOT installed。

【退場】找到觸發原因並修好後移除本檔（open-issues.md「脫下時伺服器找不到物品」）。

【E2E】網路負對照：把 ISUnequipAction.serverStart 設回 MSP_UnequipMissingItemProbe.previous（原版是 nil）、
ISUnequipAction.complete 設回 previousComplete，下一個請求就生效。外面還有別的 MOD 包著時不能這樣還原（會一起拿掉它的）；
定時清理仍掛著，只清本檔自己的表。

【上游更新時要重核】見 upstream.json Mirage Wardrobe 那筆的 recheck；
離線測試 scripts/test_unequip_missing_item_probe.lua 的「前提」FAIL＝上游或原版改了。
]]

local PREFIX = "[MinidoracatServerPatchFor42][MirageWardrobe42]"

if not isServer() then return end
local mods = getActivatedMods()
if not (mods:contains("MirageWardrobe42") or mods:contains("\\MirageWardrobe42")) then return end

if type(ISUnequipAction) ~= "table" or type(ISBaseTimedAction) ~= "table" then
    print(PREFIX .. " unequip probe NOT installed: ISUnequipAction not found")
    return
end
local previous = MSP_UnequipMissingItemProbe
if previous and previous.class == ISUnequipAction then return end -- 比類別表：別的 MOD 又包在外面時也不重裝

-- 載入前 ISUnequipAction 自己的 serverStart（原版沒有）與 complete。Kahlua 的 rawget 與一般索引都會連父類別一起找
-- （KahluaTableImpl.java:100），只有 pairs 只列表自己的鍵；繼承來的每次呼叫才查父類別，之後別的 MOD 換掉或加上的也照跑
local own, ownComplete
for k, v in pairs(ISUnequipAction) do
    if k == "serverStart" then own = v elseif k == "complete" then ownComplete = v end
end
-- 只包真的函式：引擎不呼叫帶 __call 的表（KahluaThread.java:1406-1424），包起來反而會跑到它
local wraps = type(ownComplete) == "function"
local PLAYER_LINES, WINDOW_MS, SESSION_LINES = 8, 600000, 60
local HOODS = { ["base:jackethat_bulky"] = true, ["base:sweaterhat"] = true, ["base:jackethat"] = true }

local stats = { missing = 0, printed = 0, suppressed = 0 }
-- 名字 → { missing, lines, foundLines, windowStart, listed, streak, lastAt, characterId }；streak > 0 的人數記在 pending
local players, pending = {}, 0
-- recent：連線位置（onlineID）→ { characterId, current, type, id, heavy, lastStartAt, doneAt }，後五個是上一次成功的；
-- running：進行中的動作表 → { r, action, itemId, startAt }，就是那一筆的 current，每位玩家最多一個
local recent, running = {}, {}

local function forget()
    players, pending, recent, running = {}, 0, {}, {}
end

-- shortcut: 只清 ASCII 控制字元；伺服器開 AllowNonAsciiUsername 時 U+2028／U+2029 仍可能讓按 Unicode 分行的讀取端斷行
-- （引擎自己印玩家名也不清），真遇到再改逐字元過濾
local function clean(value)
    local text = tostring(value):gsub("%c", "?")
    return text:sub(1, 64)
end

local function itemText(item)
    if not item then return "none" end
    return string.format("%s#%d", clean(item:getFullType()), item:getID())
end

local function timeText(value)
    if type(value) ~= "number" or value ~= value or value > 1e9 or value < -1e9 then return "out-of-range" end
    return string.format("%d", math.floor(value))
end

local function reasonText(reason)
    if reason == nil or reason == "drop" or reason == "place" then return tostring(reason) end
    return "other"
end

local function size(t)
    local n = 0
    if type(t) == "table" then for _ in pairs(t) do n = n + 1 end end
    return n
end

-- 上游 copyStringMap 非嚴格模式（Network :77-81、:94-113）留下幾筆：最多掃 limit 筆，鍵與值都要是非空、不超長、
-- 沒有控制字元的字串。上游送給客戶端的就是這樣整理過的（Request → copyState(…, false)，Network :1258）；
-- 兩張表合計最多掃 384 筆，碰不到上游 512 筆的總預算
local function safeText(v, maxBytes)
    return type(v) == "string" and v ~= "" and #v <= maxBytes and not v:find("%c")
end

local function stringPairs(t, limit, maxBytes)
    if type(t) ~= "table" then return 0 end
    local n, scanned = 0, 0
    for k, v in pairs(t) do
        scanned = scanned + 1
        if scanned > limit then break end
        if safeText(k, maxBytes) and safeText(v, maxBytes) then n = n + 1 end
    end
    return n
end

local function mirageText(name)
    local core = MirageWardrobeCore or {}
    local data = ModData.get(core.APPEARANCE_MODDATA_KEY or "MirageWardrobeTransmogData") -- 沒有時回 nil，不像 getOrCreate 會在伺服器建表
    if type(data) ~= "table" then return "none" end
    local s = data[name]
    if type(s) ~= "table" then return "no" end
    local cleanOn, hide = s.cleanAppearance == true, s.hideOriginalClothing == true
    local maxBytes = core.MAX_OUTFIT_PRESET_VALUE_BYTES or 256
    -- 沒有 transmogTable 的舊格式：整張表就是物品對外觀的對照（Network :441-442）
    local t = stringPairs(s.transmogTable == nil and s or s.transmogTable, core.MAX_STATE_TRANSMOG_ENTRIES or 256, maxBytes)
    local slot = stringPairs(s.slotTransmogTable, core.MAX_STATE_SLOT_TRANSMOG_ENTRIES or 128, maxBytes)
    -- 另兩張只數件數：上游 Update 存的是嚴格整理過的副本（Network :1330）
    local hidden, override = size(s.hiddenItemsTable), size(s.originalClothingOverrides)
    if not cleanOn and not hide and t + slot + hidden + override == 0 then return "idle" end
    return string.format("active(clean=%d hide=%d transmog=%d slot=%d hidden=%d override=%d)",
        cleanOn and 1 or 0, hide and 1 or 0, t, slot, hidden, override)
end

local function wornText(character, full)
    local worn, inventory = character:getWornItems(), character:getInventory()
    local parts, hoods, away, wounds = {}, {}, 0, 0
    for i = 0, worn:size() - 1 do
        local entry = worn:get(i)
        local item, location = entry:getItem(), clean(entry:getLocation())
        if entry:isBandageOrWound() then
            wounds = wounds + 1
        else
            local off = item ~= nil and item:getContainer() ~= inventory
            if off then away = away + 1 end
            if HOODS[location] then hoods[#hoods + 1] = location end
            if full or off then parts[#parts + 1] = location .. "=" .. itemText(item) .. (off and "!" or "") end
        end
    end
    return string.format("worn=%d notInMainInventory=%d bandageOrWound=%d hood=%s list=[%s]", worn:size(), away, wounds,
        #hoods > 0 and table.concat(hoods, ",") or "none", table.concat(parts, " "))
end

-- 全服額滿：說明印一次（玩家狀態在印第 SESSION_LINES 行時已丟掉），之後不再建
local function capReached()
    if stats.printed < SESSION_LINES then return false end
    if not stats.capNoticed then
        stats.capNoticed = true
        print(PREFIX .. " unequip probe reached " .. SESSION_LINES .. " lines this session; further lines suppressed")
    end
    return true
end

-- 每位玩家每 10 分鐘：缺件行（lines）、找到行（foundLines）各 PLAYER_LINES 行，系統時鐘倒退也重開視窗；
-- 找到行另算，連按失敗用完額度後重登成功的那一行才不會被吃掉
local function allow(state, now, field)
    if now - state.windowStart >= WINDOW_MS or now < state.windowStart then
        state.windowStart, state.lines, state.foundLines, state.listed = now, 0, 0, false
    end
    if state[field] >= PLAYER_LINES or capReached() then
        stats.suppressed = stats.suppressed + 1
        return false
    end
    state[field] = state[field] + 1
    stats.printed = stats.printed + 1
    if stats.printed >= SESSION_LINES then forget() end -- 最後一行：之後不再用到玩家狀態
    return true
end

-- 每個請求開始時：同一個位置上一個沒做完的不算了；找得到物品的記下開始時間
local function onStart(action)
    local character, item = action.character, action.item
    if stats.printed >= SESSION_LINES or not instanceof(character, "IsoPlayer") then return end
    local slot, characterId = character:getOnlineID(), character:getID()
    local r = recent[slot]
    if r and r.current then
        if r.current.action then running[r.current.action] = nil end
        r.current = nil
    end
    if r and r.characterId ~= characterId then
        r = nil
        recent[slot] = nil
    end
    if item == nil then return end
    if not r then
        r = { characterId = characterId }
        recent[slot] = r
    end
    r.current = { r = r, action = action, itemId = item:getID(), startAt = getTimestampMs() }
    running[action] = r.current
end

local function onDone(c, action, result)
    local r = c.r
    if r.current ~= c then return end -- 原函式裡又開始了別的
    r.current = nil
    local character, item = action.character, action.item
    if result ~= true or item == nil or character == nil then return end
    if item:getID() ~= c.itemId or character:getID() ~= r.characterId then return end
    r.type, r.id, r.heavy = item:getFullType(), c.itemId, item:isForceDropHeavyItem()
    r.lastStartAt, r.doneAt = c.startAt, getTimestampMs()
end

local function lastText(character, now)
    local r = recent[character:getOnlineID()] -- 一定是這個角色的：onStart 剛清掉別人的
    if not r or not r.doneAt then return "last=none" end
    local started, done = "clock-backward", "clock-backward"
    if r.lastStartAt <= r.doneAt and r.doneAt <= now then
        started, done = string.format("%d", now - r.lastStartAt), string.format("%d", now - r.doneAt)
    end
    return string.format("last=%s#%d lastHeavy=%s lastStartAgoMs=%s lastDoneAgoMs=%s", clean(r.type), r.id, tostring(r.heavy),
        started, done)
end

local function dropOffline()
    for slot, r in pairs(recent) do
        local character = getPlayerByOnlineID(slot)
        if not character or character:getID() ~= r.characterId then
            if r.current and r.current.action then running[r.current.action] = nil end
            recent[slot] = nil
        end
    end
end

local function onMissing(character, maxTimeInit, reason)
    if not instanceof(character, "IsoPlayer") then return end
    stats.missing = stats.missing + 1
    if capReached() then
        stats.suppressed = stats.suppressed + 1
        return
    end
    local name, now = character:getUsername(), getTimestampMs()
    local state = players[name]
    if not state then
        state = { missing = 0, lines = 0, foundLines = 0, windowStart = now, listed = false, streak = 0 }
        players[name] = state
    end
    state.missing = state.missing + 1
    if state.streak == 0 then pending = pending + 1 end
    state.streak, state.lastAt, state.characterId = state.streak + 1, now, character:getID()
    local lastDone = lastText(character, now) -- 先取：allow 印到第 60 行會清掉
    if not allow(state, now, "lines") then return end
    local full = not state.listed
    state.listed = true
    local primary, secondary = character:getPrimaryHandItem(), character:getSecondaryHandItem()
    local outcome = primary == nil and ":118" or secondary == nil and ":124" or "done-noop"
    print(string.format("%s unequip item missing: player=%s n=%d maxTime=%s reason=%s outcome=%s primary=%s secondary=%s asleep=%s mirage=%s %s %s",
        PREFIX, clean(name), state.missing, timeText(maxTimeInit), reasonText(reason), outcome, itemText(primary),
        itemText(secondary), tostring(character:isAsleep()), mirageText(name), wornText(character, full), lastDone))
end

local function onFound(character, item)
    if not instanceof(character, "IsoPlayer") then return end
    local name = character:getUsername()
    local state = players[name]
    if not state or state.streak == 0 then return end
    local streak, now = state.streak, getTimestampMs()
    state.streak = 0
    pending = pending - 1
    if not allow(state, now, "foundLines") then return end
    local location = character:getWornItems():getLocation(item)
    print(string.format("%s unequip item found again: player=%s afterMissing=%d sameCharacter=%s afterMs=%d item=%s location=%s",
        PREFIX, clean(name), streak, tostring(state.characterId == character:getID()), now - state.lastAt, itemText(item),
        location and clean(location) or "none"))
end

local function notice(err)
    local text = tostring(err):gsub("%c", "?")
    print(PREFIX .. " unequip probe log failed; logging disabled: " .. text:sub(1, 300))
end

local function guarded(fn, a, b, c)
    if stats.disabled then return end
    local ok, err = pcall(fn, a, b, c)
    if not ok then
        stats.disabled = true
        forget()
        pcall(notice, err)
    end
end

local function serverStart(self)
    local base = own
    if base == nil then base = ISBaseTimedAction.serverStart end
    if type(base) == "function" then base(self) end -- 不是函式的引擎也不會執行（同上面的 wraps）
    if wraps then guarded(onStart, self, nil, nil) end
    if self.item == nil then
        guarded(onMissing, self.character, self.maxTimeInit, self.reason)
    elseif pending > 0 then
        guarded(onFound, self.character, self.item, nil)
    end
end

local function finish(c, action, ...)
    guarded(onDone, c, action, (...))
    return ...
end

local function complete(...)
    local action = (...)
    local c = running[action]
    if not c then return ownComplete(...) end
    running[action], c.action = nil, nil -- 先放掉動作表：原函式丟錯就照原樣往上丟（不用 pcall），不會進 finish
    return finish(c, action, ownComplete(...))
end

MSP_UnequipMissingItemProbe = { class = ISUnequipAction, previous = own, serverStart = serverStart, stats = stats,
    previousComplete = ownComplete, complete = wraps and complete or nil }
ISUnequipAction.serverStart = serverStart
if wraps then
    ISUnequipAction.complete = complete
    Events.EveryTenMinutes.Add(function() guarded(dropOffline, nil, nil, nil) end)
end
print(PREFIX .. " unequip probe installed")
