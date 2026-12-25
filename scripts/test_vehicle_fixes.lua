-- 離線測試：MSP_VehicleFixes（shared 載入時替 11 個車輛 MOD 補拆裝位置、收哪些物品、安裝前置、行李廂、2 條配方產物、2 條修理、K30 車頂備胎架）。
-- 底稿是「未修改的」上游（本機 Steam 訂閱副本），由 scripts/partscan/export_lua.py 照遊戲的合併順序疊好範本後輸出；
-- 這裡建假 ScriptManager／VehicleScript／VehiclePart／CraftRecipe／Fixing，逐欄比對補丁前後：只能變該補的那幾個值。
-- 假引擎照 VehicleScript.LoadPart（:909-1010，itemType 整份替換、container 併入）、LoadTable（:1128-1147）、
-- 車輛區塊的 `template = 範本/part/零件`（:286-287、:1264-1290，換成新的零件物件）、
-- VehiclePart 的 getter（:127-142，getTable 回副本）、ScriptManager.getItem 的退回查找（ScriptBucketCollection.java:72-88）。
--   lua scripts/test_vehicle_fixes.lua             行為與邊界
--   lua scripts/test_vehicle_fixes.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/shared/Patches/MSP_VehicleFixes.lua"
local P = "[MinidoracatServerPatchFor42][VehicleFixes] "
local E150 = { "", "dnd", "ksp", "long", "mccoy", "med", "slide", "so" }

