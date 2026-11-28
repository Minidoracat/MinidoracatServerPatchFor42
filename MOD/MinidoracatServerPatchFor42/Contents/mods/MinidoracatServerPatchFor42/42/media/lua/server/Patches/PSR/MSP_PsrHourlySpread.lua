--[[
MSP_PsrHourlySpread — Plysken Solar Revolution 的電力結算一次跑完所有電網，卡住伺服器主執行緒

【上游】Plysken Solar Revolution（Workshop 3725311427，mod id PSR，6.10.1 起核對；42.22 載入 `42.1/`）。
upstream.json 有登記；上游頁面是 All rights reserved，repo 不留上游快照，測試讀本機 Steam 訂閱副本。

【缺陷】`PBSystem.updatePowerbanks`（server/PSR/PowerBank/PowerBankSystem_Server.lua，由 initSystem 註冊到
EveryHours，沙盒 PSR.ChargeFreq=1 時是 EveryTenMinutes）在同一個 tick 裡逐一對每個電網呼叫 `updateNetwork`，
每網都要重新掃描周圍建築的用電裝置。正式服約 330 個電網，一輪 0.3～1.6 秒，期間伺服器完全不處理別的事；
本服遊戲一小時約 168 秒現實時間，所以每 168 秒卡一次。分到多個 tick 後，一次的停頓降到「最重的單一電網」：
本機重現正式服 333 網、全部載入時合計約 6.1 秒，多數電網 10～35 ms，但最重單網約 0.34 秒、超過 0.1 秒的有 15 網，
所以那幾個大基地被載入的輪次，停頓仍有零點幾秒；其中大部分是單一 bank 掃描一棟大建築，所以再把每個 bank 的用電掃描
拆到幾個 tick（下面「預掃描」），剩下的是扣電與分配、updateGenerator 重新套用供電範圍那一段。同一台機器、最重的 3 網（4 個 bank）：一輪最長的一段
從 324 ms 降到 78 ms（每片預掃描最多 21 ms，分 28 個 tick；最長的 tick 含最後一片與結算，325 → 86 ms），一輪總耗時 619 → 669 ms，結算結果相同。

【修法】伺服器 OnGameBoot（全部 Lua 與沙盒都讀完、initSystem 註冊事件之前）把 `PBSystem.updatePowerbanks` 換成 begin：
- begin 照樣呼叫上游 updatePowerbanks，只是暫時把 `PBSystem.updateNetwork` 換成「記下這個電網與參數」、
  `PBSystem.reportScanCost` 換成「記下 ms 與計數表」，上游跑完就無條件換回。上游自己的迴圈、太陽能輸出、去重與計數照舊。
- 之後每個 OnTick 從佇列取電網結算，每結算完一個電網就看預算，用掉 BUDGET_MS 就停；每 tick 至少推進一步（一片預掃描或一網結算），
  單一電網的扣電與分配不拆開。
  結算時不直接用排隊時的成員表：對每個成員重新 getLuaObjectAt＋getNetwork（照「現在」的連線），
  略過本輪已結算的成員，所以每個 bank 一輪至多結算一次，輪中被拆的 bank 不會被結算；排隊時的一個電網
  輪中被拆成幾個，就是幾次結算，可能分在不同 tick。
- 新一輪開始時上一輪還沒跑完：先在同一個 tick 把剩下的跑完，不疊兩輪。上一輪的電網晚到下一個世界小時才結算時，
  上游的備援發電機判定（PowerBank:updateConGenerator 以當下世界小時記 lastHour，同一小時只判一次）照開輪那一小時處理：
  結算這網時暫換類別方法 updateConGenerator，開輪那一小時判過的略過，這次才判的 lastHour 記成開輪那一小時，
  在上游接著 saveData 之前就換好；不吃掉新一小時的判定（全員睡覺快轉時，一個遊戲小時只要幾個 tick，常常疊輪）。
- 一輪跑完才呼叫上游的 reportScanCost（R-86 log）：ms 是各 tick 實際花的時間總和，計數只算本輪結算期間的增量。
- 結算一個電網丟錯（含重新取電網時）只印那一網，後面的照樣結算、該輪照樣收尾（原版會中斷整輪）。
- 預掃描（MSP_PsrHourlySpread.prescan=false 關掉）：結算一個電網前，對 bank 那格已載入、上游 shouldDrain 為真的成員，
  在 coroutine 裡呼叫上游 PowerBank.updateDrain（掃描建築裡的用電裝置），期間暫把全域 getSquare 換成「每 64 次看一次時鐘、
  本 tick 預算用完就 yield」的包裝，下個 tick 接續；全部成員掃完，才在同一個 tick 呼叫 updateNetwork，扣電與分配仍不拆。
  getSquare 在 resume 的下一行換回，resume 外面包兩層 pcall：coroutine 裡沒被接住的 error()／Java 例外會讓外面那層 pcall
  不返回、之後的程式都不跑，再外一層才回 false（遊戲 42.22.2 的 Kahlua 實測）；換回寫在別處，全服的 getSquare 會一直是包裝。
  shouldDrain 會清掉 switchchanged（剛開關過的 bank 該輪照扣一次），預掃描判斷前存、判斷後放回，留給結算那一次。
- 上游掃完當下就寫 bank 的 drain、deviceList、lastLiveDrain。預掃描每片前記下這三個欄位、片後放回（含暫停期間別處合法寫入的值），
  掃完的結果只存在預掃描裡；結算時才寫進 bank。沒被結算用到的結果從來不進 bank，上游的 updateGenerator、saveData
  與傳給客戶端的都是原本的值。
- PowerBank.updateDrain 常駐包一層：結算時每個已預掃描的成員只代替第一次呼叫（扣電迴圈；冷藏遷移時是遷移那一次），
  之後的照上游重掃；結算以外的呼叫者（PSR 電腦、開關 bank、連接結構）照呼叫上游。
- 世代號作廢：PowerBank.controlDevice、controlDeviceGroup、updateGenerator、removePowerCoverage 也常駐包一層（原函式照呼叫），
  這四個與結算以外的 updateDrain 每呼叫一次，世代號就加一；比現在世代號舊的預掃描（含掃到一半的）都不用，
  結算前照當時的世界重新預掃，來不及就照上游同步掃描。涵蓋：PSR 電腦開關單一或整類裝置、開關 bank（先掃描、後改供電範圍）、
  拆掉或搬走還在供電的 bank、連接結構、bank 那格載入時重新供電、結算中的冷藏遷移（扣電迴圈之前開冰箱）與沒電時關裝置；
  上游在扣電迴圈之後才呼叫 updateGenerator，同一網的預掃描那時已經用掉。同一個 bank 一輪內被作廢重來超過 2 次就不再預掃，
  結算時照上游同步掃描：別處一直有操作時，佇列照常前進。
- 其他作廢：bank 的 IsoObject 換了（那格卸載或重載）就丟掉預掃描，要用時再比一次；上游掃描會照索引刪
  PSR_manualStructures 的項目並存檔，別的路徑（getNetworkDeviceList 在 deviceList 為 nil 時直接掃；預掃描的結果不寫進 bank，
  掃完之後 deviceList 也還是 nil）也會刪，所以每片之後與掃完時記下這張表，接著跑或採用前內容不同就丟掉。
  coroutine 出錯或 yield 失敗（落在別人包 getSquare 的 pcall 裡，掃描會少一格）印一行，結算時照上游同步掃描；
  yield 失敗或 getSquare 沒換回就整場停用預掃描並印 NOT active。
  停用（含 prescan=false）後，已掃好的也不用。補跑時不換 getSquare，把暫停中的掃描一次跑完，不重掃。
與原版的差異：各電網的結算延後到輪到該網時（通常在整點後數秒內）；每片太陽能板的輸出仍用開輪那一刻的值，
但板數、電量與容量是輪到該網時才讀，供電狀態也看那時的天氣；用電裝置是結算前幾個 tick 內分段掃描的（大建築約 1–3 秒），
期間手動開關的裝置或發電機、裝置那格載入或卸載，可能照前或照後計入這一次結算；這幾秒內有人用 PSR 電腦開關裝置，或開關、拆掉 bank，
還沒結算的都照當時重新清點（只開電腦看清單、按重新整理不算：專服上它們不經 updateDrain）；
輪中才接上的兩個電網，兩邊都還沒結算就一起結算、一起平衡，其中一邊已結算過就只算另一邊、該輪不互相平衡；
輪中關服時，還沒輪到的電網少結算一輪（伺服器存檔與 quit 沒有 Lua 事件可以先跑完，ServerMap.java）；
伺服器沒人時暫停（PauseEmpty）OnTick 不跑，佇列凍到有人上線；午夜那一輪，EveryDays 的電池劣化改排在結算之前；
R-86 的 ms 從「一次卡多久」變成「一輪總共花多久」；一輪的 tick 數約為總耗時÷預算，所以輪中關服、快轉疊輪補跑的機會
比只分電網時大；pass 行的 max network 指最長的一段（一片預掃描或一次結算）。

【為什麼不改上游】上游 All rights reserved，不能修改或重新散布；上游約兩天更新一版。本補丁不含上游程式碼，
只換上游經表呼叫的欄位：整點入口 PBSystem.updatePowerbanks、開輪時暫換 PBSystem.updateNetwork 與 reportScanCost，
補跑晚到下一小時的電網時另暫換 PowerBank.updateConGenerator；常駐包裝 PowerBank.updateDrain、controlDevice、
controlDeviceGroup、updateGenerator 與 removePowerCoverage（原函式照呼叫）；
每片預掃描期間暫換全域 getSquare。上游的結算與掃描邏輯原樣執行。

【軟依賴】不 require 上游於載入時；getActivatedMods() 沒有 PSR 就直接 return：不註冊事件、不印 log。
上游形狀不符（函式不存在、system 已經初始化）印 NOT installed 並保持原樣；上游不再經 PBSystem.updateNetwork 結算時
印一次 NOT active，該輪照原版行為。PowerBank 缺 updateDrain／shouldDrain／getIsoObject／controlDevice／controlDeviceGroup／
updateGenerator／removePowerCoverage 時只停用預掃描（印 prescan NOT active），分幀照裝；連續 3 輪都預掃描 3 個以上、
結算時卻一次都沒經過包裝（上游不再經 PowerBank:updateDrain 掃描）也停用。
沙盒 MinidoracatServerPatchFor42.SlimPsrHourly=false 停用整個補丁。
tick 停頓刷新紀錄且達 150 ms 時印一行 slow tick（frame、補跑、最長一段與它的電網座標），用來分辨停頓來源。
pass 行（第 1、10、100…輪）另印開服以來累計的預掃描、採用、作廢數，用來看正式服的作廢率。

【E2E】`MSP_PsrHourlySpread.begin` 是換上的入口，`.onTick` 是註冊的 OnTick 處理器，`.pending()` 回佇列剩幾網，
`.upstream` 是上游原函式，`.budgetMs` 可改預算，`.prescan` 可關預掃描，`.prescanOff()` 回停用原因（nil＝啟用中）；
`.last` 是最近跑完的一輪（nets、ms、ticks、maxTick、lead、flushMs、maxNet、errors、flushed、scans、hooked、used、dropped、maxSlice）。

【上游更新時要重核】見 upstream.json 的 recheck；上游自己把結算分散到多個 tick 時，本補丁退場。
]]

