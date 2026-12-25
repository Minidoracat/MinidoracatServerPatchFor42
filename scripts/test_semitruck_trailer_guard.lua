-- 離線測試：半聯結拖車電池與車燈同步的伺服器端驗證（MSP_SemiTruckTrailerGuard）。載入「未修改的」rSemiTruck（本機 Steam 訂閱副本，
--   PZ_WORKSHOP_DIR 可改；檔案在 common/）與原版（PZ_LUA_DIR 可改）：客戶端跑原版掛上、卸下動作與 ISVehicleMenu，加上上游的
--   client/rLib.Events/Vehicle.lua、client/rLib.Commands.lua、client/rSemiTruck.lua；伺服器跑原版 VehicleCommands.lua 與上游
--   server/rLib.Commands.lua。正常掛卸與開關大燈由真的客戶端程式送出，和「沒有本補丁」比對（差分）；其他情境只斷言補丁自己的結果。
-- 假引擎：伺服器與每個客戶端各一份全域環境與車；指令先排隊，pump() 才到伺服器（reversed 時倒序），處理完把伺服器的車抄回客戶端。
-- 這裡讓原版每次都找得到旁邊的拖車，逼上游送出掛上的通知；遊戲裡哪些操作真的會送、兩端實際的同步，看實機情境。
--   lua scripts/test_semitruck_trailer_guard.lua             行為與邊界
--   lua scripts/test_semitruck_trailer_guard.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local WS = (os.getenv("PZ_WORKSHOP_DIR") or "D:/SteamLibrary/steamapps/workshop/content/108600") .. "/"
local GAME = (os.getenv("PZ_LUA_DIR") or "D:/SteamLibrary/steamapps/common/ProjectZomboid/media/lua") .. "/"
local ROOT = WS .. "3409472393/mods/rSemiTruck/"
local LUA = ROOT .. "common/media/lua/"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/rSemiTruck/MSP_SemiTruckTrailerGuard.lua"
local PREFIX = "[MinidoracatServerPatchFor42][rSemiTruck]"
local SERVER = { GAME .. "server/Vehicles/VehicleCommands.lua", LUA .. "shared/rLib.lua", LUA .. "server/rLib.Commands.lua" }
local CLIENT = { GAME .. "client/Vehicles/ISUI/ISVehicleMenu.lua", GAME .. "client/Vehicles/TimedActions/ISAttachTrailerToVehicle.lua",
    GAME .. "client/Vehicles/TimedActions/ISDetachTrailerFromVehicle.lua", LUA .. "shared/rLib.lua", LUA .. "shared/rSemiTruck/ArmorSync.lua",
    LUA .. "client/rLib.Commands.lua", LUA .. "client/rLib.Events/Vehicle.lua", LUA .. "client/rSemiTruck.lua" }
local SRC = {}
for _, list in ipairs({ SERVER, CLIENT }) do for _, f in ipairs(list) do SRC[f] = SRC[f] or U.readFile(f) end end

local TRAILERS = { "Base.SemiTrailerVan", "Base.SemiTrailerVan_mil", "Base.SemiTrailerVanCattle", "Base.SemiTrailerCistern",
    "Base.SemiTrailerContainer", "Base.SemiTrailerCartrailer" }
local TRUCKS = { "Base.SemiTruck", "Base.SemiTruckLite", "Base.SemiTruckBox", "Base.82oshkoshM911", "Base.82oshkoshM911B" }
local VAN, TRUCK, PICKUP = TRAILERS[1], TRUCKS[1], "Base.PickUpTruck"
local BATTERY, LIGHTS = "SetVehicleBattery", "SetVehicleHeadlights"

