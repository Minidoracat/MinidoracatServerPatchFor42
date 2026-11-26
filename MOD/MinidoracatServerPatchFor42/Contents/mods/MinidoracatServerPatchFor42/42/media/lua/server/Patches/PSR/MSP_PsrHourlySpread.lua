--[[
MSP_PsrHourlySpread — Plysken Solar Revolution 的電力結算一次跑完所有電網，卡住伺服器主執行緒

【上游】Plysken Solar Revolution（Workshop 3725311427，mod id PSR，6.10.1 起核對；42.22 載入 `42.1/`）。
upstream.json 有登記；上游頁面是 All rights reserved，repo 不留上游快照，測試讀本機 Steam 訂閱副本。

【缺陷】`PBSystem.updatePowerbanks`（server/PSR/PowerBank/PowerBankSystem_Server.lua，由 initSystem 註冊到
EveryHours，沙盒 PSR.ChargeFreq=1 時是 EveryTenMinutes）在同一個 tick 裡逐一對每個電網呼叫 `updateNetwork`，
每網都要重新掃描周圍建築的用電裝置。正式服約 330 個電網，一輪 0.3～1.6 秒，期間伺服器完全不處理別的事；
本服遊戲一小時約 168 秒現實時間，所以每 168 秒卡一次。分到多個 tick 後，一次的停頓降到「最重的單一電網」：
本機重現正式服 333 網、全部載入時合計約 6.1 秒，多數電網 10～35 ms，但最重單網約 0.34 秒、超過 0.1 秒的有 15 網，
所以那幾個大基地被載入的輪次，停頓仍有零點幾秒。

【修法】伺服器 OnGameBoot（全部 Lua 與沙盒都讀完、initSystem 註冊事件之前）把 `PBSystem.updatePowerbanks` 換成 begin：
- begin 照樣呼叫上游 updatePowerbanks，只是暫時把 `PBSystem.updateNetwork` 換成「記下這個電網與參數」、
  `PBSystem.reportScanCost` 換成「記下 ms 與計數表」，上游跑完就無條件換回。上游自己的迴圈、太陽能輸出、去重與計數照舊。
- 之後每個 OnTick 從佇列取電網結算，每結算完一個電網就看預算，用掉 BUDGET_MS 就停；每 tick 至少一網，單一電網不拆開。
  結算時不直接用排隊時的成員表：對每個成員重新 getLuaObjectAt＋getNetwork（照「現在」的連線），
  略過本輪已結算的成員，所以每個 bank 一輪至多結算一次，輪中被拆的 bank 不會被結算；排隊時的一個電網
  輪中被拆成幾個，就是幾次結算，可能分在不同 tick。
- 新一輪開始時上一輪還沒跑完：先在同一個 tick 把剩下的跑完，不疊兩輪。上一輪的電網晚到下一個世界小時才結算時，
  上游的備援發電機判定（PowerBank:updateConGenerator 以當下世界小時記 lastHour，同一小時只判一次）照開輪那一小時處理：
  結算這網時暫換類別方法 updateConGenerator，開輪那一小時判過的略過，這次才判的 lastHour 記成開輪那一小時，
  在上游接著 saveData 之前就換好；不吃掉新一小時的判定（全員睡覺快轉時，一個遊戲小時只要幾個 tick，常常疊輪）。
- 一輪跑完才呼叫上游的 reportScanCost（R-86 log）：ms 是各 tick 實際花的時間總和，計數只算本輪結算期間的增量。
- 結算一個電網丟錯（含重新取電網時）只印那一網，後面的照樣結算、該輪照樣收尾（原版會中斷整輪）。
與原版的差異：各電網的結算延後到輪到該網時（通常在整點後數秒內）；每片太陽能板的輸出仍用開輪那一刻的值，
但板數、用電、電量與容量是輪到該網時才讀，供電狀態也看那時的天氣；
輪中才接上的兩個電網，兩邊都還沒結算就一起結算、一起平衡，其中一邊已結算過就只算另一邊、該輪不互相平衡；
輪中關服時，還沒輪到的電網少結算一輪（伺服器存檔與 quit 沒有 Lua 事件可以先跑完，ServerMap.java）；
伺服器沒人時暫停（PauseEmpty）OnTick 不跑，佇列凍到有人上線；午夜那一輪，EveryDays 的電池劣化改排在結算之前；
R-86 的 ms 從「一次卡多久」變成「一輪總共花多久」。

【為什麼不改上游】上游 All rights reserved，不能修改或重新散布；上游約兩天更新一版。本補丁不含上游程式碼，
只換上游經表呼叫的欄位：整點入口 PBSystem.updatePowerbanks、開輪時暫換 PBSystem.updateNetwork 與 reportScanCost，
補跑晚到下一小時的電網時另暫換 PowerBank.updateConGenerator；上游的結算邏輯原樣執行。

【軟依賴】不 require 上游於載入時；getActivatedMods() 沒有 PSR 就直接 return：不註冊事件、不印 log。
上游形狀不符（函式不存在、system 已經初始化）印 NOT installed 並保持原樣；上游不再經 PBSystem.updateNetwork 結算時
印一次 NOT active，該輪照原版行為。沙盒 MinidoracatServerPatchFor42.SlimPsrHourly=false 停用。

【E2E】`MSP_PsrHourlySpread.begin` 是換上的入口，`.onTick` 是註冊的 OnTick 處理器，`.pending()` 回佇列剩幾網，
`.upstream` 是上游原函式，`.budgetMs` 可改預算；`.last` 是最近跑完的一輪（nets、ms、ticks、maxTick、lead、maxNet、errors、flushed）。

【上游更新時要重核】見 upstream.json 的 recheck；上游自己把結算分散到多個 tick 時，本補丁退場。
]]