local PREFIX, MOD_ID = "[MinidoracatServerPatchFor42][PSR]", "PSR"
local BUDGET_MS = 20   -- 伺服器 10 tick／秒（GameServer.java:850）；用掉就不再開始新電網
local PROBES = 64      -- 預掃描每 64 次 getSquare 看一次時鐘；一片至少前進這麼多格
local REDO = 2         -- 同一個 bank 一輪內預掃描被作廢重來的上限，超過就結算時照上游同步掃描
local SLOW_MS = 150    -- slow tick 行的門檻

local mods = getActivatedMods()
if not isServer() or not (mods:contains(MOD_ID) or mods:contains("\\" .. MOD_ID)) then return end
if MSP_PsrHourlySpread then return end
local M = { budgetMs = BUDGET_MS, prescan = true }
MSP_PsrHourlySpread = M

local PBSystem, PowerBank, upstream, pass, upDrain, settling, prescanOff
local epoch, miss = 0, 0   -- 世代號（見檔頭）；連續幾輪預掃描都沒經過包裝
local passes, worstTick, warned = 0, 0, false
local total = { scans = 0, used = 0, dropped = 0 }   -- 開服以來累計的預掃描（pass 行）
local function key(o) return o.x .. "," .. o.y .. "," .. o.z end
local function hourNow() return math.floor(getGameTime():getWorldAgeHours()) end   -- 同上游 updateConGenerator

