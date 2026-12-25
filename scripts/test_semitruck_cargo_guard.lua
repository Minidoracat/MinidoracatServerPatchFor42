-- 離線測試：W900 冷凍櫃、冰箱與貨櫃、載車拖車裝卸的伺服器端驗證（MSP_SemiTruckCargoGuard）。載入「未修改的」rSemiTruck（本機 Steam 訂閱
--   副本，PZ_WORKSHOP_DIR 可改；檔案在 common/）：客戶端跑上游的選單與 4 個裝卸動作、冷凍櫃輪盤與冰箱開關，伺服器跑上游的兩個指令檔。
--   正常操作由真的客戶端程式送出，和「沒有本補丁」比對（差分）；不合規的指令斷言上游一台車都沒碰到。
-- 假引擎：車是有方向的長方形（四款車的尺寸取自上游腳本），伺服器與客戶端各一份，可以有位置差。msw 四個只比「交給上游的內容」，
--   搬物品、生成車輛與兩端同步看實機情境 w900cargo-mp。
--   lua scripts/test_semitruck_cargo_guard.lua             行為與邊界
--   lua scripts/test_semitruck_cargo_guard.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local WS = (os.getenv("PZ_WORKSHOP_DIR") or "D:/SteamLibrary/steamapps/workshop/content/108600") .. "/"
local ROOT = WS .. "3409472393/mods/rSemiTruck/"
local COMMON = ROOT .. "common/"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/shared/Patches/rSemiTruck/MSP_SemiTruckCargoGuard.lua"
local PREFIX = "[MinidoracatServerPatchFor42][rSemiTruck]"
local W900, MSW, MENU = "media/lua/server/W900Commands.lua", "media/lua/server/MSW_Common_Commands.lua", "media/lua/client/MSW_ISVehicleMenu.lua"
local RADIAL, TOGGLE = "media/lua/client/W900_FreezerRadial.lua", "media/lua/client/W900_TsarsLibFreezerMPFix.lua"
local ACTION = "media/lua/client/TimedActions/"
local CLIENT = { ACTION .. "W900_ISLoadContainer.lua", ACTION .. "W900_ISUnloadContainer.lua", ACTION .. "MSW_ISLoadVehicle.lua",
    ACTION .. "MSW_ISLaunchVehicle.lua", MENU, RADIAL, TOGGLE }
local SRC = {}
for _, f in ipairs({ W900, MSW, table.unpack(CLIENT) }) do SRC[f] = U.readFile(COMMON .. f) end
local COMMANDS = { "W900.toggleFreezer", "W900.toggleFridge", "msw.loadContainer", "msw.unloadContainer", "msw.loadVehicle", "msw.launchVehicle" }
-- 每個指令核對的檔
local FILES = {
    ["W900.toggleFreezer"] = { W900, RADIAL, TOGGLE }, ["W900.toggleFridge"] = { W900, TOGGLE },
    ["msw.loadContainer"] = { MSW, MENU, CLIENT[1] }, ["msw.unloadContainer"] = { MSW, MENU, CLIENT[2] },
    ["msw.loadVehicle"] = { MSW, MENU, CLIENT[3] }, ["msw.launchVehicle"] = { MSW, MENU, CLIENT[4] },
}
local CRATE, BOX, DECK, LOWBED = "Base.SemiTrailerContainer", "Base.W900_Container", "Base.SemiTrailerCartrailer", "Base.SemiTrailerLowBed"
local FREEZER, FREEZER_MIL, FRIDGE, FRIDGE_MIL, CAR = "Base.SemiTruckBox", "Base.SemiTruckBox_mil", "Base.SemiTruck", "Base.SemiTruck_mil", "Base.CarNormal"