-- ===== 該補的（和補丁分開寫一份）=====
-- 位置：上游 mod、車、零件、補成的位置
local AREAS = {
    { "lockMartM577", "lockMartM577", "Muffler", "TireRearRight" }, { "lockMartM577", "lockMartM577", "HeadlightRearLeft", "TireRearLeft" },
    { "lockMartM577", "lockMartM577", "HeadlightRearRight", "TireRearRight" }, { "89defender", "Trailer89defender", "DAMNMudflaps", "TireFrontRight" },
    { "82oshkoshM911", "TrailerM129van", "Windshield", "TireFrontLeft" },
}
for _, s in ipairs(E150) do AREAS[#AREAS + 1] = { "86fordE150", "86fordE150" .. s, "E150Divider", "SeatFrontRight" } end
-- 收的物品：mod、車、零件、第幾個、原本、補成
local ITEMS = {
    { "lockMartM577", "lockMartM577", "Windshield", 1, "lockMartM577Windshield2", "Base.lockMartM577Windshield2" },
    { "90pierceArrow", "90pierceArrowQuint", "Radio", 1, "Radio.HamRadio2", "Base.HamRadio2" },
    { "63beetle", "63beetleHP", "DAMNSpareTire", 2, "63beetleTireSlick3", "Base.63beetleTireSlick3" },
}
local TIRES = { { "TireFrontLeft", "BrakeFrontLeft", "SuspensionFrontLeft" }, { "TireFrontRight", "BrakeFrontRight", "SuspensionFrontRight" } }
local RECIPES = {
    { "damnlib", "3rdGenChevyCKseriesMakeBackSideWindow", "Base.3rdGenChevyCKseriesRearSideWindow2", "Base.3rdGenChevyCKseriesBackSideWindow2" },
    { "KI5campers", "61shastaCamperMakeWings", "Base.61shastaCamperToolboxLid2", "Base.61shastaCamperWings" },
}
-- 修理：mod、全名、修得了的物品、材料（照順序）、共用材料
local SEATS = { "USMIL.Seat0", "USMIL.Seat1front", "USMIL.Seat1rear", "USMIL.Seat2" }
local REPAIRS = {
    { "damnlib", "Base.Fix USMIL Seat", SEATS, { "Base.DuctTape" } }, { "damnlib", "Base.Fix USMIL Seat 1", SEATS, { "Base.Needle" }, "Base.Thread" },
}
local COUNT = { lockMartM577 = 4, ["86fordE150"] = 8, ["89defender"] = 1, ["82oshkoshM911"] = 1, rSemiTruck = 5, ["90pierceArrow"] = 1,
    ["63beetle"] = 2, Lawnmower = 2, damnlib = 3, KI5campers = 1, ["76chevyKseries"] = 2 }
-- 電池格：腳本名、上游原本列不列出來
local BATTERIES = { { "SemiTrailerCartrailer", true }, { "SemiTrailerVan" }, { "SemiTrailerVan_mil" }, { "SemiTrailerVanCattle" }, { "SemiTrailerCistern" } }
local MODS = {}
for id in pairs(COUNT) do MODS[#MODS + 1] = id end
table.sort(MODS)

local DATA
do
    local cars = "lockMartM577,Trailer89defender,TrailerM129van,SemiTrailerCartrailer,SemiTrailerVan,SemiTrailerVan_mil,SemiTrailerVanCattle,SemiTrailerCistern,90pierceArrowQuint,63beetleHP,63beetleBuggy,63beetle,RidingMower_Trailer"
        .. ",76chevyK30SCdually,76chevyK20,76chevyK30CCdually"
    for _, s in ipairs(E150) do cars = cars .. ",86fordE150" .. s end
    local pipe = assert(io.popen("python scripts/partscan/export_lua.py scripts/ki5trim/prodmods.txt " .. cars .. " " .. RECIPES[1][2] .. "," .. RECIPES[2][2] .. " CH76SpareTireRoof"))
    local text = pipe:read("a")
    assert(pipe:close(), "export_lua.py 失敗")
    DATA = assert(load(text))()
end

-- ===== 假引擎 =====
local world
local function copy(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do out[k] = copy(v) end
    return out
end

-- Java 清單：0 起算，tostring 是 [a, b]
local function jlist(t)
    return setmetatable({ t = t }, { __tostring = function(l) return "[" .. table.concat(l.t, ", ") .. "]" end, __index = {
        size = function(l) return #l.t end,
        get = function(l, i) return assert(l.t[i + 1], "IndexOutOfBounds") end,
        set = function(l, i, x) assert(l.t[i + 1], "IndexOutOfBounds"); l.t[i + 1] = x end,
        isEmpty = function(l) return #l.t == 0 end,
    } })
end

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
-- ScriptParser.readBlock（:11-46）
local function readBlock(s, start, block)
    local i = start
    while i <= #s do
        local c = s:sub(i, i)
        if c == "{" then
            local words = {}
            for w in s:sub(start, i - 1):gmatch("%S+") do words[#words + 1] = w end
            local child = { type = words[1], id = words[2], values = {}, children = {} }
            block.children[#block.children + 1] = child
            i = readBlock(s, i + 1, child)
            start = i
        elseif c == "}" then
            return i + 1
        elseif c == "," then
            local k, v = s:sub(start, i - 1):match("^(.-)=(.*)$")
            block.values[#block.values + 1] = { trim(k), trim(v) }
            start = i + 1
        end
        i = i + 1
    end
    return i
end
local function loadTable(block, t)
    for _, kv in ipairs(block.values) do t[kv[1]] = kv[2] ~= "" and kv[2] or nil end
    for _, c in ipairs(block.children) do t[c.type] = loadTable(c, type(t[c.type]) == "table" and t[c.type] or {}) end
    return t
end

local Vehicle = {}
Vehicle.__index = Vehicle
function Vehicle:getName() return self.name end
function Vehicle:getFullName() return "Base." .. self.name end
function Vehicle:getPartById(id) return self.d.parts[id] end
function Vehicle:getAreaById(id) return self.d.areas[id] end
function Vehicle:getPassengerCount() return self.d.seats end
function Vehicle:Load(name, body)
    if world.sabotage[name] == "error" then error("engine API changed") end
    if world.sabotage[name] == "ignored" then return end
    local root = { values = {}, children = {} }
    readBlock(body, 1, root)
    local v = root.children[1]
    assert(v.type == "vehicle" and v.id == self.name and name == self.name, "載到別的車")
    for _, kv in ipairs(v.values) do -- 上游腳本把範本寫在零件前面，補丁也是；先換零件再載零件區塊
        local template, id = kv[2]:match("^(%S+)/part/(%S+)$")
        assert(kv[1] == "template" and template, "只該複製範本的一個零件")
        self.d.parts[id] = copy(assert(world.templates[template], "沒有範本")[id])
    end
    for _, b in ipairs(v.children) do
        assert(b.type == "part", "只該動零件")
        local part = self.d.parts[b.id]
        if not part then part = { tables = {} }; self.d.parts[b.id] = part end
        for _, kv in ipairs(b.values) do
            if kv[1] == "itemType" then
                part.itemType = {}
                for x in kv[2]:gmatch("[^;]+") do part.itemType[#part.itemType + 1] = x end
            else part[kv[1]] = kv[2] end
        end
        for _, c in ipairs(b.children) do
            if c.type == "table" then part.tables[c.id] = loadTable(c, part.tables[c.id] or {})
            elseif c.type == "container" then part.container = loadTable(c, part.container or {})
            else error("沒處理的區塊 " .. c.type) end
        end
    end
end

local Probe = {}
Probe.__index = Probe
function Probe:setScriptPart(part) self.part = part end
function Probe:getArea() return self.part.area end
function Probe:getItemType() return jlist(self.part.itemType or {}) end
function Probe:getTable(name) return self.part.tables[name] and copy(self.part.tables[name]) end
function Probe:getLuaFunction(name) return self.part.lua and self.part.lua[name] end
function Probe:isContainer() return self.part.container ~= nil end
VehiclePart = { new = function(owner) assert(owner == nil); world.probes = world.probes + 1; return setmetatable({}, Probe) end }

local function short(full) return full:match("^[^.]+%.(.+)$") or full end
function getScriptManager()
    return {
        getVehicle = function(_, full)
            return world.vehicles[world.aliases[full] or short(full)]
        end,
        -- 指定的模組沒有，會退回去找同名的
        getItem = function(_, full)
            local found = world.items[full] and full or world.items["Base." .. short(full)] and "Base." .. short(full)
            return found and { getFullName = function() return found end }
        end,
        getVehicleTemplate = function(_, full)
            local t = world.templates[short(full)]
            return t and { getScript = function() return { getPartById = function(_, id) return t[id] end } end }
        end,
        getCraftRecipe = function(_, full) return world.recipes[full] or world.recipes[world.aliases[full]] end,
        getFixing = function(_, full)
            for _, f in ipairs(world.fixings) do if f.name == full or f.name == world.aliases[full] then return f end end
        end,
    }
end
-- 電池格：OnSpawnVehicleEnd 的回呼、一台載入中的車
function isClient() return world.client == true end
Events = { OnSpawnVehicleEnd = { Add = function(fn) world.handlers[#world.handlers + 1] = fn end } }
Vehicles = { Create = { Battery = function(car, part) assert(car.part == part and not part.item); part.item = "new"; car.log = car.log .. "create " end } }
local function spawned(script, item, saved)
    local car = { log = "", saved = saved or {}, part = { item = item, getInventoryItem = function(p) return p.item end } }
    function car.part.getModData() return car.saved end
    function car.getScriptName() return script end
    function car.getPartById(_, id) assert(id == "Battery"); return car.part end
    function car.transmitPartItem(_, part) assert(part == car.part and part.item); car.log = car.log .. "transmit" end
    for _, fn in ipairs(world.handlers) do fn(car) end
    return car
end
function getActivatedMods() return { contains = function(_, id) return world.mods[id] == true end } end

-- edit(world)：模擬上游改了什麼
local function build(edit)
    local d = { vehicles = copy(DATA.vehicles), recipes = DATA.recipes, fixings = copy(DATA.fixings) }
    -- items 上萬筆，不逐次複製；要拿掉某個物品就設成 false
    world = { vehicles = {}, templates = copy(DATA.templates), recipes = {}, fixings = {}, items = setmetatable({}, { __index = DATA.items }), mods = {}, aliases = {}, sabotage = {}, probes = 0, handlers = {} }
    for _, id in ipairs(MODS) do world.mods[id] = true end
    for name, v in pairs(d.vehicles) do world.vehicles[name] = setmetatable({ name = name, d = v }, Vehicle) end
    for name, lines in pairs(d.recipes) do
        local outs, full = {}, "Base." .. name
        for i, line in ipairs(lines) do
            local o = { line = line, makes = line:match("(%S+)$"), resolved = {} }
            function o.getOriginalLine() return o.line end
            function o.getPossibleResultItems() return jlist(o.resolved) end
            function o.getOutputMapper() return { setDefaultOutputEntree = function(_, x) o.makes = x end } end
            outs[i] = o
        end
        world.recipes[full] = { full = full, outs = outs, getScriptObjectFullType = function(r) return r.full end, getOutputs = function() return jlist(outs) end }
    end
    for i, f in ipairs(d.fixings) do
        world.fixings[i] = f
        function f.getScriptObjectFullType() return f.name end
        function f.getRequiredItem() return jlist(f.require) end
    end
    if edit then edit(world) end
end
local function fixing(name)
    for i, f in ipairs(world.fixings) do if f.name == name then return f, i end end
end

-- 攤平成「路徑 = 值」，修理表帶第幾條（順序也比）
local function dump()
    local out = {}
    local function walk(path, v)
        if type(v) == "function" then return end
        if type(v) ~= "table" then out[path .. " = " .. tostring(v)] = true return end
        for k, x in pairs(v) do walk(path .. "/" .. tostring(k), x) end
    end
    for name, v in pairs(world.vehicles) do walk("vehicle/" .. name, v.d) end
    for name, r in pairs(world.recipes) do walk("recipe/" .. name, r.outs) end
    walk("fixing", world.fixings)
    return out
end
local function diff(before, after)
    local plus, minus = {}, {}
    for line in pairs(after) do if not before[line] then plus[line] = true end end
    for line in pairs(before) do if not after[line] then minus[line] = true end end
    return plus, minus
end
local function same(a, b)
    for k in pairs(a) do if not b[k] then return false, k end end
    for k in pairs(b) do if not a[k] then return false, k end end
    return true
end

-- 該出現的差異；without 傳回 true 的項目不列
local function wanted(without)
    without = without or function() return false end
    local plus, minus = {}, {}
    for _, x in ipairs(AREAS) do
        if not without(x[1], x[2] .. "/" .. x[3]) then
            for _, t in ipairs({ "install", "uninstall" }) do plus[("vehicle/%s/parts/%s/tables/%s/area = %s"):format(x[2], x[3], t, x[4])] = true end
        end
    end
    for _, x in ipairs(ITEMS) do
        if not without(x[1], x[2] .. "/" .. x[3]) then
            local at = ("vehicle/%s/parts/%s/itemType/%d = "):format(x[2], x[3], x[4])
            minus[at .. x[5]], plus[at .. x[6]] = true, true
        end
    end
    for _, x in ipairs(TIRES) do
        if not without("Lawnmower", x[1]) then
            local at = "vehicle/RidingMower_Trailer/parts/" .. x[1] .. "/tables/install/requireInstalled = "
            minus[at .. x[2] .. ";" .. x[3]], plus[at .. x[3]] = true, true
        end
    end
    if not without("63beetle", "Buggy") then
        local at = "vehicle/63beetleBuggy/parts/BTL63InnerTrunk/container/test = DAMN.ContainerAccess."
        minus[at .. "TrunkSecondRow"], plus[at .. "TrunkInner"] = true, true
    end
    for _, b in ipairs(BATTERIES) do
        if not without("rSemiTruck", b[1] .. "/Battery") then
            local at = "vehicle/" .. b[1] .. "/parts/Battery/"
            if b[2] then minus[at .. "category = engine"], plus[at .. "category = nodisplay"] = true, true end
            minus[at .. "tables/uninstall/test = Vehicles.UninstallTest.Battery"] = true
        end
    end
    if not without("76chevyKseries", "K30") then
        local at = "vehicle/76chevyK30SCdually/parts/DAMNSpareTireRoof/"
        minus[at .. "itemType/1 = Base.76chevyKseriesTire22"], plus[at .. "itemType/1 = Base.76chevyKseriesTire2"] = true, true
        for k, v in pairs({ area = "Roofrack", category = "tire", ["lua/init"] = "CH76.Init.SpareTireRoof", ["lua/create"] = "CH76.Create.SpareTireRoof",
            ["tables/install/requireInstalled"] = "CH76Roofrack", ["tables/install/complete"] = "CH76.InstallComplete.SpareTireRoof",
            ["tables/uninstall/complete"] = "CH76.UninstallComplete.SpareTireRoof", ["tables/install/test"] = "Vehicles.InstallTest.Default",
            ["tables/uninstall/test"] = "Vehicles.UninstallTest.Default" }) do plus[at .. k .. " = " .. v] = true end
        for _, t in ipairs({ "install", "uninstall" }) do
            for k, v in pairs({ time = "700", skills = "Mechanics:1", recipes = "Advanced Mechanics", ["items/1/tags"] = "Screwdriver",
                ["items/1/count"] = "1", ["items/1/keep"] = "true", ["items/1/equip"] = "primary" }) do plus[at .. "tables/" .. t .. "/" .. k .. " = " .. v] = true end
        end
        for k, v in pairs({ SpareTire1 = "Wheel1L", SpareTire2 = "Wheel2L", SpareTire3 = "Wheel3L", SpareTire4 = "Wheel4L", SpareTire5 = "Wheel5L",
            SpareTire6 = "WheelUNIL", SpareTire7 = "WheelUL2", SpareTireStrap = "spareStrap" }) do plus[at .. "models/" .. k .. " = 76chevyKseries" .. v] = true end
    end
    if not without("76chevyKseries", "K30rack") then
        local at = "vehicle/76chevyK30SCdually/parts/CH76Roofrack/tables/uninstall/requireUninstalled = "
        minus[at .. "CH76SpareTireRoof"], plus[at .. "DAMNSpareTireRoof"] = true, true
    end
    for _, x in ipairs(RECIPES) do
        if not without(x[1], x[2]) then
            minus["recipe/Base." .. x[2] .. "/1/makes = " .. x[3]], plus["recipe/Base." .. x[2] .. "/1/makes = " .. x[4]] = true, true
        end
    end
    for _, x in ipairs(REPAIRS) do
        local f, i = nil, nil
        for n, y in ipairs(DATA.fixings) do if y.name == x[2] then f, i = y, n end end
        if not without(x[1], x[2]) then
            local function swap(path, a, b)
                if a ~= b then minus["fixing/" .. i .. path .. " = " .. a], plus["fixing/" .. i .. path .. " = " .. b] = true, true end
            end
            for n, item in ipairs(x[3]) do swap("/require/" .. n, f.require[n], item) end
            for n, item in ipairs(x[4]) do swap("/fixers/" .. n .. "/name", f.fixers[n].name, item) end
            if x[5] then swap("/global/name", f.global.name, x[5]) end
        end
    end
    return plus, minus
end

local printed
local rawPrint = print
function print(...) printed[#printed + 1] = table.concat({ ... }, " ") end
local fh = assert(io.open(PATCH, "rb"))
local SOURCE = fh:read("a")
fh:close()
local function run(source)
    printed = {}
    assert(load(source, "@MSP_VehicleFixes.lua"))()
end

local pass, fail, quiet = 0, 0, false
local function check(name, cond, why)
    if quiet and not cond then error("caught by: " .. name) end -- 突變只要有一項沒過就夠了
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name .. (not cond and why and "  <- " .. tostring(why) or "")) end
end

-- 印出來的行：每個上游一行 installed 與數量，加上 skips 指定的那幾行（mod、哪一項、原因）
local function lines(skips, off)
    local want, n = {}, 0
    for id, c in pairs(COUNT) do
        if not (off and off[id]) then want[id] = c end
    end
    for _, s in ipairs(skips or {}) do
        want[s[1]] = want[s[1]] - 1
        local head, hit = P .. "skip " .. s[1] .. " " .. s[2] .. ": ", 0
        for _, line in ipairs(printed) do if line:sub(1, #head) == head and line:find(s[3], #head, true) then hit = hit + 1 end end
        if hit ~= 1 then return false, head .. s[3] .. " x" .. hit .. "\n" .. table.concat(printed, "\n") end
        n = n + 1
    end
    for id, c in pairs(want) do
        if c > 0 then
            n = n + 1
            local hit = 0
            for _, line in ipairs(printed) do if line == P .. "installed " .. id .. ": " .. c then hit = hit + 1 end end
            if hit ~= 1 then return false, "installed " .. id .. ": " .. c .. "\n" .. table.concat(printed, "\n") end
        end
    end
    return n == #printed, table.concat(printed, "\n")
end

-- ===== 玩家看得到的結果 =====
local function reach(car, part, work)
    local v = world.vehicles[car].d
    return v.areas[v.parts[part].tables[work].area or v.parts[part].area] == true
end
local function accepts(car, part, item)
    for _, x in ipairs(world.vehicles[car].d.parts[part].itemType) do if x == item then return world.items[item] == true end end
    return false
end
local function tireFits(id)
    local v = world.vehicles.RidingMower_Trailer.d
    for need in v.parts[id].tables.install.requireInstalled:gmatch("[^;]+") do if not v.parts[need] then return false end end
    return true
end
-- FixingManager.getFixes＋選單：這個物品有幾個材料選項、查得到幾個
local function repairOptions(item, name)
    local shownN, usable = 0, 0
    for _, f in ipairs(world.fixings) do
        for _, need in ipairs(f.require) do
            if need == item and (not name or f.name == name) then
                for _, x in ipairs(f.fixers) do
                    shownN = shownN + 1
                    if world.items[x.name] and (not f.global or world.items[f.global.name]) then usable = usable + 1 end
                end
            end
        end
    end
    return shownN, usable
end

local function suite(source)
    -- 0. 前提：上游真的還是錯的。這裡 FAIL 代表上游修了，照 upstream.json 的 recheck 重核、該刪就刪那一項
    build()
    for _, x in ipairs(AREAS) do
        check("premise: " .. x[2] .. " " .. x[3] .. " work position does not exist, " .. x[4] .. " does",
            not reach(x[2], x[3], "install") and not reach(x[2], x[3], "uninstall") and world.vehicles[x[2]].d.areas[x[4]])
    end
    for _, x in ipairs(ITEMS) do check("premise: " .. x[2] .. " " .. x[3] .. " does not accept " .. x[6], not accepts(x[2], x[3], x[6]) and world.items[x[6]]) end
    check("premise: mower trailer tires cannot be fitted", not tireFits("TireFrontLeft") and not tireFits("TireFrontRight"))
    check("premise: Buggy has 2 seats and uses the second-row trunk test, the beetle has 4",
        world.vehicles["63beetleBuggy"].d.seats == 2 and world.vehicles["63beetle"].d.seats == 4)
    for _, b in ipairs(BATTERIES) do
        local slot = world.vehicles[b[1]].d.parts.Battery
        check("premise: the battery slot of " .. b[1] .. " matches the reviewed version",
            (slot.category ~= "nodisplay") == (b[2] or false) and slot.tables.uninstall.test == "Vehicles.UninstallTest.Battery")
    end
    local function rackOf(car) return world.vehicles[car].d.parts.DAMNSpareTireRoof end
    check("premise: the K30 single cab dually rack has no install table and accepts an item that does not exist, its siblings are fine",
        next(rackOf("76chevyK30SCdually").tables) == nil and not world.items["Base.76chevyKseriesTire22"]
        and rackOf("76chevyK20").tables.install and rackOf("76chevyK30CCdually").tables.install)
    -- 模型裁剪（client，比這份補丁晚跑）拿補過的腳本對指紋：補丁多了零件模型、資料表沒跟著重產，整個車系的裁剪會停用
    local SIGS = dofile((PATCH:gsub("shared/Patches/MSP_VehicleFixes", "client/Patches/MSP_KI5SkeletonTrimData"))).vehicles
    local function sig(car)
        local total = 0
        for id, p in pairs(world.vehicles[car].d.parts) do
            for model, file in pairs(p.models or {}) do
                local h = 0
                for c in (id .. "/" .. model .. "=" .. file):gmatch(".") do h = (h * 31 + c:byte()) % 2147483647 end
                total = (total + h) % 2147483647
            end
        end
        return total
    end
    check("premise: without the rack fix the K30's trim fingerprint does not match", sig("76chevyK30SCdually") ~= SIGS["Base.76chevyK30SCdually"])
    for _, x in ipairs(RECIPES) do check("premise: " .. x[2] .. " makes the wrong part", world.recipes["Base." .. x[2]].outs[1].makes == x[3] and world.items[x[4]]) end
    for _, x in ipairs(REPAIRS) do
        for _, item in ipairs(x[3]) do
            local _, usable = repairOptions(item, x[2])
            check("premise: " .. x[2] .. " cannot repair " .. item, usable == 0 and world.items[item])
        end
    end

    -- 1. 全部還是錯：只變該補的項目
    local before = dump()
    run(source)
    local plus, minus = diff(before, dump())
    local wp, wm = wanted()
    local okP, whyP = same(plus, wp)
    local okM, whyM = same(minus, wm)
    check("all broken: exactly the wanted values change", okP and okM, whyP or whyM)
    check("all broken: one installed line per upstream, no skip", lines())
    local all = true
    for _, x in ipairs(AREAS) do all = all and reach(x[2], x[3], "install") and reach(x[2], x[3], "uninstall") end
    for _, x in ipairs(ITEMS) do all = all and accepts(x[2], x[3], x[6]) end
    check("all broken: every part can be reached and accepts its item, both tires fit", all and tireFits("TireFrontLeft") and tireFits("TireFrontRight"))
    local options, usableAll = 0, true
    for _, x in ipairs(REPAIRS) do
        for i, item in ipairs(x[3]) do
            local n, usable = repairOptions(item, x[2])
            if i == 1 then options = options + n end
            usableAll = usableAll and n == #x[4] and usable == n
        end
    end
    check("all broken: 2 repairs, 2 material options, all usable", options == 2 and usableAll, options)
    check("one probe for all parts", world.probes == 1, world.probes)
    -- 同系列另一台雙後輪款是上游自己寫對的：拆裝表、位置、收的輪胎要一模一樣
    local function flatten(t, at, out)
        for k, v in pairs(t) do if type(v) == "table" then flatten(v, at .. "/" .. k, out) else out[at .. "/" .. k .. "=" .. tostring(v)] = true end end
        return out
    end
    check("K30 rack: identical to the crew cab dually's", same(flatten(rackOf("76chevyK30SCdually"), "", {}), flatten(rackOf("76chevyK30CCdually"), "", {})))
    check("K30 rack: the shared template is not modified", same(flatten(world.templates, "", {}), flatten(DATA.templates, "", {})))
    local known, wrong = 0, nil
    for car in pairs(world.vehicles) do
        if SIGS["Base." .. car] then
            known = known + 1
            if sig(car) ~= SIGS["Base." .. car] then wrong = car end
        end
    end
    check("model trimming still recognises every patched vehicle", known >= 10 and not wrong, wrong or known)
    local TRAILER = "Base.SemiTrailerCartrailer"
    local refilled = spawned(TRAILER)
    check("battery: an empty slot on a loaded car trailer is refilled and sent to clients", refilled.log == "create transmit")
    for _, b in ipairs(BATTERIES) do check("battery: refilled on " .. b[1], spawned("Base." .. b[1]).log == "create transmit") end
    check("battery: each trailer is refilled only once", spawned(TRAILER, nil, refilled.saved).log == "")
    check("battery: a second trailer still gets its own", spawned(TRAILER).log == "create transmit")
    check("battery: a battery already there is left alone", spawned(TRAILER, "old").part.item == "old" and spawned(TRAILER, "old").log == "")
    check("battery: other vehicles are left alone", spawned("Base.SemiTruck").log == "" and spawned("Base.SemiTrailerContainer").log == "")

    -- 2. 重跑（debug 單檔重載）：結果不變
    local once = dump()
    run(source)
    plus, minus = diff(once, dump())
    check("rerun: nothing changes, the battery handler is not added twice", next(plus) == nil and next(minus) == nil and #world.handlers == 1)
    build(function(w) w.client = true end)
    before = dump()
    run(source)
    plus = diff(before, dump())
    check("multiplayer client: same data, but only the server refills batteries", same(plus, wp) and #world.handlers == 0)

    -- 3. 啟用清單寫成 \id（正式服 Mods= 的寫法）
    build(function(w) for _, id in ipairs(MODS) do w.mods[id], w.mods["\\" .. id] = nil, true end end)
    before = dump()
    run(source)
    plus = diff(before, dump())
    check("mods listed as \\id: all applied", same(plus, wp) and lines())

    -- 4. 少一個上游：只少它的那幾項、不印它；全部沒有：不改、不印、不建 Java 物件、不留全域
    for _, id in ipairs(MODS) do
        build(function(w) w.mods[id] = nil end)
        before = dump()
        run(source)
        plus, minus = diff(before, dump())
        local p1, m1 = wanted(function(mod) return mod == id end)
        check("without " .. id .. ": only its own items are left alone, no log for it", same(plus, p1) and same(minus, m1) and lines(nil, { [id] = true }))
    end
    build(function(w) w.mods = { MinidoracatServerPatchFor42 = true } end)
    before = dump()
    local globals, leaked = {}, false
    for k in pairs(_G) do globals[k] = true end
    run(source)
    for k in pairs(_G) do if not globals[k] then leaked = true end end
    plus, minus = diff(before, dump())
    check("no upstream at all: nothing changes, no log, no probe, no global",
        next(plus) == nil and next(minus) == nil and #printed == 0 and world.probes == 0 and #world.handlers == 0 and not leaked)

    -- 5. 上游修了或改了其中一項：那一項不動、印一行原因，其他照補
    local function skip(name, mod, what, reason, left, edit, more)
        build(edit)
        local b = dump()
        local ran, err = pcall(run, source)
        local p, m = diff(b, dump())
        local p1, m1 = wanted(function(id, item) return id == mod and item == left end)
        local ok1, why1 = same(p, p1)
        local ok2, why2 = same(m, m1)
        local ok3, why3 = lines({ { mod, what, reason } })
        check(name, ran and ok1 and ok2 and ok3 and (not more or more()), err or why1 or why2 or why3)
    end
    local function part(car, id) return world.vehicles[car].d.parts[id] end
    local M577 = "lockMartM577"
    local function lamp(name, reason, edit) skip("position: " .. name, M577, "HeadlightRearLeft", reason, "lockMartM577/HeadlightRearLeft", edit) end
    lamp("part.area fixed upstream", "position is TireRearLeft now", function() part(M577, "HeadlightRearLeft").area = "TireRearLeft" end)
    lamp("install table has its own area", "has its own position now", function() part(M577, "HeadlightRearLeft").tables.install.area = "Toolbox" end)
    lamp("uninstall table has its own area", "has its own position now", function() part(M577, "HeadlightRearLeft").tables.uninstall.area = "Toolbox" end)
    lamp("uninstall table gone", "failed ", function() part(M577, "HeadlightRearLeft").tables.uninstall = nil end)
    lamp("part gone", "part not found", function(w) w.vehicles[M577].d.parts.HeadlightRearLeft = nil end)
    skip("position: vehicle gained the missing area", "82oshkoshM911", "Windshield", "the vehicle has Engine now", "TrailerM129van/Windshield",
        function(w) w.vehicles.TrailerM129van.d.areas.Engine = true end)
    skip("position: target area gone", "82oshkoshM911", "Windshield", "the vehicle has no TireFrontLeft", "TrailerM129van/Windshield",
        function(w) w.vehicles.TrailerM129van.d.areas.TireFrontLeft = nil end)
    skip("position: vehicle gone", "89defender", "DAMNMudflaps", "part not found", "Trailer89defender/DAMNMudflaps",
        function(w) w.vehicles.Trailer89defender = nil end)
    skip("position: lookup falls back to another vehicle", "89defender", "DAMNMudflaps", "part not found", "Trailer89defender/DAMNMudflaps", function(w)
        w.vehicles.SomebodyElse = setmetatable({ name = "SomebodyElse", d = copy(DATA.vehicles.Trailer89defender) }, Vehicle)
        w.vehicles.Trailer89defender, w.aliases["Base.Trailer89defender"] = nil, "SomebodyElse"
    end)

    for _, b in ipairs(BATTERIES) do -- 一款跳過，那一款不補電池、其他四款照舊
        local car, what, where = b[1], b[1] .. " Battery", b[1] .. "/Battery"
        local function alone()
            if #world.handlers ~= 1 then return false end
            for _, o in ipairs(BATTERIES) do if (spawned("Base." .. o[1]).log == "") ~= (o == b) then return false end end
            return true
        end
        skip("battery: part gone, " .. car, "rSemiTruck", what, "part not found", where, function(w) w.vehicles[car].d.parts.Battery = nil end, alone)
        skip("battery: another item upstream, " .. car, "rSemiTruck", what, "is [Base.CarBattery1] Vehicles.Create.Battery", where,
            function() part(car, "Battery").itemType = { "Base.CarBattery1" } end, alone)
        skip("battery: uninstall test gone upstream, " .. car, "rSemiTruck", what, "is [Base.CarBattery2] Vehicles.Create.Battery nil now", where,
            function() part(car, "Battery").tables.uninstall.test = nil end, alone)
        skip("battery: uninstall table gone upstream, " .. car, "rSemiTruck", what, "is [Base.CarBattery2] Vehicles.Create.Battery nil now", where,
            function() part(car, "Battery").tables.uninstall = nil end, alone)
        skip("battery: created another way upstream, " .. car, "rSemiTruck", what, "is [Base.CarBattery2] Rotators.Battery", where,
            function() part(car, "Battery").lua.create = "Rotators.Battery" end, alone)
    end

    local slick = { "63beetle", "DAMNSpareTire", "63beetleHP/DAMNSpareTire" }
    skip("items: fixed upstream", slick[1], slick[2], "accepts [Base.63vwStockTire1, Base.63beetleTireSlick3, damnCraft.SmallTire1] now", slick[3],
        function() part("63beetleHP", "DAMNSpareTire").itemType[2] = "Base.63beetleTireSlick3" end)
    skip("items: list changed upstream", slick[1], slick[2], "accepts [", slick[3], function() part("63beetleHP", "DAMNSpareTire").itemType[4] = "Base.New" end)
    skip("items: correct item removed, same name exists in Base", "63beetle", "DAMNSpareTire", "no item damnCraft.SmallTire1", slick[3],
        function(w) w.items["damnCraft.SmallTire1"], w.items["Base.SmallTire1"] = false, true end)
    skip("items: correct item removed", "90pierceArrow", "Radio", "no item Base.HamRadio2", "90pierceArrowQuint/Radio", function(w) w.items["Base.HamRadio2"] = false end)

    skip("tire: requirement fixed upstream", "Lawnmower", "TireFrontLeft", "requires SuspensionFrontLeft now", "TireFrontLeft",
        function() part("RidingMower_Trailer", "TireFrontLeft").tables.install.requireInstalled = "SuspensionFrontLeft" end)
    skip("tire: brakes added upstream", "Lawnmower", "TireFrontLeft", "the vehicle has BrakeFrontLeft now", "TireFrontLeft",
        function(w) w.vehicles.RidingMower_Trailer.d.parts.BrakeFrontLeft = { tables = {} } end)
    skip("tire: suspension removed upstream", "Lawnmower", "TireFrontRight", "the vehicle has no SuspensionFrontRight", "TireFrontRight",
        function(w) w.vehicles.RidingMower_Trailer.d.parts.SuspensionFrontRight = nil end)

    skip("Buggy: seats added upstream", "63beetle", "BTL63InnerTrunk", "has 4 seats now", "Buggy", function(w) w.vehicles["63beetleBuggy"].d.seats = 4 end)
    skip("Buggy: container removed, none is created", "63beetle", "BTL63InnerTrunk", "part not found", "Buggy",
        function() part("63beetleBuggy", "BTL63InnerTrunk").container = nil end)

    -- 兩項各自成立或跳過：spare＝備胎零件跳過的原因、roof＝行李架拆卸前置跳過的原因（nil＝照補）
    local function rack(name, spare, roof, edit)
        build(edit)
        local b = dump()
        run(source)
        local p, m = diff(b, dump())
        local p1, m1 = wanted(function(id, item) return id == "76chevyKseries" and (item == "K30" and spare or item == "K30rack" and roof) end)
        local skips = {}
        if spare then skips[1] = { "76chevyKseries", "DAMNSpareTireRoof", spare } end
        if roof then skips[#skips + 1] = { "76chevyKseries", "CH76Roofrack", roof } end
        local ok1, why1 = same(p, p1)
        local ok2, why2 = same(m, m1)
        local ok3, why3 = lines(skips)
        check("K30 rack: " .. name, ok1 and ok2 and ok3, why1 or why2 or why3)
    end
    local K30 = "76chevyK30SCdually"
    rack("fixed upstream", "is [Base.76chevyKseriesTire2] Roofrack now", nil, function() world.vehicles[K30].d.parts.DAMNSpareTireRoof = copy(rackOf("76chevyK30CCdually")) end)
    rack("accepts something else upstream", "is [Base.76chevyKseriesTire12] nil now", nil, function() rackOf(K30).itemType = { "Base.76chevyKseriesTire12" } end)
    rack("got a position upstream", "is [Base.76chevyKseriesTire22] TruckBed now", nil, function() rackOf(K30).area = "TruckBed" end)
    rack("got an install table upstream", "has its own install table now", nil, function() rackOf(K30).tables.install = { time = "1" } end)
    rack("got an uninstall table upstream", "has its own install table now", nil, function() rackOf(K30).tables.uninstall = { time = "1" } end)
    rack("part gone", "part not found", nil, function(w) w.vehicles[K30].d.parts.DAMNSpareTireRoof = nil end)
    rack("roof rack gone", "the vehicle has no CH76Roofrack", "part not found", function(w) w.vehicles[K30].d.parts.CH76Roofrack = nil end)
    rack("position gone", "the vehicle has no Roofrack", nil, function(w) w.vehicles[K30].d.areas.Roofrack = nil end)
    rack("tire gone", "no item Base.76chevyKseriesTire2", nil, function(w) w.items["Base.76chevyKseriesTire2"] = false end)
    -- 範本還在、內容變了：整個零件維持上游原樣，不能寫了一半才跳過
    local function template(w) return w.templates.CH76SpareTireRoof.DAMNSpareTireRoof end
    rack("template gone", "no template CH76SpareTireRoof", nil, function(w) w.templates.CH76SpareTireRoof = nil end)
    rack("template part renamed", "no template CH76SpareTireRoof", nil, function(w) w.templates.CH76SpareTireRoof = { DAMNSpareTireRoof2 = template(w) } end)
    rack("template position changed", "template CH76SpareTireRoof changed", nil, function(w) template(w).area = "TruckBed" end)
    rack("template needs something else", "template CH76SpareTireRoof changed", nil, function(w) template(w).tables.install.requireInstalled = "TrunkDoor" end)
    rack("template install table gone", "template CH76SpareTireRoof changed", nil, function(w) template(w).tables.install = nil end)
    rack("template uninstall table gone", "template CH76SpareTireRoof changed", nil, function(w) template(w).tables.uninstall = nil end)
    rack("roof rack order fixed upstream", nil, "waits for DAMNSpareTireRoof now",
        function(w) w.vehicles[K30].d.parts.CH76Roofrack.tables.uninstall.requireUninstalled = "DAMNSpareTireRoof" end)
    rack("roof rack cannot be removed any more", nil, "waits for nil now", function(w) w.vehicles[K30].d.parts.CH76Roofrack.tables.uninstall = nil end)

    local WINDOW, WINGS = RECIPES[1][2], RECIPES[2][2]
    local function out(name) return world.recipes["Base." .. name].outs end
    skip("recipe: output fixed upstream", "damnlib", WINDOW, "output changed upstream", WINDOW, function()
        out(WINDOW)[1].line, out(WINDOW)[1].makes = "item 1 " .. RECIPES[1][4], RECIPES[1][4]
    end)
    skip("recipe: amount changed", "damnlib", WINDOW, "output changed upstream", WINDOW, function() out(WINDOW)[1].line = "item 2 " .. RECIPES[1][3] end)
    skip("recipe: second output added", "KI5campers", WINGS, "output changed upstream", WINGS, function()
        out(WINGS)[2] = { line = "item 1 Base.Screws", makes = "Base.Screws", resolved = {} }
    end)
    skip("recipe: outputs already resolved", "KI5campers", WINGS, "the world is already loaded", WINGS, function() out(WINGS)[1].resolved[1] = "x" end)
    skip("recipe: correct item removed", "KI5campers", WINGS, "no item Base.61shastaCamperWings", WINGS, function(w) w.items["Base.61shastaCamperWings"] = false end)
    skip("recipe: renamed, lookup finds somebody else's", "KI5campers", WINGS, "no recipe with this name", WINGS, function(w)
        local full = "Base." .. WINGS
        w.recipes["Base.Other"], w.recipes[full] = w.recipes[full], nil
        w.recipes["Base.Other"].full, w.aliases[full] = "Base.Other", "Base.Other"
    end)

    local SEAT = "Base.Fix USMIL Seat"
    skip("repair: fixed upstream", "damnlib", "Fix USMIL Seat", "repairs [USMIL.Seat0, USMIL.Seat1front, USMIL.Seat1rear, USMIL.Seat2] now", SEAT,
        function() fixing(SEAT).require = copy(SEATS) end)
    skip("repair: renamed", "damnlib", "Fix USMIL Seat", "no repair with this name", SEAT, function() fixing(SEAT).name = "Base.Renamed" end)
    skip("repair: lookup finds another module's", "damnlib", "Fix USMIL Seat", "no repair with this name", SEAT, function(w)
        fixing(SEAT).name = "Other.Fix USMIL Seat"
        w.aliases[SEAT] = "Other.Fix USMIL Seat"
    end)
    build(function(w) w.items["USMIL.Seat2"] = false end)
    before = dump()
    run(source)
    plus, minus = diff(before, dump())
    local p1, m1 = wanted(function(_, item) return item:find("USMIL", 1, true) ~= nil end)
    check("repair: a repaired item is gone, both seat repairs stay exactly as they were", same(plus, p1) and same(minus, m1)
        and lines({ { "damnlib", "Fix USMIL Seat", "no item USMIL.Seat2" }, { "damnlib", "Fix USMIL Seat 1", "no item USMIL.Seat2" } }))

    -- 6. 引擎沒吃進，或 Lua 端出錯：印原因，其他照補
    skip("Load did not take (position)", "89defender", "DAMNMudflaps", "load did not take", "Trailer89defender/DAMNMudflaps", function(w) w.sabotage.Trailer89defender = "ignored" end)
    skip("Load did not take (items)", "90pierceArrow", "Radio", "load did not take", "90pierceArrowQuint/Radio", function(w) w.sabotage["90pierceArrowQuint"] = "ignored" end)
    skip("Lua error in one item: caught, the rest applied", "89defender", "DAMNMudflaps", "failed ", "Trailer89defender/DAMNMudflaps", function(w) w.sabotage.Trailer89defender = "error" end)
    rack("load did not take", "load did not take", "load did not take", function(w) w.sabotage[K30] = "ignored" end)
    build(function(w) w.sabotage.RidingMower_Trailer = "ignored" end)
    run(source)
    check("Load did not take (tires)", select(2, table.concat(printed, "\n"):gsub("skip Lawnmower %S+: load did not take", "")) == 2)
    build(function(w) for _, b in ipairs(BATTERIES) do w.sabotage[b[1]] = "ignored" end end)
    run(source)
    check("Load did not take (battery): no refill either", select(2, table.concat(printed, "\n"):gsub("skip rSemiTruck %S+ Battery: load did not take", "")) == 5 and #world.handlers == 0)
end

suite(SOURCE)

if arg[1] == "--mutants" then
    assert(fail == 0, "原樣就沒全過，突變結果沒有意義")
    local MUTANTS = {
        { "ignore activation", 'if not (mods:contains(mod) or mods:contains("\\\\" .. mod)) then return end', "" },
        { "ignore \\id form", ' or mods:contains("\\\\" .. mod)', "" },
        { "no pcall", "pcall(fn, ...)", "true, fn(...)" },
        { "silent skip", 'print(PREFIX .. " skip "', 'local _ = (PREFIX .. " skip "' },
        { "count failures as installed", "if ok and not why then", "if ok then" },
        { "no vehicle identity check", " and v:getFullName() == full", "" },
        { "probe built up front", "local probe\n", "local probe = VehiclePart.new(nil)\n" },
        { "new probe every time", "probe = probe or VehiclePart.new(nil)", "probe = VehiclePart.new(nil)" },
        { "no item identity check", "or item:getFullName() ~= full ", "" },
        { "ignore part.area", 'if probe:getArea() ~= bad then return "position is " .. tostring(probe:getArea()) .. " now" end', "" },
        { "ignore the area being added", 'if v:getAreaById(bad) then return "the vehicle has " .. bad .. " now" end', "" },
        { "ignore install's own area", 'if probe:getTable("install").area or probe', "if probe" },
        { "ignore uninstall's own area", ' or probe:getTable("uninstall").area then', " then" },
        { "ignore missing target area", 'if not v:getAreaById(good) then return "the vehicle has no " .. good end', "" },
        { "install only", ' table uninstall { area = " .. good .. ", }")', '")' },
        { "uninstall only", '" table install { area = " .. good .. ", } table uninstall', '" table uninstall' },
        { "change part.area too", 'merge(v, id, " table install { area', 'merge(v, id, " area = " .. good .. ", table install { area' },
        { "position not read back", 'if probe:getTable("install").area ~= good or probe:getTable("uninstall").area ~= good then return "load did not take" end', "" },
        { "ignore the current item list", 'if now ~= shown(bad) then return "accepts " .. now .. " now" end', "" },
        { "drop the other tires", 'merge(v, id, " itemType = " .. good .. ",")', 'merge(v, id, " itemType = " .. good:match("[^;]+") .. ",")' },
        { "items not read back", 'if tostring(probe:getItemType()) ~= shown(good) then return "load did not take" end', "" },
        { "ignore the current requirement", 'if now ~= gone .. ";" .. good then return "requires " .. tostring(now) .. " now" end', "" },
        { "ignore brakes being added", 'if v:getPartById(gone) then return "the vehicle has " .. gone .. " now" end', "" },
        { "ignore missing suspension", 'if not v:getPartById(good) then return "the vehicle has no " .. good end', "" },
        { "drop the suspension requirement", '{ requireInstalled = " .. good .. ", }', '{ requireInstalled = , }' },
        { "requirement not read back", 'if probe:getTable("install").requireInstalled ~= good then return "load did not take" end', "" },
        { "Buggy: ignore seats", 'if v:getPassengerCount() ~= 2 then return "has " .. v:getPassengerCount() .. " seats now" end', "" },
        { "Buggy: create a container", " or not probe:isContainer()", "" },
        { "Buggy: patch the beetle", 'find("63beetleBuggy", "BTL63InnerTrunk")', 'find("63beetle", "BTL63InnerTrunk")' },
        { "recipe: no identity check", "not recipe or recipe:getScriptObjectFullType() ~= full", "not recipe" },
        { "recipe: ignore output count", "outs:size() ~= 1 or ", "" },
        { "recipe: ignore the original line", ' or outs:get(0):getOriginalLine() ~= "item 1 " .. bad', "" },
        { "recipe: ignore resolved outputs", 'if not outs:get(0):getPossibleResultItems():isEmpty() then return "the world is already loaded" end', "" },
        { "repair: no identity check", "not f or f:getScriptObjectFullType() ~= full", "not f" },
        { "repair: ignore the current item list", 'if tostring(need) ~= shown(bad) then return "repairs " .. tostring(need) .. " now" end', "" },
        { "repair: only the first item", "        i = i + 1\n", "" },
        { "battery: not hidden", " category = nodisplay, table uninstall", " table uninstall" },
        { "battery: can still be taken out", "nodisplay, table uninstall { test = , }", "nodisplay," },
        { "battery: current values not checked", 'if now ~= "[Base.CarBattery2] Vehicles.Create.Battery Vehicles.UninstallTest.Battery"', "if false" },
        { "battery: missing uninstall table", '(probe:getTable("uninstall") or {}).test', 'probe:getTable("uninstall").test' },
        { "battery: refilled once per session, not per trailer", "local data = part:getModData()", "local data = count" },
        { "battery: clients refill too", "if isClient() or refilling then return end", "if refilling then return end" },
        { "battery: one refill handler per trailer", "if isClient() or refilling then return end", "if isClient() then return end" },
        { "battery: refill every vehicle", "if not hidden[vehicle:getScriptName()] then return end", "" },
        { "battery: refill a skipped trailer", 'hidden["Base." .. name] = true', 'for _, n in ipairs({ "SemiTrailerCartrailer", "SemiTrailerVan", "SemiTrailerVan_mil", "SemiTrailerVanCattle", "SemiTrailerCistern" }) do hidden["Base." .. n] = true end' },
        { "battery: van missing", '"SemiTrailerVan", ', "" },
        { "battery: military van missing", '"SemiTrailerVan_mil", ', "" },
        { "battery: cattle van missing", '"SemiTrailerVanCattle", ', "" },
        { "battery: cistern missing", ', "SemiTrailerCistern"', "" },
        { "battery: replace existing ones", "if part:getInventoryItem() or data.MSP_batteryRefilled then", "if data.MSP_batteryRefilled then" },
        { "battery: refilled every time", "if part:getInventoryItem() or data.MSP_batteryRefilled then", "if part:getInventoryItem() then" },
        { "battery: refill not remembered", "data.MSP_batteryRefilled = true", "" },
        { "battery: load not verified", 'if probe:getTable("uninstall").test then return "load did not take" end', "" },
        { "battery: not sent to clients", "vehicle:transmitPartItem(part)", "" },
        { "K30: ignore the current values", 'if now ~= "[" .. tire .. "2] nil" then return "is " .. now .. " now" end', "" },
        { "K30: ignore its own install table", 'if probe:getTable("install") or probe:getTable("uninstall") then return "has its own install table now" end', "" },
        { "K30: ignore its own uninstall table", 'if probe:getTable("install") or probe:getTable("uninstall") then', 'if probe:getTable("install") then' },
        { "K30: ignore the roof rack", 'if not v:getPartById(RACK) then return "the vehicle has no " .. RACK end', "" },
        { "K30: ignore the position", 'if not v:getAreaById("Roofrack") then return "the vehicle has no Roofrack" end', "" },
        { "K30: ignore the template", 'if not from then return "no template CH76SpareTireRoof" end', "if not from then return end" },
        { "K30: ignore the template's position", 'probe:getArea() ~= "Roofrack" or (probe', "(probe" },
        { "K30: ignore what the template needs", '(probe:getTable("install") or {}).requireInstalled ~= RACK or ', "" },
        { "K30: ignore the template's uninstall table", ' ~= RACK or not probe:getTable("uninstall")', " ~= RACK" },
        { "K30: only change the tire", 'template = CH76SpareTireRoof/part/" .. SPARE .. ", part', 'part' },
        { "K30: keep the template's tire list", '{ itemType = " .. tire .. ", } }")\n    find', '{ } }")\n    find' },
        { "K30: read back the old part", "    find(K30, SPARE) -- 複製範本會換成新的零件物件\n", "" },
        { "K30: not read back", 'or not probe:getTable("install") then return "load did not take" end', 'or not probe:getTable("install") then end' },
        { "K30 roof rack: ignore the current value", 'if now ~= "CH76SpareTireRoof" then return "waits for " .. now .. " now" end', "" },
        { "K30 roof rack: wait for the wrong part", '" table uninstall { requireUninstalled = " .. SPARE', '" table uninstall { requireUninstalled = " .. RACK' },
        { "K30 roof rack: not read back", 'requireUninstalled ~= SPARE then return "load did not take" end', "requireUninstalled ~= SPARE then end" },
        { "skip one E150", '"slide", "so" }', '"slide" }' },
        { "wrong side", '"HeadlightRearRight", area, "lockMartM577", "HeadlightRearRight", "TruckBed", "TireRearRight"',
            '"HeadlightRearRight", area, "lockMartM577", "HeadlightRearRight", "TruckBed", "TireRearLeft"' },
    }
    local caught = 0
    for _, mu in ipairs(MUTANTS) do
        local a, b = SOURCE:find(mu[2], 1, true)
        assert(a, "mutant text not found: " .. mu[1])
        assert(not SOURCE:find(mu[2], b + 1, true), "mutant text found twice: " .. mu[1])
        local src = SOURCE:sub(1, a - 1) .. mu[3] .. SOURCE:sub(b + 1)
        assert(load(src), "mutant does not compile: " .. mu[1])
        local p0 = pass
        quiet = true
        local ok, why = pcall(suite, src)
        quiet, pass = false, p0
        rawPrint((ok and "  MISSED  " or "  CAUGHT  ") .. mu[1] .. (ok and "" or "  <- " .. tostring(why):match("[^\n]*")))
        if not ok then caught = caught + 1 end
    end
    rawPrint(("%d/%d mutants caught"):format(caught, #MUTANTS))
    fail = fail + (#MUTANTS - caught)
end

rawPrint(("\n%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
