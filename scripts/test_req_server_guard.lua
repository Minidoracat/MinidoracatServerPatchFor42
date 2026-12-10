-- 離線測試：Restore Engine Quality 的伺服器端驗證（MSP_REQServerGuard，shared）。
-- 載入「未修改的」上游 RestoreEngineQuality/42/media/lua/shared/ 的 7 個檔（動作類別與它 require 的模組），
-- 合格的修復拿補丁的 complete 和上游原樣的 complete 在同一份初始狀態各跑一次，逐項比對結果（品質、功率、音量、
-- 扣掉的零件、經驗、transmitEngine、MECHANIC_ACTION_DONE）；不合格的請求只斷言補丁自己的行為（回 false、什麼都不改）。
-- 假引擎：ISBaseTimedAction（derive／new 只做到 new() 要的）、角色與背包、車與引擎零件、addXp、sendRemoveItemFromContainer、
-- VehicleUtils.CheckForUnlockedDoorsWindows（車上的旗標）、Vehicle Manager 的 registerActionAdapter（照 VM 的 valid 檢查）。
-- 前提另查兩件：上游選單排入修復用的時間是 400；原版 VehicleUtils.RequiredKeyNotFound 的條件沒變（補丁照抄它）。
--   lua scripts/test_req_server_guard.lua             行為與邊界
--   lua scripts/test_req_server_guard.lua --mutants   另對補丁植入錯誤，確認測試抓得到
-- 上游路徑：PZ_WORKSHOP_DIR（預設 D:/SteamLibrary/steamapps/workshop/content/108600）下的 3543612325；
-- 原版 Lua：PZ_PATH（預設 D:/SteamLibrary/steamapps/common/ProjectZomboid，同 verify_mod.py）。

local U = dofile("scripts/lib_upstream_version.lua")
local WS = (os.getenv("PZ_WORKSHOP_DIR") or "D:/SteamLibrary/steamapps/workshop/content/108600"):gsub("\\", "/")
local ROOT = WS .. "/3543612325/mods/RestoreEngineQuality/"
local LUA = ROOT .. U.pick(ROOT) .. "/media/lua/"
local GAME_LUA = (os.getenv("PZ_PATH") or "D:/SteamLibrary/steamapps/common/ProjectZomboid"):gsub("\\", "/") .. "/media/lua/"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/shared/Patches/Ivmakk_RestoreEngineQuality/MSP_REQServerGuard.lua"
local PATCH_SRC = U.readFile(PATCH):gsub("\r\n", "\n")
local MODULES = { "REQ_Utils", "REQ_ModOptions", "REQ_Inventory", "REQ_RequirementResults", "REQ_Requirements",
    "REQ_RestorationPlan", "REQ_ISRestoreEngineQuality" }

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, active, side, cache, events, adapters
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
local function count(name) return #(handlers[name] or {}) end
function isClient() return side == "client" end
function isServer() return side == "server" end
function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
function getText(key) return key end
function instanceof(o, cls) return type(o) == "table" and o.class == cls end
-- 遊戲的 require：同名只執行一次，回傳檔案的回傳值
function require(name)
    if cache[name] ~= nil then return cache[name] end
    if name:find("^TimedActions/") then cache[name] = true return true end
    local r = dofile(LUA .. "shared/" .. name .. ".lua")
    cache[name] = r == nil and true or r
    return r
