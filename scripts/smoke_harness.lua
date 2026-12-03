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
function isClient() return false end
function isServer() return true end
function writeLog(_, text) logLines[#logLines + 1] = text end
function getText(key) return key end

local tickHandlers, clientCommandHandlers, initModDataHandlers = {}, {}, {}
Events = setmetatable({}, {
    __index = function(_, name)
        return {
            Add = function(fn)
                if name == "OnTick" then tickHandlers[#tickHandlers + 1] = fn
                elseif name == "OnClientCommand" then clientCommandHandlers[#clientCommandHandlers + 1] = fn
                elseif name == "OnInitGlobalModData" then initModDataHandlers[#initModDataHandlers + 1] = fn end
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

-- damnlib 修補防水布（server/Patches/damnlib/MSP_DamnRepairTarp.lua）：包住 DAMN.OnCreate.RepairTarp。上游真檔差分在
-- scripts/test_damn_repair_tarp.lua；這裡用假上游（同樣讀寫全域 item／skill）守住安裝條件與「每次修自己那塊」（安裝時機在該測試）。
local TARP = MEDIA .. "/server/Patches/damnlib/MSP_DamnRepairTarp.lua"
local function loadTarp(mods)
    local set = {}
    for _, id in ipairs(mods) do set[id] = true end
    function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
    MSP_DamnRepairTarp, item, skill = nil, nil, nil
    Perks = { Mechanics = "Mechanics" }
    DAMN = { OnCreate = {} }
    function DAMN.OnCreate.RepairTarp(data)
        if not item then item = data.tarp end
        item.cond = item.cond + 1 + (skill or 0)
    end
    for i = #initModDataHandlers, 1, -1 do initModDataHandlers[i] = nil end
    local out, realPrint = {}, print
    print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
    local ok, err = pcall(function()
        dofile(TARP)
        for _, fn in ipairs(initModDataHandlers) do fn(true) end
    end)
    print = realPrint
    if not ok then error(err) end
    return out
end
local mech = { getPerkLevel = function(_, perk) return perk == "Mechanics" and 4 or 0 end }

print("情境四之二：damnlib 在場，修補防水布每次修自己那塊")
lines = loadTarp({ "damnlib", "MinidoracatServerPatchFor42" })
check(#lines == 1 and lines[1]:find("repair tarp fix installed", 1, true) ~= nil
    and DAMN.OnCreate.RepairTarp == MSP_DamnRepairTarp.wrapper, "OnInitGlobalModData 時換上包裝、印一行 installed")
local tarpA, tarpB = { cond = 10 }, { cond = 10 }
DAMN.OnCreate.RepairTarp({ tarp = tarpA }, mech)
DAMN.OnCreate.RepairTarp({ tarp = tarpB }, mech)
check(tarpA.cond == 15 and tarpB.cond == 15, "A、B 各加在自己身上、照技工 4 級")
check(item == nil and skill == nil, "全域 item／skill 還原")

print("情境四之三：damnlib 缺席＝零行為")
lines = loadTarp({ "MinidoracatServerPatchFor42" })
check(#initModDataHandlers == 0 and MSP_DamnRepairTarp == nil and #lines == 0, "不註冊、不設全域表、不印 log")

-- damnlib 焊槍拆電池（server/Patches/damnlib/MSP_DamnWeldingGunBattery.lua）：上游缺 OnCreate 時補上。上游真檔差分、
-- 電量換算與安裝時機在 scripts/test_damn_welding_gun_battery.lua；這裡守住安裝條件與「電量搬進電池、焊槍歸 0」。
local WELD = MEDIA .. "/server/Patches/damnlib/MSP_DamnWeldingGunBattery.lua"
local function loadWeld(mods)
    local set = {}
    for _, id in ipairs(mods) do set[id] = true end
    function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
    MSP_DamnWeldingGunBattery = nil
    DAMN = { OnCreate = {} }
    for i = #initModDataHandlers, 1, -1 do initModDataHandlers[i] = nil end
    local out, realPrint = {}, print
    print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
    local ok, err = pcall(function()
        dofile(WELD)
        for _, fn in ipairs(initModDataHandlers) do fn(true) end
    end)
    print = realPrint
    if not ok then error(err) end
    return out
end
local function drainable(uses, max)
    local it = { uses = uses, max = max, syncs = 0 }
    function it:getCurrentUses() return self.uses end
    function it:getMaxUses() return self.max end
    function it:setCurrentUsesFrom(o) self.uses = math.floor(o.uses / o.max * self.max) end
    function it:setCurrentUsesFloat(f) self.uses = math.floor(f * self.max + 0.5) end
    function it:syncItemFields() self.syncs = self.syncs + 1 end
    return it
end

print("情境四之四：damnlib 在場，焊槍拆電池把電量搬進電池")
lines = loadWeld({ "damnlib", "MinidoracatServerPatchFor42" })
check(#lines == 1 and lines[1]:find("welding gun battery fix installed", 1, true) ~= nil
    and DAMN.OnCreate.PlasticWeldingGunBatteryRemoval == MSP_DamnWeldingGunBattery.handler,
    "OnInitGlobalModData 時補上 OnCreate、印一行 installed")
local gun, battery = drainable(556, 1111), drainable(142, 142)
DAMN.OnCreate.PlasticWeldingGunBatteryRemoval({
    getFirstInputItemWithFlag = function(_, flag) if flag == "NotEmpty" then return gun end end,
    getAllCreatedItems = function() return { size = function() return 1 end, get = function() return battery end } end,
}, {})
check(gun.uses == 0 and battery.uses == 71 and battery.syncs == 1, "焊槍 556/1111 → 電池 71/142、焊槍 0、電池同步一次")

print("情境四之五：damnlib 缺席＝零行為")
lines = loadWeld({ "MinidoracatServerPatchFor42" })
check(#initModDataHandlers == 0 and MSP_DamnWeldingGunBattery == nil and #lines == 0
    and DAMN.OnCreate.PlasticWeldingGunBatteryRemoval == nil, "不註冊、不設全域表、不印 log、不補函式")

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

print()
if failures > 0 then
    print(failures .. " 項失敗")
    os.exit(1)
end
print("全部通過")