-- 佇列一項＝上游交給 updateNetwork 的一個電網的成員座標；成員照現在的狀態重新解析。
-- 不留成員物件本身：bank 被拆時 GlobalObject.Reset 會清空它的 modData（GlobalObject.java:80-82），連座標都讀不到。
local function fail(p, c, err, trace)
    p.errors = p.errors + 1
    print(PREFIX .. " updateNetwork failed at " .. c[1] .. "," .. c[2] .. "," .. c[3] .. ": " .. tostring(err) .. "\n" .. tostring(trace or ""))
end

local function disable(why)
    if prescanOff then return end
    prescanOff = why
    print(PREFIX .. " prescan NOT active: " .. why .. "; networks settle unsplit")
end

-- ===== 預掃描：一個 bank 的上游 updateDrain 放進 coroutine，經全域 getSquare 分到幾個 tick =====
local real, dead, from, n, stuck   -- 一片期間的狀態（同一時間只有一片在跑）
local function probe(x, y, z)
    n = n + 1
    if n >= PROBES and not stuck then
        n = 0
        local now = getTimestampMs()
        if now >= dead or now < from then   -- now < from：時鐘倒退就收工
            stuck = true   -- yield 丟錯（落在別人的 pcall 裡）就停在 true：這次的結果不可信
            coroutine.yield()
            stuck = false
        end
    end
    return real(x, y, z)