end
Perks = { Mechanics = "Mechanics" }
ItemTag = { WRENCH = "Wrench" }
IsoObjectChange = { MECHANIC_ACTION_DONE = "MECHANIC_ACTION_DONE" }
Metabolics = {}
Vector2f = { new = function() return {} end }
function addXp(chr, perk, n) events[#events + 1] = "xp " .. perk .. " " .. n end
function sendRemoveItemFromContainer() end
VehicleUtils = { CheckForUnlockedDoorsWindows = function(v) return v.unlocked == true end }

ISBaseTimedAction = {}
function ISBaseTimedAction:derive(type)
    local o = {}
    setmetatable(o, self)
    self.__index = self
    o.Type = type
    return o
end
function ISBaseTimedAction.new(self, character)
    local o = {}
    setmetatable(o, self)
    self.__index = self
    o.character = character
    return o
end

-- 車：中心 (100, 200)，車身半寬 1、半長 2.5（格）；引擎修理等級 4
local function newVehicle(opts)
    local v = { quality = opts.quality or 30, power = 2000, loudness = 50, z = opts.z or 0, unlocked = opts.unlocked ~= false,
        keyId = 77, removed = opts.removed == true }
    function v:isRemovedFromWorld() return self.removed end
    function v:getEngineQuality() return self.quality end
    function v:getEnginePower() return self.power end
    function v:getEngineLoudness() return self.loudness end
    function v:getScript()
        return { getEngineRepairLevel = function() return 4 end, getEngineForce = function() return 3000 end }
    end
    function v:setEngineFeature(q, l, p)
        events[#events + 1] = "setEngineFeature"
        self.quality, self.feature, self.power = q, l, p
    end
    function v:transmitEngine() events[#events + 1] = "transmitEngine" end
    function v:getKeyId() return self.keyId end
    function v:getMovingSquare() return { getZ = function() return self.z end } end
    function v:getZ() return self.z end
    function v:getClosestPointOnExtents(x, y)
        local dx, dy = math.max(math.abs(x - 100) - 1, 0), math.max(math.abs(y - 200) - 2.5, 0)
        return dx * dx + dy * dy
    end
    return v
end
local function newPart(v, id, requireKey)
    local p = { class = "VehiclePart" }
    function p:getId() return id end
    function p:getVehicle() return v end
    function p:getScriptPart() return { isMechanicRequireKey = function() return requireKey end } end
    return p
end
-- 角色：機械 opts.mech、零件 opts.parts 個、opts.wrench（nil/"ok"/"broken"）、opts.key、站在 (opts.x, opts.y, opts.z)
local function newPlayer(opts)
    local c = { class = "IsoPlayer", parts = opts.parts or 6, removeLimit = opts.removeLimit }
    local container = {}
    function container:DoRemoveItem()
        c.parts = c.parts - 1
        events[#events + 1] = "remove"
    end
    local inv = {}
    function inv:getFirstTagEvalRecurse(tag, pred)
        if tag ~= ItemTag.WRENCH or not opts.wrench then return nil end
        local w = { isBroken = function() return opts.wrench == "broken" end }
        return pred(w) and w or nil
    end
    function inv:getNumberOfItem(t, a, b)
        assert(t == "EngineParts" and a == false and b == true)
        return c.parts
    end
    function inv:getFirstTypeRecurse(t)
        if t ~= "EngineParts" or c.parts <= 0 then return nil end
        if c.removeLimit ~= nil then
            if c.removeLimit <= 0 then return nil end
            c.removeLimit = c.removeLimit - 1
        end
        return { getContainer = function() return container end }
    end
    function inv:haveThisKeyId(id) return opts.key == true and id == 77 end
    function c:getInventory() return inv end
    function c:getPerkLevel() return opts.mech or 10 end
    function c:getVehicle() return opts.inVehicle end
    function c:getX() return opts.x or 100 end
    function c:getY() return opts.y or 203 end
    function c:getZ() return opts.z or 0 end
    function c:isMechanicsCheat() return opts.cheat == true end
    function c:isTimedActionInstant() return opts.instant == true end
    function c:getUsername() return opts.name or "alice" end
    function c:sendObjectChange(what, args) events[#events + 1] = what .. " " .. tostring(args and args.success) end
    return c
end

local function boot(opts)
    opts = opts or {}
    handlers, printed, cache, events, adapters = {}, {}, {}, {}, {}
    active = opts.active or { Ivmakk_RestoreEngineQuality = true }
    side = opts.side or "server"
    ISRestoreEngineQuality, MSP_REQServerGuard = nil, nil
    SandboxVars = { VehicleEasyUse = opts.easyUse == true }
    MinidoracatVehicleManagerAPI = nil
    if opts.vm ~= false then
        MinidoracatVehicleManagerAPI = { registerActionAdapter = function(spec)
            if opts.vm == "fail" then return false end
            if opts.vm == "throwobj" then error(setmetatable({}, { __tostring = function() error("tostring boom") end })) end
            if opts.vm == "throw" then error("vm register failed") end
            -- 同 VM shared/MinidoracatVehicleManager_Actions.lua 的 valid
            if not (type(spec) == "table" and type(spec.class) == "string" and type(spec.vehicleOf) == "function"
                and spec.action == "REPAIR" and type(spec.stages) == "table" and #spec.stages > 0) then return false end
            adapters[#adapters + 1] = spec
            return true
        end }
    end
    for _, name in ipairs(MODULES) do require(name) end
    local up = { complete = ISRestoreEngineQuality.complete, getDuration = ISRestoreEngineQuality.getDuration }
    if opts.breakShape then cache.REQ_Requirements.checkWrenchRequirement = nil end
    if opts.slider then cache.REQ_ModOptions.enginePartsPerIteration = { getValue = function() return opts.slider end } end
    if opts.patch ~= false then
        printed = {}
        assert(load(MSP_TEST_SRC or PATCH_SRC, "=" .. PATCH))()
        fire("OnGameBoot")
    end
    return up
end

-- 在一份新狀態上跑 complete；回傳 complete 的回傳值與結果摘要
local function attempt(useUpstream, o)
    o = o or {}
    local up = boot({ patch = not useUpstream })
    local v = newVehicle({ quality = o.quality, z = o.vz, unlocked = o.unlocked, removed = o.removed })
    local part = o.part or newPart(v, "Engine", o.requireKey ~= false)
    local chr = o.chr or newPlayer({ mech = o.mech, parts = o.parts, wrench = o.wrench == nil and "ok" or o.wrench or nil,
        key = o.key, x = o.x, y = o.y, z = o.z, inVehicle = o.inVehicle, cheat = o.cheat, removeLimit = o.removeLimit })
    local action = ISRestoreEngineQuality:new(chr, part, {}, o.maxTime or 400, o.ppi or 2)
    local ok = (useUpstream and up.complete or ISRestoreEngineQuality.complete)(action)
    return ok, {
        quality = v.quality, power = v.power, feature = v.feature, parts = chr.parts,
        events = table.concat(events, ","),
    }, v, chr
end
-- 事件比多重集合：先扣後改的順序是補丁刻意的差異，另外單獨斷言
local function sortedEvents(s)
    local t = {}
    for e in s:gmatch("[^,]+") do t[#t + 1] = e end
    table.sort(t)
    return table.concat(t, ",")
end
local function sameResult(a, b)
    return a.quality == b.quality and a.power == b.power and a.feature == b.feature and a.parts == b.parts
        and sortedEvents(a.events) == sortedEvents(b.events)
end
local function untouched(ok, r, startParts)
    return ok == false and r.quality == 30 and r.power == 2000 and r.parts == (startParts or 6) and r.events == ""
end

local function run()
    -- 前提
    local client = U.readFile(LUA .. "client/REQ_ISVehicleMechanics.lua")
    local _, news = client:gsub("REQ_ISRestoreEngineQuality:new%(", "")
    local _, n400 = client:gsub("REQ_ISRestoreEngineQuality:new%(playerObj, part, wrenchItem, 400%)", "")
    check("上游選單排入修復都用 400", news == 2 and n400 == 2)
    local vanilla = U.readFile(GAME_LUA .. "server/Vehicles/Vehicles.lua"):gsub("\r\n", "\n")
    check("原版 RequiredKeyNotFound 的條件沒變（補丁照抄）", vanilla:find(table.concat({
        "function VehicleUtils.RequiredKeyNotFound(part, chr)",
        "\tif not part then return false end",
        "\tlocal vehicle = part:getVehicle()",
        "\tif not part:getScriptPart():isMechanicRequireKey() then return false end",
        "\tif SandboxVars.VehicleEasyUse then return false end",
        "\tif ISVehicleMechanics.cheat then return false end",
        "\tif VehicleUtils.CheckForUnlockedDoorsWindows(vehicle) then return false end",
        "\tif chr and chr:getInventory():haveThisKeyId(vehicle:getKeyId()) then return false end",
        "\treturn true",
        "end" }, "\n"), 1, true) ~= nil)

    -- 合格的修復：和上游原樣相同
    local cases = {
        { "6 個零件、機械 10", {} },
        { "5 個零件（剩 1 個不用）", { parts = 5 } },
        { "修到 100 就停", { quality = 95, parts = 20 } },
        { "機械 4（剛好夠）", { mech = 4 } },
        { "車沒鎖、沒鑰匙", { key = false } },
        { "車鎖著、有鑰匙", { unlocked = false, key = true } },
        { "剛好 3 格", { y = 205.5 } },
    }
    for _, c in ipairs(cases) do
        local okU, rU = attempt(true, c[2])
        local okP, rP = attempt(false, c[2])
        check("合格：" .. c[1] .. "，結果和上游相同", okU == true and okP == true and sameResult(rU, rP) and rP.quality > 30)
    end
    local okP, rP = attempt(false, {})
    check("合格：先扣零件、再改引擎、再給經驗與同步", okP and rP.events == "remove,remove,remove,remove,remove,remove,setEngineFeature,xp Mechanics 18,transmitEngine,MECHANIC_ACTION_DONE true")
    check("合格：6 個零件 3 輪，機械 10 每輪 +4（品質 30→42）", rP.quality == 42 and rP.parts == 0)

    -- 每輪零件數固定 2
    local _, r1 = attempt(false, { ppi = 1 })
    local _, r5 = attempt(false, { ppi = 5 })
    check("每輪零件數固定 2：不看動作參數", sameResult(r1, rP) and sameResult(r5, rP))

    -- 不合格：回 false、什麼都不改
    local bad = {
        { "技能不夠", { mech = 3 } },
        { "沒扳手", { wrench = false } },
        { "扳手壞了", { wrench = "broken" } },
        { "零件只有 1 個", { parts = 1 }, 1 },
        { "引擎已經 100", { quality = 100 } },
        { "車鎖著、沒鑰匙", { unlocked = false, key = false } },
        { "離車身 3 格多", { y = 205.6 } },
        { "不同樓層", { z = 1 } },
        { "人在車上", { inVehicle = {} } },
        { "車已移出世界", { removed = true } },
    }
    for _, b in ipairs(bad) do
        local ok, r = attempt(false, b[2])
        if b[1] == "引擎已經 100" then
            check("不合格：" .. b[1], ok == false and r.quality == 100 and r.parts == 6 and r.events == "")
        else
            check("不合格：" .. b[1], untouched(ok, r, b[3]))
        end
    end
    attempt(false, { parts = 1 })
    check("零件不夠：log 寫出原因", printedMatching("not enough parts (1 total)") == 1)
    local ok, r = attempt(false, { unlocked = false, key = false, cheat = true })
    check("車鎖著、沒鑰匙，但開了機械作弊：可以修", ok == true and r.quality == 42)
    boot({})
    SandboxVars.VehicleEasyUse = true
    local v = newVehicle({ unlocked = false })
    local action = ISRestoreEngineQuality:new(newPlayer({ wrench = "ok" }), newPart(v, "Engine", true), {}, 400, 2)
    check("車鎖著、沒鑰匙，但沙盒簡易用車：可以修", ISRestoreEngineQuality.complete(action) == true and v.quality == 42)
    ok, r = attempt(false, { requireKey = false, unlocked = false, key = false })
    check("零件設定不需要鑰匙：可以修", ok == true and r.quality == 42)
    boot({})
    v = newVehicle({})
    for _, p in ipairs({ newPart(v, "Battery", true), { getId = function() return "Engine" end, getVehicle = function() return v end } }) do
        local chr = newPlayer({ wrench = "ok" })
        ok = ISRestoreEngineQuality.complete(ISRestoreEngineQuality:new(chr, p, {}, 400, 2))
        check("不合格：零件不是引擎或不是車輛零件（" .. tostring(p.class) .. "）", ok == false and v.quality == 30 and chr.parts == 6)
    end
    ok = ISRestoreEngineQuality.complete(ISRestoreEngineQuality:new({ class = "IsoZombie" }, newPart(v, "Engine", true), {}, 400, 2))
    check("不合格：不是玩家", ok == false and v.quality == 30)
    ok = ISRestoreEngineQuality.complete(ISRestoreEngineQuality:new(newPlayer({ wrench = "ok" }), nil, {}, 400, 2))
    check("不合格：沒有零件", ok == false)

    -- 拒絕的 log：每人第 1、10 次
    boot({})
    v = newVehicle({})
    local chr = newPlayer({ wrench = false, name = "bad\nname" })
    for _ = 1, 12 do ISRestoreEngineQuality.complete(ISRestoreEngineQuality:new(chr, newPart(v, "Engine", true), {}, 400, 2)) end
    check("拒絕的 log：12 次只印第 1、10 次，帳號的控制字元換掉", printedMatching("restore rejected from bad?name: no wrench") == 2
        and printedMatching("(10 total)") == 1)

    -- 沒扣足：照實際扣到的整輪數改
    ok, r = attempt(false, { removeLimit = 3 })
    check("只扣到 3 個：照 1 輪改（品質 30→34）、經驗照扣到的算", ok == true and r.quality == 34 and r.parts == 3
        and r.events:find("xp Mechanics 9", 1, true) ~= nil)
    ok, r = attempt(false, { removeLimit = 1 })
    check("只扣到 1 個：不改引擎、回 false", ok == false and r.quality == 30 and r.parts == 5)

    -- 上游計畫的形狀變了：不扣料、只印一次
    boot({})
    local calc = cache.REQ_RestorationPlan.calculateFromGameState
    cache.REQ_RestorationPlan.calculateFromGameState = function(...)
        local p = calc(...)
        p.qualityPerIteration = nil
        return p
    end
    v = newVehicle({})
    chr = newPlayer({ wrench = "ok" })
    local r1 = ISRestoreEngineQuality.complete(ISRestoreEngineQuality:new(chr, newPart(v, "Engine", true), {}, 400, 2))
    cache.REQ_RestorationPlan.calculateFromGameState = function(...)
        local p = calc(...)
        p.newEnginePower = nil
        return p
    end
    local r2 = ISRestoreEngineQuality.complete(ISRestoreEngineQuality:new(chr, newPart(v, "Engine", true), {}, 400, 2))
    check("計畫少了欄位：回 false、不扣零件、不改引擎、只印一次", r1 == false and r2 == false and chr.parts == 6 and v.quality == 30
        and printedMatching("plan shape changed") == 1)
    boot({})
    cache.REQ_RestorationPlan.calculateNewEnginePower = function() return nil end
    v = newVehicle({})
    chr = newPlayer({ wrench = "ok" })
    check("上游公式丟錯：不扣零件", pcall(ISRestoreEngineQuality.complete, ISRestoreEngineQuality:new(chr, newPart(v, "Engine", true), {}, 400, 2)) == false
        and chr.parts == 6)

    -- getDuration
    boot({})
    v = newVehicle({})
    local function dur(o, part, item, maxTime)
        return ISRestoreEngineQuality:new(newPlayer(o), part, item, maxTime, 2):getDuration()
    end
    check("getDuration 固定 400：不看動作參數與物品", dur({}, newPart(v, "Engine", true), {}, 1) == 400
        and dur({}, newPart(v, "Engine", true), nil, 1) == 400)
    check("getDuration：可瞬間完成的權限照上游回 1、沒有零件回 0", dur({ instant = true }, newPart(v, "Engine", true), {}, 400) == 1
        and dur({}, nil, {}, 400) == 0)

    -- 每輪零件數：兩端都固定
    boot({ slider = 5 })
    check("伺服器：選項滑桿設 5 也回 2", cache.REQ_ModOptions.getEnginePartsPerIteration() == 2)
    local up = boot({ side = "client", slider = 1 })
    check("客戶端：選項滑桿設 1 也回 2", cache.REQ_ModOptions.getEnginePartsPerIteration() == 2)
    check("客戶端：complete 與 getDuration 照上游", ISRestoreEngineQuality.complete == up.complete and ISRestoreEngineQuality.getDuration == up.getDuration)
    check("客戶端：有登記 Vehicle Manager", #adapters == 1 and printedMatching("server check false, vehicle manager true") == 1)

    -- Vehicle Manager 登記
    boot({})
    local spec = adapters[1]
    v = newVehicle({})
    local engine = newPart(v, "Engine", true)
    check("伺服器：登記 REPAIR、complete 階段", #adapters == 1 and spec.class == "ISRestoreEngineQuality" and spec.action == "REPAIR"
        and spec.stages[1] == "complete" and #spec.stages == 1)
    check("登記的 vehicleOf／partOf 從動作的零件取，零件不對就回 nil", spec.vehicleOf({ part = engine }) == v and spec.partOf({ part = engine }) == engine
        and spec.vehicleOf({}) == nil and spec.partOf({ part = { getVehicle = function() return v end } }) == nil)
    fire("OnGameBoot")
    check("OnGameBoot 再觸發：不重複登記、不重複印", #adapters == 1 and printedMatching("restore guard installed") == 1)
    local outer = function() return "outer" end
    ISRestoreEngineQuality.complete = outer
    fire("OnGameBoot")
    check("OnGameBoot 再觸發：不蓋掉外層包上的 complete", ISRestoreEngineQuality.complete == outer)
    boot({ vm = false })
    ok = ISRestoreEngineQuality.complete(ISRestoreEngineQuality:new(newPlayer({ wrench = "ok" }), newPart(newVehicle({}), "Engine", true), {}, 400, 2))
    check("沒有 Vehicle Manager：照樣驗證，只少登記", printedMatching("vehicle manager false") == 1 and ok == true
        and printedMatching("NOT registered") == 0)
    for _, id in ipairs({ "MinidoracatVehicleManagerFor42", "\\MinidoracatVehicleManagerFor42" }) do
        boot({ active = { Ivmakk_RestoreEngineQuality = true, [id] = true } })
        v = newVehicle({})
        ok = ISRestoreEngineQuality.complete(ISRestoreEngineQuality:new(newPlayer({ wrench = "ok" }), newPart(v, "Engine", true), {}, 400, 2))
        check("Vehicle Manager 在場且登記成功（" .. id .. "）：照常修", ok == true and v.quality == 42 and #adapters == 1
            and printedMatching("NOT registered") == 0)
        for _, c in ipairs({ { "fail", "(returned false)" }, { "throw", "vm register failed" }, { false, "(returned false)" } }) do
            boot({ vm = c[1], active = { Ivmakk_RestoreEngineQuality = true, [id] = true } })
            v = newVehicle({})
            chr = newPlayer({ wrench = "ok" })
            ok = ISRestoreEngineQuality.complete(ISRestoreEngineQuality:new(chr, newPart(v, "Engine", true), {}, 400, 2))
            check("Vehicle Manager 在場（" .. id .. "）但沒登記成功（" .. tostring(c[1]) .. "）：拒絕修復、開服印一行附原因", ok == false
                and v.quality == 30 and chr.parts == 6 and printedMatching("NOT registered") == 1 and printedMatching(c[2]) == 1)
        end
    end
    -- 單機（isServer、isClient 都 false）：VM 登記失敗也拒修；登記成功或沒有 VM 照上游原樣
    local vmActive = { Ivmakk_RestoreEngineQuality = true, MinidoracatVehicleManagerFor42 = true }
    boot({ side = "sp", vm = "throw", active = vmActive })
    v = newVehicle({})
    chr = newPlayer({ wrench = "ok" })
    ok = ISRestoreEngineQuality.complete(ISRestoreEngineQuality:new(chr, newPart(v, "Engine", true), {}, 400, 2))
    check("單機：Vehicle Manager 登記丟錯也拒修、印一行", ok == false and v.quality == 30 and chr.parts == 6
        and printedMatching("NOT registered") == 1)
    up = boot({ side = "sp", active = vmActive })
    check("單機：Vehicle Manager 登記成功，complete 照上游", ISRestoreEngineQuality.complete == up.complete and printedMatching("NOT registered") == 0)
    up = boot({ side = "client", vm = "fail", active = vmActive })
    check("多人的客戶端：不跑 complete，不換、不印", ISRestoreEngineQuality.complete == up.complete and printedMatching("NOT registered") == 0)
    up = boot({ side = "sp", vm = false })
    check("單機沒有 Vehicle Manager：complete 照上游、不印", ISRestoreEngineQuality.complete == up.complete and printedMatching("NOT registered") == 0)
    for _, side in ipairs({ "server", "sp" }) do
        boot({ side = side, vm = "throwobj", active = vmActive })
        chr = newPlayer({ wrench = "ok" })
        ok = ISRestoreEngineQuality.complete(ISRestoreEngineQuality:new(chr, newPart(newVehicle({}), "Engine", true), {}, 400, 2))
        check("Vehicle Manager 丟出錯誤物件（" .. side .. "）：照樣拒修，原因只記型別", ok == false and chr.parts == 6
            and printedMatching("NOT registered (table)") == 1)
    end

    -- 安裝條件
    up = boot({ breakShape = true })
    check("上游形狀不符：印 NOT installed，什麼都不換", printedMatching("NOT installed") == 1 and ISRestoreEngineQuality.complete == up.complete
        and #adapters == 0)
    up = boot({ active = {} })
    check("上游缺席：不註冊事件、不印 log", count("OnGameBoot") == 0 and #printed == 0 and ISRestoreEngineQuality.complete == up.complete)
    up = boot({ active = { ["\\Ivmakk_RestoreEngineQuality"] = true } })
    check("mod id 帶反斜線也認得", ISRestoreEngineQuality.complete ~= up.complete)
end

run()
rawPrint(string.format("%d passed, %d failed", pass, fail))
local baseFail = fail

if arg[1] == "--mutants" then
    local mutants = {
        { "不驗玩家", 'if not instanceof(chr, "IsoPlayer") then return "not a player" end', "" },
        { "不驗引擎", 'if not instanceof(part, "VehiclePart") or part:getId() ~= "Engine" then return "not an engine" end', "" },
        { "不擋車上", 'if chr:getVehicle() ~= nil then return "in a vehicle" end', "" },
        { "不驗技能", 'if not r.checkMechanicSkillRequirement(chr, part) then return "skill" end', "" },
        { "不驗扳手", 'if not r.checkWrenchRequirement(chr) then return "no wrench" end', "" },
        { "不驗零件數", 'if not r.checkEnginePartsRequirement(chr, PARTS_PER_ITERATION) then return "not enough parts" end', "" },
        { "不驗鑰匙", 'if keyMissing(chr, part, vehicle) then return "no key" end', "" },
        { "不驗距離", 'if not near(chr, vehicle) then return "too far" end', "" },
        { "不驗樓層", "if math.floor(chr:getZ()) ~= z then return false end", "" },
        { "作弊不放行", "if chr:isMechanicsCheat() then return false end", "" },
        { "每輪零件數照動作參數", "calculateFromGameState(chr, part, PARTS_PER_ITERATION)", "calculateFromGameState(chr, part, self.partsPerIteration)" },
        { "先改引擎再扣", 'local removed = m.inventory.consumeItemsByTypeRecurse(chr, "EngineParts", plan.usedParts)',
            'vehicle:setEngineFeature(plan.newQuality, plan.engineLoudnessFeature, plan.newEnginePower) local removed = m.inventory.consumeItemsByTypeRecurse(chr, "EngineParts", plan.usedParts)' },
        { "沒扣足照計畫改", "local steps = math.floor(removed / PARTS_PER_ITERATION)", "local steps = plan.usedParts / PARTS_PER_ITERATION" },
        { "經驗照計畫給", "addXp(chr, Perks.Mechanics, removed * 3)", "addXp(chr, Perks.Mechanics, plan.usedParts * 3)" },
        { "getDuration 照動作參數", "return MAX_TIME", "return self.maxTime" },
        { "客戶端不固定每輪零件數", "m.options.getEnginePartsPerIteration = function() return PARTS_PER_ITERATION end", "" },
        { "不登記 VM", "state.vm = ok and registered == true", "state.vm = false" },
        { "登記丟錯沒接住", "state.vm = ok and registered == true", "if not ok then error(registered) end state.vm = registered == true" },
        { "VM 在場就擋", "state.vmBroken = not state.vm and (", "state.vmBroken = (" },
        { "單機 VM 登記失敗不擋", "elseif authority and state.vmBroken", "elseif false and state.vmBroken" },
        { "多人客戶端也擋", "local authority = server or not isClient()", "local authority = true" },
        { "登記失敗原因直接 tostring", 't == "string" and clip(registered) or (t == "boolean" or t == "number") and tostring(registered) or t', "clip(registered)" },
        { "原因固定", 'state.vmWhy = ok and ("returned " .. why) or why', 'state.vmWhy = "?"' },
        { "log 不節流", "if isPowerOfTen(n) then", "if true then" },
        { "距離放寬", "local NEAR = 3", "local NEAR = 5" },
        { "不驗移出世界", " or vehicle:isRemovedFromWorld()", "" },
        { "VM 登記失敗不擋", 'if state.vmBroken then return "vehicle manager adapter missing" end', "" },
        { "不驗計畫形狀", "if not planOk(plan) then", "if false then" },
        { "重裝蓋掉外層", "if server and state.complete == nil then", "if server and cls.complete ~= state.complete then" },
    }
    local caught = 0
    for _, m in ipairs(mutants) do
        local a, b = PATCH_SRC:find(m[2], 1, true)
        assert(a, "突變點不存在：" .. m[1])
        MSP_TEST_SRC = PATCH_SRC:sub(1, a - 1) .. m[3] .. PATCH_SRC:sub(b + 1)
        pass, fail, quiet = 0, 0, true
        local ok = pcall(run)
        quiet = false
        local got = not ok or fail > 0
        if got then caught = caught + 1 end
        rawPrint((got and "  CAUGHT  " or "  MISSED  ") .. m[1])
    end
    MSP_TEST_SRC = nil
    rawPrint(string.format("mutants: %d/%d caught", caught, #mutants))
    if caught < #mutants then baseFail = baseFail + 1 end
end
os.exit(baseFail == 0 and 0 or 1)