local pass, fail, quiet = 0, 0, false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then print((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
-- 長寬與重心位移：腳本的 physicsChassisShape、centerOfMassOffset 乘上模型 scale（VehicleScript.java 的 Loaded）
local function shapeOf(file, name)
    local text = U.readFile(COMMON .. "media/scripts/vehicles/" .. file)
    local scale = tonumber(text:match("scale%s*=%s*([%d.]+)"))
    local x, z = text:match("physicsChassisShape%s*=%s*([%d.]+)%s+[%d.]+%s+([%d.]+)")
    local cz = text:match("centerOfMassOffset%s*=%s*[%d.-]+%s+[%d.-]+%s+([%d.-]+)")
    assert(text:find("vehicle " .. name:sub(6) .. "%f[%W]"), name)
    return { x = x * scale, z = z * scale, cz = cz * scale }
end
local SHAPE = { [CRATE] = shapeOf("trailer_Container.txt", CRATE), [BOX] = shapeOf("W900_Container.txt", BOX), [DECK] = shapeOf("trailer_cartrailer.txt", DECK),
    [LOWBED] = shapeOf("trailer_lowbed.txt", LOWBED), [CAR] = { x = 1.9, z = 4.6, cz = 0.1 } }
local TRUCK_SHAPE = { x = 2.6, z = 8, cz = 0.5 }

local printed, active, server, client, upstream, touched
local files = {} -- 換掉上游檔的內容：false＝讀不到、error＝拋錯、字串＝新內容
-- BufferedReader.readLine 的切行（\n、\r\n、\r；最後一行沒有換行也算一行）
local function javaLines(text)
    local lines = {}
    text = text:gsub("\r\n?", "\n")
    if text:sub(-1) ~= "\n" then text = text .. "\n" end
    for line in text:gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
    return lines
end
local function newVec() return { x = function(s) return s[1] end, y = function(s) return s[2] end, z = function(s) return s[3] end } end

local Part, Vehicle, Player = {}, {}, {}
Part.__index, Vehicle.__index, Player.__index = Part, Vehicle, Player
function Part:getId() return self.id end
function Part:getInventoryItem() return self.item end
function Part:getModData() return self.md end
function Part:getTable(name) return self.tables and self.tables[name] end
function Part:setLightActive(on) self.light = on end
function Part:getItemContainer()
    local part = self
    return self.box and { setType = function(_, t) part.box.type = t end, setCustomTemperature = function(_, t) part.box.temp = t end,
        getTemprature = function() return part.box.temp end } or nil
end
-- 朝向 yaw：0＝北（-y）；車身座標 +z 朝車頭、+x 朝左（上游選單的 Left 是 +x）
local function axes(v) return math.sin(v.yaw), -math.cos(v.yaw) end
function Vehicle:getWorldPos(x, _, z, out)
    local fx, fy = axes(self)
    out[1], out[2], out[3] = self.x + fx * z + fy * x, self.y + fy * z - fx * x, self.z
    return out
end
local function toLocal(v, x, y)
    local fx, fy = axes(v)
    return (x - v.x) * fy - (y - v.y) * fx, (x - v.x) * fx + (y - v.y) * fy
end
function Vehicle:getClosestPointOnExtents(x, y, out)
    local s, lx, lz = self.shape, toLocal(self, x, y)
    local x0, x1, z0, z1 = -s.x / 2, s.x / 2, s.cz - s.z / 2, s.cz + s.z / 2
    local cx, cz = math.max(x0, math.min(x1, lx)), math.max(z0, math.min(z1, lz))
    if cx == lx and cz == lz then -- 框內的點量到最近的邊（BaseVehicle.java:5025-5050）
        local d = math.min(lx - x0, x1 - lx, lz - z0, z1 - lz)
        if d == lx - x0 then cx = x0 elseif d == x1 - lx then cx = x1 elseif d == lz - z0 then cz = z0 else cz = z1 end
    end
    self:getWorldPos(cx, 0, cz, out)
    return (out[1] - x) ^ 2 + (out[2] - y) ^ 2
end
-- 車身和格子有沒有重疊（分離軸）
local function covers(v, gx, gy)
    if (gx - v.x) ^ 2 + (gy - v.y) ^ 2 > 200 then return false end -- 最長的車從中心到角落 9 格
    local s, fx, fy = v.shape, axes(v)
    local quad = {}
    for i, c in ipairs({ { 1, 1 }, { 1, -1 }, { -1, -1 }, { -1, 1 } }) do quad[i] = v:getWorldPos(c[1] * s.x / 2, 0, s.cz + c[2] * s.z / 2, newVec()) end
    for _, a in ipairs({ { 1, 0 }, { 0, 1 }, { fx, fy }, { fy, -fx } }) do
        local lo, hi, lo2, hi2 = math.huge, -math.huge, math.huge, -math.huge
        for _, p in ipairs(quad) do local d = p[1] * a[1] + p[2] * a[2]; lo, hi = math.min(lo, d), math.max(hi, d) end
        for _, p in ipairs({ { gx, gy }, { gx + 1, gy }, { gx, gy + 1 }, { gx + 1, gy + 1 } }) do
            local d = p[1] * a[1] + p[2] * a[2]
            lo2, hi2 = math.min(lo2, d), math.max(hi2, d)
        end
        if hi <= lo2 or hi2 <= lo then return false end
    end
    return true
end
function Vehicle:getScript()
    local v = self
    return { getFullName = function() return v.name end, getName = function() return v.name:match("%.(.+)") end,
        getPhysicsChassisShape = function() return { x = function() return v.shape.x end, z = function() return v.shape.z end } end }
end
function Vehicle:getId() return self.id end
function Vehicle:getSqlId() return self.id + 7000 end
function Vehicle:getX() return self.x end
function Vehicle:getY() return self.y end
function Vehicle:getZ() return self.z end
function Vehicle:getMovingSquare() if self.broken then error("boom") end local z = self.floor; return z and { getZ = function() return z end } end
function Vehicle:getSquare() return { getZ = function() return 0 end } end
function Vehicle:getPartById(id) return self.parts[id] end
function Vehicle:getVehicleTowedBy() return self.tow end
function Vehicle:isRemovedFromWorld() return false end
function Vehicle:isDriver(player) return player.vehicle == self end
function Vehicle:getEmitter() return { playSound = function() end, stopSoundByName = function() end } end
function Vehicle:transmitPartModData(part) assert(part.id); self.sent[#self.sent + 1] = part.id end
function Vehicle:transmitPartItem() end
function Player:getVehicle() return self.vehicle end
function Player:getX() return self.x end
function Player:getY() return self.y end
function Player:getZ() return self.z end
function Player:getUsername() return self.name end
function Player:getPlayerNum() return 0 end
function Player:isTimedActionInstant() return false end
function Player:Say() end

local function newEnv(side)
    local env = { handlers = {}, vehicles = {}, slices = {}, side = side }
    for k, v in pairs(_G) do if env[k] == nil then env[k] = v end end
    env._G = env
    env.Events = setmetatable({}, { __index = function(t, name)
        local e = { Remove = function() end, Add = function(fn)
            assert(type(fn) == "function")
            env.handlers[name] = env.handlers[name] or {}
            table.insert(env.handlers[name], fn)
        end }
        rawset(t, name, e)
        return e
    end })
    env.isClient = function() return side == "client" end
    env.isServer = function() return side == "server" end
    env.require = function() end
    env.instanceof = function(o, class) return class == "BaseVehicle" and getmetatable(o) == Vehicle end
    env.getActivatedMods = function() return { contains = function(_, id) return active[id] == true end } end
    env.getModFileReader = function(mod, path) -- LuaManager.java:6027-6050
        assert(mod == "rSemiTruck" and files[path] ~= error, "boom")
        if files[path] == false then return nil end
        local lines, i = javaLines(files[path] or SRC[path]), 0
        return { readLine = function() i = i + 1; return lines[i] end, close = function() end }
    end
    env.print = function(...) printed[#printed + 1] = table.concat({ ... }, "\t") end
    env.Vector3f, env.Vector2f = { new = newVec }, { new = newVec }
    env.getVehicleById = function(id) -- 模擬 Java 的整數轉型
        id = id ~= id and 0 or math.tointeger(math.max(-2 ^ 31, math.min(2 ^ 31 - 1, id < 0 and math.ceil(id) or math.floor(id)))) & 0xFFFF
        local v = env.vehicles[id]
        if upstream and v then touched = touched + 1 end
        return v
    end
    env.getCell = function() return { getGridSquare = function(_, x, y, z)
        x, y, z = math.floor(x), math.floor(y), math.floor(z)
        local function find(name)
            for _, v in pairs(env.vehicles) do if (not name or v.name == name) and covers(v, x, y) then return v end end
        end
        return { getX = function() return x end, getY = function() return y end, getZ = function() return z end, isFree = function() return true end,
            isSomethingTo = function() return false end, isVehicleIntersecting = function() return find() ~= nil end, getVehicleContainer = function() return find() end }
    end } end
    env.getText = function(key) return key end
    env.getTexture = function() end
    env.setGameSpeed = function() end
    if side == "client" then
        env.ISVehicleMenu = { showRadialMenuOutside = function() end, showRadialMenu = function() end, getVehicleToInteractWith = function(p) return p.target end }
        env.ISCommonMenu = { ToggleDeviceFridge = function() error("沒走 W900 的指令") end }
        env.ISBaseTimedAction = { derive = function(self) return setmetatable({}, { __index = self }) end, perform = function() end }
        env.getPlayerRadialMenu = function() return { addSlice = function(_, label, _, fn, ...)
            local args = table.pack(...)
            env.slices[#env.slices + 1] = { label = label, run = function() fn(table.unpack(args, 1, args.n)) end }
        end } end
        env.luautils = { walkAdj = function() return true end }
        env.ISTimedActionQueue = { add = function(action) assert(action:isValid()); action:perform() end }
        env.sendClientCommand = function(player, module, command, args) env.sent = { module, command, args, player } end
    else
        env.rSemiTruck = { ArmorSync = {} }
    end
    return env
end
local MUTATED
local function run(env, name, text) assert(load(text, "@" .. name, "t", env))() end
local function mutate(from, to)
    local source = U.readFile(PATCH)
    local a, b = source:find(from, 1, true)
    assert(a and not source:find(from, b + 1, true), "找不到或不只一處：" .. from)
    return source:sub(1, a - 1) .. to .. source:sub(b + 1)
end
local function loadPatch() run(server, PATCH, MUTATED or U.readFile(PATCH)) end
local function reset(patched, side, mod)
    printed, active, upstream, touched = {}, { [mod or "rSemiTruck"] = true }, false, 0
    server, client = newEnv(side or "server"), newEnv("client")
    if patched then loadPatch() end
    if side then return end
    run(server, W900, SRC[W900])
    run(server, MSW, SRC[MSW])
    for _, f in ipairs(CLIENT) do run(client, f, SRC[f]) end
end

local function newPart(id, o)
    return setmetatable({ id = id, item = o.item, md = o.md or {}, tables = o.tables, box = o.box and { type = id, temp = 1 } }, Part)
end
-- 兩端各放一台；drift 是伺服器看到的位置差
local function place(name, id, x, y, yaw, o)
    o = o or {}
    for _, env in ipairs({ server, client }) do
        local d = env == server and o.drift or { 0, 0, 0 }
        local parts = {}
        for pid, p in pairs(o.parts or {}) do parts[pid] = newPart(pid, p) end
        env.vehicles[id] = setmetatable({ name = name, id = id, x = x + d[1], y = y + d[2], z = o.z or 0, floor = o.floor or 0, yaw = yaw + d[3],
            shape = o.shape or SHAPE[name] or TRUCK_SHAPE, parts = parts, sent = {} }, Vehicle)
    end
    return server.vehicles[id], client.vehicles[id]
end
local function tow(truck, trailer) for _, env in ipairs({ server, client }) do env.vehicles[trailer].tow = env.vehicles[truck] end end
-- 站在車身外 dist 格（車身座標的方向 a：0 前、90 左、180 後、270 右，加上沿車身的位移 along）
local function playerAt(vid, dist, side, along, o)
    local v = client.vehicles[vid]
    local s, x, z = v.shape, 0, 0
    if side == "left" then x, z = s.x / 2 + dist, s.cz + (along or 0) elseif side == "right" then x, z = -s.x / 2 - dist, s.cz + (along or 0)
    elseif side == "front" then x, z = along or 0, s.cz + s.z / 2 + dist else x, z = along or 0, s.cz - s.z / 2 - dist end
    local at = v:getWorldPos(x, 0, z, newVec())
    o = o or {}
    return setmetatable({ name = o.name or "ann", x = at[1], y = at[2], z = o.z or 0 }, Player)
end
local function sit(vid, name)
    local s = server.vehicles[vid]
    return setmetatable({ name = name or "ann", x = s.x, y = s.y, z = 0, vehicle = s }, Player)
end
-- 上游選單的落點公式（computeContainerUnloadSquare、launchVehicle）套在伺服器那台拖車上
local function spot(dir, dist)
    local v, at = server.vehicles[1], nil
    if dir == "Back" then at = v:getWorldPos(0, 0, -(v.shape.z - 2 * 2.3769 + 1), newVec())
    elseif dir then at = v:getWorldPos((v.shape.x + 1) * (dir == "Left" and 1 or -1), 0, 0, newVec())
    else at = v:getWorldPos(0, 0, -v.shape.z / 2 - dist, newVec()) end
    local half = dir and 0.5 or 0
    return math.floor(at[1] + half), math.floor(at[2] + half)
end
local function plain(t)
    if type(t) ~= "table" then return tostring(t) end
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    for i, k in ipairs(keys) do keys[i] = k .. "=" .. plain(t[k] == nil and t[tonumber(k)] or t[k]) end
    return "{" .. table.concat(keys, ",") .. "}"
end
local function copy(t) local out = {}; for k, v in pairs(t) do out[k] = v end return out end
-- 送一個指令到伺服器：照註冊順序跑所有回呼（一個出錯不擋後面的，Event.java:52-65）；回傳上游拿到的 args 與上游碰到幾台車
local function send(module, command, player, args)
    args = copy(args)
    touched = 0
    local seen
    for i, fn in ipairs(server.handlers.OnClientCommand) do
        upstream = i > #server.handlers.OnClientCommand - 2 -- 最後兩個是上游的兩個指令檔
        if upstream and not seen then seen = copy(args) end
        pcall(fn, module, command, player, args)
    end
    upstream = false
    return seen, touched
end
local function same(module, command, player, args)
    local seen, n = send(module, command, player, args)
    return plain(seen) == plain(args) and n > 0, seen
end
local function refuse(module, command, player, args, why)
    local before = #printed
    local seen, n = send(module, command, player, args)
    return seen.vehicle == nil and seen.trailer == nil and seen.container == nil and n == 0 and #printed == before + 1
        and printed[#printed]:find("%(" .. why:gsub("%-", "%%-") .. "%) by ", 1) ~= nil
end
-- 客戶端開選單、按某一格，回傳它送出的指令
local function press(player, vid, match)
    client.slices, client.sent, player.target = {}, nil, client.vehicles[vid]
    client.ISVehicleMenu.showRadialMenuOutside(player)
    for _, s in ipairs(client.slices) do
        if s.label:find(match, 1, true) then s.run() break end
    end
    return client.sent
end

local CRATE_FULL = { parts = { TruckBedContainer_1 = { item = true, box = true } } }
local CRATE_EMPTY = { parts = { TruckBedContainer_1 = {} } }
local function deckParts(slots, spawnDist)
    local filled = {}
    for _, i in ipairs(slots or {}) do filled[i] = { scriptName = CAR } end
    return { ATAMultiSlotWrecker = { md = { msw = { slots = filled } }, tables = { ATAMultiSlotWrecker = { slots = 3, spawnDist = spawnDist } } } }
end
local FREEZER_PARTS = { TruckBed = { item = true, box = true }, Freezersystem = { item = true }, FridgeRearLeft = { item = true, box = true } }
local FRIDGE_PARTS = { FridgeRearLeft = { item = true, box = true }, FridgeEmpty = { box = true }, Battery = { item = true } }

local function suite()
    math.randomseed(642)
    local function rnd(a, b) return a + (b - a) * math.random() end

    -- 1. 安裝
    reset(true)
    check("安裝：印一行、六個都裝、只掛一個事件而且排在上游前面", #printed == 1 and printed[1] == PREFIX .. " cargo guard installed for " .. table.concat(COMMANDS, " ")
        and #server.handlers.OnClientCommand == 3 and server.MSP_SemiTruckCargoGuard ~= nil)
    reset(true, "server", "\\rSemiTruck")
    check("安裝：mod id 帶反斜線也認得", #printed == 1 and #server.handlers.OnClientCommand == 1)
    for _, case in ipairs({ { "單機", "sp", "rSemiTruck" }, { "客戶端", "client", "rSemiTruck" }, { "rSemiTruck 缺席", "server", "MinidoracatServerPatchFor42" } }) do
        reset(true, case[2], case[3])
        check("安裝：" .. case[1] .. "不註冊事件、不設全域表、不印 log", next(server.handlers) == nil and server.MSP_SemiTruckCargoGuard == nil and #printed == 0)
    end
    reset(true, "server")
    server.MSP_SemiTruckCargoGuard.rejected.eve = 5
    loadPatch()
    check("安裝：再載入一次沿用拒絕次數", server.MSP_SemiTruckCargoGuard.rejected.eve == 5)
    for path, text in pairs(SRC) do
        for _, case in ipairs({ { "讀不到", false }, { "讀檔拋錯", error }, { "只改一個字", (text:gsub("function", "functioN", 1)) }, { "多一行", text .. "\n--" } }) do
            files[path] = case[2]
            reset(true, "server")
            files[path] = nil
            local ok, off = true, 0
            for _, name in ipairs(COMMANDS) do
                local uses = false
                for _, f in ipairs(FILES[name]) do uses = uses or f == path end
                local line = PREFIX .. " cargo guard NOT installed for " .. name .. ": " .. path .. " differs from the reviewed version; upstream unchanged; re-check upstream.json recheck notes"
                local n = 0
                for _, l in ipairs(printed) do
                    if l == line then n = n + 1 end
                    if not uses and l:find(" cargo guard installed for", 1, true) and (l .. " "):find(" " .. name .. " ", 1, true) then n = n + 1 end
                end
                if uses then off = off + 1 end
                ok = ok and n == 1
            end
            -- 沒裝的那個原樣放行（遠處的人送也不動），其他照裝
            place(CRATE, 1, 100, 100, 0, CRATE_FULL)
            local args = { trailer = 1, dir = "Left", x = 0, y = 0, z = 0 }
            for _, fn in ipairs(server.handlers.OnClientCommand or {}) do fn("msw", "unloadContainer", setmetatable({ x = 0, y = 0, z = 0, name = "eve" }, Player), args) end
            local mine = path == MSW or path == MENU or path == CLIENT[2]
            check("安裝：" .. path:match("[^/]+$") .. " " .. case[1] .. "＝用到它的 " .. off .. " 個各印一行 NOT installed、不驗證，其他照裝",
                ok and #printed == off + (off < 6 and 1 or 0) + (mine and 0 or 1) and (args.trailer == 1) == mine)
        end
    end
    for path in pairs(SRC) do files[path] = false end
    reset(true, "server")
    for path in pairs(SRC) do files[path] = nil end
    check("安裝：全部讀不到＝六行 NOT installed，不註冊事件、不設全域表", #printed == 6 and next(server.handlers) == nil and server.MSP_SemiTruckCargoGuard == nil)

    -- 2. 正常操作：冷凍櫃與冰箱（真的輪盤與冰箱開關，伺服器跑上游處理器，和沒有補丁比最後狀態）
    local function toggles(patched)
        reset(patched)
        printed = {}
        local out = {}
        for i, name in ipairs({ FREEZER, FREEZER_MIL, FRIDGE, FRIDGE_MIL }) do
            local box = i <= 2
            local s, c = place(name, i, 100 * i, 100, 1, { parts = box and FREEZER_PARTS or FRIDGE_PARTS })
            for _, seat in ipairs(box and { "radial", "hud" } or { "hud" }) do
                for _ = 1, 3 do
                    client.slices, client.sent = {}, nil
                    local driver = setmetatable({ name = "ann", vehicle = c }, Player)
                    local part = c.parts[box and "TruckBed" or "FridgeRearLeft"]
                    if seat == "radial" then
                        client.ISVehicleMenu.showRadialMenu(driver)
                        client.slices[1].run()
                    else
                        client.ISCommonMenu.ToggleDeviceFridge(driver, c, part)
                    end
                    local before = #s.sent
                    local _, n = send(client.sent[1], client.sent[2], sit(i), client.sent[3])
                    local p = s.parts[part.id]
                    out[#out + 1] = table.concat({ name, client.sent[2], plain(p.md), plain(p.box), tostring(p.light), n, tostring(#s.sent > before) }, " ")
                    c.parts[part.id].md = { tsarslib = { active = (p.md.tsarslib or {}).active } }
                end
            end
        end
        return table.concat(out, "\n"), #printed
    end
    local raw = toggles(false)
    local patched, logs = toggles(true)
    check("正常：冷凍櫃、車內冰箱在 4 款車頭上開關，結果和沒有補丁相同、沒有被擋", raw == patched and logs == 0 and raw:find("active=true", 1, true) and raw:find("active=false", 1, true))
    reset(true)
    place(FREEZER, 1, 100, 100, 0, { parts = FREEZER_PARTS })
    local ok = true
    for _, side in ipairs({ "left", "right", "front", "back" }) do
        ok = ok and same("W900", "toggleFreezer", playerAt(1, 2.95, side), { vehicle = 1, part = "TruckBed", active = true })
    end
    check("正常：下了車、離車身 3 格內送到也算（讀條或網路晚到）", ok and #printed == 1)

    -- 3. 正常操作：貨櫃（真的選單與動作；任意角度、三個方向、兩端位置差，站在旁邊任何一側或坐在牽引車上）
    local counts = { Left = 0, Right = 0, Back = 0, load = 0, car = 0, launch = 0 }
    local bad, far, unlisted = 0, 0, 0
    local rounds = quiet and 60 or 400
    reset(true)
    for i = 1, rounds do
        server.vehicles, client.vehicles = {}, {}
        local yaw = i <= 24 and math.rad(i * 15) or rnd(-math.pi, math.pi)
        local x, y = 1000 + rnd(0, 10), 2000 + rnd(0, 10)
        local drift = i % 2 == 0 and { rnd(-1, 1), rnd(-1, 1), rnd(-0.05, 0.05) } or nil
        place(CRATE, 1, x, y, yaw, { parts = CRATE_FULL.parts, drift = drift })
        place(FREEZER, 2, x + 60, y, 0)
        if i % 3 == 0 then tow(2, 1) end
        for _, dir in ipairs({ "Left", "Right", "Back" }) do
            local p = playerAt(1, rnd(0, 4.5), ({ "left", "right", "back", "front" })[math.random(4)], rnd(-0.8, 0.8))
            local cmd = press(p, 1, "UnloadContainer" .. dir)
            if not cmd then unlisted = unlisted + 1 else -- 斜停時上游取樣會碰到拖車自己，選單就不列那一邊
                if i % 3 == 0 and dir == "Back" then p = sit(2) end
                local good, seen = same("msw", "unloadContainer", p, cmd[3])
                if drift then
                    -- 落點換成伺服器算的格子，其他欄位原樣
                    local want = copy(cmd[3])
                    want.x, want.y = spot(dir)
                    good = plain(seen) == plain(want)
                    far = math.max(far, math.abs((seen.x or 99) - cmd[3].x), math.abs((seen.y or 99) - cmd[3].y))
                end
                if good then counts[dir] = counts[dir] + 1 else bad = bad + 1 end
                -- 放下來的貨櫃再裝回去（這裡只看有沒有放行；真的搬進去、第一次裝的空拖車看實機情境）
                place(BOX, 3, cmd[3].x, cmd[3].y, yaw + (dir == "Back" and math.pi or 0), { drift = drift })
                client.vehicles[1].parts.TruckBedContainer_1.item = nil
                local p2 = playerAt(1, rnd(0, 4.5), ({ "left", "right", "back", "front" })[math.random(4)], rnd(-0.8, 0.8))
                cmd = press(p2, 1, "LoadContainer")
                if cmd and same("msw", "loadContainer", p2, cmd[3]) then counts.load = counts.load + 1 else bad = bad + 1 end
                client.vehicles[1].parts.TruckBedContainer_1.item = true
                server.vehicles[3], client.vehicles[3] = nil, nil
            end
        end
    end
    local out = counts.Left + counts.Right + counts.Back
    check(("正常：貨櫃卸下 左 %d 右 %d 後 %d 次（另 %d 次選單沒列）、裝上 %d 次，沒有一次被擋（位置差 1 格內時落點最多差 %d 格）"):format(counts.Left, counts.Right, counts.Back, unlisted, counts.load, far),
        bad == 0 and out + unlisted == rounds * 3 and math.min(counts.Left, counts.Right) > rounds / 3 and counts.Back > rounds * 0.9 and counts.load == out and #printed == 1 and far >= 1 and far <= 3)

    -- 4. 正常操作：載車拖車與低板（車尾 1～9 格、各種大小與斜停的車、每個車位、車位數調小以後的高車位）
    bad = 0
    local farCar = 0
    rounds = quiet and 120 or 600
    for i = 1, rounds do
        server.vehicles, client.vehicles = {}, {}
        local name, yaw = i % 4 == 0 and LOWBED or DECK, i <= 24 and math.rad(i * 15) or rnd(-math.pi, math.pi)
        local x, y = 1000 + rnd(0, 10), 2000 + rnd(0, 10)
        local drift = i % 2 == 0 and { rnd(-1, 1), rnd(-1, 1), rnd(-0.05, 0.05) } or nil
        local slots = i % 5 == 0 and { 2, 5 } or { 2 }
        local _, t = place(name, 1, x, y, yaw, { parts = deckParts(slots, i % 7 == 0 and 9 or nil), drift = drift })
        place(FREEZER, 2, x + 60, y, 0)
        if i % 3 == 0 then tow(2, 1) end
        local p = playerAt(1, rnd(0, 4.5), ({ "left", "right", "back", "front" })[math.random(4)], rnd(-0.8, 0.8))
        local cmd = press(p, 1, "IGUI_Unload")
        if i % 5 == 0 then cmd = press(p, 1, "IGUI_VehicleSlot_5IGUI_Unload") end
        if i % 3 == 0 then p = sit(2) end
        local want = cmd and copy(cmd[3])
        if want then want.x, want.y = spot(nil, i % 7 == 0 and 9 or 4) end
        if cmd and cmd[2] == "launchVehicle" and cmd[3].slot == (i % 5 == 0 and 5 or 2) and plain((send("msw", "launchVehicle", p, cmd[3]))) == plain(want)
            and touched > 0 and (drift or plain(want) == plain(cmd[3])) then
            counts.launch = counts.launch + 1
        else
            bad = bad + 1
        end
        -- 車尾的車：中心離車尾 2～11 格、左右偏 2 格內、任意角度
        local size = { x = rnd(1.6, 2.6), z = rnd(3.2, 10), cz = rnd(-0.5, 1.5) }
        local rear = t.shape.z / 2 + rnd(2, 11)
        local at = t:getWorldPos(rnd(-2, 2), 0, -rear, newVec())
        if not covers({ x = at[1], y = at[2], z = 0, yaw = 0, shape = size, getWorldPos = Vehicle.getWorldPos }, math.floor(x), math.floor(y)) then
            place(CAR, 3, at[1], at[2], rnd(-math.pi, math.pi), { shape = size, drift = drift and { -drift[1], -drift[2], 0 } })
            p = playerAt(1, rnd(0, 4.5), ({ "left", "right", "front" })[math.random(3)], rnd(-0.8, 0.8))
            cmd = press(p, 1, "IGUI_VehicleSlot_" .. (i % 2 == 0 and 1 or 3))
            if cmd then -- 選單沒列（車不在車尾）就不會送
                if cmd[2] == "loadVehicle" and cmd[3].vehicle == 3 and same("msw", "loadVehicle", p, cmd[3]) then
                    counts.car = counts.car + 1
                    farCar = math.max(farCar, math.sqrt((p.x - at[1]) ^ 2 + (p.y - at[2]) ^ 2))
                else bad = bad + 1 end
            end
        end
    end
    check(("正常：卸車 %d 次、裝車 %d 次（人離被裝的車中心最遠 %.1f 格），沒有一次被擋"):format(counts.launch, counts.car, farCar),
        bad == 0 and counts.launch == rounds and counts.car > rounds / 2 and farCar > 12.2 and #printed == 1)

    -- 5. 不合規的指令：上游一台車都沒碰到，每種原因各印一行（不同帳號，才不會被次數節流）
    local who = 0
    local function eve(p) who = who + 1; p.name = "eve" .. who; return p end
    local function world()
        reset(true)
        printed = {}
        place(FREEZER, 1, 100, 100, 0, { parts = FREEZER_PARTS })
        place(FRIDGE, 2, 200, 100, 0, { parts = FRIDGE_PARTS })
        place(CRATE, 3, 300, 100, 0, CRATE_FULL)
        place(DECK, 4, 400, 100, 0, { parts = deckParts({ 2 }) })
        place(CAR, 5, 400, 100 + 6.89 + 4.5, 0)
        place(BOX, 6, 300 - 4, 100, 0)
        place(CAR, 7, 500, 100, 0)
        place(FREEZER, 8, 250, 100, 0, { parts = { TruckBed = { item = true }, Freezersystem = {} } })
        place(LOWBED, 9, 400, 100 + 6.89 + 6, 0)
    end
    world()
    local away = setmetatable({ x = 100, y = 60, z = 0 }, Player)
    local UNLOAD = { trailer = 3, dir = "Left", x = 297, y = 100, z = 0, angleOffset = 0 }
    local LAUNCH = { trailer = 4, slot = 2, x = 400, y = 110 }
    local function with(t, o) t = copy(t); for k, v in pairs(o) do t[k] = v ~= "nil" and v or nil end return t end
    for _, c in ipairs({
        { "W900", "toggleFreezer", { vehicle = 1, part = "TruckBed", active = true }, 1 },
        { "W900", "toggleFridge", { vehicle = 2, part = "FridgeRearLeft", active = true }, 2 },
        { "msw", "loadContainer", { trailer = 3, container = 6 }, 3 },
        { "msw", "unloadContainer", UNLOAD, 3 },
        { "msw", "loadVehicle", { trailer = 4, vehicle = 5, slot = 1 }, 4 },
        { "msw", "launchVehicle", LAUNCH, 4 },
    }) do
        local module, command, args, vid = c[1], c[2], c[3], c[4]
        local near, name = module == "W900" and 3 or 6, module .. "." .. command
        check(name .. "：先確認旁邊的人送會生效", same(module, command, eve(playerAt(vid, 1, "right")), args))
        check(name .. "：遠處的人送不套用", refuse(module, command, eve(setmetatable({ x = away.x, y = away.y, z = 0 }, Player)), args, "not in or next to it"))
        check(name .. "：離車身 " .. near - 0.05 .. " 格算旁邊、" .. near + 0.05 .. " 格不算（四邊）", (function()
            for _, side in ipairs({ "left", "right", "front", "back" }) do
                if not same(module, command, eve(playerAt(vid, near - 0.05, side)), args) then return false end
                if not refuse(module, command, eve(playerAt(vid, near + 0.05, side)), args, "not in or next to it") then return false end
            end
            return true
        end)())
        check(name .. "：不同樓層不算旁邊", refuse(module, command, eve(playerAt(vid, 1, "right", 0, { z = 1 })), args, "not in or next to it"))
        check(name .. "：坐在那台車裡算", same(module, command, eve(sit(vid)), args))
        check(name .. "：停在旁邊、坐在別台車裡不算", (function()
            local p = playerAt(vid, 1, "right")
            p.vehicle = server.vehicles[7]
            return refuse(module, command, eve(p), args, "not in or next to it")
        end)())
        tow(7, vid)
        local truck = eve(sit(7))
        if module == "msw" then
            check(name .. "：坐在牽引它的車上、站在牽引它的車旁都算", same(module, command, truck, args) and same(module, command, eve(playerAt(7, 5, "left")), args))
        else
            check(name .. "：坐在牽引它的車上不算（要在車頭本身）", refuse(module, command, truck, args, "not in or next to it"))
        end
        server.vehicles[vid].tow = nil
        for _, id in ipairs({ "1", true, {}, 0 / 0, 1 / 0, -1 / 0, vid + 0.5, vid + 65536, -1 }) do
            local key = module == "W900" and "vehicle" or "trailer"
            check(name .. "：編號是 " .. type(id) .. (type(id) == "number" and " " .. id or "") .. " 不套用", refuse(module, command, eve(playerAt(vid, 1, "right")), with(args, { [key] = id }), "bad vehicle id"))
        end
        local before = #printed
        local key = module == "W900" and "vehicle" or "trailer"
        local seen1, n1 = send(module, command, eve(playerAt(vid, 1, "right")), with(args, { [key] = "nil" }))
        local seen2 = send(module, command, eve(playerAt(vid, 1, "right")), with(args, { [key] = 999 }))
        check(name .. "：沒有編號（前面的 MOD 擋下了）或車不存在時不改 args、不記", #printed == before and n1 == 0
            and plain(seen1) == plain(with(args, { [key] = "nil" })) and plain(seen2) == plain(with(args, { [key] = 999 })))
        server.vehicles[vid].broken = true
        before = #printed
        local seen, n = send(module, command, eve(playerAt(vid, 1, "right")), args)
        server.vehicles[vid].broken = nil
        check(name .. "：核對時出錯當成不套用，印 check failed", n == 0 and seen[key] == nil and #printed == before + 1
            and printed[#printed]:find(PREFIX .. " cargo request not applied: " .. name .. " check failed: ", 1, true) == 1)
        server.vehicles[vid].floor, server.vehicles[vid].z = 1, 2.45
        check(name .. "：車的樓層看格子，不看 getZ()", refuse(module, command, eve(playerAt(vid, 1, "right", 0, { z = 2 })), args, "not in or next to it"))
        server.vehicles[vid].floor, server.vehicles[vid].z = nil, 0
        check(name .. "：沒有格子時樓層退回 getZ()", (same(module, command, eve(playerAt(vid, 1, "right")), args)))
        server.vehicles[vid].floor = 0
    end

    world()
    local s1, s2 = server.vehicles[1], server.vehicles[2]
    local function beside(vid) return eve(playerAt(vid, 1, "right")) end
    local on = { vehicle = 1, part = "TruckBed", active = true }
    check("冷凍櫃：不是冷凍卡車、不是貨廂、沒裝冷凍機都不套用", refuse("W900", "toggleFreezer", beside(2), with(on, { vehicle = 2, part = "FridgeRearLeft" }), "not a freezer truck")
        and refuse("W900", "toggleFreezer", beside(7), with(on, { vehicle = 7 }), "not a freezer truck") and refuse("W900", "toggleFreezer", beside(1), with(on, { part = "Freezersystem" }), "not the cargo box")
        and refuse("W900", "toggleFreezer", beside(1), with(on, { part = "Nope" }), "not the cargo box") and refuse("W900", "toggleFreezer", beside(1), with(on, { part = {} }), "not the cargo box")
        and refuse("W900", "toggleFreezer", beside(8), with(on, { vehicle = 8 }), "no freezer unit"))
    local fr = { vehicle = 2, part = "FridgeRearLeft", active = true }
    check("冰箱：不是有冰箱的車頭、不是冰箱零件、冰箱沒裝著都不套用", refuse("W900", "toggleFridge", beside(1), with(fr, { vehicle = 1 }), "not a truck with a fridge")
        and refuse("W900", "toggleFridge", beside(2), with(fr, { part = "Battery" }), "not a fridge") and refuse("W900", "toggleFridge", beside(2), with(fr, { part = "FridgeEmpty" }), "no fridge there")
        and refuse("W900", "toggleFridge", beside(2), with(fr, { part = "FridgeNope" }), "no fridge there") and refuse("W900", "toggleFridge", beside(2), with(fr, { part = 3 }), "not a fridge"))
    check("冷凍櫃、冰箱：車種或零件不對的不重送，機器剛被拆走的重送一次；零件的狀態不變", #s1.sent == 0 and table.concat(s2.sent) == "FridgeEmpty" and table.concat(server.vehicles[8].sent) == "TruckBed" and plain(s1.parts.TruckBed.md) == "{}" and plain(s2.parts.FridgeRearLeft.md) == "{}")
    s1.sent = {}
    refuse("W900", "toggleFreezer", eve(setmetatable({ x = 0, y = 0, z = 0 }, Player)), on, "not in or next to it")
    check("冷凍櫃、冰箱：遠處送、車種或零件又不對時，原因寫不對的那一項", refuse("W900", "toggleFreezer", eve(setmetatable({ x = 0, y = 0, z = 0 }, Player)), with(on, { part = "Engine" }), "not the cargo box")
        and refuse("W900", "toggleFridge", eve(setmetatable({ x = 0, y = 0, z = 0 }, Player)), with(fr, { vehicle = 1 }), "not a truck with a fridge"))
    check("冷凍櫃：遠處送的也重送一次值（他的畫面已經先改了）", #s1.sent == 1 and s1.sent[1] == "TruckBed")
    -- 我們放行、後面的 MOD 才擋下：畫面也會改回來
    s1.sent = {}
    server.handlers.OnClientCommand[1]("W900", "toggleFreezer", playerAt(1, 1, "right"), copy(on))
    check("冷凍櫃：放行時也先重送一次值（後面的 MOD 擋下時畫面才會改回來）", #s1.sent == 1 and s1.sent[1] == "TruckBed")

    local load6 = { trailer = 3, container = 6 }
    check("裝貨櫃：貨櫃編號不是數字不套用", refuse("msw", "loadContainer", beside(3), with(load6, { container = "6" }), "bad container id") and refuse("msw", "loadContainer", beside(3), with(load6, { container = {} }), "bad container id")
        and refuse("msw", "loadContainer", beside(3), with(load6, { container = 6.5 }), "bad container id"))
    local before = #printed
    send("msw", "loadContainer", beside(3), with(load6, { container = "nil" }))
    send("msw", "loadContainer", beside(3), with(load6, { container = 999 }))
    check("裝貨櫃：沒有貨櫃編號或貨櫃不存在交給上游（它自己不動）、不記", #printed == before)
    server.vehicles[6].floor = 1
    check("裝貨櫃：貨櫃在別的樓層不套用", refuse("msw", "loadContainer", beside(3), load6, "not on the same floor"))
    server.vehicles[6].floor = 0

    for dir, at in pairs({ Left = { 297, 100, 0 }, Right = { 303, 100, 0 }, Back = { 300, 107, 180 } }) do
        local args = with(UNLOAD, { dir = dir, x = at[1], y = at[2], angleOffset = at[3] })
        check("卸貨櫃 " .. dir .. "：正常的落點原樣", same("msw", "unloadContainer", beside(3), args))
        for _, d in ipairs({ { 3, 0 }, { -3, 0 }, { 0, 3 }, { 0, -3 }, { 3, -3 } }) do
            local seen, n = send("msw", "unloadContainer", beside(3), with(args, { x = at[1] + d[1], y = at[2] + d[2], angleOffset = 77 }))
            check("卸貨櫃 " .. dir .. "：差 " .. d[1] .. "," .. d[2] .. " 格收，換成伺服器算的格子與角度", n > 0 and plain(seen) == plain(args))
        end
        local all = true
        for _, d in ipairs({ { 4, 0 }, { -4, 0 }, { 0, 4 }, { 0, -4 } }) do
            all = all and refuse("msw", "unloadContainer", beside(3), with(args, { x = at[1] + d[1], y = at[2] + d[2] }), "not where this trailer unloads")
        end
        check("卸貨櫃 " .. dir .. "：差 4 格不套用", all)
    end
    local nan = 0 / 0
    for label, o in pairs({ ["x 是字串"] = { x = "297" }, ["x 沒給"] = { x = "nil" }, ["y 沒給"] = { y = "nil" }, ["x 是 NaN"] = { x = nan }, ["y 是無限大"] = { y = math.huge }, ["x 是表"] = { x = {} } }) do
        check("卸貨櫃：" .. label .. "不套用", refuse("msw", "unloadContainer", beside(3), with(UNLOAD, o), "not where this trailer unloads"))
    end
    for _, z in ipairs({ 1, "nil", "0" }) do
        check("卸貨櫃：送來的樓層是 " .. type(z) .. " " .. z .. " 也用伺服器的", plain((send("msw", "unloadContainer", beside(3), with(UNLOAD, { z = z })))) == plain(UNLOAD))
    end
    for i, v in ipairs({ server.vehicles[3], server.vehicles[4] }) do -- 都在 1 樓，客戶端送來的樓層是 0
        local command, args, up = i == 1 and "unloadContainer" or "launchVehicle", i == 1 and UNLOAD or LAUNCH, eve(playerAt(i + 2, 1, "right", 0, { z = 1 }))
        v.floor, v.z = 1, 1
        local seen, n = send("msw", command, up, args)
        check(command .. "：1 樓照樣收，樓層用伺服器的", n > 0 and plain(seen) == plain(i == 1 and with(args, { z = 1 }) or args))
        v.floor, v.z = 0, 0
    end
    for i, v in ipairs({ server.vehicles[3], server.vehicles[4] }) do
        local command, args = i == 1 and "unloadContainer" or "launchVehicle", i == 1 and UNLOAD or LAUNCH
        v.z = 1.2
        check(command .. "：拖車高度還是公尺、對到別的樓層時先不卸", refuse("msw", command, beside(i + 2), args, "trailer still moving"))
        v.z = 0.9
        check(command .. "：高度不到 1 時照常", same("msw", command, beside(i + 2), args))
        v.z = 0
    end
    for _, dir in ipairs({ "nil", "Front", 3, { "Left" } }) do
        check("卸貨櫃：方向是 " .. type(dir) .. " " .. (type(dir) == "table" and "" or dir) .. " 不套用", refuse("msw", "unloadContainer", beside(3), with(UNLOAD, { dir = dir }), "unknown side"))
    end
    before = #printed
    send("msw", "unloadContainer", beside(4), with(UNLOAD, { trailer = 4 }))
    check("卸貨櫃：不是貨櫃拖車交給上游（它自己不動）、不記", #printed == before)

    local car5 = { trailer = 4, vehicle = 5, slot = 1 }
    check("裝車：不在車尾的車、不能載的車、編號或車位亂填都不套用", refuse("msw", "loadVehicle", beside(4), with(car5, { vehicle = 7 }), "not behind the trailer")
        and refuse("msw", "loadVehicle", beside(4), with(car5, { vehicle = 9 }), "cannot be carried") and refuse("msw", "loadVehicle", beside(4), with(car5, { vehicle = "5" }), "bad vehicle id")
        and refuse("msw", "loadVehicle", beside(4), with(car5, { vehicle = 5 + 65536 }), "bad vehicle id")
        and refuse("msw", "loadVehicle", beside(4), with(car5, { slot = 1.5 }), "bad slot") and refuse("msw", "loadVehicle", beside(4), with(car5, { slot = "1" }), "bad slot")
        and refuse("msw", "loadVehicle", beside(4), with(car5, { slot = nan }), "bad slot")
        and refuse("msw", "loadVehicle", beside(4), with(car5, { slot = {} }), "bad slot"))
    check("裝車：沒給車位、車位超出範圍照上游（它自己處理）", same("msw", "loadVehicle", beside(4), with(car5, { slot = "nil" })) and same("msw", "loadVehicle", beside(4), with(car5, { slot = 99 })))
    server.vehicles[5].floor = 1
    check("裝車：車在別的樓層不套用", refuse("msw", "loadVehicle", beside(4), car5, "not on the same floor"))
    server.vehicles[5].floor = 0
    -- 拖車朝北、車尾在 y＝100＋6.89；取樣到車尾後 9 格，再容許 3 格
    local c = server.vehicles[5]
    local shape, edge = c.shape, 100 + SHAPE[DECK].z / 2
    c.x, c.y = 400, edge + 9 + 2.95 + shape.z / 2 + shape.cz
    check("裝車：車頭離車尾後 11.95 格收", same("msw", "loadVehicle", beside(4), car5))
    c.y = c.y + 0.1
    check("裝車：車頭離車尾後 12.05 格不收", refuse("msw", "loadVehicle", beside(4), car5, "not behind the trailer"))
    c.x, c.y = 400 + 2.95 + shape.x / 2, edge + 5 + shape.cz
    check("裝車：旁邊差 2.95 格收", same("msw", "loadVehicle", beside(4), car5))
    c.x = c.x + 0.1
    check("裝車：旁邊差 3.05 格不收", refuse("msw", "loadVehicle", beside(4), car5, "not behind the trailer"))
    -- 半格的取樣點：中心線旁 2.96 格、對著 5.5 格處的一個角（斜停 45 度）
    c.yaw, c.shape = math.pi / 4, { x = 2, z = 4, cz = 0 }
    c.x, c.y = 400 + 2.96 + 3 / math.sqrt(2), edge + 5.5 - (2 - 1) / math.sqrt(2)
    check("裝車：斜停只有車角在 2.96 格內也收（每半格看一次）", same("msw", "loadVehicle", beside(4), car5))
    c.yaw, c.shape = 0, shape
    c.x, c.y = 400, 100 - 6
    check("裝車：在拖車前面的車不收", refuse("msw", "loadVehicle", beside(4), car5, "not behind the trailer"))
    before = #printed
    send("msw", "loadVehicle", beside(3), with(car5, { trailer = 3 }))
    send("msw", "loadVehicle", beside(4), with(car5, { vehicle = "nil" }))
    send("msw", "loadVehicle", beside(4), with(car5, { vehicle = 999 }))
    send("msw", "launchVehicle", beside(3), with(LAUNCH, { trailer = 3 }))
    check("裝卸車：不是載車拖車、沒給車或車不存在交給上游（它自己不動）、不記", #printed == before)

    check("卸車：正常的落點原樣；差 3 格收、換成伺服器算的格子", same("msw", "launchVehicle", beside(4), LAUNCH) and plain((send("msw", "launchVehicle", beside(4), with(LAUNCH, { x = 403, y = 107 })))) == plain(LAUNCH)
        and plain((send("msw", "launchVehicle", beside(4), with(LAUNCH, { x = 397.5, y = 113 })))) == plain(LAUNCH))
    for label, o in pairs({ ["東邊差 4 格"] = { x = 404 }, ["西邊差 4 格"] = { x = 396 }, ["南邊差 4 格"] = { y = 114 }, ["北邊差 4 格"] = { y = 106 }, ["x 是字串"] = { x = "400" }, ["y 沒給"] = { y = "nil" }, ["x 是 NaN"] = { x = nan } }) do
        check("卸車：" .. label .. "不套用", refuse("msw", "launchVehicle", beside(4), with(LAUNCH, o), "not where this trailer unloads"))
    end
    for _, slot in ipairs({ 9, "2", 1.5 }) do check("卸車：車位 " .. tostring(slot) .. " 照上游處理", same("msw", "launchVehicle", beside(4), with(LAUNCH, { slot = slot }))) end
    server.vehicles[4].parts.ATAMultiSlotWrecker.tables = nil
    check("卸車：零件沒有設定表時用 4 格", same("msw", "launchVehicle", beside(4), LAUNCH))

    -- 6. 範圍外的指令與奇怪的 args 不動；log 節流與淨化
    before = #printed
    local other = { vehicle = 1, disabled = true }
    local seen = send("W900", "setTrailerPhysicsDisabled", away, other)
    local okOther = plain(seen) == plain(other) and plain(send("cisternTruck", "toggleFreezer", away, on)) == plain(on)
    check("其他指令與模組不動", okOther and #printed == before)
    check("args 不是表不出錯", pcall(server.handlers.OnClientCommand[1], "msw", "loadVehicle", away, nil) and pcall(server.handlers.OnClientCommand[1], "msw", "loadVehicle", away, 3) and #printed == before)
    printed = {}
    local spam = setmetatable({ x = 0, y = 0, z = 0, name = "a\nb\27c" }, Player)
    for _ = 1, 100 do send("msw", "launchVehicle", spam, with(LAUNCH, { x = "4\n0", y = {} })) end
    check("log：同一人第 1、10、100 次各印一行，寫車種、編號、內容、原因、帳號，換行與控制字元換掉", #printed == 3
        and printed[1] == PREFIX .. " cargo request not applied: msw.launchVehicle " .. DECK .. " vehicle=7004, sent slot=2 x=4?0 y=table (not in or next to it) by a?b?c (1 total)"
        and printed[2]:find("(10 total)", 1, true) and printed[3]:find("(100 total)", 1, true))
    printed, spam.name = {}, "bob"
    send("msw", "launchVehicle", spam, with(LAUNCH, { trailer = ("x"):rep(60) }))
    check("log：編號不是數字時寫送來的值、截短", printed[1] == PREFIX .. " cargo request not applied: msw.launchVehicle vehicle=" .. ("x"):rep(40) .. ", sent slot=2 x=400 y=110 (bad vehicle id) by bob (1 total)")
    printed = {}
    send("W900", "toggleFreezer", setmetatable({ x = 0, y = 0, z = 0, name = "cat" }, Player), on)
    send("msw", "unloadContainer", setmetatable({ x = 0, y = 0, z = 0, name = "dog" }, Player), with(UNLOAD, { x = 298 }))
    check("log：每個指令寫自己的內容，落點寫送來的", printed[1]:find("sent part=TruckBed active=true (", 1, true) and printed[2]:find("sent dir=Left x=298 y=100 (", 1, true) and #printed == 2)
end

-- ===== 前提：上游的名單和補丁相同；正式服只有 rSemiTruck 送這六個指令 =====
local function names(src, from, to)
    local a = assert(select(2, src:find(from)), "找不到 " .. from)
    local out = {}
    for name in src:sub(a, (assert(src:find(to, a)))):gmatch('"(Base%.[%w_]+)"') do out[#out + 1] = name end
    table.sort(out)
    return table.concat(out, " ")
end
local function code(src) return (src:gsub("\r", ""):gsub("%-%-%[%[.-%]%]", ""):gsub("%-%-[^\n]*", "")) end -- 註解裡的不算
local function premise()
    print("前提：上游名單與正式服 MOD（scripts/ki5trim/prodmods.txt）")
    local patch, menu, toggle, server_ = code(U.readFile(PATCH)), code(SRC[MENU]), code(SRC[TOGGLE]), code(SRC[W900])
    check("不能載的車：上游選單的 VehicleBlacklist＝補丁（12 款）", names(menu, "VehicleBlacklist = {", "\n}") == names(patch, "NOT_CARRIED = {", "\n}")
        and select(2, names(patch, "NOT_CARRIED = {", "\n}"):gsub("Base", "")) == 12)
    check("冷凍卡車、有冰箱的車頭：上游＝補丁", names(toggle, "function isW900TruckFreezer%(", "\nend") == names(patch, "local FREEZER = {", "\n")
        and names(toggle, "function isW900CabinFridge%(", "\nend") == names(patch, "local FRIDGE = {", "\n") and names(server_, "function W900Commands.toggleFridge%(", "\nend") == names(patch, "local FRIDGE = {", "\n"))
    local compared = 0
    for path, lines, hash in U.readFile(PATCH):gmatch('path = "([^"]+)", lines = (%d+), hash = (%d+)') do
        local h, text = 0, javaLines(SRC[path])
        for _, line in ipairs(text) do
            for i = 1, #line do if line:byte(i) < 128 then h = (h * 31 + line:byte(i)) % 2147483647 end end
            h = (h * 31 + 10) % 2147483647
        end
        compared = compared + 1
        check(("補丁核對的 %s 和本機副本相同（本機 lines = %d, hash = %d）"):format(path, #text, h), #text == tonumber(lines) and h == tonumber(hash))
    end
    check("補丁核對九個上游檔", compared == 9)
    local users, total = {}, 0
    for rel, f in pairs(U.prodLuaFiles("scripts/ki5trim/prodmods.txt", WS)) do
        total = total + 1
        if f.id ~= "MinidoracatServerPatchFor42" then
            local raw = U.readFile(f.path)
            for _, name in ipairs(COMMANDS) do
                -- 同名但屬於別的模組的（tsarslib commonlib）不算：要同一檔也有模組名稱的字串
                if raw:find("%f[%w]" .. name:match("%.(.+)") .. "%f[%W]") and raw:find("[\"']" .. name:match("^%w+") .. "[\"']") then users[(f.id .. " " .. rel):lower()] = true end
            end
        end
    end
    local list = {}
    for k in pairs(users) do list[#list + 1] = k end
    table.sort(list)
    list = table.concat(list, "\n")
    check("掃到檔案（" .. total .. " 個）", total > 1000)
    local want = {}
    for path in pairs(SRC) do if path ~= MENU then want[#want + 1] = "rsemitruck " .. path:gsub("media/lua/", ""):lower() end end
    table.sort(want)
    local others = list:gsub("[^\n]*minidoracatvehiclemanager_commandgate%.lua\n?", ""):gsub("\n$", "")
    check("送或處理這六個指令的只有 rSemiTruck 的 " .. #want .. " 個檔與 Vehicle Manager 的指令閘門", others == table.concat(want, "\n"))
    if fail > 0 then print(list) end
    local version, media = U.pick(ROOT), false
    for _, name in ipairs(U.listDir(ROOT .. version)) do media = media or name:lower() == "media" end
    check("遊戲挑的版本目錄 " .. version .. " 沒有 media（全部來自 common）", not media)
end

print("W900 冷凍櫃、冰箱與貨櫃、載車拖車裝卸（rSemiTruck）")
premise()
suite()
print(("%d passed, %d failed"):format(pass, fail))
local failed = fail > 0

if arg and arg[1] == "--mutants" and not failed then
    local MUTANTS = {
        { "只在伺服器裝", "if not isServer() then return end", "" },
        { "偵測上游", 'if not (mods:contains("rSemiTruck") or mods:contains("\\\\rSemiTruck")) then return end', "" },
        { "反斜線 mod id", ' or mods:contains("\\\\rSemiTruck")', "" },
        { "不核對上游檔", "return n == file.lines and h == file.hash", "return true" },
        { "只比行數", "return n == file.lines and h == file.hash", "return n == file.lines" },
        { "讀檔拋錯當成相同", "return ok and matches", "return not ok or matches" },
        { "非 ASCII 也算進去", "if b < 128 then h", "if true then h" },
        { "拒絕次數不沿用", "MSP_SemiTruckCargoGuard = MSP_SemiTruckCargoGuard or { rejected", "MSP_SemiTruckCargoGuard = { rejected" },
        { "改了的也裝", "RULES[module][command] = nil", "" },
        { "冷凍櫃少看輪盤檔", 'files = { "W900", "radial", "toggle" }', 'files = { "W900", "toggle" }' },
        { "冰箱少看客戶端檔", 'files = { "W900", "toggle" }, id', 'files = { "W900" }, id' },
        { "裝貨櫃少看動作檔", 'files = { "msw", "menu", "loadContainer" }', 'files = { "msw", "menu" }' },
        { "卸貨櫃少看選單", 'files = { "msw", "menu", "unloadContainer" }', 'files = { "msw", "unloadContainer" }' },
        { "裝車少看動作檔", 'files = { "msw", "menu", "loadVehicle" }', 'files = { "msw", "menu" }' },
        { "卸車少看伺服器檔", 'files = { "msw", "menu", "launchVehicle" }', 'files = { "menu", "launchVehicle" }' },
        { "冷凍櫃不看車種", "if not FREEZER[v:getScript():getFullName()] then", "if v:getScript() == nil then" },
        { "少一款冷凍卡車", ', ["Base.SemiTruckBox_mil"] = true', "" },
        { "冷凍櫃不看零件", 'if args.part ~= "TruckBed" then', "if false then" },
        { "不看冷凍機", 'if not installed(v, "Freezersystem") then', "if false then" },
        { "零件在就算裝著", "part ~= nil and part:getInventoryItem() ~= nil", "part ~= nil" },
        { "冰箱不看車種", "if not FRIDGE[v:getScript():getFullName()] then", "if v:getScript() == nil then" },
        { "少一款有冰箱的車頭", ', ["Base.SemiTruck_mil"] = true', "" },
        { "冰箱不看名稱", 'args.part:sub(1, 6) ~= "Fridge"', "false" },
        { "冰箱不驗型別", 'type(args.part) ~= "string" or args.part:sub', "args.part:sub" },
        { "冰箱不看裝著", "if not installed(v, args.part) then", "if false then" },
        { "少一款不能載的車", '["Base.SemiTrailerLowBed"] = true, ', "" },
        { "不看不能載的車", "if NOT_CARRIED[car:getScript():getFullName()] then", "if false then" },
        { "容許 2 格", "local OFF = 3", "local OFF = 2" },
        { "容許 4 格", "local OFF = 3", "local OFF = 4" },
        { "後方不轉", "Back = 180 }", "Back = 0 }" },
        { "樓層看 getZ()", "return sq ~= nil and sq:getZ() or math.floor(v:getZ())", "return math.floor(v:getZ())" },
        { "樓層不退回 getZ()", "return sq ~= nil and sq:getZ() or math.floor(v:getZ())", "return sq ~= nil and sq:getZ() or -1" },
        { "旁邊不看樓層", "math.floor(player:getZ()) == floorOf(v) and within(", "within(" },
        { "距離當成沒開平方", "<= dist * dist", "<= dist" },
        { "落點不驗型別", 'type(args.x) ~= "number" or type(args.y) ~= "number" or not', "not" },
        { "高度還是公尺也卸", 'if math.floor(v:getZ()) ~= floorOf(v) then return "trailer still moving" end', "" },
        { "編號收小數", " and n == math.floor(n) end", " end" },
        { "編號收負數", "n >= 0 and n <= 32767", "n <= 32767" },
        { "編號收太大的", "n >= 0 and n <= 32767", "n >= 0" },
        { "落點不看 x", "math.abs(args.x - x) <= OFF and math.abs(args.y - y) <= OFF", "math.abs(args.x - args.x) <= OFF and math.abs(args.y - y) <= OFF" },
        { "落點不看 y", "math.abs(args.x - x) <= OFF and math.abs(args.y - y) <= OFF", "math.abs(args.x - x) <= OFF" },
        { "落點只看一邊", "not (math.abs(args.x - x) <= OFF", "not (args.x - x <= OFF" },
        { "冷凍櫃放到 6 格", 'id = "vehicle", near = 3, show = { "part", "active" }, judge = function(v, args)\n    if not FREEZER', 'id = "vehicle", near = 6, show = { "part", "active" }, judge = function(v, args)\n    if not FREEZER' },
        { "冰箱放到 6 格", 'id = "vehicle", near = 3, show = { "part", "active" }, judge = function(v, args)\n    if not FRIDGE', 'id = "vehicle", near = 6, show = { "part", "active" }, judge = function(v, args)\n    if not FRIDGE' },
        { "裝貨櫃收到 5 格", 'near = 6, show = { "container" }', 'near = 5, show = { "container" }' },
        { "卸貨櫃收到 5 格", 'near = 6, show = { "dir"', 'near = 5, show = { "dir"' },
        { "裝車收到 5 格", 'near = 6, show = { "vehicle"', 'near = 5, show = { "vehicle"' },
        { "卸車收到 5 格", 'near = 6, show = { "slot"', 'near = 5, show = { "slot"' },
        { "貨櫃編號不驗型別", 'if not isIndex(args.container) then return "bad container id" end', "" },
        { "貨櫃不看樓層", "if container ~= nil and floorOf(container) ~= floorOf(v) then", "if false then" },
        { "卸貨櫃不看拖車種類", 'if v:getScript():getFullName() ~= "Base.SemiTrailerContainer" then return end', "" },
        { "方向不驗", 'if not angle then return "unknown side" end', "angle = angle or 0" },
        { "後方少算重心", "shape:z() - 2 * 2.3769 + 1", "shape:z() + 1" },
        { "左右相反", 'args.dir == "Left" and 1 or -1', 'args.dir == "Left" and -1 or 1' },
        { "卸貨櫃不看落點", "return placeAt(v, args, math.floor(x + 0.5), math.floor(y + 0.5))", "return nil" },
        { "照客戶端的樓層", "args.z, args.angleOffset = floorOf(v), angle", "args.angleOffset = angle" },
        { "照客戶端的落點", "    args.x, args.y = x, y\n", "" },
        { "照客戶端的角度", "args.z, args.angleOffset = floorOf(v), angle", "args.z = floorOf(v)" },
        { "取整到格子的方式不同", "math.floor(x + 0.5), math.floor(y + 0.5)", "math.floor(x), math.floor(y)" },
        { "裝車不看是不是載車拖車", 'if args.vehicle == nil or v:getPartById("ATAMultiSlotWrecker") == nil then return end', "if args.vehicle == nil then return end" },
        { "裝車編號不驗型別", 'if not isIndex(args.vehicle) then return "bad vehicle id" end', "" },
        { "車位不驗", "if args.slot ~= nil and not isIndex(args.slot) then", "if false then" },
        { "沒給車位也擋", "if args.slot ~= nil and not isIndex(args.slot) then", "if not isIndex(args.slot) then" },
        { "裝車不看樓層", "if floorOf(car) ~= floorOf(v) then", "if false then" },
        { "車尾只看 8 格", "for d = 1, 9, 0.5 do", "for d = 1, 8.5, 0.5 do" },
        { "車尾看 10 格", "for d = 1, 9, 0.5 do", "for d = 1, 10, 0.5 do" },
        { "車尾每 1 格看一次", "for d = 1, 9, 0.5 do", "for d = 1, 9 do" },
        { "不看在不在車尾", 'return "not behind the trailer"', "return nil" },
        { "看成車頭", "at(v, 0, -rear - d)", "at(v, 0, rear + d)" },
        { "卸車不看是不是載車拖車", "if part == nil then return end\n    -- 同上游選單的 launchVehicle", "-- 同上游選單的 launchVehicle" },
        { "落點距離寫死", '(part:getTable("ATAMultiSlotWrecker") or {}).spawnDist) or 4', "nil) or 4" },
        { "沒有設定表就出錯", '(part:getTable("ATAMultiSlotWrecker") or {})', 'part:getTable("ATAMultiSlotWrecker")' },
        { "卸車不看落點", "return placeAt(v, args, math.floor(x), math.floor(y))", "return nil" },
        { "每次都印", "if isPowerOfTen(n) then", "if true then" },
        { "不淨化", '(x:sub(1, 40):gsub(BAD, "?"))', "x:sub(1, 40)" },
        { "不截短", "x:sub(1, 40):gsub", "x:gsub" },
        { "表照印", 'type(x) == "table" and "table" or tostring(x)', "tostring(x)" },
        { "編號不驗", "if isIndex(id) then", "if true then" },
        { "車不存在也記", "if v == nil then return false end", 'if v == nil then print("x") return false end' },
        { "不重送伺服器的值", "if part then v:transmitPartModData(part) end", "" },
        { "找不到零件也送", "if part then v:transmitPartModData(part) end", "v:transmitPartModData(part)" },
        { "冷凍櫃放行才重送", '    resend(v, args.part)\n    if not installed(v, "Freezersystem") then return "no freezer unit" end', '    if not installed(v, "Freezersystem") then return "no freezer unit" end\n    resend(v, args.part)' },
        { "冰箱放行才重送", '    resend(v, args.part)\n    if not installed(v, args.part) then return "no fridge there" end', '    if not installed(v, args.part) then return "no fridge there" end\n    resend(v, args.part)' },
        { "遠處的不重送", 'if near or rule.id == "vehicle" then', "if near then" },
        { "坐車上的不看是哪台", "if pv ~= nil then return pv == v or pv == tow end", "if pv ~= nil then return true end" },
        { "坐車上的改看距離", "if pv ~= nil then return pv == v or pv == tow end", "if pv == v then return true end" },
        { "牽引車上的人不收", "return pv == v or pv == tow", "return pv == v" },
        { "牽引車旁的人不收", " or tow ~= nil and beside(player, tow, rule.near)", "" },
        { "冷凍櫃也看牽引車", 'if rule.id == "trailer" then tow', "if true then tow" },
        { "不看在場", 'if not near then why = why or "not in or next to it" end', "" },
        { "不在旁邊蓋掉別的原因", 'why = why or "not in or next to it"', 'why = "not in or next to it"' },
        { "樓層寫死 0", "args.z, args.angleOffset = floorOf(v), angle", "args.z, args.angleOffset = 0, angle" },
        { "只看在場", 'if near or rule.id == "vehicle" then', "if false then" },
        { "遠處的也算落點（log 會寫成伺服器的值）", 'if near or rule.id == "vehicle" then', "if true then" },
        { "不清編號", "args.vehicle, args.trailer, args.container = nil, nil, nil", "" },
        { "出錯照樣放行", "if ok and not stop then return end", "if not ok or not stop then return end" },
        { "出錯不印", "if not ok then print(", "if false then print(" },
        { "不擋出錯", "pcall(refused, rule, module .. \".\" .. command, player, args)", "true, refused(rule, module .. \".\" .. command, player, args)" },
        { "args 不驗是不是表", 'if not rule or type(args) ~= "table" then return end', "if not rule then return end" },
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