local PREFIX, MOD_ID = "[MinidoracatServerPatchFor42][PSR]", "PSR"
local BUDGET_MS = 20   -- 伺服器 10 tick／秒（GameServer.java:850）；用掉就不再開始新電網

local mods = getActivatedMods()
if not isServer() or not (mods:contains(MOD_ID) or mods:contains("\\" .. MOD_ID)) then return end
if MSP_PsrHourlySpread then return end
local M = { budgetMs = BUDGET_MS }
MSP_PsrHourlySpread = M

local PBSystem, PowerBank, upstream, pass
local passes, worstTick, warned = 0, 0, false
local function key(o) return o.x .. "," .. o.y .. "," .. o.z end
local function hourNow() return math.floor(getGameTime():getWorldAgeHours()) end   -- 同上游 updateConGenerator

-- 佇列一項＝上游交給 updateNetwork 的一個電網的成員座標；成員照現在的狀態重新解析。
-- 不留成員物件本身：bank 被拆時 GlobalObject.Reset 會清空它的 modData（GlobalObject.java:80-82），連座標都讀不到。
local function fail(p, c, err, trace)
    p.errors = p.errors + 1
    print(PREFIX .. " updateNetwork failed at " .. c[1] .. "," .. c[2] .. "," .. c[3] .. ": " .. tostring(err) .. "\n" .. tostring(trace or ""))
end

-- 從 entry.j 起逐個成員結算它現在所在的電網；每結算一網問 over()，預算用完就停，下次從下一個成員接續。
-- 重新取電網丟錯由 run 的 pcall 接住；updateNetwork 另包一層，丟錯時 updateConGenerator 也要換回
local function settle(p, entry, over)
    local sys, done, at = p.sys, p.done, entry.at
    local late = p.cur ~= p.hour
    while entry.j <= #at do
        local c = at[entry.j]
        entry.j = entry.j + 1   -- 先前進：丟錯的成員不會每 tick 重試
        local pb = not done[c[1] .. "," .. c[2] .. "," .. c[3]] and sys:getLuaObjectAt(c[1], c[2], c[3])
        if pb then
            local net, n = sys:getNetwork(pb), 0
            for i = 1, #net do
                local k = key(net[i])
                if not done[k] then
                    done[k] = true
                    n = n + 1
                    net[n] = net[i]
                end
            end
            for i = #net, n + 1, -1 do net[i] = nil end
            -- 晚到下一個世界小時：開輪那一小時判過的照樣略過；這次才判的記成開輪那一小時，不吃掉現在這一小時的判定
            local conGen = late and PowerBank.updateConGenerator
            if conGen then
                PowerBank.updateConGenerator = function(self, ...)
                    local was = self.lastHour
                    if was == p.hour then return end
                    conGen(self, ...)
                    if was ~= p.cur and self.lastHour == p.cur then self.lastHour = p.hour end
                end
            end
            local ok, err, trace = pcall(PBSystem.updateNetwork, sys, net, unpack(entry.args, 1, entry.argc))
            if conGen then PowerBank.updateConGenerator = conGen end
            if not ok then fail(p, c, err, trace) end
            if over() then
                -- 剩下的成員這一輪都結算過了，這一項就算做完（pending 與 flushed 才準）
                while entry.j <= #at and done[at[entry.j][1] .. "," .. at[entry.j][2] .. "," .. at[entry.j][3]] do entry.j = entry.j + 1 end
                return
            end
        end
    end
end

local function finish(p)
    pass = nil
    if p.report then
        -- 疊輪時這裡在下一輪的 begin 裡跑：丟錯不能讓新一輪不開
        local ok, err, trace = pcall(p.report, p.ms, p.stat)
        if not ok then print(PREFIX .. " reportScanCost failed: " .. tostring(err) .. "\n" .. tostring(trace or "")) end
    end
    passes = passes + 1
    p.nets = #p.q
    p.q, p.done, p.sys, p.st, p.report = nil, nil, nil, nil, nil   -- M.last 只留統計
    M.last = p
    local n = passes
    while n % 10 == 0 do n = n / 10 end
    if n == 1 then
        print(string.format("%s hourly spread pass %d: %d networks, %d ms over %d ticks, max tick %d ms (worst since start %d ms), max network %d ms, flushed %d, errors %d",
            PREFIX, passes, p.nets, p.ms, p.ticks, p.maxTick, worstTick, p.maxNet, p.flushed, p.errors))
    end
