-- 離線測試：有裝甲程式的車拿取引擎零件（MSP_DamnEngineSalvage）。載入「未修改的」原版
--   shared/Vehicles/TimedActions/ISTakeEngineParts.lua（遊戲本體，PZ_GAME_LUA_DIR 可改）與 damnlib <不高於 42.23 的最大版本目錄>
--   的 server/DAMN_Server.lua、server/Commands/DAMN_Armor.lua（本機 Steam 訂閱副本，PZ_WORKSHOP_DIR 可改），加上本 repo 的裝甲守衛
--   MSP_DamnArmorCommandGuard.lua（補丁從它讀 ARMOR、FLOOR、recent）。第一次拿取、一般車這些正常流程和「沒有本補丁」比對（差分），
--   其他情境只斷言補丁自己的結果。
-- 假引擎：計時動作的 complete 由測試直接呼叫（伺服器在動作時間到時呼叫，NetTimedAction.java:131-139）；OnClientCommand 由測試觸發。
-- 客戶端裝甲程式換成假行為（opts.floor、opts.restore），客戶端那份零件資料只在 deliver() 時收到伺服器 transmitPartModData 的內容。
--   lua scripts/test_damn_engine_salvage.lua             行為與邊界
--   lua scripts/test_damn_engine_salvage.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local GAME_LUA = os.getenv("PZ_GAME_LUA_DIR") or "D:/SteamLibrary/steamapps/common/ProjectZomboid/media/lua"
local WS = (os.getenv("PZ_WORKSHOP_DIR") or "D:/SteamLibrary/steamapps/workshop/content/108600") .. "/"
local ROOT = WS .. "3171167894/mods/damnlib/"
local MEDIA = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/damnlib/"
local PATCH = MEDIA .. "MSP_DamnEngineSalvage.lua"
local GUARD = MEDIA .. "MSP_DamnArmorCommandGuard.lua"
local VANILLA = GAME_LUA .. "/shared/Vehicles/TimedActions/ISTakeEngineParts.lua"

local VERSION = U.pick(ROOT)
local LUA = ROOT .. VERSION .. "/media/lua/"
local UPSTREAM = { "server/DAMN_Server.lua", "server/Commands/DAMN_Armor.lua" }
local SRC = { vanilla = U.readFile(VANILLA), guard = U.readFile(GUARD) }
for _, f in ipairs(UPSTREAM) do SRC[f] = U.readFile(LUA .. f) end

local P19A, M577, M911, SUBURBAN, CAR = "Base.86oshkoshUSMC", "Base.lockMartM577", "Base.82oshkoshM911", "Base.87chevySuburban", "Base.CarNormal"
local MARK = "msp:engineHarvested"