end

-- getSquare 換回必須是 resume 的下一行（理由見檔頭）。補跑（deadline 為 nil）不換，一次跑完。
local function slice(job, deadline, t0)
    real, dead, from, n, stuck = getSquare, deadline, t0, 0, false
    if deadline then getSquare = probe end
    local ok, err = coroutine.resume(job.co)
    getSquare = real
    job.ok, job.err = ok, err
end

-- 第二層 pcall：coroutine 裡沒被接住的錯誤讓 pcall(slice) 不返回，由呼叫 guard 的那層 pcall 回 false。不能寫成 tail call。
local function guard(job, deadline, t0)
    local ok, err = pcall(slice, job, deadline, t0)
    return ok, err
end

-- shouldDrain 唯一的寫入是清 switchchanged：預掃描只偷看，放回留給結算那一次
local function wantsDrain(m, iso)
    local sc = m.switchchanged
    local ok, want = pcall(m.shouldDrain, m, iso)
    m.switchchanged = sc
    return ok and want
end

-- 上游掃描照索引刪 PSR_manualStructures 的項目並存檔（pruneDeadStructures、collectManualCells）：
-- 暫停期間或掃完之後別處改過這張表，接著跑會刪到別筆、採用會用到改之前的清單，所以每片之後與掃完時記下內容，用之前比對
local function snapList(m)
    local l = m.PSR_manualStructures
    local s = { l = l }
    if type(l) == "table" then for i = 1, #l do s[i] = l[i] end end
    return s
end
local function sameList(s, m)
    local l = m.PSR_manualStructures
    if l ~= s.l then return false end
    if type(l) ~= "table" then return true end
    if #l ~= #s then return false end
    for i = 1, #l do if l[i] ~= s[i] then return false end end
    return true
end

