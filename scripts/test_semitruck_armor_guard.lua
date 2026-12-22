-- 離線測試：W900 卡車裝甲補回的伺服器端驗證（MSP_SemiTruckArmorGuard）。載入「未修改的」rSemiTruck（本機 Steam 訂閱副本，
--   PZ_WORKSHOP_DIR 可改；檔案在 common/）：伺服器跑 shared/rSemiTruck/ArmorSync.lua、server/W900Commands.lua，客戶端跑
--   shared/rLib.lua、client/rLib.Vehicles.Armor.lua、client/rSemiTruck.lua，裝甲表從 scripts/vehicles 的車輛腳本讀。
--   正常補償由真的客戶端程式送出，和「沒有本補丁」比對（差分）；其他情境只斷言補丁自己的結果。
-- 假引擎：伺服器與客戶端各一份全域環境（遊戲裡是兩個行程）；車在伺服器一份、每個客戶端各一份，指令先排隊，pump() 才到伺服器，
--   伺服器處理完才把耐久同步回客戶端（客戶端這段時間看到的是舊值，和實際多人連線相同）。車輛腳本表的值都是字串
--   （VehicleScript.LoadTable，VehicleScript.java:1128-1147）。
--   lua scripts/test_semitruck_armor_guard.lua             行為與邊界
--   lua scripts/test_semitruck_armor_guard.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local WS = (os.getenv("PZ_WORKSHOP_DIR") or "D:/SteamLibrary/steamapps/workshop/content/108600") .. "/"
local ROOT = WS .. "3409472393/mods/rSemiTruck/"
local LUA, VEHICLES = ROOT .. "common/media/lua/", ROOT .. "common/media/scripts/vehicles/"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/rSemiTruck/MSP_SemiTruckArmorGuard.lua"
local SYNC, COMMANDS = "shared/rSemiTruck/ArmorSync.lua", "server/W900Commands.lua"
local CLIENT = { "shared/rLib.lua", SYNC, "client/rLib.Vehicles.Armor.lua", "client/rSemiTruck.lua" }
local SRC = {}
for _, f in ipairs({ SYNC, COMMANDS, CLIENT[1], CLIENT[3], CLIENT[4] }) do SRC[f] = U.readFile(LUA .. f) end
local PREFIX = "[MinidoracatServerPatchFor42][rSemiTruck]"
local WEAR = "msp:armorWear"

