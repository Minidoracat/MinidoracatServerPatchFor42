-- 離線測試：PSR 整點結算分幀補丁（MSP_PsrHourlySpread）。載入「未修改的」上游 PowerBankSystem_Shared.lua 與
-- PowerBankSystem_Server.lua（本機 Steam 訂閱副本），同一個假世界各跑一次「上游原樣」與「補丁」，比對每次 updateNetwork
-- 收到的成員與參數、每個 bank 一輪結算幾次、R-86 log，並涵蓋輪中改連線／拆 bank、疊輪、預算、錯誤、上游形狀與安裝條件。
--   lua scripts/test_psr_hourly_spread.lua             行為與邊界
--   lua scripts/test_psr_hourly_spread.lua --mutants   另對補丁植入錯誤，確認測試抓得到
-- 分幀情境：updateNetwork 換成 spy（記錄成員座標與參數、模擬備援發電機的每小時判定、推進假時鐘、累加 scanStat），
-- 不比對電量：「電量與上游相同」是由成員、參數、次數相同推得（上游結算時會再讀當下天氣，晚幾秒結算可能不同）。
-- 預掃描情境（P1-P20、回歸 R1-R10）：bank 類別帶上游原樣的 shouldDrain、逐格呼叫全域 getSquare 的假 updateDrain（含手動結構清單的
-- 倒序就地刪與刪後 saveData）與假 controlDevice／controlDeviceGroup／updateGenerator／removePowerCoverage（供電是 bank 共用的世界狀態），updateNetwork 用上游原樣，
-- 逐 bank 比對電量、電網帳單、drain、lastLiveDrain、裝置清單、掃描次數，以及 updateGenerator／saveData 當下讀到的值；
-- 並模擬 Kahlua 的 coroutine／pcall 差異。
-- 引擎模擬：專用伺服器先載入 shared/ 再載入 server/，之後 OnGameBoot（GameServer.java:1536），再 SGlobalObjects.initSystems
-- 觸發 OnSGlobalObjectSystemInit（:827）；每個事件 callback 各自 protectedCall。拆 bank 時 GlobalObject.Reset 清空它的
-- modData（GlobalObject.java:80-82），假世界照做。

local ROOT = "D:/SteamLibrary/steamapps/workshop/content/108600/3725311427/mods/Plysken Solar Revolution/42.1/media/lua/"
local SHARED_PATH = ROOT .. "shared/PSR/PowerBankSystem_Shared.lua"
local SERVER_PATH = ROOT .. "server/PSR/PowerBank/PowerBankSystem_Server.lua"
local OBJECT_PATH = ROOT .. "server/PSR/PowerBank/PowerBankObject_Server.lua"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/PSR/MSP_PsrHourlySpread.lua"

local function readFile(path)
    local fh = io.open(path, "r")
    if not fh then error("找不到檔案（上游需本機已訂閱）：" .. path) end
    local text = fh:read("a")
    fh:close()
    return text
end
local SHARED_SRC, SERVER_SRC = readFile(SHARED_PATH), readFile(SERVER_PATH)

-- ===== 上游前提（特徵文字，找不到就是上游改了形狀，照 upstream.json 的 recheck 重核）=====
local function need(src, text, what)
    if not src:find(text, 1, true) then error("上游前提不成立：" .. what .. "（找不到 " .. text .. "）") end
end
need(SERVER_SRC, "Events.EveryHours.Add(PBSystem.updatePowerbanks)", "initSystem 註冊整點結算時才讀欄位")
need(SERVER_SRC, "Events.EveryTenMinutes.Add(PBSystem.updatePowerbanks)", "ChargeFreq=1 的註冊")
-- updateNetwork 是迴圈裡最後一件事、迴圈後到函式結尾只剩 R-86：延後結算不會讓上游迴圈之後的程式讀到還沒結算的狀態
local LOOP_TAIL = "self:updateNetwork(network, solaroutput)\n        end\n    end\n    PBSystem.reportScanCost(getTimestampMs() - t0, st)"
local function tailOnlyReport(src)
    local _, e = src:find(LOOP_TAIL, 1, true)
    local rest = e and src:sub(e + 1):match("^(.-)\nend\n")
    -- 長註解（--[[ ]]）同一行結束後可以接程式：一律當成形狀變了，要人工重核
    return rest ~= nil and not rest:find("%-%-%[=*%[") and not rest:gsub("%-%-[^\n]*", ""):match("%S")
end
if not tailOnlyReport(SERVER_SRC) then error("上游前提不成立：updatePowerbanks 的迴圈之後不只回報 R-86（找不到 " .. LOOP_TAIL .. " 接函式結尾）") end
do -- 補跑上一輪時暫換 updateConGenerator 的前提：備援發電機以世界小時對 lastHour 去重，bank 經 metatable 查這個類別方法
    local object = readFile(OBJECT_PATH)
    need(object, "local currentHour = math.floor(getGameTime():getWorldAgeHours())", "updateConGenerator 算世界小時")
    need(object, "if self.lastHour == currentHour then return end", "updateConGenerator 同一小時只判一次")
    need(object, "self.lastHour = currentHour", "updateConGenerator 寫回 lastHour")
    need(object, "PowerBank.__index = PowerBank", "類別表是 bank 的 __index")
    need(SERVER_SRC, 'local Powerbank = require "PSR/PowerBank/PowerBankObject_Server"', "system 用 require 回的類別表")
    need(SERVER_SRC, "setmetatable(pb, Powerbank)", "bank 的 metatable 就是類別表")
    need(SERVER_SRC, "member:updateConGenerator(newCharge)\n        member:saveData(true)",
        "updateNetwork 每個成員經實例方法先判備援發電機、帶電網電量，接著 saveData")