-- 回 true＝這個成員可以結算了；false＝這個 tick 到此為止，下個 tick 從同一個電網接續
local function prescan(p, m, over)
    if not M.prescan or prescanOff then return true end
    local job, iso = p.pre[m], m:getIsoObject()
    -- 世界在它開始之後變過；或還沒用到的那份，那格卸載／重載過、清單被別處改過（失敗的那份只看世代號，不一直重掃）
    if job and (job.ep ~= epoch or (job.co or job.ready) and (job.iso ~= iso or not sameList(job.man, m))) then
        job, p.pre[m], p.dropped = nil, nil, p.dropped + 1
        p.redo[m] = (p.redo[m] or 0) + 1
    end
    if not job then
        if (p.redo[m] or 0) > REDO then return true end   -- 一直被作廢：結算時照上游同步掃描
        if not (iso and wantsDrain(m, iso)) then return true end   -- 結算時照上游判斷；沒載入時上游的 updateDrain 也早退
        job = { iso = iso, ep = epoch }
        -- 防禦：完成看最後一行有沒有跑到，不只看 resume 的回傳（暴露的 Java 方法丟例外時引擎自己吞掉、回 0 個值，同步掃描也一樣，不算失敗）
        job.co = coroutine.create(function() upDrain(m); job.fin = true end)
        p.pre[m], p.scans = job, p.scans + 1
    end
    local co = job.co
    if not co then return true end
    local d0, l0, v0 = m.drain, m.deviceList, m.lastLiveDrain   -- 片後放回：結果等結算採用時才寫進 bank
    job.ok, job.err = nil, nil
    local s0 = getTimestampMs()
    local okG, a, b = pcall(guard, job, p.dead, p.from)
    if job.ok == nil then job.err = okG and b or a end   -- slice 的最後一行沒跑到（resume 自己丟錯，或錯誤只到外層）
    if getSquare == probe then getSquare = real; disable("getSquare left swapped") end   -- 保險：換回那一行沒跑到
    local d = getTimestampMs() - s0
    if d > p.maxSlice then p.maxSlice = d end
    if job.ok and coroutine.status(co) == "suspended" then
        job.man = snapList(m)
        return false
    end
    job.co = nil
    if job.ok and job.fin and not stuck then
        job.d, job.l, job.v, job.ready, job.man = m.drain, m.deviceList, m.lastLiveDrain, true, snapList(m)
    else
        p.dropped = p.dropped + 1
        print(PREFIX .. " prescan failed at " .. key(m) .. ": "
            .. tostring(stuck and "yield failed" or job.err or "scan stopped before finishing"))
        if stuck then disable("cannot yield from getSquare") end
    end
    m.drain, m.deviceList, m.lastLiveDrain = d0, l0, v0
    return not over()   -- 掃完但預算已用完：結算留到下個 tick
end

-- 常駐包裝（OnGameBoot 裝上後不拆）。結算時：已預掃描的成員只代替第一次呼叫，之後的照上游重掃；
-- 世代號變過、bank 換了 IsoObject 或預掃描已停用時，第一次也照上游重掃。結算以外的呼叫：照呼叫上游，世代號加一。
local function drainHook(self, ...)
    if not settling then
        epoch = epoch + 1
    elseif pass then
        pass.hooked = pass.hooked + 1   -- 自我檢查只看上游結算有沒有經過這裡，不分有沒有預掃描（一直被作廢的也算）
        local job = pass.pre[self]
        if job then
            pass.pre[self] = nil
            if job.ready and job.ep == epoch and M.prescan and not prescanOff and self:getIsoObject() == job.iso
                and sameList(job.man, self) then
                self.drain, self.deviceList, self.lastLiveDrain = job.d, job.l, job.v
                pass.used = pass.used + 1
                return
            end
        end
    end
    return upDrain(self, ...)
end

-- 會改世界（裝置開關、供電範圍）的上游方法：呼叫一次世代號加一
local function bumping(fn)
    return function(...)
        epoch = epoch + 1
        return fn(...)
    end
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
            p.at = c
            local net, n, ks = sys:getNetwork(pb), 0, {}
            for i = 1, #net do
                local k = key(net[i])
                if not done[k] and not ks[k] then
                    ks[k] = true
                    n = n + 1
                    net[n] = net[i]
                end
            end
            for i = #net, n + 1, -1 do net[i] = nil end
            -- 預掃描可能跨好幾個 tick；沒掃完就把這個成員退回，下個 tick 照當時的連線重新取電網
            for i = 1, n do
                if not prescan(p, net[i], over) then
                    entry.j = entry.j - 1
                    return
                end
            end
            for k in pairs(ks) do done[k] = true end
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
            settling = true
            local ok, err, trace = pcall(PBSystem.updateNetwork, sys, net, unpack(entry.args, 1, entry.argc))
            settling = false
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
    if p.scans >= 3 and p.hooked == 0 then
        miss = miss + 1   -- 單一輪可能合法（例：結算前備援發電機剛啟動，三個都不扣電）
        if miss >= 3 then disable("PSR no longer bills drains through PowerBank:updateDrain") end
    else
        miss = 0
    end
    passes = passes + 1
    total.scans, total.used, total.dropped = total.scans + p.scans, total.used + p.used, total.dropped + p.dropped
    p.nets = #p.q
    p.q, p.done, p.sys, p.st, p.report, p.pre, p.redo = nil, nil, nil, nil, nil, nil, nil   -- M.last 只留統計
    M.last = p
    local n = passes
    while n % 10 == 0 do n = n / 10 end
    if n == 1 then
        print(string.format("%s hourly spread pass %d: %d networks, %d ms over %d ticks, max tick %d ms (worst since start %d ms), max network %d ms, flushed %d, errors %d, prescans %d (used %d, dropped %d), max slice %d ms, since start prescans %d (used %d, dropped %d)",
            PREFIX, passes, p.nets, p.ms, p.ticks, p.maxTick, worstTick, p.maxNet, p.flushed, p.errors, p.scans, p.used, p.dropped, p.maxSlice,
            total.scans, total.used, total.dropped))
    end
