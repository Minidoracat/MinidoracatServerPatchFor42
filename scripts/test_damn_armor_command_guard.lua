-- 離線測試：damnlib 裝甲同步指令驗證（MSP_DamnArmorCommandGuard）。載入「未修改的」上游（本機 Steam 訂閱副本）
--   damnlib <不高於 42.23 的最大版本目錄>/media/lua/ 的 server/DAMN_Server.lua、server/Commands/DAMN_Armor.lua、DAMN_Data.lua，
--   同一組案例跑上游原樣與加補丁兩次（差分）。
-- 假引擎：OnClientCommand 由測試直接觸發（MP 伺服器 GameServer.java:2335）；車、零件、玩家、getVehicleById、getTimestampMs、
-- instanceof、Vector2f 與 BaseVehicle.getClosestPointOnExtents（BaseVehicle.java:5005-5031，這裡用車身半寬 1 格的方框近似）換成假的。
-- 前提照 scripts/ki5trim/prodmods.txt 取正式服 MOD 會執行的 Lua（U.prodLuaFiles），載入含 DAMN.Armor 的那些檔（damnlib 的 shared、
-- client 先），以上游 DAMN.Armor:add 實際登記的結果為準：登記的車種要等於補丁的 ARMOR、damnlib 的 tireRFSCondition 要等於 RFS_COND。
-- 另掃 DAMN.Armor:setPartCondition 的呼叫：送的值要是已知的四種來源（saveCond、裝甲件磨損、固定下限、RFS）；每個固定下限要對到
-- EXPECTED 的一筆（同 MOD 同檔、同數值、呼叫那行與前 10 行的內容雜湊相同；不看行號），而且只在 EXPECTED 那幾台車登記的回呼裡；
-- 補丁的 FLOOR 表要剛好是 EXPECTED。另比對送耐久的寫法（setPartCondition 的其他寫法、直接寫 buffer、直接送指令只在已知的檔）與
-- damnlib 伺服器處理器的清單。上游新增車種、改了下限或附近的程式＝FAIL，照 upstream.json 的 recheck 重核後改兩邊。
--   lua scripts/test_damn_armor_command_guard.lua             行為與邊界
--   lua scripts/test_damn_armor_command_guard.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local WORKSHOP = "D:/SteamLibrary/steamapps/workshop/content/108600/"
local ROOT = WORKSHOP .. "3171167894/mods/damnlib/"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/damnlib/MSP_DamnArmorCommandGuard.lua"
local UPDATE, SAVE, DATA = "updatePartConditions", "savePartsCondition", "setPartModData"

local VERSION = U.pick(ROOT)
local LUA = ROOT .. VERSION .. "/media/lua/"
local UPSTREAM = { "server/DAMN_Server.lua", "server/Commands/DAMN_Armor.lua", "server/Commands/DAMN_Data.lua" }
local SRC = {}
for _, f in ipairs(UPSTREAM) do SRC[f] = U.readFile(LUA .. f) end

-- 客戶端裝甲程式的固定下限：mod＋file＝正式服會執行的那份（U.prodLuaFiles 的小寫路徑）；scripts＝套用下限的車種；
-- adds＝檔內 DAMN.Armor:add 的全部車種（nil＝同 scripts）；item＝只在零件裝著這個物品時；hash＝呼叫那行與前 10 行的雜湊
-- （前提 FAIL 時印出新的值與那幾行；讀過那幾行、確認零件、車種、輪胎型別再改這裡與補丁）
local function B(list) local t = {} for i, s in ipairs(list) do t[i] = "Base." .. s end return t end
local TIRES4 = { "TireFrontLeft", "TireFrontRight", "TireRearLeft", "TireRearRight" }
local EXPECTED = {
    { mod = "86oshkoshP19A", file = "client/86oshkoshp19a_armor.lua", value = 19, parts = { "Engine" },
        scripts = B({ "86oshkoshUSMC", "86oshkoshKYFD", "86oshkoshFRTR55" }), hash = "2f3ca6fd" },
    { mod = "82oshkoshM911", file = "client/82oshkoshm911_armor.lua", value = 19, parts = { "Engine" },
        scripts = B({ "82oshkoshM911", "82oshkoshM911B" }), hash = "4af77735" },
    { mod = "82oshkoshM911", file = "client/82oshkoshm911_armor.lua", value = 14, parts = { "M911Trunk" },
        scripts = B({ "82oshkoshM911", "82oshkoshM911B" }), hash = "179ca2e1" },
    { mod = "82oshkoshM911", file = "client/82oshkoshm911_armor.lua", value = 26, parts = { "M911Toolbox" },
        scripts = B({ "82oshkoshM911", "82oshkoshM911B" }), hash = "d2b26f31" },
    { mod = "83amgeneralM923", file = "client/83amgeneralm923_armor.lua", value = 100, parts = { "M923Trunk" },
        scripts = B({ "83amgeneralM923" }), hash = "c6e0096c" },
    { mod = "92nissanGTR", file = "client/92nissangtr_armor.lua", value = 25, parts = TIRES4, item = "Base.R32TireA",
        scripts = B({ "92nissanGTR", "92nissanGTRlhd" }), hash = "a3d7c50b" },
    { mod = "49powerWagon", file = "client/49powerwagon_armor.lua", value = 100, parts = { "TruckBed", "FakeDoor", "FakeWindow" },
        scripts = B({ "49powerWagon", "49powerWagonMP", "49powerWagonPA", "49powerWagonPD" }), hash = "ba86227a" },
    { mod = "89trooper", file = "client/89trooper_armor.lua", value = 25, parts = { "GasTank" },
        scripts = B({ "89trooper", "89trooperRS", "89trooperOP" }), hash = "6c94ba0e" },
    { mod = "90pierceArrow", file = "client/90piercearrow_armor.lua", value = 25, parts = { "GasTank" },
        scripts = B({ "90pierceArrow", "90pierceArrowQuint" }), hash = "82a861cd" },
    { mod = "90pierceArrow", file = "client/90piercearrow_armor.lua", value = 49, parts = { "ARRWTrunk" },
        scripts = B({ "90pierceArrow", "90pierceArrowQuint" }), hash = "273f73ac" },
    { mod = "90pierceArrow", file = "client/90piercearrow_armor.lua", value = 33, parts = { "TrunkDoorRear" },
        scripts = B({ "90pierceArrow", "90pierceArrowQuint" }), hash = "0208512a" },
    { mod = "92fordCVPI", file = "client/92fordcvpi_armor.lua", value = 25, parts = { "GasTank" },
        scripts = B({ "92fordCVPI", "92fordCVPI2", "92fordCVPI2ksp", "92fordCVPItaxi", "92fordCVPIunmarked", "92fordCV", "92fordCVPI2so",
            "92fordCVPI2sup", "92fordCVPIfd", "92fordCVPI2kspst", "92fordCVPIpdu" }), hash = "c7836c3c" },
    { mod = "63beetle", file = "client/63beetle_armor.lua", value = 30, parts = { "EngineDoor" }, scripts = B({ "63beetleBuggy" }),
        adds = B({ "63beetle", "63beetleHP", "63beetleBuggy" }), hash = "d1884b82" },
    { mod = "63Type2Van", file = "client/63type2van_armor.lua", value = 20, parts = TIRES4, item = "Base.63Type2VanTireOffroad2",
        scripts = B({ "63Type2Van", "63Type2VanApocalypse", "63Type2VanHippie", "63Type2VanMilitary" }), hash = "f9a23780" },
    { mod = "87chevySuburban", file = "client/87chevysuburban_armor.lua", value = 53, parts = { "TruckBed" },
        scripts = B({ "87chevySuburban", "87chevySuburbanOP", "87chevySuburbanCUCV", "87chevySuburbanDually" }), hash = "2e34d4f1" },
    { mod = "89defender", file = "client/89defender_armor.lua", value = 15, parts = TIRES4, item = "Base.89defenderMilitaryTire2",
        scripts = B({ "89defenderWolf" }),
        adds = B({ "89defender90", "89defender90utility", "89defender110", "89defender110utility", "89defender130", "89defenderWolf" }),
        hash = "2d31e6ab" },
    { mod = "lockMartM577", file = "client/lockmartm577_armor.lua", value = 59, parts = { "Windshield" },
        scripts = B({ "lockMartM577" }), hash = "c7f41886" },
    { mod = "lockMartM577", file = "client/lockmartm577_armor.lua", value = 18,
        parts = { "DoorFrontLeft", "DoorRearRight", "HeadlightLeft", "HeadlightRight", "HeadlightRearLeft", "HeadlightRearRight" },
        scripts = B({ "lockMartM577" }), hash = "7a116b94" },
    { mod = "lockMartM577", file = "client/lockmartm577_armor.lua", value = 49, parts = { "EngineDoor" },
        scripts = B({ "lockMartM577" }), hash = "994d59de" },
    { mod = "lockMartM577", file = "client/lockmartm577_armor.lua", value = 95, parts = { "GasTank", "TruckBed", "M577Trunk" },
        scripts = B({ "lockMartM577" }), hash = "dd1ddcd8" },
    { mod = "lockMartM577", file = "client/lockmartm577_armor.lua", value = 25, parts = { "Engine" },
        scripts = B({ "lockMartM577" }), hash = "8c3cc92f" },
    { mod = "KI5campers", file = "client/ki5campers_armor.lua", value = 100, parts = { "TireRearLeft", "TireRearRight" },
        scripts = B({ "Trailer87Scamp13", "Trailer87Scamp16", "Trailer61Bambi16", "Trailer54FlyingCloud22", "Trailer61Airflyte",
            "Trailer61Astrodome" }), hash = "3ec251ec" },
}
local RFS_FILE = "client/damn_armor_client.lua" -- damnlib，tireRFSCondition 與唯一的 RFS 呼叫

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- 值的來源：數字＝固定下限；DAMN.Armor["tireRFSCondition"]＝RFS；變數往回找最近的指派，
-- 右邊含 getModData().saveCond＝基準、protection:getCondition() - …＝裝甲件磨損、另一個變數就再往回追
local function classify(lines, at, expr, depth)
    expr = expr:gsub("^%s+", ""):gsub("%s+$", "")
    if expr:match("^%d+$") then return "floor", tonumber(expr) end
    if expr == 'DAMN.Armor["tireRFSCondition"]' then return "rfs" end
    if not expr:match("^[%a_][%w_]*$") or depth > 4 then return "unknown", expr end
    for i = at - 1, math.max(1, at - 80), -1 do
        local rhs = lines[i]:match("%f[%w_]" .. expr .. "%s*=%s*([^=].-)%s*;?%s*$")
        if rhs then
            if rhs:find("getModData().saveCond", 1, true) then return "save" end
            if rhs:match("^protection:getCondition%(%)%s*%-") then return "wear" end
            return classify(lines, i, rhs, depth + 1)
        end
    end
    return "unknown", expr