end
need(SERVER_SRC, "return PBSystem", "檔尾回傳 PBSystem")
need(readFile(OBJECT_PATH), "PowerBank.scanStat = {", "R-86 計數表")
local LUA_FILES = {}
do
    local listing = io.popen('dir /b /s "' .. ROOT:gsub("/", "\\") .. '*.lua" 2>nul')
    for path in listing:lines() do LUA_FILES[#LUA_FILES + 1] = path end
    listing:close()
end
do -- 全 MOD 只有 updatePowerbanks 一處呼叫 updateNetwork（不然延後的只是其中一條路徑）
    local calls = {}
    for _, path in ipairs(LUA_FILES) do
        local n = 0
        for line in readFile(path):gmatch("[^\n]+") do
            local code = line:gsub("%-%-.*$", "")
            for _ in code:gmatch("[:%.]updateNetwork%(") do n = n + 1 end
            if code:find("function PBSystem:updateNetwork(", 1, true) then n = n - 1 end
        end
        if n > 0 then calls[#calls + 1] = path .. " ×" .. n end
    end
    if #calls ~= 1 or not calls[1]:find("PowerBankSystem_Server.lua ×1", 1, true) then
        error("上游前提不成立：updateNetwork 的呼叫點不只 updatePowerbanks 一處：" .. table.concat(calls, "; "))
    end
end

-- ===== 預掃描的上游前提（補丁把 bank 的 updateDrain 放進 coroutine、暫換全域 getSquare 分 tick；upstream.json recheck (7)-(14)）=====
local OBJECT_SRC = readFile(OBJECT_PATH)
local function code(src) return (src:gsub("%-%-%[(=*)%[.-%]%1%]", ""):gsub("%-%-[^\n]*", "")) end
local function body(src, header)
    local s = src:find(header, 1, true)
    local e = s and src:find("\nend\n", s, true)
    return s and e and src:sub(s, e + 4) or error("上游前提不成立：找不到 " .. header .. " 的函式本體")
end
local SHOULD_DRAIN = body(OBJECT_SRC, "function PowerBank:shouldDrain(isoPb)")
-- (10) 沒有區域 getSquare、也沒人改寫全域 getSquare，全域 getSquare 只能直接呼叫（被當值用：存成別名、當參數傳出、
--      經 _G 或字串取值，就繞過換上的 probe）；obj.getSquare、obj:getSquare 是物件方法，不算。回傳問題或 nil
local function squareProblem(src)
    if src:find("local[%w_, \t]-%f[%w_]getSquare%f[^%w_]") or src:find("local%s+function%s+getSquare%f[^%w_]") then
        return "有區域 getSquare"
    end
    for pre in src:gmatch("(.)getSquare%s*=[^=]") do
        if pre ~= "." and pre ~= ":" then return "有人改寫全域 getSquare" end
    end
    for at, nxt in src:gmatch("()%f[%w_]getSquare%f[^%w_]%s*(.?)") do
        local pre = src:sub(at - 1, at - 1)
        if pre ~= "." and pre ~= ":" and nxt ~= "(" then return "全域 getSquare 被當值用" end
    end
    for nxt in src:gmatch("%f[%w_]_G%s*%.%s*getSquare%f[^%w_]%s*(.?)") do
        if nxt ~= "(" then return "_G.getSquare 被當值用" end
    end
    if src:find("[\"']getSquare[\"']") or src:find("%[=*%[getSquare%]=*%]") then return "以字串取 getSquare" end
end
-- 前提 (14) 的一部分：updateNetwork（去註解後）裡的 updateGenerator 全在扣電迴圈之後，
-- 以迴圈後的 getNetworkBilledDrain(draining) 為界（搬進迴圈裡、接在 updateDrain 後面也算錯）。回 nil＝成立
local function genProblem(net)
    local loopAt = net:find("member:shouldDrain(member:getIsoObject()) then", 1, true)
    local drainAt = net:find(":updateDrain()", 1, true)
    local billedAt = net:find("self:getNetworkBilledDrain(draining)", 1, true)
    local firstGen = net:find(":updateGenerator(", 1, true)
    if not (loopAt and drainAt and billedAt and firstGen and loopAt < drainAt and drainAt < billedAt and billedAt < firstGen) then
        return tostring(loopAt) .. "/" .. tostring(drainAt) .. "/" .. tostring(billedAt) .. "/" .. tostring(firstGen)
    end
end
-- 前提 (12) 的一部分：updateDrain（去註解後）在最後一處寫回 self.drain, self.deviceList 之後，只剩記 lastLiveDrain 那一段。
-- 延後寫入靠的是「暫停時 bank 還沒被寫」：寫回之後再有會經過 getSquare 的呼叫，yield 就落在寫回之後。回 nil＝成立
local function drainTailProblem(fn)
    local _, b = fn:find("self.drain, self.deviceList = self:getDrainBuilding(square, building)", 1, true)
    local s, e = fn:find("self.drain, self.deviceList = self:getDrainVanilla(square)", 1, true)
    if not (b and s and b < s) then return "找不到兩處寫回（建築在前、原版在後）" end
    local function squash(t) return (t:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")) end
    local mid, tail = squash(fn:sub(b + 1, s - 1)), squash(fn:sub(e + 1))
    if mid ~= "else" then return "建築寫回之後：" .. mid end
    if tail ~= "end if (self.drain or 0) > 0 then self.lastLiveDrain = self.drain end end" then return tail end
end
do
    local function bad(what, detail) error("上游前提不成立：" .. what .. "（" .. tostring(detail) .. "）") end
    -- (7) 結算的掃描迴圈先問 shouldDrain(getIsoObject()) 才 updateDrain：預掃描照同一個條件挑 bank
    need(SERVER_SRC, "if member:shouldDrain(member:getIsoObject()) then\n            member:updateDrain()", "(7) 結算先問 shouldDrain 再 updateDrain")
    -- (8) shouldDrain 唯一的寫入是清 switchchanged：預掃描先偷問一次，再放回原值
    local writes = {}
    for w in code(SHOULD_DRAIN):gmatch("self%.([%w_]+)%s*=[^=]") do writes[#writes + 1] = w end
    if #writes ~= 1 or writes[1] ~= "switchchanged" or not SHOULD_DRAIN:find("self.switchchanged = nil", 1, true) then
        bad("(8) shouldDrain 唯一的寫入不再是 self.switchchanged = nil", table.concat(writes, ", "))
    end
    local trees = {}
    for _, path in ipairs(LUA_FILES) do trees[path] = code(readFile(path)) end
    for path, src in pairs(trees) do
        -- (9) updateDrain 只以方法呼叫或判斷存在出現：沒人先存起類別方法而繞過包裝
        local total, ok = 0, 0
        for _ in src:gmatch("%f[%w_]updateDrain%f[^%w_]") do total = total + 1 end
        for _, form in ipairs({ ":updateDrain%(%)", "%.updateDrain then", "%.updateDrain and" }) do
            for _ in src:gmatch(form) do ok = ok + 1 end
        end
        if total ~= ok then bad("(9) updateDrain 出現在方法呼叫以外的寫法", path) end
        local sp = squareProblem(src)
        if sp then bad("(10) " .. sp, path) end
        -- (13) 上游自己沒用 coroutine
        if src:find("coroutine%.") then bad("(13) 上游用了 coroutine", path) end
    end
    for _, loop in ipairs({ "local sq = getSquare(x, y, cz - dz)",
        "PowerBank.scanStat.probed = (PowerBank.scanStat.probed or 0) + 1\n                    local sq = getSquare(x, y, z)",
        "PowerBank.scanStat.probed = (PowerBank.scanStat.probed or 0) + 1\n                local sq = getSquare(x, y, z)",
        "for y = cy - genRange, cy + genRange do\n            local sq = getSquare(x, y, cz)" }) do
        need(OBJECT_SRC, loop, "(10) 四個掃描迴圈仍逐格呼叫全域 getSquare")
    end
    -- (11) 掃描路徑上沒有包住 getSquare 的 pcall（pcall 裡 yield 會失敗）：PowerBankObject_Server 只有這 5 種
    local allowed = { ["pcall(ext.switch, obj, kind, on)"] = true, ["pcall(function() return obj:getSprite() end)"] = true,
        ["pcall(function() return spr:getName() end)"] = true, ["pcall(obj.getPipedFuelAmount, obj)"] = true,
        ["pcall(obj.getDeviceData, obj)"] = true }
    for form in code(OBJECT_SRC):gmatch("pcall%b()") do
        if not allowed[form] then bad("(11) PowerBankObject_Server 多了 pcall", form) end
    end
    if code(readFile(ROOT .. "shared/PSR/PSRStructures.lua")):find("pcall", 1, true) then bad("(11) PSRStructures 多了 pcall", "") end
    if code(body(readFile(ROOT .. "shared/PSR/WorldUtilities.lua"), "function WorldUtil.pruneDeadStructures(")):find("pcall", 1, true) then
        bad("(11) pruneDeadStructures 多了 pcall", "")
    end
    -- (12) updateDrain 掃完才一次寫回 drain 與清單，寫回之後只剩記 lastLiveDrain；中途作廢的掃描不留半套結果
    local dp = drainTailProblem(code(body(OBJECT_SRC, "function PowerBank:updateDrain()")))
    if dp then bad("(12) updateDrain 不是掃完才一次寫回、寫回後只記 lastLiveDrain", dp) end
    need(SERVER_SRC, "local PSR_AUTOCUT_ENABLED = false", "(13) 自動斷電仍關著（開了會在結算外呼叫 updateDrain）")
    -- (14) 掃描照索引倒序刪 PSR_manualStructures 的項目（同一張表、就地刪）：預掃描每片之後記下這張表、下一片前比對；
    --      會改世界的類別方法 controlDevice、controlDeviceGroup、updateGenerator 由補丁包起來讓世代號前進
    local manual = body(OBJECT_SRC, "local function collectManualCells(pb)")
    for _, t in ipairs({ "local list = pb.PSR_manualStructures", "for i = #list, 1, -1 do", "table.remove(list, i)" }) do
        need(manual, t, "(14) collectManualCells 倒序就地刪 PSR_manualStructures")
    end
    local prune = body(readFile(ROOT .. "shared/PSR/WorldUtilities.lua"), "function WorldUtil.pruneDeadStructures(")
    for _, t in ipairs({ "local list = pb and pb.PSR_manualStructures", "for i = #list, 1, -1 do", "table.remove(list, i)" }) do
        need(prune, t, "(14) pruneDeadStructures 倒序就地刪 PSR_manualStructures")
    end
    need(OBJECT_SRC, "function PowerBank:controlDevice(x, y, z, dtype, on, fromTerminal)", "(14) 開關裝置仍是類別方法 controlDevice")
    need(OBJECT_SRC, "function PowerBank:controlDeviceGroup(dtype, on, coords, fromTerminal)", "(14) 成組開關仍是類別方法 controlDeviceGroup")
    need(OBJECT_SRC, "function PowerBank:updateGenerator(", "(14) 供電範圍仍由類別方法 updateGenerator 更新")
    need(OBJECT_SRC, "function PowerBank:removePowerCoverage(", "(14) 收回供電範圍仍是類別方法 removePowerCoverage")
    need(body(SERVER_SRC, "function PBSystem:OnObjectAboutToBeRemoved("), "luaObject:removePowerCoverage()",
        "(14) 拆 bank 時經類別方法 removePowerCoverage 收回供電")
    -- updateNetwork 裡的 updateGenerator 全在扣電迴圈（shouldDrain→updateDrain）之後：結算中它讓世代號前進時，
    -- 這一網的預掃結果已經用完，不會讓同網後面的成員白白重掃
    local gp = genProblem(code(body(SERVER_SRC, "function PBSystem:updateNetwork(")))
    if gp then bad("(14) updateNetwork 裡 updateGenerator 不在扣電迴圈之後", gp) end
end

local pass, fail = 0, 0
local rawPrint, printed = print, {}
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end
function print(...) printed[#printed + 1] = table.concat({ ... }, " ") end
local function count(text)
    local n = 0
    for _, line in ipairs(printed) do if line:find(text, 1, true) then n = n + 1 end end
    return n
end
local function lines(text)
    local out = {}
    for _, line in ipairs(printed) do if line:find(text, 1, true) then out[#out + 1] = line end end
    return table.concat(out, "\n")
end

local MUTATION
local function patchSource()
    local source = readFile(PATCH)
    if MUTATION then
        local s, e = source:find(MUTATION.from, 1, true)
        if not s then error("突變片段不在原始碼中：" .. MUTATION.name) end
        source = source:sub(1, s - 1) .. MUTATION.to .. source:sub(e + 1)
    end
    return source
end

-- ===== Kahlua 的 coroutine／pcall 差異（遊戲 42.22.2 jar 實測，出處 MinidoracatFixesFor42/temp/agy-psr-1129/answer.md (c)-(e)）=====
-- 1. coroutine 裡沒被接住的 error() 或 JavaFunction 丟的例外（Kahlua 的 error 本身是 Java 函式）：resume 照回 false、它的下一行照跑，
--    但包住這次 resume 的最內層 pcall 不返回，由再外一層 pcall 回 false, "call stack depth changed"。
--    純 Lua VM 錯誤（nil 索引、比較 nil 等，訊息含 "attempt to "）照常回 false, msg。
--    經 LuaJavaClassExposer 暴露的 Java 方法（ArrayList.get、IsoObject 的方法等）不在此列：MethodCaller.call 接住例外、
--    記 log、不推回傳值，Lua 端拿到 0 個值照常往下跑；主執行緒與 coroutine 一樣（遊戲 jar 實測，
--    temp/agy-psr-1129/kahlua/KahluaPsrTailTest.java），所以上游同步掃描與預掃描結果相同，不必也無法偵測。
-- 2. coroutine 裡在 pcall 內 yield：該 pcall 回 false, "Can not yield outside of a coroutine"（Lua 5.4 本來可以）。
-- 3. pcall(coroutine.resume, co) 讓執行緒永久壞掉：記下來，斷言補丁從不這樣寫。
-- 4. resume 已結束的 coroutine 會丟錯。
-- 5. 防禦用、實機沒見過的形狀：resume 回 true、coroutine 已 dead、upDrain 沒跑完。用 SILENT 哨兵模擬，
--    確保補丁看「最後一行有沒有跑到」而不只看 resume 的回傳。
-- 已知沒模擬：tail call（return pcall(...)、return coroutine.resume(...)）在 Kahlua 的行為，見 answer.md (c)。
local rawPcall, rawCo = pcall, coroutine
local depth, poison, threadBroken, resumeBoom, resumes = {}, nil, false, false, 0
local SILENT = setmetatable({}, { __tostring = function() return "silent death" end })
function pcall(f, ...)
    if f == coroutine.resume then threadBroken = true end
    local th = rawCo.running()
    local d = (depth[th] or 0) + 1
    depth[th] = d
    local r = table.pack(rawPcall(f, ...))
    depth[th] = d - 1
    if poison and poison.th == th and poison.d == d then
        poison = nil
        error("error - call stack depth changed.", 0)
    end
    return table.unpack(r, 1, r.n)
end
local function kresume(co, ...)
    resumes = resumes + 1
    if resumeBoom then resumeBoom = false; error("java.lang.RuntimeException: resume", 0) end   -- 測試掛鉤：resume 本身丟錯
    if rawCo.status(co) == "dead" then error("cannot resume dead coroutine", 0) end
    local r = table.pack(rawCo.resume(co, ...))
    if not r[1] and r[2] == SILENT then return true end   -- 第 5 條
    if not r[1] and not tostring(r[2]):find("attempt to ", 1, true) then
        local th = rawCo.running()
        poison = { th = th, d = depth[th] or 0 }
    end
    return table.unpack(r, 1, r.n)
end
local function kyield(...)
    if (depth[rawCo.running()] or 0) > 0 then error("Can not yield outside of a coroutine", 0) end
    return rawCo.yield(...)
end
coroutine = setmetatable({ resume = kresume, yield = kyield }, { __index = rawCo })
do -- 模擬本身照 answer.md 的實測
    local co = coroutine.create(function() coroutine.yield(); error("boom") end)
    coroutine.resume(co)
    local after, outer = nil, "unset"
    local okOuter, msg = pcall(function() pcall(function() after = coroutine.resume(co) end); outer = "returned" end)
    local co2 = coroutine.create(function() return pcall(coroutine.yield) end)
    local _, ok2, msg2 = coroutine.resume(co2)
    local co3 = coroutine.create(function() local t; return t.x end)
    local okOuter3 = pcall(function() pcall(function() return coroutine.resume(co3) end); outer = "vm" end)
    check("Kahlua 模擬：Java 錯誤時 resume 下一行照跑、最內層 pcall 不返回、外層回 call stack depth changed；pcall 裡 yield 失敗；VM 錯誤照常",
        after == false and outer == "vm" and okOuter == false and msg == "error - call stack depth changed." and okOuter3
        and ok2 == false and msg2 == "Can not yield outside of a coroutine" and not threadBroken)
end

-- ===== 假引擎 =====
local clock, tickNo, fireErrors, climate, jsys, modules, sources
local calls, settled, cost, failAt, rewind, gen, genArg, mirror, worldHours, leadCost
local PBS, PB, M
-- 真類別模式（o.real）：bank 有上游的 shouldDrain 與假的 updateDrain（逐格呼叫全域 getSquare、每 8 格 1 ms）
local realMode, devs, downSet, isos, area, scanCount, cellNo, cellsByTick, rewindCell, drainFail, pcallScan, origGetSquare
local cellBase, unpowered, gone, supply, genOn, genLog, saveLog, cellHook, terminal
-- bank 的掃描範圍：預設以 (x*100, y*100) 為角、每列 20 格；cellBase 可讓兩個 bank 掃同一塊
local function cellXY(pb, i)
    local b = cellBase[pb.x .. "," .. pb.y .. "," .. pb.z]
    return (b and b[1] or pb.x * 100) + i % 20, (b and b[2] or pb.y * 100) + i // 20
end

local function newEvent()
    local e = { list = {} }
    e.Add = function(fn) e.list[#e.list + 1] = fn end
    e.Remove = function(fn)
        for i, f in ipairs(e.list) do if f == fn then table.remove(e.list, i) return end end
    end
    return e
end
local function fire(name, ...)
    local list = { table.unpack(Events[name].list) }
    for _, fn in ipairs(list) do
        local ok, err = pcall(fn, ...)
        if not ok then fireErrors[#fireErrors + 1] = name .. ": " .. tostring(err) end
    end
end

local function permissive()
    return setmetatable({}, { __index = function(t, k) local s = permissive(); rawset(t, k, s); return s end,
        __call = function() return permissive() end })
end

local GO = {}
GO.__index = GO
function GO:getModData() return self.md end
function GO:getX() return self.x end
function GO:getY() return self.y end
function GO:getZ() return self.z end
local function newJSystem()
    local s = { objs = {}, md = {} }
    function s:setObjectModDataKeys() end
    function s:getModData() return self.md end
    function s:getObjectCount() return #self.objs end
    function s:getObjectByIndex(i) return self.objs[i + 1] end
    function s:getObjectAt(x, y, z)
        for _, g in ipairs(self.objs) do if g.x == x and g.y == y and g.z == z then return g end end
    end
    function s:newObject(x, y, z)
        local g = setmetatable({ x = x, y = y, z = z, md = {} }, GO)
        self.objs[#self.objs + 1] = g
        return g
    end
    function s:removeObject(g)
        for i, o in ipairs(self.objs) do if o == g then table.remove(self.objs, i) break end end
        for k in pairs(g.md) do g.md[k] = nil end   -- GlobalObject.Reset → modData.wipe()
    end
    return s
end

local function key(pb) return pb.x .. "," .. pb.y .. "," .. pb.z end
local function spy(self, network, ...)
    local keys, c = {}, 0
    for i, m in ipairs(network) do
        keys[i] = key(m)
        settled[keys[i]] = (settled[keys[i]] or 0) + 1
        c = c + (cost[keys[i]] or 7)
        -- 照上游 updateNetwork 每個成員的順序：先判備援發電機（帶電網電量），再 saveData
        if m.updateConGenerator then m:updateConGenerator("net:" .. keys[1]) end
        m:saveData()
    end
    local args = table.pack(...)
    calls[#calls + 1] = { keys = table.concat(keys, " "), argc = args.n, solar = args[1], extra = args[2], tick = tickNo }
    local st = PB.scanStat
    st.probed, st.cells, st.objs = st.probed + 100 * #network, st.cells + 10 * #network, st.objs + 7 * #network
    clock = clock + c
    if rewind[keys[1]] then clock = clock - rewind[keys[1]] end
    if failAt[keys[1]] then error("boom at " .. keys[1]) end
end

-- o.patch："before"（預設）／"after"／"twice"／"none"；o.mods；o.server；o.slim；o.chargeFreq；o.transform；o.instanceFirst；
-- o.real：類別帶上游 shouldDrain 與假 updateDrain／controlDevice，updateNetwork 用上游原樣（外包一層記錄）；
-- o.lack：真類別但少一個方法（形狀檢查）；o.spy：真類別但 updateNetwork 仍是 spy
local function boot(o)
    o = o or {}
    printed, fireErrors, calls, settled, cost, failAt, rewind, gen, genArg, mirror = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}
    clock, tickNo, worldHours, leadCost = 1000000, 0, 100.5, 0
    getGameTime = function() return { getWorldAgeHours = function() return worldHours end } end
    climate = { cloud = 0.2, light = 0.9, fog = 0.1, temp = 20 }
    MSP_PsrHourlySpread, jsys = nil, nil
    Events = setmetatable({}, { __index = function(t, k) local e = newEvent(); rawset(t, k, e); return e end })
    SandboxVars = { PSR = { ChargeFreq = o.chargeFreq or 2 },
        MinidoracatServerPatchFor42 = { SlimPsrHourly = o.slim ~= false } }
    isServer = function() return o.server ~= false end
    isClient = function() return o.server == false end
    local mods = o.mods or { "PSR", "MinidoracatServerPatchFor42" }
    getActivatedMods = function()
        return { contains = function(_, id) for _, m in ipairs(mods) do if m == id then return true end end return false end }
    end
    getDebug = function() return false end
    getTimestampMs = function() return clock end
    getClimateManager = function()
        return { getCloudIntensity = function() clock = clock + leadCost; return climate.cloud end, getDayLightStrength = function() return climate.light end,
            getFogIntensity = function() return climate.fog end, getTemperature = function() return climate.temp end }
    end
    realMode = o.real
    devs, downSet, isos, area, scanCount, cellsByTick, rewindCell, drainFail, pcallScan = {}, {}, {}, {}, {}, {}, {}, {}, {}
    cellBase, unpowered, gone, supply, genOn, genLog, saveLog, cellHook, terminal = {}, {}, {}, {}, {}, {}, {}, {}, {}
    cellNo, poison, threadBroken, resumeBoom = 0, nil, false, false
    local building = {}
    getSquare = function(x, y, z)
        if not downSet[x .. "," .. y .. "," .. z] then return { x = x, y = y, z = z, getBuilding = function() return building end } end
    end
    origGetSquare = getSquare
    getWorld = function() return { isHydroPowerOn = function() return false end } end
    sendServerCommand = function() end
    unpack = table.unpack
    SGlobalObjects = { registerSystem = function() jsys = newJSystem(); return jsys end }
    modules = {}
    sources = {
        -- PSR/Utilities 頂層只被拿來建物件、存常數（delayedProcess:new 等）；結算路徑用不到，給什麼都接得住的空殼
        ["PSR/Utilities"] = function()
            local u = permissive()
            rawset(u, "PERSISTENT_OFF", { fridge = true })   -- restoreColdDevices 只重開這幾類
            -- 6.11.1 起 updateNetwork 每網加總 PSR.Producers.outputAt（Utilities.lua:96）：載真檔，沒外掛註冊時回 0
            rawset(u, "Producers", assert(load(readFile(ROOT .. "shared/PSR/Producers.lua"), "@" .. ROOT .. "shared/PSR/Producers.lua"))())
            return u
        end,
        ["PSR/PowerBank/PowerBankObject_Server"] = function()
            local P = { scanStat = { cells = 0, objs = 0, banks = 0, probed = 0 } }
            P.__index = P
            -- 照上游 PowerBank:updateConGenerator（:2209-2262）：每個 bank 都接了備援發電機，同一個世界小時只判一次；
            -- 判的依據是電網電量（networkCharge），記下來看補跑時有沒有原樣傳到
            if o.noConGen ~= "method" then function P:updateConGenerator(networkCharge)
                local hour = math.floor(getGameTime():getWorldAgeHours())
                if self.lastHour == hour then return end
                gen[key(self)] = (gen[key(self)] or 0) + 1
                genArg[key(self)] = networkCharge
                self.lastHour = hour
            end end
            -- 照上游 saveData：把 Lua bank 的欄位抄到 IsoObject 的 modData 並傳給客戶端；這裡記 lastHour，
            -- 真類別模式另記下當下的 drain／lastLiveDrain（R1 比對寫進鏡像的值）
            function P:saveData()
                mirror[key(self)] = self.lastHour
                if o.real then saveLog[#saveLog + 1] = key(self) .. " " .. tostring(self.drain) .. " " .. tostring(self.lastLiveDrain) end
            end
            if o.real then
                -- 上游原樣的 shouldDrain：執行期從本機 Steam 副本載入（上游 All rights reserved，不抄進 repo）
                assert(load("local PowerBank = ...\n" .. SHOULD_DRAIN, "@" .. OBJECT_PATH))(P)
                P.fuelToSolarRate = 800
                function P:getSquare() return getSquare(self.x, self.y, self.z) end   -- 同上游 :28，tail call
                function P:getIsoObject() return self:getSquare() and isos[key(self)] or nil end
                function P:calculateBatteryStats() end
                function P:updateSprite() end
                function P:updateBatteries() end
                -- 照上游 ActivatePowerbank（先 updateDrain 再 updateGenerator）：發電機上線後，掃描範圍才有電；
                -- genOn 是世界狀態（supply 指定只靠某個 bank 供電的格子），unpowered 是只對這個 bank 生效的舊模型
                function P:updateGenerator()
                    genLog[#genLog + 1] = key(self) .. " " .. tostring(self.drain)
                    unpowered[key(self)], genOn[key(self)] = nil, true
                end
                -- 照上游 OnObjectAboutToBeRemoved（PowerBankSystem_Server.lua:306）：拆掉還在供電的 bank 時先收回供電範圍，不經 updateGenerator
                function P:removePowerCoverage() genOn[key(self)] = nil end
                local function setDev(x, y, z, on)
                    local d = getSquare(x, y, z) and devs[x .. "," .. y .. "," .. z]
                    if d then d.active = on end
                end
                function P:controlDevice(x, y, z, _, on, fromTerminal)
                    terminal[#terminal + 1] = tostring(fromTerminal)
                    setDev(x, y, z, on)
                end
                -- 照上游 controlDeviceGroup：有座標就逐格開關，沒有就自己掃一次（getDrainBuilding）挑同類的
                function P:controlDeviceGroup(dtype, on, coords, fromTerminal)
                    terminal[#terminal + 1] = tostring(fromTerminal)
                    if not coords then
                        local _, dl = self:getDrainBuilding(self:getSquare())
                        coords = {}
                        for _, d in ipairs(dl or {}) do if d.dtype == dtype then coords[#coords + 1] = d end end
                    end
                    for _, c in ipairs(coords) do setDev(c.x, c.y, c.z, on) end
                end
                local function visit(k, x, y, z)   -- 一格：推進假時鐘、呼叫全域 getSquare
                    cellNo = cellNo + 1
                    if cellNo % 8 == 0 then clock = clock + 1 end
                    P.scanStat.cells, P.scanStat.probed = P.scanStat.cells + 1, P.scanStat.probed + 1
                    cellsByTick[tickNo] = (cellsByTick[tickNo] or 0) + 1
                    if pcallScan[k] then   -- 上游哪天把 getSquare 包進 pcall：yield 會失敗
                        local ok, r = pcall(function() return getSquare(x, y, z) end)
                        return ok and r or nil
                    end
                    return getSquare(x, y, z)
                end
                -- 照上游 getDrainBuilding：先倒序解析手動結構清單（collectManualCells，結構已拆就照索引 table.remove），
                -- 再逐格掃範圍；回傳 drain 與清單，只計 active and powered
                function P:getDrainBuilding()
                    local k = key(self)
                    local list, total, powered = {}, 0, not unpowered[k]
                    local function add(x, y, z, d)
                        local by = supply[x .. "," .. y .. "," .. z]
                        local pw = powered and (by == nil or genOn[by] == true)
                        list[#list + 1] = { x = x, y = y, z = z, dtype = d.dtype, rate = d.rate, active = d.active, powered = pw }
                        if d.active and pw then total = total + d.rate end
                    end
                    local man, removed = self.PSR_manualStructures, 0
                    for i = #(man or {}), 1, -1 do
                        local a = man[i]
                        for c = 1, 100 do visit(k, a.x + c, a.y, a.z) end   -- resolveSquares 逐格讀
                        local ak = a.x .. "," .. a.y .. "," .. a.z
                        if gone[ak] then table.remove(man, i); removed = removed + 1 elseif devs[ak] then add(a.x, a.y, a.z, devs[ak]) end
                    end
                    -- 照上游 collectManualCells（:1261-1267）／pruneDeadStructures：刪過就在掃描途中 saveData(true)，
                    -- 寫進鏡像的是 bank 當下（還沒寫回）的 drain／lastLiveDrain
                    if removed > 0 then self:saveData(true) end
                    for i = 0, (area[k] or 64) - 1 do
                        local x, y = cellXY(self, i)
                        if rewindCell[k] == i then clock = clock - 100000 end
                        local bad = drainFail[k]
                        if bad and bad.at == i then   -- 只丟一次
                            drainFail[k] = nil
                            if bad.kind == "vm" then local t; t = t.boom
                            elseif bad.kind == "silent" then error(SILENT)
                            else error("java.lang.IllegalStateException at " .. k) end
                        end
                        local h = cellHook[k]   -- 同一個 tick 內、這個 bank 掃到第 h.at 格時世界被改（只觸發一次）
                        if h and h.at == i then cellHook[k] = nil; h.fn() end
                        local sq = visit(k, x, y, self.z)
                        local d = sq and devs[x .. "," .. y .. "," .. self.z]
                        if d then add(x, y, self.z, d) end
                    end
                    return total * self.fuelToSolarRate, list
                end
                P.getDrainVanilla = P.getDrainBuilding
                -- 照上游 updateDrain 的形狀：bank 那格沒載入就早退；掃完才一次寫回；drain > 0 才記 lastLiveDrain
                function P:updateDrain()
                    local sq = self:getSquare()
                    if not sq then return end
                    local k = key(self)
                    scanCount[k] = (scanCount[k] or 0) + 1
                    self.drain, self.deviceList = self:getDrainBuilding(sq)
                    if (self.drain or 0) > 0 then self.lastLiveDrain = self.drain end
                end
                if o.lack then P[o.lack] = nil end
            end
            return P
        end,
        ["PSR/PowerBankSystem_Shared"] = function() return assert(load(SHARED_SRC, "@" .. SHARED_PATH))() end,
        ["PSR/PowerBank/PowerBankSystem_Server"] = function()
            local src = o.transform and o.transform(SERVER_SRC) or SERVER_SRC
            return assert(load(src, "@" .. SERVER_PATH))()
        end,
    }
    require = function(name)
        if modules[name] == nil then
            local f = sources[name] or error("unexpected require " .. name)
            local r = f()
            modules[name] = r == nil and false or r
        end
        return modules[name] or nil
    end
    local hasPsr = false
    for _, m in ipairs(mods) do if m == "PSR" or m == "\\PSR" then hasPsr = true end end
    local function loadPatch() assert(load(patchSource(), "@" .. PATCH))() end
    if o.patch ~= "none" and o.patch ~= "after" then loadPatch() end
    if o.patch == "twice" then loadPatch() end
    if hasPsr then require "PSR/PowerBank/PowerBankSystem_Server" end
    if o.patch == "after" then loadPatch() end
    if o.instanceFirst then fire("OnSGlobalObjectSystemInit") end
    fire("OnGameBoot")
    if not o.instanceFirst then fire("OnSGlobalObjectSystemInit") end
    -- 上游不回傳 PBSystem 的情境：從 initSystem 寫進 PSR 的 instance 取它的 metatable
    local util = modules["PSR/Utilities"]
    local instance = util and rawget(util, "PBSystem_Server")
    PBS = modules["PSR/PowerBank/PowerBankSystem_Server"] or (instance and getmetatable(instance)) or nil
    PB = modules["PSR/PowerBank/PowerBankObject_Server"] or nil
    M = MSP_PsrHourlySpread
    if PBS and o.real and not o.spy then
        local upstreamNetwork = PBS.updateNetwork
        PBS.updateNetwork = function(self, network, ...)
            local keys = {}
            for i, m in ipairs(network) do
                keys[i] = key(m)
                settled[keys[i]] = (settled[keys[i]] or 0) + 1
            end
            calls[#calls + 1] = { keys = table.concat(keys, " "), tick = tickNo }
            if failAt[keys[1]] then error("boom at " .. keys[1]) end
            return upstreamNetwork(self, network, ...)
        end
    elseif PBS then
        PBS.updateNetwork = spy
        PBS.MSP_testDirect = spy
    end
end

local function inst() return PBS.instance end
local function newIso(md)
    return { md = md or { PSR_coldRestore172 = true }, getModData = function(s) return s.md end, getContainer = function() return {} end }
end
local function place(x, y, z)
    local pb = inst():wrapGlobalObject(jsys:newObject(x, y, z))
    pb.on, pb.PSR_linkedBanks = true, {}
    if realMode then
        pb.activated, pb.charge, pb.maxcapacity, pb.npanels = true, 500, 1000, 2
        isos[key(pb)] = newIso()
    end
    return pb
end
local function at(x, y, z) return inst():getLuaObjectAt(x, y, z) end
local function link(a, b)
    table.insert(a.PSR_linkedBanks, { x = b.x, y = b.y, z = b.z })
    table.insert(b.PSR_linkedBanks, { x = a.x, y = a.y, z = a.z })
end
local function unlinkOne(a, b)
    for i, l in ipairs(a.PSR_linkedBanks) do
        if l.x == b.x and l.y == b.y and l.z == b.z then table.remove(a.PSR_linkedBanks, i) return end
    end
end
local function unlink(a, b) unlinkOne(a, b); unlinkOne(b, a) end
-- 照上游 OnObjectAboutToBeRemoved：先清鄰居指向它的連線，再 removeObject（modData 被清空）
local function remove(pb)
    for _, l in ipairs(pb.PSR_linkedBanks or {}) do
        local other = at(l.x, l.y, l.z)
        if other then unlinkOne(other, pb) end
    end
    jsys:removeObject(jsys:getObjectAt(pb.x, pb.y, pb.z))
end

-- 世界：網1 A-B、網2 C、網3 D-E、網4 G（z=1）；system 的物件順序就是上游迴圈順序
local function world()
    local A, B, C = place(10, 10, 0), place(11, 10, 0), place(20, 20, 0)
    local D, E, G = place(30, 30, 0), place(31, 30, 0), place(40, 40, 1)
    link(A, B)
    link(D, E)
    return { A = A, B = B, C = C, D = D, E = E, G = G }
end
local function seq()
    local out = {}
    for _, c in ipairs(calls) do out[#out + 1] = c.keys .. "|" .. c.argc .. "|" .. tostring(c.solar) end
    return table.concat(out, ";")
end
local function perTick()
    local n, out = {}, {}
    for _, c in ipairs(calls) do n[c.tick] = (n[c.tick] or 0) + 1 end
    for t = 1, tickNo do out[#out + 1] = n[t] or 0 end
    return table.concat(out, ",")
end
local function ticks(n) for _ = 1, n do tickNo = tickNo + 1; fire("OnTick", tickNo) end end
local function drain()
    local guard = 0
    repeat ticks(1); guard = guard + 1 until (M and M.pending() == 0) or guard > 200
end
local function settledIs(expect)
    for k, v in pairs(expect) do if (settled[k] or 0) ~= v then return false end end
    return true
end
local ALL1 = { ["10,10,0"] = 1, ["11,10,0"] = 1, ["20,20,0"] = 1, ["30,30,0"] = 1, ["31,30,0"] = 1, ["40,40,1"] = 1 }
local function times(n)
    local t = {}
    for k in pairs(ALL1) do t[k] = n end
    return t
end

-- ===== 預掃描（真類別模式）=====
-- 每 every 格一盞燈（偶數格開著）；base 給了就和別的 bank 掃同一塊
local function cellKey(pb, i)
    local x, y = cellXY(pb, i)
    return x .. "," .. y .. "," .. pb.z
end
local function bank(x, y, z, cells, every, base)
    cellBase[x .. "," .. y .. "," .. z] = base
    local pb = place(x, y, z)
    area[key(pb)] = cells
    for i = 0, cells - 1, every or 5 do devs[cellKey(pb, i)] = { dtype = "lamp", rate = 0.01, active = i % 2 == 0 } end
    return pb
end
local function setDown(pb, down)   -- bank 那格與整個掃描範圍卸載／載回
    downSet[key(pb)] = down or nil
    for i = 0, (area[key(pb)] or 64) - 1 do downSet[cellKey(pb, i)] = down or nil end
end
local function listOf(pb)
    local out = {}
    for _, d in ipairs(pb.deviceList or {}) do out[#out + 1] = d.x .. "," .. d.y .. (d.active and "+" or "-") .. (d.powered and "" or "~") end
    return table.concat(out, " ")
end
local function state(noScans)   -- 每個 bank 的電量、電網帳單、drain、掃描次數、清單
    local out = {}
    for _, g in ipairs(jsys.objs) do
        local b = g.md
        out[#out + 1] = string.format("%s charge=%.6g net=%s drain=%s live=%s scans=%s man=%d [%s]", key(b), b.charge, tostring(b.PSR_netDrain),
            tostring(b.drain), tostring(b.lastLiveDrain), noScans and "-" or tostring(scanCount[key(b)] or 0), #(b.PSR_manualStructures or {}), listOf(b))
    end
    return table.concat(out, "\n")
end
local function lineOf(s, k)
    for l in s:gmatch("[^\n]+") do if l:sub(1, #k + 1) == k .. " " then return l end end
end
-- 網1 A(300 格)-B、C 關機、D 剛關（switchchanged）、E 整塊沒載入、H 要冷遷移（md 沒旗標、冰箱關著）
local function rworld()
    local A, B = bank(10, 10, 0, 300), bank(11, 10, 0, 64)
    link(A, B)
    local C = bank(20, 20, 0, 64)
    C.on = false
    local D = bank(30, 30, 0, 64)
    D.on, D.switchchanged = false, true
    local E = bank(40, 40, 1, 64)
    setDown(E, true)
    local H = bank(50, 50, 0, 64)
    isos[key(H)].md.PSR_coldRestore172 = nil
    devs[cellKey(H, 1)] = { dtype = "fridge", rate = 0.02, active = false }
    return { A = A, B = B, C = C, D = D, E = E, H = H }
end
local function upstreamRun(build, rounds, between)
    boot({ patch = "none", real = true })
    local w = build()
    local out = {}
    for r = 1, rounds do
        if r > 1 and between then between(w) end
        fire("EveryHours")
        out[r] = state()
    end
    return out, lines("R-86"), w
end
local function clean()
    return getSquare == origGetSquare and not threadBroken and #fireErrors == 0 and count("prescan NOT active") == 0
        and count("prescan failed") == 0
end
-- updateGenerator 當下讀到的 drain、saveData 寫進鏡像的 drain／lastLiveDrain（依呼叫順序）
local function logs() return table.concat(genLog, ";") .. "|" .. table.concat(saveLog, ";") end

local function prescanSuite()
    -- P1. 上游原樣兩輪（中間關掉 A 的第一盞燈）vs 補丁
    local lampOff = function(w) devs[cellKey(w.A, 0)].active = false end
    local base, baseR86, bw = upstreamRun(rworld, 2, lampOff)
    check("真類別上游原樣：兩輪無錯、H 冷遷移掃兩次且冰箱重開、關機與沒載入的不掃", #fireErrors == 0
        and listOf(bw.H):find("5001,5000+", 1, true) and scanCount[key(bw.H)] == 3 and (scanCount[key(bw.C)] or 0) == 0
        and (scanCount[key(bw.E)] or 0) == 0)
    boot({ real = true })
    local w = rworld()
    check("真類別：安裝時預掃描啟用", count("hourly spread installed (budget 20 ms per tick, prescan on)") == 1)
    fire("EveryHours")
    drain()
    local s1, last1 = state(), M.last
    lampOff(w)
    fire("EveryHours")
    drain()
    check("預掃描：兩輪的電量、帳單、drain、清單、掃描次數都與上游原樣相同", s1 == base[1] and state() == base[2])
    check("預掃描：R-86 一字不差", lines("R-86") == baseR86)
    check("預掃描：第 1 輪預掃 A、B、D、H（不掃關機與沒載入的）、全用上、跨多個 tick、每片不超過預算加一個檢查點",
        last1.scans == 4 and last1.used == 4 and last1.dropped == 0 and last1.ticks > 1 and last1.maxSlice <= 28)
    check("預掃描：pass 行帶預掃統計", count("prescans 4 (used 4, dropped 0)") == 1)
    check("預掃描：getSquare 換回、沒有停用或失敗、沒有事件錯誤、M.last 不留 pre 與 redo", clean() and M.last.pre == nil
        and M.last.redo == nil and M.prescanOff() == nil)

    -- P2. M.prescan=false：不預掃，結果同上游
    boot({ real = true })
    w = rworld()
    M.prescan = false
    fire("EveryHours")
    drain()
    s1 = state()
    lampOff(w)
    fire("EveryHours")
    drain()
    check("M.prescan=false：不預掃、結果同上游", M.last.scans == 0 and s1 == base[1] and state() == base[2])

    -- P3. M.budgetMs 也管一片預掃描多長
    boot({ real = true })
    rworld()
    M.budgetMs = 1
    fire("EveryHours")
    drain()
    check("預算 1 ms：每片只走到第一個檢查點（≤ 1＋8 ms）、結果同上游", M.last.maxSlice <= 9 and state() == base[1])

    -- P4. 掃完時已過預算：結算留到下個 tick，只結算一次
    boot({ real = true })
    local F = bank(10, 10, 0, 180)
    fire("EveryHours")
    drain()
    check("掃完已過預算（22 ms）：下個 tick 才結算、只結算一次、不重掃", perTick() == "0,1" and settled[key(F)] == 1
        and scanCount[key(F)] == 1 and clean())

    -- P5. 前一網 updateNetwork 丟錯；Y 預掃到一半時玩家開關 bank（ActivatePowerbank.lua:90-91 先 updateDrain 再
    --     updateGenerator，供電在掃描之後才到）：外部呼叫只作廢預掃，結算照上游重掃、讀到供電後的狀態
    local function yworld()
        local X, Y = bank(60, 60, 0, 64), bank(70, 70, 0, 600)
        unpowered[key(Y)] = true
        return { X = X, Y = Y }
    end
    local function activate(pb) pb:updateDrain(); pb:updateGenerator() end
    boot({ patch = "none", real = true })
    local yw = yworld()
    activate(yw.Y)
    fire("EveryHours")
    local yBase = lineOf(state(true), "70,70,0")
    boot({ real = true })
    yw = yworld()
    local Y = yw.Y
    failAt[key(yw.X)] = true
    fire("EveryHours")
    ticks(1)
    local half = scanCount[key(Y)] == 1 and Y.deviceList == nil
    activate(Y)
    check("預掃描途中外部呼叫：照呼叫上游當場掃（那時還沒供電）", half and scanCount[key(Y)] == 2 and listOf(Y):find("~", 1, true) ~= nil)
    drain()
    check("外部呼叫之後：預掃作廢後重新預掃、讀到供電後的狀態、同上游；前一網丟錯不影響",
        scanCount[key(Y)] == 3 and settled[key(Y)] == 1 and lineOf(state(true), "70,70,0") == yBase and not listOf(Y):find("~", 1, true)
        and M.last.errors == 1 and M.last.used == 1 and M.last.dropped == 1 and M.last.hooked == 1 and getSquare == origGetSquare)

    -- P6. 預掃到一半 bank 卸載（或卸載後重載、期間關了燈）
    for _, reload in ipairs({ false, true }) do
        boot({ real = true })
        local A = bank(10, 10, 0, 600)
        fire("EveryHours")
        drain()
        local before = listOf(A)
        fire("EveryHours")
        ticks(1)
        setDown(A, true)
        if reload then
            devs[cellKey(A, 0)].active = false
            setDown(A, false)
            isos[key(A)] = newIso(isos[key(A)].md)
        end
        drain()
        if reload then
            check("預掃描途中重載：半途的掃描作廢、結算照重載後的狀態", listOf(A):find("1000,1000-", 1, true) == 1
                and M.last.dropped == 1 and settled[key(A)] == 2 and clean())
        else
            check("預掃描途中卸載：半途的掃描作廢、清單留上一輪的", listOf(A) == before and before ~= "" and M.last.dropped == 1
                and settled[key(A)] == 2 and clean())
        end
    end

    -- P7. 上一輪的預掃描沒跑完就到下一個整點：補跑時同一刻掃完，不重掃、不換 getSquare
    local function heavy() return { A = bank(10, 10, 0, 600) } end
    local flushBase, flushR86 = upstreamRun(heavy, 2)
    boot({ real = true })
    local G = heavy().A
    fire("EveryHours")
    ticks(1)
    local r0 = resumes
    fire("EveryHours")
    check("疊輪補跑半途的預掃描：只再 resume 一次就掃完、不重掃、結算一次", resumes - r0 == 1 and scanCount[key(G)] == 1
        and settled[key(G)] == 1 and count("prescan failed") == 0)
    drain()
    check("疊輪補跑：兩輪結果與 R-86 同上游原樣", state() == flushBase[2] and lines("R-86") == flushR86 and clean())

    -- P8. 掃描在 yield 之後丟錯（JavaFunction 例外、VM 錯誤、防禦用的「resume 回 true、coroutine dead、upDrain 沒跑完」）：
    --     印 failed，該網照上游重掃、結算一次，結果同上游
    local failBase = upstreamRun(function() return { K = bank(10, 10, 0, 300) } end, 1)
    local failMsg = { java = "java.lang.IllegalStateException at 10,10,0", vm = "attempt to index a nil value", silent = "scan stopped before finishing" }
    for _, kind in ipairs({ "java", "vm", "silent" }) do
        boot({ real = true })
        local K = bank(10, 10, 0, 300)
        drainFail[key(K)] = { at = 250, kind = kind }
        fire("EveryHours")
        drain()
        check("預掃描丟 " .. kind .. " 錯誤：印 failed（帶真正的訊息）、該網照樣結算一次（重掃）、結果同上游、errors 0、getSquare 換回、不停用",
            count("prescan failed at 10,10,0") == 1 and count("prescan failed at 10,10,0: nil") == 0
            and count(failMsg[kind]) == 1
            and settled[key(K)] == 1 and scanCount[key(K)] == 2 and M.last.errors == 0 and M.last.used == 0
            and M.last.dropped == 1 and getSquare == origGetSquare and count("prescan NOT active") == 0 and #fireErrors == 0
            and state(true) == (failBase[1]:gsub("scans=%d+", "scans=-")))
    end

    -- P9. resume 本身丟錯（換回那一行沒跑到）：保險換回 getSquare 並停用；同一網後面的成員不再預掃
    local function pair()
        local A, B = bank(10, 10, 0, 300), bank(11, 10, 0, 64)
        link(A, B)
        return { A = A, B = B }
    end
    local pairBase = upstreamRun(pair, 1)
    boot({ real = true })
    pair()
    resumeBoom = true
    fire("EveryHours")
    ticks(1)
    local restored = getSquare == origGetSquare
    getSquare = origGetSquare   -- 沒換回時 probe 會包住自己、後面每格無限遞迴；先救回再看結果
    drain()
    check("resume 本身丟錯：getSquare 換回、印 getSquare left swapped 與真正的訊息、同一網後面的不再預掃、結果同上游", restored
        and count("prescan NOT active: getSquare left swapped") == 1 and count("prescan failed at 10,10,0: java.lang.RuntimeException: resume") == 1
        and M.last.scans == 1 and state() == pairBase[1] and #fireErrors == 0)

    -- P10. getSquare 落在上游自己的 pcall 裡（yield 失敗）：這次結果作廢、停用預掃描、照上游重掃
    local function pcallWorld()
        local P = bank(10, 10, 0, 300, 1)
        pcallScan[key(P)] = true
        return { A = P }
    end
    local pcBase = upstreamRun(pcallWorld, 1)
    boot({ real = true })
    pcallWorld()
    fire("EveryHours")
    drain()
    check("pcall 裡 yield 失敗：印 yield failed、停用、電量與清單同上游（多掃的那次不算）", count("prescan failed at 10,10,0: yield failed") == 1
        and count("prescan NOT active: cannot yield from getSquare") == 1 and state(true) == (pcBase[1]:gsub("scans=%d+", "scans=-"))
        and getSquare == origGetSquare and #fireErrors == 0)
    -- P10b. 失敗那片之後、結算之前 bank 卸載（結算時上游 updateDrain 早退）：失敗那次寫回的少一格清單、
    --      drain、lastLiveDrain 都要放回預掃前的值
    local function pcallLive()
        local P = bank(10, 10, 0, 300, 1)
        pcallScan[key(P)] = true
        for i = 0, 299 do devs[cellKey(P, i)].active = true end
        return { A = P }
    end
    local liveBase = upstreamRun(pcallLive, 2, function(lw) setDown(lw.A, true) end)
    boot({ real = true })
    local lw = pcallLive()
    M.prescan = false
    fire("EveryHours")
    drain()
    M.prescan = true
    fire("EveryHours")
    ticks(1)
    local failedFirst = count("prescan failed at 10,10,0: yield failed") == 1 and #calls == 1
    setDown(lw.A, true)
    drain()
    check("預掃失敗後放回原值：卸載後結算，清單、drain、lastLiveDrain、電量同上游", failedFirst
        and state(true) == (liveBase[2]:gsub("scans=%d+", "scans=-")) and #fireErrors == 0)

    -- P11. 預掃描中時鐘倒退：這一片在下一個檢查點收工
    boot({ real = true })
    local R = bank(10, 10, 0, 600)
    rewindCell[key(R)] = 10
    fire("EveryHours")
    ticks(1)
    check("預掃描中時鐘倒退：該 tick 只掃到第一個檢查點", (cellsByTick[1] or 0) < 100 and R.deviceList == nil)
    drain()
    check("時鐘倒退之後：照常掃完、結算一次", settled[key(R)] == 1 and scanCount[key(R)] == 1 and clean())

    -- P15. 手動結構清單：預掃停在解析 A 時，外部直接掃（PowerBankSystem_Shared.lua:182-188，不經 updateDrain）
    --      刪掉已拆的 A；接著跑會照舊索引刪到 B，所以這次預掃要作廢重來
    local function manWorld()
        local Q = bank(10, 10, 0, 64)
        Q.PSR_manualStructures = { { x = 900, y = 900, z = 0 }, { x = 950, y = 950, z = 0 } }   -- 倒序：先解析 B 再解析 A
        devs["950,950,0"] = { dtype = "lamp", rate = 0.01, active = true }
        gone["900,900,0"] = true
        return { Q = Q }
    end
    local function external(pb)
        local _, dl = pb:getDrainBuilding(pb:getSquare())
        pb.deviceList = dl
    end
    boot({ patch = "none", real = true })
    external(manWorld().Q)
    fire("EveryHours")
    local manBase, manLogs = state(true), logs()
    boot({ real = true })
    local Q = manWorld().Q
    fire("EveryHours")
    ticks(1)
    local paused = Q.deviceList == nil and #Q.PSR_manualStructures == 2 and (cellsByTick[1] or 0) > 101 and cellsByTick[1] <= 201
    external(Q)
    drain()
    check("手動結構清單被別處改過：預掃作廢重來、B 還在、結果同上游", paused and #Q.PSR_manualStructures == 1
        and Q.PSR_manualStructures[1].x == 950 and state(true) == manBase and logs() == manLogs and M.last.dropped == 1 and clean())

    -- P15b. 預掃第二片途中照上游刪掉已拆的手動結構並 saveData(true)（collectManualCells／pruneDeadStructures）：
    --       寫進鏡像的 drain／lastLiveDrain 是 bank 上一輪的值，同上游同步掃描時寫的
    local function manSave()
        local S = bank(10, 10, 0, 64)
        S.PSR_manualStructures = { { x = 900, y = 900, z = 0 }, { x = 920, y = 920, z = 0 }, { x = 950, y = 950, z = 0 } }
        devs["920,920,0"] = { dtype = "lamp", rate = 0.02, active = true }
        devs["950,950,0"] = { dtype = "lamp", rate = 0.01, active = true }
        return { S = S }
    end
    local saveBase = upstreamRun(manSave, 2, function() gone["900,900,0"] = true end)
    local saveBaseLogs = logs()
    boot({ real = true })
    local S = manSave().S
    fire("EveryHours")
    drain()
    gone["900,900,0"] = true
    local c0, s0 = #calls, #saveLog
    fire("EveryHours")
    ticks(1)
    local noSaveYet = #saveLog == s0
    ticks(1)
    local midSave = #calls == c0 and #saveLog == s0 + 1 and saveLog[#saveLog]:find("^10,10,0 [%d.]+ [%d.]+$") ~= nil
    drain()
    check("預掃第二片途中刪手動結構並存檔：鏡像寫的是上一輪的 drain／lastLiveDrain、同上游", noSaveYet and midSave
        and #S.PSR_manualStructures == 2 and state() == saveBase[2] and logs() == saveBaseLogs and M.last.used == 1 and clean())

    -- P16. A、B 同網掃同一台冰箱，A 已遷移、B 未遷移：上游 restoreColdDevices 在扣電迴圈前開冰箱（controlDevice），
    --      A 的預掃結果就過期；下一網（C）照樣用預掃結果
    local function coldWorld()
        local A, B = bank(10, 10, 0, 64, 5, { 5000, 5000 }), bank(11, 10, 0, 64, 5, { 5000, 5000 })
        link(A, B)
        isos[key(B)].md.PSR_coldRestore172 = nil
        devs["5001,5000,0"] = { dtype = "fridge", rate = 0.02, active = false }
        return { A = A, B = B, C = bank(20, 20, 0, 64) }
    end
    local coldBase = upstreamRun(coldWorld, 1)
    boot({ real = true })
    local cw = coldWorld()
    fire("EveryHours")
    drain()
    check("結算中開冰箱：同網後面的成員照上游重掃、帳單與電量同上游、下一網照用預掃", state(true) == (coldBase[1]:gsub("scans=%d+", "scans=-"))
        and listOf(cw.A):find("5001,5000+", 1, true) and M.last.used == 2 and clean())
    -- P16b. 冷遷移旗標沒設、但沒有關著的冰箱（restoreColdDevices 呼叫 updateDrain、沒開任何裝置、世代號不變）：
    --       預掃只代替第一次，扣電迴圈那次照上游重掃；掃描次數同上游
    local function flagOnly()
        local A = bank(10, 10, 0, 64)
        isos[key(A)].md.PSR_coldRestore172 = nil
        return { A = A }
    end
    local flagBase = upstreamRun(flagOnly, 1)
    boot({ real = true })
    flagOnly()
    fire("EveryHours")
    drain()
    check("冷遷移只呼叫 updateDrain、不開裝置：預掃只代替第一次、掃描次數同上游、經過包裝 2 次", state() == flagBase[1]
        and M.last.used == 1 and M.last.hooked == 2 and clean())

    -- P17. 預掃描途中（A 已掃完、B 還在掃）PSR 電腦關掉 A 範圍的燈：epoch 前進，本輪的預掃全部作廢、重新預掃
    local function ctlWorld()
        local A, B = bank(10, 10, 0, 64), bank(11, 10, 0, 600)
        link(A, B)
        return { A = A, B = B }
    end
    local function lamp0Off(pb) pb:controlDevice(1000, 1000, 0, "lamp", false) end
    boot({ patch = "none", real = true })
    lamp0Off(ctlWorld().A)
    fire("EveryHours")
    local ctlBase = state(true)
    boot({ real = true })
    local tw = ctlWorld()
    fire("EveryHours")
    ticks(1)
    -- A 掃完、B 掃到一半；預掃結果只存在 job 裡，bank 上一個欄位都沒寫
    local midway = scanCount[key(tw.A)] == 1 and scanCount[key(tw.B)] == 1 and #calls == 0 and tw.A.deviceList == nil and tw.A.drain == nil
    lamp0Off(tw.A)
    drain()
    check("結算外開關裝置：預掃全部作廢、重新預掃、同上游", midway and state(true) == ctlBase and M.last.used == 2
        and M.last.dropped == 2 and clean())

    -- P18. A 已掃完、等 B 時 A 那格重載（期間關燈）：下個 tick 的 prescan 比 IsoObject、A 重新預掃；或卸載到結算時：結算不用 A 的預掃結果
    boot({ patch = "none", real = true })
    local rw = ctlWorld()
    setDown(rw.A, true)
    devs["1000,1000,0"].active = false
    setDown(rw.A, false)
    isos[key(rw.A)] = newIso(isos[key(rw.A)].md)
    fire("EveryHours")
    local reloadBase = state(true)
    boot({ real = true })
    rw = ctlWorld()
    fire("EveryHours")
    ticks(1)
    midway = scanCount[key(rw.A)] == 1 and scanCount[key(rw.B)] == 1 and #calls == 0 and rw.A.deviceList == nil
    setDown(rw.A, true)
    devs["1000,1000,0"].active = false
    setDown(rw.A, false)
    isos[key(rw.A)] = newIso(isos[key(rw.A)].md)
    drain()
    check("掃完等其他成員時重載：A 重新預掃（B 照用預掃）、同上游", midway and state(true) == reloadBase and M.last.used == 2
        and M.last.dropped == 1 and scanCount[key(rw.A)] == 2 and clean())
    -- 預掃描的結果只存在 job 裡、從不寫進 bank：結算不用它、上游也不再寫時，bank 留上一輪的值。
    -- 卸載到結算時（上游 updateDrain 早退）；卸載前還可能有 PSR 電腦開關裝置、外部呼叫 updateDrain（都讓 epoch 前進）；
    -- 或結算時 shouldDrain 已變成假（上游扣電迴圈略過）
    local staleCases = {
        { "掃完等其他成員時卸載", function(A) setDown(A, true) end },
        { "掃完後 PSR 電腦開關裝置、接著卸載", function(A) A:controlDevice(1010, 1000, 0, "lamp", false); setDown(A, true) end },
        { "掃完後卸載、外部呼叫 updateDrain（早退）", function(A) setDown(A, true); A:updateDrain() end },
        { "掃完後關掉 bank（結算時 shouldDrain 已假）", function(A) A.on = false end },
    }
    for _, case in ipairs(staleCases) do
        local downBase = upstreamRun(ctlWorld, 2, function(dw) devs["1000,1000,0"].active = false; case[2](dw.A) end)
        boot({ real = true })
        rw = ctlWorld()
        fire("EveryHours")
        drain()
        devs["1000,1000,0"].active = false
        local c0 = #calls
        fire("EveryHours")
        ticks(1)
        midway = listOf(rw.A):find("1000,1000+", 1, true) == 1 and scanCount[key(rw.A)] == 2 and scanCount[key(rw.B)] == 2 and #calls == c0
        case[2](rw.A)
        drain()
        check(case[1] .. "：bank 上沒留預掃的值、清單留上一輪的、同上游", midway
            and state(true) == (downBase[2]:gsub("scans=%d+", "scans=-")) and clean())
    end

    -- P19. 掃完但結算排到下個 tick 時關掉 M.prescan：結算照上游重掃
    boot({ real = true })
    local F2 = bank(10, 10, 0, 180)
    fire("EveryHours")
    ticks(1)
    local waiting = #calls == 0 and scanCount[key(F2)] == 1 and F2.deviceList == nil
    M.prescan = false
    devs["1000,1000,0"].active = false
    drain()
    check("已掃完時關掉預掃描：結算照上游重掃、讀到之後的變化", waiting and scanCount[key(F2)] == 2 and M.last.used == 0
        and listOf(F2):find("1000,1000-", 1, true) == 1)

    -- P20. 三個預掃都失敗、結算時照上游同步掃成功：包裝有被經過（hooked 3、used 0），連續 3 輪都這樣也不停用
    boot({ real = true })
    local failing = {}
    for i = 1, 3 do failing[i] = bank(10 * i, 10 * i, 0, 64) end
    local allHooked = true
    for _ = 1, 3 do
        for i = 1, 3 do drainFail[key(failing[i])] = { at = 10, kind = "java" } end
        fire("EveryHours")
        drain()
        allHooked = allHooked and M.last.scans == 3 and M.last.hooked == 3 and M.last.used == 0
    end
    check("預掃連續 3 輪都失敗但結算經過包裝：不停用、hooked 3", allHooked and count("prescan failed") == 9
        and M.prescanOff() == nil and count("prescan NOT active") == 0)
    -- P20b. A 預掃失敗、等 B 時世代號前進：失敗的那份也比世代號，丟掉重新預掃（這次成功、結算採用）；沒變就不一直重掃
    local failBase = upstreamRun(ctlWorld, 1)
    boot({ real = true })
    local fw = ctlWorld()
    drainFail[key(fw.A)] = { at = 10, kind = "java" }
    fire("EveryHours")
    ticks(1)
    local failedMid = #calls == 0 and count("prescan failed at 10,10,0") == 1 and scanCount[key(fw.B)] == 1
    fw.A:controlDevice(7777, 7777, 0, "lamp", false)
    drain()
    check("預掃失敗後世代號前進：A 重新預掃成功並採用、同上游", failedMid and M.last.used == 2 and scanCount[key(fw.A)] == 2
        and state(true) == (failBase[1]:gsub("scans=%d+", "scans=-")) and count("prescan failed") == 1 and #fireErrors == 0)

    -- P21. 換回 getSquare 的兩處（resume 的下一行、prescan 裡的保險）都沒跑到：模擬成 tick 之間全域 getSquare 還是 probe。
    --      下一個 OnTick 的 run 開頭就換回原函式、停用預掃描（不把 probe 記成原函式而無窮遞迴），結算照上游同步掃
    local function lone() return { A = bank(10, 10, 0, 600) } end
    local loneBase = upstreamRun(lone, 2)
    local probeFn
    local function catchProbe(pb) cellHook[key(pb)] = { at = 5, fn = function() probeFn = getSquare end } end
    boot({ real = true })
    local lw2 = lone()
    catchProbe(lw2.A)
    fire("EveryHours")
    drain()
    local round1 = state() == loneBase[1] and probeFn ~= nil and probeFn ~= origGetSquare
    getSquare = probeFn   -- 兩輪之間（沒有進行中的一輪）
    ticks(1)
    local restored = getSquare == origGetSquare and M.prescanOff() == "getSquare left swapped"
        and count("prescan NOT active: getSquare left swapped") == 1
    -- 沒換回就不往下跑：下一片會把 probe 記成原函式而無窮迴圈（突變時記成 FAIL，不是 RUNAWAY）
    if not restored then getSquare = origGetSquare end
    local midOk = false
    if restored then
        fire("EveryHours")
        drain()
        restored = state() == loneBase[2] and M.last.scans == 0 and getSquare == origGetSquare and #fireErrors == 0
        boot({ real = true })
        lw2 = lone()
        probeFn = nil
        catchProbe(lw2.A)
        fire("EveryHours")
        ticks(1)
        local midScan = #calls == 0 and probeFn ~= nil and getSquare == origGetSquare and scanCount[key(lw2.A)] == 1
        getSquare = probeFn   -- 預掃到一半
        drain()
        midOk = midScan and getSquare == origGetSquare and M.prescanOff() == "getSquare left swapped"
            and count("prescan NOT active: getSquare left swapped") == 1 and state(true) == (loneBase[1]:gsub("scans=%d+", "scans=-"))
            and M.last.used == 0 and #fireErrors == 0
    end
    check("兩處換回都沒跑到（兩輪之間）：下個 tick 換回原函式、停用預掃描、下一輪照上游同步掃", round1 and restored)
    check("兩處換回都沒跑到（預掃到一半）：下個 tick 換回原函式、停用預掃描、這一網照上游同步掃、同上游", midOk)

    -- P22. pass 行的開服以來累計（第 1 輪與第 10 輪印）：等於各輪 M.last 的 scans／used／dropped 加總
    boot({ real = true })
    local w10 = rworld()
    local sum, firstTail = { 0, 0, 0 }, nil
    for r = 1, 10 do
        fire("EveryHours")
        if r % 3 == 2 then   -- 第 2、5、8 輪：預掃到一半時 PSR 電腦開關 A 的燈，本輪預掃作廢重來（dropped 不為 0）
            ticks(1)
            w10.A:controlDevice(1000, 1000, 0, "lamp", r % 2 == 1)
        end
        drain()
        sum[1], sum[2], sum[3] = sum[1] + M.last.scans, sum[2] + M.last.used, sum[3] + M.last.dropped
        if r == 1 then firstTail = string.format("since start prescans %d (used %d, dropped %d)", sum[1], sum[2], sum[3]) end
    end
    local tenTail = string.format("since start prescans %d (used %d, dropped %d)", sum[1], sum[2], sum[3])
    local p1, p10 = lines("hourly spread pass 1:"), lines("hourly spread pass 10:")
    check("pass 行的開服以來累計：第 1 輪是該輪的值、第 10 輪是 10 輪加總（含作廢）", sum[3] > 0 and p1:sub(-#firstTail) == firstTail
        and p10:sub(-#tenTail) == tenTail and firstTail ~= tenTail and clean())

    -- P12. 上游不再經 updateDrain 計費（updateNetwork 換成不掃的 spy）：預掃 ≥3 個都沒經過包裝，連續 3 輪才停用
    boot({ real = true, spy = true })
    rworld()
    local offAt = {}
    for r = 1, 3 do
        fire("EveryHours")
        drain()
        offAt[r] = count("prescan NOT active: PSR no longer bills drains through PowerBank:updateDrain")
    end
    check("預掃描連續 3 輪都沒經過包裝：前兩輪不停用、第 3 輪印 PSR no longer bills 停用一次",
        offAt[1] == 0 and offAt[2] == 0 and offAt[3] == 1 and M.prescanOff() ~= nil)

    -- ===== 回歸 R1-R9：輪中事件。上游原樣在整點前發生；補丁在預掃到一半（第 1 個 tick 之後）才發生。
    --       比對電量、帳單、drain、清單，以及 updateGenerator 當下讀到的 drain、saveData 寫進鏡像的 drain／lastLiveDrain =====
    local function waiting(...)   -- 都已開始預掃（各一次）、還沒結算
        local ok = #calls == 0
        for _, pb in ipairs({ ... }) do ok = ok and scanCount[key(pb)] == 1 end
        return ok
    end
    local function race(build, event, mid)
        boot({ patch = "none", real = true })
        local w = build()
        event(w)
        fire("EveryHours")
        local base, baseLogs = state(true), logs()
        boot({ real = true })
        w = build()
        fire("EveryHours")
        ticks(1)
        local ok = mid(w)
        event(w)
        drain()
        return ok and state(true) == base and logs() == baseLogs and clean(), base, w
    end
    -- 防禦：事件發生在 B 預掃最後一片途中（同一個 tick 裡 prescan 已檢查過 A，接著就結算）：靠結算時 drainHook 的比對
    local function sameTick(build, event)
        boot({ patch = "none", real = true })
        local w = build()
        event(w)
        fire("EveryHours")
        local base, baseLogs = state(true), logs()
        boot({ real = true })
        w = build()
        local hookTick
        cellHook[key(w.B)] = { at = 590, fn = function() hookTick = tickNo; event(w) end }
        fire("EveryHours")
        drain()
        return hookTick ~= nil and calls[1] ~= nil and calls[1].tick == hookTick and state(true) == base and logs() == baseLogs
            and clean(), base, w
    end

    -- P5b. 預掃完後世界直接被改（不經任何包裝），接著外部呼叫 updateDrain：epoch 前進，結算不用舊的預掃
    local ok, base5 = race(ctlWorld, function(w) devs["1000,1000,0"].active = false; w.A:updateDrain() end,
        function(w) return waiting(w.A, w.B) end)
    check("P5b 結算外呼叫 updateDrain：預掃作廢、同上游", ok and lineOf(base5, "10,10,0"):find("1000,1000-", 1, true) ~= nil
        and M.last.dropped == 2)

    -- R1. A 掃完、等同網 B 時 A 的備援發電機啟動：結算時 shouldDrain 假、不呼叫 updateDrain，
    --     但上游照跑 updateGenerator 與 saveData(true)：兩者讀到的 drain、lastLiveDrain 都要是 bank 原本的值
    local base1
    ok, base1 = race(ctlWorld, function(w) w.A.conGenerator = { ison = true } end, function(w) return waiting(w.A, w.B) end)
    check("R1 等待中備援發電機啟動：updateGenerator／saveData 讀到的 drain、lastLiveDrain 同上游（bank 上沒有預掃值）",
        ok and logs():find("10,10,0 nil", 1, true) ~= nil and lineOf(base1, "10,10,0"):find("drain=nil", 1, true) ~= nil
        and M.last.used == 1 and M.last.hooked == 1)

    -- R2. deviceList 原為 nil；預掃 A 停在半途時玩家開電腦（getNetworkDeviceList 直接 getDrainBuilding 建快取、
    --     不經 updateDrain），A 掃完、B 還在掃時 A 卸載：A 的清單是外部建的那一份（同一張表），網路帳單同上游
    local function bigPair()
        local A, B = bank(10, 10, 0, 600), bank(11, 10, 0, 600)
        link(A, B)
        return { A = A, B = B }
    end
    boot({ patch = "none", real = true })
    local r2 = bigPair()
    inst():getNetworkDeviceList(r2.A)
    local extBase = r2.A.deviceList
    setDown(r2.A, true)
    fire("EveryHours")
    local r2Base, r2Same = state(true), extBase ~= nil and r2.A.deviceList == extBase
    boot({ real = true })
    r2 = bigPair()
    fire("EveryHours")
    ticks(1)
    local paused = r2.A.deviceList == nil and #calls == 0 and scanCount[key(r2.A)] == 1 and (scanCount[key(r2.B)] or 0) == 0
    inst():getNetworkDeviceList(r2.A)
    local ext, guard = r2.A.deviceList, 0
    repeat ticks(1); guard = guard + 1 until (scanCount[key(r2.B)] or 0) >= 1 or guard > 50
    local scanned = #calls == 0 and r2.A.deviceList == ext
    setDown(r2.A, true)
    drain()
    check("R2 預掃途中外部建清單、掃完後卸載：清單是外部建的那份、帳單同上游", r2Same and paused and ext ~= nil and scanned
        and r2.A.deviceList == ext and state(true) == r2Base and clean())

    -- R3. 同網 A、B 掃到同一盞燈，那格只靠 B 供電（世界狀態，兩個 bank 讀到的一樣）；A 預掃完後
    --     玩家打開 B（ActivatePowerbank：updateDrain→updateGenerator），或只換電池（moveBattery：只 updateGenerator）
    local function shareWorld()
        local A, B = bank(10, 10, 0, 64, 5, { 5000, 5000 }), bank(11, 10, 0, 600, 5, { 5000, 5000 })
        link(A, B)
        supply["5000,5000,0"] = key(B)
        return { A = A, B = B }
    end
    -- 作廢後是重新分段預掃（scans 增加、A 的掃描只有兩次預掃、每片不超過預算加一個檢查點），不是結算時同步整棟重掃
    for _, ev in ipairs({ { "打開 B", activate }, { "B 換電池（只 updateGenerator）", function(pb) pb:updateGenerator() end } }) do
        local base3, w3
        ok, base3, w3 = race(shareWorld, function(w) ev[2](w.B) end, function(w) return waiting(w.A, w.B) end)
        check("R3 " .. ev[1] .. "：A 的帳單讀到 B 供電後的燈、同上游、作廢後重新分段預掃", ok
            and lineOf(base3, "10,10,0"):find("5000,5000+ ", 1, true) ~= nil and M.last.dropped == 2 and M.last.scans == 4
            and M.last.used == 2 and scanCount[key(w3.A)] == 2 and M.last.maxSlice <= 28)
    end

    -- R4. 兩個不相連的電網掃到同一盞燈；網 A 已預掃，玩家從網 B 的電腦用 controlDeviceGroup 關燈（帶座標或自己掃）
    local function twoNets()
        local A, A2 = bank(10, 10, 0, 64, 5, { 5000, 5000 }), bank(11, 10, 0, 600)
        link(A, A2)
        return { A = A, A2 = A2, B = bank(20, 20, 0, 64, 5, { 5000, 5000 }) }
    end
    for _, coords in ipairs({ { { x = 5000, y = 5000, z = 0 } }, false }) do
        local base4, w4
        ok, base4, w4 = race(twoNets, function(w) w.B:controlDeviceGroup("lamp", false, coords or nil) end,
            function(w) return waiting(w.A, w.A2) end)
        check("R4 別網 controlDeviceGroup 關燈（" .. (coords and "帶座標" or "不帶座標") .. "）：A 結算同上游、作廢後重新分段預掃",
            ok and lineOf(base4, "10,10,0"):find("5000,5000-", 1, true) ~= nil and M.last.dropped == 2 and M.last.scans == 5
            and M.last.used == 3 and scanCount[key(w4.A)] == 2 and M.last.maxSlice <= 28)
    end

    -- R5. A、B 原本相連、掃到同一台關著的冰箱，都已預掃；tick 之間拆線，A 先結算、冷藏遷移開了冰箱，B 再結算
    local function splitWorld()
        local A, B = bank(10, 10, 0, 64, 5, { 5000, 5000 }), bank(11, 10, 0, 64, 5, { 5000, 5000 })
        local C = bank(12, 10, 0, 600)
        link(A, B)
        link(B, C)
        isos[key(A)].md.PSR_coldRestore172 = nil
        devs["5001,5000,0"] = { dtype = "fridge", rate = 0.02, active = false }
        return { A = A, B = B, C = C }
    end
    local base5r
    ok, base5r = race(splitWorld, function(w) unlink(w.A, w.B) end, function(w) return waiting(w.A, w.B, w.C) end)
    check("R5 拆線後 A 結算開冰箱：B 結算讀到開著的冰箱、同上游", ok and lineOf(base5r, "11,10,0"):find("5001,5000+", 1, true) ~= nil)

    -- R6. 三個待扣 bank 共用備援發電機，都已開始預掃，結算前發電機啟動：scans 3、hooked 0，單一輪不停用；
    --     中間有一輪正常經過包裝就重新計數（連續 3 輪才停用）
    local function genWorld()
        local A, B, C = bank(10, 10, 0, 64), bank(11, 10, 0, 64), bank(12, 10, 0, 600)
        link(A, B)
        link(B, C)
        local g = { ison = false }
        A.conGenerator, B.conGenerator, C.conGenerator = g, g, g
        return { A = A, B = B, C = C, g = g }
    end
    ok = race(genWorld, function(w) w.g.ison = true end, function(w) return waiting(w.A, w.B, w.C) end)
    check("R6 結算前共用的備援發電機啟動：同上游、scans 3、hooked 0、這一輪不停用", ok and M.last.scans == 3 and M.last.hooked == 0
        and M.prescanOff() == nil)
    boot({ real = true })
    local r6 = genWorld()
    local stats = {}
    for r, starts in ipairs({ true, false, true, true }) do
        r6.g.ison = false
        fire("EveryHours")
        ticks(1)
        if starts then r6.g.ison = true end
        drain()
        stats[r] = M.last.scans .. "/" .. M.last.hooked .. "/" .. tostring(M.prescanOff())
    end
    check("R6 發電機輪、正常輪、發電機輪×2：中間那輪歸零、都不停用", table.concat(stats, " ") == "3/0/nil 3/3/nil 3/0/nil 3/0/nil"
        and count("no longer bills") == 0)
    -- R6c. 3/0（發電機輪）與 0/0（結算前就不扣電、沒有預掃）交錯：凡不是 3/0 的輪次都歸零，不停用
    boot({ real = true })
    r6 = genWorld()
    stats = {}
    for r, kind in ipairs({ "mid", "pre", "mid", "pre", "mid" }) do
        r6.g.ison = kind == "pre"
        fire("EveryHours")
        ticks(1)
        if kind == "mid" then r6.g.ison = true end
        drain()
        stats[r] = M.last.scans .. "/" .. M.last.hooked .. "/" .. tostring(M.prescanOff())
    end
    check("R6 發電機輪與 0/0 輪交錯（3/0、0/0、3/0、0/0、3/0）：0/0 也歸零、都不停用",
        table.concat(stats, " ") == "3/0/nil 0/0/nil 3/0/nil 0/0/nil 3/0/nil" and count("no longer bills") == 0)

    -- R7. A 已預掃到只靠 B 供電的燈；等 B 時 B 被直接拆掉（OnObjectAboutToBeRemoved：removePowerCoverage，再移除 Lua 物件，
    --     不經 updateGenerator）：A 結算讀到斷電的燈
    local function coverWorld()
        local cw7 = shareWorld()
        genOn[key(cw7.B)] = true
        return cw7
    end
    local base7
    ok, base7 = race(coverWorld, function(w) w.B:removePowerCoverage(); remove(w.B) end, function(w) return waiting(w.A, w.B) end)
    check("R7 等待中拆掉供電的 B：A 的帳單不算斷電的燈、同上游、A 重新預掃", ok
        and lineOf(base7, "10,10,0"):find("5000,5000+~", 1, true) ~= nil and M.last.used == 1 and M.last.dropped == 1)

    -- R8. A 已掃完、等同網 B；A 保持載入、deviceList 原為 nil。玩家開電腦：getNetworkDeviceList 直接重掃 A（不經 updateDrain、
    --     世代號不動），照上游刪掉 A 已拆的一筆手動結構：A 的清單變了，預掃作廢、重新分段預掃，帳單不含被拆延伸區的燈
    local function manPair()
        local A, B = bank(10, 10, 0, 64), bank(11, 10, 0, 600)
        link(A, B)
        A.PSR_manualStructures = { { x = 900, y = 900, z = 0 }, { x = 950, y = 950, z = 0 } }
        devs["900,900,0"] = { dtype = "lamp", rate = 0.03, active = true }
        devs["950,950,0"] = { dtype = "lamp", rate = 0.01, active = true }
        return { A = A, B = B }
    end
    local function demolish(w) gone["900,900,0"] = true; inst():getNetworkDeviceList(w.A) end
    boot({ patch = "none", real = true })
    demolish(manPair())
    fire("EveryHours")
    local r8Base, r8Logs = state(true), logs()
    boot({ real = true })
    local r8 = manPair()
    fire("EveryHours")
    local g8 = 0
    repeat ticks(1); g8 = g8 + 1 until (scanCount[key(r8.B)] or 0) >= 1 or g8 > 20
    local r8Mid = #calls == 0 and scanCount[key(r8.A)] == 1 and r8.A.deviceList == nil and #r8.A.PSR_manualStructures == 2
    demolish(r8)
    drain()
    check("R8 等待中 getNetworkDeviceList 刪掉 A 的手動結構：A 重新預掃（不是同步）、帳單不含被拆的燈、同上游", r8Mid
        and lineOf(r8Base, "10,10,0"):find("900,900", 1, true) == nil and #r8.A.PSR_manualStructures == 1
        and state(true) == r8Base and logs() == r8Logs and scanCount[key(r8.A)] == 2 and M.last.used == 2
        and M.last.dropped == 1 and clean())
    -- R8b／P18b. 同一個 tick 裡（B 預掃最後一片途中）A 的手動結構清單被改，或 A 那格重載：結算時 drainHook 比清單／IsoObject，A 照上游重掃
    ok = sameTick(manPair, function(w) gone["900,900,0"] = true; table.remove(w.A.PSR_manualStructures, 1) end)
    check("R8b 同一 tick 內 A 的手動結構清單被改：結算比清單、A 照上游重掃、同上游", ok and M.last.used == 1)
    ok = sameTick(ctlWorld, function(w)
        setDown(w.A, true)
        devs["1000,1000,0"].active = false
        setDown(w.A, false)
        isos[key(w.A)] = newIso(isos[key(w.A)].md)
    end)
    check("P18b 同一 tick 內 A 那格重載（期間關燈）：結算比 IsoObject、A 照上游重掃、同上游", ok and M.last.used == 1)

    -- R9. 別處一直有操作：每個 tick 之間世代號前進（PSR 電腦開關一個不存在的裝置），或每個 bank 的手動結構清單被換掉（不經包裝）。
    --     同一個 bank 一輪內預掃重來超過 REDO 次（補丁常數 2）就不再預掃、結算時照上游同步掃；這一輪照樣推進、很快跑完
    local REDO = 2
    local function churnWorld()
        local A, B, C = bank(10, 10, 0, 600), bank(11, 10, 0, 600), bank(12, 10, 0, 600)
        link(A, B)
        link(B, C)
        A.PSR_manualStructures, B.PSR_manualStructures, C.PSR_manualStructures = {}, {}, {}
        return { A = A, B = B, C = C }
    end
    local churnBase = upstreamRun(churnWorld, 1)
    for _, ch in ipairs({
        { "世代號一直前進", function(w) w.A:controlDevice(7777, 7777, 0, "lamp", false) end },
        { "清單一直被換", function(w) for _, pb in ipairs({ w.A, w.B, w.C }) do pb.PSR_manualStructures = {} end end },
    }) do
        boot({ real = true })
        local w9 = churnWorld()
        fire("EveryHours")
        local n = 0
        repeat
            ticks(1)
            n = n + 1
            if M.pending() > 0 then ch[2](w9) end
        until M.pending() == 0 or n > 40
        local each = true
        for _, pb in ipairs({ w9.A, w9.B, w9.C }) do each = each and scanCount[key(pb)] == REDO + 2 end
        check("R9 " .. ch[1] .. "：每個 bank 預掃 REDO+1 次後結算時照上游同步掃、這一輪幾個 tick 就跑完、同上游",
            M.pending() == 0 and n <= 3 * (REDO + 1) + 2 and #calls == 1 and each and M.last.scans == 3 * (REDO + 1)
            and M.last.used == 0 and M.last.dropped == 3 * (REDO + 1)
            and state(true) == (churnBase[1]:gsub("scans=%d+", "scans=-")) and clean())
        -- 再兩輪同樣一直被作廢：上游每輪都經 updateDrain（結算時同步掃）計費，只是別處太忙，不能當成「不再經 updateDrain」而停用
        local rounds = M.last.scans .. "/" .. M.last.used
        for _ = 2, 3 do
            fire("EveryHours")
            n = 0
            repeat
                ticks(1)
                n = n + 1
                if M.pending() > 0 then ch[2](w9) end
            until M.pending() == 0 or n > 40
            rounds = rounds .. " " .. M.last.scans .. "/" .. M.last.used
        end
        check("R9 " .. ch[1] .. "：連續 3 輪都一直被作廢（預掃 9、用上 0）也不停用", rounds == "9/0 9/0 9/0"
            and M.prescanOff() == nil and count("no longer bills") == 0)
    end

    -- R10. 6.12.2 起 loadIsoObject 在 bank 那格載回時把 bank 的電量寫進電池。離開一輪（電池停在舊值），下一輪整點後才載回、
    --      立刻照電池重新清點（countBatteries；沒有增減電池）；補丁是在還沒輪到它結算時載回。
    --      loadIsoObject、updateBatteries、calculateBatteryStats 都用上游原樣
    local function awayRun(patched)
        boot({ real = true, patch = not patched and "none" or nil })
        math.pow = math.pow or function(a, b) return a ^ b end   -- Kahlua 有，Lua 5.4 沒有
        for _, header in ipairs({ "function PowerBank:updateBatteries(container, modCharge)", "function PowerBank:calculateBatteryStats(container)" }) do
            assert(load("local PowerBank = ...\n" .. body(OBJECT_SRC, header), "@" .. OBJECT_PATH))(PB)
        end
        function PB:stateToIsoObject() self:updateGenerator() end   -- 照上游：loadGenerator 重新供電
        local uses = {}
        local function stocked(pb)
            local k, md = key(pb), { PSR_maxCapacity = 1000 }
            uses[k] = 0.5
            local item = { getModData = function() return md end, getCondition = function() return 100 end,
                getCurrentUsesFloat = function() return uses[k] end, setCurrentUsesFloat = function(_, v) uses[k] = v end }
            local items = { size = function() return 1 end, get = function() return item end }
            local cont = { getItems = function() return items end, isItemAllowed = function() return true end, setDrawDirty = function() end }
            local iso = isos[k]
            iso.getContainer = function() return cont end
            iso.getX, iso.getY, iso.getZ = function() return pb.x end, function() return pb.y end, function() return pb.z end
            return pb, iso
        end
        stocked(bank(10, 10, 0, 1200))   -- 排在前面的大建築：A 要等好幾個 tick 才輪到
        local A, iso = stocked(bank(20, 20, 0, 64))
        local k, out = key(A), {}
        local function snap() out[#out + 1] = state(true) .. string.format("\nbattery=%.6g", uses[k]) end
        local function round() fire("EveryHours"); if patched then drain() end end
        round()
        setDown(A, true)
        round()
        local stale = math.abs(A.charge / A.maxcapacity - uses[k]) > 0.001
        fire("EveryHours")
        if patched then ticks(1) end
        local waits = settled[k] == (patched and 2 or 3)
        local ratio = A.charge / A.maxcapacity
        setDown(A, false)
        inst():loadIsoObject(iso)
        local synced = math.abs(uses[k] - ratio) < 1e-9   -- 不只比兩邊相同：載回當下電池就是 bank 的電量
        A:calculateBatteryStats(iso:getContainer())
        if patched then drain() end
        snap()
        round()
        snap()
        return table.concat(out, "\n"), stale and waits and synced and #fireErrors == 0
    end
    local base10, ok10 = awayRun(false)
    local got10, okP10 = awayRun(true)
    check("R10 離開後在輪到結算前載回、立刻重新清點電池：離開期間的電量沒丟，這一輪與下一輪的電量和電池都同上游",
        ok10 and okP10 and got10 == base10 and clean())

    -- P13b. 常駐包裝原樣轉傳參數：6.12.1 起玩家從電腦開關時最後多帶 fromTerminal=true（沒電時才關得掉燈），coords 可以是 nil
    boot({ real = true })
    local T = bank(10, 10, 0, 64)
    T:controlDevice(1000, 1000, 0, "lamp", false, true)
    T:controlDeviceGroup("lamp", false, nil, true)
    T:controlDeviceGroup("lamp", false, {}, true)
    T:controlDevice(1000, 1000, 0, "lamp", false)
    check("包裝 controlDevice／controlDeviceGroup 原樣轉傳 fromTerminal（coords 是 nil 也一樣；沒帶就沒有）",
        table.concat(terminal, " ") == "true true true nil")

    -- P13. 類別缺 updateDrain／shouldDrain／getIsoObject 或要包的任一個（controlDevice、controlDeviceGroup、updateGenerator、
    --      removePowerCoverage）：分幀照裝、預掃描停用
    boot({})
    check("類別形狀不對：照分幀、預掃描停用", count("hourly spread installed (budget 20 ms per tick)") == 1
        and count("prescan NOT active: unexpected PowerBank shape") == 1 and M.prescanOff() ~= nil)
    for _, lack in ipairs({ "controlDevice", "controlDeviceGroup", "updateGenerator", "removePowerCoverage", "updateDrain", "shouldDrain",
        "getIsoObject" }) do
        boot({ real = true, lack = lack })
        check("類別缺 " .. lack .. "：預掃描停用", count("hourly spread installed (budget 20 ms per tick)") == 1
            and count("prescan NOT active: unexpected PowerBank shape") == 1)
    end

    -- P14. 單網超過 150 ms：印 slow tick 行
    boot({})
    world()
    cost["10,10,0"] = 200
    fire("EveryHours")
    drain()
    check("單網 207 ms：印 slow tick 一行、指出那一網",
        count("slow tick 207 ms: pass 1 tick 1, spent 207 ms, lead 0 ms (flush 0 ms), longest segment 207 ms at 10,10,0") == 1)
end

local function suite()
    -- 1. 基準：上游原樣
    boot({ patch = "none" })
    world()
    fire("EveryHours")
    local baseSeq, baseR86 = seq(), lines("R-86")
    check("上游原樣：整點同一刻結算 4 網、R-86 一行", #calls == 4 and count("R-86 -- passe 1 :") == 1 and #fireErrors == 0)

    -- 2. 補丁：同世界，結算順序、成員、參數與 R-86 都相同，只是分到 tick
    boot({})
    world()
    local original = PBS.reportScanCost
    check("安裝：印 installed 一行、換上 begin", count("hourly spread installed") == 1 and PBS.updatePowerbanks == M.begin)
    fire("EveryHours")
    check("整點那一刻不結算、R-86 還沒印", #calls == 0 and count("R-86") == 0 and M.pending() == 4)
    check("開輪後兩個欄位都換回", PBS.updateNetwork == spy and PBS.reportScanCost == original)
    drain()
    check("與上游原樣相同：成員、順序、參數", seq() == baseSeq)
    check("與上游原樣相同：R-86 一字不差", lines("R-86") == baseR86)
    check("每個 bank 恰好一次", settledIs(ALL1))
    check("預算 20 ms：每 tick 兩網（14+7、14+7）", perTick() == "2,2")
    check("補丁 pass 1 行：4 網、42 ms、2 tick、0 錯誤",
        count("hourly spread pass 1: 4 networks, 42 ms over 2 ticks") == 1 and count("errors 0") == 1)
    check("沒有任何事件錯誤", #fireErrors == 0)

    -- 2b. 單向連線（上游 6.11.0 D-52 ④：已結算過的成員從後面的電網拿掉並印 one-way link）。
    -- 補丁開輪時照樣經上游迴圈去重，結算時再重新取電網、略過已結算的，結果要和上游原樣相同
    local function oneWay()
        local X, Y, P, Q = place(10, 10, 0), place(11, 10, 0), place(20, 20, 0), place(21, 20, 0)
        table.insert(X.PSR_linkedBanks, { x = Y.x, y = Y.y, z = Y.z })   -- X→Y：Y 跟著 X 結算，自己那一圈略過
        table.insert(Q.PSR_linkedBanks, { x = P.x, y = P.y, z = P.z })   -- Q→P：P 先結算，Q 的電網拿掉 P
    end
    boot({ patch = "none" })
    oneWay()
    fire("EveryHours")
    local owSeq, owLog = seq(), lines("one-way link")
    check("單向連線上游原樣：3 次結算（X+Y、P、Q），印一次 one-way link",
        #calls == 3 and calls[1].keys == "10,10,0 11,10,0" and calls[3].keys == "21,20,0" and count("one-way link") == 1)
    boot({})
    oneWay()
    fire("EveryHours")
    drain()
    check("單向連線：成員、順序、參數與 one-way link 行都和上游原樣相同",
        seq() == owSeq and lines("one-way link") == owLog and #fireErrors == 0)

    -- 3. 單網超過預算：每 tick 一網，單網不拆
    boot({})
    world()
    for k in pairs(ALL1) do cost[k] = 25 end
    fire("EveryHours")
    drain()
    check("每 tick 至少一網、超過預算就停", perTick() == "1,1,1,1" and settledIs(ALL1))

    -- 4. 輪中改拓撲：網1 結算後，C 連到 A、拆開 D-E、E 再連新的 F、新放不連線的 H、拆掉 G
    boot({})
    local w = world()
    for k in pairs(ALL1) do cost[k] = 25 end
    fire("EveryHours")
    ticks(1)
    link(w.C, w.A)
    unlink(w.D, w.E)
    local F = place(32, 30, 0)
    link(w.E, F)
    place(50, 50, 0)
    remove(w.G)
    drain()
    check("輪中改拓撲：每個現存 bank 至多一次、F 跟著 E 結算、H 與拆掉的 G 沒有",
        settledIs({ ["10,10,0"] = 1, ["11,10,0"] = 1, ["20,20,0"] = 1, ["30,30,0"] = 1, ["31,30,0"] = 1, ["32,30,0"] = 1,
            ["50,50,0"] = 0, ["40,40,1"] = 0 }))
    check("輪中改拓撲：C 不帶已結算的 A、B；D、E 分兩次",
        calls[2] and calls[2].keys == "20,20,0" and calls[3] and calls[3].keys == "30,30,0"
        and calls[4] and calls[4].keys == "31,30,0 32,30,0" and #calls == 4)
    check("輪中拆開的電網：每結算一網就看預算（D 與 E-F 分在不同 tick）", calls[3] and calls[4] and calls[3].tick ~= calls[4].tick)
    check("輪中改拓撲：沒有事件錯誤（拆掉的 bank modData 已清空）", #fireErrors == 0)

    -- 5. 輪中拆掉電網的第一個成員、同座標拆掉再放
    boot({})
    w = world()
    for k in pairs(ALL1) do cost[k] = 25 end
    fire("EveryHours")
    ticks(1)
    remove(w.D)
    remove(w.C)
    place(20, 20, 0)
    drain()
    check("拆第一個成員：E 照樣結算一次；同座標重放的 C 結算一次", settledIs({ ["30,30,0"] = 0, ["31,30,0"] = 1, ["20,20,0"] = 1 })
        and #fireErrors == 0)

    -- 6. 上一輪沒跑完就到下一個整點：先在同一刻跑完，不疊兩輪
    boot({})
    world()
    for k in pairs(ALL1) do cost[k] = 25 end
    fire("EveryHours")
    ticks(1)
    fire("EveryHours")
    check("疊輪：剩下的 3 網在下一個整點那一刻跑完", #calls == 4 and M.pending() == 4)
    drain()
    check("疊輪：每個 bank 兩次、pass 1 記 flushed 3", settledIs(times(2)) and count("pass 1: 4 networks") == 1
        and count("flushed 3") == 1)
    check("疊輪：上游輪數 2、R-86 只印第 1 輪", PBS.scanCostPasses == 2 and count("R-86") == 1)

    -- 6b. 疊輪跨世界小時：備援發電機每小時照樣判一次（上游原樣是 2 次）
    local function genIs(n)
        for k in pairs(ALL1) do if (gen[k] or 0) ~= n then return false end end
        return true
    end
    boot({ patch = "none" })
    world()
    worldHours = 5.1
    fire("EveryHours")
    worldHours = 6.1
    fire("EveryHours")
    check("上游原樣：兩個整點各判一次備援發電機", genIs(2))
    boot({})
    world()
    for k in pairs(ALL1) do cost[k] = 25 end
    worldHours = 5.1
    fire("EveryHours")
    ticks(1)
    worldHours = 6.1
    local g0 = {}
    for k, n in pairs(gen) do g0[k] = n end
    fire("EveryHours")
    local late, fwd = 0, 0
    for k, n in pairs(gen) do
        if n > (g0[k] or 0) then
            late = late + 1
            if type(genArg[k]) == "string" and genArg[k]:sub(1, 4) == "net:" then fwd = fwd + 1 end
        end
    end
    check("疊輪跨小時：補跑時判發電機照樣收到電網電量", late > 0 and fwd == late)
    drain()
    check("疊輪跨小時：補跑上一輪不吃掉新一小時的發電機判定", genIs(2) and settledIs(times(2)))
    -- 補跑時某網丟錯：lastHour 照樣換回，新一小時照樣判
    boot({})
    world()
    for k in pairs(ALL1) do cost[k] = 25 end
    worldHours = 5.1
    fire("EveryHours")
    ticks(1)
    worldHours = 6.1
    failAt["20,20,0"] = true
    fire("EveryHours")
    failAt["20,20,0"] = nil
    drain()
    check("疊輪跨小時、補跑丟錯：該網新一小時照樣判發電機", gen["20,20,0"] == 2 and count("updateNetwork failed at 20,20,0") == 1)
    -- 存進 IsoObject（並傳給客戶端）的 lastHour 要和 Lua bank 一致：換回要在上游 saveData 之前
    local function mirrorOk()
        for _, g in ipairs(jsys.objs) do
            if mirror[key(g.md)] ~= g.md.lastHour then return false end
        end
        return true
    end
    boot({})
    world()
    for k in pairs(ALL1) do cost[k] = 25 end
    worldHours = 5.1
    fire("EveryHours")
    ticks(1)
    worldHours = 6.1
    fire("EveryHours")
    check("疊輪跨小時：補跑後存出去的 lastHour 和 bank 一致", mirrorOk())
    drain()
    check("疊輪跨小時：新一輪跑完後存出去的 lastHour 和 bank 一致", mirrorOk())
    -- 上一輪還沒輪到 C 時，C 在新的一小時被載入（loadGenerator 判過一次）：補跑與新一輪都不再判
    boot({})
    world()
    for k in pairs(ALL1) do cost[k] = 25 end
    worldHours = 5.1
    fire("EveryHours")
    ticks(1)
    worldHours = 6.1
    at(20, 20, 0):updateConGenerator()
    fire("EveryHours")
    drain()
    check("疊輪跨小時：新一小時已判過的 bank 不再重判、lastHour 留在新一小時", gen["20,20,0"] == 1
        and at(20, 20, 0).lastHour == 6 and mirror["20,20,0"] == 6)
    -- 每十分鐘一輪：5 點已判過，5:50 那輪晚到 6 點才補跑，照 5 點略過；6 點那輪再判
    boot({ chargeFreq = 1 })
    world()
    worldHours = 5.0
    fire("EveryTenMinutes")
    drain()
    for k in pairs(ALL1) do cost[k] = 25 end
    worldHours = 5.84
    fire("EveryTenMinutes")
    ticks(1)
    worldHours = 6.0
    fire("EveryTenMinutes")
    drain()
    check("每十分鐘一輪：晚到下一小時的補跑照開輪那一小時略過", genIs(2) and settledIs(times(3)))

    -- 7. 連續 5 個整點中間沒有 tick（伺服器暫停或快轉），之後才恢復
    boot({})
    world()
    for _ = 1, 5 do fire("EveryHours") end
    check("暫停：4 個整點各在下一刻跑完、最後一輪排隊", settledIs(times(4)) and M.pending() == 4)
    drain()
    check("恢復後：每個 bank 5 次、上游輪數 5", settledIs(times(5)) and PBS.scanCostPasses == 5)

    -- 8. 時鐘倒退：該 tick 收工，不會一次跑完整輪
    boot({})
    world()
    rewind["10,10,0"] = 100000
    fire("EveryHours")
    ticks(1)
    check("時鐘倒退：該 tick 只跑一網", #calls == 1)
    drain()
    check("時鐘倒退：之後照常跑完", settledIs(ALL1))

    -- 9. 某網丟錯：只少那一網，後面照樣；原版會中斷整輪
    boot({ patch = "none" })
    world()
    failAt["20,20,0"] = true
    fire("EveryHours")
    check("原版：網2 丟錯中斷整輪（網3、網4 沒結算）", settledIs({ ["30,30,0"] = 0, ["40,40,1"] = 0 }) and #fireErrors == 1)
    boot({})
    world()
    failAt["20,20,0"] = true
    fire("EveryHours")
    drain()
    check("補丁：網2 丟錯只印那一網，網3、網4 照樣結算", settledIs(ALL1) and count("updateNetwork failed at 20,20,0") == 1
        and count("errors 1") == 1 and #fireErrors == 0 and count("R-86 -- passe 1") == 1)

    -- 9b. 最後一網重新取電網時丟錯一次（不在 updateNetwork 裡）：該輪照樣收尾，下一輪全部恢復
    boot({})
    world()
    local getNet = PBS.getNetwork
    local netFail = {}
    PBS.getNetwork = function(self, pb)
        if netFail[key(pb)] then netFail[key(pb)] = nil; clock = clock + 30; error("bad link") end   -- 丟錯前已卡 30 ms
        return getNet(self, pb)
    end
    fire("EveryHours")
    netFail["40,40,1"] = true
    drain()
    check("最後一網取電網丟錯：印一次、該輪收尾、R-86 照印", M.pending() == 0 and count("updateNetwork failed at 40,40,1") == 1
        and count("pass 1: 4 networks") == 1 and count("R-86 -- passe 1") == 1 and #fireErrors == 0)
    check("最後一網取電網丟錯：丟錯前花的 30 ms 照算進 ms、max tick 與 max network",
        count("65 ms over 2 ticks, max tick 44 ms") == 1 and count("max network 30 ms") == 1)
    fire("EveryHours")
    drain()
    check("最後一網取電網丟錯：下一輪每個 bank 都結算", settledIs({ ["10,10,0"] = 2, ["11,10,0"] = 2, ["20,20,0"] = 2,
        ["30,30,0"] = 2, ["31,30,0"] = 2, ["40,40,1"] = 1 }) and #fireErrors == 0)

    -- 9c. 開輪本身的成本（上游走訪全部 bank、建佇列）算進該輪第一個 tick
    boot({})
    world()
    leadCost = 30
    fire("EveryHours")
    leadCost = 0
    drain()
    check("開輪成本算進 max tick（30＋第一批 21）", count("max tick 51 ms") == 1)

    -- 9d. 上游在開輪途中丟錯：兩個欄位照樣換回，已排隊的網照樣分 tick 結算，不印 R-86
    boot({ transform = function(src)
        return (src:gsub("st%.banks = st%.banks %+ 1", "if st.banks == 2 then error('boom') end st.banks = st.banks + 1"))
    end })
    world()
    local recorder = PBS.updateNetwork
    fire("EveryHours")
    check("上游開輪丟錯：欄位換回、印一次 failed、沒有事件錯誤", PBS.updateNetwork == recorder and M.pending() == 2
        and count("PBSystem.updatePowerbanks failed") == 1 and #fireErrors == 0)
    drain()
    check("上游開輪丟錯：已排隊的 2 網照樣結算、不印 R-86", #calls == 2 and count("R-86") == 0 and count("pass 1: 2 networks") == 1)

    -- 9e. 補跑上一輪時 R-86 回報丟錯：印一次，新一輪照樣開、照樣結算
    boot({})
    world()
    for k in pairs(ALL1) do cost[k] = 25 end
    local report = PBS.reportScanCost
    PBS.reportScanCost = function() error("boom report") end
    fire("EveryHours")
    ticks(1)
    PBS.reportScanCost = report
    fire("EveryHours")
    drain()
    check("補跑時 R-86 丟錯：新一輪照開、每個 bank 兩次、沒有事件錯誤", settledIs(times(2)) and count("reportScanCost failed") == 1
        and #fireErrors == 0)

    -- 10. instance 不存在：上游自己回 R-84，補丁不排隊、不出錯
    boot({})
    world()
    local saved = PBS.instance
    PBS.instance = nil
    fire("EveryHours")
    drain()
    check("instance nil：不排隊、無錯誤、沒有 pass 行", M.pending() == 0 and #fireErrors == 0 and count("hourly spread pass") == 0)
    PBS.instance = saved

    -- 11. ChargeFreq=1：註冊在 EveryTenMinutes，同樣分幀
    boot({ chargeFreq = 1 })
    world()
    fire("EveryTenMinutes")
    check("ChargeFreq=1：每十分鐘一輪也分幀", #calls == 0 and M.pending() == 4)
    drain()
    check("ChargeFreq=1：每個 bank 一次、EveryHours 沒註冊結算", settledIs(ALL1) and #Events.EveryHours.list == 0)

    -- 12. 開輪後天氣改變、tick 之間別的路徑動了 scanStat：太陽能與 R-86 都照開輪那一刻
    boot({})
    world()
    fire("EveryHours")
    climate.cloud, climate.light = 1, 0.1
    ticks(1)
    PB.scanStat.probed, PB.scanStat.cells, PB.scanStat.objs = PB.scanStat.probed + 99999, PB.scanStat.cells + 5, PB.scanStat.objs + 3
    drain()
    check("天氣改變：太陽能輸出用開輪時的值", seq() == baseSeq)
    check("tick 之間的掃描不算進 R-86", lines("R-86") == baseR86)

    -- 13. 上游改成不經 PBSystem.updateNetwork 結算：印一次 NOT active，照原版同一刻結算、R-86 照印
    boot({ transform = function(src)
        return (src:gsub("self:updateNetwork%(network, solaroutput%)", "PBSystem.MSP_testDirect(self, network, solaroutput)"))
    end })
    world()
    fire("EveryHours")
    check("不經表呼叫：同一刻結算、R-86 照印、NOT active 一次",
        #calls == 4 and count("R-86 -- passe 1") == 1 and count("hourly spread NOT active") == 1)
    fire("EveryHours")
    check("不經表呼叫：NOT active 只印一次", count("hourly spread NOT active") == 1 and #calls == 8)

    -- 14. 上游多傳一個參數：照樣傳下去
    boot({ transform = function(src)
        return (src:gsub("self:updateNetwork%(network, solaroutput%)", "self:updateNetwork(network, solaroutput, 'extra')"))
    end })
    world()
    fire("EveryHours")
    drain()
    check("多一個參數：照傳", #calls == 4 and calls[1].argc == 2 and calls[4].extra == "extra")

    -- 15. 安裝條件
    boot({ mods = { "MinidoracatServerPatchFor42" } })
    check("PSR 缺席：零輸出、不註冊事件、沒有全域", #printed == 0 and MSP_PsrHourlySpread == nil
        and #Events.OnGameBoot.list == 0 and #Events.OnTick.list == 0)
    boot({ server = false })
    check("客戶端：零輸出、沒有全域", #printed == 0 and MSP_PsrHourlySpread == nil and #Events.OnTick.list == 0)
    boot({ mods = { "\\PSR" } })
    check("Mods= 寫成 \\PSR 也安裝", count("hourly spread installed") == 1)
    boot({ patch = "twice" })
    world()
    fire("EveryHours")
    drain()
    check("重複載入：只裝一次、OnTick 一個處理器、每 bank 一次",
        count("hourly spread installed") == 1 and #Events.OnTick.list == 1 and settledIs(ALL1))
    boot({ patch = "after" })
    world()
    fire("EveryHours")
    drain()
    check("補丁晚於 PSR 載入：照樣安裝與分幀", count("hourly spread installed") == 1 and settledIs(ALL1) and tickNo > 1)
    boot({ slim = false })
    world()
    fire("EveryHours")
    check("沙盒關閉：印 disabled、同一刻結算、不註冊 OnTick",
        count("disabled by sandbox option") == 1 and #calls == 4 and #Events.OnTick.list == 0)
    boot({ transform = function(src) return (src:gsub("return PBSystem%s*$", "")) end })
    world()
    fire("EveryHours")
    check("上游不回傳 PBSystem：NOT installed、同一刻結算", count("hourly spread NOT installed") == 1 and #calls == 4)
    boot({ instanceFirst = true })
    world()
    fire("EveryHours")
    check("system 已經初始化才輪到補丁：NOT installed、同一刻結算", count("hourly spread NOT installed") == 1 and #calls == 4)
    boot({ noConGen = "method" })
    world()
    fire("EveryHours")
    check("類別沒有 updateConGenerator：NOT installed、同一刻結算", count("hourly spread NOT installed") == 1 and #calls == 4)
    -- 前提檢查本身：R-86 之後多一行可執行程式要拒絕，只多註解照樣接受
    local _, tailEnd = SERVER_SRC:find(LOOP_TAIL, 1, true)
    check("前提檢查：R-86 之後多一行可執行程式（含接在長註解後）就拒絕、只多單行註解照樣接受",
        not tailOnlyReport(SERVER_SRC:sub(1, tailEnd) .. "\n    PBSystem.lastSettled = getTimestampMs()" .. SERVER_SRC:sub(tailEnd + 1))
        and not tailOnlyReport(SERVER_SRC:sub(1, tailEnd) .. "\n    --[[ old ]] PBSystem.lastSettled = getTimestampMs()" .. SERVER_SRC:sub(tailEnd + 1))
        and tailOnlyReport(SERVER_SRC:sub(1, tailEnd) .. "\n    -- note" .. SERVER_SRC:sub(tailEnd + 1)))
    local aliasBad, aliasOk = { "local g = getSquare", "f(getSquare)", "getSquare = nil", "local f = _G.getSquare", "_G.getSquare = f",
        "local f = _G[\"getSquare\"]", "local f = rawget(_G, 'getSquare')", "local getSquare = getSquare" },
        { "local sq = getSquare(x, y, z)", "_G.getSquare(x, y, z)", "local sq = obj.getSquare", "local sq = obj:getSquare()",
          "pcall(obj.getSquare, obj)", "iso.getSquare = nil" }
    local aliasAll = true
    for _, s in ipairs(aliasBad) do aliasAll = aliasAll and squareProblem(s) ~= nil end
    for _, s in ipairs(aliasOk) do aliasAll = aliasAll and squareProblem(s) == nil end
    check("前提檢查 (10)：別名、改寫、經 _G 或字串取 getSquare 都拒絕；直接呼叫與物件方法照樣接受", aliasAll)
    local netSrc = code(body(SERVER_SRC, "function PBSystem:updateNetwork("))
    local moved = (netSrc:gsub("member:updateDrain%(%)", "member:updateDrain(); member:updateGenerator()", 1))
    check("前提檢查 (14)：updateGenerator 在扣電迴圈後才接受；搬進迴圈（接在 updateDrain 後面）就拒絕",
        genProblem(netSrc) == nil and moved ~= netSrc and genProblem(moved) ~= nil)
    local drainSrc = code(body(OBJECT_SRC, "function PowerBank:updateDrain()"))
    local savedAfter = (drainSrc:gsub("self%.lastLiveDrain = self%.drain end", "self.lastLiveDrain = self.drain end\n    self:saveData()", 1))
    local savedBetween = (drainSrc:gsub("(self%.drain, self%.deviceList = self:getDrainVanilla%(square%))", "%1\n        self:saveData()", 1))
    local savedBuilding = (drainSrc:gsub("(self%.drain, self%.deviceList = self:getDrainBuilding%(square, building%))", "%1\n        self:saveData()", 1))
    check("前提檢查 (12)：寫回後只記 lastLiveDrain 才接受；寫回之後多一個 saveData（if 外、建築或原版分支裡）就拒絕",
        drainTailProblem(drainSrc) == nil and savedAfter ~= drainSrc and drainTailProblem(savedAfter) ~= nil
        and savedBetween ~= drainSrc and drainTailProblem(savedBetween) ~= nil
        and savedBuilding ~= drainSrc and drainTailProblem(savedBuilding) ~= nil)
    prescanSuite()
end

rawPrint("== PSR 整點結算分幀")
suite()

if arg and arg[1] == "--mutants" then
    local mutants = {
        { name = "不濾本輪已結算的成員", from = "if not done[k] and not ks[k] then", to = "if not ks[k] then" },
        { name = "只看電網的第一個成員", from = "local c = at[entry.j]", to = "local c = at[1]" },
        { name = "已結算的成員還去取電網（結算空電網）", from = "local pb = not done[c[1] .. \",\" .. c[2] .. \",\" .. c[3]] and sys:getLuaObjectAt",
            to = "local pb = sys:getLuaObjectAt" },
        { name = "不重新取電網成員", from = "sys:getNetwork(pb), 0", to = "{ pb }, 0" },
        { name = "排隊時只留成員物件（拆掉後讀不到座標）", from = "at[i] = { m.x, m.y, m.z }",
            to = "at[i] = setmetatable({}, { __index = function(_, j) return ({ m.x, m.y, m.z })[j] end })" },
        { name = "新一輪不先跑完上一輪", from = "    if pass then\n        pass.flushed", to = "    if false then\n        pass.flushed" },
        { name = "拿掉預算", from = "now - t0 >= M.budgetMs", to = "false" },
        { name = "預算只在佇列項之間看", from = "            if over() then\n", to = "            if false then\n" },
        { name = "R-86 回報不包 pcall", from = "local ok, err, trace = pcall(p.report, p.ms, p.stat)", to = "local ok, err, trace = true, p.report(p.ms, p.stat)" },
        { name = "OnTick 直接註冊 run", from = "Events.OnTick.Add(onTick)", to = "Events.OnTick.Add(run)" },
        { name = "拿掉時鐘倒退判斷", from = " or now < t0)", to = ")" },
        { name = "結算不包 pcall", from = "local ok, err, trace = pcall(settle, p, entry, over)",
            to = "local ok, err, trace = true, settle(p, entry, over)" },
        { name = "updateNetwork 不另包 pcall（丟錯時 updateConGenerator 沒換回）", from = "local ok, err, trace = pcall(PBSystem.updateNetwork, sys, net,",
            to = "local ok, err, trace = true, PBSystem.updateNetwork(sys, net," },
        { name = "補跑不把這次才判的記回開輪那一小時", from = "if was ~= p.cur and self.lastHour == p.cur then self.lastHour = p.hour end", to = "" },
        { name = "補跑照算開輪那一小時判過的", from = "if was == p.hour then return end", to = "" },
        { name = "補跑把新一小時已判過的也記回開輪那一小時", from = "if was ~= p.cur and self.lastHour", to = "if self.lastHour" },
        { name = "補跑時不換 updateConGenerator", from = "local conGen = late and PowerBank.updateConGenerator", to = "local conGen = false" },
        { name = "補跑時不轉傳電網電量", from = "conGen(self, ...)", to = "conGen(self)" },
        { name = "max network 不算最後一項", from = "if tEnd - last > p.maxNet then p.maxNet = tEnd - last end", to = "" },
        { name = "安裝前不檢查 updateConGenerator", from = 'type(cls) == "table" and type(cls.updateConGenerator) == "function"', to = 'type(cls) == "table"' },
        { name = "批次結束時間用 over() 最後一次採樣", from = "local spent = tEnd > t0 and tEnd - t0 or 0", to = "local spent = now > t0 and now - t0 or 0" },
        { name = "開輪成本不算進 max tick", from = "frame = frame + p.lead", to = "frame = frame" },
        { name = "上游開輪不包 pcall", from = "local ok, err, trace = pcall(upstream)", to = "local ok, err, trace = true, upstream()" },
        { name = "做完的成員不跳過（pending 多算）", from = "do entry.j = entry.j + 1 end", to = "do break end" },
        { name = "開輪後不換回 updateNetwork", from = "PBSystem.updateNetwork, PBSystem.reportScanCost = update, report",
            to = "PBSystem.reportScanCost = report" },
        { name = "開輪後不換回 reportScanCost", from = "PBSystem.updateNetwork, PBSystem.reportScanCost = update, report",
            to = "PBSystem.updateNetwork = update" },
        { name = "丟掉多的參數", from = "unpack(entry.args, 1, entry.argc)", to = "entry.args[1]" },
        { name = "上游沒經表結算時吞掉 R-86", from = "report(ms0, st)   --", to = "--" },
        { name = "R-86 ms 不算 tick 花的時間", from = "local spent = tEnd > t0 and tEnd - t0 or 0", to = "local spent = 0" },
        { name = "R-86 計數不取本輪增量", from = "p.stat[k] + (p.st[k] - v)", to = "p.st[k]" },
        { name = "不檢查上游", from = "not (mods:contains(MOD_ID) or mods:contains(\"\\\\\" .. MOD_ID))", to = "false" },
        { name = "客戶端也裝", from = "not isServer() or ", to = "" },
        { name = "不擋重複載入", from = "if MSP_PsrHourlySpread then return end", to = "" },
        { name = "忽略沙盒開關", from = "options.SlimPsrHourly == false", to = "false" },
        { name = "system 已初始化仍安裝", from = " or sys.instance ~= nil", to = "" },
        -- 預掃描
        { name = "預掃描不放回 switchchanged", from = "    m.switchchanged = sc\n", to = "" },
        { name = "不問 shouldDrain 就預掃", from = "if not (iso and wantsDrain(m, iso)) then return true end", to = "if not iso then return true end" },
        { name = "沒載入也預掃", from = "if not (iso and wantsDrain(m, iso)) then return true end", to = "if not wantsDrain(m, iso) then return true end" },
        { name = "結算時預掃結果重複代替（冷遷移後不重掃）", from = "            pass.pre[self] = nil\n", to = "" },
        { name = "外部呼叫不照呼叫上游", from = "        epoch = epoch + 1\n    elseif", to = "        epoch = epoch + 1\n        do return end\n    elseif" },
        { name = "drainHook 結算外不 bump", from = "    if not settling then\n        epoch = epoch + 1\n    elseif", to = "    if not settling then\n    elseif" },
        { name = "prescan 不比 ep", from = "job.ep ~= epoch or (job.co or job.ready) and", to = "(job.co or job.ready) and" },
        { name = "prescan 只對還沒用的比 ep", from = "(job.ep ~= epoch or (job.co or job.ready) and (", to = "((job.co or job.ready) and (job.ep ~= epoch or " },
        { name = "作廢不清掉 job", from = "job, p.pre[m], p.dropped = nil, nil, p.dropped + 1", to = "p.dropped = p.dropped + 1" },
        { name = "卸載／重載不作廢預掃", from = "(job.co or job.ready) and (job.iso ~= iso or not sameList(job.man, m))",
            to = "(job.co or job.ready) and not sameList(job.man, m)" },
        { name = "prescan 對掃完的不比清單與 IsoObject", from = "(job.co or job.ready) and (job.iso", to = "job.co and (job.iso" },
        { name = "失敗的 job 也比清單與 IsoObject", from = "(job.co or job.ready) and (job.iso", to = "true and (job.iso" },
        { name = "drainHook 不比清單", from = "\n                and sameList(job.man, self) then", to = " then" },
        { name = "掃完不記清單", from = "job.d, job.l, job.v, job.ready, job.man = m.drain, m.deviceList, m.lastLiveDrain, true, snapList(m)",
            to = "job.d, job.l, job.v, job.ready = m.drain, m.deviceList, m.lastLiveDrain, true" },
        { name = "REDO 不設上限", from = "        if (p.redo[m] or 0) > REDO then return true end", to = "" },
        { name = "REDO 差一", from = "if (p.redo[m] or 0) > REDO then", to = "if (p.redo[m] or 0) >= REDO then" },
        { name = "redo 只算 ep 作廢", from = "        job, p.pre[m], p.dropped = nil, nil, p.dropped + 1\n        p.redo[m] = (p.redo[m] or 0) + 1\n",
            to = "        if job.ep ~= epoch then p.redo[m] = (p.redo[m] or 0) + 1 end\n        job, p.pre[m], p.dropped = nil, nil, p.dropped + 1\n" },
        { name = "不比對手動結構清單", from = "(job.iso ~= iso or not sameList(job.man, m))", to = "job.iso ~= iso" },
        { name = "drainHook 不比 ep", from = "job.ready and job.ep == epoch and", to = "job.ready and" },
        { name = "結算時不比 IsoObject", from = " and self:getIsoObject() == job.iso", to = "" },
        { name = "結算時不看 M.prescan／停用", from = "and job.ep == epoch and M.prescan and not prescanOff and self", to = "and job.ep == epoch and self" },
        { name = "採用時不寫回 job 值", from = "            self.drain, self.deviceList, self.lastLiveDrain = job.d, job.l, job.v\n", to = "" },
        { name = "ready 不存結果", from = "job.d, job.l, job.v, job.ready, job.man = m.drain, m.deviceList, m.lastLiveDrain, true, snapList(m)",
            to = "job.ready, job.man = true, snapList(m)" },
        { name = "預掃失敗仍標 ready", from = "        p.dropped = p.dropped + 1\n        print(PREFIX .. \" prescan failed",
            to = "        job.d, job.l, job.v, job.ready = m.drain, m.deviceList, m.lastLiveDrain, true\n        p.dropped = p.dropped + 1\n        print(PREFIX .. \" prescan failed" },
        { name = "片後不放回 d0／l0／v0", from = "    m.drain, m.deviceList, m.lastLiveDrain = d0, l0, v0\n", to = "" },
        { name = "bumping 不加世代號", from = "        epoch = epoch + 1\n        return fn(...)", to = "        return fn(...)" },
        { name = "bumping 只轉傳 6.12.0 的參數", from = "    return function(...)\n        epoch = epoch + 1\n        return fn(...)",
            to = "    return function(self, a, b, c, d, e)\n        epoch = epoch + 1\n        return fn(self, a, b, c, d, e)" },
        { name = "不包 controlDevice", from = "for _, k in ipairs(bump) do cls[k] = bumping(cls[k]) end",
            to = "for _, k in ipairs(bump) do if k ~= \"controlDevice\" then cls[k] = bumping(cls[k]) end end" },
        { name = "不包 controlDeviceGroup", from = "for _, k in ipairs(bump) do cls[k] = bumping(cls[k]) end",
            to = "for _, k in ipairs(bump) do if k ~= \"controlDeviceGroup\" then cls[k] = bumping(cls[k]) end end" },
        { name = "不包 removePowerCoverage", from = "for _, k in ipairs(bump) do cls[k] = bumping(cls[k]) end",
            to = "for _, k in ipairs(bump) do if k ~= \"removePowerCoverage\" then cls[k] = bumping(cls[k]) end end" },
        { name = "不包 updateGenerator", from = "for _, k in ipairs(bump) do cls[k] = bumping(cls[k]) end",
            to = "for _, k in ipairs(bump) do if k ~= \"updateGenerator\" then cls[k] = bumping(cls[k]) end end" },
        { name = "形狀檢查不看 updateDrain", from = 'type(cls.updateDrain) == "function" and type(cls.shouldDrain)', to = 'type(cls.shouldDrain)' },
        { name = "形狀檢查不看 shouldDrain", from = ' and type(cls.shouldDrain) == "function"', to = "" },
        { name = "形狀檢查不看 getIsoObject", from = 'type(cls.getIsoObject) == "function" and type(coroutine)', to = "type(coroutine)" },
        { name = "形狀檢查不看要包的方法", from = "    for _, k in ipairs(bump) do shaped = shaped and type(cls[k]) == \"function\" end\n", to = "" },
        { name = "類別形狀不對仍裝包裝", from = "    if shaped then\n", to = "    if true then\n" },
        { name = "預掃開頭不看 M.prescan／停用", from = "    if not M.prescan or prescanOff then return true end\n", to = "" },
        { name = "hooked 不計", from = "pass.hooked = pass.hooked + 1   --", to = "pass.hooked = pass.hooked   --" },
        { name = "hooked 只在有 job 時累計", from = "        pass.hooked = pass.hooked + 1   --",
            to = "        if pass.pre[self] then pass.hooked = pass.hooked + 1 end   --" },
        { name = "停用看 used 不看 hooked", from = "p.scans >= 3 and p.hooked == 0", to = "p.scans >= 3 and p.used == 0" },
        { name = "miss 不歸零", from = "    else\n        miss = 0\n", to = "" },
        { name = "miss 只在 hooked>0 歸零", from = "    else\n        miss = 0\n", to = "    elseif p.hooked > 0 then\n        miss = 0\n" },
        { name = "miss 門檻改 1", from = "if miss >= 3 then", to = "if miss >= 1 then" },
        { name = "預掃都沒用上也不停用", from = "        if miss >= 3 then disable(\"PSR no longer bills drains through PowerBank:updateDrain\") end\n", to = "" },
        { name = "補跑也設預掃 deadline", from = "p.dead, p.from = not all and t0 + M.budgetMs or nil, t0", to = "p.dead, p.from = t0 + M.budgetMs, t0" },
        { name = "補跑也換 getSquare", from = "if deadline then getSquare = probe end", to = "getSquare = probe" },
        { name = "補跑作廢半途的掃描重來", from = "(job.iso ~= iso or not sameList(job.man, m))", to = "(job.iso ~= iso or not sameList(job.man, m) or not p.dead)" },
        { name = "resume 之後不換回 getSquare", from = "    getSquare = real\n    job.ok, job.err = ok, err", to = "    job.ok, job.err = ok, err" },
        { name = "prescan 裡沒有換回 getSquare 的保險", from = "    if getSquare == probe then getSquare = real; disable(\"getSquare left swapped\") end", to = "" },
        { name = "拿掉 run 開頭的保險", from = "    if getSquare == probe then getSquare = real; disable(\"getSquare left swapped\") end\n    local p = pass",
            to = "    local p = pass" },
        { name = "累計不加", from = "    total.scans, total.used, total.dropped = total.scans + p.scans, total.used + p.used, total.dropped + p.dropped\n", to = "" },
        { name = "累計只記最後一輪", from = "total.scans, total.used, total.dropped = total.scans + p.scans, total.used + p.used, total.dropped + p.dropped",
            to = "total.scans, total.used, total.dropped = p.scans, p.used, p.dropped" },
        { name = "拿掉 guard（只包一層 pcall）", from = "pcall(guard, job, p.dead, p.from)", to = "pcall(slice, job, p.dead, p.from)" },
        { name = "guard 不包 pcall(slice)", from = "local ok, err = pcall(slice, job, deadline, t0)", to = "local ok, err = true, slice(job, deadline, t0)" },
        { name = "不補外層的錯誤訊息", from = "    if job.ok == nil then job.err = okG and b or a end", to = "" },
        { name = "外層錯誤訊息取錯值", from = "job.err = okG and b or a", to = "job.err = a" },
        { name = "不看 stuck（yield 失敗的結果照用）", from = "if job.ok and job.fin and not stuck then", to = "if job.ok and job.fin then" },
        { name = "probe 永不 yield", from = "            coroutine.yield()\n", to = "" },
        { name = "預掃不管時鐘倒退", from = "if now >= dead or now < from then", to = "if now >= dead then" },
        { name = "掃完不看預算就結算", from = "return not over()   -- 掃完", to = "return true   -- 掃完" },
        { name = "預掃前就標成已結算", from = "            for i = 1, n do\n                if not prescan(",
            to = "            for k in pairs(ks) do done[k] = true end\n            for i = 1, n do\n                if not prescan(" },
        { name = "預掃沒完不退回成員", from = "                    entry.j = entry.j - 1\n", to = "" },
        { name = "updateNetwork 丟錯後 settling 不歸位", from = "            settling = false\n", to = "" },
        { name = "收尾不清 p.pre", from = "p.q, p.done, p.sys, p.st, p.report, p.pre, p.redo = nil, nil, nil, nil, nil, nil, nil",
            to = "p.q, p.done, p.sys, p.st, p.report, p.redo = nil, nil, nil, nil, nil, nil" },
        { name = "收尾不清 p.redo", from = "p.q, p.done, p.sys, p.st, p.report, p.pre, p.redo = nil, nil, nil, nil, nil, nil, nil",
            to = "p.q, p.done, p.sys, p.st, p.report, p.pre = nil, nil, nil, nil, nil, nil" },
        { name = "預掃 deadline 不跟 M.budgetMs", from = "t0 + M.budgetMs or nil", to = "t0 + BUDGET_MS or nil" },
        { name = "ready 不看 fin", from = "if job.ok and job.fin and not stuck then", to = "if job.ok and not stuck then" },
        { name = "fin 設在 upDrain 之前", from = "function() upDrain(m); job.fin = true end", to = "function() job.fin = true; upDrain(m) end" },
        { name = "失敗訊息沒有預設", from = ' or "scan stopped before finishing"', to = "" },
    }
    -- 有的突變會讓 probe 包住自己（return real(...) 是 tail call，不會 stack overflow）而永遠不返回：
    -- 指令數（主執行緒加每個 coroutine；新 coroutine 不會繼承 hook，要各自掛）超過上限就一路丟錯，記成 RUNAWAY（也算抓到）。
    -- 上限要遠高於未突變的一輪：先用同一個 hook 跑一次原碼對照，跑不完或餘量不到一半就整個突變表不可信
    local LIMIT, STEP = 500, 1000000
    local function bounded()
        local budget, runaway, create = LIMIT, false, coroutine.create
        local function hook()
            budget = budget - 1
            if budget <= 0 then runaway = true; error("突變跑不完（指令數超過上限）") end
        end
        coroutine.create = function(f)
            local co = create(f)
            debug.sethook(co, hook, "", STEP)
            return co
        end
        debug.sethook(hook, "", STEP)
        local ok, err = pcall(suite)
        debug.sethook()
        coroutine.create = create
        return ok, err, runaway, budget
    end
    local keepPass, keepFail = pass, fail
    pass, fail, quiet = 0, 0, true
    local baseOk, baseErr, baseRunaway, baseLeft = bounded()
    local baseFail = fail
    pass, fail, quiet = keepPass, keepFail, false
    rawPrint(string.format("== 突變（每個都應至少讓一項 FAIL）；原碼在同一個 hook 下用掉 %d／%d 單位（每單位 %d 條指令）",
        LIMIT - baseLeft, LIMIT, STEP))
    check("突變執行器對照：原碼在指令數上限下跑完、0 FAIL、用量不到上限一半（" .. tostring(baseErr or "ok") .. "）",
        baseOk and not baseRunaway and baseFail == 0 and LIMIT - baseLeft < LIMIT / 2)
    local survived, killedN, runawayN = 0, 0, 0
    for _, m in ipairs(mutants) do
        keepPass, keepFail = pass, fail
        MUTATION, quiet = m, true
        pass, fail = 0, 0
        local ok, err, runaway
        if readFile(PATCH):find(m.from, 1, true) then ok, err, runaway = bounded() else ok, err = true, "突變片段不在原始碼中" end
        local tag
        if runaway then
            tag, runawayN = "RUNAWAY", runawayN + 1
        elseif err ~= "突變片段不在原始碼中" and ((not ok) or fail > 0) then
            tag, killedN = "KILLED ", killedN + 1
        else
            tag, survived = "SURVIVED", survived + 1
        end
        rawPrint(string.format("  %s  %s（%s）", tag, m.name, err and ("錯誤：" .. tostring(err)) or (fail .. " 項 FAIL")))
        pass, fail, MUTATION, quiet = keepPass, keepFail, nil, false
    end
    rawPrint(string.format("== 突變 %d 個：KILLED %d、RUNAWAY %d、SURVIVED %d", #mutants, killedN, runawayN, survived))
    check("所有突變都被抓到", survived == 0)
end

rawPrint(string.format("結果：%d PASS，%d FAIL", pass, fail))
os.exit(fail == 0 and 0 or 1)
