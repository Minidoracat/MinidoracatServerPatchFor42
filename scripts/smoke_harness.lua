--[[
煙霧測試骨架：用假的 PZ 全域載入**真正的** MOD Lua，跑行為情境並斷言結果。

    lua scripts/smoke_harness.lua        （repo 根目錄執行；標準 Lua 5.x 即可）

為什麼需要（兩類 luac -p 抓不到的錯誤，皆為正式服實際事故）：
- 改函式簽章漏改呼叫點：語法完全合法，要等該路徑真的執行才炸
  （實例：hotspotKey 兩參數改三參數，刪除成功後的 log 聚合路徑必崩）
- 邏輯回歸：安全把關（範圍／阻隔／保護規則）被改壞時，「執行到並斷言」是唯一防線

限制（必須誠實面對）：這是標準 Lua，不是遊戲的 Kahlua。
- 標準 Lua 有 next/xpcall，Kahlua 沒有——本 harness **測不出**誤用，
  那由 scripts/verify_mod.py 的靜態掃描負責（發版前兩者都要跑）
- Kahlua 專屬行為（table.sort 遞迴深度、Java instance field 不暴露、rawget 呼叫形式、
  每個 table 都是 LinkedHashMap 的記憶體成本）只能靠反編譯查證與實機測試

寫情境的原則：
- 情境要「執行到會炸的路徑」——刪除後的收尾、跨 tick 的第二輪、聚合輸出，都是重災區
- 安全邊界要有**反面**斷言（範圍外／被阻隔／受保護的對象必須存活），不是只測 happy path
- 新防線寫完先「植入違規證明它會抓」再信任它——測不出來的測試等於沒有測試
]]

-- 家族佈局固定，直接填死最省事；scaffold 時由模板替換佔位符
local MEDIA = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua"

-- ===== 假的 PZ 全域（依 MOD 實際用到的 API 增補）=====
-- 起始時間要夠大：週期類邏輯常寫成 now - lastAt >= interval 而 lastAt 初值 0，
-- 從 0 起跳會讓第一輪永遠不觸發（遊戲的 getTimestampMs 本來就是大數）
local nowMs = 5000000
local logLines = {}