end

-- 呼叫那行與前 WINDOW 行（零件清單、輪胎型別、車種條件都在這幾行）的雜湊：不看行號，上游在前面增刪無關的行不會 FAIL
local WINDOW = 10
local function windowHash(lines, at)
    local h = 0
    for i = math.max(1, at - WINDOW), at do
        local l = lines[i] .. "\n"
        for k = 1, #l do h = (h * 31 + l:byte(k)) % 4294967296 end
    end
    return string.format("%08x", h)
end

-- 在沙盒裡依序執行上游檔，回傳 DAMN.Armor 與載入失敗的檔；require 由這裡照順序代勞，事件只接受註冊不執行
local function loadArmor(files, rels)
    local noop = function() end
    local env = setmetatable({ require = noop, print = noop, DAMN = { vehiclesManaged = {} },
        Events = setmetatable({}, { __index = function() return { Add = noop, Remove = noop } end }) }, { __index = _G })
    local order, first = {}, { "shared/damn_armor_shared.lua", "client/damn_armor_client.lua" }
    for _, rel in ipairs(first) do order[#order + 1] = rel end
    for _, rel in ipairs(rels) do if rel ~= first[1] and rel ~= first[2] then order[#order + 1] = rel end end
    local failed = {}
    for _, rel in ipairs(order) do
        local f = files[rel]
        local fn, err = load(U.readFile(f.path), "@" .. f.path, "t", env)
        local ok = fn ~= nil
        if ok then ok, err = pcall(fn) end
        if not ok then failed[#failed + 1] = f.id .. " " .. rel .. "：" .. tostring(err) end
    end
    return env.DAMN.Armor or {}, failed
end

-- 送耐久的其他寫法：每個檔「含 setPartCondition 但不是上面掃的呼叫」的行數，含 buffer、指令名的檔與行數（現況；變了就重核）
local OTHER_WAYS = {
    setPartCondition = { ["67gt500 client/67gt500_armor.lua"] = 2, ["82porsche911 client/82porsche911_armor.lua"] = 2,
        ["69fordMustang client/69fordmustang_armor.lua"] = 2,
        ["damnlib client/damn_armor_client.lua"] = 2, ["MinidoracatTeslaFor42 server/minidoracattesla/armor.lua"] = 2,
        ["MinidoracatTeslaFor42 server/minidoracattesla/commands.lua"] = 1 },
    partUpdateBuffer = { ["damnlib client/damn_armor_client.lua"] = 6 },
    updatePartConditions = { ["damnlib client/damn_armor_client.lua"] = 1, ["damnlib server/commands/damn_armor.lua"] = 2,
        ["MinidoracatVehicleManagerFor42 shared/minidoracatvehiclemanager_commandgate.lua"] = 1 },
}
-- damnlib 伺服器處理器（server/ 底下的檔載入後 DAMN.ServerHandlers 的鍵）：新增的處理器可能動到補丁依賴的零件資料
local HANDLERS = "addItemsToPlayerInventory,savePartsCondition,setPartModData,setVehicleData,silentPartInstall,syncPartAnimation,"
    .. "updatePartConditions"

local function countMap(t)
    local keys = {}
    for k, n in pairs(t) do keys[#keys + 1] = k .. "=" .. n end
    table.sort(keys)
    return table.concat(keys, ", ")
end

local function scannedCall(l)
    return l:find("DAMN.Armor:setPartCondition(", 1, true) and not l:match("^%s*%-%-") and not l:match("^%s*function")
        and not l:find("DAMN:log", 1, true)
end

local PREMISE = {} -- 給 suite 比對補丁的表：armor＝正式服登記的車種、rfs＝上游 tireRFSCondition
local function premise()
    local files = U.prodLuaFiles("scripts/ki5trim/prodmods.txt", WORKSHOP)
    -- 本 MOD 的補丁不是上游的送出者（KI5 補的 sendVehicleCommandWrapper 轉送的值由 test_ki5_armor_command_wrapper.lua 核對）
    for rel, f in pairs(files) do if f.id == "MinidoracatServerPatchFor42" then files[rel] = nil end end
    local rels = {}
    for rel, f in pairs(files) do
        if U.luaCode(U.readFile(f.path)):find("DAMN%.Armor") then rels[#rels + 1] = rel end
    end
    table.sort(rels)
    local counts, floors, unknown, total = { save = 0, wear = 0, floor = 0, rfs = 0 }, {}, {}, 0
    local adds, written, rfs = {}, {}, {}
    for _, rel in ipairs(rels) do
        local key = files[rel].id .. " " .. rel
        local lines = {}
        for l in (U.readFile(files[rel].path) .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = l:gsub("\r$", "") end
        adds[key] = {}
        for i, l in ipairs(lines) do
            local s = l:match('^%s*DAMN%.Armor:add%(%s*"([^"]+)"')
            if s then
                adds[key][#adds[key] + 1] = s
                written[#written + 1] = s
            end
            if scannedCall(l) then
                local expr = l:match("DAMN%.Armor:setPartCondition%(%s*[^,]-%s*,%s*(.-)%)%s*;?%s*$")
                total = total + 1
                local kind, v = classify(lines, i, expr or "?", 0)
                counts[kind] = (counts[kind] or 0) + 1
                if kind == "floor" then
                    floors[#floors + 1] = { key = key, rel = rel, line = i, value = v, hash = windowHash(lines, i), lines = lines }
                elseif kind == "rfs" then rfs[#rfs + 1] = key
                elseif kind == "unknown" then unknown[#unknown + 1] = key .. ":" .. i .. " " .. tostring(v) end
            end
        end
    end
    rawPrint(string.format("        掃到 %d 個檔、%d 處：基準 %d、磨損 %d、下限 %d、RFS %d", #rels, total, counts.save, counts.wear,
        counts.floor, counts.rfs))
    check("前提：裝甲程式送的值都是已知來源（基準、磨損、固定下限、RFS）", #unknown == 0)
    for _, u in ipairs(unknown) do rawPrint("        不認得：" .. u) end
    -- 掃所有正式服檔（不只含 DAMN.Armor 的）：別名、直接寫 buffer、直接送指令都會讓這裡的檔或行數變
    local other = { setPartCondition = {}, partUpdateBuffer = {}, updatePartConditions = {} }
    for rel, f in pairs(files) do
        for l in (U.readFile(f.path) .. "\n"):gmatch("([^\n]*)\n") do
            for word, got in pairs(other) do
                if l:find(word, 1, true) and not (word == "setPartCondition" and scannedCall(l)) then
                    local key = f.id .. " " .. rel
                    got[key] = (got[key] or 0) + 1
                end
            end
        end
    end
    for _, word in ipairs({ "setPartCondition", "partUpdateBuffer", "updatePartConditions" }) do
        local got, exp = countMap(other[word]), countMap(OTHER_WAYS[word])
        check("前提：" .. word .. (word == "setPartCondition" and " 的其他寫法" or "") .. " 只在已知的檔、行數不變", got == exp)
        if got ~= exp then rawPrint("        現在：" .. got .. "\n        預期：" .. exp) end
    end

    local armor, failed = loadArmor(files, rels)
    check("前提：含 DAMN.Armor 的 " .. #rels .. " 個檔都載入成功", #failed == 0)
    for _, f in ipairs(failed) do rawPrint("        載入失敗：" .. f) end
    local registered = armor.byVehicleScript or {}
    local late = {}
    for _, s in ipairs(written) do if registered[s] == nil then late[#late + 1] = s end end
    check("前提：檔內寫的 DAMN.Armor:add 載入後都登記了（沒有等事件才登記的）", #late == 0)
    for _, s in ipairs(late) do rawPrint("        載入後沒登記：" .. s) end

    local used, diff, matched = {}, {}, {}
    for _, s in ipairs(floors) do
        local hit
        for k, e in ipairs(EXPECTED) do
            if not hit and not used[k] and e.mod .. " " .. e.file == s.key and e.value == s.value and e.hash == s.hash then hit = k end
        end
        if hit then
            used[hit] = true
            matched[#matched + 1] = { e = EXPECTED[hit], s = s }
        else
            diff[#diff + 1] = string.format("多出或不同：%s:%d = %s，hash %s", s.key, s.line, tostring(s.value), s.hash)
            for i = math.max(1, s.line - WINDOW), s.line do diff[#diff] = diff[#diff] .. "\n          " .. i .. "  " .. s.lines[i] end
        end
    end
    for k, e in ipairs(EXPECTED) do
        if not used[k] then diff[#diff + 1] = "少了：" .. e.mod .. " " .. e.file .. " = " .. e.value .. "，hash " .. e.hash end
    end
    table.sort(diff)
    check("前提：固定下限的位置（呼叫那行與前 " .. WINDOW .. " 行）與數值和 EXPECTED 相同（" .. #EXPECTED .. " 處）", #diff == 0)
    for _, d in ipairs(diff) do rawPrint("        " .. d) end
    local badAdds = {}
    for _, e in ipairs(EXPECTED) do
        local key = e.mod .. " " .. e.file
        local got, exp = table.concat(adds[key] or {}, ","), table.concat(e.adds or e.scripts, ",")
        if got ~= exp then badAdds[#badAdds + 1] = key .. "：" .. got end
    end
    check("前提：這些檔登記的車種和 EXPECTED 相同", #badAdds == 0)
    for _, d in ipairs(badAdds) do rawPrint("        " .. d) end
    -- 下限那一行要落在哪幾台車登記的回呼裡（回呼定義的行範圍），要剛好是 EXPECTED 的 scripts
    local wrong = {}
    for _, m in ipairs(matched) do
        local source, got = "@" .. files[m.s.rel].path, {}
        for script, fn in pairs(registered) do
            local info = type(fn) == "function" and debug.getinfo(fn, "S")
            if info and info.source == source and info.linedefined <= m.s.line and m.s.line <= info.lastlinedefined then
                got[#got + 1] = script
            end
        end
        local exp = { table.unpack(m.e.scripts) }
        table.sort(got)
        table.sort(exp)
        if table.concat(got, ",") ~= table.concat(exp, ",") then
            wrong[#wrong + 1] = m.s.key .. ":" .. m.s.line .. " 在這些車登記的回呼裡：" .. table.concat(got, ",")
        end
    end
    check("前提：每個固定下限只在 EXPECTED 那幾台車登記的回呼裡", #wrong == 0)
    for _, d in ipairs(wrong) do rawPrint("        " .. d) end
    check("前提：RFS 只有 damnlib " .. RFS_FILE .. " 一處", #rfs == 1 and rfs[1] == "damnlib " .. RFS_FILE)
    PREMISE.armor = {}
    for s in pairs(registered) do PREMISE.armor[s] = true end
    PREMISE.rfs = armor.tireRFSCondition
    -- 補丁拒絕 erase：上游客戶端只有註解掉的那一行，改成真的送就要重核
    local live, client = 0, U.readFile(LUA .. "client/DAMN_Client.lua")
    for l in (client .. "\n"):gmatch("([^\n]*)\n") do
        if l:find("erase", 1, true) and not l:match("^%s*%-%-") then live = live + 1 end
    end
    check("前提：上游客戶端不送 erase（DAMN_Client.lua 只有註解掉的那行）", live == 0 and client:find("--erase = true,", 1, true) ~= nil)
    -- damnlib server/ 底下提到 ServerHandlers 的檔在沙盒裡載入，比對處理器清單（事件只接受註冊；分配表那些檔要引擎的全域，不載）
    local noop = function() end
    local env = setmetatable({ require = noop, print = noop, DAMN = {},
        Events = setmetatable({}, { __index = function() return { Add = noop, Remove = noop } end }) }, { __index = _G })
    local serverFiles, bad = {}, {}
    for rel, f in pairs(files) do
        if f.id == "damnlib" and rel:sub(1, 7) == "server/" and U.readFile(f.path):find("ServerHandlers", 1, true) then
            serverFiles[#serverFiles + 1] = rel
        end
    end
    table.sort(serverFiles)
    for _, rel in ipairs(serverFiles) do
        local fn, err = load(U.readFile(files[rel].path), "@" .. files[rel].path, "t", env)
        local ok = fn ~= nil
        if ok then ok, err = pcall(fn) end
        if not ok then bad[#bad + 1] = rel .. "：" .. tostring(err) end
    end
    local names = {}
    for k in pairs(env.DAMN.ServerHandlers or {}) do names[#names + 1] = tostring(k) end
    table.sort(names)
    check("前提：damnlib server/ 的 " .. #serverFiles .. " 個檔都載入成功", #bad == 0)
    for _, b in ipairs(bad) do rawPrint("        載入失敗：" .. b) end
    check("前提：damnlib 的伺服器處理器清單不變", table.concat(names, ",") == HANDLERS)
    if table.concat(names, ",") ~= HANDLERS then rawPrint("        現在：" .. table.concat(names, ",")) end
end

-- ===== 假引擎 =====
local handlers, printed, active, side, now, vehicles, transmits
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
function getVehicleById(id) return vehicles[id] end
function getTimestampMs() return now end
local monoShift = 0 -- 單調時鐘＝系統時鐘＋這個差；測系統時鐘校時：改 now 的同時用 monoShift 抵銷，單調時鐘照實際經過時間走
GameTime = { getServerTimeMills = function() return now + monoShift end }
Vector2f = { new = function() return {} end }
function instanceof(o, class) return type(o) == "table" and o.class == class end

local function newVehicle(id, script, conds, x, y, z)
    local v = { parts = {}, order = {}, class = "BaseVehicle", z = z or 0 }
    v.floor = math.floor(v.z) -- postupdate 寫的格子（getMovingSquare）的樓層；nil＝剛載入還沒 postupdate
    function v:getId() return id end
    function v:getScript() return { getFullName = function() return script end } end
    function v:getPartById(pid) return self.parts[pid] end
    function v:getPartCount() return #self.order end
    function v:getPartByIndex(i) return self.order[i + 1] end
    function v:transmitPartCondition() transmits = transmits + 1 end
    function v:transmitPartModData() end
    function v:getX() return x end
    function v:getY() return y end
    function v:getZ() return self.z end
    function v:getMovingSquare()
        local f = self.floor
        return f ~= nil and { getZ = function() return f end } or nil
    end
    function v:getCurrentSquare() -- 剛載入時是 0 樓那格（VehiclesDB2.java:507-509）
        local f = self.floor or 0
        return { getZ = function() return f end }
    end
    -- 到車身方框（半寬 1 格）四條邊的最近距離平方；引擎在框內也是量到邊（BaseVehicle.java:5005-5031）
    function v:getClosestPointOnExtents(px, py)
        local ax, ay = math.abs(px - x), math.abs(py - y)
        if ax <= 1 and ay <= 1 then
            local d = math.min(1 - ax, 1 - ay)
            return d * d
        end
        local dx, dy = math.max(ax - 1, 0), math.max(ay - 1, 0)
        return dx * dx + dy * dy
    end
    local names = {}
    for pid in pairs(conds) do names[#names + 1] = pid end
    table.sort(names)
    for _, pid in ipairs(names) do
        local part = { cond = conds[pid], modData = {} }
        function part:getId() return pid end
        function part:getCondition() return self.cond end
        function part:setCondition(c)
            assert(type(c) == "number", "setCondition 收到非數字")
            self.cond = math.max(0, math.min(100, math.floor(c)))
        end
        function part:getModData() return self.modData end
        function part:getInventoryItem() return self.item end
        function part:getMechanicSkillInstaller() return 0 end
        function part:doInventoryItemStats() end
        v.parts[pid] = part
        v.order[#v.order + 1] = part
    end
    vehicles[id] = v
    return v
end
local function newPlayer(name, x, y, z)
    local p = { vehicle = nil, x = x or 0, y = y or 0, z = z or 0 }
    function p:getUsername() return name end
    function p:getVehicle() return self.vehicle end
    function p:getX() return self.x end
    function p:getY() return self.y end
    function p:getZ() return self.z end
    return p
end
local function send(p, command, v, args)
    args = args or {}
    args._vehicleId = v and v:getId() or 999
    fire("OnClientCommand", "that_damn_lib", command, p, args)
end
local function update(p, v, conds) send(p, UPDATE, v, { conditions = conds }) end
local function save(p, v, erase) send(p, SAVE, v, { erase = erase }) end
local function cond(v, pid) return v:getPartById(pid):getCondition() end
local function saved(v, pid) return v:getPartById(pid):getModData().saveCond end
local function setItem(v, pid, fullType) v:getPartById(pid).item = { getFullType = function() return fullType end } end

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

-- opts.patch：true＝上游先載入再載補丁（正式服：damnlib 在 Mods= 前面）；opts.mods／side：啟用的 MOD 與哪一側；opts.remove：上游少了哪個處理器
local up
local function reset(opts)
    opts = opts or {}
    handlers, printed, vehicles, transmits, now, monoShift = {}, {}, {}, 0, 1000000, 0
    active = opts.mods or { damnlib = true, MinidoracatServerPatchFor42 = true }
    side = opts.side or "server"
    DAMN, MSP_DamnArmorCommandGuard = nil, nil
    DAMN = {
        log = function() end, logArray = function() end,
        BackCompat = { migrateModData = function() end },
        Parts = { fixPropanePartCondition = function() end },
    }
    for _, f in ipairs(UPSTREAM) do assert(load(SRC[f], "@" .. LUA .. f))() end
    if opts.remove then DAMN.ServerHandlers[opts.remove] = nil end
    up = { update = DAMN.ServerHandlers[UPDATE], save = DAMN.ServerHandlers[SAVE], data = DAMN.ServerHandlers[DATA] }
    if opts.patch then loadPatch() end
    fire("OnInitGlobalModData", true)
end

-- 一組情境：上游原樣與加補丁各跑一次，回傳 { raw = 結果, patched = 結果 }
local function both(fn)
    local out = {}
    for _, mode in ipairs({ "raw", "patched" }) do
        reset({ patch = mode == "patched" })
        out[mode] = fn()
    end
    return out
end

local function suite()
    -- 1. 前提：上游原樣照收（失敗＝上游改了，照 upstream.json damnlib 的 recheck 重核）
    reset()
    local car = newVehicle(1, "Base.87chevySuburban", { Engine = 60, TruckBed = 20 }, 100, 100)
    local p = newPlayer("alice", 130, 100)
    update(p, car, { Engine = 0 })
    check("前提：上游分派仍把 that_damn_lib." .. UPDATE .. " 交給處理器，照收遠處送來的值", cond(car, "Engine") == 0 and transmits == 1)
    save(p, car)
    check("前提：上游 " .. SAVE .. " 用伺服器現值寫 saveCond", saved(car, "TruckBed") == 20)
    save(p, car, true)
    check("前提：上游 erase 清掉 saveCond", saved(car, "TruckBed") == nil)
    check("前提：上游三個處理器都在", type(up.update) == "function" and type(up.save) == "function" and type(up.data) == "function")

    -- 2. 安裝
    reset({ patch = true })
    local g = MSP_DamnArmorCommandGuard
    check("安裝：OnInitGlobalModData 時包上三個處理器、印一行 installed",
        g ~= nil and DAMN.ServerHandlers[UPDATE] == g.wrapper and DAMN.ServerHandlers[SAVE] == g.saveWrapper
        and DAMN.ServerHandlers[DATA] == g.dataWrapper and g.dataOriginal == up.data
        and g.original == up.update and g.saveOriginal == up.save and #printed == 1
        and printedMatching("[MinidoracatServerPatchFor42][damnlib] armor command guard installed") == 1)
    fire("OnInitGlobalModData", false)
    check("安裝：再觸發一次不重包", DAMN.ServerHandlers[UPDATE] == g.wrapper and MSP_DamnArmorCommandGuard == g and #printed == 1)
    DAMN.ServerHandlers[DATA] = up.data
    fire("OnInitGlobalModData", false)
    check("安裝：上游 reload 換回 " .. DATA .. " 時重包、原函式不變成自己的包裝",
        MSP_DamnArmorCommandGuard.dataOriginal == up.data and DAMN.ServerHandlers[DATA] == MSP_DamnArmorCommandGuard.dataWrapper)
    DAMN.ServerHandlers[UPDATE] = up.update
    fire("OnInitGlobalModData", false)
    check("安裝：上游 reload 換回一邊時重包、原函式不變成自己的包裝", MSP_DamnArmorCommandGuard.original == up.update
        and MSP_DamnArmorCommandGuard.saveOriginal == up.save and DAMN.ServerHandlers[SAVE] == MSP_DamnArmorCommandGuard.saveWrapper
        and MSP_DamnArmorCommandGuard.dataOriginal == up.data and DAMN.ServerHandlers[DATA] == MSP_DamnArmorCommandGuard.dataWrapper)
    for _, missing in ipairs({ UPDATE, SAVE }) do
        reset({ patch = true, remove = missing })
        local m = MSP_DamnArmorCommandGuard
        check("安裝：上游少了 " .. missing .. " 時印 NOT installed、另一個不包、" .. DATA .. " 照包",
            m ~= nil and m.wrapper == nil and m.dataOriginal == up.data and DAMN.ServerHandlers[DATA] == m.dataWrapper
            and printedMatching("armor command guard NOT installed") == 1 and printedMatching("still refused") == 1
            and printedMatching("armor command guard installed") == 0
            and DAMN.ServerHandlers[missing == UPDATE and SAVE or UPDATE] == (missing == UPDATE and up.save or up.update))
        fire("OnInitGlobalModData", false)
        check("安裝：少了 " .. missing .. " 時再觸發一次不重包", #printed == 1 and DAMN.ServerHandlers[DATA] == m.dataWrapper)
        local car = newVehicle(1, "Base.87chevySuburban", { GasTank = 20 }, 100, 100)
        car.parts.GasTank.modData.saveCond = 20
        send(newPlayer("alice", 100, 100), DATA, car, { part = "GasTank", data = { saveCond = 100 } })
        check("安裝：少了 " .. missing .. " 時 " .. DATA .. " 照樣不寫零件資料", saved(car, "GasTank") == 20)
    end
    -- 裝好後少一邊、之後又補回：表上還掛著的舊包裝認得出來，不包第二層
    for _, missing in ipairs({ UPDATE, SAVE }) do
        reset({ patch = true })
        DAMN.ServerHandlers[missing] = nil
        fire("OnInitGlobalModData", false)
        DAMN.ServerHandlers[missing] = missing == UPDATE and up.update or up.save
        fire("OnInitGlobalModData", false)
        local m = MSP_DamnArmorCommandGuard
        check("安裝：裝好後少了 " .. missing .. " 又補回時只包一層、原函式是上游的", m.armorOn and m.original == up.update
            and m.saveOriginal == up.save and DAMN.ServerHandlers[UPDATE] == m.wrapper and DAMN.ServerHandlers[SAVE] == m.saveWrapper
            and DAMN.ServerHandlers[DATA] == m.dataWrapper and m.dataOriginal == up.data
            and printedMatching("armor command guard installed") == 2)
    end
    reset({ patch = true, remove = DATA })
    check("安裝：上游少了 " .. DATA .. " 時另外兩個照包、不補一個", MSP_DamnArmorCommandGuard ~= nil
        and DAMN.ServerHandlers[UPDATE] == MSP_DamnArmorCommandGuard.wrapper and DAMN.ServerHandlers[DATA] == nil
        and MSP_DamnArmorCommandGuard.dataWrapper == nil and printedMatching("armor command guard installed") == 1)
    fire("OnInitGlobalModData", false)
    check("安裝：少了 " .. DATA .. " 時再觸發一次不重包", #printed == 1)
    -- 三個都不在：第一次就不在、或裝好後上游 reload 全拿掉，都只印一次 NOT installed（再觸發不重印）
    for _, fresh in ipairs({ true, false }) do
        reset({ patch = true })
        for _, name in ipairs({ UPDATE, SAVE, DATA }) do DAMN.ServerHandlers[name] = nil end
        if fresh then MSP_DamnArmorCommandGuard = nil end
        printed = {}
        fire("OnInitGlobalModData", false)
        fire("OnInitGlobalModData", false)
        check("安裝：三個都不在（" .. (fresh and "第一次" or "裝好後拿掉") .. "）只印一次 NOT installed",
            printedMatching("armor command guard NOT installed") == 1 and #printed == 1)
    end
    reset({ patch = true, mods = { MinidoracatServerPatchFor42 = true } })
    check("軟依賴：damnlib 沒啟用時不註冊事件、不印 log", count("OnInitGlobalModData") == 0 and #printed == 0
        and DAMN.ServerHandlers[UPDATE] == up.update)
    reset({ patch = true, mods = { ["\\damnlib"] = true } })
    check("軟依賴：認得 \\damnlib 寫法", MSP_DamnArmorCommandGuard ~= nil)
    reset({ patch = true, side = "client" })
    check("只在伺服器：MP 客戶端不包", MSP_DamnArmorCommandGuard == nil and count("OnInitGlobalModData") == 0)
    reset({ patch = true, side = "sp" })
    check("只在伺服器：單機不包", MSP_DamnArmorCommandGuard == nil and count("OnInitGlobalModData") == 0)

    -- 3. 在車上：補回基準照收、超過上限只丟那一項
    local r = both(function()
        local v = newVehicle(1, "Base.87chevySuburban", { WindowFrontLeft = 20, GasTank = 30, DAMNFrontLeftArmor = 100 }, 100, 100)
        v.parts.WindowFrontLeft.modData.saveCond = 90
        v.parts.GasTank.modData.saveCond = 70
        local a = newPlayer("alice", 100, 100)
        a.vehicle = v
        update(a, v, { WindowFrontLeft = 90, GasTank = 100, DAMNFrontLeftArmor = 98 })
        return { w = cond(v, "WindowFrontLeft"), gas = cond(v, "GasTank"), armor = cond(v, "DAMNFrontLeftArmor"), log = #printed }
    end)
    check("差分 在車上：上游照收超過基準的值（GasTank 30 → 100）", r.raw.gas == 100 and r.raw.w == 90)
    check("差分 在車上：補丁補回基準照收、磨損照收、超過上限的那一項丟掉", r.patched.w == 90 and r.patched.armor == 98
        and r.patched.gas == 30)
    check("差分 在車上：丟掉時印一行（第 1 次）", r.patched.log == 2)

    reset({ patch = true })
    local v = newVehicle(1, "Base.87chevySuburban", { GasTank = 30 }, 100, 100)
    v.parts.GasTank.modData.saveCond = 70
    local a = newPlayer("alice", 100, 100)
    a.vehicle = v
    update(a, v, { GasTank = 70 })
    check("上限：剛好等於基準照收", cond(v, "GasTank") == 70)
    update(a, v, { GasTank = "abc", Nope = 5, [1] = 50 })
    check("非數字、找不到的零件、數字鍵丟掉，不丟錯誤", cond(v, "GasTank") == 70)
    update(a, v, { GasTank = 0 / 0 })
    check("NaN 丟掉", cond(v, "GasTank") == 70)
    update(a, v, { GasTank = 10 })
    check("不高於現值的照收", cond(v, "GasTank") == 10)
    send(a, UPDATE, v, { conditions = "x" })
    check("conditions 不是表時不丟錯誤", cond(v, "GasTank") == 10)

    -- 4. 不在場
    r = both(function()
        local own = newVehicle(1, "Base.87chevySuburban", { Engine = 60 }, 100, 100)
        local victim = newVehicle(2, "Base.63beetle", { Engine = 60 }, 125, 100)
        local b = newPlayer("bob", 100, 100)
        b.vehicle = own
        update(b, victim, { Engine = 0 })
        local far = newPlayer("carol", 140, 100)
        update(far, victim, { Engine = 1 })
        return { e = cond(victim, "Engine"), own = cond(own, "Engine"), log = printedMatching("not in or next to Base.63beetle") }
    end)
    check("差分 遠處：上游照收", r.raw.e == 1)
    check("差分 遠處：補丁整筆拒絕、印 log", r.patched.e == 60 and r.patched.log == 2)

    reset({ patch = true })
    v = newVehicle(1, "Base.87chevySuburban", { Engine = 60 }, 100, 100)
    local other = newVehicle(2, "Base.CarNormal", { Engine = 60 }, 102, 100)
    local c = newPlayer("carol", 101.5, 100)
    update(c, v, { Engine = 50 })
    check("下車在車旁（沒坐車、車身 3 格內）照收", cond(v, "Engine") == 50)
    c.x = 103.5
    update(c, v, { Engine = 40 })
    check("車身 3 格內的邊界（距離 2.5）照收", cond(v, "Engine") == 40)
    c.x = 102.5
    c.vehicle = other
    update(c, v, { Engine = 30 })
    check("坐在旁邊另一台車上：拒絕", cond(v, "Engine") == 40)
    c.vehicle, c.x = nil, 105
    update(c, v, { Engine = 30 })
    check("離車身超過 3 格：拒絕", cond(v, "Engine") == 40)
    c.x, c.z = 101.5, 1
    update(c, v, { Engine = 30 })
    check("不同樓層：拒絕", cond(v, "Engine") == 40)
    c.z = 0.5
    update(c, v, { Engine = 30 })
    check("同一樓層（z 取整）照收", cond(v, "Engine") == 30)
    -- 車的 getZ() 可能是物理高度（公尺），樓層看 postupdate 寫的格子；剛載入還沒有這格時用 getZ()（載入的樓層）
    local floorCases = {
        { 1, 2.55, 1, true }, { 2, 5.05, 2, true }, { 1, 2.55, 2, false }, { 1, 2.55, 0, false },
        { 0, 0.4, 0, true }, { 0, 0.4, 1, false }, { -1, -2.35, -1, true }, { -1, -2.35, 0, false },
        { nil, 1, 1, true }, { nil, 1, 0, false }, { nil, -1, -1, true }, { nil, 0.2, 0, true },
        { 2, 5, 2, true }, { 13, 31, 13, true },
    }
    for i, fc in ipairs(floorCases) do
        v.floor, v.z, c.z = fc[1], fc[2], fc[3]
        local want = 30 - i
        update(c, v, { Engine = want })
        local got = cond(v, "Engine")
        check(string.format("樓層看所在格子：格子 %s、getZ %s、玩家 z %s %s", tostring(fc[1]), fc[2], fc[3], fc[4] and "照收" or "拒絕"),
            fc[4] and got == want or not fc[4] and got ~= want)
        v.parts.Engine.cond = 30 - i
    end
    v.floor, v.z, c.z = 0, 0, 0

    -- 5. 重新上車：伺服器先存新基準，客戶端用舊基準補回
    r = both(function()
        local w = newVehicle(1, "Base.87chevySuburban", { WindowFrontLeft = 20 }, 100, 100)
        w.parts.WindowFrontLeft.modData.saveCond = 90
        local d = newPlayer("dave", 100, 100)
        d.vehicle = w
        save(d, w)
        update(d, w, { WindowFrontLeft = 90 })
        local first = cond(w, "WindowFrontLeft")
        w.parts.WindowFrontLeft.cond = 20
        now = now + 10000
        update(d, w, { WindowFrontLeft = 90 })
        local edge = cond(w, "WindowFrontLeft")
        w.parts.WindowFrontLeft.cond = 20
        now = now + 1
        update(d, w, { WindowFrontLeft = 90 })
        return { first = first, edge = edge, late = cond(w, "WindowFrontLeft"), saved = saved(w, "WindowFrontLeft") }
    end)
    check("差分 重新上車：上游照收舊基準", r.raw.first == 90 and r.raw.late == 90)
    check("差分 重新上車：補丁在 10 秒內照收存基準前的舊值（含 10 秒整）", r.patched.first == 90 and r.patched.edge == 90
        and r.patched.saved == 20)
    check("差分 重新上車：超過 10 秒拒絕", r.patched.late == 20)

    reset({ patch = true })
    v = newVehicle(1, "Base.87chevySuburban", { WindowFrontLeft = 20, GasTank = 30 }, 100, 100)
    v.parts.WindowFrontLeft.modData.saveCond = 90
    a = newPlayer("alice", 100, 100)
    a.vehicle = v
    save(a, v)
    now = now + 5000
    v.parts.GasTank.modData.saveCond = 80
    save(a, v)
    now = now + 6000
    update(a, v, { WindowFrontLeft = 90, GasTank = 80 })
    check("重新上車：每個零件各自從記下時算 10 秒，之後的記錄不替沒再看到的零件續期",
        cond(v, "WindowFrontLeft") == 20 and cond(v, "GasTank") == 80)

    reset({ patch = true })
    v = newVehicle(1, "Base.87chevySuburban", { WindowFrontLeft = 20 }, 100, 100)
    v.parts.WindowFrontLeft.modData.saveCond = 90
    a = newPlayer("alice", 100, 100)
    a.vehicle = v
    save(a, v)
    now = now + 3000
    v.parts.WindowFrontLeft.cond = 10
    save(a, v)
    now = now + 3000
    update(a, v, { WindowFrontLeft = 90 })
    check("重新上車：較低的舊值不蓋掉還沒過期的較高舊值", cond(v, "WindowFrontLeft") == 90)
    save(a, v)
    v.parts.WindowFrontLeft.cond = 40
    now = now + 3000
    save(a, v)
    now = now + 6000
    update(a, v, { WindowFrontLeft = 90 })
    check("重新上車：同一個較高的舊值再看到一次就重新計時", cond(v, "WindowFrontLeft") == 90)
    save(a, v)
    now = now + 7000
    v.parts.WindowFrontLeft.cond = 20
    v.parts.WindowFrontLeft.modData.saveCond = 50
    save(a, v)
    now = now + 1000
    update(a, v, { WindowFrontLeft = 50 })
    check("重新上車：零件的舊值過期後記新的（即使比過期的低）", cond(v, "WindowFrontLeft") == 50)

    reset({ patch = true })
    v = newVehicle(1, "Base.87chevySuburban", { WindowFrontLeft = 60 }, 100, 100)
    v.parts.WindowFrontLeft.modData.saveCond = 90
    a = newPlayer("alice", 100, 100)
    a.vehicle = v
    save(a, v)
    now = now + 9800
    v.parts.WindowFrontLeft.cond = 40
    save(a, v)
    now = now + 400
    update(a, v, { WindowFrontLeft = 60 })
    local mid = cond(v, "WindowFrontLeft")
    v.parts.WindowFrontLeft.cond = 40
    update(a, v, { WindowFrontLeft = 90 })
    check("重新上車：兩次存基準重疊時各自到期（較高的過期後，較低、還沒過期的照收，較高的不被續期）",
        mid == 60 and cond(v, "WindowFrontLeft") == 40)

    reset({ patch = true })
    v = newVehicle(1, "Base.87chevySuburban", { WindowFrontLeft = 20 }, 100, 100)
    v.parts.WindowFrontLeft.modData.saveCond = 90
    local other2 = newVehicle(2, "Base.87chevySuburban", { WindowFrontLeft = 20 }, 100, 104)
    a = newPlayer("alice", 100, 100)
    a.vehicle = v
    save(a, v)
    local had = MSP_DamnArmorCommandGuard.recent[v] ~= nil
    a.vehicle = other2
    update(a, other2, { WindowFrontLeft = 90 })
    check("重新上車：舊值只算那台車", had and cond(other2, "WindowFrontLeft") == 20)
    local twin = newVehicle(1, "Base.87chevySuburban", { WindowFrontLeft = 20 }, 100, 100)
    a.vehicle = twin
    update(a, twin, { WindowFrontLeft = 90 })
    check("重新上車：同一個 id 換成另一台車（網路 id 重用）不沿用舊值", cond(twin, "WindowFrontLeft") == 20)
    now = now + 11000
    a.vehicle = other2
    save(a, other2)
    check("重新上車：過期的車在下一次記錄時清掉", MSP_DamnArmorCommandGuard.recent[v] == nil
        and MSP_DamnArmorCommandGuard.recent[other2] ~= nil)

    -- 舊基準的 10 秒照單調時鐘算：系統時鐘被校時不影響
    reset({ patch = true })
    v = newVehicle(1, "Base.87chevySuburban", { WindowFrontLeft = 20 }, 100, 100)
    v.parts.WindowFrontLeft.modData.saveCond = 90
    a = newPlayer("alice", 100, 100)
    a.vehicle = v
    monoShift = 50000
    save(a, v)
    now = now + 5000
    update(a, v, { WindowFrontLeft = 90 })
    check("重新上車：單調時鐘和系統時鐘差很多時，5 秒內照收", cond(v, "WindowFrontLeft") == 90)
    v.parts.WindowFrontLeft.cond = 20
    save(a, v)
    now, monoShift = now - 20000, monoShift + 31000
    update(a, v, { WindowFrontLeft = 90 })
    check("重新上車：系統時鐘往回調 20 秒、實際已過 16 秒，拒絕", cond(v, "WindowFrontLeft") == 20)

    -- 6. 固定下限與 RFS
    r = both(function()
        local s = newVehicle(1, "Base.87chevySuburban", { TruckBed = 20, GasTank = 10 }, 100, 100)
        s.parts.TruckBed.modData.saveCond = 10
        local e = newPlayer("erin", 100, 100)
        e.vehicle = s
        update(e, s, { TruckBed = 53 })
        local floorOk = cond(s, "TruckBed")
        s.parts.TruckBed.cond = 20
        update(e, s, { TruckBed = 54, GasTank = 53 })
        return { floor = floorOk, over = cond(s, "TruckBed"), gas = cond(s, "GasTank") }
    end)
    check("差分 下限：Suburban TruckBed 20 → 53 照收", r.raw.floor == 53 and r.patched.floor == 53)
    check("差分 下限：超過下限或別的零件拉到 53 拒絕", r.raw.over == 54 and r.raw.gas == 53 and r.patched.over == 20
        and r.patched.gas == 10)
    reset({ patch = true })
    local rfs = newVehicle(1, "Base.63beetle", { TireFrontLeft = 5, RFsystem = 100, Engine = 5 }, 100, 100)
    local plain = newVehicle(2, "Base.63beetleHP", { TireFrontLeft = 5 }, 100, 104)
    a = newPlayer("alice", 100, 100)
    a.vehicle = rfs
    update(a, rfs, { TireFrontLeft = 25, Engine = 25 })
    check("RFS：車上有 RFsystem，輪胎補到 25 照收、引擎不算", cond(rfs, "TireFrontLeft") == 25 and cond(rfs, "Engine") == 5)
    update(a, rfs, { TireFrontLeft = 26 })
    check("RFS：超過 25 拒絕", cond(rfs, "TireFrontLeft") == 25)
    a.vehicle = plain
    update(a, plain, { TireFrontLeft = 25 })
    check("RFS：沒有 RFsystem 拒絕", cond(plain, "TireFrontLeft") == 5)

    reset({ patch = true })
    local gtr = newVehicle(1, "Base.92nissanGTR", { TireFrontLeft = 5, TireFrontRight = 5, TireRearLeft = 5 }, 100, 100)
    setItem(gtr, "TireFrontLeft", "Base.R32TireA")
    setItem(gtr, "TireFrontRight", "Base.R32Tire1")
    a = newPlayer("alice", 100, 100)
    a.vehicle = gtr
    update(a, gtr, { TireFrontLeft = 25, TireFrontRight = 25, TireRearLeft = 25 })
    check("輪胎下限：裝著上游指定的輪胎才算（指定的照收；別的輪胎、沒裝輪胎都拒絕）", cond(gtr, "TireFrontLeft") == 25
        and cond(gtr, "TireFrontRight") == 5 and cond(gtr, "TireRearLeft") == 5)
    local g6 = MSP_DamnArmorCommandGuard
    local want, got = {}, {}
    for _, e in ipairs(EXPECTED) do
        for _, s in ipairs(e.scripts) do
            want[s] = want[s] or {}
            for _, pid in ipairs(e.parts) do want[s][pid] = e.value .. " " .. (e.item or "") end
        end
    end
    for s, parts in pairs(g6.FLOOR) do
        got[s] = {}
        for pid, val in pairs(parts) do got[s][pid] = type(val) == "table" and (val[1] .. " " .. val[2]) or (val .. " ") end
    end
    local function flat(t)
        local out = {}
        for s, parts in pairs(t) do for pid, val in pairs(parts) do out[#out + 1] = s .. "/" .. pid .. "=" .. val end end
        table.sort(out)
        return table.concat(out, "\n")
    end
    check("FLOOR 表剛好是 EXPECTED（車種、零件、下限、輪胎型別）", flat(want) == flat(got))
    local armorList, prodList = {}, {}
    for s in pairs(g6.ARMOR) do armorList[#armorList + 1] = s end
    for s in pairs(PREMISE.armor) do prodList[#prodList + 1] = s end
    table.sort(armorList)
    table.sort(prodList)
    check("ARMOR 表剛好是正式服 MOD 登記的車種（" .. #prodList .. " 種）", table.concat(armorList, ",") == table.concat(prodList, ","))
    check("RFS_COND 等於上游 tireRFSCondition（" .. tostring(PREMISE.rfs) .. "）", g6.RFS_COND == PREMISE.rfs)

    for _, script in ipairs({ "Base.69fordMustangBoss302", "Base.69fordMustangBoss429", "Base.69fordMustangMach1",
        "Base.69fordMustangEV6", "Base.69fordMustangTBC", "Base.69fordMustangUBC", "Base.83amgeneralM923" }) do
        reset({ patch = true })
        local car = newVehicle(1, script, { EngineDoor = 83 }, 100, 100)
        local driver = newPlayer("driver", 100, 100)
        driver.vehicle = car
        save(driver, car)
        car.parts.EngineDoor:setCondition(36)
        update(driver, car, { EngineDoor = 84 })
        check(script .. "：上車存 83，拒絕超額補到 84", saved(car, "EngineDoor") == 83 and cond(car, "EngineDoor") == 36)
        update(driver, car, { EngineDoor = 83 })
        check(script .. "：允許補回上車值", cond(car, "EngineDoor") == 83)
    end

    r = both(function()
        local car = newVehicle(1, "Base.CarNormal", { GasTank = 30 }, 100, 100)
        car.parts.GasTank.modData.saveCond = 70
        local h = newPlayer("hank", 100, 100)
        h.vehicle = car
        update(h, car, { GasTank = 70 })
        save(h, car)
        return { gas = cond(car, "GasTank"), saved = saved(car, "GasTank"),
            rejected = MSP_DamnArmorCommandGuard and MSP_DamnArmorCommandGuard.rejected.hank,
            log = printedMatching("no armor code for Base.CarNormal") }
    end)
    check("差分 沒有裝甲程式的車：上游照收", r.raw.gas == 70 and r.raw.saved == 70)
    check("差分 沒有裝甲程式的車：補丁兩個指令都拒絕、印 log", r.patched.gas == 30 and r.patched.saved == 70
        and r.patched.rejected == 2 and r.patched.log == 1)

    -- 7. savePartsCondition
    r = both(function()
        local s = newVehicle(1, "Base.87chevySuburban", { TruckBed = 40 }, 100, 100)
        s.parts.TruckBed.modData.saveCond = 80
        local e = newPlayer("erin", 100, 100)
        e.vehicle = s
        save(e, s, true)
        local afterErase = saved(s, "TruckBed")
        local far = newPlayer("frank", 140, 100)
        save(far, s)
        return { erase = afterErase, far = saved(s, "TruckBed") }
    end)
    check("差分 erase：上游清掉基準、補丁拒絕", r.raw.erase == nil and r.patched.erase == 80)
    check("差分 save 遠處：上游改寫、補丁拒絕", r.raw.far == 40 and r.patched.far == 80)

    -- 8. 車不存在（含 Vehicle Manager 拒絕後 _vehicleId＝-1）：原樣交給上游，不算拒絕
    reset({ patch = true })
    a = newPlayer("alice", 100, 100)
    update(a, nil, { Engine = 0 })
    save(a, nil)
    check("車不存在：交給上游、不丟錯誤、不印拒絕", #printed == 1 and next(MSP_DamnArmorCommandGuard.rejected) == nil)
    fire("OnClientCommand", "that_damn_lib", UPDATE, a, { _vehicleId = 999, _vehicle = 1, conditions = { Engine = 0 } })
    fire("OnClientCommand", "that_damn_lib", SAVE, a, { _vehicleId = 999, _vehicle = {} })
    fire("OnClientCommand", "that_damn_lib", UPDATE, a, { _vehicleId = 999, _vehicle = false, conditions = { Engine = 0 } })
    check("偽造 _vehicle（不是車，含 false）：兩個指令都拒絕、不丟錯誤", MSP_DamnArmorCommandGuard.rejected.alice == 3
        and printedMatching("alice: not a vehicle (1 total)") == 1)

    -- 9. setPartModData：沒有合法的送出者，帶 data 的整筆拒絕
    r = both(function()
        local car = newVehicle(1, "Base.87chevySuburban", { GasTank = 20 }, 100, 100)
        car.parts.GasTank.modData.saveCond = 20
        local al = newPlayer("alice", 100, 100)
        al.vehicle = car
        send(al, DATA, car, { part = "GasTank", data = { saveCond = 100, other = 7 } })
        local s, o = saved(car, "GasTank"), car.parts.GasTank.modData.other
        update(al, car, { GasTank = 100 })
        return { s = s, o = o, gas = cond(car, "GasTank"), log = printedMatching("setPartModData from alice: refused (1 total)") }
    end)
    check("差分 " .. DATA .. "：上游照寫 saveCond 與其他欄位，之後的升高照收", r.raw.s == 100 and r.raw.o == 7 and r.raw.gas == 100)
    check("差分 " .. DATA .. "：補丁整筆不寫、印一行，之後的升高仍擋", r.patched.s == 20 and r.patched.o == nil
        and r.patched.gas == 20 and r.patched.log == 1)
    -- 只帶 vehicle id、沒有 _vehicleId：上游走第二條路徑寫入（DAMN_Data.lua:46）
    r = both(function()
        local car = newVehicle(1, "Base.87chevySuburban", { GasTank = 20 }, 100, 100)
        fire("OnClientCommand", "that_damn_lib", DATA, newPlayer("alice", 300, 300), { vehicle = 1, part = "GasTank", data = { other = 3 } })
        return { o = car.parts.GasTank.modData.other, n = MSP_DamnArmorCommandGuard and MSP_DamnArmorCommandGuard.rejected.alice }
    end)
    check("差分 " .. DATA .. "：只帶 vehicle id 時上游照寫、補丁拒絕", r.raw.o == 3 and r.patched.o == nil and r.patched.n == 1)
    reset({ patch = true })
    v = newVehicle(1, "Base.87chevySuburban", { GasTank = 20 }, 100, 100)
    a = newPlayer("alice", 100, 100)
    send(a, DATA, v, { part = "GasTank" })
    fire("OnClientCommand", "that_damn_lib", DATA, a, { _vehicleId = -1, vehicle = -1 })
    check(DATA .. "：沒帶 data（含被清成 -1 的請求）不算拒絕、不丟錯誤", next(MSP_DamnArmorCommandGuard.rejected) == nil)

    -- 10. log 節流：每個玩家第 1、10、100…次
    reset({ patch = true })
    v = newVehicle(1, "Base.63beetle", { Engine = 60 }, 100, 100)
    local z = newPlayer("zed", 200, 100)
    local lines = {}
    for i = 1, 100 do
        update(z, v, { Engine = 0 })
        lines[i] = #printed - 1
    end
    check("節流：第 1、9、10、99、100 次後 log 為 1、1、2、2、3 行", lines[1] == 1 and lines[9] == 1 and lines[10] == 2
        and lines[99] == 2 and lines[100] == 3 and printedMatching("zed: not in or next to Base.63beetle (100 total)") == 1)
    local y = newPlayer("yan", 200, 100)
    update(y, v, { Engine = 0 })
    check("節流：各玩家分開算", printedMatching("yan: not in or next to Base.63beetle (1 total)") == 1 and cond(v, "Engine") == 60)
end

rawPrint("== damnlib 裝甲同步指令驗證（上游 " .. VERSION .. "）")
premise()
suite()

if arg and arg[1] == "--mutants" then
    local mutants = {
        { "不檢查在場", "        if not related(player, v) then", "        if false then" },
        { "坐在別台車上也算在場", "if pv ~= nil then return pv == v end", "if pv == v then return true end" },
        { "不比樓層", "    if math.floor(player:getZ()) ~= z then return false end\n", "" },
        { "樓層看 getZ", "local z = sq ~= nil and sq:getZ() or math.floor(v:getZ())", "local z = math.floor(v:getZ())" },
        { "整數 getZ 當樓層", "local z = sq ~= nil and sq:getZ() or math.floor(v:getZ())",
            "local z = v:getZ() == math.floor(v:getZ()) and v:getZ() or sq ~= nil and sq:getZ() or math.floor(v:getZ())" },
        { "看 getCurrentSquare", "local sq = v:getMovingSquare()", "local sq = v:getCurrentSquare()" },
        { "沒有格子時當成同層", "sq:getZ() or math.floor(v:getZ())", "sq:getZ() or math.floor(player:getZ())" },
        { "舊基準上限用系統時鐘", "local now = GameTime.getServerTimeMills() -- 單調時鐘", "local now = getTimestampMs() -- 單調時鐘" },
        { "記舊基準用系統時鐘", "        local now = GameTime.getServerTimeMills()\n        local stale", "        local now = getTimestampMs()\n        local stale" },
        { "車旁距離沒有平方", "<= NEAR * NEAR", "<= NEAR" },
        { "不檢查是不是車", "        if not instanceof(v, \"BaseVehicle\") then", "        if false then" },
        { "不檢查車種", "        if not ARMOR[script] then", "        if false then" },
        { "ARMOR 少一台車", "87chevySuburbanOP 87chevySuburbanCUCV", "87chevySuburbanOP" },
        { "上限不含舊基準", "            if now - e.t <= RECENT_MS then c = math.max(c, e.c) end\n", "" },
        { "舊基準不過期", "if now - e.t <= RECENT_MS then c = math.max(c, e.c) end", "c = math.max(c, e.c)" },
        { "不記新的舊值", "                keep[#keep + 1] = { c = old, t = now }\n", "" },
        { "有較高的舊值就不記新的", "keep[#keep + 1] = { c = old, t = now }", "if #keep == 0 then keep[#keep + 1] = { c = old, t = now } end" },
        { "較低的舊值蓋掉較高的", "if now - e.t <= RECENT_MS and e.c > old then keep[#keep + 1] = e end", "" },
        { "留下的較高舊值被續期", "and e.c > old then keep[#keep + 1] = e end", "and e.c > old then keep[#keep + 1] = { c = e.c, t = now } end" },
        { "false 當成車不存在", 'if type(args) ~= "table" or args._vehicle == nil then return nil end',
            'if type(args) ~= "table" or not args._vehicle then return nil end' },
        { "不清過期的車", "for _, k in ipairs(stale) do recent[k] = nil end", "" },
        { "上限不含 FLOOR", "if f then c = math.max(c, f) end", "" },
        { "輪胎下限不看型別", "f = item ~= nil and item:getFullType() == f[2] and f[1] or nil", "f = f[1]" },
        { "輪胎型別抄錯", 'tires(25, "Base.R32TireA")', 'tires(25, "Base.R32Tire0")' },
        { "上限不含 RFS", "if TIRES[id] and v:getPartById(\"RFsystem\") ~= nil then c = math.max(c, RFS_COND) end", "" },
        { "RFS 不看 RFsystem", "if TIRES[id] and v:getPartById(\"RFsystem\") ~= nil then", "if TIRES[id] then" },
        { "RFS_COND 抄錯", "local RFS_COND = 25", "local RFS_COND = 26" },
        { "erase 放行", "        if args.erase then\n            reject(player, SAVE, \"erase \" .. script)\n            return\n        end\n", "" },
        { "超過上限仍照收", "                    if n <= c then", "                    if true then" },
        { "車不存在算拒絕", "        if v == nil then return original(player, args) end",
            "        if v == nil then reject(player, UPDATE, \"none\") return original(player, args) end" },
        { "不擋重包", "    if MSP_DamnArmorCommandGuard ~= nil and dataDone and (armorOk and update == prev.wrapper and save == prev.saveWrapper\n"
            .. "        or not armorOk and not prev.armorOn) then return end\n", "" },
        { "reload 後包到自己的包裝", "    local saveOriginal = save == prev.saveWrapper and prev.saveOriginal or save", "    local saveOriginal = save" },
        { "少一個處理器仍裝", 'local armorOk = type(update) == "function" and type(save) == "function"',
            'local armorOk = type(update) == "function"' },
        { "log 不節流", "if isPowerOfTen(n) then", "if true then" },
        { "次數不分玩家", "rejected[name] or 0) + 1\n        rejected[name] = n", "rejected.all or 0) + 1\n        rejected.all = n" },
        { "單機也裝", "if not isServer() then return end", "if isClient() then return end" },
        { "不檢查上游啟用", 'if not (mods:contains("damnlib") or mods:contains("\\\\damnlib")) then return end', "" },
        { "FLOOR 少一台車", '"87chevySuburbanCUCV", ', "" },
        { "FLOOR 下限抄錯", "{ TruckBed = 53 }", "{ TruckBed = 54 }" },
        { DATA .. " 仍交給上游", 'reject(player, DATA, "refused") end', 'reject(player, DATA, "refused") end return dataOriginal(player, args)' },
        { DATA .. " 只擋 saveCond", "args.data ~= nil then", "args.data ~= nil and args.data.saveCond ~= nil then" },
        { DATA .. " 沒有 data 也算拒絕", "args.data ~= nil then", "true then" },
        { DATA .. " 不包", "    if dataOriginal then handlers[DATA] = dataWrapper end", "" },
        { DATA .. " 重包到自己的包裝", "(data == prev.dataWrapper and prev.dataOriginal or data)", "data" },
        { "只換 " .. DATA .. " 時不重包", 'local dataDone = type(data) ~= "function" or data == prev.dataWrapper', "local dataDone = true" },
        { "少了 " .. DATA .. " 就整個不裝", 'local armorOk = type(update) == "function" and type(save) == "function"',
            'local armorOk = type(update) == "function" and type(save) == "function" and type(data) == "function"' },
        { "少一邊時 " .. DATA .. " 也不包", "    if dataOriginal then handlers[DATA] = dataWrapper end\n    if not armorOk then",
            "    if not armorOk then return end\n    if dataOriginal then handlers[DATA] = dataWrapper end\n    if not armorOk then" },
        { "少一邊時丟掉舊包裝", "wrapper = armorOk and wrapper or prev.wrapper, saveWrapper = armorOk and saveWrapper or prev.saveWrapper,",
            "wrapper = armorOk and wrapper or nil, saveWrapper = armorOk and saveWrapper or nil," },
        { "少一邊時丟掉原函式", "original = armorOk and original or prev.original, saveOriginal = armorOk and saveOriginal or prev.saveOriginal,",
            "original = armorOk and original or nil, saveOriginal = armorOk and saveOriginal or nil," },
        { "全都不在時不記狀態", '            .. " missing; re-check upstream.json recheck notes" .. (dataOriginal and "; " .. DATA .. " still refused" or ""))\n    else',
            '            .. " missing; re-check upstream.json recheck notes" .. (dataOriginal and "; " .. DATA .. " still refused" or ""))\n        if not dataOriginal then return end\n    else' },
    }
    rawPrint("== 突變")
    local survived = 0
    for _, m in ipairs(mutants) do
        MUTATION = { m[2], m[3] }
        local before, beforePass = fail, pass
        quiet = true
        local ok, err = pcall(suite)
        quiet = false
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