end

local function run(all)
    -- 保險：換回 getSquare 的兩行都沒跑到時，下一片 slice 會把 probe 當成原函式，全服 getSquare 無窮遞迴
    if getSquare == probe then getSquare = real; disable("getSquare left swapped") end
    local p = pass
    if not p then return end
    local t0 = getTimestampMs()
    local last, now = t0, t0
    local seg, segAt = 0, nil   -- 本 tick 最長的一段（一片預掃描或一次結算）與它的電網
    p.dead, p.from = not all and t0 + M.budgetMs or nil, t0
    local function over()
        now = getTimestampMs()
        local d = now - last
        if d > p.maxNet then p.maxNet = d end
        if d > seg then seg, segAt = d, p.at end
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
    if tEnd - last > seg then seg, segAt = tEnd - last, p.at end
    local spent = tEnd > t0 and tEnd - t0 or 0
    p.ms, p.ticks = p.ms + spent, p.ticks + 1
    local frame = spent
    if p.ticks == 1 then frame = frame + p.lead end   -- 開輪（含補跑上一輪）與第一批在同一個 tick
    if frame > p.maxTick then p.maxTick = frame end
    if not all and frame > worstTick then
        worstTick = frame
        if frame >= SLOW_MS then
            local a, first = segAt or { "?", "?", "?" }, p.ticks == 1
            print(string.format("%s slow tick %d ms: pass %d tick %d, spent %d ms, lead %d ms (flush %d ms), longest segment %d ms at %s,%s,%s",
                PREFIX, frame, passes + 1, p.ticks, spent, first and p.lead or 0, first and p.flushMs or 0, seg,
                tostring(a[1]), tostring(a[2]), tostring(a[3])))
        end
    end
    for k, v in pairs(before) do
        if type(v) == "number" and type(p.st[k]) == "number" then p.stat[k] = p.stat[k] + (p.st[k] - v) end
    end
    if p.i > #p.q then finish(p) end
end

local function onTick() run(false) end   -- OnTick 會帶 tick 數，不能直接註冊 run

local function begin()
    local t0 = getTimestampMs()
    local flushMs = 0
    if pass then
        pass.flushed = #pass.q - pass.i + 1
        run(true)
        local t1 = getTimestampMs()
        flushMs = t1 > t0 and t1 - t0 or 0   -- 補跑上一輪：算進新一輪的 lead，slow tick 行另外拆開印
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
            ms = ms0 or 0, lead = now > t0 and now - t0 or 0, ticks = 0, maxTick = 0, maxNet = 0, errors = 0, flushed = 0,
            flushMs = flushMs, pre = {}, redo = {}, scans = 0, hooked = 0, used = 0, dropped = 0, maxSlice = 0 }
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
    local bump = { "controlDevice", "controlDeviceGroup", "updateGenerator", "removePowerCoverage" }
    local shaped = type(cls.updateDrain) == "function" and type(cls.shouldDrain) == "function"
        and type(cls.getIsoObject) == "function" and type(coroutine) == "table" and type(coroutine.create) == "function"
    for _, k in ipairs(bump) do shaped = shaped and type(cls[k]) == "function" end
    if shaped then
        upDrain, cls.updateDrain = cls.updateDrain, drainHook
        for _, k in ipairs(bump) do cls[k] = bumping(cls[k]) end
    else
        disable("unexpected PowerBank shape; see upstream.json recheck")
    end
    Events.OnTick.Add(onTick)
    M.begin, M.upstream, M.onTick = begin, upstream, onTick
    M.pending = function() return pass and #pass.q - pass.i + 1 or 0 end
    M.prescanOff = function() return prescanOff end
    print(PREFIX .. " hourly spread installed (budget " .. BUDGET_MS .. " ms per tick" .. (prescanOff and ")" or ", prescan on)"))
end)