function getTimestampMs() return nowMs end
GameTime = { getServerTimeMills = function() return nowMs end }
function isClient() return false end
function isServer() return true end
function writeLog(_, text) logLines[#logLines + 1] = text end
function getText(key) return key end

local tickHandlers, clientCommandHandlers, initModDataHandlers, gameBootHandlers = {}, {}, {}, {}
local postDistMergeHandlers, mapZonesHandlers = {}, {}
Events = setmetatable({}, {
    __index = function(_, name)
        return {
            Add = function(fn)
                if name == "OnTick" then tickHandlers[#tickHandlers + 1] = fn
                elseif name == "OnClientCommand" then clientCommandHandlers[#clientCommandHandlers + 1] = fn
                elseif name == "OnInitGlobalModData" then initModDataHandlers[#initModDataHandlers + 1] = fn
                elseif name == "OnGameBoot" then gameBootHandlers[#gameBootHandlers + 1] = fn
                elseif name == "OnPostDistributionMerge" then postDistMergeHandlers[#postDistMergeHandlers + 1] = fn
                elseif name == "OnLoadedMapZones" then mapZonesHandlers[#mapZonesHandlers + 1] = fn end
            end,
        }
    end,
})

-- java 風格清單（size()/get(i)，0-based）——PZ 回傳的容器幾乎都是這個形狀
local function javaList(items)
    return {
        size = function() return #items end,
        get = function(_, i) return items[i + 1] end,
        _raw = items,
    }
end

-- ===== 載入受測程式碼 =====
local loaded = {}
function require(name)
    if loaded[name] then return true end
    loaded[name] = true
    for _, dir in ipairs({ "shared", "server", "client" }) do
        local chunk = loadfile(MEDIA .. "/" .. dir .. "/" .. name .. ".lua")
        if chunk then chunk() return true end
    end
    error("require 找不到: " .. name)
end

-- ===== 測試工具 =====
local failures = 0
local function check(ok, label)
    if ok then print("  PASS  " .. label)
    else failures = failures + 1; print("  FAIL  " .. label) end
end

local function runTicks(count)
    for _ = 1, count do
        for _, fn in ipairs(tickHandlers) do fn() end
    end
end

-- ===== 情境 =====
-- 拖車卸車防護（server/Patches/MSP_UnplacedVehicleGuard.lua）：包裝全域 addVehicleDebug。上游真檔差分在
-- scripts/test_unplaced_vehicle_guard.lua；這裡用假引擎跑真補丁，守住安裝條件與回傳值。
local GUARD = MEDIA .. "/server/Patches/MSP_UnplacedVehicleGuard.lua"
local function engineAdd(script, dir, skin, sq)
    return { getSqlId = function() return sq.placed and 7 or -1 end, script = script }
end
local function sq(placed)
    return { placed = placed, getX = function() return 10 end, getY = function() return 20 end, getZ = function() return 0 end }
end
local function loadGuard(mods)
    local set = {}
    for _, id in ipairs(mods) do set[id] = true end
    function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
    addVehicleDebug, MSP_UnplacedVehicleGuard = engineAdd, nil
    local lines, realPrint = {}, print
    print = function(...) lines[#lines + 1] = table.concat({ ... }, " ") end
    local ok, err = pcall(dofile, GUARD)
    print = realPrint
    if not ok then error(err) end
    return lines
end

print("情境一：rSemiTruck 在場，引擎拒絕放置的車改回 nil")
local lines = loadGuard({ "\\rSemiTruck", "MinidoracatServerPatchFor42" })
check(addVehicleDebug ~= engineAdd and MSP_UnplacedVehicleGuard.original == engineAdd, "已包裝全域、原函式可取回")
check(#lines == 1 and lines[1]:find("guard installed", 1, true) ~= nil, "安裝時印一行")
local placed = addVehicleDebug("Base.CarNormal", "N", 0, sq(true))
check(placed ~= nil and placed:getSqlId() == 7, "正常放置：原物件照回")
local logged = {}
local realPrint = print
print = function(...) logged[#logged + 1] = table.concat({ ... }, " ") end
local refused = addVehicleDebug("Base.CarNormal", "N", 0, sq(false))
print = realPrint
check(refused == nil, "引擎拒絕（sqlId -1）：回 nil")
check(#logged == 1 and logged[1]:find("Base.CarNormal at 10,20,0", 1, true) ~= nil, "拒絕時印一行車型與座標")

print("情境二：上游都缺席＝零行為")
lines = loadGuard({ "MinidoracatServerPatchFor42", "damnlib" })
check(addVehicleDebug == engineAdd and MSP_UnplacedVehicleGuard == nil, "不換全域、不設全域表")
check(#lines == 0, "不印任何 log")

-- damnlib 胎壓補丁（server/Patches/damnlib/MSP_DamnTirePressure.lua）：接受上游客戶端會送的補胎請求。上游真檔差分在
-- scripts/test_damn_tire_pressure.lua；這裡用假引擎跑真補丁，守住安裝條件與「坐在哪台車就只補哪台」。
local TIRE = MEDIA .. "/server/Patches/damnlib/MSP_DamnTirePressure.lua"
local function loadTire(mods)
    local set = {}
    for _, id in ipairs(mods) do set[id] = true end
    function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
    MSP_DamnTirePressure = nil
    for i = #clientCommandHandlers, 1, -1 do clientCommandHandlers[i] = nil end
    local out, realPrint = {}, print
    print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
    local ok, err = pcall(dofile, TIRE)
    print = realPrint
    if not ok then error(err) end
    return out
end
local function ctisCar(id, pressure)
    local tire = { amount = pressure, synced = 0 }
    function tire:getContainerContentAmount() return self.amount end
    function tire:setContainerContentAmount(a) self.amount = math.min(a, 50) end
    local car = {}
    function car:getId() return id end
    function car:isEngineRunning() return true end
    function car:getScript() return { getFullName = function() return "Base.92amgeneralM998" end } end
    function car:getPartById(part)
        if part == "TireFrontLeft" then return tire end
        if part == "RFsystem" or part == "CTIsystem" then return {} end
    end
    function car:transmitPartModData() tire.synced = tire.synced + 1 end
    function car:isDriver(p) return p.seat == 0 end
    return car, tire
end
local function sendTire(player, args)
    for _, fn in ipairs(clientCommandHandlers) do fn("vehicle", "setContainerContentAmount", player, args) end
end

print("情境三：damnlib 在場，駕駛送 CTIS 補胎")
lines = loadTire({ "damnlib", "MinidoracatServerPatchFor42" })
check(#clientCommandHandlers == 1 and #lines == 1 and lines[1]:find("tire pressure fix installed", 1, true) ~= nil,
    "註冊一個處理器、印一行 installed")
local mine, mineTire = ctisCar(1, 10)
local _, otherTire = ctisCar(2, 10)
local driver = { seat = 0, getVehicle = function() return mine end }
local passenger = { seat = 1, getVehicle = function() return mine end }
sendTire(driver, { vehicle = 2, part = "TireFrontLeft", amount = 35 })
check(otherTire.amount == 10 and mineTire.amount == 10, "目標是別台車：兩台都不動")
sendTire(driver, { vehicle = 1, part = "TireFrontLeft", amount = 40 })
check(mineTire.amount == 10, "數值不是 35：不動")
sendTire(passenger, { vehicle = 1, part = "TireFrontLeft", amount = 35 })
check(mineTire.amount == 10, "乘客送的：不動")
sendTire(driver, { vehicle = 1, part = "TireFrontLeft", amount = 35 })
check(mineTire.amount == 35 and mineTire.synced == 1, "駕駛、數值 35：補到 35、同步一次")

print("情境四：damnlib 缺席＝零行為")
lines = loadTire({ "MinidoracatServerPatchFor42", "rSemiTruck" })
check(#clientCommandHandlers == 0 and MSP_DamnTirePressure == nil and #lines == 0, "不註冊、不設全域表、不印 log")

-- 載入一個 damnlib 補丁、觸發 OnInitGlobalModData，回傳印出的行（下面各個 damnlib 情境共用）
local function loadDamn(file, mods, damn)
    local set = {}
    for _, id in ipairs(mods) do set[id] = true end
    function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
    DAMN = damn
    for i = #initModDataHandlers, 1, -1 do initModDataHandlers[i] = nil end
    local out, realPrint = {}, print
    print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
    local ok, err = pcall(function()
        dofile(MEDIA .. file)
        for _, fn in ipairs(initModDataHandlers) do fn(true) end
    end)
    print = realPrint
    if not ok then error(err) end
    return out
end
local function noop() end

-- 掃街車（server/、client/Patches/93fordElgin/ 三支）：上游真檔、假網路與突變在 scripts/test_sweeper.lua；這裡守住安裝條件，
-- 以及「不在車上清空拒絕、車上照收」「按否不清空」。
do
    local SERVER = MEDIA .. "/server/Patches/93fordElgin/MSP_SweeperCommandGuard.lua"
    local COLLECT = MEDIA .. "/client/Patches/93fordElgin/MSP_SweeperCollect.lua"
    local CONFIRM = MEDIA .. "/client/Patches/93fordElgin/MSP_SweeperEmptyConfirm.lua"
    local HANDLERS = { "moveItemsToTrunk", "clearTrunk", "removeBloodOnSquare", "syncBrushes" }
    local METHODS = { "getSpaceRemaining", "removeWorldItem", "worldItemIsValid", "stop", "typeIsAllowed", "allowAutoRemoveBtn", "removeAshes" }
    local realServer, realClient, realEvents = isServer, isClient, Events
    local cleared, startHandlers
    local function loadSweeper(mods, server)
        local set = {}
        for _, id in ipairs(mods) do set[id] = true end
        function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
        isServer = function() return server end
        isClient = function() return not server end
        MSP_SweeperCommandGuard, MSP_SweeperCollect, MSP_SweeperEmptyConfirm = nil, nil, nil
        cleared, startHandlers = 0, {}
        local function clear() cleared = cleared + 1 end
        CF8K = { Sweeper = { ServerHandlers = {}, clearTrunk = clear, currentVehicle = {} } }
        for _, n in ipairs(HANDLERS) do CF8K.Sweeper.ServerHandlers[n] = clear end
        for _, n in ipairs(METHODS) do CF8K.Sweeper[n] = clear end
        DAMN = { VehicleMenu = { conditionalSlices = { toggle_SweeperFunctions = function(menu) menu:addSlice("IGUI_StreetSweeper_EmptyTrunk", "tex", clear) end } } }
        for _, list in ipairs({ initModDataHandlers, gameBootHandlers }) do for i = #list, 1, -1 do list[i] = nil end end
        Events = setmetatable({ OnGameStart = { Add = function(fn) startHandlers[#startHandlers + 1] = fn end } }, { __index = realEvents })
        local out, realPrint = {}, print
        print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
        local ok, err = pcall(function()
            for _, f in ipairs({ SERVER, COLLECT, CONFIRM }) do dofile(f) end
            for _, list in ipairs({ initModDataHandlers, gameBootHandlers, startHandlers }) do for _, fn in ipairs(list) do fn() end end
        end)
        print = realPrint
        if not ok then error(err) end
        return table.concat(out, "\n"), #out
    end

    print("情境四之九甲：掃街車在場，伺服器換四個處理器、玩家端換收東西與確認視窗")
    local out, n = loadSweeper({ "\\93fordElgin", "\\damnlib" }, true)
    check(n == 2 and out:find("[93fordElgin] command guard installed", 1, true) ~= nil and MSP_SweeperCollect == nil
        and CF8K.Sweeper.ServerHandlers.clearTrunk == MSP_SweeperCommandGuard.wrapper.clearTrunk, "伺服器：四個處理器換上包裝、不換收東西的函式")
    local content
    local trunk = { getItemContainer = function() return { getCapacityWeight = function() return 0 end } end, setContainerContentAmount = function(_, n) content = n end }
    local car = { getId = function() return 7 end, getScript = function() return { getFullName = function() return "Base.93fordElgin" end } end,
        getPartById = function() return trunk end }
    local seat
    local rider = { getUsername = function() return "smoke" end, getVehicle = function() return seat end }
    local realPrint = print
    print = function() end
    CF8K.Sweeper.ServerHandlers.clearTrunk(rider, { vehicleId = 7, container = "CF8KTrunk" })
    local outside = cleared
    seat = car
    CF8K.Sweeper.ServerHandlers.clearTrunk(rider, { vehicleId = 7, container = "CF8KTrunk" })
    print = realPrint
    check(outside == 0 and cleared == 1 and content == 0, "不在車上清空拒絕、坐在車上照做")
    out, n = loadSweeper({ "93fordElgin", "damnlib" }, false)
    check(n == 2 and out:find("collect via server installed", 1, true) ~= nil and out:find("empty trunk confirm fix installed", 1, true) ~= nil
        and MSP_SweeperCommandGuard == nil and CF8K.Sweeper.removeWorldItem == MSP_SweeperCollect.wrapper.removeWorldItem, "玩家端：換上收東西與確認視窗")
    local action, onclick
    ISModalDialog = { new = function(_, _, _, _, _, _, _, _, fn) onclick = fn return { initialise = function() end, addToUIManager = function() end } end }
    JoypadState, CF8K.Sweeper.currentVehicle = { players = {} }, car
    DAMN.VehicleMenu.conditionalSlices.toggle_SweeperFunctions({ addSlice = function(_, _, _, fn) action = fn end },
        { getPlayerNum = function() return 0 end, getVehicle = function() return car end }, car, "")
    action()
    onclick(nil, { internal = "NO" })
    local afterNo = cleared
    onclick(nil, { internal = "YES" })
    check(afterNo == 0 and cleared == 1, "按「否」不清空、按「是」清空")

    print("情境四之九乙：掃街車缺席＝三支補丁零行為")
    for _, server in ipairs({ true, false }) do
        out, n = loadSweeper({ "damnlib", "MinidoracatServerPatchFor42" }, server)
        check(n == 0 and #initModDataHandlers + #gameBootHandlers + #startHandlers == 0 and MSP_SweeperCommandGuard == nil
            and MSP_SweeperCollect == nil and MSP_SweeperEmptyConfirm == nil, (server and "伺服器" or "玩家端") .. "：不註冊、不設全域表、不印 log")
    end
    isServer, isClient, Events, CF8K, ISModalDialog, JoypadState = realServer, realClient, realEvents, nil, nil, nil
end

-- Lock-Mart M577 砲塔（client/Patches/lockMartM577/MSP_M577Turret.lua）：輪盤 slice 的動作換成原版開關門。上游真檔差分在
-- scripts/test_m577_turret.lua；這裡守住安裝條件（兩個 MOD 都在才裝）與 installed log。
local M577 = MEDIA .. "/client/Patches/lockMartM577/MSP_M577Turret.lua"
local function loadM577(mods)
    local set = {}
    for _, id in ipairs(mods) do set[id] = true end
    function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
    MSP_M577Turret = nil
    DAMN = { VehicleMenu = { conditionalSlices = { toggle_M577RemoteTurret = noop } } }
    for i = #gameBootHandlers, 1, -1 do gameBootHandlers[i] = nil end
    local out, realPrint = {}, print
    print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
    local ok, err = pcall(function()
        dofile(M577)
        for _, fn in ipairs(gameBootHandlers) do fn() end
    end)
    print = realPrint
    if not ok then error(err) end
    return out
end

print("情境四之十：damnlib 與 lockMartM577 都在，砲塔 slice 換上包裝")
lines = loadM577({ "damnlib", "lockMartM577", "MinidoracatServerPatchFor42" })
check(#lines == 1 and lines[1]:find("[lockMartM577] turret slice fix installed", 1, true) ~= nil
    and DAMN.VehicleMenu.conditionalSlices.toggle_M577RemoteTurret == MSP_M577Turret.wrapper
    and MSP_M577Turret.original == noop, "OnGameBoot 時換上包裝、印一行 installed")

print("情境四之十一：只有其中一個在＝砲塔補丁零行為")
for _, only in ipairs({ "damnlib", "lockMartM577" }) do
    lines = loadM577({ only, "MinidoracatServerPatchFor42" })
    check(#gameBootHandlers == 0 and MSP_M577Turret == nil and #lines == 0
        and DAMN.VehicleMenu.conditionalSlices.toggle_M577RemoteTurret == noop, "只有 " .. only .. "：不註冊、不設全域表、不印 log")
end

-- damnlib 給物品指令來源檢查（server/Patches/damnlib/MSP_DamnItemCommandGuard.lua）：上游真檔差分、節流與突變在
-- scripts/test_damn_item_command_guard.lua；這裡守住安裝條件（只在伺服器、damnlib 在場）與「客戶端指令不生物品、製作回呼照常」。
local GUARD = "/server/Patches/damnlib/MSP_DamnItemCommandGuard.lua"
local function guardDamn()
    local damn = { ServerHandlers = {}, given = 0 }
    function damn.ServerHandlers.addItemsToPlayerInventory() damn.given = damn.given + 1 end
    function damn:addItemsToPlayerInventory(items, source, playerObj) self.ServerHandlers.addItemsToPlayerInventory(playerObj, {}) end
    return damn
end
local guardPlayer = { getUsername = function() return "smoke" end }

print("情境四之十二：專用服 damnlib 在場，給物品指令只接受伺服器自己的製作回呼")
MSP_DamnItemCommandGuard = nil
lines = loadDamn(GUARD, { "damnlib", "MinidoracatServerPatchFor42" }, guardDamn())
check(#lines == 1 and lines[1]:find("item command guard installed", 1, true) ~= nil
    and DAMN.ServerHandlers.addItemsToPlayerInventory == MSP_DamnItemCommandGuard.wrapper, "OnInitGlobalModData 時換上包裝、印一行 installed")
local guardLog, realPrint = {}, print
print = function(...) guardLog[#guardLog + 1] = table.concat({ ... }, " ") end
DAMN.ServerHandlers.addItemsToPlayerInventory(guardPlayer, {})
print = realPrint
check(DAMN.given == 0 and #guardLog == 1 and guardLog[1]:find("(1 total)", 1, true) ~= nil, "客戶端指令不生物品、印一行 rejected")
DAMN:addItemsToPlayerInventory({ itemId = "Base.Nails" }, "smoke", guardPlayer)
check(DAMN.given == 1, "製作回呼經 DAMN:addItemsToPlayerInventory 照常給物品")
MSP_DamnItemCommandGuard = nil
local noShared = guardDamn()
noShared.addItemsToPlayerInventory = nil
lines = loadDamn(GUARD, { "damnlib", "MinidoracatServerPatchFor42" }, noShared)
check(#lines == 2 and lines[1]:find("all item requests rejected", 1, true) ~= nil
    and lines[2]:find("item command guard installed", 1, true) ~= nil
    and DAMN.ServerHandlers.addItemsToPlayerInventory == MSP_DamnItemCommandGuard.wrapper, "共用方法不在：處理器照包、印說明行與 installed")
print = function() end
DAMN.ServerHandlers.addItemsToPlayerInventory(guardPlayer, {})
print = realPrint
check(DAMN.given == 0, "共用方法不在：客戶端指令仍不生物品")

print("情境四之十三：單機與 damnlib 缺席＝給物品指令補丁零行為")
local realIsServer = isServer
isServer = function() return false end
MSP_DamnItemCommandGuard = nil
local spDamn = guardDamn()
local spHandler = spDamn.ServerHandlers.addItemsToPlayerInventory
lines = loadDamn(GUARD, { "damnlib", "MinidoracatServerPatchFor42" }, spDamn)
isServer = realIsServer
check(#initModDataHandlers == 0 and MSP_DamnItemCommandGuard == nil and #lines == 0
    and DAMN.ServerHandlers.addItemsToPlayerInventory == spHandler, "單機：不註冊、不設全域表、不印 log、不換函式")
local absentDamn = guardDamn()
local absentHandler = absentDamn.ServerHandlers.addItemsToPlayerInventory
lines = loadDamn(GUARD, { "MinidoracatServerPatchFor42" }, absentDamn)
check(#initModDataHandlers == 0 and MSP_DamnItemCommandGuard == nil and #lines == 0
    and DAMN.ServerHandlers.addItemsToPlayerInventory == absentHandler, "damnlib 缺席：不註冊、不設全域表、不印 log、不換函式")

-- damnlib 裝甲同步指令驗證（server/Patches/damnlib/MSP_DamnArmorCommandGuard.lua）：上游真檔差分、正式服車種掃描與突變在
-- scripts/test_damn_armor_command_guard.lua；這裡守住安裝條件與「別台車的請求拒絕、自己車上補回基準照收」。
local ARMOR = "/server/Patches/damnlib/MSP_DamnArmorCommandGuard.lua"
function instanceof(o, class) return type(o) == "table" and o.class == class end
Vector2f = { new = function() return {} end }
local function armorDamn()
    local damn = { ServerHandlers = {}, updates = 0, dataWrites = 0 }
    function damn.ServerHandlers.updatePartConditions(_, args)
        for _ in pairs(args.conditions) do damn.updates = damn.updates + 1 end
    end
    function damn.ServerHandlers.savePartsCondition() end
    function damn.ServerHandlers.setPartModData() damn.dataWrites = damn.dataWrites + 1 end
    return damn
end
local function armorCar(x)
    local part = { modData = { saveCond = 90 } }
    function part:getId() return "WindowFrontLeft" end
    function part:getCondition() return 20 end
    function part:getModData() return self.modData end
    local car = { class = "BaseVehicle" }
    function car:getScript() return { getFullName = function() return "Base.87chevySuburban" end } end
    function car:getPartById(id) if id == "WindowFrontLeft" then return part end end
    function car:getZ() return 0 end
    function car:getClosestPointOnExtents(px) return (px - x) * (px - x) end
    function car:getMovingSquare() return { getZ = function() return 0 end } end
    return car
end

print("情境四之十四：專用服 damnlib 在場，裝甲同步指令先驗證")
MSP_DamnArmorCommandGuard = nil
lines = loadDamn(ARMOR, { "damnlib", "MinidoracatServerPatchFor42" }, armorDamn())
check(#lines == 1 and lines[1]:find("armor command guard installed", 1, true) ~= nil
    and DAMN.ServerHandlers.updatePartConditions == MSP_DamnArmorCommandGuard.wrapper
    and DAMN.ServerHandlers.savePartsCondition == MSP_DamnArmorCommandGuard.saveWrapper, "OnInitGlobalModData 時換上兩個包裝、印一行 installed")
local mineCar, farCar = armorCar(100), armorCar(200)
local rider = { getUsername = function() return "smoke" end, getVehicle = function() return mineCar end }
local armorLog = {}
print = function(...) armorLog[#armorLog + 1] = table.concat({ ... }, " ") end
DAMN.ServerHandlers.updatePartConditions(rider, { _vehicle = farCar, conditions = { WindowFrontLeft = 90 } })
DAMN.ServerHandlers.updatePartConditions(rider, { _vehicle = mineCar, conditions = { WindowFrontLeft = 90 } })
print = realPrint
check(DAMN.updates == 1 and #armorLog == 1 and armorLog[1]:find("not in or next to Base.87chevySuburban", 1, true) ~= nil,
    "別台車的請求拒絕並印一行、自己車上補回基準照收")
local dataLog = {}
print = function(...) dataLog[#dataLog + 1] = table.concat({ ... }, " ") end
DAMN.ServerHandlers.setPartModData({ getUsername = function() return "smoke-data" end },
    { _vehicle = mineCar, part = "WindowFrontLeft", data = { saveCond = 100 } })
print = realPrint
check(DAMN.dataWrites == 0 and DAMN.ServerHandlers.setPartModData == MSP_DamnArmorCommandGuard.dataWrapper and #dataLog == 1
    and dataLog[1]:find("setPartModData from smoke-data: refused", 1, true) ~= nil, "setPartModData 帶資料的整筆拒絕並印一行")

print("情境四之十五：單機與 damnlib 缺席＝裝甲同步補丁零行為")
for _, case in ipairs({ { "單機", false, { "damnlib", "MinidoracatServerPatchFor42" } }, { "damnlib 缺席", true, { "MinidoracatServerPatchFor42" } } }) do
    isServer = function() return case[2] end
    MSP_DamnArmorCommandGuard = nil
    local d = armorDamn()
    local handler = d.ServerHandlers.updatePartConditions
    lines = loadDamn(ARMOR, case[3], d)
    check(#initModDataHandlers == 0 and MSP_DamnArmorCommandGuard == nil and #lines == 0
        and DAMN.ServerHandlers.updatePartConditions == handler, case[1] .. "：不註冊、不設全域表、不印 log、不換函式")
end
isServer = realIsServer

-- 裝甲車拿取引擎零件（server/Patches/damnlib/MSP_DamnEngineSalvage.lua）：原版與 damnlib 真檔差分、突變在
-- scripts/test_damn_engine_salvage.lua；這裡守住安裝條件與「拿過一次後只算高於下限的部分、不足就拒絕」。
local SALVAGE = "/server/Patches/damnlib/MSP_DamnEngineSalvage.lua"
local function takeClass()
    local cls = {}
    function cls.complete(self) -- 原版的形狀：依耐久給零件、引擎歸 0、回 true
        self.character.got = self.character.got + math.floor(self.part:getCondition() / 4)
        self.part:setCondition(0)
        return true
    end
    return cls
end
local function salvageCar(script)
    local part = { cond = 60, modData = { saveCond = 60 }, class = "VehiclePart" }
    function part:getId() return "Engine" end
    function part:getCondition() return self.cond end
    function part:setCondition(c) self.cond = c end
    function part:getModData() return self.modData end
    local car = { part = part, transmits = 0, class = "BaseVehicle" }
    function car:getScript() return { getFullName = function() return script end } end
    function car:getSqlId() return 42 end
    function car:transmitPartModData() self.transmits = self.transmits + 1 end
    return car
end
local salvageLog
local function salvageTake(car, who)
    salvageLog = {}
    print = function(...) salvageLog[#salvageLog + 1] = table.concat({ ... }, " ") end
    local result = ISTakeEngineParts.complete({ part = car.part, vehicle = car, item = {}, character = who })
    print = realPrint
    return result
end
local function salvageLogged(text) return #salvageLog == 1 and salvageLog[1]:find(text, 1, true) ~= nil end

print("情境四之十六：專用服 damnlib 在場，拿過引擎零件的裝甲車只算高於下限的部分")
MSP_DamnEngineSalvage = nil
MSP_DamnArmorCommandGuard = { ARMOR = { ["Base.86oshkoshUSMC"] = true }, FLOOR = { ["Base.86oshkoshUSMC"] = { Engine = 19 } }, recent = {} }
ISTakeEngineParts = takeClass()
local takeOriginal = ISTakeEngineParts.complete
lines = loadDamn(SALVAGE, { "damnlib", "MinidoracatServerPatchFor42" }, {})
check(#lines == 1 and lines[1]:find("engine salvage guard installed", 1, true) ~= nil
    and ISTakeEngineParts.complete == MSP_DamnEngineSalvage.wrapper and MSP_DamnEngineSalvage.inner == takeOriginal,
    "OnInitGlobalModData 時包上 complete、印一行 installed")
local armored, plain = salvageCar("Base.86oshkoshUSMC"), salvageCar("Base.CarNormal")
local mech = { got = 0, getUsername = function() return "smoke" end }
function mech:getInventory() return { getCountType = function() return self.got end } end
check(salvageTake(armored, mech) == true and mech.got == 15 and armored.part.cond == 0 and armored.part.modData.saveCond == 0
    and armored.part.modData["msp:engineHarvested"] == true and armored.transmits == 1
    and salvageLogged("engine parts taken: Base.86oshkoshUSMC vehicle=42 engine=60 parts=15 by smoke"),
    "第一次照原版全給，拿完清基準、記標記、送出、印一行紀錄")
armored.part.cond = 19
check(salvageTake(armored, mech) == false and mech.got == 15 and armored.part.cond == 19
    and salvageLogged("engine salvage refused Base.86oshkoshUSMC Engine 19 (floor 19) by smoke (1 total)"),
    "補回下限後再拿：拒絕、沒有零件、耐久不變、印一行")
armored.part.cond = 60
check(salvageTake(armored, mech) == true and mech.got == 25 and armored.part.cond == 0
    and salvageLogged("vehicle=42 engine=60 parts=10 by smoke"), "修到 60 再拿：只算高於下限的 41（10 個），紀錄寫實際拿到的數量")
check(salvageTake(plain, mech) == true and mech.got == 40 and plain.part.modData.saveCond == 60
    and plain.part.modData["msp:engineHarvested"] == nil and plain.transmits == 0
    and salvageLogged("engine parts taken: Base.CarNormal vehicle=42 engine=60 parts=15 by smoke"),
    "非裝甲車：照原版、零件資料不動、印一行紀錄")

print("情境四之十七：單機與 damnlib 缺席＝拿引擎零件補丁零行為")
for _, case in ipairs({ { "單機", false, { "damnlib", "MinidoracatServerPatchFor42" } }, { "damnlib 缺席", true, { "MinidoracatServerPatchFor42" } } }) do
    isServer = function() return case[2] end
    MSP_DamnEngineSalvage = nil
    ISTakeEngineParts = takeClass()
    local fn = ISTakeEngineParts.complete
    lines = loadDamn(SALVAGE, case[3], {})
    check(#initModDataHandlers == 0 and MSP_DamnEngineSalvage == nil and #lines == 0 and ISTakeEngineParts.complete == fn,
        case[1] .. "：不註冊、不設全域表、不印 log、不換函式")
end
isServer = realIsServer
MSP_DamnArmorCommandGuard, ISTakeEngineParts = nil, nil

local function loadSling(file, mods, client)
    local set = {}
    for _, id in ipairs(mods) do set[id] = true end
    function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
    MSP_AliceLegacyCleanupServer, MSP_AliceLegacyCleanup = nil, nil
    for i = #clientCommandHandlers, 1, -1 do clientCommandHandlers[i] = nil end
    local realIsClient = isClient
    isClient, isServer = function() return client end, function() return not client end
    local out = {}
    print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
    local ok, err = pcall(dofile, file)
    print, isClient, isServer = realPrint, realIsClient, realIsServer
    if not ok then error(err) end
    return out
end
local SLING_MODS = { "alicesWeaponSling", "MinidoracatServerPatchFor42" }

-- Alice's Weapon Sling 多人模式清舊零件（server/…/MSP_AliceLegacyCleanupServer.lua、client/…/MSP_AliceLegacyCleanup.lua）：
-- 上游真檔差分與突變在 scripts/test_alice_legacy_cleanup.lua；這裡守住安裝條件，上游表用假的。
local LEGACY_SERVER = MEDIA .. "/server/Patches/alicesWeaponSling/MSP_AliceLegacyCleanupServer.lua"
local LEGACY_CLIENT = MEDIA .. "/client/Patches/alicesWeaponSling/MSP_AliceLegacyCleanup.lua"
local function fakeAws()
    local clean, remove = function() end, function() end
    AliceWeaponSling = { WeightReductionPart = { cleanCharacter = clean, remove = remove, PART_FULL_TYPE = "Base.X", PART_TYPE = "Sling", MODDATA_KEY = "K" } }
    return clean, remove
end

print("情境四之十八：alicesWeaponSling 在場，伺服器註冊清舊零件指令、MP 客戶端換上游清理的兩個函式")
fakeAws()
lines = loadSling(LEGACY_SERVER, SLING_MODS, false)
check(#clientCommandHandlers == 1 and MSP_AliceLegacyCleanupServer ~= nil and #lines == 1
    and lines[1]:find("legacy cleanup fix installed", 1, true) ~= nil, "伺服器：註冊一個處理器、印一行 installed")
fakeAws()
lines = loadSling(LEGACY_CLIENT, SLING_MODS, true)
check(MSP_AliceLegacyCleanup ~= nil and AliceWeaponSling.WeightReductionPart.cleanCharacter == MSP_AliceLegacyCleanup.clean
    and AliceWeaponSling.WeightReductionPart.remove == MSP_AliceLegacyCleanup.remove and #lines == 0, "MP 客戶端：換上兩個函式、不印 log")

print("情境四之十九：alicesWeaponSling 缺席、載錯一側或形狀不符＝清舊零件補丁零行為")
AliceWeaponSling = nil
lines = loadSling(LEGACY_SERVER, { "MinidoracatServerPatchFor42" }, false)
check(#clientCommandHandlers == 0 and MSP_AliceLegacyCleanupServer == nil and #lines == 0, "伺服器、上游缺席：不註冊、不設全域表、不印 log")
lines = loadSling(LEGACY_CLIENT, { "MinidoracatServerPatchFor42" }, true)
check(MSP_AliceLegacyCleanup == nil and #lines == 0, "客戶端、上游缺席：不設全域表、不印 log")
local legacyClean, legacyRemove = fakeAws()
lines = loadSling(LEGACY_SERVER, SLING_MODS, true)
check(#clientCommandHandlers == 0 and MSP_AliceLegacyCleanupServer == nil, "伺服器檔在客戶端不載入")
lines = loadSling(LEGACY_CLIENT, SLING_MODS, false)
check(MSP_AliceLegacyCleanup == nil and AliceWeaponSling.WeightReductionPart.cleanCharacter == legacyClean
    and AliceWeaponSling.WeightReductionPart.remove == legacyRemove, "客戶端檔在伺服器（含單機）不載入、不換函式")
AliceWeaponSling.WeightReductionPart.remove = nil
lines = loadSling(LEGACY_CLIENT, SLING_MODS, true)
check(MSP_AliceLegacyCleanup == nil and #lines == 1 and lines[1]:find("legacy cleanup fix NOT installed", 1, true) ~= nil
    and AliceWeaponSling.WeightReductionPart.cleanCharacter == legacyClean, "客戶端、上游形狀不符：印一行 NOT installed、不換")
AliceWeaponSling = nil

-- damnlib 零件指令驗證（server/Patches/damnlib/MSP_DamnPartCommandGuard.lua）：上游真檔差分、正式服零件設定掃描與突變在
-- scripts/test_damn_part_command_guard.lua；這裡守住安裝條件與「伺服器沒記到預設設定的補裝請求拒絕」。
local PART_GUARD = "/server/Patches/damnlib/MSP_DamnPartCommandGuard.lua"
local function partDamn()
    local damn = { ServerHandlers = {}, Parts = {}, installs = 0 }
    function damn.ServerHandlers.silentPartInstall() damn.installs = damn.installs + 1 end
    function damn.ServerHandlers.syncPartAnimation() end
    function damn.Parts.initPartFn() end
    function damn.vehicleIsManaged() return true end
    return damn
end

print("情境四之二十：專用服 damnlib 在場，零件指令先驗證")
MSP_DamnPartCommandGuard = nil
lines = loadDamn(PART_GUARD, { "damnlib", "MinidoracatServerPatchFor42" }, partDamn())
local partWrap = MSP_DamnPartCommandGuard and MSP_DamnPartCommandGuard.wrapper or {}
check(#lines == 1 and lines[1]:find("part command guard installed", 1, true) ~= nil
    and DAMN.ServerHandlers.silentPartInstall == partWrap.silentPartInstall and partWrap.silentPartInstall ~= nil
    and DAMN.ServerHandlers.syncPartAnimation == partWrap.syncPartAnimation and partWrap.syncPartAnimation ~= nil
    and DAMN.Parts.initPartFn == partWrap.initPartFn and partWrap.initPartFn ~= nil, "OnInitGlobalModData 時換上三個包裝、印一行 installed")
local slot = { modData = {} }
function slot:getInventoryItem() return nil end
function slot:getModData() return self.modData end
local partCar = { class = "BaseVehicle" }
function partCar:getPartById(id) if id == "DAMNBumperFront" then return slot end end
function partCar:getScript() return { getFullName = function() return "Base.SmokeCar" end } end
local partLog = {}
print = function(...) partLog[#partLog + 1] = table.concat({ ... }, " ") end
DAMN.ServerHandlers.silentPartInstall(guardPlayer, { _vehicle = partCar, part = "DAMNBumperFront", item = "Base.Katana" })
print = realPrint
check(DAMN.installs == 0 and #partLog == 1 and partLog[1]:find("no default for Base.SmokeCar DAMNBumperFront", 1, true) ~= nil,
    "伺服器沒記到預設設定的補裝請求拒絕並印一行")

print("情境四之二十一：單機與 damnlib 缺席＝零件指令補丁零行為")
for _, case in ipairs({ { "單機", false, { "damnlib", "MinidoracatServerPatchFor42" } }, { "damnlib 缺席", true, { "MinidoracatServerPatchFor42" } } }) do
    isServer = function() return case[2] end
    MSP_DamnPartCommandGuard = nil
    local d = partDamn()
    local handler = d.ServerHandlers.silentPartInstall
    lines = loadDamn(PART_GUARD, case[3], d)
    check(#initModDataHandlers == 0 and MSP_DamnPartCommandGuard == nil and #lines == 0
        and DAMN.ServerHandlers.silentPartInstall == handler, case[1] .. "：不註冊、不設全域表、不印 log、不換函式")
end
isServer = realIsServer

-- KI5:sendVehicleCommandWrapper（client/Patches/MSP_KI5ArmorCommandWrapper.lua）：上游真檔差分與突變在
-- scripts/test_ki5_armor_command_wrapper.lua；這裡守住安裝條件：不是伺服器、damnlib 與適用車包在場，OnGameBoot 時才補。
local KI5_WRAP = MEDIA .. "/client/Patches/MSP_KI5ArmorCommandWrapper.lua"
local function loadKI5Wrap(mods, server, defined)
    local set, applied, out = {}, {}, {}
    for _, id in ipairs(mods) do set[id] = true end
    function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
    KI5 = { sendVehicleCommandWrapper = defined }
    DAMN = { Armor = { setPartCondition = function(_, part, c) applied[#applied + 1] = { part = part, c = c } end } }
    for i = #gameBootHandlers, 1, -1 do gameBootHandlers[i] = nil end
    isServer = function() return server end
    print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
    local ok, err = pcall(function()
        dofile(KI5_WRAP)
        for _, fn in ipairs(gameBootHandlers) do fn() end
    end)
    print, isServer = realPrint, realIsServer
    if not ok then error(err) end
    return out, applied
end

print("情境四之二十二：客戶端 damnlib 與 '67 GT500 在場，OnGameBoot 時補上 KI5:sendVehicleCommandWrapper")
local applied
lines, applied = loadKI5Wrap({ "damnlib", "67gt500", "MinidoracatServerPatchFor42" }, false)
local engine = {}
KI5:sendVehicleCommandWrapper(nil, engine, "setPartCondition", { condition = 80 })
check(#lines == 0 and #gameBootHandlers == 1 and #applied == 1 and applied[1].part == engine and applied[1].c == 80,
    "定義函式、轉給 DAMN.Armor:setPartCondition、不印 log")

lines, applied = loadKI5Wrap({ "damnlib", "69fordMustang", "MinidoracatServerPatchFor42" }, false)
KI5:sendVehicleCommandWrapper(nil, engine, "setPartCondition", { condition = 45 })
check(#lines == 0 and #applied == 1 and applied[1].part == engine and applied[1].c == 45, "只有野馬車包也能轉送引擎耐久")

print("情境四之二十三：伺服器、車包都缺席、已有定義＝KI5 補丁零行為")
lines = loadKI5Wrap({ "damnlib", "67gt500", "MinidoracatServerPatchFor42" }, true)
check(#gameBootHandlers == 0 and KI5.sendVehicleCommandWrapper == nil and #lines == 0, "伺服器：不註冊、不定義")
lines = loadKI5Wrap({ "damnlib", "MinidoracatServerPatchFor42" }, false)
check(#gameBootHandlers == 0 and KI5.sendVehicleCommandWrapper == nil and #lines == 0, "車包都缺席：不註冊、不定義")
lines = loadKI5Wrap({ "damnlib", "82porsche911", "MinidoracatServerPatchFor42" }, false, noop)
check(KI5.sendVehicleCommandWrapper == noop and #lines == 0, "已經有人定義：不蓋掉")

-- KI5 零件配方（shared/Patches/MSP_KI5PartRecipes.lua）：載入時把空殼配方就地 Load。完整差分與突變在
-- scripts/test_ki5_part_recipes.lua；這裡守住安裝條件：上游缺席零行為，上游在時每條 Load 一次、索引只重建一次。
local PARTS = MEDIA .. "/shared/Patches/MSP_KI5PartRecipes.lua"
local PARTS_DATA = dofile(MEDIA .. "/shared/Patches/MSP_KI5PartRecipesData.lua")
local function fakeRecipe()
    local r = { loads = 0, outputs = 0, n = 0 }
    local tags = { clear = function() end, add = function() end }
    local inputs = { size = function() return r.n end, clear = function() r.n = 0 end }
    function r:getModTags() return tags end
    function r:getInputs() return inputs end
    function r:getOutputCount() return self.outputs end
    function r:OnScriptsLoaded() end
    function r:Load(_, body)
        self.loads, self.outputs = self.loads + 1, 1
        self.n = select(2, body:match("inputs%s*(%b{})"):gsub(",", ""))
    end
    return r
end
local function loadParts(mods)
    local set, recipes, out = {}, {}, { inits = 0, loads = 0, lines = {} }
    for _, id in ipairs(mods) do set[id] = true end
    function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
    function getScriptManager()
        return {
            getItem = function(_, full) return { getFullName = function() return full end } end,
            getCraftRecipe = function(_, full)
                recipes[full] = recipes[full] or fakeRecipe()
                return recipes[full]
            end,
        }
    end
    CraftRecipeManager = { Init = function() out.inits = out.inits + 1 end }
    local realRequire, realPrint = require, print
    require = function() return PARTS_DATA end
    print = function(...) out.lines[#out.lines + 1] = table.concat({ ... }, " ") end
    local ok, err = pcall(dofile, PARTS)
    require, print = realRequire, realPrint
    if not ok then error(err) end
    for _, r in pairs(recipes) do out.loads = out.loads + r.loads end
    return out
end

print("情境五：KI5 零件配方，上游都缺席＝零行為")
local parts = loadParts({ "MinidoracatServerPatchFor42", "rSemiTruck" })
check(parts.loads == 0 and parts.inits == 0 and #parts.lines == 0, "不 Load、不重建索引、不印 log")

print("情境六：KI5 零件配方，上游都在")
local partMods = {}
for _, p in ipairs(PARTS_DATA.parts) do partMods[#partMods + 1] = p.mod end
parts = loadParts(partMods)
check(parts.loads == #PARTS_DATA.parts and parts.inits == 1, "每條 Load 一次、索引重建一次")
check(#parts.lines == 1 and parts.lines[1]:find("installed " .. #PARTS_DATA.parts .. " part recipes", 1, true) ~= nil,
    "只印一行 installed")

-- M101A2 軍用小拖車（shared/Patches/86chevyCUCV/MSP_M101A2Trailer.lua）：載入時補 2 條配方的 MetaRecipe 與篷布拆裝位置。
-- 上游真檔逐欄差分與突變在 scripts/test_m101a2_trailer.lua；這裡守住安裝條件、各 Load 一次與 log。
local M101A2 = MEDIA .. "/shared/Patches/86chevyCUCV/MSP_M101A2Trailer.lua"
local function loadM101A2(mods)
    local set, out = {}, { loads = {}, lines = {} }
    for _, id in ipairs(mods) do set[id] = true end
    function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
    local function script(name)
        local s = {}
        function s:Load(_, body) out.loads[#out.loads + 1] = name; self.meta = body:match("MetaRecipe = ([%w]+)") end
        function s:getMetaRecipe() return self.meta end
        function s:getScriptObjectFullType() return name end
        function s:getPartById() return {} end
        function s:getAreaById(id) return id == "TireFrontLeft" and {} or nil end
        return s
    end
    function getScriptManager()
        return { getCraftRecipe = function(_, full) return script(full) end, getVehicle = function(_, full) return script(full) end }
    end
    local realPrint = print
    print = function(...) out.lines[#out.lines + 1] = table.concat({ ... }, " ") end
    local ok, err = pcall(dofile, M101A2)
    print = realPrint
    if not ok then error(err) end
    return out
end

print("情境六之二：86chevyCUCV 在場，補 M101A2 小拖車的 2 條配方與篷布位置")
local m101 = loadM101A2({ "86chevyCUCV", "MinidoracatServerPatchFor42" })
check(table.concat(m101.loads, " ") == "Base.M101A2.MakeTarp Base.M101A2.MakeTrunkLid Base.TrailerM101A2cargo", "三項各 Load 一次")
check(#m101.lines == 3 and select(2, table.concat(m101.lines, "\n"):gsub("%[M101A2Trailer%] installed ", "")) == 3, "各印一行 installed")

print("情境六之三：86chevyCUCV 缺席＝小拖車補丁零行為")
m101 = loadM101A2({ "damnlib", "92amgeneralM998", "MinidoracatServerPatchFor42" })
check(#m101.loads == 0 and #m101.lines == 0, "不 Load、不印 log")

-- 車輛零件修正（shared/Patches/MSP_VehicleFixes.lua）：上游真檔逐項差分與突變在 scripts/test_vehicle_fixes.lua；
-- 這裡守住上游缺席零行為，以及上游在場但每一項都查不到時不出錯、不補電池。
local function loadVehicleFixes(mods)
    local set, out = {}, { lines = {} }
    for _, id in ipairs(mods) do set[id] = true end
    function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
    function getScriptManager()
        return setmetatable({}, { __index = function() return function() return nil end end })
    end
    local realPrint, realEvent = print, Events.OnSpawnVehicleEnd
    Events.OnSpawnVehicleEnd = { Add = function() out.handler = true end }
    print = function(...) out.lines[#out.lines + 1] = table.concat({ ... }, " ") end
    local ok, err = pcall(dofile, MEDIA .. "/shared/Patches/MSP_VehicleFixes.lua")
    print, Events.OnSpawnVehicleEnd = realPrint, realEvent
    if not ok then error(err) end
    return out
end

print("情境六之四：11 個車輛 MOD 都缺席＝車輛零件修正零行為")
local vfix = loadVehicleFixes({ "tsarslib", "MinidoracatServerPatchFor42" })
check(#vfix.lines == 0 and not vfix.handler, "不印 log、不掛事件")

print("情境六之五：11 個車輛 MOD 在場但零件、配方、修理全都查不到")
vfix = loadVehicleFixes({ "lockMartM577", "86fordE150", "89defender", "82oshkoshM911", "rSemiTruck", "90pierceArrow", "63beetle", "Lawnmower",
    "damnlib", "KI5campers", "76chevyKseries" })
local vfixLog = table.concat(vfix.lines, "\n")
check(#vfix.lines == 30 and select(2, vfixLog:gsub("%[VehicleFixes%] skip ", "")) == 30 and not vfixLog:find(": failed ", 1, true) and not vfix.handler,
    "30 項各印一行 skip、沒有 Lua 錯誤，不掛事件")

-- M923 軍卡駕駛室碰撞箱（shared/Patches/83amgeneralM923/MSP_M923GateClearance.lua）：上游真檔差分與突變在
-- scripts/test_m923_gate_clearance.lua；這裡守住安裝條件，以及專用伺服器不碰物理引擎。
local function loadM923(mods, server)
    local set, out = {}, { lines = {}, sent = 0 }
    for _, id in ipairs(mods) do set[id] = true end
    function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
    local function vec(x, y, z)
        local v = { x, y, z }
        return { x = function() return v[1] end, y = function() return v[2] end, z = function() return v[3] end, set = function(_, a, b, c) v = { a, b, c } end }
    end
    local at, size, turn = vec(0, 1.77417, 1.11996), vec(1.81998, 0.73998, 1.42002), vec(0, 0, 0)
    local cab = { getTypeString = function() return "box" end, getOffset = function() return at end, getExtents = function() return size end, getRotate = function() return turn end }
    function getScriptManager()
        return { getVehicle = function(_, full)
            return { getFullName = function() return full end, getPhysicsShapeCount = function() return 2 end,
                getPhysicsShape = function() return cab end, toBullet = function() out.sent = out.sent + 1 end }
        end }
    end
    local realPrint, realServer = print, isServer
    function isServer() return server end
    print = function(...) out.lines[#out.lines + 1] = table.concat({ ... }, " ") end
    local ok, err = pcall(dofile, MEDIA .. "/shared/Patches/83amgeneralM923/MSP_M923GateClearance.lua")
    print, isServer = realPrint, realServer
    if not ok then error(err) end
    out.top = at:y() + size:y() / 2
    return out
end

print("情境六之六：83amgeneralM923 在場，駕駛室碰撞箱壓低；專用伺服器不碰物理引擎")
local m923 = loadM923({ "\\83amgeneralM923", "MinidoracatServerPatchFor42" }, false)
check(m923.sent == 1 and math.abs(m923.top - 1.84) < 1e-9 and #m923.lines == 1 and m923.lines[1]:find("cab collision lowered", 1, true), "客戶端：壓低、送物理引擎一次、印一行")
m923 = loadM923({ "\\83amgeneralM923", "MinidoracatServerPatchFor42" }, true)
check(m923.sent == 0 and math.abs(m923.top - 1.84) < 1e-9 and #m923.lines == 1, "專用伺服器：數值一樣、不呼叫 toBullet")

print("情境六之七：83amgeneralM923 缺席＝碰撞箱補丁零行為")
m923 = loadM923({ "damnlib", "MinidoracatServerPatchFor42" }, false)
check(m923.sent == 0 and m923.top > 2.14 and #m923.lines == 0, "不改、不送、不印 log")

-- Machinery 地圖砂輪機（shared/Patches/Machinery/MSP_MachineryWorldGrinder.lua）：包 Machinery.Registry.getEntityScriptName。
-- 上游真檔差分與突變在 scripts/test_machinery_world_grinder.lua；這裡守住安裝條件與 installed log。
local GRINDER = MEDIA .. "/shared/Patches/Machinery/MSP_MachineryWorldGrinder.lua"
local function loadGrinder(mods)
    local set = {}
    for _, id in ipairs(mods) do set[id] = true end
    function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
    MSP_MachineryWorldGrinder, ComponentType = nil, { Script = "Script" }
    Machinery = { Registry = { getEntityScriptName = noop, entityToMachine = {} } }
    for i = #gameBootHandlers, 1, -1 do gameBootHandlers[i] = nil end
    local out, realPrint = {}, print
    print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
    local ok, err = pcall(function()
        dofile(GRINDER)
        for _, fn in ipairs(gameBootHandlers) do fn() end
    end)
    print = realPrint
    if not ok then error(err) end
    return out
end

print("情境七：Machinery 在場，OnGameBoot 時包住 getEntityScriptName")
lines = loadGrinder({ "Machinery", "MinidoracatServerPatchFor42" })
check(#lines == 1 and lines[1]:find("[Machinery] world grinder fix installed", 1, true) ~= nil
    and Machinery.Registry.getEntityScriptName == MSP_MachineryWorldGrinder.wrapper
    and MSP_MachineryWorldGrinder.original == noop, "OnGameBoot 時換上包裝、印一行 installed")

print("情境八：Machinery 缺席＝砂輪機補丁零行為")
lines = loadGrinder({ "MinidoracatServerPatchFor42" })
check(#gameBootHandlers == 0 and MSP_MachineryWorldGrinder == nil and #lines == 0
    and Machinery.Registry.getEntityScriptName == noop, "不註冊、不設全域表、不印 log")

-- 雛菊郡 6 張自訂房 loot 表（server/Patches/Daisy County B42 version/MSP_DaisyLootTables.lua）：OnPostDistributionMerge 時設成 nil。
-- 上游真檔差分與突變在 scripts/test_daisy_loot_tables.lua；這裡守住安裝條件、清哪些鍵與 log。
local DAISY = MEDIA .. "/server/Patches/Daisy County B42 version/MSP_DaisyLootTables.lua"
local DAISY_ROOMS = { "Qiushengzhilu", "Bier", "Kaifazhe", "Laosiji", "Dachui", "Yinhang" }
-- 回傳 log 與補丁註冊的處理器數；有註冊就照引擎觸發一次
local function loadDaisy(mods, rooms)
    local set = {}
    for _, id in ipairs(mods) do set[id] = true end
    function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
    SuburbsDistributions = { Benzi = { all = {} } }
    for _, room in ipairs(rooms) do SuburbsDistributions[room] = { all = {} } end
    for i = #postDistMergeHandlers, 1, -1 do postDistMergeHandlers[i] = nil end
    local out, realPrint, n = {}, print, 0
    print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
    local ok, err = pcall(function()
        dofile(DAISY)
        n = #postDistMergeHandlers
        for _, fn in ipairs(postDistMergeHandlers) do fn() end
    end)
    print = realPrint
    if not ok then error(err) end
    return out, n
end
local function daisyLeft()
    local left = 0
    for _, room in ipairs(DAISY_ROOMS) do if SuburbsDistributions[room] ~= nil then left = left + 1 end end
    return left
end

print("情境九：雛菊郡在場（\\ 前綴寫法），OnPostDistributionMerge 時拿掉 6 張房表")
local n
lines, n = loadDaisy({ "\\Daisy County B42 version", "MinidoracatServerPatchFor42" }, DAISY_ROOMS)
check(n == 1 and daisyLeft() == 0 and SuburbsDistributions.Benzi ~= nil and #lines == 1
    and lines[1]:find("[Daisy County] removed 6 custom room loot tables", 1, true) ~= nil,
    "只註冊一次、6 張變 nil、其他房表留著、印一行 removed 6")
local without = {}
for _, room in ipairs(DAISY_ROOMS) do if room ~= "Bier" then without[#without + 1] = room end end
lines = loadDaisy({ "Daisy County B42 version" }, without)
check(daisyLeft() == 0 and #lines == 1 and lines[1]:find("removed 5/6 custom room loot tables; not found: Bier", 1, true) ~= nil,
    "上游少一張表：其餘照清、印 not found")

print("情境十：雛菊郡缺席（只有 items part）＝loot 表補丁零行為")
lines, n = loadDaisy({ "Daisy County B42 version(items part)", "MinidoracatServerPatchFor42" }, DAISY_ROOMS)
check(n == 0 and daisyLeft() == #DAISY_ROOMS and #lines == 0, "不註冊、不改表、不印 log")

-- Machinery 指令驗證（server/Patches/Machinery/MSP_MachineryCommandGuard.lua）：包 Service.execute、原版搬運五個函式與 ISBuildIsoEntity.setInfo。
-- 上游真檔差分與突變在 scripts/test_machinery_command_guard.lua；這裡守住安裝條件與 installed log。
local COMMAND_GUARD = MEDIA .. "/server/Patches/Machinery/MSP_MachineryCommandGuard.lua"
local GUARD_PROPS = { "pickUpMoveableInternal", "pickUpMoveable", "placeMoveableInternal", "placeMoveable", "rotateMoveable" }
local function guardEnv()
    local env = { execute = function() end, setInfo = function() end, props = {}, loads = 0 }
    Machinery = {
        Service = { execute = env.execute, getState = noop, getObjectFromArgs = noop, isPlayerNear = noop, MOD_DATA_KEY = "Machinery" },
        Registry = { getForEntity = noop, spriteToMachine = { industry_04_20 = { machineId = "m" } }, entityToMachine = { E = "m" } },
    }
    ISMoveableSpriteProps = { getSpriteGridInfo = noop }
    for _, name in ipairs(GUARD_PROPS) do
        env.props[name] = function() end
        ISMoveableSpriteProps[name] = env.props[name]
    end
    ISBuildIsoEntity = { setInfo = env.setInfo }
    ComponentType = { Script = "Script", SpriteConfig = "SpriteConfig" }
    MapObjects = { OnLoadWithSprite = function(names) env.loads = #names end }
    local tables = {}
    ModData = {
        getOrCreate = function(tag) tables[tag] = tables[tag] or {} return tables[tag] end,
        get = function(tag) return tables[tag] end,
        add = function(tag, t) tables[tag] = t end,
    }
    function getGameTime() return { getWorldAgeHours = function() return 10 end } end
    local entity = {
        getName = function() return "E" end,
        getComponentScriptFor = function() return { getAllTileNames = function() return javaList({ "craft_E_0" }) end } end,
    }
    function getScriptManager() return { getAllGameEntities = function() return javaList({ entity }) end } end
    return env
end
local function loadCommandGuard(mods, server)
    local set = {}
    for _, id in ipairs(mods) do set[id] = true end
    function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
    function isServer() return server end
    MSP_MachineryCommandGuard = nil
    for i = #initModDataHandlers, 1, -1 do initModDataHandlers[i] = nil end
    local out, realPrint = {}, print
    print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
    local ok, err = pcall(function()
        dofile(COMMAND_GUARD)
        for _, fn in ipairs(initModDataHandlers) do fn(false) end
    end)
    print = realPrint
    function isServer() return true end
    if not ok then error(err) end
    return out
end
local function untouched(env)
    for _, name in ipairs(GUARD_PROPS) do
        if ISMoveableSpriteProps[name] ~= env.props[name] then return false end
    end
    return Machinery.Service.execute == env.execute and ISBuildIsoEntity.setInfo == env.setInfo and env.loads == 0
end

print("情境十一：Machinery 在場（伺服器），OnInitGlobalModData 時包住指令入口與搬運")
local guardTest = guardEnv()
lines = loadCommandGuard({ "Machinery", "MinidoracatServerPatchFor42" }, true)
local CG = MSP_MachineryCommandGuard
local guardWrapped = CG and Machinery.Service.execute == CG.wrapper.execute and CG.original.execute == guardTest.execute
    and ISBuildIsoEntity.setInfo == CG.wrapper.setInfo and CG.original.setInfo == guardTest.setInfo
for _, name in ipairs(GUARD_PROPS) do
    guardWrapped = guardWrapped and ISMoveableSpriteProps[name] == CG.wrapper[name] and CG.original[name] == guardTest.props[name]
end
check(#lines == 1 and lines[1]:find("[Machinery] command guard installed (2 load sprites, 0 entity scripts unresolved)", 1, true) ~= nil
    and guardWrapped and guardTest.loads == 2, "換上七個包裝、登記地圖與做出來的機器圖塊、印一行 installed")

print("情境十二：Machinery 缺席、或不是伺服器＝指令驗證零行為")
guardTest = guardEnv()
lines = loadCommandGuard({ "MinidoracatServerPatchFor42" }, true)
check(#initModDataHandlers == 0 and MSP_MachineryCommandGuard == nil and #lines == 0 and untouched(guardTest),
    "Machinery 缺席：不註冊、不設全域表、不印 log")
guardTest = guardEnv()
lines = loadCommandGuard({ "Machinery", "MinidoracatServerPatchFor42" }, false)
check(#initModDataHandlers == 0 and MSP_MachineryCommandGuard == nil and #lines == 0 and untouched(guardTest),
    "單機／客戶端：不註冊、不設全域表、不印 log")

print("情境十三：上游形狀不符＝什麼都不換")
guardTest = guardEnv()
Machinery.Service.getObjectFromArgs = nil
lines = loadCommandGuard({ "Machinery", "MinidoracatServerPatchFor42" }, true)
check(#lines == 1 and lines[1]:find("[Machinery] command guard NOT installed", 1, true) ~= nil
    and MSP_MachineryCommandGuard == nil and untouched(guardTest), "印一行 NOT installed、七個函式與圖塊登記都不動")

-- tsarslib 家電轉換驗證（server/Patches/tsarslib/MSP_TsarConvertApplianceGuard.lua）：上游真檔差分、選單逐項比對與突變在
-- scripts/test_tsar_convert_appliance_guard.lua；這裡守住安裝條件與「主物品欄裡表上的轉換照常、表外的名稱拒絕」。
do
    local CONVERT = MEDIA .. "/server/Patches/tsarslib/MSP_TsarConvertApplianceGuard.lua"
    local converted, upstreamComplete
    local function loadConvert(mods, server)
        local set = {}
        for _, id in ipairs(mods) do set[id] = true end
        function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
        function isServer() return server end
        MSP_TsarConvertApplianceGuard, converted = nil, {}
        upstreamComplete = function(self) converted[#converted + 1] = self.newItemName return true end
        TCISConvertAppliance = { complete = upstreamComplete }
        for i = #initModDataHandlers, 1, -1 do initModDataHandlers[i] = nil end
        local out = {}
        print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
        local ok, err = pcall(function()
            dofile(CONVERT)
            for _, fn in ipairs(initModDataHandlers) do fn(false) end
        end)
        print = realPrint
        function isServer() return true end
        if not ok then error(err) end
        return out
    end

    print("情境十四：tsarslib 在場（伺服器），家電轉換先驗證")
    local out = loadConvert({ "tsarslib", "MinidoracatServerPatchFor42" }, true)
    check(#out == 1 and out[1]:find("appliance conversion guard installed", 1, true) ~= nil
        and TCISConvertAppliance.complete == MSP_TsarConvertApplianceGuard.wrapper, "OnInitGlobalModData 時換上包裝、印一行 installed")
    local inv = { contains = function() return true end }
    local owner = { class = "IsoPlayer", getInventory = function() return inv end, getUsername = function() return "smoke" end,
        getPrimaryHandItem = function() end, getSecondaryHandItem = function() end }
    local oven = { class = "Moveable", getContainer = function() return inv end, getWorldSprite = function() return "appliances_cooking_01_0" end }
    function getItem(name) return { name = name } end
    local rejected = {}
    print = function(...) rejected[#rejected + 1] = table.concat({ ... }, " ") end
    local legit = TCISConvertAppliance.complete({ character = owner, item = oven, container = inv, newItemName = "ATA2.TransportOven" })
    local forged = TCISConvertAppliance.complete({ character = owner, item = oven, container = inv, newItemName = "Base.Katana" })
    print = realPrint
    check(legit == true and forged == false and #converted == 1 and converted[1] == "ATA2.TransportOven" and #rejected == 1
        and rejected[1]:find("rejected from smoke", 1, true) ~= nil, "表上的轉換交給上游、表外的名稱拒絕並印一行")

    print("情境十五：tsarslib 缺席、或不是伺服器＝家電轉換補丁零行為")
    for _, case in ipairs({ { "tsarslib 缺席", { "MinidoracatServerPatchFor42" }, true }, { "單機／客戶端", { "tsarslib" }, false } }) do
        out = loadConvert(case[2], case[3])
        check(#initModDataHandlers == 0 and MSP_TsarConvertApplianceGuard == nil and #out == 0
            and TCISConvertAppliance.complete == upstreamComplete, case[1] .. "：不註冊、不設全域表、不印 log、不換函式")
    end
end

-- Ping Items! Friends! 標記冷卻（server/Patches/PingItemsFriends/MSP_PingCooldownGuard.lua）：OnInitGlobalModData 註冊後置 OnClientCommand。
-- 上游真檔差分與突變在 scripts/test_ping_cooldown_guard.lua；這裡守住安裝條件、installed log 與找不到目標時記冷卻。
do
    local PING = MEDIA .. "/server/Patches/PingItemsFriends/MSP_PingCooldownGuard.lua"
    local realPrint = print
    local function loadPing(mods, server)
        local set = {}
        for _, id in ipairs(mods) do set[id] = true end
        function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
        function isServer() return server end
        MSP_PingCooldownGuard = nil
        WorldPing = { NET_MODULE = "WorldPingSystem", COMMAND_REQUEST = "RequestPing", nowMs = function() return nowMs end,
            getPlayerUsername = function() return "smoke" end, Settings = { read = function() return { pingCooldown = 1 } end },
            Server = { lastPingByPlayer = {}, manualBurstByPlayer = {}, sequence = 0 } }
        for i = #initModDataHandlers, 1, -1 do initModDataHandlers[i] = nil end
        for i = #clientCommandHandlers, 1, -1 do clientCommandHandlers[i] = nil end
        local out = {}
        print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
        local ok, err = pcall(function()
            dofile(PING)
            for _, fn in ipairs(initModDataHandlers) do fn(false) end
        end)
        print = realPrint
        function isServer() return true end
        if not ok then error(err) end
        return out
    end

    print("情境十六：Ping Items! Friends! 在場（伺服器），沒送出的請求也記冷卻")
    local out = loadPing({ "PingItemsFriends", "MinidoracatServerPatchFor42" }, true)
    local player = { getOnlineID = function() return 4 end }
    WorldPing.nowMs() -- 上游處理這則請求時讀時間（補丁記下同一個值）
    for _, fn in ipairs(clientCommandHandlers) do fn("WorldPingSystem", "RequestPing", player, { requestKind = "world" }) end
    check(#out == 1 and out[1]:find("cooldown guard installed", 1, true) ~= nil and #clientCommandHandlers == 1
        and WorldPing.Server.lastPingByPlayer["id:4"] == nowMs, "OnInitGlobalModData 時註冊、印一行 installed、沒送出的請求記下冷卻")

    print("情境十七：Ping Items! Friends! 缺席、或不是伺服器＝冷卻補丁零行為")
    for _, case in ipairs({ { "上游缺席", { "MinidoracatServerPatchFor42" }, true }, { "單機／客戶端", { "PingItemsFriends" }, false } }) do
        out = loadPing(case[2], case[3])
        check(#initModDataHandlers == 0 and #clientCommandHandlers == 0 and MSP_PingCooldownGuard == nil and #out == 0,
            case[1] .. "：不註冊、不設全域表、不印 log")
    end
end

-- Neat Building 玻璃牆送新物件（server/Patches/Neat_Building/MSP_NeatBuildingReplaceObject.lua）：上游真檔差分在
-- scripts/test_neat_building_replace.lua；這裡守住安裝條件，另用假上游跑一次「送出新窗」。
do
    local NB = MEDIA .. "/server/Patches/Neat_Building/MSP_NeatBuildingReplaceObject.lua"
    local JEEP = MEDIA .. "/server/Patches/tsarslib/MSP_JeepRoofLamps.lua"
    local function loadCompat(path, mods, client)
        local set = {}
        for _, id in ipairs(mods) do set[id] = true end
        function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
        local realIsServer = isServer
        function isClient() return client == true end
        function isServer() return client ~= true end
        MSP_NeatBuildingReplaceObject = nil
        for i = #initModDataHandlers, 1, -1 do initModDataHandlers[i] = nil end
        local out, realPrint = {}, print
        print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
        local ok, err = pcall(function()
            dofile(path)
            for _, fn in ipairs(initModDataHandlers) do fn(true) end
        end)
        print, isServer = realPrint, realIsServer
        function isClient() return false end
        if not ok then error(err) end
        return out
    end

    print("情境十八：Neat Building 缺席或在 MP 客戶端、Jeep 或 tsarslib 缺席＝零行為")
    for _, case in ipairs({
        { "Neat Building 缺席", NB, { "MinidoracatServerPatchFor42" }, false },
        { "Neat Building 在 MP 客戶端", NB, { "Neat_Building" }, true },
        { "Jeep 缺席", JEEP, { "tsarslib" }, false },
        { "tsarslib 缺席", JEEP, { "ATA_Jeep" }, false },
    }) do
        local out = loadCompat(case[2], case[3], case[4])
        check(#initModDataHandlers == 0 and #out == 0 and MSP_NeatBuildingReplaceObject == nil,
            case[1] .. "：不註冊、不設全域表、不印 log")
    end

    print("情境十九：Neat Building 在場（伺服器），玻璃牆回傳新窗")
    function instanceof(o, cls) return type(o) == "table" and o.cls == cls end
    local nbSquare = { special = {} }
    function nbSquare:getSpecialObjects() return javaList(self.special) end
    function nbSquare:getObjects() return javaList(self.special) end
    NB_BuildRecipeCode = { WindowWall = {}, BigGate = {} }
    function NB_BuildRecipeCode.WindowWall.OnCreate(params)
        local sq = params.thumpable:getSquare()
        sq.special[#sq.special + 1] = { cls = "IsoWindow" }
        table.remove(sq.special, 1) -- 上游把牆框移出格子
    end
    local frame = { cls = "IsoThumpable", getSquare = function() return nbSquare end, getObjectIndex = function() return 0 end }
    nbSquare.special[1] = frame
    local out = loadCompat(NB, { "Neat_Building", "MinidoracatServerPatchFor42" })
    local result = NB_BuildRecipeCode.WindowWall.OnCreate({ thumpable = frame })
    check(#out == 1 and out[1]:find("window wall fix installed", 1, true) ~= nil and MSP_NeatBuildingReplaceObject ~= nil
        and type(result) == "table" and result.replaceObject == true and result.object == nbSquare.special[1],
        "OnInitGlobalModData 時換上包裝、印一行 installed、回傳格子上的新窗")
    NB_BuildRecipeCode, instanceof, MSP_NeatBuildingReplaceObject = nil, nil, nil

    print("情境二十：Jeep 車頂燈只校正已有的目標光源")
    local spawn
    Events.OnSpawnVehicleEnd = { Add = function(fn) spawn = fn end }
    function getScriptManager() return { getVehicle = function() return true end } end
    local lines = loadCompat(JEEP, { "tsarslib", "ATA_Jeep" }, true)
    local lamp = { distance = 0.1 }
    function lamp:getLight() return self end
    function lamp:createSpotLight(x, y, distance, intensity, dot, focusing)
        assert(type(x) == "number" and type(y) == "number" and type(distance) == "number"
            and type(intensity) == "number" and type(dot) == "number" and math.tointeger(focusing))
        self.distance = distance
    end
    local car = { name = "Base.Other" }
    function car:getScriptName() return self.name end
    function car:getPartById(id) if id == "ATARoofLampRight" then return lamp end end
    spawn(car)
    check(lamp.distance == 0.1 and #lines == 0, "其他車同名燈不動")
    car.name = "Base.ATAJeepArcher"
    spawn(car)
    check(lamp.distance > 1, "只有右燈也能照明")
end

-- Mirage Wardrobe 脫下探針（server/Patches/MirageWardrobe42/MSP_UnequipMissingItemProbe.lua）：伺服器接受脫下請求後經
-- serverStart 記下找不到物品的請求。原版與上游真檔差分、節流與突變在 scripts/test_unequip_missing_item_probe.lua；
-- 這裡守住安裝條件、installed log、找不到物品時記一行且不動動作。
do
    local PROBE = MEDIA .. "/server/Patches/MirageWardrobe42/MSP_UnequipMissingItemProbe.lua"
    local vanillaComplete
    local realPrint, savedModData, savedInstanceof = print, ModData, instanceof
    function instanceof(o, class) return type(o) == "table" and o.class == class end
    local function loadProbe(mods, server)
        local set = {}
        for _, id in ipairs(mods) do set[id] = true end
        function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
        function isServer() return server end
        MSP_UnequipMissingItemProbe = nil
        ModData = { get = function() return nil end }
        ISBaseTimedAction = {}
        ISUnequipAction = setmetatable({}, { __index = ISBaseTimedAction })
        ISUnequipAction.__index = ISUnequipAction
        function ISUnequipAction:new(character, item, maxTimeInit, reason)
            return setmetatable({ character = character, item = item, maxTimeInit = maxTimeInit, reason = reason }, self)
        end
        function ISUnequipAction:complete() return true end
        vanillaComplete = ISUnequipAction.complete
        local out = {}
        print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
        local ok, err = pcall(dofile, PROBE)
        print = realPrint
        function isServer() return true end
        if not ok then error(err) end
        return out
    end
    local worn = { size = function() return 0 end, getLocation = function() return nil end }
    local player = { class = "IsoPlayer", getUsername = function() return "smoke" end, getID = function() return 7 end,
        getOnlineID = function() return 0 end,
        getPrimaryHandItem = function() return nil end, getSecondaryHandItem = function() return nil end,
        isAsleep = function() return false end, getWornItems = function() return worn end, getInventory = function() return {} end }

    print("情境二十一：Mirage Wardrobe 在場（伺服器），找不到物品的脫下請求記一行、動作不變")
    local out = loadProbe({ "MirageWardrobe42", "MinidoracatServerPatchFor42" }, true)
    local action = ISUnequipAction:new(player, nil, 50, nil)
    print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
    local ok = pcall(action.serverStart, action)
    print = realPrint
    check(ok and #out == 2 and out[1]:find("unequip probe installed", 1, true) ~= nil
        and out[2]:find("unequip item missing: player=smoke n=1 maxTime=50 reason=nil outcome=:118", 1, true) ~= nil
        and action.item == nil and action.maxTimeInit == 50 and rawget(action, "serverStart") == nil,
        "印一行 installed、記一行缺件、動作欄位不變")
    local corpse = { getID = function() return 11 end, getFullType = function() return "Base.CorpseAnimal" end,
        isForceDropHeavyItem = function() return true end }
    local drop = ISUnequipAction:new(player, corpse, 50, nil)
    print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
    drop:serverStart()
    local result = drop:complete()
    ISUnequipAction:new(player, nil, 50, nil):serverStart()
    print = realPrint
    check(result == true and out[2]:find("last=none", 1, true) ~= nil
        and out[#out]:find("last=Base.CorpseAnimal#11 lastHeavy=true lastStartAgoMs=", 1, true) ~= nil,
        "成功放下後的缺件行帶上一筆；沒有上一筆時印 last=none")

    print("情境二十二：Mirage Wardrobe 缺席、或不是伺服器＝探針零行為")
    for _, case in ipairs({ { "上游缺席", { "MinidoracatServerPatchFor42" }, true }, { "單機／客戶端", { "MirageWardrobe42" }, false } }) do
        out = loadProbe(case[2], case[3])
        check(rawget(ISUnequipAction, "serverStart") == nil and ISUnequipAction.complete == vanillaComplete
            and MSP_UnequipMissingItemProbe == nil and #out == 0,
            case[1] .. "：不加 serverStart、不包 complete、不設全域表、不印 log")
    end
    ModData, instanceof = savedModData, savedInstanceof
end

-- W900 裝甲補回驗證（server/Patches/rSemiTruck/MSP_SemiTruckArmorGuard.lua）：上游真檔與裝甲表差分、突變在
-- scripts/test_semitruck_armor_guard.lua；這裡守住安裝條件與「防護件在才補回、引擎與別的車不補」。
do
    local realPrint, realIsServer = print, isServer
    local function newSync()
        rSemiTruck = { ArmorSync = { applyVehiclePartCondition = function(_, part, n) part.cond = n return true end } }
        return rSemiTruck.ArmorSync.applyVehiclePartCondition
    end
    local function loadGuard(mods, server)
        local set = {}
        for _, id in ipairs(mods) do set[id] = true end
        function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
        function isServer() return server end
        MSP_SemiTruckArmorGuard = nil
        for i = #initModDataHandlers, 1, -1 do initModDataHandlers[i] = nil end
        for i = #clientCommandHandlers, 1, -1 do clientCommandHandlers[i] = nil end
        local out = {}
        print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
        local ok, err = pcall(function()
            dofile(MEDIA .. "/server/Patches/rSemiTruck/MSP_SemiTruckArmorGuard.lua")
            for _, fn in ipairs(initModDataHandlers) do fn(true) end
        end)
        print = realPrint
        if not ok then error(err) end
        return out
    end
    local function truck(armored)
        local car = { order = {} }
        for _, id in ipairs({ "Engine", "DoorFrontLeft", "ArmorDoorL" }) do
            local part = { cond = id == "ArmorDoorL" and 100 or 20, modData = {} }
            function part:getId() return id end
            function part:getCondition() return self.cond end
            function part:getInventoryItem() return {} end
            function part:getModData() return self.modData end
            function part:getTable()
                if not armored or id == "ArmorDoorL" then return nil end
                return { logic = "RotatorsLib", condition = "100", needs = { part = "ArmorDoorL", condition = "1" }, lua = { repair = "x" } }
            end
            car[id] = part
            car.order[#car.order + 1] = part
        end
        function car:getPartById(id) return self[id] end
        function car:getPartCount() return #self.order end
        function car:getPartByIndex(i) return self.order[i + 1] end
        function car:getSqlId() return 42 end
        function car:getScript() return { getFullName = function() return "Base.SmokeTruck" end } end
        return car
    end

    print("情境二十三：rSemiTruck 在場（伺服器），裝甲補回先核對車種與防護件")
    local inner = newSync()
    local out = loadGuard({ "rSemiTruck", "MinidoracatServerPatchFor42" }, true)
    local apply = rSemiTruck.ArmorSync.applyVehiclePartCondition
    check(#out == 1 and out[1]:find("armor guard installed", 1, true) ~= nil and MSP_SemiTruckArmorGuard.inner == inner
        and apply == MSP_SemiTruckArmorGuard.wrapper and #clientCommandHandlers == 1, "OnInitGlobalModData 時包上、印一行 installed")
    local car, other = truck(true), truck(false)
    check(apply(car, car.DoorFrontLeft, 100) == true and car.DoorFrontLeft.cond == 100 and car.ArmorDoorL.cond == 92,
        "防護件在：車門 20 → 100、門裝甲扣 8")
    check(apply(car, car.Engine, 100) == false and car.Engine.cond == 20, "引擎：不補回")
    check(apply(other, other.DoorFrontLeft, 100) == false and other.DoorFrontLeft.cond == 20, "沒有裝甲表的車：不補回")
    print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
    clientCommandHandlers[1]("W900", "applyArmorRepair", { getUsername = function() return "smoke" end }, {})
    print = realPrint
    check(#out == 2 and out[2]:find("armor repair not applied: Base.SmokeTruck vehicle=42 DoorFrontLeft 20 -> 100 (no armor on this part) by smoke (1 total)", 1, true) ~= nil,
        "沒套用的請求印一行")

    print("情境二十四：rSemiTruck 缺席、或不是伺服器＝裝甲驗證零行為")
    for _, case in ipairs({ { "上游缺席", { "MinidoracatServerPatchFor42" }, true }, { "單機／客戶端", { "rSemiTruck" }, false } }) do
        inner = newSync()
        out = loadGuard(case[2], case[3])
        check(#initModDataHandlers == 0 and #clientCommandHandlers == 0 and MSP_SemiTruckArmorGuard == nil and #out == 0
            and rSemiTruck.ArmorSync.applyVehiclePartCondition == inner, case[1] .. "：不註冊、不設全域表、不印 log、不換函式")
    end
    rSemiTruck, isServer = nil, realIsServer
end

-- 半聯結拖車電池與車燈驗證（server/Patches/rSemiTruck/MSP_SemiTruckTrailerGuard.lua）：行為、上游與原版真檔差分、突變在
-- scripts/test_semitruck_trailer_guard.lua；這裡沒有上游檔，守住「核對不了就不包」與缺席零行為。
do
    local realPrint, realIsServer, realReader = print, isServer, getModFileReader
    for _, case in ipairs({ { "讀不到上游檔", { "rSemiTruck" }, true, 1 }, { "上游缺席", { "MinidoracatServerPatchFor42" }, true, 0 },
        { "單機／客戶端", { "rSemiTruck" }, false, 0 } }) do
        print("情境：半聯結拖車驗證，" .. case[1])
        local set, out = {}, {}
        for _, id in ipairs(case[2]) do set[id] = true end
        function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
        function isServer() return case[3] end
        function getModFileReader() return nil end
        local battery, lights = function() end, function() end
        rLib = { Commands = { Server_SetVehicleBattery = battery, Server_SetVehicleHeadlights = lights } }
        MSP_SemiTruckTrailerGuard = nil
        for i = #initModDataHandlers, 1, -1 do initModDataHandlers[i] = nil end
        print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
        local ok, err = pcall(function()
            dofile(MEDIA .. "/server/Patches/rSemiTruck/MSP_SemiTruckTrailerGuard.lua")
            for _, fn in ipairs(initModDataHandlers) do fn(true) end
        end)
        print = realPrint
        if not ok then error(err) end
        check(#initModDataHandlers == case[4] and #out == case[4] and MSP_SemiTruckTrailerGuard == nil and rLib.Commands.Server_SetVehicleBattery == battery
            and rLib.Commands.Server_SetVehicleHeadlights == lights and (case[4] == 0 or out[1]:find("trailer guard NOT installed", 1, true) ~= nil),
            case[4] == 0 and "不註冊、不換函式、不印 log" or "不換函式、印一行 NOT installed")
    end
    rLib, isServer, getModFileReader = nil, realIsServer, realReader
end

-- W900 冷凍櫃、冰箱、貨櫃與載車拖車的驗證（shared/Patches/rSemiTruck/MSP_SemiTruckCargoGuard.lua）：行為、上游真檔差分、突變在
-- scripts/test_semitruck_cargo_guard.lua；這裡沒有上游檔，守住「核對不了就不裝」與缺席零行為。
do
    local realPrint, realIsServer, realReader = print, isServer, getModFileReader
    for _, case in ipairs({ { "讀不到上游檔", "rSemiTruck", true, 6 }, { "上游缺席", "MinidoracatServerPatchFor42", true, 0 },
        { "單機／客戶端", "rSemiTruck", false, 0 } }) do
        print("情境：W900 裝卸與冷藏驗證，" .. case[1])
        local out = {}
        function getActivatedMods() return { contains = function(_, id) return id == case[2] end } end
        function isServer() return case[3] end
        function getModFileReader() return nil end
        MSP_SemiTruckCargoGuard = nil
        for i = #clientCommandHandlers, 1, -1 do clientCommandHandlers[i] = nil end
        print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
        local ok, err = pcall(dofile, MEDIA .. "/shared/Patches/rSemiTruck/MSP_SemiTruckCargoGuard.lua")
        print = realPrint
        if not ok then error(err) end
        local notInstalled = 0
        for _, line in ipairs(out) do if line:find("cargo guard NOT installed for ", 1, true) then notInstalled = notInstalled + 1 end end
        check(#clientCommandHandlers == 0 and MSP_SemiTruckCargoGuard == nil and #out == case[4] and notInstalled == case[4],
            case[4] == 0 and "不註冊、不印 log" or "不註冊、六個指令各印一行 NOT installed")
    end
    isServer, getModFileReader = realIsServer, realReader
end

-- AllTheInfo 牆／門耐久數字（client/Patches/AllInfo/MSP_AllInfoWallHover.lua）：滑鼠在視窗上時不畫。上游真檔差分與突變在
-- scripts/test_allinfo_wall_hover.lua；這裡守住安裝條件、兩種滑鼠位置與形狀不符時不丟錯。
do
    local calls, lastPicked = 0, nil
    UIManager = { getLastPicked = function() return lastPicked end }
    local function hover() calls = calls + 1 end
    local function loadHover(mods, info)
        local set = {}
        for _, id in ipairs(mods) do set[id] = true end
        function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
        AllInfo = info
        for i = #gameBootHandlers, 1, -1 do gameBootHandlers[i] = nil end
        local out, realPrint = {}, print
        print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
        local ok, err = pcall(function()
            dofile(MEDIA .. "/client/Patches/AllInfo/MSP_AllInfoWallHover.lua")
            for _, fn in ipairs(gameBootHandlers) do fn() end
        end)
        print = realPrint
        if not ok then error(err) end
        return out
    end

    print("情境二十五：AllTheInfo 在場，滑鼠在視窗上不畫耐久、指著地圖物件照畫")
    local out = loadHover({ "AllInfo", "MinidoracatServerPatchFor42" }, { Structures = { drawHover = hover } })
    check(#out == 1 and out[1]:find("[AllInfo] wall health hover fix installed", 1, true) ~= nil, "OnGameBoot 時包上、印一行 installed")
    AllInfo.Structures.drawHover()
    check(calls == 0, "滑鼠在視窗上：不呼叫上游")
    lastPicked = {}
    AllInfo.Structures.drawHover()
    check(calls == 1, "指著地圖物件：呼叫上游一次")

    print("情境二十六：AllTheInfo 缺席＝零行為；形狀不符＝上游原樣")
    out = loadHover({ "MinidoracatServerPatchFor42" }, { Structures = { drawHover = hover } })
    check(#gameBootHandlers == 0 and #out == 0 and AllInfo.Structures.drawHover == hover, "上游缺席：不註冊、不印 log、不換函式")
    out = loadHover({ "AllInfo" }, { Structures = {} })
    check(#out == 1 and out[1]:find("NOT installed", 1, true) ~= nil and AllInfo.Structures.drawHover == nil, "形狀不符：印一行 NOT installed、不丟錯")
    AllInfo, UIManager = nil, nil
end

-- School's Out 泳裝權重（server/Patches/seifuku/MSP_SwimsuitWeight.lua）：OnLoadedMapZones 時把無限大的權重改成同色另一款的。
-- 上游真檔差分與突變在 scripts/test_seifuku_swimsuit_weight.lua；這裡守住安裝條件、重讀次數與 log。
do
    local P, parses = "Base.FemaleUniform_", 0
    ItemPickerJava = { Parse = function() parses = parses + 1 end }
    local realReader = getModFileReader
    function getModFileReader()
        local next = ("local int_alt_chance = int_standard_chance / int_alt_type_divisor\n"
            .. "addToDistroTable(tbl_container_items, str_sukumizu_alt_type_alt_color, int_alt_chance / int_alt_color_divisor)\n"):gmatch("[^\n]+")
        return { readLine = function() return next() end, close = function() end }
    end
    local function loadSwim(mods, broken)
        local set = {}
        for _, id in ipairs(mods) do set[id] = true end
        function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
        ProceduralDistributions = { list = { VacationStuff = { items = {
            "Base.Hat_SummerHat", 4, P .. "SukumizuWhiteNewType", 1.6, P .. "SukumizuWhite", broken, P .. "Rashguard", 0.96 } } } }
        for i = #mapZonesHandlers, 1, -1 do mapZonesHandlers[i] = nil end
        parses = 0
        local out, realPrint = {}, print
        print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
        local ok, err = pcall(function()
            dofile(MEDIA .. "/server/Patches/seifuku/MSP_SwimsuitWeight.lua")
            for _, fn in ipairs(mapZonesHandlers) do fn() end
        end)
        print = realPrint
        if not ok then error(err) end
        return out, table.concat(ProceduralDistributions.list.VacationStuff.items, " ")
    end

    print("情境二十七：School's Out 在場，無限大的泳裝權重改成同色另一款的，重讀一次")
    local fixed = "Base.Hat_SummerHat 4 " .. P .. "SukumizuWhiteNewType 1.6 " .. P .. "SukumizuWhite 1.6 " .. P .. "Rashguard 0.96"
    local out, items = loadSwim({ "\\seifuku", "MinidoracatServerPatchFor42" }, 1 / 0)
    check(items == fixed and parses == 1 and #out == 1 and out[1]:find("[School's Out] swimsuit weight fixed: VacationStuff", 1, true) ~= nil,
        "只改那一筆、重讀一次、印一行 fixed")
    out = loadSwim({ "seifuku" }, 0.5)
    check(parses == 0 and #out == 0, "權重正常（上游修好）：不改、不重讀、不印 log")

    print("情境二十八：School's Out 缺席＝泳裝補丁零行為")
    out, items = loadSwim({ "MinidoracatServerPatchFor42" }, 1 / 0)
    check(#mapZonesHandlers == 0 and parses == 0 and #out == 0 and items ~= fixed, "不註冊、不改、不重讀、不印 log")
    ItemPickerJava, ProceduralDistributions, getModFileReader = nil, nil, realReader
end

do
    -- 真的上游要本機訂閱，規則由 scripts/test_arcadia_built_tank.lua 驗；這裡只驗不裝的兩種情形
    local function loadTank(mods, upstream)
        local set = {}
        for _, id in ipairs(mods) do set[id] = true end
        function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
        ArcadiaRefillablePropane = upstream
        for i = #initModDataHandlers, 1, -1 do initModDataHandlers[i] = nil end
        local out, realPrint = {}, print
        print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
        local ok, err = pcall(function()
            dofile(MEDIA .. "/shared/Patches/ArcadiaRefillablePropaneTanks_B42/MSP_ArcadiaBuiltTank.lua")
            for _, fn in ipairs(initModDataHandlers) do fn(false) end
        end)
        print = realPrint
        if not ok then error(err) end
        return out
    end

    print("情境二十九：Arcadia 丙烷儲罐缺席＝自建儲罐補丁零行為；形狀不符＝不裝、印一行")
    local out = loadTank({ "MinidoracatServerPatchFor42" })
    check(#initModDataHandlers == 0 and #out == 0 and MSP_ArcadiaBuiltTank == nil, "缺席：不註冊、不印 log")
    local get = function() end
    local upstream = { getSpriteName = get }
    out = loadTank({ "ArcadiaRefillablePropaneTanks_B42" }, upstream)
    check(#out == 1 and out[1]:find("built tank check NOT installed", 1, true) ~= nil and MSP_ArcadiaBuiltTank == nil
        and upstream.getSpriteName == get, "形狀不符：印一行 NOT installed、上游的函式沒換")
    ArcadiaRefillablePropane = nil
end

print()
if failures > 0 then
    print(failures .. " 項失敗")
    os.exit(1)
end
print("全部通過")