local pass, fail = 0, 0
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then print((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 車輛腳本：每個零件的 table armor =====
local function vehicleScript(file) return (U.readFile(VEHICLES .. file):gsub("/%*.-%*/", "")) end -- 去掉區塊註解，同 ScriptParser
-- 回傳 { [零件] = armor 表 }；同一零件寫兩次會合併（VehicleScript.LoadTable 也是）
local function armorTables(file)
    local src = vehicleScript(file)
    local out, stack, buf = {}, {}, ""
    local function put(k, v)
        local top = stack[#stack]
        if top and top.tbl then top.tbl[k] = v end
    end
    for text, mark in src:gmatch("([^{},]*)([{},])") do
        text = text:match("^%s*(.-)%s*$")
        if mark == "{" then
            local head, tbl = text:gsub("%s*=$", ""), nil
            local parent = stack[#stack]
            if head == "table armor" then
                local part = assert(parent and parent.head:match("^part%s+(%S+)$"), file .. "：armor 表不在零件底下")
                out[part] = out[part] or {}
                tbl = out[part]
            elseif parent and parent.tbl then
                tbl = parent.tbl[head] or {}
                parent.tbl[head] = tbl
            end
            stack[#stack + 1] = { head = head, tbl = tbl }
        else
            local k, v = text:match("^(%S+)%s*=%s*(.-)$")
            if k then put(k, v) end
            if mark == "}" then stack[#stack] = nil end
        end
    end
    return out
end
local ARMOR = {
    truck = armorTables("templates/template_rSemiTruck.txt"),
    box = armorTables("templates/template_rSemiTruckBox.txt"),
    lite = armorTables("vehicles_rSemiTruckLite.txt"),
    van = armorTables("trailer_rVan.txt"),
    container = armorTables("trailer_Container.txt"),
    w900container = armorTables("W900_Container.txt"),
}
-- 防護件的零件槽由車輛腳本引用樣板加進來（template = …/part/<零件>）；貨櫃拖車沒有引用，車上就沒有那個槽
local function guardSlots(...)
    local out = {}
    for _, file in ipairs({ ... }) do
        for id in vehicleScript(file):gmatch("template%s*=%s*Rotators%.[%w_]+/part/(%w+)") do out[id] = true end
    end
    return out
end
local function armorOf(...)
    local out = {}
    for _, name in ipairs({ ... }) do
        for part, armor in pairs(ARMOR[name]) do
            if part == "Windshield*" then part = "Windshield" end -- 萬用字元：車頭只有這一片前擋風玻璃
            out[part] = armor
        end
    end
    return out
end
local KIND = {
    ["Base.SemiTruck"] = armorOf("truck"),
    ["Base.SemiTruckLite"] = armorOf("truck", "lite"),
    ["Base.SemiTruckBox"] = armorOf("truck", "box"),
    ["Base.SemiTrailerVan"] = armorOf("van"),
    ["Base.SemiTrailerContainer"] = armorOf("container"),
}
local SLOTS = {
    ["Base.SemiTruck"] = guardSlots("templates/template_rSemiTruck.txt"),
    ["Base.SemiTruckLite"] = guardSlots("templates/template_rSemiTruck.txt", "vehicles_rSemiTruckLite.txt"),
    ["Base.SemiTruckBox"] = guardSlots("templates/template_rSemiTruck.txt", "templates/template_rSemiTruckBox.txt"),
    ["Base.SemiTrailerVan"] = guardSlots("trailer_rVan.txt"),
    ["Base.SemiTrailerContainer"] = guardSlots("trailer_Container.txt"),
}
local TRUCK, LITE, BOX, VAN, CONTAINER, CAR =
    "Base.SemiTruck", "Base.SemiTruckLite", "Base.SemiTruckBox", "Base.SemiTrailerVan", "Base.SemiTrailerContainer", "Base.CarNormal"

-- ===== 假引擎 =====
local printed, active, queue, vehicles, server, clients, applied
local function printedMatching(text)
    local n = 0
    for _, line in ipairs(printed) do if line:find(text, 1, true) then n = n + 1 end end
    return n
end
function string.split(s, sep) -- 遊戲的 split 吃 Java 正則；上游只用 "\\."
    assert(sep == "\\.", "沒看過的分隔：" .. tostring(sep))
    local out = {}
    for piece in s:gmatch("[^.]+") do out[#out + 1] = piece end
    return out
end
local function newEnv(side)
    local env = {}
    for k, v in pairs(_G) do env[k] = v end
    env._G = env
    env.handlers = {}
    env.Events = setmetatable({}, { __index = function(_, name)
        return { Add = function(fn)
            env.handlers[name] = env.handlers[name] or {}
            table.insert(env.handlers[name], fn)
        end }
    end })
    env.fire = function(name, ...) for _, fn in ipairs(env.handlers[name] or {}) do fn(...) end end
    env.isClient = function() return side == "client" end
    env.isServer = function() return side == "server" end
    env.getDebug = function() return false end
    env.require = function() end
    env.instanceof = function(o, class) return type(o) == "table" and o.class == class end
    env.getActivatedMods = function() return { contains = function(_, id) return active[id] == true end } end
    env.print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
        printed[#printed + 1] = table.concat(parts, " ")
    end
    env.ISBaseObject = { derive = function() return {} end }
    env.MSW_MassUtil = {}
    env.getVehicleById = function(id) return vehicles[id] end
    return env
end
local function run(env, name, src) assert(load(src, "@" .. name, "t", env))() end

local function copy(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do out[k] = copy(v) end
    return out
end
-- 一份車；conds＝{ [零件] = 耐久 }，值寫成 { 耐久 } 是沒有裝物品；零件順序照名稱，conds[1] 有給就排最前面
local function vehicleCopy(id, script, conds)
    local v = { class = "BaseVehicle", parts = {}, order = {}, modData = {}, x = 100, y = 100 }
    function v:getId() return id end
    function v:getSqlId() return 7000 + id end
    function v:getX() return self.x end
    function v:getY() return self.y end
    function v:getScriptName() return script end
    function v:getScript() return { getFullName = function() return script end } end
    function v:getPartById(pid) return self.parts[pid] end
    function v:getPartCount() return #self.order end
    function v:getPartByIndex(i) return self.order[i + 1] end
    function v:getModData() return self.modData end
    function v:updatePartStats() end
    function v:updateBulletStats() end
    function v:transmitPartCondition(part) self.sent = self.sent or {} self.sent[part:getId()] = true end
    function v:transmitPartItem() end
    function v:transmitPartModData() end
    local names = {}
    for pid in pairs(conds) do if pid ~= 1 and pid ~= conds[1] then names[#names + 1] = pid end end
    table.sort(names)
    if conds[1] then table.insert(names, 1, conds[1]) end
    for _, pid in ipairs(names) do
        local c = conds[pid]
        local bare = type(c) == "table"
        local part = { class = "VehiclePart", cond = bare and c[1] or c, modData = {} }
        part.item = not bare and { cond = part.cond, setCondition = function(self, n) self.cond = n end } or nil
        local armor = KIND[script] and KIND[script][pid]
        function part:getId() return pid end
        function part:getVehicle() return v end
        function part:getCondition() return self.cond end
        function part:setCondition(n)
            assert(math.type(n) == "integer", "setCondition 收到 " .. tostring(n))
            self.cond = n
        end
        function part:getInventoryItem() return self.item end
        function part:getModData() return self.modData end
        function part:getTable(name) return name == "armor" and armor and copy(armor) or nil end
        function part:getMechanicSkillInstaller() return 0 end
        function part:doInventoryItemStats() end
        v.parts[pid] = part
        v.order[#v.order + 1] = part
    end
    return v
end
local function newVehicle(id, script, conds)
    vehicles[id] = vehicleCopy(id, script, conds)
    for _, c in ipairs(clients) do c.vehicles[id] = vehicleCopy(id, script, conds) end
    return vehicles[id]
end
local function newPlayer(name, x, y)
    local p = { class = "IsoPlayer", x = x or 100, y = y or 103 }
    function p:getUsername() return name end
    function p:getX() return self.x end
    function p:getY() return self.y end
    function p:getAccessLevel() return "" end
    return p
end

-- 伺服器：處理排隊的指令，再把有送出的耐久同步給每個客戶端
local function sync()
    for id, v in pairs(vehicles) do
        for pid in pairs(v.sent or {}) do
            for _, c in ipairs(clients) do c.vehicles[id].parts[pid].cond = v.parts[pid].cond end
        end
        v.sent = {}
    end
end
local function pump()
    local q = queue
    queue = {}
    for _, m in ipairs(q) do server.fire("OnClientCommand", m[1], m[2], m[3], m[4]) end
    sync()
end
-- 直接送一則指令（不經客戶端程式）
local function send(p, v, part, condition)
    queue[#queue + 1] = { "W900", "applyArmorRepair", p, { vehicle = v:getId(), part = part, condition = condition } }
    pump()
end
-- 伺服器端的損傷（撞擊、槍擊），同步給客戶端
local function damage(v, conds)
    for pid, c in pairs(conds) do
        v.parts[pid].cond = c
        if v.parts[pid].item then v.parts[pid].item.cond = c end
        v:transmitPartCondition(v.parts[pid])
    end
    sync()
end
-- 客戶端裝甲程式跑 n 輪（每 60 tick 一輪），每輪送出的指令到伺服器、同步回來才跑下一輪
local function tick(client, id, n)
    for _ = 1, n or 1 do
        client.env.rLib.Vehicles.Armor.ProcessVehicle(client.player, client.vehicles[id])
        pump()
    end
end
local function conds(v)
    local out = {}
    for _, part in ipairs(v.order) do out[#out + 1] = part:getId() .. "=" .. part.cond .. "/" .. (part.item and part.item.cond or "-") end
    return table.concat(out, " ")
end

local MUTATED -- 植入錯誤後的補丁原始碼
local function mutate(from, to)
    local source = U.readFile(PATCH):gsub("\r\n", "\n")
    local s, e = source:find(from, 1, true)
    assert(s, "突變找不到原文：" .. from)
    assert(not source:find(from, e + 1, true), "突變原文不只一處：" .. from)
    source = source:sub(1, s - 1) .. to .. source:sub(e + 1)
    assert(load(source, "@mutant"))
    return source
end
local function loadPatch() run(server, PATCH, MUTATED or U.readFile(PATCH)) end
-- opts.patch：載入本補丁；opts.mods／side；opts.clients：幾個客戶端（預設 1）
local function reset(opts)
    opts = opts or {}
    printed, queue, vehicles, clients, applied = {}, {}, {}, {}, 0
    active = opts.mods or { rSemiTruck = true, MinidoracatServerPatchFor42 = true }
    server = newEnv(opts.side or "server")
    run(server, SYNC, SRC[SYNC])
    run(server, COMMANDS, SRC[COMMANDS])
    if opts.patch then loadPatch() end
    server.fire("OnInitGlobalModData", true)
    for i = 1, opts.clients or 1 do
        local c = { env = newEnv("client"), vehicles = {}, player = newPlayer("player" .. i) }
        for _, f in ipairs(CLIENT) do
            run(c.env, f, SRC[f])
            if f == "shared/rLib.lua" then c.env.rLib.Events = { On = function() end } end
        end
        c.env.sendClientCommand = function(p, module, command, args) queue[#queue + 1] = { module, command, p, args } end
        clients[i] = c
    end
end
-- 一組情境：沒有本補丁與加本補丁各跑一次
local function both(fn, opts)
    local out = {}
    for _, mode in ipairs({ "raw", "patched" }) do
        reset({ patch = mode == "patched", clients = opts and opts.clients })
        out[mode] = fn()
        out[mode .. "Log"] = printedMatching("armor repair not applied")
    end
    return out
end

local function full(script, over) -- 每個裝甲零件與防護件都是 100，over 蓋過
    local out = {}
    for part, armor in pairs(KIND[script]) do
        out[part] = 100
        if SLOTS[script][armor.needs.part] then out[armor.needs.part] = 100 end
    end
    for k, c in pairs(over or {}) do out[k] = c end
    if out.Engine then out.Engine = { type(out.Engine) == "table" and out.Engine[1] or out.Engine } end -- 引擎沒有物品
    return out
end

local function suite()
    -- 1. 安裝
    reset({ patch = true })
    local g = server.MSP_SemiTruckArmorGuard
    local original = g and g.inner
    check("安裝：OnInitGlobalModData 時包上、印一行 installed", g ~= nil and server.rSemiTruck.ArmorSync.applyVehiclePartCondition == g.wrapper
        and type(original) == "function" and original ~= g.wrapper and #printed == 1 and printed[1] == PREFIX .. " armor guard installed")
    check("安裝：OnClientCommand 只多一個、排在上游後面", #server.handlers.OnClientCommand == 2)
    server.fire("OnInitGlobalModData", false)
    check("安裝：再觸發一次不重包、不重複註冊", server.rSemiTruck.ArmorSync.applyVehiclePartCondition == g.wrapper
        and server.MSP_SemiTruckArmorGuard == g and #printed == 1 and #server.handlers.OnClientCommand == 2)
    local v = newVehicle(1, TRUCK, full(TRUCK))
    send(newPlayer("eve"), v, "TireFrontLeft", 100) -- 沒有這個零件：上游擋掉
    damage(v, { DoorFrontLeft = 50 })
    send(newPlayer("eve"), v, "DoorFrontLeft", 101)
    server.rSemiTruck.ArmorSync.applyVehiclePartCondition = function(...) return original(...) end
    local fresh = server.rSemiTruck.ArmorSync.applyVehiclePartCondition
    server.fire("OnInitGlobalModData", false)
    local g2 = server.MSP_SemiTruckArmorGuard
    check("安裝：上游的函式被換掉（重新載入）時包新的那個、沿用拒絕次數、不重複註冊", g2.inner == fresh
        and server.rSemiTruck.ArmorSync.applyVehiclePartCondition == g2.wrapper and g2.refused.eve == 1 and #server.handlers.OnClientCommand == 2)
    reset({ patch = true, mods = { ["\\rSemiTruck"] = true } })
    check("安裝：mod id 帶反斜線也認得", server.MSP_SemiTruckArmorGuard ~= nil)
    for _, case in ipairs({ { "單機", "sp", { rSemiTruck = true } }, { "客戶端", "client", { rSemiTruck = true } },
        { "rSemiTruck 缺席", "server", { MinidoracatServerPatchFor42 = true } } }) do
        printed, active, server = {}, case[3], newEnv(case[2])
        loadPatch()
        check("安裝：" .. case[1] .. "不註冊事件、不設全域表、不印 log",
            next(server.handlers) == nil and server.MSP_SemiTruckArmorGuard == nil and #printed == 0)
    end
    for _, case in ipairs({ { "沒有 rSemiTruck 表", nil }, { "沒有 ArmorSync", {} }, { "函式改名", { ArmorSync = {} } } }) do
        printed, active, server = {}, { rSemiTruck = true }, newEnv("server")
        server.rSemiTruck = case[2]
        loadPatch()
        local ok = pcall(server.fire, "OnInitGlobalModData", true)
        check("安裝：" .. case[1] .. "時印 NOT installed、不設全域表、不丟錯", ok and server.MSP_SemiTruckArmorGuard == nil and #printed == 1
            and printedMatching(PREFIX .. " armor guard NOT installed") == 1 and server.handlers.OnClientCommand == nil)
    end

    -- 2. 正常補償：每一個裝甲零件（引擎除外）由真的客戶端程式送，結果和沒有本補丁相同
    local seen, r = {}, nil
    for _, script in ipairs({ TRUCK, LITE, BOX, VAN }) do
        local parts = {}
        for part in pairs(KIND[script]) do if part ~= "Engine" then parts[#parts + 1] = part end end
        table.sort(parts)
        for _, part in ipairs(parts) do
            seen[part] = true
            local need = KIND[script][part].needs.part
            local base = tonumber(KIND[script][part].condition)
            -- 有 repair 回呼的零件，上游補回到「看過的最好耐久」，而且從 100 掉下來的第一次只記基準、不補（getArmorRepairTarget），從 90 開始
            if KIND[script][part].lua then base = 90 end
            local r = both(function()
                local car = newVehicle(1, script, full(script, { [part] = base }))
                tick(clients[1], 1) -- 客戶端記下這次看到的耐久
                local steps = {}
                for _, c in ipairs({ base - 30, base - 5, base - 5, 0 }) do
                    damage(car, { [part] = c })
                    tick(clients[1], 1, 3)
                    steps[#steps + 1] = car.parts[part].cond .. "/" .. car.parts[need].cond
                end
                return { steps = table.concat(steps, " "), all = conds(car) }
            end)
            local restored = 0
            for c in r.patched.steps:gmatch("(%d+)/") do if tonumber(c) == base then restored = restored + 1 end end
            check(script .. " " .. part .. "：受損 30、5、5、" .. base .. "（物品還在）都補回，防護件磨損和沒有本補丁相同（" .. r.patched.steps .. "）",
                r.raw.steps == r.patched.steps and r.raw.all == r.patched.all and r.patchedLog == 0 and restored == 4)
        end
    end
    local count = 0
    for _ in pairs(seen) do count = count + 1 end
    check("正常補償：11 種裝甲零件都跑過", count == 11 and seen.EngineDoor and seen.Windshield and seen.WindowFrontLeft and seen.WindowFrontRight
        and seen.DoorFrontLeft and seen.DoorFrontRight and seen.HeadlightLeft and seen.HeadlightRight and seen.WindshieldRear
        and seen.TruckBed and seen.DoorRear and true or false)
    check("前提：可卸貨櫃的裝甲表和貨櫃拖車同一種（後門、ArmorTrailerVan ≥1）", ARMOR.w900container.DoorRear ~= nil
        and ARMOR.w900container.DoorRear.needs.part == "ArmorTrailerVan" and tonumber(ARMOR.w900container.DoorRear.needs.condition) == 1)
    r = both(function()
        local car = newVehicle(1, CONTAINER, full(CONTAINER, { DoorRear = 90 }))
        tick(clients[1], 1)
        damage(car, { DoorRear = 50 })
        tick(clients[1], 1, 3)
        return conds(car)
    end)
    check("貨櫃拖車：車上沒有 ArmorTrailerVan 這個槽，後門不補（和沒有本補丁相同，" .. r.patched .. "）", r.raw == r.patched
        and r.patched == "DoorRear=50/50" and r.patchedLog == 0)
    -- 玻璃打破、頭燈撞毀時引擎會連物品一起拿掉（VehicleWindow.java:82-95、BaseVehicle.java:4989-4996）
    for _, part in ipairs({ "Windshield", "WindowFrontLeft", "HeadlightLeft" }) do
        r = both(function()
            local car = newVehicle(1, TRUCK, full(TRUCK, { [part] = 90 }))
            tick(clients[1], 1)
            damage(car, { [part] = 0 })
            car.parts[part].item, clients[1].vehicles[1].parts[part].item = nil, nil
            tick(clients[1], 1, 3)
            return conds(car)
        end)
        check(part .. " 撞毀（物品沒了）：不補回、防護件不磨損、不印 log", r.raw == r.patched and r.patched:find(part .. "=0/-", 1, true) ~= nil
            and not r.patched:find("Armor%w+=9%d/") and r.patchedLog == 0)
    end

    -- 3. 引擎：防撞桿不再補回、也不因此磨損；引擎蓋的補償不受影響
    reset({ patch = true })
    v = newVehicle(1, TRUCK, full(TRUCK, { Engine = 60, EngineDoor = 0 }))
    damage(v, { EngineDoor = 0 })
    tick(clients[1], 1)
    damage(v, { Engine = 0 })
    tick(clients[1], 1, 5)
    check("引擎：引擎蓋壞掉時引擎 60 → 0，客戶端跑 5 輪後仍是 0、防撞桿 100、不印 log",
        v.parts.Engine.cond == 0 and v.parts.ArmorBullbar.cond == 100 and printedMatching("not applied") == 0)
    for _, n in ipairs({ 1, 19, 60, 100 }) do send(newPlayer("eve"), v, "Engine", n) end
    check("引擎：送 1、19、60、100 都不套用", v.parts.Engine.cond == 0 and v.parts.ArmorBullbar.cond == 100)
    v.parts.Engine.cond = 50
    send(newPlayer("eve"), v, "Engine", 0)
    check("引擎：往下改也不套用", v.parts.Engine.cond == 50)

    -- 4. 同一輪有兩個零件共用一個防護件（車門＋車窗）：磨損照兩個零件的補回量合計
    -- （沒有本補丁時，多人連線的兩則磨損都從客戶端看到的舊值扣，後到的蓋掉先到的，只剩一個零件的份；單機合計）
    r = both(function()
        local car = newVehicle(1, TRUCK, full(TRUCK, { DoorFrontLeft = 90, WindowFrontLeft = 90 }))
        tick(clients[1], 1)
        damage(car, { DoorFrontLeft = 50, WindowFrontLeft = 70 })
        tick(clients[1], 1, 3)
        return car.parts
    end)
    check("車門 40＋車窗 20 同時受損：都補回 90，門裝甲扣 6（沒有本補丁時扣 " .. 100 - r.raw.ArmorDoorL.cond .. "）",
        r.patched.DoorFrontLeft.cond == 90 and r.patched.WindowFrontLeft.cond == 90
        and r.patched.ArmorDoorL.cond == 94 and r.patched.ArmorDoorR.cond == 100)
    check("同一輪第二則磨損比伺服器剛扣完的高：不套用、也不記成拒絕", r.patchedLog == 0 and next(server.MSP_SemiTruckArmorGuard.refused) == nil)
    -- 途中低於門檻：貨廂先補、防撞桿 35 → 34，後門的門檻是 35 就不補（單機的上游逐個零件扣，也是這樣）
    r = both(function()
        local car = newVehicle(1, BOX, full(BOX, { "TruckBed", TruckBed = 90, DoorRear = 90, ArmorBullbar = 35 }))
        tick(clients[1], 1)
        damage(car, { TruckBed = 80, DoorRear = 80 })
        tick(clients[1], 1, 3)
        return car.parts
    end)
    check("防撞桿剛好 35、貨廂與後門各損 10：貨廂補回 90，防撞桿 34，後門留在 80（沒有本補丁時 " .. r.raw.DoorRear.cond .. "），印一行",
        r.patched.TruckBed.cond == 90 and r.patched.ArmorBullbar.cond == 34 and r.patched.DoorRear.cond == 80 and r.raw.DoorRear.cond == 90 and r.patchedLog == 1)

    -- 只要求防護件、不磨損它的零件（頭燈）也一樣：引擎蓋先補、防撞桿 35 → 32，頭燈就不補
    r = both(function()
        local car = newVehicle(1, TRUCK, full(TRUCK, { EngineDoor = 90, ArmorBullbar = 35 }))
        tick(clients[1], 1)
        damage(car, { EngineDoor = 60, HeadlightLeft = 70 })
        tick(clients[1], 1, 3)
        return car.parts
    end)
    check("防撞桿剛好 35、引擎蓋與頭燈各損 30：引擎蓋補回 90，防撞桿 32，頭燈留在 70（沒有本補丁時 " .. r.raw.HeadlightLeft.cond .. "），印一行",
        r.patched.EngineDoor.cond == 90 and r.patched.ArmorBullbar.cond == 32 and r.patched.HeadlightLeft.cond == 70
        and r.raw.HeadlightLeft.cond == 100 and r.patchedLog == 1)
    -- 連續小傷：伺服器用整數累積，第 10 點就扣；上游用 0.1 累加，浮點誤差讓第 10 次還差一點，第 11 次才扣
    r = both(function()
        local car = newVehicle(1, TRUCK, full(TRUCK, { EngineDoor = 90 }))
        tick(clients[1], 1)
        local bar = {}
        for i = 1, 11 do
            damage(car, { EngineDoor = 89 })
            tick(clients[1], 1, 3)
            bar[i] = car.parts.EngineDoor.cond .. "/" .. car.parts.ArmorBullbar.cond
        end
        return bar
    end)
    check("引擎蓋連續 11 次各損 1：都補回 90，防撞桿第 10 次扣 1（沒有本補丁時第 9、10、11 次是 " .. table.concat(r.raw, " ", 9) .. "）",
        r.patched[9] == "90/100" and r.patched[10] == "90/99" and r.patched[11] == "90/99" and r.raw[10] == "90/100" and r.raw[11] == "90/99")

    -- 5. 兩個客戶端同時送同一次損傷：只補一次、只磨損一次
    reset({ patch = true, clients = 2 })
    v = newVehicle(1, TRUCK, full(TRUCK, { EngineDoor = 90 }))
    for _, c in ipairs(clients) do tick(c, 1) end
    damage(v, { EngineDoor = 50 })
    for _, c in ipairs(clients) do c.env.rLib.Vehicles.Armor.ProcessVehicle(c.player, c.vehicles[1]) end
    check("前提：兩個客戶端各送了防護件與零件兩則", #queue == 4)
    pump()
    for _ = 1, 3 do for _, c in ipairs(clients) do tick(c, 1) end end
    check("兩個客戶端：引擎蓋 50 → 90、防撞桿只扣 4、不印 log", v.parts.EngineDoor.cond == 90 and v.parts.ArmorBullbar.cond == 96
        and printedMatching("not applied") == 0)

    -- 6. 磨損累積在防護件的 modData：不足 1 點留著、跟著防護件
    reset({ patch = true })
    v = newVehicle(1, TRUCK, full(TRUCK, { DoorFrontLeft = 93, WindowFrontLeft = 96 }))
    local p = newPlayer("alice")
    send(p, v, "DoorFrontLeft", 100)
    check("累積：補回 7，門裝甲還是 100、記著 7", v.parts.ArmorDoorL.cond == 100 and v.parts.ArmorDoorL.modData[WEAR] == 7)
    send(p, v, "WindowFrontLeft", 100)
    check("累積：再補回 4，門裝甲 99、記著 1；車和其他零件沒有留資料", v.parts.ArmorDoorL.cond == 99 and v.parts.ArmorDoorL.modData[WEAR] == 1
        and next(v.modData) == nil and next(v.parts.DoorFrontLeft.modData) == nil)
    check("累積：防護件的物品耐久跟著零件", v.parts.ArmorDoorL.item.cond == 99)
    reset({ patch = true })
    v = newVehicle(1, TRUCK, full(TRUCK, { DoorFrontLeft = 0, ArmorDoorL = 4 }))
    send(p, v, "DoorFrontLeft", 100)
    check("防護件只剩 4：照樣補回 100，防護件扣到 0", v.parts.DoorFrontLeft.cond == 100 and v.parts.ArmorDoorL.cond == 0)
    v.parts.DoorFrontLeft.cond = 50
    send(p, v, "DoorFrontLeft", 100)
    check("防護件 0：不再補回", v.parts.DoorFrontLeft.cond == 50 and v.parts.ArmorDoorL.cond == 0)

    -- 7. 防護件缺少、沒裝或低於門檻：不補回
    for _, c in ipairs({ { TRUCK, "EngineDoor", 0 }, { TRUCK, "Windshield", 0 }, { TRUCK, "WindowFrontRight", 0 }, { TRUCK, "HeadlightLeft", 34 },
        { BOX, "TruckBed", 14 }, { BOX, "DoorRear", 34 }, { LITE, "WindshieldRear", 0 }, { VAN, "DoorRear", 0 }, { VAN, "TruckBed", 0 } }) do
        local script, part, low = c[1], c[2], c[3]
        local need = KIND[script][part].needs.part
        local got = {}
        for i, guard in ipairs({ low, { 100 }, low + 1 }) do -- 差 1 點、有零件沒裝防護件、剛好到門檻
            reset({ patch = true })
            v = newVehicle(1, script, full(script, { [part] = 20, [need] = guard }))
            send(p, v, part, tonumber(KIND[script][part].condition))
            got[i] = v.parts[part].cond
        end
        check(script .. " " .. part .. "：" .. need .. " 是 " .. low .. " 或沒裝時留在 20，" .. (low + 1) .. " 時補回",
            got[1] == 20 and got[2] == 20 and got[3] == tonumber(KIND[script][part].condition))
    end
    reset({ patch = true })
    local noGuard = full(TRUCK, { DoorFrontLeft = 20 })
    noGuard.ArmorDoorL = nil
    v = newVehicle(1, TRUCK, noGuard)
    send(p, v, "DoorFrontLeft", 100)
    check("車上沒有防護件那個零件：留在 20、印一行 log", v.parts.DoorFrontLeft.cond == 20 and printedMatching("(armor plate missing or worn out) by alice (1 total)") == 1)

    -- 8. 零件本身沒裝：不補回（有自訂 check 的 TruckBed、DoorRear 照上游不看物品）
    reset({ patch = true })
    v = newVehicle(1, TRUCK, full(TRUCK, { DoorFrontLeft = { 20 } }))
    send(p, v, "DoorFrontLeft", 100)
    check("車門沒裝：留在 20", v.parts.DoorFrontLeft.cond == 20 and v.parts.ArmorDoorL.cond == 100)
    r = both(function()
        local car = newVehicle(1, BOX, full(BOX, { TruckBed = { 90 } }))
        tick(clients[1], 1)
        damage(car, { TruckBed = 50 })
        tick(clients[1], 1, 3)
        return conds(car)
    end)
    check("貨廂沒有物品：和沒有本補丁相同（補回 90、防撞桿 96）", r.raw == r.patched and r.patched:find("TruckBed=90/-", 1, true) ~= nil
        and r.patched:find("ArmorBullbar=96/96", 1, true) ~= nil)

    -- 9. 數值：超過裝甲表上限、往下改、不是數字
    reset({ patch = true })
    v = newVehicle(1, LITE, full(LITE, { WindshieldRear = 20 }))
    send(p, v, "WindshieldRear", 40)
    check("Lite 後擋風玻璃上限 39：送 40 不套用", v.parts.WindshieldRear.cond == 20)
    send(p, v, "WindshieldRear", 38.6)
    check("Lite 後擋風玻璃：38.6 四捨五入成 39，套用", v.parts.WindshieldRear.cond == 39)
    reset({ patch = true })
    v = newVehicle(1, TRUCK, full(TRUCK, { DoorFrontLeft = 20 }))
    for _, bad in ipairs({ 101, 1e300, math.huge, -math.huge, 0 / 0, -5, 0, 10, 20, 20.4, "100", "abc", true, {} }) do
        send(p, v, "DoorFrontLeft", bad)
    end
    check("超過 100、往下改、相同、亂值、字串都不套用", v.parts.DoorFrontLeft.cond == 20 and v.parts.DoorFrontLeft.item.cond == 20
        and v.parts.ArmorDoorL.cond == 100)
    local refusedBefore = server.MSP_SemiTruckArmorGuard.refused.alice
    for _, id in ipairs({ "ArmorBullbar", "ArmorDoorL", "ArmorFront" }) do
        send(p, v, id, 1)
        v.parts[id].cond = 50
        send(p, v, id, 100)
        send(p, v, id, "100")
        check(id .. "：客戶端送來的耐久一律不套用、不記拒絕", v.parts[id].cond == 50 and v.parts[id].item.cond == 100
            and server.MSP_SemiTruckArmorGuard.refused.alice == refusedBefore)
    end

    -- 10. 沒有裝甲表的零件與別的車
    reset({ patch = true })
    local more = full(TRUCK)
    more.GasTank, more.TruckBed = 20, 20
    v = newVehicle(1, TRUCK, more)
    local other = newVehicle(2, CAR, { Engine = { 20 }, EngineDoor = 20, GasTank = 20, DoorFrontLeft = 20, ArmorBullbar = 100, ArmorDoorL = 100 })
    for _, id in ipairs({ "GasTank", "TruckBed" }) do send(p, v, id, 100) send(p, v, id, 1) end
    for _, id in ipairs({ "Engine", "EngineDoor", "GasTank", "DoorFrontLeft" }) do send(p, other, id, 100) send(p, other, id, 1) end
    check("沒有裝甲表的零件：不套用", v.parts.GasTank.cond == 20 and v.parts.TruckBed.cond == 20)
    check("別的車：不套用", other.parts.Engine.cond == 20 and other.parts.EngineDoor.cond == 20 and other.parts.GasTank.cond == 20
        and other.parts.DoorFrontLeft.cond == 20)
    KIND["Base.OtherArmor"] = { DoorFrontLeft = { logic = "SomebodyElse", condition = "100" }, WindowFrontLeft = { logic = "rLib", condition = "100" } }
    v = newVehicle(3, "Base.OtherArmor", { DoorFrontLeft = 20, WindowFrontLeft = 20 })
    send(p, v, "DoorFrontLeft", 100)
    send(p, v, "WindowFrontLeft", 100)
    KIND["Base.OtherArmor"] = nil
    check("別人的 armor 表（logic 不同）不套用；logic = rLib、沒有 needs 的照上游套用", v.parts.DoorFrontLeft.cond == 20 and v.parts.WindowFrontLeft.cond == 100)

    -- 11. log：每人第 1、10、100 次各一行；正常玩家的防護件指令不記；別的指令不記在別人頭上
    reset({ patch = true })
    v = newVehicle(1, TRUCK, full(TRUCK, { GasTank = 20 }))
    local eve, bob = newPlayer("eve"), newPlayer("bob")
    for _ = 1, 120 do send(eve, v, "GasTank", 100) end
    send(bob, v, "GasTank", 100)
    check("log：同一人 120 次印 3 行（1、10、100），另一人各自算", printedMatching(" by eve (") == 3 and printedMatching("by eve (1 total)") == 1
        and printedMatching("by eve (10 total)") == 1 and printedMatching("by eve (100 total)") == 1 and printedMatching(" by bob (1 total)") == 1)
    check("log：寫車種、車的存檔編號、零件、耐久變化與原因", printedMatching(PREFIX
        .. " armor repair not applied: Base.SemiTruck vehicle=7001 GasTank 20 -> 100 (no armor on this part) by bob (1 total)") == 1)
    send(bob, v, "ArmorBullbar", 90)
    send(bob, v, "Engine", 100)
    check("log：防護件往下改、引擎補回不記", server.MSP_SemiTruckArmorGuard.refused.bob == 1)
    server.rSemiTruck.ArmorSync.applyVehiclePartCondition(v, v.parts.GasTank, 100) -- 伺服器端別的程式直接呼叫
    server.fire("OnClientCommand", "vehicle", "startEngine", bob, {})
    check("log：不是這個指令的不記", server.MSP_SemiTruckArmorGuard.refused.bob == 1)
    send(newPlayer("a\nb\27c"), v, "GasTank", 100)
    check("log：帳號裡的控制字元換成 ?", printedMatching("by a?b?c (1 total)") == 1)
    send(eve, v, "GasTank", 100)
    send(newPlayer("far", 100, 120), v, "GasTank", 100) -- 太遠，上游擋下，沒進補丁
    check("log：前一個人的拒絕不會算到下一個人", server.MSP_SemiTruckArmorGuard.refused.far == nil and server.MSP_SemiTruckArmorGuard.refused.eve == 121)
    server.rSemiTruck.ArmorSync.applyVehiclePartCondition(v, v.parts.GasTank, 100)
    damage(v, { DoorFrontLeft = 50 })
    send(bob, v, "DoorFrontLeft", 100)
    check("log：套用成功的指令不會被記成拒絕", server.MSP_SemiTruckArmorGuard.refused.bob == 1 and v.parts.DoorFrontLeft.cond == 100)
    check("回傳值：套用回 true、不套用回 false", server.rSemiTruck.ArmorSync.applyVehiclePartCondition(v, v.parts.GasTank, 100) == false
        and (function() v.parts.DoorFrontLeft.cond = 50 return server.rSemiTruck.ArmorSync.applyVehiclePartCondition(v, v.parts.DoorFrontLeft, 100) end)() == true)
    local ok, result = pcall(server.rSemiTruck.ArmorSync.applyVehiclePartCondition, nil, nil, 100)
    check("車或零件是 nil：交給上游（回 false）", ok and result == false)

    -- 12. 距離（上游的 8 格）照舊
    reset({ patch = true })
    v = newVehicle(1, TRUCK, full(TRUCK, { DoorFrontLeft = 20 }))
    send(newPlayer("far", 100, 109), v, "DoorFrontLeft", 100)
    check("距離 9 格：上游擋下、不進補丁", v.parts.DoorFrontLeft.cond == 20 and #printed == 1)
    send(newPlayer("near", 100, 108), v, "DoorFrontLeft", 100)
    check("距離 8 格：照常補回", v.parts.DoorFrontLeft.cond == 100)
end

-- ===== 前提：正式服的 MOD 裡只有 rSemiTruck 用這支函式與這個指令 =====
local function premise()
    print("前提：掃正式服 MOD（scripts/ki5trim/prodmods.txt）")
    local callers, senders, dispatchers, total = {}, {}, {}, 0
    for rel, f in pairs(U.prodLuaFiles("scripts/ki5trim/prodmods.txt", WS)) do
        total = total + 1
        if f.id ~= "MinidoracatServerPatchFor42" then
            local raw = U.readFile(f.path)
            local src = U.luaCode(raw)
            if src:find("applyVehiclePartCondition", 1, true) then callers[#callers + 1] = f.id .. " " .. rel end
            if src:find("dispatchRepair", 1, true) then dispatchers[#dispatchers + 1] = (f.id .. " " .. rel):lower() end
            if raw:find("applyArmorRepair", 1, true) then senders[#senders + 1] = f.id .. " " .. rel end
        end
    end
    table.sort(callers)
    table.sort(senders)
    callers, senders = table.concat(callers, "\n"), table.concat(senders, "\n")
    check("掃到檔案（" .. total .. " 個）", total > 1000)
    check("用 applyVehiclePartCondition 的只有 ArmorSync.lua 與 W900Commands.lua", callers:lower()
        == "rsemitruck server/w900commands.lua\nrsemitruck shared/rsemitruck/armorsync.lua")
    table.sort(dispatchers)
    check("用 dispatchRepair 的只有 ArmorSync.lua 與兩個客戶端檔（伺服器直接呼叫的話不經指令，拒絕原因會記到下一則指令）", table.concat(dispatchers, "\n")
        == "rsemitruck client/rlib.vehicles.armor.lua\nrsemitruck client/rsemitruck.lua\nrsemitruck shared/rsemitruck/armorsync.lua")
    check("寫 applyArmorRepair 的只有上游四檔與 Vehicle Manager 的指令閘門", senders:lower():gsub("[^\n]*minidoracatvehiclemanager_commandgate%.lua\n?", "")
        == "rsemitruck client/rlib.vehicles.armor.lua\nrsemitruck client/rsemitruck.lua\nrsemitruck server/w900commands.lua\nrsemitruck shared/rsemitruck/armorsync.lua")
    if fail > 0 then print("--- 呼叫處\n" .. callers .. "\n--- 指令名\n" .. senders) end
    local rate = SRC["client/rSemiTruck.lua"]:match("ARMOR_GUARD_WEAR_RATE = ([%d.]+)")
    check("上游的磨損比例還是 0.10", tonumber(rate) == 0.1)
    -- 遊戲遞迴載入 scripts/ 底下全部 .txt（ScriptManager.java:1318-1333）；找出所有裝甲表的檔案與零件
    local armored, ids, dirs = {}, {}, { "../" }
    while #dirs > 0 do
        local dir = table.remove(dirs)
        local sub = {}
        for _, name in ipairs(U.listDirs("dirs", { VEHICLES .. dir })[VEHICLES .. dir]) do
            sub[name] = true
            dirs[#dirs + 1] = dir .. name .. "/"
        end
        for _, name in ipairs(U.listDir(VEHICLES .. dir)) do
            if not sub[name] and name:lower():find("%.txt$") and vehicleScript(dir .. name):find("table%s+armor") then
                armored[#armored + 1] = (dir .. name):gsub("^%.%./vehicles/", "")
                for id in pairs(armorTables(dir .. name)) do ids[id] = true end
            end
        end
    end
    table.sort(armored)
    check("有裝甲表的腳本就是測試讀的這 6 個", table.concat(armored, " ") == "W900_Container.txt templates/template_rSemiTruck.txt"
        .. " templates/template_rSemiTruckBox.txt trailer_Container.txt trailer_rVan.txt vehicles_rSemiTruckLite.txt")
    local names = {}
    for id in pairs(ids) do names[#names + 1] = id end
    table.sort(names)
    check("這些腳本的裝甲零件就是引擎加這 11 種（多了少了都要重核）", table.concat(names, " ") == "DoorFrontLeft DoorFrontRight DoorRear Engine EngineDoor"
        .. " HeadlightLeft HeadlightRight TruckBed WindowFrontLeft WindowFrontRight Windshield* WindshieldRear")
    local version = U.pick(ROOT)
    local override = {}
    for _, name in ipairs(U.listDir(ROOT .. version)) do if name:lower() == "media" then override[1] = name end end
    check("遊戲挑的版本目錄 " .. version .. " 沒有 media（全部來自 common）", #override == 0)
end

print("W900 裝甲補回驗證（rSemiTruck）")
premise()
suite()
print(("%d passed, %d failed"):format(pass, fail))
local failed = fail > 0

if arg and arg[1] == "--mutants" and not failed then
    local MUTANTS = {
        { "只在伺服器裝", "if not isServer() then return end", "" },
        { "偵測上游", 'if not (mods:contains("rSemiTruck") or mods:contains("\\\\rSemiTruck")) then return end', "" },
        { "反斜線 mod id", 'or mods:contains("\\\\rSemiTruck")', "" },
        { "重複安裝", "if prev ~= nil and inner == prev.wrapper then return end", "" },
        { "重複註冊指令", "if prev == nil then Events.OnClientCommand.Add(onCommand) end", "Events.OnClientCommand.Add(onCommand)" },
        { "拒絕次數不沿用", "refused = prev and prev.refused or {}", "refused = {}" },
        { "函式不在也裝", 'if type(inner) ~= "function" then', "if false then" },
        { "logic 不看", 'and (t.logic == "RotatorsLib" or t.logic == "rLib")', "" },
        { "不認 rLib", ' or t.logic == "rLib"', "" },
        { "接受字串", 'if type(want) ~= "number" then return nil, nil, "not a number" end', 'if tonumber(want) == nil then return nil end want = tonumber(want)' },
        { "防護件先驗型別", "local armor, id = armorOf(part), part:getId()", 'if type(want) ~= "number" then return nil, nil, "not a number" end local armor, id = armorOf(part), part:getId()' },
        { "不四捨五入", "math.floor(want + 0.5)", "math.floor(want)" },
        { "往下改也套用", "if not (n > part:getCondition()) or id == \"Engine\" then", "if id == \"Engine\" then" },
        { "引擎照補", "if not (n > part:getCondition()) or id == \"Engine\" then", "if not (n > part:getCondition()) then" },
        { "沒有裝甲表也套用", "if not armor then", "if not armor and type(want) == \"number\" and want > part:getCondition() then return want end if not armor then" },
        { "不看上限", "if n > (tonumber(armor.condition) or 0) then", "if n > 100 then" },
        { "零件沒裝也補", "if not lua.check and not part:getInventoryItem() then", "if false then" },
        { "有 check 的也要物品", "if not lua.check and not part:getInventoryItem() then", "if not part:getInventoryItem() then" },
        { "防護件可以沒裝", "or not guard:getInventoryItem() ", "" },
        { "防護件門檻少 1", "guard:getCondition() < (tonumber(armor.needs.condition) or 0)", "guard:getCondition() < (tonumber(armor.needs.condition) or 0) - 1" },
        { "防護件門檻多 1", "guard:getCondition() < (tonumber(armor.needs.condition) or 0)", "guard:getCondition() <= (tonumber(armor.needs.condition) or 0)" },
        { "不磨損", "return n, lua.repair and guard or nil", "return n, nil" },
        { "頭燈也磨損", "return n, lua.repair and guard or nil", "return n, guard" },
        { "磨損不累積", "md[WEAR_KEY] = sum - wear * REPAIR_PER_WEAR", "md[WEAR_KEY] = 0" },
        { "磨損比例", "local REPAIR_PER_WEAR = 10", "local REPAIR_PER_WEAR = 9" },
        { "磨損記在車上", "local md = guard:getModData()", "local md = v:getModData()" },
        { "磨損照送來的值算", "+ part:getCondition() - before", "+ condition" },
        { "防護件記成拒絕", "if isGuard(v, id) then return nil end", "" },
        { "防護件高於現值記成拒絕", "if isGuard(v, id) then return nil end", 'if isGuard(v, id) and (type(want) ~= "number" or want <= part:getCondition()) then return nil end' },
        { "帳號不淨化", ':gsub(BAD, "?")', "" },
        { "每次都印", "if isPowerOfTen(n) then", "if true then" },
        { "別的指令也記", 'if module ~= "W900" or command ~= "applyArmorRepair" then return end', "" },
        { "殘留的原因", "        refused = nil\n        if not v", "        if not v" },
        { "回報原因不清掉", "    refused = nil\n    if module", "    if module" },
        { "不套用也回 true", "            return false\n", "            return true\n" },
        { "nil 不交給上游", "if not v or not part then return inner(v, part, condition) end", "" },
    }
    local survived = 0
    check("找不到或不只一處的突變會報錯，不會算抓到", not pcall(mutate, "no such text", "") and not pcall(mutate, "return nil", ""))
    failed = fail > 0
    quiet = true
    for _, m in ipairs(MUTANTS) do
        MUTATED, pass, fail = mutate(m[2], m[3]), 0, 0
        local ok, err = pcall(suite)
        local caught = fail > 0 -- 只有斷言抓到才算；突變自己讓測試丟錯不算
        if not caught then survived = survived + 1 end
        print((caught and "  抓到  " or "  漏掉  ") .. m[1] .. (ok and "" or "（錯誤：" .. tostring(err):sub(1, 160) .. "）"))
    end
    MUTATED, quiet, pass, fail = nil, false, 0, 0
    print(("突變 %d/%d"):format(#MUTANTS - survived, #MUTANTS))
    check("所有突變都被抓到", survived == 0)
    failed = failed or fail > 0
end
os.exit(failed and 1 or 0)
