-- 離線測試：damnlib 零件指令驗證（MSP_DamnPartCommandGuard）。載入「未修改的」上游（本機 Steam 訂閱副本）
--   damnlib <不高於 42.23 的最大版本目錄>/media/lua/ 的 shared/DAMN_Shared、DAMN_Helpers、DAMN_BackCompat、DAMN_Parts、
--   client/DAMN_Client（客戶端送指令）、server/DAMN_Server（分派）、server/Commands/DAMN_Parts、DAMN_Data（處理器）、
--   shared/Kludges/VanillaDoorAnimationSync（開關門送動畫），同一組案例跑上游原樣與加補丁兩次（差分）。
-- 合法請求由上游客戶端程式自己產生：客戶端那側直接跑上游的 initPartFn（processDefaults、replaceLegacyItems）與開關門的 start／stop，
-- 攔下 sendClientCommand 照網路（複製一份 args）送到伺服器那側的 OnClientCommand（MP 伺服器 GameServer.java:2335）。
-- 兩側共用同一個假車物件（真的遊戲裡伺服器會把零件與 modData 同步回客戶端）。
-- 假引擎：車、零件、物品、玩家、getVehicleById（收到非數字就丟錯，同 Kahlua 的型別檢查）、getOnlinePlayers、sendServerCommand、
-- instanceItem（沒有模組名時補 Base.）、ZombRand／ZombRandBetween（固定種子）、BaseVehicle.getClosestPointOnExtents
-- （BaseVehicle.java:5005-5031，這裡用車身半寬 1 格的方框近似）。
-- 前提照 scripts/ki5trim/prodmods.txt 取正式服 MOD 會執行的 Lua（U.prodLuaFiles，不含本 MOD）：收集各車 processConfigV2 的零件設定
-- 全部跑一次差分，並比對送這兩個指令的地方、設定用到的欄位與 default 的寫法、舊物品替換表、上游幾段程式的雜湊。
-- 上游改了就 FAIL，照 upstream.json damnlib 的 recheck 重核補丁。
--   lua scripts/test_damn_part_command_guard.lua             行為與邊界
--   lua scripts/test_damn_part_command_guard.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local WORKSHOP = "D:/SteamLibrary/steamapps/workshop/content/108600/"
local ROOT = WORKSHOP .. "3171167894/mods/damnlib/"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/damnlib/MSP_DamnPartCommandGuard.lua"
local INSTALL, ANIM, MARK = "silentPartInstall", "syncPartAnimation", "MSP_defaultFilled"

local VERSION = U.pick(ROOT)
local LUA = ROOT .. VERSION .. "/media/lua/"
local UPSTREAM = { "shared/DAMN_Shared.lua", "shared/DAMN_Helpers.lua", "shared/DAMN_BackCompat.lua", "shared/DAMN_Parts.lua",
    "client/DAMN_Client.lua", "server/DAMN_Server.lua", "server/Commands/DAMN_Parts.lua", "server/Commands/DAMN_Data.lua",
    "shared/Kludges/VanillaDoorAnimationSync.lua" }
local SRC = {}
for _, f in ipairs(UPSTREAM) do SRC[f] = U.readFile(LUA .. f) end

-- 前提的現況（變了就 FAIL，讀過那幾處、重核補丁再改這裡）
-- 送 silentPartInstall 的地方：每個檔裡 silentInstall／silentPartInstall 出現的行數（不含註解、函式定義、log）
-- Vehicle Manager 的指令閘門（MinidoracatVehicleManager_CommandGate.lua）只檢查、不送，列在這裡是因為它的表寫著這些指令名
local GATE = "MinidoracatVehicleManagerFor42 shared/minidoracatvehiclemanager_commandgate.lua"
local INSTALL_SENDERS = { [GATE] = 2, ["damnlib shared/damn_backcompat.lua"] = 3, ["damnlib shared/damn_parts.lua"] = 2 }
-- 直接送 vehicle.setDoorOpen 的地方（不含 damnlib 自己與 tsarslib 的窗甲：damnlib 分派只對 KI5 管的車轉發）
local DOOR_SENDERS = { [GATE] = 1, ["86fordE150 client/86forde150_thelegthing.lua"] = 1 }
-- 寫到 syncPartAnimation 的地方（不含函式定義）：damnlib 開關門的 kludge（送指令、單機直接呼叫）與分派轉發 setDoorOpen
local ANIM_SENDERS = { ["damnlib shared/kludges/vanilladooranimationsync.lua"] = 2, ["damnlib server/damn_server.lua"] = 1 }
local CONFIG_KEYS = "allowedForRandom,default,itemToModel,noPartChance,partId,piggybackPartsReplacements"
local SWAPS = { ["Base.93fordF350utilityTrunkDoor2"] = "Base.utilityBoxTrunkDoor2",
    ["Base.93fordF350utilityStorageLids2"] = "Base.utilityBoxStorageLids2",
    ["Base.93fordF350utilityBumperRear1"] = "Base.utilityBoxBumperRear2" }
-- 上游幾段程式的雜湊：補丁照抄 processDefaults 的選法、照 syncAppliesToPart 排除的零件、依賴分派補 _vehicle
local HASHES = { processDefaults = "e74ba6ed", syncAppliesToPart = "13c6f3af", dispatcher = "f3310f38", partIsMissing = "1134373e",
    backCompatGetModData = "4981f4f3", getMulePart = "dae7ef87" }

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

local function hash(s)
    local h = 0
    for k = 1, #s do h = (h * 31 + s:byte(k)) % 4294967296 end
    return string.format("%08x", h)
end
-- 從 from 那行到下一個頂層 end（行首的 end）
local function block(src, from)
    local s = src:find(from, 1, true)
    if not s then return "" end
    local e = select(2, src:find("\nend", s, true))
    return e and src:sub(s, e) or ""
end
-- 去掉行首的函式宣告名稱（宣告本身不算送），同一行後面的程式照看
local function undecl(l)
    l = l:gsub("^%s*local%s+function%s+[%w_]+", "")
    return (l:gsub("^%s*function%s+[%w_%.:]+", ""))
end