local pass, fail = 0, 0
local rawPrint, realPcall, realError = print, pcall, error
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, active, side, now, vehicles, innerMode, innerCalls
function print(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    printed[#printed + 1] = table.concat(parts, " ")
end
local function printedMatching(text)
    local n = 0
    for _, line in ipairs(printed) do if line:find(text, 1, true) then n = n + 1 end end
    return n
end
Events = setmetatable({}, { __index = function(_, name)
    return { Add = function(fn)
        handlers[name] = handlers[name] or {}
        table.insert(handlers[name], fn)
    end }
end })
local function fire(name, ...) for _, fn in ipairs(handlers[name] or {}) do fn(...) end end
function isClient() return side == "client" end
function isServer() return side == "server" end
function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
function getVehicleById(id) return vehicles[id] end
function getTimestampMs() return now end
GameTime = { getServerTimeMills = function() return now end }
Vector2f = { new = function() return {} end }
function instanceof(o, class) return type(o) == "table" and o.class == class end
function require() end
function getText(key) return key end
Perks = { Mechanics = "Mechanics" }
Metabolics = { MediumWork = 1 }
IsoObjectChange = { MECHANIC_ACTION_DONE = "MECHANIC_ACTION_DONE" }
function getGameTime() return { getCalender = function() return { getTimeInMillis = function() return 0 end } end } end
-- condForPart = ZombRand(condForPart / 3, condForPart)：技工比門檻高 6 級時是 ZombRand(4.67, 14)，這裡固定回最小值 4
function ZombRand(a) return math.floor(a) end
function sendAddItemsToContainer() end
function addXp(chr, _, amount) chr.xp = chr.xp + amount end
ISBaseTimedAction = {}
function ISBaseTimedAction:derive(name)
    local cls = setmetatable({ Type = name }, { __index = self })
    cls.__index = cls
    return cls
end
function ISBaseTimedAction.new(cls, character) return setmetatable({ character = character }, cls) end

local function newVehicle(id, script, conds, x, y)
    local v = { parts = {}, order = {}, class = "BaseVehicle", sent = {}, clientMd = {}, modTransmits = 0 }
    function v:getId() return id end
    function v:getSqlId() return 7000 + id end -- 存檔編號，和連線用的 getId() 不同
    function v:getMechanicalID() return "m" .. id end
    function v:getScript()
        return { getFullName = function() return script end, getEngineRepairLevel = function() return 4 end }
    end
    function v:getPartById(pid) return self.parts[pid] end
    function v:getPartCount() return #self.order end
    function v:getPartByIndex(i) return self.order[i + 1] end
    function v:transmitPartCondition() end
    -- 伺服器標記下次送出（BaseVehicle.java:8264-8271）：送的是送出當下的內容，deliver() 才到客戶端
    function v:transmitPartModData(part) self.modTransmits = self.modTransmits + 1 self.sent[part:getId()] = true end
    function v:getX() return x end
    function v:getY() return y end
    function v:getZ() return 0 end
    function v:getMovingSquare() return { getZ = function() return 0 end } end
    function v:getClosestPointOnExtents(px, py)
        local dx, dy = math.max(math.abs(px - x) - 1, 0), math.max(math.abs(py - y) - 1, 0)
        return dx * dx + dy * dy
    end
    local names = {}
    for pid in pairs(conds) do names[#names + 1] = pid end
    table.sort(names)
    for _, pid in ipairs(names) do
        local part = { cond = conds[pid], modData = {}, class = "VehiclePart" }
        function part:getId() return pid end
        function part:getVehicle() return v end
        function part:getCondition() return self.cond end
        function part:setCondition(c)
            assert(type(c) == "number", "setCondition 收到非數字")
            self.cond = math.max(0, math.min(100, math.floor(c)))
        end
        function part:getModData() return self.modData end
        function part:getInventoryItem() return nil end
        function part:getMechanicSkillInstaller() return 0 end
        function part:doInventoryItemStats() end
        v.parts[pid] = part
        v.order[#v.order + 1] = part
        v.clientMd[pid] = {}
    end
    vehicles[id] = v
    return v
end
local function newPlayer(name, x, y, level)
    local p = { vehicle = nil, x = x, y = y, xp = 0, parts = 0, mech = {}, changes = 0, level = level or 10 }
    function p:getUsername() return name end
    function p:getVehicle() return self.vehicle end
    function p:getX() return self.x end
    function p:getY() return self.y end
    function p:getZ() return 0 end
    function p:getPerkLevel() return self.level end
    function p:getInventory()
        local owner = self
        return {
            AddItems = function(_, _, n) owner.parts = owner.parts + n return { n = n } end,
            getCountType = function(_, item)
                assert(item == "Base.EngineParts", "數了別的物品：" .. tostring(item))
                return owner.parts
            end,
        }
    end
    function p:sendObjectChange() self.changes = self.changes + 1 end
    function p:addMechanicsItem(key) self.mech[key] = true end
    function p:getMechanicsItem(key) return self.mech[key] end
    return p
end
local WRENCH = { getID = function() return 7 end }

-- 送出的零件資料到客戶端（玩家走到車門的那幾秒）
local function deliver(v)
    for pid in pairs(v.sent) do
        local copy = {}
        for k, val in pairs(v.parts[pid].modData) do copy[k] = val end
        v.clientMd[pid] = copy
    end
    v.sent = {}
end
local function send(p, command, v, args)
    args = args or {}
    args._vehicleId = v:getId()
    fire("OnClientCommand", "that_damn_lib", command, p, args)
end
-- 客戶端裝甲程式：opts.floor＝固定下限；opts.restore＝照客戶端那份 saveCond 補回
local function armorTick(p, v, opts)
    local engine = v.parts.Engine
    local target = math.max(opts.floor or 0, opts.restore and tonumber(v.clientMd.Engine.saveCond) or 0)
    if target > engine:getCondition() then send(p, "updatePartConditions", v, { conditions = { Engine = target } }) end
end
local function enter(p, v, opts)
    p.vehicle, p.x, p.y = v, v:getX(), v:getY()
    send(p, "savePartsCondition", v)
    armorTick(p, v, opts)
    deliver(v)
    send(p, "savePartsCondition", v)
end
local function exit(p, v) p.vehicle, p.x = nil, v:getX() + 1.5 end

-- 拿取引擎零件：回傳 complete 的回傳值、拿到幾個、經驗
local function take(p, v, item)
    local a = ISTakeEngineParts:new(p, v.parts.Engine, item == nil and WRENCH or item or nil, 100)
    local parts0, xp0 = p.parts, p.xp
    local r = a:complete()
    return { r = r, got = p.parts - parts0, xp = p.xp - xp0, cond = v.parts.Engine:getCondition() }
end
-- 拿零件後跑完 damnlib 的同步流程，回傳拿的結果與最後的引擎耐久（沒有本補丁時只用第 1 次和原版比對）
local function round(p, v, opts)
    local t = take(p, v)
    deliver(v)
    enter(p, v, opts)
    exit(p, v)
    t.after = v.parts.Engine:getCondition()
    return t
end

local MUTATION
local function loadPatch()
    local source = U.readFile(PATCH)
    if MUTATION then
        local from, to = MUTATION[1], MUTATION[2]
        local s, e = source:find(from, 1, true)
        assert(s, "突變找不到原文：" .. from)
        source = source:sub(1, s - 1) .. to .. source:sub(e + 1)
    end
    assert(load(source, "@" .. PATCH))()
end

-- opts.patch：載入本補丁；opts.mods／side：啟用的 MOD 與哪一側；opts.noGuard：不載裝甲守衛
-- 內層：原版 complete 外面先包一層「修正包式」的測試層（innerMode："refuse" 回 false、"error" 丟錯、"errorAfter" 原版跑完才丟錯）
local vanillaComplete, layer
local function reset(opts)
    opts = opts or {}
    handlers, printed, vehicles, now, innerMode, innerCalls = {}, {}, {}, 1000000, nil, 0
    active = opts.mods or { damnlib = true, MinidoracatServerPatchFor42 = true }
    side = opts.side or "server"
    DAMN, MSP_DamnArmorCommandGuard, MSP_DamnEngineSalvage, ISTakeEngineParts = nil, nil, nil, nil
    DAMN = { log = function() end, logArray = function() end, BackCompat = { migrateModData = function() end },
        Parts = { fixPropanePartCondition = function() end } }
    for _, f in ipairs(UPSTREAM) do assert(load(SRC[f], "@" .. LUA .. f))() end
    assert(load(SRC.vanilla, "@" .. VANILLA))()
    vanillaComplete = ISTakeEngineParts.complete
    layer = function(self)
        innerCalls = innerCalls + 1
        if innerMode == "refuse" then return false end
        if innerMode == "error" then error("inner boom") end
        local r = vanillaComplete(self)
        if innerMode == "errorAfter" then error("after boom") end
        return r
    end
    ISTakeEngineParts.complete = layer
    if not opts.noGuard then assert(load(SRC.guard, "@" .. GUARD))() end
    if opts.patch then loadPatch() end
    fire("OnInitGlobalModData", true)
end

-- 一組情境：沒有本補丁與加本補丁各跑一次，回傳 { raw = 結果, patched = 結果 }
local function both(fn)
    local out = {}
    for _, mode in ipairs({ "raw", "patched" }) do
        reset({ patch = mode == "patched" })
        out[mode] = fn()
    end
    return out
end
local function same(a, b) return a.r == b.r and a.got == b.got and a.xp == b.xp and a.cond == b.cond end

local function suite()
    -- 1. 前提（失敗＝原版或 damnlib 改了，照 upstream.json damnlib 的 recheck 重核）
    reset()
    local v = newVehicle(1, CAR, { Engine = 60 }, 100, 100)
    local p = newPlayer("alice", 100, 103)
    local t = take(p, v)
    check("前提：原版 complete 依拿之前的耐久給零件（60 → 15 個）、引擎歸 0、回 true", t.r == true and t.got == 15 and t.cond == 0)
    t = take(p, v, false)
    check("前提：原版 complete 沒有扳手時回 false", t.r == false)
    v = newVehicle(2, P19A, { Engine = 60, GasTank = 30 }, 100, 100)
    p.vehicle = v
    send(p, "savePartsCondition", v)
    check("前提：damnlib 上車存的兩個欄位是伺服器現值", v.parts.Engine.modData.saveCond == 60
        and v.parts.Engine.modData["damn:savedCondition"] == 60 and v.modTransmits == 2)
    local engines, bad = 0, {}
    for script, t in pairs(MSP_DamnArmorCommandGuard.FLOOR) do
        if t.Engine ~= nil then
            engines = engines + 1
            if not (type(t.Engine) == "number" and t.Engine > 0) then bad[#bad + 1] = script end
        end
    end
    check("前提：守衛 FLOOR 表的引擎下限都是正數（本補丁只認數字）", engines > 0 and #bad == 0)
    local r

    -- 2. 安裝
    reset({ patch = true })
    local g = MSP_DamnEngineSalvage
    check("安裝：OnInitGlobalModData 時包上、內層是原本的 complete、印一行 installed", g ~= nil and ISTakeEngineParts.complete == g.wrapper
        and g.inner == layer and #printed == 2 and printedMatching("[MinidoracatServerPatchFor42][damnlib] engine salvage guard installed") == 1)
    fire("OnInitGlobalModData", false)
    check("安裝：再觸發一次不重包", ISTakeEngineParts.complete == g.wrapper and MSP_DamnEngineSalvage == g and #printed == 2)
    local fresh = function(self) return vanillaComplete(self) end
    ISTakeEngineParts.complete = fresh
    fire("OnInitGlobalModData", false)
    check("安裝：complete 被換掉（重新載入）時包新的那個，不包到自己的包裝",
        MSP_DamnEngineSalvage.inner == fresh and ISTakeEngineParts.complete == MSP_DamnEngineSalvage.wrapper)
    reset({ patch = true, mods = { ["\\damnlib"] = true } })
    check("安裝：mod id 帶反斜線也認得", MSP_DamnEngineSalvage ~= nil and ISTakeEngineParts.complete == MSP_DamnEngineSalvage.wrapper)
    for _, case in ipairs({ { "單機", "sp", { damnlib = true } }, { "damnlib 缺席", "server", { MinidoracatServerPatchFor42 = true } } }) do
        handlers, printed = {}, {}
        side, active = case[2], case[3]
        ISTakeEngineParts, MSP_DamnEngineSalvage = { complete = layer }, nil
        loadPatch()
        check("安裝：" .. case[1] .. "不註冊事件、不設全域表、不印 log",
            next(handlers) == nil and MSP_DamnEngineSalvage == nil and #printed == 0 and ISTakeEngineParts.complete == layer)
    end
    handlers, printed, side, active = {}, {}, "server", { damnlib = true }
    ISTakeEngineParts, MSP_DamnEngineSalvage = nil, nil
    loadPatch()
    fire("OnInitGlobalModData", true)
    check("安裝：沒有 ISTakeEngineParts 時印 NOT installed、不設全域表", MSP_DamnEngineSalvage == nil
        and printedMatching("engine salvage guard NOT installed") == 1 and printedMatching("engine salvage guard installed") == 0)

    -- 3. 固定下限的車：第 1 次照原版，之後只算高於下限的部分
    for _, c in ipairs({ { P19A, 19 }, { M577, 25 } }) do
        local script, floor = c[1], c[2]
        r = both(function()
            local car = newVehicle(1, script, { Engine = 60 }, 100, 100)
            car.parts.Engine.modData.saveCond = 60
            local a = newPlayer("alice", 100, 103)
            local out = { round(a, car, { floor = floor }) }
            out.mark = car.parts.Engine.modData[MARK]
            if MSP_DamnEngineSalvage then
                out[2] = round(a, car, { floor = floor })
                out[3] = round(a, car, { floor = floor })
            end
            out.lines = printedMatching("engine salvage refused " .. script .. " Engine " .. floor .. " (floor " .. floor .. ") by alice")
            return out
        end)
        check(script .. "：第 1 次和原版相同（60 → 15 個、經驗相同、引擎歸 0）", same(r.raw[1], r.patched[1]) and r.patched[1].got == 15)
        check(script .. "：拿完後引擎記標記，上車存檔後還在", r.patched.mark == true and r.raw.mark == nil)
        check(script .. "：上車後引擎在下限 " .. floor, r.patched[1].after == floor and r.patched[3].after == floor)
        check(script .. "：第 2、3 次回 false、沒有零件、沒有經驗、引擎留在下限", r.patched[2].r == false and r.patched[2].got == 0
            and r.patched[2].xp == 0 and r.patched[2].cond == floor and r.patched[3].r == false and r.patched[3].got == 0 and r.patched[3].cond == floor)
        check(script .. "：拒絕印 log（第 1 次）", r.patched.lines == 1)
    end
    reset({ patch = true })
    v = newVehicle(1, P19A, { Engine = 60, GasTank = 30 }, 100, 100)
    v.parts.Engine.modData.saveCond, v.parts.Engine.modData["damn:savedCondition"] = 60, 60
    p = newPlayer("alice", 100, 103)
    t = take(p, v)
    deliver(v)
    local md = v.parts.Engine.modData
    check("拿完當下：saveCond、damn:savedCondition 都是 0、標記 true、送出一次、客戶端那份是 0", md.saveCond == 0
        and md["damn:savedCondition"] == 0 and md[MARK] == true and v.modTransmits == 1 and v.clientMd.Engine.saveCond == 0)

    -- 4. 修好後再拿：只算高於下限的部分；門檻在可拿的部分 > 10
    reset({ patch = true })
    v = newVehicle(1, P19A, { Engine = 60 }, 100, 100)
    p = newPlayer("alice", 100, 103)
    round(p, v, { floor = 19 })
    local results = {}
    for _, c in ipairs({ 60, 30, 29, 19 }) do
        v.parts.Engine:setCondition(c)
        local calls = innerCalls
        results[c] = take(p, v)
        results[c].inner = innerCalls - calls
    end
    reset()
    -- 對照組也已經拿過這台車一次（原版只在第一次給額外經驗：mechanics item 「…3」）
    local ref = newVehicle(9, CAR, { Engine = 41 }, 100, 100)
    local bob = newPlayer("bob", 100, 103)
    bob.mech["m93"] = true
    local refT = take(bob, ref)
    ref.parts.Engine:setCondition(11)
    local refT11 = take(bob, ref)
    check("修好後：60 只算 41（和原版拿 41 相同：10 個、經驗相同）、引擎歸 0", results[60].got == refT.got and results[60].got == 10
        and results[60].xp == refT.xp and results[60].cond == 0)
    check("門檻：30 可拿 11 → 照拿（和原版拿 11 相同）", results[30].got == refT11.got and results[30].got == 2
        and results[30].xp == refT11.xp and results[30].cond == 0)
    check("門檻：29 可拿 10 → 拒絕、不呼叫內層、耐久不變", results[29].r == false and results[29].got == 0 and results[29].xp == 0
        and results[29].inner == 0 and results[29].cond == 29)
    check("門檻：19 → 拒絕、不呼叫內層", results[19].r == false and results[19].inner == 0 and results[19].cond == 19)

    -- 5. 補回基準的車：拿完後只補到下限
    r = both(function()
        local car = newVehicle(1, M911, { Engine = 80 }, 100, 100)
        car.parts.Engine.modData.saveCond = 80
        car.clientMd.Engine.saveCond = 80
        local a = newPlayer("alice", 100, 103)
        local out = { round(a, car, { floor = 19, restore = true }) }
        if MSP_DamnEngineSalvage then out[2] = round(a, car, { floor = 19, restore = true }) end
        return out
    end)
    check("補回基準＋下限：第 1 次照原版（20 個），上車後只補到 19、第 2 次拒絕", same(r.raw[1], r.patched[1])
        and r.patched[1].got == 20 and r.patched[1].after == 19 and r.patched[2].r == false and r.patched[2].got == 0)
    -- 沒有下限、只會補回基準的車（車種在 ARMOR、FLOOR 沒有 Engine）
    r = both(function()
        local car = newVehicle(1, SUBURBAN, { Engine = 80 }, 100, 100)
        car.parts.Engine.modData.saveCond = 80
        car.clientMd.Engine.saveCond = 80
        local a = newPlayer("alice", 100, 103)
        local out = { round(a, car, { restore = true }) }
        if MSP_DamnEngineSalvage then out[2] = round(a, car, { restore = true }) end
        out.mark = car.parts.Engine.modData[MARK]
        return out
    end)
    check("只補回基準：第 1 次照原版，上車後引擎留在 0", same(r.raw[1], r.patched[1]) and r.patched[1].after == 0 and r.patched.mark == true)
    check("只補回基準：第 2 次沒有下限可扣，交給原版（0 耐久給 0 個）", r.patched[2].got == 0)

    -- 6. 車上另一位玩家剛存過基準：拿完後守衛不再用那份舊基準
    r = both(function()
        local car = newVehicle(1, M911, { Engine = 50, GasTank = 20 }, 100, 100)
        local md = car.parts.Engine.modData
        md.saveCond, car.parts.GasTank.modData.saveCond = 80, 70
        car.clientMd.Engine.saveCond, car.clientMd.GasTank.saveCond = 80, 70
        local rider, taker = newPlayer("rider", 100, 100), newPlayer("taker", 100, 103)
        rider.vehicle = car
        send(rider, "savePartsCondition", car) -- 守衛記下 Engine 80、GasTank 70 這兩筆舊基準
        local t1 = take(taker, car)
        if MSP_DamnEngineSalvage then -- 坐著的人送出拿之前的值
            send(rider, "updatePartConditions", car, { conditions = { Engine = 80, GasTank = 70 } })
        end
        return { t = t1, engine = car.parts.Engine:getCondition(), gas = car.parts.GasTank:getCondition() }
    end)
    check("剛上車的舊基準：第 1 次照原版", same(r.raw.t, r.patched.t))
    check("剛上車的舊基準：拿完後引擎留在 0", r.patched.engine == 0)
    check("剛上車的舊基準：其他零件的舊基準照用（油箱補回 70）", r.patched.gas == 70)

    -- 7. 非裝甲車：三輪都和沒有本補丁相同，零件資料不動
    r = both(function()
        local car = newVehicle(1, CAR, { Engine = 60 }, 100, 100)
        local a = newPlayer("alice", 100, 103)
        local out = { round(a, car, {}), round(a, car, {}), round(a, car, {}) }
        out.md = next(car.parts.Engine.modData)
        out.tx = car.modTransmits
        return out
    end)
    check("非裝甲車：三輪都和原版相同", same(r.raw[1], r.patched[1]) and same(r.raw[2], r.patched[2]) and same(r.raw[3], r.patched[3]))
    check("非裝甲車：零件資料沒有被寫、沒有送出", r.patched.md == nil and r.patched.tx == 0)

    -- 8. 內層沒拿成：耐久放回、資料不動
    for _, mode in ipairs({ "refuse", "error" }) do
        reset({ patch = true })
        v = newVehicle(1, P19A, { Engine = 60 }, 100, 100)
        md = v.parts.Engine.modData
        md[MARK], md.saveCond = true, 33
        p = newPlayer("alice", 100, 103)
        innerMode = mode
        local ok, res = realPcall(take, p, v)
        check("內層" .. (mode == "refuse" and "回 false" or "丟錯") .. "（已拿過、扣下限）：耐久放回 60、沒有零件、基準與送出不動",
            v.parts.Engine:getCondition() == 60 and p.parts == 0 and md.saveCond == 33 and v.modTransmits == 0
            and (mode == "refuse" and ok and res.r == false or mode == "error" and not ok and tostring(res):find("inner boom", 1, true) ~= nil))
    end
    reset({ patch = true })
    v = newVehicle(1, P19A, { Engine = 60 }, 100, 100)
    v.parts.Engine.modData.saveCond = 60
    innerMode = "refuse"
    t = take(newPlayer("alice", 100, 103), v)
    check("內層回 false（第 1 次）：耐久與資料都不動、不記標記", t.r == false and t.cond == 60
        and v.parts.Engine.modData[MARK] == nil and v.parts.Engine.modData.saveCond == 60)
    reset({ patch = true })
    v = newVehicle(1, P19A, { Engine = 60 }, 100, 100)
    v.parts.Engine.modData.saveCond = 60
    p = newPlayer("alice", 100, 103)
    innerMode = "errorAfter"
    local ok, err = realPcall(take, p, v)
    check("原版拿完才丟錯：錯誤照丟、基準照清、記標記", not ok and tostring(err):find("after boom", 1, true) ~= nil
        and p.parts == 15 and v.parts.Engine.modData.saveCond == 0 and v.parts.Engine.modData[MARK] == true)
    -- Kahlua：pcall 失敗回 false、訊息、堆疊（KahluaThread.java:1439-1445，42.23.0），error 第二參數是字串時當堆疊接上
    reset({ patch = true })
    v = newVehicle(1, P19A, { Engine = 60 }, 100, 100)
    v.parts.Engine.modData[MARK] = true
    innerMode = "error"
    local levels = {}
    pcall = function(f, ...)
        local res = table.pack(realPcall(f, ...))
        if res[1] then return table.unpack(res, 1, res.n) end
        return false, res[2], "KAHLUA-STACK", "exception"
    end
    error = function(msg, level) levels[#levels + 1] = level realError(msg, 0) end
    ok, err = realPcall(take, newPlayer("alice", 100, 103), v)
    pcall, error = realPcall, realError
    check("Kahlua：內層的錯誤連同堆疊字串轉丟", not ok and tostring(err):find("inner boom", 1, true) ~= nil
        and levels[#levels] == "KAHLUA-STACK" and v.parts.Engine:getCondition() == 60)

    -- 9. 交給內層原樣的情況
    reset({ patch = true })
    v = newVehicle(1, P19A, { Engine = 60 }, 100, 100)
    v.parts.Engine.modData[MARK] = true
    local calls = innerCalls
    t = take(newPlayer("alice", 100, 103), v, false)
    check("沒有扳手：交給內層（原版回 false）、耐久不變", t.r == false and innerCalls == calls + 1 and t.cond == 60)
    for _, case in ipairs({ { "讀不到裝甲守衛", nil }, { "裝甲守衛沒有 FLOOR 表", "noFloor" } }) do
        reset({ patch = true })
        if case[2] then MSP_DamnArmorCommandGuard.FLOOR = nil else MSP_DamnArmorCommandGuard = nil end
        v = newVehicle(1, P19A, { Engine = 19 }, 100, 100)
        v.parts.Engine.modData[MARK] = true
        p = newPlayer("alice", 100, 103)
        local okA, tA = realPcall(take, p, v)
        v.parts.Engine:setCondition(19)
        local okB = realPcall(take, p, v)
        check(case[1] .. "：交給內層原樣（19 → 4 個）、inactive 只印一次", okA and okB and tA.r == true and tA.got == 4 and tA.cond == 0
            and printedMatching("engine salvage guard inactive") == 1)
    end
    -- 不是引擎、型別不對：原樣交給內層（修正包在那裡擋），本補丁不丟錯、不寫資料
    reset({ patch = true })
    v = newVehicle(1, P19A, { Engine = 60, GasTank = 30 }, 100, 100)
    p = newPlayer("alice", 100, 103)
    innerMode = "refuse"
    calls = innerCalls
    v.parts.GasTank.getModData = function() error("part data read") end -- 本補丁不該讀非引擎零件的資料
    local okGas, rGas = realPcall(function()
        return ISTakeEngineParts:new(p, v.parts.GasTank, WRENCH, 100):complete()
    end)
    local okFake, rFake = realPcall(function() -- 不是零件、但取得到車（例如坐在車上的人）
        return ISTakeEngineParts:new(p, { getVehicle = function() return v end }, WRENCH, 100):complete()
    end)
    local okOrphan, rOrphan = realPcall(function() -- 是引擎、但取得的車不是車
        local orphan = { class = "VehiclePart", getId = function() return "Engine" end, getVehicle = function() return {} end }
        return ISTakeEngineParts:new(p, orphan, WRENCH, 100):complete()
    end)
    check("不是引擎的零件：交給內層、不讀零件資料、不送資料", okGas and rGas == false and v.parts.GasTank:getCondition() == 30
        and v.modTransmits == 0)
    check("零件或車的型別不對：交給內層、本補丁不丟錯", okFake and rFake == false and okOrphan and rOrphan == false
        and innerCalls == calls + 3)
    -- 耐久 0 的引擎（選單不給拿）：原版照跑，本補丁不記標記、不動基準
    reset({ patch = true })
    v = newVehicle(1, P19A, { Engine = 0 }, 100, 100)
    v.parts.Engine.modData.saveCond = 40
    t = take(newPlayer("alice", 100, 103), v)
    check("耐久 0 的引擎：交給原版、不記標記、基準不動", t.r == true and t.got == 0 and v.parts.Engine.modData[MARK] == nil
        and v.parts.Engine.modData.saveCond == 40 and v.modTransmits == 0)

    -- 10. 拿成紀錄：不分車種每次一行（車種、存檔編號、拿之前的耐久、實際拿到幾個、玩家）；沒拿成不記
    local TAKEN = "[MinidoracatServerPatchFor42][damnlib] engine parts taken: "
    for _, script in ipairs({ CAR, P19A }) do
        reset({ patch = true })
        v = newVehicle(3, script, { Engine = 60 }, 100, 100)
        p = newPlayer("alice", 100, 103)
        p.parts = 7 -- 身上原本就有的不算
        take(p, v)
        check("紀錄：" .. script .. " 拿成時一行，數量是這次拿到的 15 個",
            printed[#printed] == TAKEN .. script .. " vehicle=7003 engine=60 parts=15 by alice" and printedMatching(TAKEN) == 1)
        take(p, v)
        check("紀錄：" .. script .. " 引擎已是 0 時不記", printedMatching(TAKEN) == 1)
    end
    -- 內層回 false 或丟錯：結果原樣往外傳、不記（一般車、裝甲車、讀不到裝甲守衛三條路徑）
    for _, case in ipairs({ { CAR }, { P19A }, { P19A, "noGuard" } }) do
        for _, mode in ipairs({ "refuse", "error" }) do
            reset({ patch = true })
            if case[2] then MSP_DamnArmorCommandGuard = nil end
            v = newVehicle(3, case[1], { Engine = 60 }, 100, 100)
            innerMode = mode
            local ran, res = realPcall(take, newPlayer("alice", 100, 103), v)
            local passed = ran and res.r == false
            if mode == "error" then passed = not ran and tostring(res):find("inner boom", 1, true) ~= nil end
            check("紀錄：" .. case[1] .. (case[2] and "（讀不到守衛）" or "") .. " 內層" .. (mode == "refuse" and "回 false" or "丟錯")
                .. "時原樣往外傳、不記", passed and innerCalls == 1 and v.parts.Engine:getCondition() == 60 and printedMatching(TAKEN) == 0)
        end
    end
    -- 引擎耐久低、抽到的除數大時原版給 0 個，引擎照樣歸 0：照記 parts=0
    local realRand = ZombRand
    ZombRand = function(_, b) return math.ceil(b) - 1 end
    for _, script in ipairs({ CAR, P19A }) do
        reset({ patch = true })
        v = newVehicle(3, script, { Engine = 11 }, 100, 100)
        take(newPlayer("alice", 100, 103), v)
        check("紀錄：" .. script .. " 拿到 0 個也記", printedMatching(TAKEN .. script .. " vehicle=7003 engine=11 parts=0 by alice") == 1)
    end
    ZombRand = realRand
    reset({ patch = true })
    v = newVehicle(3, P19A, { Engine = 60 }, 100, 100)
    v.parts.Engine.modData[MARK] = true
    p = newPlayer("alice", 100, 103)
    take(p, v)
    check("紀錄：拿過、修好後再拿，記扣之前的耐久 60 與實際拿到的 10 個",
        printedMatching(TAKEN .. P19A .. " vehicle=7003 engine=60 parts=10 by alice") == 1)
    v.parts.Engine:setCondition(19)
    take(p, v)
    check("紀錄：被本補丁拒絕時只有拒絕那行", printedMatching(TAKEN) == 1 and printedMatching("engine salvage refused") == 1)
    reset({ patch = true })
    v = newVehicle(3, P19A, { Engine = 60 }, 100, 100)
    innerMode = "errorAfter"
    realPcall(take, newPlayer("alice", 100, 103), v)
    check("紀錄：拿完才丟錯照記", printedMatching(TAKEN .. P19A .. " vehicle=7003 engine=60 parts=15 by alice") == 1)
    reset({ patch = true })
    MSP_DamnArmorCommandGuard = nil
    v = newVehicle(3, P19A, { Engine = 60 }, 100, 100)
    take(newPlayer("alice", 100, 103), v)
    check("紀錄：讀不到裝甲守衛時照記", printedMatching(TAKEN .. P19A .. " vehicle=7003 engine=60 parts=15 by alice") == 1)

    -- 11. log 節流：每個玩家第 1、10、100…次
    reset({ patch = true })
    v = newVehicle(1, P19A, { Engine = 19 }, 100, 100)
    v.parts.Engine.modData[MARK] = true
    local z = newPlayer("zed", 100, 103)
    local lines = {}
    for i = 1, 100 do
        take(z, v)
        lines[i] = printedMatching("engine salvage refused")
    end
    check("節流：第 1、9、10、99、100 次後 log 為 1、1、2、2、3 行", lines[1] == 1 and lines[9] == 1 and lines[10] == 2
        and lines[99] == 2 and lines[100] == 3 and printedMatching("by zed (100 total)") == 1)
    take(newPlayer("yan", 100, 103), v)
    check("節流：各玩家分開算", printedMatching("by yan (1 total)") == 1)
end

rawPrint("== 有裝甲程式的車拿取引擎零件（damnlib " .. VERSION .. "）")
suite()

if arg and arg[1] == "--mutants" then
    local mutants = {
        { "第一次就扣下限", "local floor = md[MARK] and guard.FLOOR[script]", "local floor = guard.FLOOR[script]" },
        { "不扣下限", "            part:setCondition(cut) --", "            -- part:setCondition(cut) --" },
        { "門檻差一", "if cond - floor <= MIN_LEFT then", "if cond - floor < MIN_LEFT then" },
        { "不拒絕", "then return refuse(self, script, id, cond, floor) end", "then return inner(self) end" },
        { "沒拿成不放回", "            part:setCondition(cond)\n", "" },
        { "拿成也放回", "if cut ~= nil and after == cut then", "if cut ~= nil then" },
        { "不清 saveCond", "            md.saveCond = 0\n", "" },
        { "不清 damn:savedCondition", '            md["damn:savedCondition"] = 0\n', "" },
        { "不記標記", "            md[MARK] = true\n", "" },
        { "不送零件資料", "            v:transmitPartModData(part)\n", "" },
        { "不丟舊基準", "            if r then r.parts[id] = nil end\n", "" },
        { "丟掉整台車的舊基準", "if r then r.parts[id] = nil end", "if r then guard.recent[v] = nil end" },
        { "非裝甲車也處理", "if not ready or not guard.ARMOR[script] then", "if not ready then" },
        { "錯誤吞掉", "        if not ok then error(result, trace or 0) end\n", "" },
        { "錯誤堆疊換成 0", "error(result, trace or 0)", "error(result, 0)" },
        { "丟錯時不清", "elseif after == 0 and", "elseif ok and after == 0 and" },
        { "不擋重包", "    if prev ~= nil and current == prev.wrapper then return end\n", "" },
        { "守衛沒有 FLOOR 表也照跑", ' and type(guard.FLOOR) == "table"', "" },
        { "inactive 每次都印", "if not ready and not warned then", "if not ready then" },
        { "紀錄用連線編號", "v:getSqlId()", "v:getId()" },
        { "紀錄把原本就有的也算進去", ":getCountType(PARTS) - had)", ":getCountType(PARTS))" },
        { "一般車永遠回成功", "            return result\n        end\n        local id, md", "            return true\n        end\n        local id, md" },
        { "一般車吞掉內層錯誤", "            local result = inner(self)\n", "            local _, result = pcall(inner, self)\n" },
        { "拿到 0 個就不記", "    local function logTaken(self, v, script, cond, had)\n",
            "    local function logTaken(self, v, script, cond, had)\n        if self.character:getInventory():getCountType(PARTS) == had then return end\n" },
        { "一般車不記", "if cond > 0 and part:getCondition() == 0 then logTaken(self, v, script, cond, had) end", "" },
        { "一般車沒拿成也記", "if cond > 0 and part:getCondition() == 0 then logTaken", "if cond > 0 then logTaken" },
        { "一般車引擎 0 也記", "if cond > 0 and part:getCondition() == 0 then logTaken", "if part:getCondition() == 0 then logTaken" },
        { "裝甲車不記", "            logTaken(self, v, script, cond, had)\n        end\n        if not ok", "        end\n        if not ok" },
        { "裝甲車記扣過的耐久", "            logTaken(self, v, script, cond, had)\n        end\n        if not ok",
            "            logTaken(self, v, script, cut or cond, had)\n        end\n        if not ok" },
        { "不是引擎也處理", ' or part:getId() ~= "Engine"', "" },
        { "不檢查零件型別", 'not instanceof(part, "VehiclePart") or ', "" },
        { "不檢查車的型別", ' or not instanceof(v, "BaseVehicle")', "" },
        { "耐久 0 也記標記", "elseif after == 0 and (cut or cond) > 0 then", "elseif after == 0 then" },
        { "log 不節流", "if isPowerOfTen(n) then", "if true then" },
        { "次數不分玩家", "rejected[name] or 0) + 1\n        rejected[name] = n", "rejected.all or 0) + 1\n        rejected.all = n" },
        { "單機也裝", "if not isServer() then return end", "if isClient() then return end" },
        { "不檢查上游啟用", 'if not (mods:contains("damnlib") or mods:contains("\\\\damnlib")) then return end', "" },
        { "沒有 complete 時照樣設全域", "re-check upstream.json recheck notes\")\n        return\n", "re-check upstream.json recheck notes\")\n" },
    }
    rawPrint("== 突變")
    local survived = 0
    for _, m in ipairs(mutants) do
        MUTATION = { m[2], m[3] }
        local before, beforePass = fail, pass
        quiet = true
        local ok, err = realPcall(suite)
        quiet = false
        pcall, error, print = realPcall, realError, print
        local missing = not ok and tostring(err):find("突變找不到原文", 1, true) ~= nil
        local killed = not missing and (not ok or fail > before)
        fail, pass = before, beforePass
        if not killed then survived = survived + 1 end
        rawPrint((killed and "  KILLED    " or "  SURVIVED  ") .. m[1] .. (ok and "" or "（" .. tostring(err):sub(1, 80) .. "）"))
    end
    MUTATION = nil
    check("所有突變都被抓到", survived == 0)
end

rawPrint(string.format("結果：%d PASS，%d FAIL", pass, fail))
os.exit(fail == 0 and 0 or 1)
