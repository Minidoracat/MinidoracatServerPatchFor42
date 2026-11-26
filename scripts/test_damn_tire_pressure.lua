-- 離線測試：damnlib 胎壓補丁（MSP_DamnTirePressure）。載入「未修改的」上游（本機 Steam 訂閱副本）與本機遊戲的原版處理器：
--   damnlib 42.20      shared/DAMN_Shared.lua、DAMN_Helpers.lua、DAMN_Armor_Shared.lua、DAMN_Parts.lua，
--                      client/DAMN_Armor_Client.lua、DAMN_Client.lua（CTIS 補胎、OnEnterVehicle／OnPlayerUpdate）
--   85chevyCaprice 42.13、89defender 42.20、69charger 42.20、93fordF350 42.20 的 client/*_armor.lua（temp tire fix）
--   原版 media/lua/server/Vehicles/VehicleCommands.lua（42.22.2：setContainerContentAmount 要 UseMechanicsCheat）
-- 同一個 VM 同時當客戶端與伺服器：上游的 sendClientCommand 把 args 的副本交給伺服器端 OnClientCommand（原版處理器、補丁）。
-- 車與零件只有一份，省掉同步延遲：客戶端下一次 OnPlayerUpdate 看到的就是伺服器上的值。
-- 對照：「上游原樣」＝42.22.2 原版、沒有補丁；「管理員」＝原版處理器放行，等同 42.20 原版對所有人的行為。
--   lua scripts/test_damn_tire_pressure.lua             行為與邊界
--   lua scripts/test_damn_tire_pressure.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local WS = "D:/SteamLibrary/steamapps/workshop/content/108600/"
local VANILLA = "D:/SteamLibrary/steamapps/common/ProjectZomboid/media/lua/server/Vehicles/VehicleCommands.lua"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/damnlib/MSP_DamnTirePressure.lua"
local GAME_VERSION = 42 * 1000 + 22 -- 42.22.2：載入不高於它的最大版本目錄（ZomboidFileSystem.java:463-479）

-- 各上游的根目錄與預期載入的版本目錄
local DAMNLIB = { root = WS .. "3171167894/mods/damnlib/", version = "42.20" }
local CARS = {
    { mod = "85chevyCaprice", root = WS .. "3413704851/mods/85chevyCaprice/", version = "42.13", file = "client/85chevyCaprice_armor.lua",
        sample = "Base.85chevyCapriceSedan" },
    { mod = "89defender", root = WS .. "3570973322/mods/89defender/", version = "42.20", file = "client/89defender_armor.lua",
        sample = "Base.89defenderWolf" },
    { mod = "69charger", root = WS .. "3631989559/mods/69charger/", version = "42.20", file = "client/69charger_armor.lua",
        sample = "Base.69chargerRT" },
    { mod = "93fordF350", root = WS .. "3073430075/mods/93fordF350/", version = "42.20", file = "client/93fordF350_armor.lua",
        sample = "Base.93fordF450dump" },
}
local DAMN_FILES = { "shared/DAMN_Shared.lua", "shared/DAMN_Helpers.lua", "shared/DAMN_Armor_Shared.lua", "shared/DAMN_Parts.lua",
    "client/DAMN_Armor_Client.lua", "client/DAMN_Client.lua" }
local CTIS_SCRIPT = "Base.92amgeneralM998" -- template runFlatTires＋centralTireInflation（92amgeneralM998.txt:300-301）
local TIRE_IDS = { "TireFrontLeft", "TireFrontRight", "TireRearLeft", "TireRearRight" }

local SOURCES = {}
local function readFile(path)
    if SOURCES[path] then return SOURCES[path] end
    local fh = io.open(path, "r")
    if not fh then error("找不到檔案（上游需本機已訂閱）：" .. path) end
    SOURCES[path] = fh:read("a")
    fh:close()
    return SOURCES[path]
end
local function luaPath(mod, rel) return mod.root .. mod.version .. "/media/lua/" .. rel end

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

local MUTATION
local function loadPatch()
    local source = readFile(PATCH)
    if MUTATION then
        local s, e = source:find(MUTATION.from, 1, true)
        if not s then error("突變片段不在原始碼中：" .. MUTATION.name) end
        source = source:sub(1, s - 1) .. MUTATION.to .. source:sub(e + 1)
    end
    assert(load(source, "@" .. PATCH))()
end
local function loadFile(path) assert(load(readFile(path), "@" .. path))() end

-- ===== 假引擎 =====
local handlers, byId, sent, transmits, printed, active, serverSide, time, nextId, currentPlayer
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

local function newEvents()
    handlers = {}
    Events = setmetatable({}, { __index = function(t, name)
        local list = {}
        handlers[name] = list
        local ev = {
            Add = function(fn) list[#list + 1] = fn end,
            Remove = function(fn) for i = #list, 1, -1 do if list[i] == fn then table.remove(list, i) end end end,
        }
        rawset(t, name, ev)
        return ev
    end })
end
local function fire(name, ...) for _, fn in ipairs(handlers[name] or {}) do fn(...) end end
local function count(name) return #(handlers[name] or {}) end

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = copy(x) end
    return out
end

function isServer() return serverSide end
function isClient() return false end
function require() end
unpack = unpack or table.unpack
function ZombRand() return 0 end
function ZombRandBetween(a) return a end
function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
function getPlayer() return currentPlayer end
function getVehicleById(id) return type(id) == "number" and byId[math.floor(id)] or nil end -- (short) 截斷小數
function checkPermissions(player, capability) return player ~= nil and capability == "UseMechanicsCheat" and player.admin == true end
Capability = { UseMechanicsCheat = "UseMechanicsCheat" }
DebugType = { VehicleClientCommand = { debugln = function() end } }
Calendar = { getInstance = function() return { getTimeInMillis = function() return time end } end }

-- 網路：客戶端送出時記一筆，伺服器收到的是 args 的副本
local function serverReceive(player, module, command, args) fire("OnClientCommand", module, command, player, args) end
function sendClientCommand(player, module, command, args)
    sent[#sent + 1] = { module = module, command = command, args = copy(args) }
    serverReceive(player, module, command, copy(args))
end
local function sentCount(command)
    local n = 0
    for _, s in ipairs(sent) do if s.module == "vehicle" and s.command == (command or "setContainerContentAmount") then n = n + 1 end end
    return n
end

-- 零件：容器的 setContainerContentAmount 照 VehiclePart.java:387-399（不帶 force：夾在容量內、不小於 0）
local function newPart(vehicle, id, opts)
    opts = opts or {}
    local p = { id = id, vehicle = vehicle, container = opts.cap ~= nil, cap = opts.cap, amount = opts.amount or 0, condition = 100, md = {} }
    function p:getId() return self.id end
    function p:getVehicle() return self.vehicle end
    function p:getContainerContentAmount() return self.container and self.amount or 0 end
    function p:setContainerContentAmount(a)
        if self.container then self.amount = math.max(math.min(a, self.cap), 0) end
    end
    function p:getContainerCapacity() return self.container and self.cap or 0 end
    function p:getCondition() return self.condition end
    function p:setCondition(c) self.condition = c end
    function p:getInventoryItem() return nil end
    function p:getModData() return self.md end
    return p
end

-- 車：腳本裡的零件都在（裝甲程式會直接對保護件呼叫方法）；RFsystem／CTIsystem／airBrake 只在腳本有對應模板時才在
local SYSTEMS = { RFsystem = true, CTIsystem = true, airBrake = true }
local function newVehicle(script, opts)
    opts = opts or {}
    local v = { id = nextId, script = script, engine = opts.engine == true, parts = {}, generic = {} }
    nextId = nextId + 1
    for _, t in ipairs(TIRE_IDS) do
        v.parts[t] = newPart(v, t, { cap = opts.cap or 50, amount = (opts.tires or {})[t] or 35 })
    end
    v.parts.GasTank = newPart(v, "GasTank", { cap = 50, amount = 10 })
    if opts.rfs then v.parts.RFsystem = newPart(v, "RFsystem") end
    if opts.ctis then v.parts.CTIsystem = newPart(v, "CTIsystem") end
    function v:getId() return self.id end
    function v:getScript()
        local s = self.script
        return { getFullName = function() return s end, getName = function() return (s:gsub("^[^.]*%.", "")) end }
    end
    function v:getScriptName() return self.script end
    function v:getPartById(id)
        if self.parts[id] then return self.parts[id] end
        if SYSTEMS[id] then return nil end
        self.generic[id] = self.generic[id] or newPart(self, id)
        return self.generic[id]
    end
    function v:isEngineRunning() return self.engine end
    function v:isDriver(p) return p.vehicle == self and p.seat == 0 end
    function v:transmitPartModData(part) transmits[#transmits + 1] = { vehicle = self.id, part = part:getId() } end
    function v:getModData() return {} end
    byId[v.id] = v
    return v
end
local function ctisVehicle(tires, opts)
    opts = opts or {}
    return newVehicle(CTIS_SCRIPT, { rfs = opts.rfs ~= false, ctis = opts.ctis ~= false, engine = opts.engine ~= false, tires = tires, cap = opts.cap })
end
local function amount(v, tire) return v:getPartById(tire or "TireFrontLeft"):getContainerContentAmount() end

local function newPlayer(admin)
    local p = { admin = admin == true, vehicle = nil, seat = -1 }
    function p:getVehicle() return self.vehicle end
    function p:getUsername() return "tester" end
    return p
end
-- 伺服器先把人放上座位，客戶端才觸發 OnEnterVehicle
local function enter(p, v, seat)
    p.vehicle, p.seat, currentPlayer = v, seat or 0, p
    fire("OnEnterVehicle", p)
end
local function tick(p, n)
    for _ = 1, n or 1 do
        time = time + 100
        currentPlayer = p
        fire("OnPlayerUpdate", p)
    end
end

local ALL_MODS = { damnlib = true, MinidoracatServerPatchFor42 = true }
for _, car in ipairs(CARS) do ALL_MODS[car.mod] = true end
local function reset(opts)
    opts = opts or {}
    for _, g in ipairs({ "DAMN", "KI5", "CAP85", "DEF89", "CHR69", "F3502", "MSP_DamnTirePressure" }) do _G[g] = nil end
    newEvents()
    byId, sent, transmits, printed, time, nextId, currentPlayer = {}, {}, {}, {}, 1000000, 1, nil
    active = opts.mods or ALL_MODS
    serverSide = opts.server ~= false
    -- 伺服器：原版 server 檔先於各 MOD 的 server 檔（LuaManager.java:1151-1193）
    loadFile(VANILLA)
    if opts.patch ~= false then loadPatch() end
    -- 客戶端：damnlib shared → client，再來各車的 client 檔
    if opts.upstream ~= false then
        for _, rel in ipairs(DAMN_FILES) do loadFile(luaPath(DAMNLIB, rel)) end
        for _, car in ipairs(CARS) do loadFile(luaPath(car, car.file)) end
    end
end

-- 一次「上游客戶端實際流程」：上車、跑 n 次 OnPlayerUpdate
local function drive(opts)
    reset({ patch = opts.patch })
    local v = opts.vehicle()
    local p = newPlayer(opts.admin)
    enter(p, v, opts.seat)
    tick(p, opts.ticks or 10)
    return v, p
end

local function setOf(list)
    local out = {}
    for _, x in ipairs(list) do out[x] = true end
    return out
end
local function sameSet(a, b)
    for k in pairs(a) do if not b[k] then return false end end
    for k in pairs(b) do if not a[k] then return false end end
    return true
end

-- 跟遊戲一樣把版本目錄名稱換成數字（ZomboidFileSystem.getGameVersionIntFromName，42.22.2 反編譯 :569-579）：用 . 切開、
-- 只看前兩段，第二段最多 999；每段照 PZMath.tryParseInt（:226-235）：去掉前後空白、可帶正負號，不是數字或超出 32 位元當 0
local function versionKey(name)
    local function int(s)
        local v = tonumber(s:match("^%s*([+-]?%d+)%s*$") or "")
        return (v and v >= -2147483648 and v <= 2147483647) and v or 0
    end
    if not name:find(".", 1, true) then return int(name) * 1000 end
    local a, b = name:match("^([^.]*)%.([^.]*)")
    return int(a) * 1000 + math.min(int(b), 999)
end

-- 42.22 選的版本目錄：MOD 目錄下的名稱（檔案也算）照列出的順序看，換算後落在 42.0～遊戲版本、不小於目前最佳的就換成它
-- （getModVersionDirName :463-479，所以同分取後列的）
local function pickVersion(names)
    local best, bestKey = "42.0", 42000
    for _, name in ipairs(names) do
        local key = versionKey(name)
        if key >= bestKey and key <= GAME_VERSION then best, bestKey = name, key end
    end
    return best
end

-- 列目錄交給 Python，讀不到的目錄就報錯：dir /s 碰到沒權限的子目錄會安靜跳過、結束碼還是 0（2026-11-27 實測），
-- 沒讀到不能當成沒有補胎碼。mode：dirs＝子目錄名稱、names＝所有名稱、lua＝底下（含子目錄）所有 .lua 的相對路徑（/ 分隔）。
-- 名稱照作業系統列出的順序（遊戲的 File.list 也是）。回傳 { [目錄] = { 名稱… } }；目錄不存在就沒有那一鍵。
local LISTER = [[
import os, sys
sys.stdout.reconfigure(encoding="utf-8")
def fail(e):
    raise e
mode = sys.argv[1]
with open(sys.argv[2], encoding="utf-8") as f:
    dirs = f.read().splitlines()
for i, d in enumerate(dirs):
    try:
        os.stat(d)
    except (FileNotFoundError, NotADirectoryError):
        continue
    print(f"{i}\t")
    if mode == "lua":
        for top, _, files in os.walk(d, onerror=fail, followlinks=True):
            for name in files:
                if name.lower().endswith(".lua"):
                    print(f"{i}\t" + os.path.relpath(os.path.join(top, name), d).replace(os.sep, "/"))
    else:
        for e in os.scandir(d):
            if mode == "names" or e.is_dir():
                print(f"{i}\t{e.name}")
]]
local TMP = os.getenv("TEMP") .. "\\msp_tire_scan"
local function listDirs(mode, dirs)
    local fh = assert(io.open(TMP .. ".py", "wb"))
    fh:write(LISTER)
    fh:close()
    fh = assert(io.open(TMP .. ".txt", "wb"))
    fh:write(table.concat(dirs, "\n"))
    fh:close()
    local listing = io.popen('python "' .. TMP .. '.py" ' .. mode .. ' "' .. TMP .. '.txt" 2>&1')
    local out, errors = {}, {}
    for line in listing:lines() do
        local i, name = line:match("^(%d+)\t(.*)$")
        if i then
            local dir = dirs[tonumber(i) + 1]
            out[dir] = out[dir] or {}
            if name ~= "" then out[dir][#out[dir] + 1] = name end
        else
            errors[#errors + 1] = line
        end
    end
    local ok = listing:close()
    os.remove(TMP .. ".py")
    os.remove(TMP .. ".txt")
    if not ok or #errors > 0 then error("列目錄失敗：\n" .. table.concat(errors, "\n"), 0) end
    return out
end

local VERSION_DIRS = {}
local function versionDir(root)
    VERSION_DIRS[root] = VERSION_DIRS[root] or pickVersion(listDirs("names", { root })[root] or {})
    return VERSION_DIRS[root]
end

-- mod.info 的 id，照 ChooseGameInfo.readModInfo（:208-240）逐行：含 name=、poster=、description=、require=、incompatible=、
-- loadModAfter=、loadModBefore= 的行先被那些分支吃掉；以 id= 開頭的行拿掉所有 id=、去掉前後空白，非空就採用（後面的蓋前面）。
-- 檔案不存在回 nil，沒有 id 回 false，存在但打不開就 error
local OTHER_KEYS = { "name=", "poster=", "description=", "require=", "incompatible=", "loadModAfter=", "loadModBefore=" }
local function modInfoId(path)
    local fh, err, code = io.open(path, "r")
    if not fh then
        if code == 2 then return nil end
        error("打不開 " .. path .. "：" .. tostring(err))
    end
    local id = false
    for line in fh:lines() do
        local other = false
        for _, key in ipairs(OTHER_KEYS) do other = other or line:find(key, 1, true) ~= nil end
        if not other and line:sub(1, 3) == "id=" then
            local value = line:gsub("id=", ""):match("^%s*(.-)%s*$")
            if value ~= "" then id = value end
        end
    end
    fh:close()
    return id
end

-- 只留 Lua 程式碼：註解換成空白、字串換成 ""（註解或字串裡像呼叫的文字不算，字串裡的 -- 也不會吃掉後面的程式）
local function luaCode(src)
    local out, i, n = {}, 1, #src
    while i <= n do
        local c = src:sub(i, i)
        local eq = src:match("^%[(=*)%[", c == "-" and i + 2 or i)
        if c == "-" and src:sub(i + 1, i + 1) == "-" then
            if eq then
                local _, e = src:find("]" .. eq .. "]", i + 4 + #eq, true)
                i = (e or n) + 1
            else
                i = src:find("\n", i + 2, true) or n + 1
            end
            out[#out + 1] = " "
        elseif c == "[" and eq then
            local _, e = src:find("]" .. eq .. "]", i + 2 + #eq, true)
            i = (e or n) + 1
            out[#out + 1] = '""'
        elseif c == '"' or c == "'" then
            local j = i + 1
            while j <= n do
                local d = src:sub(j, j)
                if d == "\\" then j = j + 2
                elseif d == c or d == "\n" then break
                else j = j + 1 end
            end
            i = j + 1
            out[#out + 1] = '""'
        else
            local e = src:find("[-[\"']", i + 1) or n + 1
            out[#out + 1] = src:sub(i, e - 1)
            i = e
        end
    end
    return table.concat(out)
end
local TIRE_FIX_CALL = "[:.]%s*setContainerAmount%s*%(" -- DAMN.Parts:setContainerAmount(；中間有空白、換行或改用別名也算

-- 正式服（prodmods 的 M 行，順序＝Mods= 的載入順序；W 行＝要找的 Workshop 項目）在 42.22 會執行、而且呼叫
-- setContainerAmount 的 Lua 檔：{ ["<mod id> <media/lua 之後的小寫路徑>"] = true }。damnlib 自己的 CTIS 不算。
-- 照遊戲的檔案表（ZomboidFileSystem.loadMod :658-687、LuaManager.LoadDirBase :1136-1208）：只收 shared／client／server，
-- 路徑不分大小寫，每個 MOD 先 common 再版本目錄、MOD 之間照載入順序，後面的蓋掉前面的，只看最後勝出的那份。
-- 版本目錄或 common 有 mod.info 的資料夾才算 MOD（getAllModFoldersAux :483-492，不列 examplemod）；同一個 id 出現在
-- 幾個項目時取清單先出現的（同 scripts/ki5trim/pzscripts.index_workshop）。
-- Workshop 項目沒有 MOD 資料夾、啟用的 MOD 找不到、列不到目錄或打不開檔就 error：沒讀到不能當成沒有補胎碼。
local AUTOLOAD = { "shared", "client", "server" }
local function tireFixFiles(prodmods, ws)
    local order, items = {}, {}
    for line in io.lines(prodmods) do -- 讀法同 scripts/ki5trim/build.py 的 load_prod
        local kind, value = line:sub(1, 2), line:sub(3):match("^%s*(.-)%s*$")
        if kind == "M " then
            order[#order + 1] = value
        elseif kind == "W " then
            if not value:match("^%d+$") then error("prodmods 的 W 行不是 Workshop ID：" .. line) end
            items[#items + 1] = ws .. value .. "/mods"
        end
    end
    local itemList, roots = listDirs("dirs", items), {}
    for _, item in ipairs(items) do
        local folders = itemList[item] or {}
        if #folders == 0 then error("Workshop 項目沒有 MOD 資料夾（沒下載？）：" .. item) end
        for _, name in ipairs(folders) do
            if name:lower() ~= "examplemod" then roots[#roots + 1] = item .. "/" .. name .. "/" end
        end
    end
    local rootList, byId = listDirs("names", roots), {}
    for _, root in ipairs(roots) do
        local version = pickVersion(rootList[root] or {})
        local id = modInfoId(root .. version .. "/mod.info")
        if id == nil then id = modInfoId(root .. "common/mod.info") end
        if id and not byId[id] then byId[id] = { root = root, version = version } end
    end
    local dirs, owner, missing = {}, {}, {}
    for _, id in ipairs(order) do
        local mod = byId[id]
        if not mod then missing[#missing + 1] = id end
        for _, base in ipairs(mod and { "common", mod.version } or {}) do
            for _, sub in ipairs(AUTOLOAD) do
                local dir = mod.root .. base .. "/media/lua/" .. sub .. "/"
                dirs[#dirs + 1] = dir
                owner[dir] = { id = id, sub = sub }
            end
        end
    end
    if #missing > 0 then error("prodmods 啟用、但 Workshop 副本裡找不到的 MOD：" .. table.concat(missing, ", ")) end
    local listed, active = listDirs("lua", dirs), {}
    for _, dir in ipairs(dirs) do
        for _, rel in ipairs(listed[dir] or {}) do
            active[(owner[dir].sub .. "/" .. rel):lower()] = { id = owner[dir].id, path = dir .. rel }
        end
    end
    local found = {}
    for rel, file in pairs(active) do
        if file.id ~= "damnlib" then
            local fh = assert(io.open(file.path, "rb"))
            if luaCode(fh:read("a")):find(TIRE_FIX_CALL) then found[file.id .. " " .. rel] = true end
            fh:close()
        end
    end
    return found
end

local function suite()
    -- 1. 前提：上游與原版的形狀
    for _, mod in ipairs({ DAMNLIB, table.unpack(CARS) }) do
        check("前提：42.22 載入 " .. (mod.mod or "damnlib") .. " 的 " .. mod.version .. "/", versionDir(mod.root) == mod.version)
    end
    reset({ patch = false })
    check("前提：上游補胎的目標胎壓（tireCTISPressure）等於補丁的 PRESSURE", DAMN.Armor.tireCTISPressure == 35)
    local lists = 0
    local allSame = true
    local paths = { luaPath(DAMNLIB, "client/DAMN_Armor_Client.lua") }
    for _, car in ipairs(CARS) do paths[#paths + 1] = luaPath(car, car.file) end
    for _, path in ipairs(paths) do
        for body in readFile(path):gmatch("ipairs%s*%(%s*{(.-)}%s*%)") do
            if body:find('"TireFrontLeft"', 1, true) then
                local ids = {}
                for id in body:gmatch('"([%w_]+)"') do ids[#ids + 1] = id end
                lists = lists + 1
                allSame = allSame and sameSet(setOf(ids), setOf(TIRE_IDS))
            end
        end
    end
    check("前提：上游的輪胎迴圈（CTIS、各車 temp tire fix、Wolf）都只看那四個輪胎", lists == #CARS + 2 and allSame)
    local registered = {}
    for script in pairs(DAMN.Armor.byVehicleScript) do registered[script] = true end
    reset()
    check("前提：補丁的裝甲車種清單等於各車 DAMN.Armor:add 登記的全部車種", sameSet(registered, MSP_DamnTirePressure.ARMOR))
    local allFix = true
    for script in pairs(registered) do
        for _, level in ipairs({ 0, 0.5, 1 }) do
            local before = sentCount()
            local v = newVehicle(script, { tires = { TireRearRight = level } })
            DAMN.Armor.byVehicleScript[script](newPlayer(), v)
            local want = level < 1 and 1 or 0
            allFix = allFix and sentCount() == before + want
                and (want == 0 or (sent[#sent].args.part == "TireRearRight" and sent[#sent].args.amount == 35))
        end
    end
    check("前提：每個登記車種的裝甲程式都對低於 1 的輪胎（0、0.5）送「補到 35」，胎壓 1 不送", allFix)

    -- 2. CTIS（M998：RFS＋CTIS、引擎發動、左前胎 10）
    local function ctisLow() return ctisVehicle({ TireFrontLeft = 10 }) end
    local v = drive({ patch = false, vehicle = ctisLow })
    check("CTIS 上游原樣（一般玩家）：胎壓補不上去，10 次 OnPlayerUpdate 送了 10 次", amount(v) == 10 and sentCount() == 10)
    local admin = drive({ patch = false, admin = true, vehicle = ctisLow })
    local adminSent, adminTx = sentCount(), #transmits
    check("CTIS 管理員（原版放行）：補到 35、只送一次、同步一次", amount(admin) == 35 and adminSent == 1 and adminTx == 1)
    v = drive({ vehicle = ctisLow })
    check("CTIS 補丁（一般玩家駕駛）：和管理員相同（35、送一次、同步一次）",
        amount(v) == 35 and sentCount() == adminSent and #transmits == adminTx and transmits[1].part == "TireFrontLeft")
    v = drive({ vehicle = function() return ctisVehicle({ TireFrontLeft = 5, TireFrontRight = 0, TireRearLeft = 20, TireRearRight = 34.5 }) end })
    check("CTIS 補丁：四輪都低，第一次更新全補到 35，之後不再送",
        amount(v, "TireFrontLeft") == 35 and amount(v, "TireFrontRight") == 35 and amount(v, "TireRearLeft") == 35
        and amount(v, "TireRearRight") == 35 and sentCount() == 4 and #transmits == 4)
    v = drive({ vehicle = ctisLow, seat = 1 })
    check("CTIS 補丁：只有乘客時不補（只接受駕駛），客戶端照舊每次重送", amount(v) == 10 and sentCount() == 10 and #transmits == 0)
    v = drive({ vehicle = ctisLow, admin = true })
    check("CTIS 補丁＋管理員：原版處理，補丁不重複同步", amount(v) == 35 and #transmits == 1)
    v = drive({ vehicle = function() return ctisVehicle({ TireFrontLeft = 10 }, { engine = false }) end })
    check("CTIS 補丁：引擎沒發動，上游不送，胎壓不變", amount(v) == 10 and sentCount() == 0)
    v = drive({ vehicle = function() return ctisVehicle({ TireFrontLeft = 10 }, { cap = 30 }) end, patch = false, admin = true })
    local capAdminTx = #transmits
    v = drive({ vehicle = function() return ctisVehicle({ TireFrontLeft = 10 }, { cap = 30 }) end })
    check("CTIS 補丁：容量 30 的輪胎補到 30；上游照舊每次重送，補丁只同步一次（管理員每次都同步）",
        amount(v) == 30 and sentCount() == 10 and #transmits == 1 and capAdminTx == 10)

    -- 3. temp tire fix（各車一個車種、引擎熄火、右後胎 0）
    for _, car in ipairs(CARS) do
        local function flat(level) return function() return newVehicle(car.sample, { tires = { TireRearRight = level } }) end end
        v = drive({ patch = false, vehicle = flat(0), ticks = 5 })
        check(car.mod .. " 上游原樣：胎壓 0 補不上去，5 次更新送 5 次", amount(v, "TireRearRight") == 0 and sentCount() == 5)
        v = drive({ vehicle = flat(0), ticks = 5 })
        check(car.mod .. " 補丁：引擎熄火也補到 35，只送一次、同步一次",
            amount(v, "TireRearRight") == 35 and sentCount() == 1 and #transmits == 1)
        v = drive({ vehicle = flat(0.5), ticks = 5 })
        check(car.mod .. " 補丁：胎壓 0.5 補到 35", amount(v, "TireRearRight") == 35)
        v = drive({ vehicle = flat(1), ticks = 5 })
        check(car.mod .. " 補丁：胎壓 1，上游不送、胎壓不變", amount(v, "TireRearRight") == 1 and sentCount() == 0)
    end

    -- 4. 偽造請求：直接送到伺服器，每一筆都不能改任何胎壓、不能同步
    reset()
    local p = newPlayer()
    local v1 = ctisVehicle({ TireFrontLeft = 10 })
    local v2 = ctisVehicle({ TireFrontLeft = 10 })
    local high = ctisVehicle({ TireFrontLeft = 40 })
    local ctisOnly = ctisVehicle({ TireFrontLeft = 10 }, { rfs = false })
    local rfsOnly = ctisVehicle({ TireFrontLeft = 10 }, { ctis = false })
    local off = ctisVehicle({ TireFrontLeft = 10 }, { engine = false })
    local armor = newVehicle("Base.85chevyCapriceSedan", { tires = { TireFrontLeft = 5 } })
    local armorOne = newVehicle("Base.85chevyCapriceSedan", { tires = { TireFrontLeft = 1 } })
    local plain = newVehicle("Base.CarNormal", { engine = true, tires = { TireFrontLeft = 0 } })
    local snapshot = function()
        local out = {}
        for id, veh in pairs(byId) do
            for _, t in ipairs(TIRE_IDS) do out[id .. t] = amount(veh, t) end
            out[id .. "GasTank"] = amount(veh, "GasTank")
        end
        return out
    end
    local function unchanged(label, seatIn, args, who)
        local before = snapshot()
        p.vehicle, p.seat = seatIn, seatIn and 0 or -1
        transmits = {}
        local ok, err = pcall(serverReceive, who == nil and p or who or nil, "vehicle", "setContainerContentAmount", args)
        local after = snapshot()
        local same = true
        for k, x in pairs(before) do same = same and after[k] == x end
        check("偽造：" .. label, ok and same and #transmits == 0)
        if not ok and not quiet then rawPrint("        " .. tostring(err)) end
    end
    local function req(veh, part, value) return { vehicle = veh and veh:getId(), part = part or "TireFrontLeft", amount = value or 35 } end
    for _, value in ipairs({ 34, 36, 1000, "35" }) do unchanged("數值 " .. tostring(value), v1, req(v1, nil, value)) end
    unchanged("沒有數值", v1, { vehicle = v1:getId(), part = "TireFrontLeft" })
    unchanged("非輪胎零件（油箱）", v1, req(v1, "GasTank"))
    unchanged("沒有零件", v1, { vehicle = v1:getId(), amount = 35 })
    unchanged("坐在 A 車、目標是 B 車", v1, req(v2))
    unchanged("車輛 id 帶小數", v1, { vehicle = v1:getId() + 0.5, part = "TireFrontLeft", amount = 35 })
    unchanged("車輛 id 是字串", v1, { vehicle = tostring(v1:getId()), part = "TireFrontLeft", amount = 35 })
    unchanged("防火牆消掉的請求（vehicle = -1、其餘清空）", v1, { vehicle = -1 })
    unchanged("人不在車上", nil, req(v1))
    unchanged("引擎沒發動", off, req(off))
    unchanged("只有 CTIS、沒有 RFS", ctisOnly, req(ctisOnly))
    unchanged("只有 RFS、沒有 CTIS", rfsOnly, req(rfsOnly))
    unchanged("CTIS 胎壓 40（不能往下調）", high, req(high))
    unchanged("裝甲車種、胎壓 5（不到 1 才補）", armor, req(armor))
    unchanged("裝甲車種、胎壓剛好 1（上游不送）", armorOne, req(armorOne))
    unchanged("一般車種、胎壓 0", plain, req(plain))
    unchanged("player 是 nil", v1, req(v1), false)
    unchanged("沒有 args（nil）", v1, nil)
    local ok = pcall(serverReceive, p, "vehicle", "setPartCondition", { vehicle = v1:getId(), part = "TireFrontLeft", condition = 1 })
    check("偽造：別的指令不受影響、不報錯", ok and amount(v1) == 10)
    -- 正向對照與指令防火牆：同一筆合法請求，防火牆（shared 註冊、排在最前面）拒絕時改成 -1
    p.vehicle, p.seat = v1, 0
    table.insert(handlers.OnClientCommand, 1, function(_, _, _, args)
        for k in pairs(copy(args)) do args[k] = nil end
        args.vehicle = -1
    end)
    serverReceive(p, "vehicle", "setContainerContentAmount", req(v1))
    check("指令防火牆拒絕的合法請求：胎壓不變", amount(v1) == 10 and #transmits == 0)
    table.remove(handlers.OnClientCommand, 1)
    serverReceive(p, "vehicle", "setContainerContentAmount", req(v1))
    check("同一筆請求沒有防火牆時：補到 35、同步一次", amount(v1) == 35 and #transmits == 1)

    -- 5. 安裝條件
    reset({ upstream = false })
    check("安裝：印一行 installed、只多註冊一個處理器", printedMatching("tire pressure fix installed") == 1
        and count("OnClientCommand") == 2 and MSP_DamnTirePressure ~= nil)
    loadPatch()
    check("重複載入：只裝一次", printedMatching("tire pressure fix installed") == 1 and count("OnClientCommand") == 2)
    reset({ upstream = false, mods = { ["\\damnlib"] = true } })
    check("Mods= 寫成 \\damnlib 也安裝", MSP_DamnTirePressure ~= nil and count("OnClientCommand") == 2)
    reset({ upstream = false, mods = { MinidoracatServerPatchFor42 = true, ["85chevyCaprice"] = true } })
    check("damnlib 缺席：不註冊、不設全域表、零輸出", MSP_DamnTirePressure == nil and count("OnClientCommand") == 1 and #printed == 0)
    reset({ upstream = false, server = false })
    check("MP 客戶端：不安裝、零輸出", MSP_DamnTirePressure == nil and count("OnClientCommand") == 1 and #printed == 0)
end

rawPrint("== damnlib 胎壓補丁")
check("全掃：版本目錄名稱照遊戲換算", versionKey("42.22.2") == 42022 and versionKey("42") == 42000
    and versionKey("42.1000") == 42999 and versionKey("common") == 0 and versionKey("42.-1.1") == 41999
    and versionKey(" 42 . 5") == 42005 and versionKey("42.99999999999") == 42000)
check("全掃：只認程式碼裡的呼叫（中間有空白、換行也算；註解、字串裡的不算）",
    luaCode("DAMN.Parts :setContainerAmount\n(part, 35)"):find(TIRE_FIX_CALL) ~= nil
    and luaCode("local tag = '--'; DAMN.Parts:setContainerAmount(part, 35)"):find(TIRE_FIX_CALL) ~= nil
    and luaCode('local s = "a\\"--"; p:setContainerAmount(x)'):find(TIRE_FIX_CALL) ~= nil
    and luaCode("-- DAMN.Parts:setContainerAmount(part, 35)\n--[==[ x:setContainerAmount(p) ]==]"):find(TIRE_FIX_CALL) == nil
    and luaCode("local help = 'p:setContainerAmount(part, 35)'"):find(TIRE_FIX_CALL) == nil
    and luaCode("local s = [=[x:setContainerAmount(]=]"):find(TIRE_FIX_CALL) == nil)

-- 全掃的回歸案例：假的 Workshop 目錄，只有 Fleet Pack 的 server/Hit.lua 該報；其他每個檔各對一條遊戲規則
local FIX = os.getenv("TEMP") .. "\\msp_tire_fixture"
local CALL = "DAMN.Parts:setContainerAmount(part, 35)\n"
os.execute('rmdir /s /q "' .. FIX .. '" 2>nul')
for _, f in ipairs({
    { "prodmods.txt", "M Fleet Pack\nM Later\nW 101\nW 102\nW 103\n" },
    { "ws/101/mods/old/mod.info", "id=Fleet Pack\n" }, -- 只有根目錄的 mod.info：B42 不認，不能先占走這個 id
    { "ws/101/mods/old/media/lua/client/old.lua", CALL },
    { "ws/102/mods/new/42/mod.info", "name=Fleet Pack\nid= Fleet Pack \n" }, -- id 中間有空白
    { "ws/102/mods/new/42/media/lua/server/Hit.lua", "local tag = '--'; " .. CALL }, -- 唯一該報的
    { "ws/102/mods/new/42/media/lua/shared/help.lua", "local help = 'p:setContainerAmount(part, 35)'\n" },
    { "ws/102/mods/new/common/media/lua/client/Fix.lua", CALL }, -- 被版本目錄的 fix.lua 蓋掉（路徑不分大小寫）
    { "ws/102/mods/new/42/media/lua/client/fix.lua", "return\n" },
    { "ws/102/mods/new/42/media/lua/client/armor.lua", CALL }, -- 被後載入的 Later 的 Armor.lua 蓋掉
    { "ws/102/mods/new/42/media/lua/examples/demo.lua", CALL }, -- 不在自動載入的目錄
    { "ws/102/mods/new/42.-1.1/media/lua/client/neg.lua", CALL }, -- 42.-1.1 算 41999，不選
    { "ws/103/mods/examplemod/42/mod.info", "id=Later\n" }, -- 遊戲不列 examplemod
    { "ws/103/mods/examplemod/42/media/lua/client/ghost.lua", CALL },
    { "ws/103/mods/later/common/mod.info", "id=Later\n" },
    { "ws/103/mods/later/common/media/lua/client/Armor.lua", "return\n" },
    { "deny/a.lua", "" },
    { "deny/locked/b.lua", CALL },
}) do
    local path = FIX .. "\\" .. f[1]:gsub("/", "\\")
    os.execute('mkdir "' .. path:match("^(.*)\\") .. '" 2>nul')
    local fh = assert(io.open(path, "wb"))
    fh:write(f[2])
    fh:close()
end
local okFix, fixFound = pcall(tireFixFiles, FIX .. "\\prodmods.txt", FIX:gsub("\\", "/") .. "/ws/")
check("全掃：只報遊戲會執行的那份（版本目錄、mod.info 位置、examplemod、覆蓋、自動載入目錄、id 有空白）",
    okFix and sameSet(fixFound, { ["Fleet Pack server/hit.lua"] = true }))
if not okFix then rawPrint("    錯誤：" .. tostring(fixFound)) else for key in pairs(fixFound) do rawPrint("    找到：" .. key) end end
local denied = FIX .. "\\deny"
os.execute('icacls "' .. denied .. '\\locked" /deny "%USERNAME%:(RD)" >nul')
local okDenied = pcall(listDirs, "lua", { denied })
os.execute('icacls "' .. denied .. '\\locked" /remove:d "%USERNAME%" >nul')
local present = listDirs("lua", { denied, FIX .. "\\nope" })
check("全掃：列不到的子目錄要報錯；不存在的目錄當成沒有檔", not okDenied and present[FIX .. "\\nope"] == nil
    and #present[denied] == 2)
os.execute('rmdir /s /q "' .. FIX .. '"')

-- FAIL 時看下面印的「多出／缺少」是哪個 MOD 的哪個檔，先讀那個檔：是不是自動補胎、登記哪些車種、看哪幾個輪胎、門檻與目標胎壓。
-- 確認是 KI5 車的 temp tire fix（低於 1 補到 35）才把車種補進 MSP_DamnTirePressure 的 ARMOR 與這裡的 CARS，
-- 那個上游在 upstream.json 的 patches 也加上 MSP_DamnTirePressure（照 3413704851 的 recheck）；門檻或目標值不同要先改補丁的條件；
-- 不是補胎（例如同名的別的函式）就收窄 TIRE_FIX_CALL。
local expected = {}
for _, car in ipairs(CARS) do expected[car.mod .. " " .. car.file:lower()] = true end
local found = tireFixFiles("scripts/ki5trim/prodmods.txt", WS)
check("前提：正式服啟用的 MOD 裡會執行、呼叫 setContainerAmount 的檔正好是 CARS 各車的裝甲檔", sameSet(found, expected))
for key in pairs(found) do if not expected[key] then rawPrint("    多出：" .. key) end end
for key in pairs(expected) do if not found[key] then rawPrint("    缺少：" .. key) end end
suite()

if arg and arg[1] == "--mutants" then
    local mutants = {
        { name = "不比對車輛 id", from = "vehicle == nil or vehicle:getId() ~= args.vehicle", to = "vehicle == nil" },
        { name = "不限駕駛（乘客也放行）", from = " or not vehicle:isDriver(player)", to = "" },
        { name = "不檢查數值", from = "args.amount ~= PRESSURE or ", to = "" },
        { name = "不檢查輪胎", from = "not TIRES[args.part] or ", to = "" },
        { name = "不看引擎", from = "vehicle:isEngineRunning()", to = "true" },
        { name = "不要求 RFS", from = 'vehicle:getPartById("RFsystem") ~= nil and ', to = "" },
        { name = "不要求 CTIS", from = ' and vehicle:getPartById("CTIsystem") ~= nil', to = "" },
        { name = "CTIS 不看胎壓（會往下調）", from = "now < PRESSURE and vehicle:isEngineRunning()", to = "vehicle:isEngineRunning()" },
        { name = "裝甲車門檻放寬到 35", from = "now < 1 and ARMOR", to = "now < PRESSURE and ARMOR" },
        { name = "裝甲車門檻含 1", from = "now < 1 and ARMOR", to = "now <= 1 and ARMOR" },
        { name = "不限裝甲車種", from = "ARMOR[vehicle:getScript():getFullName()]", to = "true" },
        { name = "每次都同步", from = "if part:getContainerContentAmount() ~= now then vehicle:transmitPartModData(part) end",
            to = "vehicle:transmitPartModData(part)" },
        { name = "不同步", from = "if part:getContainerContentAmount() ~= now then vehicle:transmitPartModData(part) end", to = "" },
        { name = "不檢查 player", from = " or player == nil then return end", to = " then return end" },
        { name = "不檢查上游", from = 'if not (mods:contains("damnlib") or mods:contains("\\\\damnlib")) then return end', to = "" },
        { name = "不擋重複載入", from = "not isServer() or MSP_DamnTirePressure", to = "not isServer()" },
        { name = "客戶端也安裝", from = "not isServer() or MSP_DamnTirePressure", to = "MSP_DamnTirePressure" },
        { name = "裝甲車種漏一台", from = '"69chargerDemon",', to = "" },
        { name = "裝甲車種漏一台（F-Series）", from = '"93fordF450SCwrecker",', to = "" },
    }
    rawPrint("== 突變（每個都應至少讓一項 FAIL）")
    local patchSource = readFile(PATCH)
    for _, m in ipairs(mutants) do -- 錨點找不到時 loadPatch 會丟錯，被當成 KILLED；先確認每個都剛好出現一次
        local s, e = patchSource:find(m.from, 1, true)
        if not s or patchSource:find(m.from, e + 1, true) then error("突變片段要在補丁裡剛好出現一次：" .. m.name) end
    end
    local survived = 0
    for _, m in ipairs(mutants) do
        local keepPass, keepFail = pass, fail
        MUTATION, quiet = m, true
        pass, fail = 0, 0
        local ok, err = pcall(suite)
        local killed = (not ok) or fail > 0
        rawPrint(string.format("  %s  %s（%s）", killed and "KILLED " or "SURVIVED", m.name,
            ok and (fail .. " 項 FAIL") or ("錯誤：" .. tostring(err))))
        if not killed then survived = survived + 1 end
        pass, fail, MUTATION, quiet = keepPass, keepFail, nil, false
    end
    check("所有突變都被抓到", survived == 0)
end

rawPrint(string.format("結果：%d PASS，%d FAIL", pass, fail))
os.exit(fail == 0 and 0 or 1)
