-- 離線測試：PSR 整點結算分幀補丁（MSP_PsrHourlySpread）。載入「未修改的」上游 PowerBankSystem_Shared.lua 與
-- PowerBankSystem_Server.lua（本機 Steam 訂閱副本），同一個假世界各跑一次「上游原樣」與「補丁」，比對每次 updateNetwork
-- 收到的成員與參數、每個 bank 一輪結算幾次、R-86 log，並涵蓋輪中改連線／拆 bank、疊輪、預算、錯誤、上游形狀與安裝條件。
--   lua scripts/test_psr_hourly_spread.lua             行為與邊界
--   lua scripts/test_psr_hourly_spread.lua --mutants   另對補丁植入錯誤，確認測試抓得到
-- updateNetwork 換成 spy（記錄成員座標與參數、模擬備援發電機的每小時判定、推進假時鐘、累加 scanStat）。
-- 電量沒有任何一層比對：「電量與上游相同」是由成員、參數、次數相同推得（上游結算時會再讀當下天氣，晚幾秒結算可能不同）。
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
do -- 全 MOD 只有 updatePowerbanks 一處呼叫 updateNetwork（不然延後的只是其中一條路徑）
    local calls = {}
    local listing = io.popen('dir /b /s "' .. ROOT:gsub("/", "\\") .. '*.lua" 2>nul')
    for path in listing:lines() do
        local n = 0
        for line in readFile(path):gmatch("[^\n]+") do
            local code = line:gsub("%-%-.*$", "")
            for _ in code:gmatch("[:%.]updateNetwork%(") do n = n + 1 end
            if code:find("function PBSystem:updateNetwork(", 1, true) then n = n - 1 end
        end
        if n > 0 then calls[#calls + 1] = path .. " ×" .. n end
    end
    listing:close()
    if #calls ~= 1 or not calls[1]:find("PowerBankSystem_Server.lua ×1", 1, true) then
        error("上游前提不成立：updateNetwork 的呼叫點不只 updatePowerbanks 一處：" .. table.concat(calls, "; "))
    end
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

-- ===== 假引擎 =====
local clock, tickNo, fireErrors, climate, jsys, modules, sources
local calls, settled, cost, failAt, rewind, gen, genArg, mirror, worldHours, leadCost
local PBS, PB, M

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

-- o.patch："before"（預設）／"after"／"twice"／"none"；o.mods；o.server；o.slim；o.chargeFreq；o.transform；o.instanceFirst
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
    unpack = table.unpack
    SGlobalObjects = { registerSystem = function() jsys = newJSystem(); return jsys end }
    modules = {}
    sources = {
        -- PSR/Utilities 頂層只被拿來建物件、存常數（delayedProcess:new 等）；結算路徑用不到，給什麼都接得住的空殼
        ["PSR/Utilities"] = function() return permissive() end,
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
            -- 照上游 saveData：把 Lua bank 的欄位抄到 IsoObject 的 modData 並傳給客戶端；這裡只記 lastHour
            function P:saveData() mirror[key(self)] = self.lastHour end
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
    if PBS then
        PBS.updateNetwork = spy
        PBS.MSP_testDirect = spy
    end
end

local function inst() return PBS.instance end
local function place(x, y, z)
    local pb = inst():wrapGlobalObject(jsys:newObject(x, y, z))
    pb.on, pb.PSR_linkedBanks = true, {}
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
end

rawPrint("== PSR 整點結算分幀")
suite()

if arg and arg[1] == "--mutants" then
    local mutants = {
        { name = "不濾本輪已結算的成員", from = "if not done[k] then", to = "if true then" },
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
    }
    rawPrint("== 突變（每個都應至少讓一項 FAIL）")
    local survived = 0
    for _, m in ipairs(mutants) do
        local keepPass, keepFail = pass, fail
        MUTATION, quiet = m, true
        pass, fail = 0, 0
        local ok, err
        if readFile(PATCH):find(m.from, 1, true) then ok, err = pcall(suite) else ok, err = true, "突變片段不在原始碼中" end
        local killed = err ~= "突變片段不在原始碼中" and ((not ok) or fail > 0)
        rawPrint(string.format("  %s  %s（%s）", killed and "KILLED " or "SURVIVED", m.name,
            err and ("錯誤：" .. tostring(err)) or (fail .. " 項 FAIL")))
        if not killed then survived = survived + 1 end
        pass, fail, MUTATION, quiet = keepPass, keepFail, nil, false
    end
    check("所有突變都被抓到", survived == 0)
end

rawPrint(string.format("結果：%d PASS，%d FAIL", pass, fail))
os.exit(fail == 0 and 0 or 1)