end

local function run(all)
    local p = pass
    if not p then return end
    local t0 = getTimestampMs()
    local last, now = t0, t0
    local function over()
        now = getTimestampMs()
        if now - last > p.maxNet then p.maxNet = now - last end
        last = now
        return not all and (now - t0 >= M.budgetMs or now < t0)   -- now < t0：時鐘倒退就收工
    end
    p.cur = hourNow()
    local before = {}
    if p.st then
        for k in pairs(p.stat) do before[k] = p.st[k] end
    end
    repeat
        local entry = p.q[p.i]
        local ok, err, trace = pcall(settle, p, entry, over)
        if not ok then fail(p, entry.at[entry.j - 1], err, trace) end
        if entry.j > #entry.at then p.i = p.i + 1 end
    until p.i > #p.q or over()
    local tEnd = getTimestampMs()   -- 不用 over() 最後一次採樣：最後一項丟錯或略過成員時它沒再被呼叫
    if tEnd - last > p.maxNet then p.maxNet = tEnd - last end
    local spent = tEnd > t0 and tEnd - t0 or 0
    p.ms, p.ticks = p.ms + spent, p.ticks + 1
    local frame = spent
    if p.ticks == 1 then frame = frame + p.lead end   -- 開輪（含補跑上一輪）與第一批在同一個 tick
    if frame > p.maxTick then p.maxTick = frame end
    if not all and frame > worstTick then worstTick = frame end
    for k, v in pairs(before) do
        if type(v) == "number" and type(p.st[k]) == "number" then p.stat[k] = p.stat[k] + (p.st[k] - v) end
    end
    if p.i > #p.q then finish(p) end
end

local function onTick() run(false) end   -- OnTick 會帶 tick 數，不能直接註冊 run

local function begin()
    local t0 = getTimestampMs()
    if pass then
        pass.flushed = #pass.q - pass.i + 1
        run(true)
    end
    local q, sys, ms0, st = {}
    local update, report = PBSystem.updateNetwork, PBSystem.reportScanCost
    PBSystem.updateNetwork = function(self, network, ...)
        sys = self
        local at = {}
        for i, m in ipairs(network) do at[i] = { m.x, m.y, m.z } end
        q[#q + 1] = { at = at, j = 1, argc = select("#", ...), args = { ... } }
    end
    PBSystem.reportScanCost = function(ms, stat) ms0, st = ms, stat end
    local ok, err, trace = pcall(upstream)
    PBSystem.updateNetwork, PBSystem.reportScanCost = update, report
    if not ok then print(PREFIX .. " PBSystem.updatePowerbanks failed: " .. tostring(err) .. "\n" .. tostring(trace or "")) end
    if #q > 0 then
        local stat = {}
        if st then
            for k, v in pairs(st) do
                if type(v) == "number" then stat[k] = v end
            end
        end
        local now = getTimestampMs()
        pass = { sys = sys, q = q, i = 1, done = {}, st = st, stat = stat, report = st and report, hour = hourNow(),
            ms = ms0 or 0, lead = now > t0 and now - t0 or 0, ticks = 0, maxTick = 0, maxNet = 0, errors = 0, flushed = 0 }
    elseif st then
        report(ms0, st)   -- 沒有電網，或上游已不經 updateNetwork 結算：R-86 照舊
        if (st.banks or 0) > 0 and not warned then
            warned = true
            print(PREFIX .. " hourly spread NOT active: PSR no longer settles through PBSystem.updateNetwork; upstream runs unchanged")
        end
    end
end

Events.OnGameBoot.Add(function()
    local options = SandboxVars and SandboxVars.MinidoracatServerPatchFor42
    if options and options.SlimPsrHourly == false then
        print(PREFIX .. " hourly spread disabled by sandbox option; upstream unchanged")
        return
    end
    local ok, sys = pcall(require, "PSR/PowerBank/PowerBankSystem_Server")
    local okB, cls = pcall(require, "PSR/PowerBank/PowerBankObject_Server")
    if not (ok and type(sys) == "table" and type(sys.updatePowerbanks) == "function" and type(sys.updateNetwork) == "function"
            and type(sys.getNetwork) == "function" and type(sys.getLuaObjectAt) == "function"
            and okB and type(cls) == "table" and type(cls.updateConGenerator) == "function") or sys.instance ~= nil then
        print(PREFIX .. " hourly spread NOT installed: unexpected PSR shape; see upstream.json recheck")
        return
    end
    PBSystem, PowerBank, upstream = sys, cls, sys.updatePowerbanks
    sys.updatePowerbanks = begin
    Events.OnTick.Add(onTick)
    M.begin, M.upstream, M.onTick = begin, upstream, onTick
    M.pending = function() return pass and #pass.q - pass.i + 1 or 0 end
    print(PREFIX .. " hourly spread installed (budget " .. BUDGET_MS .. " ms per tick)")
end)