local pass, fail, quiet = 0, 0, false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then print((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local printed, active, queue, server, clients, reversed
local files = {} -- 換掉上游檔的內容：false＝讀不到、error＝拋錯、字串＝新內容
-- BufferedReader.readLine 的切行（\n、\r\n、\r；最後一行沒有換行也算一行）
local function javaLines(text)
    local lines = {}
    text = text:gsub("\r\n?", "\n")
    if text:sub(-1) ~= "\n" then text = text .. "\n" end
    for line in text:gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
    return lines
end
local function printedMatching(text)
    local n = 0
    for _, line in ipairs(printed) do if line:find(text, 1, true) then n = n + 1 end end
    return n
end
local function newEnv(side)
    local env = { handlers = {}, vehicles = {} }
    for k, v in pairs(_G) do if env[k] == nil then env[k] = v end end
    env._G = env
    env.Events = setmetatable({}, { __index = function(t, name)
        local e = { Add = function(fn)
            env.handlers[name] = env.handlers[name] or {}
            table.insert(env.handlers[name], fn)
        end }
        rawset(t, name, e)
        return e
    end })
    env.fire = function(name, ...) for _, fn in ipairs(env.handlers[name] or {}) do fn(...) end end
    env.isClient = function() return side == "client" end
    env.isServer = function() return side == "server" end
    env.getDebug = function() return false end
    env.require = function() end
    env.instanceof = function(o, class) return type(o) == "table" and o.class == class end
    env.getActivatedMods = function() return { contains = function(_, id) return active[id] == true end } end
    env.getModFileReader = function(mod, path) -- LuaManager.java:6027-6050
        assert(mod == "rSemiTruck" and files[path] ~= error, "boom")
        if files[path] == false then return nil end
        local lines, i = javaLines(files[path] or U.readFile(ROOT .. "common/" .. path)), 0
        return { readLine = function() i = i + 1; return lines[i] end, close = function() end }
    end
    env.print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
        printed[#printed + 1] = table.concat(parts, " ")
    end
    local base = {}
    base.__index = base
    function base:derive() return setmetatable({}, { __index = self }) end
    function base.new(self, character) return setmetatable({ character = character }, { __index = self }) end
    function base.perform() end
    env.ISBaseObject, env.ISBaseTimedAction = base, base
    env.ISVehicleMechanics = { setVisible = function() end }
    env.MSW_MassUtil = {}
    env.Vector2f = { new = function() return { x = 0, y = 0 } end }
    env.Vector3f = { new = function() return { x = function() return 0 end, y = function() return 0 end } end }
    env.getVehicleById = function(id)
        assert(type(id) == "number", "Java 只收數字")
        return env.vehicles[id]
    end
    return env
end
local function run(env, name, src) assert(load(src, "@" .. name, "t", env))() end

-- 車是平行 y 軸的長方形（半寬 1.25），charge＝電池電量，nil 是沒裝電池；opts.battery1：雙電池車
local function newCar(env, id, script, o)
    local v = { class = "BaseVehicle", x = o.x or 100, y = o.y or 100, z = o.z or 0, half = o.half or 3, lights = o.lights or false }
    local item = o.charge and { delta = o.charge, setUsedDelta = function(self, n) assert(type(n) == "number") self.delta = n end } or nil
    v.item = item
    local parts = { Battery = { getInventoryItem = function() return v.item end }, GasTank = { getInventoryItem = function() return v.tank end } }
    v.tank = { delta = 0.5, setUsedDelta = function(self, n) self.delta = n end }
    if o.battery1 then parts.Battery1 = parts.Battery end
    function v:getId() return id end
    function v:getSqlId() return 7000 + id end
    function v:getScript() return { getFullName = function() return script end } end
    function v:getX() return self.x end
    function v:getY() return self.y end
    function v:getZ() return self.rawZ or self.z end
    function v:getMovingSquare() return not self.noSquare and { getZ = function() return self.z end } or nil end
    function v:getCurrentSquare() return self:getMovingSquare() end
    function v:getClosestPointOnExtents(x, y, out)
        assert(out, "沒給輸出參數")
        local dx, dy = math.max(math.abs(x - self.x) - 1.25, 0), math.max(math.abs(y - self.y) - self.half, 0)
        return dx * dx + dy * dy
    end
    function v:getPartById(pid) return parts[pid] end
    function v:getBatteryCharge() return self.item and self.item.delta or 0 end
    function v:getHeadlightsOn() return self.lights end
    function v:setHeadlightsOn(on) assert(type(on) == "boolean") self.lights = on end
    function v:getVehicleTowing() return self.towing end
    function v:getVehicleTowedBy() return self.towedBy end
    function v:addPointConstraint(_, b) if not self.refuseTow then self.towing, b.towedBy = b, self end end
    function v:breakConstraint() if self.towing and not self.refuseTow then self.towing.towedBy, self.towing = nil, nil end end
    function v:transmitPartUsedDelta(part) assert(part) end
    function v:stopAttachingTrailer() end
    function v:getTowingWorldPos() end
    function v:getModData() return {} end
    env.vehicles[id] = v
    return v
end
local function newVehicle(id, script, o)
    for _, c in ipairs(clients) do newCar(c.env, id, script, o) end
    return newCar(server, id, script, o)
end
local function newPlayer(name, x, y, z)
    local p = { class = "IsoPlayer", x = x or 102, y = y or 103.5, z = z or 0 }
    function p:getUsername() return name end
    function p:getX() return self.x end
    function p:getY() return self.y end
    function p:getZ() return self.z end
    function p:getVehicle() return self.vehicle end
    function p:getAccessLevel() return "" end
    function p:isTimedActionInstant() return true end
    function p:DistTo() return self.hitch or 1 end
    return p
end
local function sync() -- 伺服器的狀態同步給每個客戶端
    for _, c in ipairs(clients) do
        for id, v in pairs(server.vehicles) do
            local o = c.env.vehicles[id]
            o.lights = v.lights
            if v.item then o.item.delta = v.item.delta end
            o.towing = v.towing and c.env.vehicles[v.towing:getId()] or nil
            o.towedBy = v.towedBy and c.env.vehicles[v.towedBy:getId()] or nil
        end
    end
end
local function pump()
    local q = queue
    queue = {}
    for i = 1, #q do
        local m = q[reversed and #q + 1 - i or i]
        server.fire("OnClientCommand", m[1], m[2], m[3], m[4])
    end
    sync()
end
local function send(player, cmd, args) -- 直接送一則指令，不經客戶端程式
    queue[#queue + 1] = { "rLib", cmd, player, args }
    pump()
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
local function reset(patched)
    printed, queue, clients, reversed = {}, {}, {}, false
    active = { rSemiTruck = true, MinidoracatServerPatchFor42 = true }
    server = newEnv("server")
    server.DebugType, server.unpack = { VehicleClientCommand = { debugln = function() end } }, table.unpack
    for _, f in ipairs(SERVER) do run(server, f, SRC[f]) end
    if patched then loadPatch() end
    server.fire("OnInitGlobalModData", true)
    for i = 1, 2 do
        local env = newEnv("client")
        env.sendClientCommand = function(p, module, cmd, args) queue[#queue + 1] = { module, cmd, p.server, args } end
        env.ISVehicleTrailerUtils = { getTowableVehicleNear = function(_, a) return env.nearTrailer and env.nearTrailer ~= a and env.nearTrailer or nil end }
        for _, f in ipairs(CLIENT) do
            run(env, f, SRC[f])
            if f:find("shared/rLib.lua", 1, true) then
                local ev = { on = {} } -- shared/rLib.Events.lua 靠引擎的 LuaEventManager，只留同樣的分派與 Current
                function ev.Add(name) ev.on[name] = ev.on[name] or {} end
                function ev.Exists(name) return ev.on[name] ~= nil end
                function ev.On(name, fn) table.insert(ev.on[name], fn) end
                function ev.Run(name, ...)
                    ev.Current = name
                    for _, fn in ipairs(ev.on[name]) do fn(...) end
                    ev.Current = nil
                end
                env.rLib.Events = ev
            end
        end
        local p = newPlayer("player" .. i)
        p.server = newPlayer("player" .. i)
        clients[i] = { env = env, player = p }
    end
end
local function seat(c, id) -- 上車、下車（id = nil）；客戶端與伺服器各一份
    c.player.vehicle = id and c.env.vehicles[id] or nil
    c.player.server.vehicle = id and server.vehicles[id] or nil
end
-- 真的客戶端程式：原版動作 start 送掛上、perform 送卸下，上游在 perform 之後補送電池與車燈
local function attach(c, a, b)
    local env = c.env
    env.nearTrailer = env.vehicles[b]
    local act = env.ISAttachTrailerToVehicle:new(c.player, env.vehicles[a], env.vehicles[b], "trailerTruck", "trailerTruck")
    act:attachTrailer()
    pump()
    act:perform()
    pump()
end
local function detach(c, a)
    local env = c.env
    env.ISDetachTrailerFromVehicle:new(c.player, env.vehicles[a], "trailerTruck"):perform()
    pump()
end
local function toggle(c)
    c.env.ISVehicleMenu.onToggleHeadlights(c.player)
    pump()
end
local function state(id)
    local out = {}
    for i, env in ipairs({ server, clients[1].env, clients[2].env }) do
        local v = env.vehicles[id]
        out[i] = tostring(v.item and v.item.delta) .. "/" .. tostring(v.lights)
    end
    if out[1] ~= out[2] or out[1] ~= out[3] then check("三端不一致：" .. table.concat(out, " "), false) end
    return out[1]
end
local function pair(o) -- 車頭在前（y 97～103）、拖車在後（y 104.5～113.5）
    o = o or {}
    return newVehicle(1, o.truck or TRUCK, { y = 100, charge = o.charge or 0.75, lights = o.lights, battery1 = o.battery1 }),
        newVehicle(2, o.trailer or VAN, { y = 109, half = 4.5, charge = o.trailerCharge or 0.25, lights = o.trailerLights })
end
local function both(fn)
    local raw, patched
    reset(false)
    raw = fn()
    reset(true)
    patched = fn()
    return raw, patched, printedMatching("not applied")
end

local function suite()
    -- 1. 安裝
    reset(true)
    local g, commands = server.MSP_SemiTruckTrailerGuard, server.rLib.Commands
    local B, L = "Server_SetVehicleBattery", "Server_SetVehicleHeadlights"
    check("安裝：兩個函式都包上，各印一行 installed", g ~= nil and commands[B] == g.wrapper[B] and commands[L] == g.wrapper[L] and #printed == 2
        and g.original[B] ~= g.wrapper[B] and printed[1] == PREFIX .. " trailer guard installed for " .. B
        and printed[2] == PREFIX .. " trailer guard installed for " .. L)
    g.rejected.eve = 5
    server.fire("OnInitGlobalModData", false)
    local g2 = server.MSP_SemiTruckTrailerGuard
    check("安裝：再觸發一次不重包、不再印", commands[B] == g.wrapper[B] and commands[L] == g.wrapper[L] and g2.original[B] == g.original[B]
        and g2.original[L] == g.original[L] and #printed == 2)
    local fresh = function(...) return g.original[B](...) end
    commands[B] = fresh
    server.fire("OnInitGlobalModData", false)
    g2 = server.MSP_SemiTruckTrailerGuard
    check("安裝：上游的函式被換掉時包新的那個、沿用拒絕次數", g2.original[B] == fresh and commands[B] == g2.wrapper[B] and commands[B] ~= fresh
        and commands[L] == g.wrapper[L] and g2.rejected.eve == 5)
    printed, active, server = {}, { ["\\rSemiTruck"] = true }, newEnv("server")
    loadPatch()
    check("安裝：mod id 帶反斜線也認得", server.handlers.OnInitGlobalModData ~= nil)
    for _, case in ipairs({ { "單機", "sp", "rSemiTruck" }, { "客戶端", "client", "rSemiTruck" }, { "rSemiTruck 缺席", "server", "MinidoracatServerPatchFor42" } }) do
        printed, active, server = {}, { [case[3]] = true }, newEnv(case[2])
        loadPatch()
        check("安裝：" .. case[1] .. "不註冊事件、不設全域表、不印 log",
            next(server.handlers) == nil and server.MSP_SemiTruckTrailerGuard == nil and #printed == 0)
    end
    for _, case in ipairs({ { "沒有 rLib", nil }, { "沒有 Commands", {} }, { "函式改名", { Commands = {} } } }) do
        printed, active, server = {}, { rSemiTruck = true }, newEnv("server")
        server.rLib = case[2]
        loadPatch()
        local ok = pcall(server.fire, "OnInitGlobalModData", true)
        check("安裝：" .. case[1] .. "時各印一行 NOT installed、不丟錯、不加函式", ok and #printed == 2 and printedMatching("NOT installed for " .. B) == 1
            and printedMatching("NOT installed for " .. L) == 1 and not (case[2] and case[2].Commands and next(case[2].Commands)))
    end
    printed, active, server = {}, { rSemiTruck = true }, newEnv("server")
    server.rLib = { Commands = { [L] = function() end } }
    loadPatch()
    server.fire("OnInitGlobalModData", true)
    check("安裝：只缺一個時另一個照裝", printedMatching("NOT installed for " .. B) == 1 and printedMatching("guard installed for " .. L) == 1
        and server.rLib.Commands[L] == server.MSP_SemiTruckTrailerGuard.wrapper[L])
    for _, path in ipairs({ "media/lua/server/rLib.Commands.lua", "media/lua/client/rSemiTruck.lua" }) do
        local text = U.readFile(ROOT .. "common/" .. path)
        for _, case in ipairs({ { "讀不到", false }, { "讀檔拋錯", error }, { "只改一個字", (text:gsub("function", "functioN", 1)) },
            { "多一行", text .. "\n--" } }) do
            files[path] = case[2]
            printed, active, server = {}, { rSemiTruck = true }, newEnv("server")
            local b, l = function() end, function() end
            server.rLib = { Commands = { [B] = b, [L] = l } }
            loadPatch()
            local ok = pcall(server.fire, "OnInitGlobalModData", true)
            files[path] = nil
            check("安裝：" .. path .. " " .. case[1] .. "＝兩個都不包、印一行", ok and server.rLib.Commands[B] == b and server.rLib.Commands[L] == l
                and #printed == 1 and printedMatching("trailer guard NOT installed: " .. path .. " differs") == 1)
        end
    end

    -- 2. 正常掛上、開關大燈、卸下：6 款拖車 × 5 款車頭加一台別的車 × 車頭有電沒電 × 掛上前大燈開關
    for _, trailer in ipairs(TRAILERS) do
        for _, truck in ipairs({ TRUCKS[1], TRUCKS[2], TRUCKS[3], TRUCKS[4], TRUCKS[5], PICKUP }) do
            local raw, patched, log = both(function()
                local out = {}
                for _, charge in ipairs({ 0.75, 0 }) do
                    for _, lights in ipairs({ false, true }) do
                        pair({ truck = truck, trailer = trailer, charge = charge, lights = lights })
                        attach(clients[1], 1, 2)
                        out[#out + 1] = state(2)
                        seat(clients[2], 1)
                        toggle(clients[2])
                        out[#out + 1] = state(2)
                        toggle(clients[2])
                        out[#out + 1] = state(2)
                        toggle(clients[2])
                        seat(clients[2], nil)
                        detach(clients[1], 1)
                        out[#out + 1] = state(2)
                    end
                end
                return table.concat(out, " ")
            end)
            local on, off = truck == PICKUP and "0.25" or "0.75", "0/false"
            local want = table.concat({ on .. "/false", on .. "/true", on .. "/false", off, on .. "/true", on .. "/false", on .. "/true", off,
                "0.25/false", "0.25/true", "0.25/false", off, "0.25/true", "0.25/false", "0.25/true", off }, " ")
            check(trailer .. " ＋ " .. truck .. "：電量與車燈和沒有本補丁相同、不印 log", raw == patched and patched == want and log == 0)
        end
    end
    -- 同一次操作的兩則指令倒著到
    for _, truck in ipairs({ TRUCK, PICKUP }) do
        local raw, patched, log = both(function()
            local out = {}
            pair({ truck = truck })
            attach(clients[1], 1, 2)
            seat(clients[2], 1)
            reversed = true
            for _ = 1, 3 do
                toggle(clients[2])
                out[#out + 1] = state(2)
            end
            seat(clients[2], nil)
            detach(clients[1], 1)
            reversed = false
            out[#out + 1] = state(2) .. (server.vehicles[2].towedBy and "/attached" or "/free")
            return table.concat(out, " ")
        end)
        local on = truck == PICKUP and "0.25" or "0.75"
        check(truck .. "：兩則指令倒著到，開關燈與卸下的結果相同、不印 log", raw == patched and log == 0
            and patched == on .. "/true " .. on .. "/false " .. on .. "/true 0/false/free")
    end
    -- 雙電池的車頭：上游不同步電量
    local raw, patched, log = both(function()
        pair({ battery1 = true })
        attach(clients[1], 1, 2)
        return state(2)
    end)
    check("雙電池車頭：電量不動、車燈照同步，和沒有本補丁相同", raw == patched and patched == "0.25/false" and log == 0)
    -- 拖車沒裝電池：不丟錯
    raw, patched, log = both(function()
        newVehicle(1, TRUCK, { charge = 0.75 })
        newVehicle(2, VAN, { y = 109, half = 4.5 })
        attach(clients[1], 1, 2)
        detach(clients[1], 1)
        return state(2)
    end)
    check("拖車沒裝電池：和沒有本補丁相同、不印 log", raw == patched and patched == "nil/false" and log == 0)

    -- 3. 掛卸沒有完成時
    local truck, trailer
    for _, c in ipairs({ { "伺服器沒有照做", true }, { "離掛鉤超過 4 格", false, 5 } }) do
        reset(true)
        truck, trailer = pair({ lights = true })
        attach(clients[1], 1, 2)
        truck.refuseTow, clients[1].player.hitch = c[2], c[3]
        detach(clients[1], 1)
        check("卸下沒有完成（" .. c[1] .. "）：通知照收、不印 log", state(2) == "0/false" and trailer.towedBy == truck and printedMatching("not applied") == 0)
    end
    reset(true)
    truck = pair({ lights = true })
    truck.refuseTow = true
    attach(clients[1], 1, 2)
    check("掛上沒有完成：電量與車燈不動，記 log", state(2) == "0.25/false" and printedMatching("(trailer not attached) by player1 (1 total)") == 1
        and server.MSP_SemiTruckTrailerGuard.rejected.player1 == 2)

    -- 4. 數值由伺服器決定
    local eve = newPlayer("eve")
    for _, tow in ipairs({ true, false }) do
        reset(true)
        truck, trailer = pair({ trailerCharge = tow and 0.75 or 0.25 })
        if tow then truck:addPointConstraint(nil, trailer) end
        local ok = true
        for _, bad in ipairs({ 1, 0.5, 5, -1, 1e300, math.huge, -math.huge, 0 / 0, "1", true, {} }) do
            send(eve, BATTERY, { vehicleId = 2, battery = bad })
            ok = ok and trailer.item.delta == (tow and 0.75 or 0.25)
        end
        send(eve, BATTERY, { vehicleId = 2 })
        send(eve, LIGHTS, { vehicleId = 2, set = true })
        check((tow and "掛著" or "沒掛") .. "：電量與車燈由伺服器決定", ok and trailer.item.delta == (tow and 0.75 or 0.25) and trailer.lights == false)
        check((tow and "掛著：不記 log" or "沒掛：記 log"), (printedMatching("not applied") == 0) == tow)
        send(eve, BATTERY, { vehicleId = 2, battery = 0 })
        send(eve, BATTERY, { vehicleId = 2, battery = 0, partId = "Battery" })
        trailer.lights, printed = true, {}
        send(newPlayer("odd1"), LIGHTS, { vehicleId = 2, set = "yes" })
        send(newPlayer("odd2"), LIGHTS, { vehicleId = 2 })
        check((tow and "掛著" or "沒掛") .. "：開關不是布林就不動、記 log", trailer.lights == true and printedMatching("(neither on nor off)") == 2)
        send(eve, LIGHTS, { vehicleId = 2, set = false })
        check((tow and "掛著" or "沒掛") .. "：送 0 與關燈都照收", trailer.item.delta == 0 and trailer.lights == false)
    end
    for _, c in ipairs({ { "站在旁邊、車頭沒開燈", false, nil, false }, { "站在旁邊、車頭開著燈", true, nil, true }, { "坐在拖它的車上", false, 1, true },
        { "坐在拖車裡、車頭沒開燈", false, 2, false } }) do
        for _, was in ipairs({ false, true }) do
            reset(true)
            truck, trailer = pair({ lights = c[2], trailerLights = was })
            truck:addPointConstraint(nil, trailer)
            local p = newPlayer("bob")
            p.vehicle = server.vehicles[c[3] or 0]
            send(p, LIGHTS, { vehicleId = 2, set = true })
            check("掛著要開燈（原本" .. (was and "亮" or "暗") .. "）：" .. c[1] .. (c[4] and "＝亮" or "＝不變") .. "、不記 log",
                trailer.lights == (c[4] or was) and printedMatching("not applied") == 0)
        end
    end

    for _, c in ipairs({ { "沒電的車頭", { charge = 0 } }, { "雙電池的車頭", { battery1 = true } }, { "別的車", { truck = PICKUP } } }) do
        reset(true)
        truck, trailer = pair(c[2])
        truck:addPointConstraint(nil, trailer)
        for _, n in ipairs({ 1, 0.5 }) do send(eve, BATTERY, { vehicleId = 2, battery = n }) end
        check("掛在" .. c[1] .. "後面：電量不變、不記 log", trailer.item.delta == 0.25 and printedMatching("not applied") == 0)
    end

    -- 5. 零件只收電池；別的車不收；車不存在、編號不是數字不丟錯
    reset(true)
    truck, trailer = pair()
    truck:addPointConstraint(nil, trailer)
    local car = newVehicle(3, "Base.CarNormal", { x = 104, y = 103, charge = 0.5 })
    for _, part in ipairs({ "GasTank", "battery", "", 1, true }) do send(eve, BATTERY, { vehicleId = 2, battery = 1, partId = part }) end
    check("別的零件：拖車的電池與油箱都不變、記 5 次", trailer.item.delta == 0.25 and trailer.tank.delta == 0.5
        and server.MSP_SemiTruckTrailerGuard.rejected.eve == 5 and printedMatching("(not the battery) by eve (1 total)") == 1)
    for _, id in ipairs({ 1, 3 }) do
        send(eve, BATTERY, { vehicleId = id, battery = 1 })
        send(eve, BATTERY, { vehicleId = id, battery = 0 })
        send(eve, LIGHTS, { vehicleId = id, set = true })
    end
    check("車頭與別的車：電量與車燈不變、記 6 次", truck.item.delta == 0.75 and car.item.delta == 0.5 and not truck.lights and not car.lights
        and server.MSP_SemiTruckTrailerGuard.rejected.eve == 11)
    local n, ok = #printed, true
    for _, id in ipairs({ -1, 99 }) do
        send(eve, BATTERY, { vehicleId = id, battery = 0 })
        send(eve, LIGHTS, { vehicleId = id, set = false })
    end
    for _, id in ipairs({ "2", true, {} }) do
        ok = pcall(send, eve, BATTERY, { vehicleId = id, battery = 0 }) and pcall(send, eve, LIGHTS, { vehicleId = id, set = false }) and ok
    end
    ok = pcall(send, eve, BATTERY, {}) and ok
    check("車不存在、編號不是數字：安靜不動", ok and #printed == n and server.MSP_SemiTruckTrailerGuard.rejected.eve == 11 and trailer.item.delta == 0.25)

    -- 6. 送的人在哪裡
    local function tryFrom(attached, x, y, z, sit)
        reset(true)
        truck, trailer = pair({ lights = true })
        truck:addPointConstraint(nil, trailer)
        trailer.lights = true
        if not attached then truck:breakConstraint() end
        local p = newPlayer("bob", x, y, z)
        newVehicle(3, "Base.CarNormal", { x = 104, y = 103, charge = 0.5 })
        p.vehicle = sit and server.vehicles[sit] or nil
        send(p, BATTERY, { vehicleId = 2, battery = 0 })
        send(p, LIGHTS, { vehicleId = 2, set = false })
        local got = tostring(trailer.item.delta) .. "/" .. tostring(trailer.lights)
        assert(got == "0/false" or got == "0.25/true", got)
        return got == "0/false", printedMatching("(not in or next to it) by bob (1 total)")
    end
    for _, c in ipairs({
        { "掛鉤旁", true, true, 102, 103.5 }, { "拖車尾 6 格", true, true, 100, 119.5 }, { "拖車尾 6.1 格", false, true, 100, 119.6 },
        { "車頭前 6 格（離拖車更遠）", true, true, 100, 91 }, { "車頭前 6.1 格", false, true, 100, 90.9 },
        { "沒掛著、車頭前 5 格", false, false, 100, 92 }, { "沒掛著、拖車旁", true, false, 102, 105 },
        { "坐在車頭裡", true, true, 100, 100, 0, 1 }, { "坐在拖車裡", true, true, 100, 109, 0, 2 }, { "坐在旁邊別台車裡", false, true, 104, 103, 0, 3 },
        { "沒掛著、坐在原本的車頭裡", false, false, 100, 100, 0, 1 },
        { "樓上（z 1）", false, true, 102, 103.5, 1 }, { "樓梯上（z 0.9）", true, true, 102, 103.5, 0.9 },
    }) do
        local got, lines = tryFrom(c[3], c[4], c[5], c[6], c[7])
        check("位置：" .. c[1] .. (c[2] and "照收" or "不收、記 log"), got == c[2] and lines == (c[2] and 0 or 1))
    end
    reset(true)
    truck, trailer = pair()
    trailer.z, trailer.rawZ = 1, 2.45 -- 剛收到物理封包：getZ() 是公尺
    send(newPlayer("bob", 102, 105, 1), BATTERY, { vehicleId = 2, battery = 0 })
    check("樓層：看車所在格子，不看 getZ()", trailer.item.delta == 0)
    trailer.item.delta, trailer.noSquare, trailer.rawZ = 0.25, true, 1
    send(newPlayer("bob", 102, 105, 1), BATTERY, { vehicleId = 2, battery = 0 })
    check("樓層：剛載入沒有格子時看 getZ()", trailer.item.delta == 0)

    -- 7. log：每人第 1、10、100 次各一行；寫車種、存檔編號、零件、值與原因；帳號與客戶端送來的內容淨化、截短
    reset(true)
    newVehicle(3, "Base.CarNormal", { x = 104, y = 103, charge = 0.5 })
    printed = {}
    for _ = 1, 120 do send(eve, BATTERY, { vehicleId = 3, battery = 0.5, partId = "x\ny" .. ("z"):rep(500) }) end
    send(newPlayer("a\nb\27c"), LIGHTS, { vehicleId = 3, set = true })
    send(newPlayer("tab"), BATTERY, { vehicleId = 3, battery = { 1, 2 }, partId = { a = 1 } })
    check("log：送來的是表只寫型別", printedMatching("part=table value=table (not a semi trailer) by tab") == 1)
    check("log：120 次印 3 行，另一人各自算", #printed == 5 and printedMatching("by eve (10 total)") == 1 and printedMatching("by eve (100 total)") == 1
        and printed[1] == PREFIX .. " trailer request not applied: battery Base.CarNormal vehicle=7003 part=x?y" .. ("z"):rep(37)
            .. " value=0.5 (not a semi trailer) by eve (1 total)"
        and printed[4] == PREFIX .. " trailer request not applied: set Base.CarNormal vehicle=7003 part=nil value=true (not a semi trailer) by a?b?c (1 total)")
end

-- ===== 前提：上游的車種清單和補丁相同；正式服只有 rSemiTruck 送這兩個指令 =====
local function names(src, from)
    local body, out = src:match(from .. "(.-)\n[}e]"), {}
    for name in assert(body, "找不到 " .. from):gmatch('"(Base%.[%w_]+)"') do out[#out + 1] = name end
    table.sort(out)
    return table.concat(out, " ")
end
local function code(src) return (src:gsub("\r", ""):gsub("%-%-%[%[.-%]%]", ""):gsub("%-%-[^\n]*", "")) end -- 註解裡的不算
local function sorted(t)
    local out = table.move(t, 1, #t, 1, {})
    table.sort(out)
    return table.concat(out, " ")
end
local function premise()
    print("前提：上游清單與正式服 MOD（scripts/ki5trim/prodmods.txt）")
    local client, patch = code(SRC[LUA .. "client/rSemiTruck.lua"]), code(U.readFile(PATCH))
    check("拖車 6 款：上游 IsSemiTrailer＝補丁＝測試", names(client, "function IsSemiTrailer%(") == sorted(TRAILERS)
        and names(patch, "local TRAILER = {") == sorted(TRAILERS))
    check("車頭 5 款：上游 IsSemiTruckAny＝補丁＝測試", names(client, "function IsSemiTruckAny%(") == sorted(TRUCKS)
        and names(patch, "local TRUCK = {") == sorted(TRUCKS))
    local compared = 0
    for path, lines, hash in U.readFile(PATCH):gmatch('path = "([^"]+)", lines = (%d+), hash = (%d+)') do
        local raw = U.readFile(ROOT .. "common/" .. path)
        local h, text = 0, javaLines(raw)
        check(path .. " 是純 ASCII（離線按位元組算、引擎按 UTF-16 字元算）", not raw:find("[\128-\255]"))
        for _, line in ipairs(text) do
            for i = 1, #line do h = (h * 31 + line:byte(i)) % 2147483647 end
            h = (h * 31 + 10) % 2147483647
        end
        compared = compared + 1
        check(("補丁核對的 %s 和本機副本相同（本機 lines = %d, hash = %d）"):format(path, #text, h), #text == tonumber(lines) and h == tonumber(hash))
    end
    check("補丁核對兩個上游檔", compared == 2)
    local users, total = {}, 0
    for rel, f in pairs(U.prodLuaFiles("scripts/ki5trim/prodmods.txt", WS)) do
        total = total + 1
        if f.id ~= "MinidoracatServerPatchFor42" then
            local raw = U.readFile(f.path)
            if raw:find(BATTERY, 1, true) or raw:find(LIGHTS, 1, true) then users[#users + 1] = (f.id .. " " .. rel):lower() end
        end
    end
    table.sort(users)
    local list = table.concat(users, "\n")
    check("掃到檔案（" .. total .. " 個）", total > 1000)
    check("寫這兩個指令的只有上游客戶端、伺服器各一檔與 Vehicle Manager 的指令閘門", list:gsub("[^\n]*minidoracatvehiclemanager_commandgate%.lua\n?", "")
        == "rsemitruck client/rsemitruck.lua\nrsemitruck server/rlib.commands.lua")
    if fail > 0 then print(list) end
    local version = U.pick(ROOT)
    local media = false
    for _, name in ipairs(U.listDir(ROOT .. version)) do media = media or name:lower() == "media" end
    check("遊戲挑的版本目錄 " .. version .. " 沒有 media（全部來自 common）", not media)
end

print("半聯結拖車電池與車燈（rSemiTruck）")
premise()
suite()
print(("%d passed, %d failed"):format(pass, fail))
local failed = fail > 0

if arg and arg[1] == "--mutants" and not failed then
    local MUTANTS = {
        { "只在伺服器裝", "if not isServer() then return end", "" },
        { "偵測上游", 'if not (mods:contains("rSemiTruck") or mods:contains("\\\\rSemiTruck")) then return end', "" },
        { "反斜線 mod id", 'or mods:contains("\\\\rSemiTruck")', "" },
        { "重複安裝", "if inner ~= nil and inner == prev.wrapper[name] then", "if false then" },
        { "拒絕次數不沿用", "rejected = prev.rejected }", "rejected = {} }" },
        { "函式不在也裝", 'elseif type(inner) == "function" then', "elseif true then" },
        { "不核對上游檔", "if not reviewed(file) then", "if false then" },
        { "只比行數", "return n == file.lines and h == file.hash", "return n == file.lines" },
        { "讀檔拋錯當成相同", "return ok and matches", "return matches" },
        { "少一款拖車", '["Base.SemiTrailerCartrailer"] = true,', "" },
        { "少一款車頭", '["Base.82oshkoshM911B"] = true,', "" },
        { "不看車種", "if not TRAILER[v:getScript():getFullName()] then", "if false then" },
        { "不看在場", "if not present(player, v, tow) then", "if false then" },
        { "距離少 0.05", "<= NEAR * NEAR", "< (NEAR - 0.05) * NEAR" },
        { "距離多 0.15", "<= NEAR * NEAR", "<= (NEAR + 0.3) * NEAR" },
        { "不看樓層", "if math.floor(player:getZ()) ~= z then return false end", "" },
        { "樓層看 getZ()", "local z = sq ~= nil and sq:getZ() or math.floor(v:getZ())", "local z = math.floor(v:getZ())" },
        { "樓層不退回 getZ()", "sq ~= nil and sq:getZ() or math.floor(v:getZ())", "sq ~= nil and sq:getZ() or 0" },
        { "坐車上的不看是哪台", "if pv ~= nil then return pv == v or pv == tow end", "if pv ~= nil then return true end" },
        { "坐車上的改看距離", "if pv ~= nil then return pv == v or pv == tow end", "" },
        { "拖車頭裡的人不收", "return pv == v or pv == tow", "return pv == v" },
        { "只看拖車的距離", "return beside(player, v) or tow ~= nil and beside(player, tow)", "return beside(player, v)" },
        { "不看零件", 'if args.partId ~= nil and args.partId ~= "Battery" then', "if false then" },
        { "照客戶端的電量", "if args.battery == 0 then return 0 end", 'if type(args.battery) == "number" then return args.battery end' },
        { "一律設 0", "if args.battery == 0 then return 0 end", "do return 0 end" },
        { "掛著不收歸零", "if args.battery == 0 then return 0 end", "if args.battery == 0 and tow == nil then return 0 end" },
        { "掛著照客戶端的電量", "return charge > 0 and charge or nil", 'return charge > 0 and type(args.battery) == "number" and args.battery or nil' },
        { "車頭沒電也同步", "return charge > 0 and charge or nil", "return charge" },
        { "別的車拖也同步電量", "not TRUCK[tow:getScript():getFullName()] or ", "" },
        { "雙電池也同步", ' or tow:getPartById("Battery1") ~= nil', "" },
        { "掛著誰都能開燈", "return player:getVehicle() == tow or tow:getHeadlightsOn()", "return true" },
        { "開燈只照車頭", "return player:getVehicle() == tow or tow:getHeadlightsOn()", "return tow:getHeadlightsOn()" },
        { "開燈只收車上的人", "return player:getVehicle() == tow or tow:getHeadlightsOn()", "return player:getVehicle() == tow" },
        { "坐在拖車裡也能開燈", "return player:getVehicle() == tow or", "return player:getVehicle() ~= nil or" },
        { "不能開燈時改成關燈", "tow:getHeadlightsOn() or nil", "tow:getHeadlightsOn()" },
        { "關燈照車頭", "if args.set == false then return false end", "if tow ~= nil then return tow:getHeadlightsOn() end" },
        { "不是布林也關燈", 'if args.set ~= true then return nil, "neither on nor off" end', "if args.set ~= true then return false end" },
        { "沒掛著可以開燈", 'if tow == nil then return nil, "trailer not attached" end\n        return player', "if tow == nil then return true end\n        return player" },
        { "關燈當成不套用", "if value == nil then return end", "if not value then return end" },
        { "編號不驗型別", 'if type(args.vehicleId) ~= "number" then return end', 'assert(type(args.vehicleId) == "number")' },
        { "車不存在也記", "if v == nil then return end", "if v == nil then print('x') return end" },
        { "每次都印", "if isPowerOfTen(n) then", "if true then" },
        { "不淨化", '(x:sub(1, 40):gsub(BAD, "?"))', "x:sub(1, 40)" },
        { "不截短", "x:sub(1, 40):gsub", "x:gsub" },
        { "表照印", 'type(x) == "table" and "table" or tostring(x)', "tostring(x)" },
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