local CONFIGS = {} -- { key = "mod rel ns.partNS", cfg = 上游的零件設定 }，給 suite 掃
local SWAP_CFG, SWAP_COUNT -- 帶 piggybackPartsReplacements 的設定（應該只有 93fordF350 那一個）與它出現幾次
local function premise()
    local files = U.prodLuaFiles("scripts/ki5trim/prodmods.txt", WORKSHOP)
    for rel, f in pairs(files) do if f.id == "MinidoracatServerPatchFor42" then files[rel] = nil end end
    local rels = {}
    for rel in pairs(files) do rels[#rels + 1] = rel end
    table.sort(rels)

    local installSenders, doorSenders, animSenders, dataSenders, v1, calls, got = {}, {}, {}, {}, {}, {}, {}
    for _, rel in ipairs(rels) do
        local f = files[rel]
        local key = f.id .. " " .. rel
        local src = U.readFile(f.path)
        for line in (src .. "\n"):gmatch("([^\n]*)\n") do -- 指令名寫在字串裡：用原文逐行看，去掉 -- 之後的註解
            local l = line:gsub("%-%-.*$", "")
            local b = undecl(l)
            if (b:find("silentInstall", 1, true) or b:find("silentPartInstall", 1, true))
                and not l:find("DAMN:log", 1, true) then
                installSenders[key] = (installSenders[key] or 0) + 1
            end
            if l:find("setDoorOpen", 1, true) and f.id ~= "damnlib" and f.id ~= "tsarslib" then
                doorSenders[key] = (doorSenders[key] or 0) + 1
            end
            if l:find("setPartModData", 1, true) then dataSenders[key] = (dataSenders[key] or 0) + 1 end
            if undecl(l):find(ANIM, 1, true) then animSenders[key] = (animSenders[key] or 0) + 1 end
        end
        local code = U.luaCode(src)
        for l in (code .. "\n"):gmatch("([^\n]*)\n") do
            if undecl(l):find("processConfig%s*%(") then v1[#v1 + 1] = key end
        end
        local _, n = code:gsub("processConfigV2%s*%(", "")
        if n > 0 and f.id ~= "damnlib" then calls[key] = { n = n, rel = rel } end
    end
    local function same(t, exp)
        local a, b = {}, {}
        for k, n in pairs(t) do a[#a + 1] = k .. "=" .. n end
        for k, n in pairs(exp) do b[#b + 1] = k .. "=" .. n end
        table.sort(a)
        table.sort(b)
        return table.concat(a, ", ") == table.concat(b, ", "), table.concat(a, ", ")
    end
    local ok, now = same(installSenders, INSTALL_SENDERS)
    check("前提：送 " .. INSTALL .. " 的地方只有已知的檔、行數不變", ok)
    if not ok then rawPrint("        現在：" .. now) end
    ok, now = same(doorSenders, DOOR_SENDERS)
    check("前提：直接送 setDoorOpen 的地方（不含 damnlib、tsarslib）只有已知的檔", ok)
    if not ok then rawPrint("        現在：" .. now) end
    ok, now = same(dataSenders, { [GATE] = 1, ["damnlib server/commands/damn_data.lua"] = 1 })
    check("前提：沒有 MOD 送 setPartModData（只有 Vehicle Manager 閘門與 damnlib 處理器自己）", ok)
    if not ok then rawPrint("        現在：" .. now) end
    ok, now = same(animSenders, ANIM_SENDERS)
    check("前提：寫到 " .. ANIM .. " 的地方只有 damnlib 開關門的 kludge 與分派", ok)
    if not ok then rawPrint("        現在：" .. now) end
    check("前提：沒有車用 v1 的 processConfig", #v1 == 0)
    for _, k in ipairs(v1) do rawPrint("        " .. k) end
    check("前提：掃描只略過宣告名稱，同一行的轉送照算", not undecl("function DAMN.ServerHandlers." .. ANIM .. "(player, args)"):find(ANIM, 1, true)
        and undecl("function M.f(p, a) DAMN.ServerHandlers." .. ANIM .. "(p, a) end"):find(ANIM, 1, true) ~= nil
        and undecl("local function f(p, a) sendClientCommand(p, 'x', '" .. ANIM .. "', a) end"):find(ANIM, 1, true) ~= nil)

    -- 收集各車的零件設定：processConfigV2 換成記錄；設定之後的程式用到這些表，出錯也不影響已收到的設定
    local noop = function() end
    local keys, kinds, short = {}, {}, {}
    SWAP_COUNT = 0
    local sorted = {}
    for key in pairs(calls) do sorted[#sorted + 1] = key end
    table.sort(sorted)
    for _, key in ipairs(sorted) do
        local c = calls[key]
        local seen = 0
        local env = setmetatable({ require = noop, print = noop,
            DAMN = { log = noop, Parts = { processConfigV2 = function(_, ns, config)
                seen = seen + 1
                for partNS, cfg in pairs(config or {}) do
                    CONFIGS[#CONFIGS + 1] = { key = key .. " " .. tostring(ns) .. "." .. tostring(partNS), cfg = cfg }
                    for k in pairs(cfg) do keys[k] = true end
                    if cfg.piggybackPartsReplacements then SWAP_CFG, SWAP_COUNT = { key = key, cfg = cfg }, SWAP_COUNT + 1 end
                    local d = cfg.default
                    if d ~= nil then
                        local kind = (d == "first" or d == "random" or d == "trve_random") and d or type(d)
                        kinds[kind] = (kinds[kind] or 0) + 1
                    end
                end
            end } },
            Events = setmetatable({}, { __index = function() return { Add = noop, Remove = noop } end }) }, { __index = _G })
        local fn = load(U.readFile(files[c.rel].path), "@" .. files[c.rel].path, "t", env)
        if fn then pcall(fn) end
        if seen ~= c.n then short[#short + 1] = key .. "：" .. seen .. "/" .. c.n end
    end
    table.sort(CONFIGS, function(a, b) return a.key < b.key end)
    check("前提：每個呼叫 processConfigV2 的地方都收到設定", #short == 0)
    for _, s in ipairs(short) do rawPrint("        " .. s) end
    local k = {}
    for name in pairs(keys) do k[#k + 1] = name end
    table.sort(k)
    check("前提：零件設定只用到已知的欄位（" .. CONFIG_KEYS .. "）", table.concat(k, ",") == CONFIG_KEYS)
    if table.concat(k, ",") ~= CONFIG_KEYS then rawPrint("        現在：" .. table.concat(k, ",")) end
    check("前提：default 只有 first、random、trve_random 與物品名（字串）",
        next(kinds) ~= nil and (function() for kind in pairs(kinds) do
            if kind ~= "first" and kind ~= "random" and kind ~= "trve_random" and kind ~= "string" then return false end
        end return true end)())
    local swapsOk = SWAP_COUNT == 1 and SWAP_CFG.key:find("^93fordF350 ") ~= nil
    if swapsOk then
        local n = 0
        for old, new in pairs(SWAP_CFG.cfg.piggybackPartsReplacements) do
            n = n + 1
            swapsOk = swapsOk and SWAPS[old] == new
        end
        swapsOk = swapsOk and n == 3
    end
    check("前提：舊物品替換表只有 93fordF350 一筆、3 對", swapsOk)

    local parts, kludge, server = SRC["shared/DAMN_Parts.lua"], SRC["shared/Kludges/VanillaDoorAnimationSync.lua"], SRC["server/DAMN_Server.lua"]
    local bc = SRC["shared/DAMN_BackCompat.lua"]
    local now2 = {
        processDefaults = hash(block(parts, "function DAMN.Parts:processDefaults(")),
        partIsMissing = hash(block(parts, "function DAMN.Parts:partIsMissing(")),
        syncAppliesToPart = hash(block(kludge, "local function syncAppliesToPart(")),
        dispatcher = hash(block(server, "Events.OnClientCommand.Add(")),
        -- 補丁唯讀 mule 零件上的舊旗標：mule 清單與讀法
        backCompatGetModData = hash(block(bc, 'DAMN.BackCompat["muleParts"]')),
        getMulePart = hash(block(bc, "function DAMN.BackCompat:getMulePart(")),
    }
    for name, h in pairs(now2) do
        check("前提：上游 " .. name .. " 的內容不變", HASHES[name] == h)
        if HASHES[name] ~= h then rawPrint("        現在：" .. h) end
    end
end

-- ===== 假引擎 =====
local handlers, printed, active, side, now, vehicles, sent, online, seed, clientPlayer
local monoShift = 0 -- 單調時鐘＝系統時鐘＋這個差；測系統時鐘被校時時只改 now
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
    end, Remove = function() end }
end })
local function fire(name, ...) for _, fn in ipairs(handlers[name] or {}) do fn(...) end end
local function count(name) return #(handlers[name] or {}) end
function isClient() return side == "client" end
function isServer() return side == "server" end
function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
function getVehicleById(id)
    assert(type(id) == "number", "expected argument of type int") -- Kahlua 呼叫 Java 前的型別檢查（LuaManager.getVehicleById(int)）
    return vehicles[id]
end
function getTimestampMs() return now end
GameTime = { getServerTimeMills = function() return now + monoShift end }
Vector2f = { new = function() return {} end }
function instanceof(o, class) return type(o) == "table" and o.class == class end
function require() return true end
VehicleUtils = { callLua = function() end }
local function jlist(t)
    return { size = function() return #t end, get = function(_, i) return t[i + 1] end, isEmpty = function() return #t == 0 end }
end
function getOnlinePlayers() return jlist(online) end
function sendServerCommand(p, module, command, args) sent[#sent + 1] = { p = p, module = module, command = command, args = args } end
local function rand(n)
    seed = (seed * 1103515245 + 12345) % 2147483648
    return seed % n
end
function ZombRand(n) return rand(n) end
function ZombRandBetween(a, b) return a + rand(b - a) end
function getPlayer() return clientPlayer end
local itemError
function instanceItem(t)
    if itemError == t then error("instanceItem failed") end
    if not t:find(".", 1, true) then t = "Base." .. t end
    return { type = t, getFullType = function(self) return self.type end }
end
local function copy(t)
    if type(t) ~= "table" then return t end
    local c = {}
    for k, v in pairs(t) do c[k] = copy(v) end
    return c
end
-- 客戶端送出：照網路複製一份，在伺服器那側觸發 OnClientCommand
function sendClientCommand(p, module, command, args)
    local was = side
    side = "server"
    fire("OnClientCommand", module, command, p, copy(args))
    side = was
end
-- 原版的開關門動作（只留 damnlib kludge 包的三個函式）
local function newAction() return { start = function() end, perform = function() end, stop = function() end } end

local function newItem(t) return { type = t, getFullType = function(self) return self.type end } end
-- specs：{ id, types＝可裝的物品（nil＝空清單）, install＝false 時沒有 install 表, item＝裝著的物品, door＝true 時是門 }
local function newVehicle(id, script, specs, x, y, z)
    local v = { parts = {}, order = {}, modData = {}, class = "BaseVehicle", x = x or 100, y = y or 100, z = z or 0 }
    function v:getId() return id end
    function v:getSqlId() return id end
    function v:getScript() return { getFullName = function() return script end } end
    function v:getPartById(pid) return self.parts[pid] end
    function v:getPartCount() return #self.order end
    function v:getPartByIndex(i) return self.order[i + 1] end
    function v:getModData() return self.modData end
    function v:transmitModData() end
    function v:transmitPartItem() end
    function v:transmitPartCondition() end
    function v:transmitPartModData() end
    function v:getX() return self.x end
    function v:getY() return self.y end
    function v:getZ() return self.z end
    v.floor = math.floor(v.z) -- postupdate 寫的格子（getMovingSquare）的樓層；nil＝剛載入還沒 postupdate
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
        local ax, ay = math.abs(px - self.x), math.abs(py - self.y)
        if ax <= 1 and ay <= 1 then
            local d = math.min(1 - ax, 1 - ay)
            return d * d
        end
        local dx, dy = math.max(ax - 1, 0), math.max(ay - 1, 0)
        return dx * dx + dy * dy
    end
    for _, s in ipairs(specs) do
        local part = { types = s.types or {}, install = s.install ~= false and {} or nil, item = s.item and newItem(s.item),
            modData = {}, door = s.door and { open = false } or nil, cond = 100 }
        function part:getId() return s.id end
        function part:getItemType() return jlist(self.types) end
        function part:getTable(name) return name == "install" and self.install or nil end
        function part:getInventoryItem() return self.item end
        function part:setInventoryItem(item) self.item = item end
        function part:getModData() return self.modData end
        function part:getVehicle() return v end
        function part:getWheelIndex() return -1 end
        function part:getCondition() return self.cond end
        function part:setCondition(c) self.cond = c end
        function part:setRandomCondition() end
        function part:doInventoryItemStats() end
        function part:getMechanicSkillInstaller() return 0 end
        function part:setContainerContentAmount() end
        function part:getDoor()
            if not self.door then return nil end
            local d = self.door
            return { isOpen = function() return d.open end, setOpen = function(_, o) d.open = o end,
                isLocked = function() return false end, isLockBroken = function() return false end }
        end
        v.parts[s.id] = part
        v.order[#v.order + 1] = part
    end
    vehicles[id] = v
    return v
end
local function newPlayer(name, x, y, z)
    local p, id = { vehicle = nil, x = x or 100, y = y or 100, z = z or 0 }, #online + 1
    function p:getUsername() return name end
    function p:getDisplayName() return name end
    function p:getOnlineID() return id end
    function p:getVehicle() return self.vehicle end
    function p:getX() return self.x end
    function p:getY() return self.y end
    function p:getZ() return self.z end
    online[#online + 1] = p
    return p
end

local MUTATION
local function loadPatch()
    local source = U.readFile(PATCH)
    if MUTATION then
        for i = 1, #MUTATION, 2 do
            local from, to = MUTATION[i], MUTATION[i + 1]
            local s, e = source:find(from, 1, true)
            assert(s, "突變找不到原文：" .. from)
            source = source:sub(1, s - 1) .. to .. source:sub(e + 1)
        end
    end
    assert(load(source, "@" .. PATCH))()
end

-- opts.patch：true＝加補丁；opts.before＝補丁比上游先載入；opts.mods／side：啟用的 MOD 與哪一側（"sp"＝單機）；
-- opts.remove：上游少了哪個處理器（"initPartFn"、"vehicleIsManaged" 另外處理）
local up
local function reset(opts)
    opts = opts or {}
    handlers, printed, vehicles, sent, online, now, seed, itemError = {}, {}, {}, {}, {}, 1000000, opts.seed or 7, nil
    active = opts.mods or { damnlib = true, MinidoracatServerPatchFor42 = true }
    side = opts.side or "server"
    DAMN, MSP_DamnPartCommandGuard, KI5 = nil, nil, nil
    ISOpenVehicleDoor, ISCloseVehicleDoor = newAction(), newAction()
    if opts.patch and opts.before then loadPatch() end
    for _, f in ipairs(UPSTREAM) do assert(load(SRC[f], "@" .. LUA .. f))() end
    for _, name in ipairs(opts.remove or {}) do
        if name == "initPartFn" then DAMN.Parts.initPartFn = nil
        elseif name == "vehicleIsManaged" then DAMN.vehicleIsManaged = nil
        else DAMN.ServerHandlers[name] = nil end
    end
    up = { install = DAMN.ServerHandlers[INSTALL], anim = DAMN.ServerHandlers[ANIM], init = DAMN.Parts.initPartFn }
    if opts.patch and not opts.before then loadPatch() end
    fire("OnInitGlobalModData", true)
    side = "server"
end
-- 一組情境：上游原樣與加補丁各跑一次，回傳 { raw = 結果, patched = 結果 }
local function both(fn, opts)
    local out = {}
    for _, mode in ipairs({ "raw", "patched" }) do
        local o = copy(opts or {})
        o.patch = mode == "patched"
        reset(o)
        out[mode] = fn(mode)
    end
    return out
end

-- 伺服器載入車：每個 damnlib 零件跑 Init（補丁包裝過的 initPartFn）
local function serverLoad(v, cfgs)
    side = "server"
    for _, c in ipairs(cfgs) do DAMN.Parts:initPartFn(v, v:getPartById(c.partId), c, "NS", c.partId) end
end
-- 客戶端載入車：跑上游的 initPartFn（客戶端沒有伺服器補丁）
local function clientLoad(p, v, cfgs)
    side, clientPlayer = "client", p
    for _, c in ipairs(cfgs) do up.init(DAMN.Parts, v, v:getPartById(c.partId), c, "NS", c.partId) end
    side = "server"
end
-- 客戶端自己組的請求
local function send(p, command, args, module)
    side = "server"
    return pcall(fire, "OnClientCommand", module or "that_damn_lib", command, p, args)
end
local function install(p, v, part, item) return send(p, INSTALL, { _vehicleId = v and v:getId() or 999, part = part, item = item }) end
local function anim(p, v, part, animation)
    return send(p, ANIM, { vehicle = type(v) == "table" and v:getId() or v, part = part, animation = animation })
end
local function itemOf(v, pid) local it = v:getPartById(pid).item return it and it.type or "" end
local function rejected(name) return MSP_DamnPartCommandGuard and MSP_DamnPartCommandGuard.rejected[name] or 0 end
local function occupied(name) return MSP_DamnPartCommandGuard and MSP_DamnPartCommandGuard.occupied[name] or 0 end
local function broadcasts() return #sent end

-- 測試用的車：保險桿 first、側踏 指定物品、車頂架 random＋allowedForRandom、備胎槽沒有 default、輪胎裝著、
-- 擋泥板沒有可裝的物品、絞盤沒有 install 表、燈架只有 allowedForRandom（可裝清單是空的）
local CAR = "Base.TestCar"
local CFG = {
    first = { partId = "DAMNBumperFront", default = "first" },
    item = { partId = "DAMNSideSteps", default = "Base.SS2" },
    random = { partId = "DAMNRoofrack", default = "random", allowedForRandom = { "Base.R1", "Base.R2" } },
    none = { partId = "DAMNSpareTire" },
    tire = { partId = "TireFrontLeft", default = "first" },
    bare = { partId = "DAMNMudflaps", default = "first" },
    noInstall = { partId = "DAMNWinch", default = "Base.W1" },
    emptyList = { partId = "DAMNLightbar", default = "random", allowedForRandom = { "Base.L1" } },
}
local ALL = { CFG.first, CFG.item, CFG.random, CFG.none, CFG.tire, CFG.bare, CFG.noInstall, CFG.emptyList }
local function car(id, opts)
    opts = opts or {}
    return newVehicle(id or 1, opts.script or CAR, {
        { id = "DAMNBumperFront", types = { "Base.BF1", "Base.BF2" }, item = opts.bumper },
        { id = "DAMNSideSteps", types = { "Base.SS1", "Base.SS2" } },
        { id = "DAMNRoofrack", types = { "Base.R1", "Base.R2", "Base.R3" } },
        { id = "DAMNSpareTire", types = { "Base.ST1" }, item = opts.spare },
        { id = "TireFrontLeft", types = { "Base.T1", "Base.T2" }, item = opts.tire or "Base.T1" },
        { id = "DAMNMudflaps", types = {} },
        { id = "DAMNWinch", types = { "Base.W1" }, install = false },
        { id = "DAMNLightbar", types = {} },
        { id = "FrontDoorLeft", types = { "Base.Door1" }, item = "Base.Door1", door = true },
        { id = "TrunkDoor", types = { "Base.Trunk1" }, item = "Base.Trunk1", door = true },
        { id = "EngineDoor", types = { "Base.Hood1" }, item = "Base.Hood1", door = true },
        { id = "Engine", types = { "Base.Engine1" } },
    }, opts.x, opts.y, opts.z)
end

local function suite()
    local r, v, a, b

    -- 1. 前提：上游原樣照收
    reset()
    v = car()
    a = newPlayer("alice", 300, 300)
    install(a, v, "DAMNBumperFront", "Base.Katana")
    check("前提：上游分派仍把 that_damn_lib." .. INSTALL .. " 交給處理器，照裝客戶端給的物品", itemOf(v, "DAMNBumperFront") == "Base.Katana")
    anim(a, v, "Engine", "Bogus")
    check("前提：上游 " .. ANIM .. " 對受管的車照轉發給每個線上玩家（不受管的車在 serverLoad 前不轉發）", broadcasts() == 0)
    serverLoad(v, ALL)
    anim(a, v, "Engine", "Bogus")
    check("前提：伺服器 Init 後車變成受管，上游照轉發任何零件與動畫名", broadcasts() == 1 and sent[1].args.animation == "Bogus")

    -- 2. 安裝
    for _, before in ipairs({ false, true }) do
        reset({ patch = true, before = before })
        local g = MSP_DamnPartCommandGuard
        local tag = before and "（補丁先載入）" or "（上游先載入）"
        check("安裝" .. tag .. "：OnInitGlobalModData 時包上兩個處理器與 initPartFn、印一行 installed",
            g ~= nil and DAMN.ServerHandlers[INSTALL] == g.wrapper[INSTALL] and DAMN.ServerHandlers[ANIM] == g.wrapper[ANIM]
            and DAMN.Parts.initPartFn == g.wrapper.initPartFn and g.original[INSTALL] == up.install and g.original[ANIM] == up.anim
            and g.original.initPartFn == up.init and #printed == 1 and printedMatching("part command guard installed") == 1)
    end
    local g = MSP_DamnPartCommandGuard
    fire("OnInitGlobalModData", false)
    check("安裝：再觸發一次不重包", MSP_DamnPartCommandGuard == g and DAMN.ServerHandlers[INSTALL] == g.wrapper[INSTALL] and #printed == 1)
    DAMN.ServerHandlers[INSTALL] = up.install
    fire("OnInitGlobalModData", false)
    g = MSP_DamnPartCommandGuard
    check("安裝：上游 reload 換回一個處理器時重包，原函式不變成自己的包裝",
        g.original[INSTALL] == up.install and g.original[ANIM] == up.anim and g.original.initPartFn == up.init
        and DAMN.ServerHandlers[INSTALL] == g.wrapper[INSTALL] and DAMN.ServerHandlers[ANIM] == g.wrapper[ANIM])
    reset({ patch = true, mods = { MinidoracatServerPatchFor42 = true } })
    check("上游沒啟用：不註冊事件、不設全域、不印", count("OnInitGlobalModData") == 0 and MSP_DamnPartCommandGuard == nil and #printed == 0)
    reset({ patch = true, mods = { ["\\damnlib"] = true } })
    check("上游以 \\damnlib 寫法啟用也安裝", MSP_DamnPartCommandGuard ~= nil)
    reset({ patch = true, side = "sp" })
    check("單機（不是伺服器）不安裝", count("OnInitGlobalModData") == 0 and MSP_DamnPartCommandGuard == nil
        and DAMN.ServerHandlers[INSTALL] == up.install)
    reset({ patch = true, remove = { ANIM } })
    check("上游少了 " .. ANIM .. "：另一個照包、印 NOT installed", DAMN.ServerHandlers[INSTALL] == MSP_DamnPartCommandGuard.wrapper[INSTALL]
        and DAMN.ServerHandlers[ANIM] == nil and printedMatching("NOT installed for " .. ANIM) == 1)
    reset({ patch = true, remove = { INSTALL } })
    check("上游少了 " .. INSTALL .. "：另一個照包、不包 initPartFn", DAMN.ServerHandlers[ANIM] == MSP_DamnPartCommandGuard.wrapper[ANIM]
        and DAMN.ServerHandlers[INSTALL] == nil and DAMN.Parts.initPartFn == up.init and printedMatching("NOT installed for " .. INSTALL) == 1)
    fire("OnInitGlobalModData", false)
    check("上游少了 " .. INSTALL .. "：再觸發一次不重包、不重印", #printed == 2 and DAMN.Parts.initPartFn == up.init
        and DAMN.ServerHandlers[ANIM] == MSP_DamnPartCommandGuard.wrapper[ANIM] and MSP_DamnPartCommandGuard.original[ANIM] == up.anim)
    reset({ patch = true, remove = { "vehicleIsManaged" } })
    check("上游少了 vehicleIsManaged：不包 " .. ANIM, DAMN.ServerHandlers[ANIM] == up.anim
        and printedMatching("NOT installed for " .. ANIM .. ": DAMN.vehicleIsManaged missing") == 1)
    fire("OnInitGlobalModData", false)
    check("上游少了 vehicleIsManaged：再觸發一次不重包、不重印", #printed == 2 and DAMN.ServerHandlers[ANIM] == up.anim
        and MSP_DamnPartCommandGuard.original[INSTALL] == up.install)
    reset({ patch = true, remove = { "initPartFn" } })
    v = car()
    a = newPlayer("alice")
    -- 上游 initPartFn 不在：客戶端那側沒有上游流程可跑，直接送上游會送的請求
    install(a, v, "DAMNBumperFront", "Base.BF1")
    check("上游少了 initPartFn：" .. INSTALL .. " 照包、全部拒絕", printedMatching("initPartFn missing") == 1
        and itemOf(v, "DAMNBumperFront") == "" and rejected("alice") == 1)
    reset({ patch = true, remove = { INSTALL, ANIM, "initPartFn" } })
    check("上游三個都不在：照樣印兩行 NOT installed", MSP_DamnPartCommandGuard ~= nil and #printed == 2
        and printedMatching("NOT installed for " .. INSTALL) == 1 and printedMatching("NOT installed for " .. ANIM) == 1)
    fire("OnInitGlobalModData", false)
    check("上游三個都不在：再觸發一次不重印", #printed == 2)
    DAMN, MSP_DamnPartCommandGuard, printed = nil, nil, {}
    local okNoDamn = pcall(fire, "OnInitGlobalModData", false)
    check("DAMN 表不在：不丟錯誤、印兩行 NOT installed", okNoDamn and printedMatching("NOT installed") == 2)
    -- 裝好後上游 reload 把 initPartFn 拿掉：重包，舊的設定不再用
    reset({ patch = true })
    v = car()
    a = newPlayer("alice")
    serverLoad(v, ALL)
    DAMN.Parts.initPartFn = nil
    fire("OnInitGlobalModData", false)
    install(a, v, "DAMNBumperFront", "Base.BF1")
    check("裝好後 initPartFn 不見了：重包、舊設定不再用，全部拒絕", printedMatching("initPartFn missing") == 1
        and itemOf(v, "DAMNBumperFront") == "" and rejected("alice") == 1)
    -- 裝好後上游 reload 拿掉包裝依賴的函式：這次不包的欄位換回原函式（舊包裝會呼叫不在的函式）；補回後只包一層
    reset({ patch = true })
    local managedFn = DAMN.vehicleIsManaged
    DAMN.vehicleIsManaged = nil
    fire("OnInitGlobalModData", false)
    check("裝好後 vehicleIsManaged 不見了：" .. ANIM .. " 換回原函式", DAMN.ServerHandlers[ANIM] == up.anim
        and DAMN.ServerHandlers[INSTALL] == MSP_DamnPartCommandGuard.wrapper[INSTALL])
    DAMN.vehicleIsManaged = managedFn
    fire("OnInitGlobalModData", false)
    check("vehicleIsManaged 補回：" .. ANIM .. " 再包一層", DAMN.ServerHandlers[ANIM] == MSP_DamnPartCommandGuard.wrapper[ANIM]
        and MSP_DamnPartCommandGuard.original[ANIM] == up.anim)
    reset({ patch = true })
    DAMN.ServerHandlers[INSTALL] = nil
    fire("OnInitGlobalModData", false)
    local initRestored = DAMN.Parts.initPartFn == up.init
    DAMN.ServerHandlers[INSTALL] = up.install
    fire("OnInitGlobalModData", false)
    g = MSP_DamnPartCommandGuard
    check("裝好後 " .. INSTALL .. " 不見了：initPartFn 換回原函式，補回後只包一層", initRestored
        and g.original.initPartFn == up.init and DAMN.Parts.initPartFn == g.wrapper.initPartFn
        and g.original[INSTALL] == up.install and DAMN.ServerHandlers[INSTALL] == g.wrapper[INSTALL])
    -- 重包時沿用已記下的設定：先載入車、上游 reload 換掉一個處理器再重包，之後的合法補裝照裝
    reset({ patch = true })
    v = car()
    a = newPlayer("alice")
    serverLoad(v, ALL)
    DAMN.ServerHandlers[INSTALL] = up.install
    fire("OnInitGlobalModData", false)
    install(a, v, "DAMNBumperFront", "Base.BF1")
    check("重包後沿用已記下的設定：合法補裝照裝", itemOf(v, "DAMNBumperFront") == "Base.BF1" and rejected("alice") == 0)
    -- 別的 MOD 包在本補丁外層，之後又重包：舊包裝直接交給它包住的函式，合法請求照裝、不重複記數
    reset({ patch = true })
    v = car()
    a = newPlayer("alice", 100, 100)
    a.vehicle = v
    local old = {}
    for _, name in ipairs({ INSTALL, ANIM }) do
        local inner = DAMN.ServerHandlers[name]
        old[name] = inner
        DAMN.ServerHandlers[name] = function(p, args) return inner(p, args) end
    end
    local initInner = DAMN.Parts.initPartFn
    DAMN.Parts.initPartFn = function(...) return initInner(...) end
    fire("OnInitGlobalModData", false)
    serverLoad(v, ALL)
    clientLoad(a, v, ALL)
    local sentBefore = broadcasts()
    for _ = 1, 8 do anim(a, v, "FrontDoorLeft", "Close") end
    install(a, v, "DAMNSpareTire", "Base.ST1")
    check("外層有別的包裝時重包：合法補裝照裝、動畫 8 筆照轉發、拒絕只記一次", itemOf(v, "DAMNBumperFront") == "Base.BF1"
        and itemOf(v, "DAMNSideSteps") == "Base.SS2" and broadcasts() - sentBefore == 8 and rejected("alice") == 1)
    -- 別的 MOD 之後把它存的函式（本補丁上一次的包裝）放回表上：舊包裝自己當入口時照樣檢查
    for _, name in ipairs({ INSTALL, ANIM }) do DAMN.ServerHandlers[name] = old[name] end
    local b = newPlayer("bob", 100, 100)
    b.vehicle = v
    sentBefore = broadcasts()
    for _ = 1, 9 do anim(b, v, "FrontDoorLeft", "Close") end
    install(b, v, "DAMNSpareTire", "Base.ST1")
    check("別的 MOD 放回舊包裝：它當入口時照樣檢查（動畫限速、補裝拒絕；兩人在線，各收 8 筆）", broadcasts() - sentBefore == 16
        and rejected("bob") == 2 and itemOf(v, "DAMNSpareTire") == "")

    -- 3. 合法流程：正式服每個有 default 的零件設定，上游客戶端產生的請求原樣與補丁結果相同、補丁不拒絕
    local bad, installs, kinds = {}, 0, {}
    for i, c in ipairs(CONFIGS) do
        if c.cfg.default then
            for s = 1, 3 do
                r = both(function()
                    local vv = newVehicle(1, "Base.Sweep", { { id = c.cfg.partId, types = { "Base.T1", "Base.T2" } } })
                    local p = newPlayer("alice")
                    serverLoad(vv, { c.cfg })
                    clientLoad(p, vv, { c.cfg })
                    return { item = itemOf(vv, c.cfg.partId), flag = vv.modData["defaultPartSet_" .. c.cfg.partId], rej = rejected("alice") }
                end, { seed = i * 10 + s })
                if r.raw.item ~= r.patched.item or r.raw.flag ~= r.patched.flag or r.patched.rej ~= 0 then
                    bad[#bad + 1] = c.key .. " 原樣 " .. r.raw.item .. "／補丁 " .. r.patched.item .. "（拒絕 " .. r.patched.rej .. "）"
                end
                if r.patched.item ~= "" then
                    installs = installs + 1
                    kinds[c.cfg.default] = true
                end
            end
        end
    end
    check("合法流程：正式服 " .. #CONFIGS .. " 個零件設定（有 default 的各跑 3 個種子）原樣與補丁裝上相同物品、補丁不拒絕",
        #bad == 0 and installs > 0 and kinds.first and kinds.random and kinds.trve_random)
    if not quiet then for k = 1, math.min(5, #bad) do rawPrint("        " .. bad[k]) end end

    -- 多個零件、物品名不帶模組名（上游 default 可能寫成 "86chevyCUCVBullbarFrontA"）
    r = both(function()
        local vv = car()
        local p = newPlayer("alice")
        local cfgs = { CFG.first, CFG.item, CFG.random, CFG.none, CFG.tire, CFG.bare, { partId = "Engine", default = "Engine1" } }
        vv:getPartById("Engine").types = { "Engine1" }
        serverLoad(vv, cfgs)
        clientLoad(p, vv, cfgs)
        return { bf = itemOf(vv, "DAMNBumperFront"), ss = itemOf(vv, "DAMNSideSteps"), rf = itemOf(vv, "DAMNRoofrack"),
            eng = itemOf(vv, "Engine"), rej = rejected("alice"), occ = occupied("alice") }
    end)
    check("合法流程：一台車多個零件（含物品名不帶模組名）原樣與補丁相同、補丁不拒絕", r.raw.bf == "Base.BF1" and r.raw.ss == "Base.SS2"
        and r.raw.rf ~= "" and r.raw.eng == "Base.Engine1" and r.patched.bf == r.raw.bf and r.patched.ss == r.raw.ss
        and r.patched.rf == r.raw.rf and r.patched.eng == r.raw.eng and r.patched.rej == 0 and r.patched.occ == 0)

    -- 4. 補過一次的槽：拆空後再送
    r = both(function()
        local vv = car()
        local p = newPlayer("alice")
        serverLoad(vv, ALL)
        clientLoad(p, vv, ALL)
        vv:getPartById("DAMNBumperFront").item = nil
        install(p, vv, "DAMNBumperFront", "Base.BF1")
        return { bf = itemOf(vv, "DAMNBumperFront"), rej = rejected("alice") }
    end)
    check("補過的槽拆空後再送：原樣再裝一次、補丁拒絕", r.raw.bf == "Base.BF1" and r.patched.bf == "" and r.patched.rej == 1
        and printedMatching("already handled Base.TestCar DAMNBumperFront") == 1)
    -- 舊車：伺服器 Init 時槽有物品、或車上已有上游的旗標
    r = both(function()
        local vv = car(1, { bumper = "Base.BF2" })
        vv.modData["defaultPartSet_DAMNSideSteps"] = "true"
        local p = newPlayer("alice")
        serverLoad(vv, ALL)
        vv:getPartById("DAMNBumperFront").item = nil
        install(p, vv, "DAMNBumperFront", "Base.BF1")
        install(p, vv, "DAMNSideSteps", "Base.SS2")
        install(p, vv, "DAMNRoofrack", "Base.R1")
        install(p, vv, "DAMNRoofrack", "Base.R1")
        local rf = itemOf(vv, "DAMNRoofrack")
        vv:getPartById("DAMNRoofrack").item = nil
        install(p, vv, "DAMNRoofrack", "Base.R2")
        return { bf = itemOf(vv, "DAMNBumperFront"), ss = itemOf(vv, "DAMNSideSteps"), rf = rf, rf2 = itemOf(vv, "DAMNRoofrack"),
            rej = rejected("alice"), occ = occupied("alice"), mark = vv:getPartById("DAMNSpareTire").modData[MARK] }
    end)
    check("舊車：Init 時裝著東西的槽、有旗標的槽不能補；沒處理過的空槽補一次就鎖", r.raw.bf == "Base.BF1" and r.raw.ss == "Base.SS2"
        and r.patched.bf == "" and r.patched.ss == "" and r.patched.rf == "Base.R1" and r.patched.rf2 == "" and r.patched.rej == 3
        and r.patched.occ == 1)
    check("Init：沒有 default 的零件不碰 modData", r.patched.mark == nil)
    -- 舊車：旗標還在 mule 零件上（這台是 Engine；上游收到這台車的指令時才複製到車身）；搬過的記號客戶端改得到，不看
    r = both(function()
        local out = {}
        for i, migrated in ipairs({ false, true }) do
            local vv = car(i)
            vv:getPartById("Engine").modData["defaultPartSet_DAMNSideSteps"] = "true"
            vv.modData.damnlib_migrated = migrated or nil
            local p = newPlayer("alice" .. i)
            serverLoad(vv, ALL)
            install(p, vv, "DAMNSideSteps", "Base.SS2")
            out[i] = itemOf(vv, "DAMNSideSteps") .. "/" .. rejected("alice" .. i)
        end
        out.log = printedMatching("could not record part defaults")
        return out
    end)
    check("舊車：旗標在 mule 零件上的槽（含車身被改成已搬過），原樣照裝、補丁拒絕、沒有讀取錯誤", r.raw[1] == "Base.SS2/0"
        and r.raw[2] == "Base.SS2/0" and r.patched[1] == "/1" and r.patched[2] == "/1" and r.patched.log == 0)
    -- 讀不到舊車資料（上游拿掉 BackCompat、或讀的時候出錯）：照上游原樣補一次（MP 客戶端本來就不讀舊車資料），印一行
    for i, how in ipairs({ "missing", "throws", "not a table" }) do
        reset({ patch = true })
        local back = DAMN.BackCompat
        if how == "missing" then DAMN.BackCompat = nil
        elseif how == "throws" then DAMN.BackCompat = { getModData = function() error("boom") end }
        else DAMN.BackCompat = { getModData = function() return "x" end } end
        local vv = car(i)
        local p = newPlayer("carol" .. i)
        serverLoad(vv, ALL)
        DAMN.BackCompat = back
        install(p, vv, "DAMNSideSteps", "Base.SS2")
        check("讀不到舊車資料（" .. how .. "）：空槽照上游原樣補、不算拒絕，印一行", itemOf(vv, "DAMNSideSteps") == "Base.SS2"
            and rejected("carol" .. i) == 0 and printedMatching("could not record part defaults") == 1)
    end

    -- 5. 槽裡有東西：不換、不算拒絕、不印
    r = both(function()
        local vv = car(1, { bumper = "Base.BF2" })
        local p = newPlayer("alice")
        serverLoad(vv, ALL)
        install(p, vv, "DAMNBumperFront", "Base.BF1")
        install(p, vv, "TireFrontLeft", "Base.T2")
        install(p, vv, "FrontDoorLeft", "Base.Katana")
        return { bf = itemOf(vv, "DAMNBumperFront"), tire = itemOf(vv, "TireFrontLeft"), door = itemOf(vv, "FrontDoorLeft"),
            rej = rejected("alice"), occ = occupied("alice"), lines = #printed }
    end)
    check("槽裡有東西：原樣換掉；補丁不換、計 occupied、不算拒絕、不印", r.raw.bf == "Base.BF1" and r.raw.tire == "Base.T2"
        and r.raw.door == "Base.Katana" and r.patched.bf == "Base.BF2" and r.patched.tire == "Base.T1" and r.patched.door == "Base.Door1"
        and r.patched.rej == 0 and r.patched.occ == 3 and r.patched.lines == 1)
    -- 兩個客戶端同時載入同一台新車：先到的留下
    r = both(function()
        local vv = car()
        local p, q = newPlayer("alice"), newPlayer("bob")
        serverLoad(vv, ALL)
        install(p, vv, "DAMNRoofrack", "Base.R1")
        install(q, vv, "DAMNRoofrack", "Base.R2")
        return { rf = itemOf(vv, "DAMNRoofrack"), rej = rejected("bob"), occ = occupied("bob") }
    end)
    check("兩個客戶端同時補同一個槽：原樣後到的換掉；補丁先到的留下、後到的不算拒絕", r.raw.rf == "Base.R2" and r.patched.rf == "Base.R1"
        and r.patched.rej == 0 and r.patched.occ == 1)
    -- 另一個客戶端先送了旗標（trve_random 沒抽到零件），這個客戶端的補裝照收
    r = both(function()
        local vv = car()
        local p, q = newPlayer("alice"), newPlayer("bob")
        serverLoad(vv, ALL)
        send(q, "setVehicleData", { _vehicleId = 1, defaultPartSet_DAMNRoofrack = "true" })
        install(p, vv, "DAMNRoofrack", "Base.R2")
        return { rf = itemOf(vv, "DAMNRoofrack"), rej = rejected("alice") }
    end)
    check("別的客戶端先送旗標：補丁判斷時不看旗標，這筆照收", r.raw.rf == "Base.R2" and r.patched.rf == "Base.R2" and r.patched.rej == 0)

    -- 6. 舊物品替換（93fordF350 的真設定）
    local F350 = "Base.93fordF350"
    local function f350(id, script, trunk, lids)
        return newVehicle(id, script or F350, {
            { id = SWAP_CFG.cfg.partId, types = { "Base.Armor1" } },
            { id = "TrunkDoor", types = { "Base.utilityBoxTrunkDoor2" }, item = trunk or "Base.93fordF350utilityTrunkDoor2", door = true },
            { id = "DAMNUtilityLids", types = { "Base.utilityBoxStorageLids2" }, item = lids or "Base.93fordF350utilityStorageLids2" },
        })
    end
    r = both(function()
        local vv = f350(1)
        local p = newPlayer("alice")
        serverLoad(vv, { SWAP_CFG.cfg })
        clientLoad(p, vv, { SWAP_CFG.cfg })
        return { trunk = itemOf(vv, "TrunkDoor"), lids = itemOf(vv, "DAMNUtilityLids"), rej = rejected("alice"), occ = occupied("alice") }
    end)
    check("舊物品替換：上游客戶端送的換新（含不是 damnlib 設定的零件）原樣與補丁相同", r.raw.trunk == "Base.utilityBoxTrunkDoor2"
        and r.raw.lids == "Base.utilityBoxStorageLids2" and r.patched.trunk == r.raw.trunk and r.patched.lids == r.raw.lids
        and r.patched.rej == 0 and r.patched.occ == 0)
    r = both(function()
        local vv = f350(1)
        local other = f350(2, "Base.TestCar")
        local p = newPlayer("alice")
        serverLoad(vv, { SWAP_CFG.cfg })
        install(p, vv, "TrunkDoor", "Base.utilityBoxStorageLids2")
        install(p, vv, "DAMNUtilityLids", "Base.Katana")
        install(p, other, "TrunkDoor", "Base.utilityBoxTrunkDoor2")
        install(p, vv, "TrunkDoor", "Base.utilityBoxTrunkDoor2")
        install(p, vv, "TrunkDoor", "Base.utilityBoxTrunkDoor2")
        return { trunk = itemOf(vv, "TrunkDoor"), lids = itemOf(vv, "DAMNUtilityLids"), other = itemOf(other, "TrunkDoor"),
            occ = occupied("alice") }
    end)
    check("舊物品替換：表內另一條、表外物品、沒有替換表的車種都不換；對的換一次，之後不再換", r.raw.lids == "Base.Katana"
        and r.patched.trunk == "Base.utilityBoxTrunkDoor2" and r.patched.lids == "Base.93fordF350utilityStorageLids2"
        and r.patched.other == "Base.93fordF350utilityTrunkDoor2" and r.patched.occ == 4)

    -- 7. 物品要是上游會選的
    r = both(function()
        local vv = car()
        local p = newPlayer("alice")
        serverLoad(vv, ALL)
        install(p, vv, "DAMNBumperFront", "Base.BF2")
        install(p, vv, "DAMNSideSteps", "Base.SS1")
        install(p, vv, "DAMNRoofrack", "Base.R3")
        install(p, vv, "DAMNMudflaps", "Base.MF1")
        install(p, vv, "DAMNBumperFront", "Base.Katana")
        install(p, vv, "DAMNWinch", "Base.W1")
        install(p, vv, "DAMNLightbar", "Base.L1")
        local out = { bf = itemOf(vv, "DAMNBumperFront"), ss = itemOf(vv, "DAMNSideSteps"), rf = itemOf(vv, "DAMNRoofrack"),
            mf = itemOf(vv, "DAMNMudflaps"), wn = itemOf(vv, "DAMNWinch"), lb = itemOf(vv, "DAMNLightbar"), rej = rejected("alice") }
        install(p, vv, "DAMNRoofrack", "Base.R2")
        install(p, vv, "DAMNSideSteps", "Base.SS2")
        out.rf2, out.ss2 = itemOf(vv, "DAMNRoofrack"), itemOf(vv, "DAMNSideSteps")
        return out
    end)
    check("物品驗證：first 送第二個、指定物品送另一個候選、allowedForRandom 外的、候選外的物品都拒絕；"
        .. "沒有可裝物品、沒有 install 表、只有 allowedForRandom 的空槽上游客戶端不送，補丁也拒絕",
        r.raw.bf == "Base.Katana" and r.raw.ss == "Base.SS1" and r.raw.mf == "Base.MF1" and r.raw.wn == "Base.W1"
        and r.raw.lb == "Base.L1" and r.patched.bf == "" and r.patched.ss == "" and r.patched.rf == "" and r.patched.mf == ""
        and r.patched.wn == "" and r.patched.lb == "" and r.patched.rej == 7
        and printedMatching("item not offered for Base.TestCar DAMNBumperFront") == 1)
    check("物品驗證：被拒的不佔名額，之後送對的照收", r.patched.rf2 == "Base.R2" and r.patched.ss2 == "Base.SS2")

    -- 8. 零件範圍
    reset({ patch = true })
    v = car()
    local other = car(2, { script = "Base.OtherCar" })
    a = newPlayer("alice")
    serverLoad(v, ALL)
    serverLoad(other, { { partId = "DAMNBumperFront", default = "Base.BF2" } })
    local unseen = car(3, { script = "Base.NeverLoaded" })
    install(a, v, "DAMNSpareTire", "Base.ST1")
    install(a, unseen, "DAMNBumperFront", "Base.BF2")
    install(a, other, "DAMNBumperFront", "Base.BF1")
    install(a, v, "Nope", "Base.BF1")
    check("零件範圍：沒有 default 的槽、伺服器沒 Init 過的車種、別的車種的設定、不存在的零件都拒絕", itemOf(v, "DAMNSpareTire") == ""
        and itemOf(unseen, "DAMNBumperFront") == "" and itemOf(other, "DAMNBumperFront") == "" and rejected("alice") == 4
        and printedMatching("no default for Base.TestCar DAMNSpareTire") == 1)
    install(a, other, "DAMNBumperFront", "Base.BF2")
    install(a, v, "DAMNBumperFront", "Base.BF1")
    check("零件範圍：同一個零件 id 各車種各用自己的設定", itemOf(other, "DAMNBumperFront") == "Base.BF2"
        and itemOf(v, "DAMNBumperFront") == "Base.BF1")

    -- 9. 型別與偽造
    reset({ patch = true })
    v = car()
    a = newPlayer("alice")
    serverLoad(v, ALL)
    local ok1 = send(a, INSTALL, { part = "DAMNBumperFront", item = "Base.BF1" })
    local ok2 = send(a, INSTALL, { _vehicleId = 999, part = "DAMNBumperFront", item = "Base.BF1" })
    check("沒帶車、車不存在：交給上游、不算拒絕、不丟錯誤", ok1 and ok2 and rejected("alice") == 0)
    local oks = true
    for _, fake in ipairs({ false, 1, {} }) do
        oks = send(a, INSTALL, { _vehicle = fake, part = "DAMNBumperFront", item = "Base.BF1" }) and oks
    end
    check("偽造 _vehicle（false、數字、不是車的表）：拒絕、不丟錯誤", oks and rejected("alice") == 3
        and printedMatching(INSTALL .. " from alice: not a vehicle (1 total)") == 1)
    oks = install(a, v, 5, "Base.BF1") and install(a, v, "DAMNBumperFront", { "Base.BF1" }) and install(a, v, "DAMNBumperFront", nil)
    check("零件或物品不是字串：拒絕、不丟錯誤", oks and rejected("alice") == 6 and itemOf(v, "DAMNBumperFront") == "")

    -- 10. 記號
    reset({ patch = true })
    v = car()
    a = newPlayer("alice")
    serverLoad(v, ALL)
    v:getPartById("DAMNBumperFront").modData[MARK] = false
    install(a, v, "DAMNBumperFront", "Base.BF1")
    check("記號是 false 也算處理過", itemOf(v, "DAMNBumperFront") == "" and rejected("alice") == 1)
    itemError = "Base.SS2"
    local okErr = install(a, v, "DAMNSideSteps", "Base.SS2")
    itemError = nil
    install(a, v, "DAMNSideSteps", "Base.SS2")
    check("上游處理到一半出錯：記號已經寫了，不留第二次機會", not okErr and v:getPartById("DAMNSideSteps").modData[MARK] == true
        and itemOf(v, "DAMNSideSteps") == "" and rejected("alice") == 2)
    -- 記錄設定那段出錯：印一行，上游的 Init 照跑
    reset({ patch = true })
    local broken = car()
    broken.getScript = function() error("boom") end
    local remembered = 0
    local rememberPart = DAMN.Parts.rememberPart
    DAMN.Parts.rememberPart = function() remembered = remembered + 1 end
    serverLoad(broken, { CFG.first, CFG.item })
    DAMN.Parts.rememberPart = rememberPart
    check("記錄設定出錯：印一行、上游的 Init 照跑", remembered == 2 and printedMatching("could not record part defaults") == 1)

    -- 11. 門的動畫：合法流程（上游 kludge 的 start 與 perform 送出；cancel＝stop）
    local function doorAction(p, vv, pid, open, cancel)
        side, clientPlayer = "client", p
        local t = open and ISOpenVehicleDoor or ISCloseVehicleDoor
        local act = { character = p, vehicle = vv, part = vv:getPartById(pid) }
        t.start(act)
        if cancel then t.stop(act) else t.perform(act) end
        side = "server"
    end
    r = both(function()
        local vv = car()
        local p = newPlayer("alice", 100, 100)
        p.vehicle = vv
        local q = newPlayer("bob", 102.5, 100)
        newPlayer("carol", 500, 500)
        serverLoad(vv, ALL)
        doorAction(p, vv, "FrontDoorLeft", true)
        doorAction(q, vv, "FrontDoorLeft", false)
        doorAction(q, vv, "TrunkDoor", true)
        doorAction(p, vv, "FrontDoorLeft", true, true)
        -- 加油時站在車旁（車身邊外 3 格）：E150 的 setLegUp 對 E150FurRearLeg（是門）送 setDoorOpen
        local legRemote = newPlayer("dave", 104, 104)
        local e150 = newVehicle(3, "Base.86fordE150dnd", { { id = "E150FurRearLeg", types = { "Base.Leg1" }, item = "Base.Leg1", door = true } },
            108, 104)
        serverLoad(e150, { { partId = "E150FurRearLeg" } })
        sendClientCommand(legRemote, "vehicle", "setDoorOpen", { vehicle = 3, part = "E150FurRearLeg", open = true })
        local anims = {}
        for _, s in ipairs(sent) do if s.p:getUsername() == "carol" then anims[#anims + 1] = s.args.animation end end
        return { n = broadcasts(), anims = table.concat(anims, ","), rej = rejected("alice") + rejected("bob") + rejected("dave") }
    end)
    check("門的動畫：坐在車上、站在車旁開關門、取消、車旁的 setDoorOpen 原樣與補丁都轉發給每個線上玩家", r.raw.n == 3 * 6 + 4
        and r.patched.n == r.raw.n and r.patched.anims == "Open,Opened,Close,Closed,Open,Closed,Opened" and r.patched.rej == 0)
    -- 不在場、非門、動畫名
    r = both(function()
        local vv = car()
        local other = car(2)
        local far, up2, inOther = newPlayer("far", 110, 100), newPlayer("up", 100, 100, 1), newPlayer("in", 100, 100)
        inOther.vehicle = other
        local near = newPlayer("near", 101, 100)
        serverLoad(vv, ALL)
        serverLoad(other, ALL)
        anim(far, vv, "FrontDoorLeft", "Open")
        anim(up2, vv, "FrontDoorLeft", "Open")
        anim(inOther, vv, "FrontDoorLeft", "Open")
        anim(near, vv, "Engine", "Open")
        anim(near, vv, "TrunkDoor", "Open")
        anim(near, vv, "EngineDoor", "Close")
        anim(near, vv, "Nope", "Open")
        anim(near, vv, "FrontDoorLeft", "Bogus")
        anim(near, vv, "FrontDoorLeft", 1)
        local ok = anim(near, vv, "FrontDoorLeft", nil)
        local okStr = anim(near, "1", "FrontDoorLeft", "Open")
        sendClientCommand(near, "vehicle", "setDoorOpen", { vehicle = 1, part = "TrunkDoor", open = true })
        return { n = broadcasts(), rej = rejected("far") + rejected("up") + rejected("in") + rejected("near"), ok = ok, okStr = okStr }
    end)
    check("門的動畫：遠處、別層、坐別台車、非門、TrunkDoor／EngineDoor（含 setDoorOpen 轉來的）、不存在的零件、動畫名不對或沒帶，"
        .. "原樣都轉發（沒帶動畫名的不轉發）；補丁都拒絕", r.raw.n == 10 * 4 and r.patched.n == 0 and r.patched.rej == 12 and r.patched.ok)
    check("門的動畫：車 id 不是數字時上游丟錯誤，補丁拒絕不丟錯誤", not r.raw.okStr and r.patched.okStr)
    -- 靜默：車不在、被清成 -1、不受管的車
    reset({ patch = true })
    v = car()
    a = newPlayer("alice")
    local okMissing = anim(a, 999, "FrontDoorLeft", "Open")
    anim(a, -1, "FrontDoorLeft", "Open")
    anim(a, v, "FrontDoorLeft", "Open")
    check("門的動畫：車不在、id 是 -1、不受管的車：不轉發、不算拒絕", okMissing and broadcasts() == 0 and rejected("alice") == 0)
    -- 限速
    reset({ patch = true })
    v = car()
    a, b = newPlayer("alice"), newPlayer("bob")
    serverLoad(v, ALL)
    for _ = 1, 40 do anim(a, v, "FrontDoorLeft", "Close") end
    local first = broadcasts()
    now = now + 999
    anim(a, v, "FrontDoorLeft", "Close")
    local stillFull = broadcasts()
    now = now + 1
    for _ = 1, 10 do anim(a, v, "FrontDoorLeft", "Close") end
    local nextSecond = broadcasts()
    for _ = 1, 8 do anim(b, v, "FrontDoorLeft", "Close") end
    local other2 = broadcasts()
    check("限速：同一秒 40 筆只轉發 8 筆，滿了要等這一秒過完", first == 8 * 2 and stillFull == first and nextSecond == first + 8 * 2
        and rejected("alice") == 32 + 1 + 2 and printedMatching("too many per second") == 2)
    check("限速：各玩家分開算", other2 == nextSecond + 8 * 2 and rejected("bob") == 0)
    now = now + 1000
    for _ = 1, 8 do anim(a, v, "Engine", "Close") end
    for _ = 1, 8 do anim(a, v, "FrontDoorLeft", "Close") end
    check("限速：被拒的請求不佔名額", broadcasts() == other2 + 8 * 2)
    now = now - 5000 -- 系統時鐘被校時往回調
    for _ = 1, 8 do anim(a, v, "FrontDoorLeft", "Close") end
    check("限速：系統時鐘往回調時重新起算，不一直拒絕", broadcasts() == other2 + 8 * 2 + 8 * 2)

    -- 車的 getZ() 可能是物理高度（公尺），樓層看所在格子；每筆用新的玩家，不靠寬限
    -- 照收＝處理器沒出錯、有新廣播、拒絕數不變；拒絕＝沒出錯、沒有新廣播、拒絕數多一
    local function door(p, car_, animation, ok, label)
        local name = p:getUsername()
        local r0, b0 = rejected(name), broadcasts()
        local fine = anim(p, car_, "FrontDoorLeft", animation)
        check(label, fine and (ok and broadcasts() > b0 and rejected(name) == r0
            or not ok and broadcasts() == b0 and rejected(name) == r0 + 1))
    end
    reset({ patch = true })
    v = car()
    serverLoad(v, ALL)
    local floorCases = {
        { 1, 2.55, 1, true }, { 2, 5.05, 2, true }, { 1, 2.55, 2, false }, { 1, 2.55, 0, false },
        { 0, 0.4, 0, true }, { 0, 0.4, 1, false }, { -1, -2.35, -1, true }, { -1, -2.35, 0, false },
        { nil, 1, 1, true }, { nil, 1, 0, false }, { nil, -1, -1, true }, { nil, 0.2, 0, true },
        { 2, 5, 2, true }, { 13, 31, 13, true },
    }
    for i, fc in ipairs(floorCases) do
        v.floor, v.z = fc[1], fc[2]
        door(newPlayer("fl" .. i, 101, 100, fc[3]), v, "Open", fc[4], string.format(
            "門的動畫 樓層看所在格子：格子 %s、getZ %s、玩家 z %s %s", tostring(fc[1]), fc[2], fc[3], fc[4] and "照收" or "拒絕"))
    end

    -- 寬限：同一個角色剛在這台車上或車旁，離開後 GRACE_MS 內還能替這台車送門動畫
    reset({ patch = true })
    v = car()
    local v2 = car(2, { x = 300, y = 300 })
    serverLoad(v, ALL)
    serverLoad(v2, ALL)
    a = newPlayer("alice", 100, 100)
    a.vehicle = v
    door(a, v, "Open", true, "寬限：坐在車上照收")
    a.vehicle, a.x = nil, 101
    door(a, v, "Close", true, "寬限：下車在車旁照收")
    local t0 = now
    a.x, now = 124, now + 150
    door(a, v, "Closed", true, "寬限：跑到 24 格外 150 ms 後照收")
    now = t0 + 7800
    door(a, v, "Open", true, "寬限：上次在場後 7800 ms 照收")
    now = t0 + 10000
    door(a, v, "Close", true, "寬限：上次在場後 10000 ms 照收")
    now = t0 + 10001
    door(a, v, "Open", false, "寬限：超過 10000 ms 拒絕")
    a.x, now = 101, t0 + 20000
    door(a, v, "Close", true, "寬限：回到車旁照收")
    t0 = now
    a.x, now = 124, t0 + 9000
    door(a, v, "Open", true, "寬限：靠寬限通過（9000 ms）")
    now = t0 + 18000
    door(a, v, "Close", false, "寬限：靠寬限通過的不續期（18000 ms 拒絕）")
    a.x, now = 101, t0 + 30000
    door(a, v, "Open", true, "寬限：再回到車旁照收")
    t0 = now
    a.x, a.vehicle, now = 124, v2, t0 + 100
    door(a, v, "Close", false, "寬限內坐上別台車：拒絕")
    a.vehicle, now = nil, t0 + 200
    door(a, v2, "Close", false, "寬限只給剛在場的那台車：沒到過的另一台拒絕")
    -- 系統時鐘被校時往前跳、單調時鐘照走：寬限照單調時鐘算
    now, monoShift = t0 - 20000, 20300
    door(a, v, "Open", true, "寬限：系統時鐘往回調 20 秒、實際只過 300 ms 照收")
    now, monoShift = t0 + 300, 12000
    door(a, v, "Close", false, "寬限：系統時鐘只過 300 ms、實際過 12300 ms 拒絕")
    monoShift = 0
    a.x, now = 101, t0 + 40000
    door(a, v, "Open", true, "寬限：回到車旁照收（重設寬限起點）")
    t0 = now
    a.x, now = 124, t0 + 300
    door(a, v, "Close", true, "寬限：原角色照收")
    local a2 = newPlayer("alice", 124, 100)
    door(a2, v, "Closed", false, "寬限：同帳號的新角色（重生、重連）拒絕")
    local stranger = newPlayer("stranger", 124, 100)
    door(stranger, v, "Open", false, "寬限：從沒在場的遠處玩家拒絕")
    door(stranger, v, "Close", false, "寬限：從沒在場的遠處玩家第二筆也拒絕")
    -- 上游 reload 換掉處理器、重包之後，剛在場的寬限還在
    DAMN.ServerHandlers[ANIM] = up.anim
    fire("OnInitGlobalModData", false)
    now = t0 + 600
    door(a, v, "Open", true, "寬限：重包後沿用剛在場的紀錄，照收")
    -- 過期的紀錄會清掉（表裡留著角色與車）：別人送門動畫時順手清，沒過期的留著
    local bob = newPlayer("bob", 101, 100)
    now = t0 + 5000
    door(bob, v, "Open", true, "清過期紀錄：bob 在車旁照收")
    bob.x, now = 124, t0 + 11000
    door(bob, v, "Close", true, "清過期紀錄：掃描時 bob 沒過期的寬限照收")
    check("清過期紀錄：沒再送的 alice 過期後清掉，沒過期的 bob 留著",
        MSP_DamnPartCommandGuard.seen.alice == nil and MSP_DamnPartCommandGuard.seen.bob ~= nil)

    -- 12. log 節流：每個玩家第 1、10、100…次
    reset({ patch = true })
    v = car()
    local z = newPlayer("zed")
    serverLoad(v, ALL)
    local lines = {}
    for i = 1, 100 do
        install(z, v, "DAMNSpareTire", "Base.ST1")
        lines[i] = #printed - 1
    end
    check("節流：第 1、9、10、99、100 次後 log 為 1、1、2、2、3 行", lines[1] == 1 and lines[9] == 1 and lines[10] == 2
        and lines[99] == 2 and lines[100] == 3 and printedMatching("zed: no default for Base.TestCar DAMNSpareTire (100 total)") == 1)
    install(newPlayer("yan"), v, "DAMNSpareTire", "Base.ST1")
    check("節流：各玩家分開算", printedMatching("yan: no default for Base.TestCar DAMNSpareTire (1 total)") == 1)
end

rawPrint("== damnlib 零件指令驗證（上游 " .. VERSION .. "）")
premise()
suite()

if arg and arg[1] == "--mutants" then
    -- { 名稱, 原文, 換成, [原文, 換成]... }
    local mutants = {
        { "不寫記號", "            md[MARK] = true -- 先記再交給上游", "            -- 先記再交給上游" },
        { "記號在上游之後才寫", "            md[MARK] = true -- 先記再交給上游：上游中途出錯也不留第二次機會\n            return relay(original[INSTALL], player, args)",
            "            relay(original[INSTALL], player, args)\n            md[MARK] = true" },
        { "記號用 truthy 判斷", "if md[MARK] ~= nil then return reject", "if md[MARK] then return reject" },
        { "不看槽裡有東西", "            if cur ~= nil then\n", "            if false then\n" },
        { "槽裡有東西算拒絕", "                G.occupied[name] = (G.occupied[name] or 0) + 1\n                return\n",
            "                return reject(player, INSTALL, \"occupied\")\n" },
        { "槽裡有東西一律放行", "                local name = player:getUsername()\n                G.occupied", "                do return original[INSTALL](player, args) end\n                local name = player:getUsername()\n                G.occupied" },
        { "不查舊物品替換表", "if s ~= nil and s[cur:getFullType()] == item then", "if false then" },
        { "替換表不分車種", "local s = G.swaps[script]\n", "local s = G.swaps.all\n", "local s = G.swaps[script] or {}\n                G.swaps[script] = s",
            "local s = G.swaps.all or {}\n                G.swaps.all = s" },
        { "替換表只看舊物品", "s[cur:getFullType()] == item", "s[cur:getFullType()] ~= nil" },
        { "不驗物品", "            if not offered(part, cfg, item) then", "            if false then" },
        { "first 收任一個", 'if d == "first" then return item == first end', 'if d == "first" then return found end' },
        { "指定物品收任一個候選", "    return item == d\n", "    return found\n" },
        { "沒有候選也收", "    if n == 0 then return false end\n", "" },
        { "不看可裝清單", "    if types == nil or types:isEmpty() then return false end\n", "" },
        { "設定表不分車種", "local cfg = G.configs[script] and G.configs[script][id]", "local cfg = G.configs.all and G.configs.all[id]",
            "local c = G.configs[script] or {}\n            G.configs[script] = c", "local c = G.configs.all or {}\n            G.configs.all = c" },
        { "沒有設定也放行", "            if cfg == nil then return reject(player, INSTALL, \"no default for \" .. script .. \" \" .. id) end",
            "            if cfg == nil then return original[INSTALL](player, args) end" },
        { "Init 不鎖裝著東西的槽", "(part:getInventoryItem() ~= nil or flagged(", "(flagged(" },
        { "Init 不看旗標", " or flagged(vehicle, part:getId())) then md[MARK] = true end", " or false) then md[MARK] = true end" },
        { "BackCompat 不在時不印", 'then error("DAMN.BackCompat.getModData missing") end', "then return false end" },
        { "讀到的不是表時不印", 'if type(old) ~= "table" then error(', 'if type(old) ~= "table" then do return false end error(' },
        { "讀不到時鎖死", "            if md[MARK] == nil and (part:getInventoryItem() ~= nil or flagged(vehicle, part:getId())) then md[MARK] = true end\n",
            "            if md[MARK] == nil then\n                md[MARK] = true\n                if part:getInventoryItem() == nil and not flagged(vehicle, part:getId()) then md[MARK] = nil end\n            end\n" },
        { "Init 不看 mule 上的舊旗標", "            if type(B) ~= \"table\" or type(B.getModData)",
            "            do return false end\n            if type(B) ~= \"table\" or type(B.getModData)" },
        { "搬過的記號就不看 mule", "            local B = DAMN.BackCompat\n",
            "            if vehicle:getModData().damnlib_migrated then return false end\n            local B = DAMN.BackCompat\n" },
        { "判斷時看旗標", "            local md = part:getModData()\n            if md[MARK] ~= nil",
            "            local md = part:getModData()\n            if v:getModData()[\"defaultPartSet_\" .. id] ~= nil then return reject(player, INSTALL, \"flag\") end\n            if md[MARK] ~= nil" },
        { "記錄設定不包 pcall", "local ok, err = pcall(record, vehicle, part, cfg)", "local ok, err = true, record(vehicle, part, cfg)" },
        { "不檢查是不是車", 'if not instanceof(v, "BaseVehicle") then return reject(player, INSTALL, "not a vehicle") end', "" },
        { "車不存在算拒絕", "or args._vehicle == nil then return original[INSTALL](player, args) end",
            "or args._vehicle == nil then reject(player, INSTALL, \"none\") return original[INSTALL](player, args) end" },
        { "不檢查在場", "            if related(player, v) then\n", "            if true then\n" },
        { "坐別台車也算在場", "if pv ~= nil then return pv == v end", "if pv == v then return true end" },
        { "不比樓層", "    if math.floor(player:getZ()) ~= z then return false end\n", "" },
        { "樓層看 getZ", "local z = sq ~= nil and sq:getZ() or math.floor(v:getZ())", "local z = math.floor(v:getZ())" },
        { "整數 getZ 當樓層", "local z = sq ~= nil and sq:getZ() or math.floor(v:getZ())",
            "local z = v:getZ() == math.floor(v:getZ()) and v:getZ() or sq ~= nil and sq:getZ() or math.floor(v:getZ())" },
        { "看 getCurrentSquare", "local sq = v:getMovingSquare()", "local sq = v:getCurrentSquare()" },
        { "沒有格子時當成同層", "sq:getZ() or math.floor(v:getZ())", "sq:getZ() or math.floor(player:getZ())" },
        { "沒有寬限", "elseif not (s ~= nil and", "elseif not (false and" },
        { "寬限不過期", " and mono - s.t <= GRACE_MS", "" },
        { "寬限自己續期", "            end\n            local r = rate[name]", "            end\n            seen[name].t = mono\n            local r = rate[name]" },
        { "寬限不分車", " and s.v == v", "" },
        { "寬限不分角色", " and s.p == player", "" },
        { "坐別台車也給寬限", "\n                and player:getVehicle() == nil) then", ") then" },
        { "寬限用系統時鐘", "GameTime.getServerTimeMills()", "getTimestampMs()" },
        { "不清過期紀錄", "for _, k in ipairs(old) do seen[k] = nil end", "" },
        { "沒過期的也清掉", "if mono - e.t > GRACE_MS then old", "if true then old" },
        { "重包時清空寬限紀錄", "seen = prev.seen or {} }", "seen = {} }" },
        { "寬限抄錯", "local GRACE_MS = 10000", "local GRACE_MS = 10001" },
        { "車旁距離沒有平方", "<= NEAR * NEAR", "<= NEAR" },
        { "不查是不是門", "if part == nil or part:getDoor() == nil or NOT_DOOR[part:getId()] then", "if part == nil then" },
        { "不排除後車廂與引擎蓋", "or NOT_DOOR[part:getId()] then", "then" },
        { "動畫名多一個", "local ANIMS = { Open = true,", "local ANIMS = { Bogus = true, Open = true," },
        { "不檢查車 id 型別", 'if type(args.vehicle) ~= "number" then return reject(player, ANIM, "vehicle id is not a number") end', "" },
        { "不限速", "if r.n >= RATE_MAX then", "if false then" },
        { "限速窗不重置", "if r == nil or now < r.t or now - r.t >= RATE_MS then", "if r == nil or now < r.t then" },
        { "時鐘倒退不重置", "or now < r.t or now - r.t", "or now - r.t" },
        { "沒帶動畫名不算拒絕", 'if type(args) ~= "table" then return end', 'if type(args) ~= "table" or not args.animation then return end' },
        { "限速不分玩家", "local r = rate[name]", "local r = rate.all", "rate[name] = r", "rate.all = r" },
        { "被拒的也佔名額", "        wrapper[ANIM] = function(player, args)\n",
            "        wrapper[ANIM] = function(player, args)\n            local r0 = MSP_DamnPartCommandGuard.rate[player:getUsername()] if r0 and getTimestampMs() - r0.t < RATE_MS then r0.n = r0.n + 1 end\n" },
        { "車不在算拒絕", "if v == nil or not DAMN:vehicleIsManaged(v:getScript():getFullName()) then return end",
            "if v == nil then return reject(player, ANIM, \"none\") end if not DAMN:vehicleIsManaged(v:getScript():getFullName()) then return end" },
        { "不受管的車算拒絕", "if v == nil or not DAMN:vehicleIsManaged(v:getScript():getFullName()) then return end",
            "if v == nil then return end if not DAMN:vehicleIsManaged(v:getScript():getFullName()) then return reject(player, ANIM, \"unmanaged\") end" },
        { "單機也裝", "if not isServer() then return end", "if isClient() then return end" },
        { "不檢查上游啟用", 'if not (mods:contains("damnlib") or mods:contains("\\\\damnlib")) then return end', "" },
        { "重包到自己的包裝", "        if fn ~= nil and fn == prev.wrapper[name] then fn = prev.original[name] end\n", "" },
        { "不擋重包", "        if same then return end\n", "" },
        { "初次安裝全缺不印", "    if MSP_DamnPartCommandGuard ~= nil then\n        local same", "    if true then\n        local same" },
        { "vehicleIsManaged 變動不重包", "local same = (prev.wrapper[ANIM] ~= nil) == (current(ANIM) ~= nil and managed)", "local same = true" },
        { "處理器不見了不算變動", "if current(name) ~= (prev.wrapper[name] or prev.original[name]) then same = false end",
            "if current(name) ~= nil and current(name) ~= (prev.wrapper[name] or prev.original[name]) then same = false end" },
        { "initPartFn 不見了仍用舊設定", "configs = original[INIT] and prev.configs or {},", "configs = prev.configs or {}," },
        { "重包時一律從空表開始", "configs = original[INIT] and prev.configs or {},", "configs = {}," },
        { "舊包裝一律放行", "local function passed(args) return type(args) == \"table\" and MSP_DamnPartCommandGuard.passing == args end",
            "local function passed(args) return type(args) == \"table\" and (MSP_DamnPartCommandGuard.passing == args or MSP_DamnPartCommandGuard.wrapper ~= wrapper) end" },
        { "不標記已檢查", "        G.passing = args\n", "        G.passing = nil\n" },
        { "不比對 args", "MSP_DamnPartCommandGuard.passing == args end", "MSP_DamnPartCommandGuard.passing ~= nil end" },
        { "log 不節流", "if isPowerOfTen(n) then", "if true then" },
        { "限速次數抄錯", "local RATE_MS, RATE_MAX = 1000, 8", "local RATE_MS, RATE_MAX = 1000, 9" },
        { "initPartFn 不在時放行", '            print(PREFIX .. " part command guard: DAMN.Parts." .. INIT',
            '            state.configs = setmetatable({}, { __index = function() return { DAMNBumperFront = { default = "first" } } end })\n'
            .. '            print(PREFIX .. " part command guard: DAMN.Parts." .. INIT' },
        { "上次沒包的欄位只比包裝", "if current(name) ~= (prev.wrapper[name] or prev.original[name]) then",
            "if current(name) ~= prev.wrapper[name] then" },
        { "這次不包時不拆舊包裝", "        elseif prev.wrapper[name] ~= nil and current(name) == prev.wrapper[name] then t[name] = original[name] end",
            "        end" },
    }
    rawPrint("== 突變")
    local survived = 0
    for _, m in ipairs(mutants) do
        MUTATION = { table.unpack(m, 2) }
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
