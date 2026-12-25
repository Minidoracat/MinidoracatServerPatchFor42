--[[
MSP_SemiTruckCargoGuard — W900 冷凍櫃、冰箱、貨櫃與載車拖車裝卸的伺服器端驗證

【上游】rSemiTruck（Workshop 3409472393，mod id rSemiTruck；檔案在 common/）。upstream.json 有登記，Workshop 更新時 Action 會開 issue。

【缺陷】這 6 個動作的指令（common/media/lua/server/W900Commands.lua、MSW_Common_Commands.lua）伺服器端驗證不足。細節不寫在公開檔。

【修法】上游的兩張指令表是檔內 local，包不到，所以在它前面多排一個 OnClientCommand 回呼。專用伺服器先跑完全部 shared 才跑 server
（GameServer.java:1474-1479），同一事件依註冊順序呼叫、共用同一張 args（Event.java:31-65）；放在 shared 就一定比上游早。
核對不過就把 args 裡的車輛編號清掉，上游第一行就會返回；通過的原樣放行，只有落點換成伺服器自己算的同一格。
冷凍櫃與冰箱的客戶端送出前就先改了自己畫面上的狀態，所以先重送一次伺服器的值，這裡或後面的 MOD 沒放行時畫面才會改回來。
判斷規則與理由寫在本 repo 不公開的維護文件。核對後拒絕的請求，每個玩家第 1、10、100…次各印一行 cargo request not applied。
API：BaseVehicle.getVehicleTowedBy、getMovingSquare、getClosestPointOnExtents、getWorldPos、transmitPartModData、getSqlId，
VehicleScript.getPhysicsChassisShape；在場的判斷同 server/Patches/rSemiTruck/MSP_SemiTruckTrailerGuard.lua。

【為什麼不改上游】他人的 Workshop MOD，本服不重新發布；只在上游套用之前核對，套用與同步都由上游執行。

【軟依賴】不 require 上游。不是伺服器、或 getActivatedMods() 沒有 rSemiTruck 就直接 return：不註冊事件、不印 log。
上游在場時每個指令各自核對它用到的檔（RULES 的 files）：和核對過的不同或讀不到，就只有那個指令不驗證、印一行 NOT installed。

【上游更新時要重核】離線測試 scripts/test_semitruck_cargo_guard.lua 載入上游的選單、動作與指令處理器原樣跑；照 upstream.json 的 recheck。
更新後要重開伺服器：/reloadlua 只換掉函式，不會重新核對上游檔。
]]

if not isServer() then return end
local mods = getActivatedMods()
if not (mods:contains("rSemiTruck") or mods:contains("\\rSemiTruck")) then return end

local PREFIX = "[MinidoracatServerPatchFor42][rSemiTruck]"
-- 核對過的上游檔：行數與雜湊；離線測試會印出本機副本的值
local FILE = {
    W900 = { path = "media/lua/server/W900Commands.lua", lines = 239, hash = 59403072 },
    radial = { path = "media/lua/client/W900_FreezerRadial.lua", lines = 89, hash = 1290207404 },
    toggle = { path = "media/lua/client/W900_TsarsLibFreezerMPFix.lua", lines = 101, hash = 98008669 },
    msw = { path = "media/lua/server/MSW_Common_Commands.lua", lines = 2578, hash = 1060395601 },
    menu = { path = "media/lua/client/MSW_ISVehicleMenu.lua", lines = 514, hash = 791869188 },
    loadContainer = { path = "media/lua/client/TimedActions/W900_ISLoadContainer.lua", lines = 47, hash = 94176667 },
    unloadContainer = { path = "media/lua/client/TimedActions/W900_ISUnloadContainer.lua", lines = 56, hash = 1744010346 },
    loadVehicle = { path = "media/lua/client/TimedActions/MSW_ISLoadVehicle.lua", lines = 51, hash = 1333230536 },
    launchVehicle = { path = "media/lua/client/TimedActions/MSW_ISLaunchVehicle.lua", lines = 64, hash = 1188845780 },
}
-- 同上游 client/W900_TsarsLibFreezerMPFix.lua 的 isW900TruckFreezer 與 isW900CabinFridge
local FREEZER = { ["Base.SemiTruckBox"] = true, ["Base.SemiTruckBox_mil"] = true }
local FRIDGE = { ["Base.SemiTruck"] = true, ["Base.SemiTruck_mil"] = true }
-- 同上游 client/MSW_ISVehicleMenu.lua 的 VehicleBlacklist
local NOT_CARRIED = {
    ["Base.SemiTrailerLowBed"] = true, ["Base.SemiTrailerCartrailer"] = true, ["Base.SemiTrailerVan"] = true, ["Base.SemiTrailerVan_mil"] = true,
    ["Base.SemiTrailerVanCattle"] = true, ["Base.SemiTrailerCistern"] = true, ["Base.TrailerTSMega"] = true, ["Base.TrailerTSMegaAnimal"] = true,
    ["Base.W900_Container"] = true, ["Base.SemiTrailerContainer"] = true, ["Base.Trailer_Horsebox"] = true, ["Base.Trailer_Livestock"] = true,
}
local OFF = 3 -- 位置容許差幾格：兩端看到的車差一點、上游取整到格子
local ANGLE = { Left = 0, Right = 0, Back = 180 } -- 同上游選單的 CONTAINER_ANGLE_OFFSETS

local closest, point = nil, nil -- 輸出參數，重複使用
local function floorOf(v)
    -- 車的樓層看 postupdate 寫的格子，不看 getZ()：收到物理封包到下一次 update 之間 getZ() 是公尺
    local sq = v:getMovingSquare()
    return sq ~= nil and sq:getZ() or math.floor(v:getZ())
end
local function within(v, x, y, dist)
    closest = closest or Vector2f.new()
    return v:getClosestPointOnExtents(x, y, closest) <= dist * dist
end
local function beside(player, v, dist)
    return math.floor(player:getZ()) == floorOf(v) and within(v, player:getX(), player:getY(), dist)
end
local function at(v, x, z)
    point = v:getWorldPos(x, 0, z, point or Vector3f.new())
    return point:x(), point:y()
end
-- 落點一律用伺服器算的格子，客戶端送來的只看差多少
local function placeAt(v, args, x, y)
    -- 車輛樓層還沒更新完時先不卸
    if math.floor(v:getZ()) ~= floorOf(v) then return "trailer still moving" end
    if type(args.x) ~= "number" or type(args.y) ~= "number" or not (math.abs(args.x - x) <= OFF and math.abs(args.y - y) <= OFF) then
        return "not where this trailer unloads"
    end
    args.x, args.y = x, y
end
-- 車輛編號（VehicleIDMap 的範圍）與裝車的車位
local function isIndex(n) return type(n) == "number" and n >= 0 and n <= 32767 and n == math.floor(n) end
local function installed(v, id)
    local part = v:getPartById(id)
    return part ~= nil and part:getInventoryItem() ~= nil
end
-- 重送伺服器的零件狀態；只設旗標，下一次車輛同步才送，那時是上游處理完的值
local function resend(v, id)
    local part = v:getPartById(id)
    if part then v:transmitPartModData(part) end
end

-- id：args 裡主要那台車的欄位；near：站在車外時離車身幾格內算在旁邊；show：寫進 log 的內容。
-- judge 回傳原因＝不套用；沒回傳＝交給上游（上游自己會略過的也不管）。每一條的理由見維護文件。
local RULES = { W900 = {}, msw = {} }
RULES.W900.toggleFreezer = { files = { "W900", "radial", "toggle" }, id = "vehicle", near = 3, show = { "part", "active" }, judge = function(v, args)
    if not FREEZER[v:getScript():getFullName()] then return "not a freezer truck" end
    if args.part ~= "TruckBed" then return "not the cargo box" end
    resend(v, args.part)
    if not installed(v, "Freezersystem") then return "no freezer unit" end
end }
RULES.W900.toggleFridge = { files = { "W900", "toggle" }, id = "vehicle", near = 3, show = { "part", "active" }, judge = function(v, args)
    if not FRIDGE[v:getScript():getFullName()] then return "not a truck with a fridge" end
    if type(args.part) ~= "string" or args.part:sub(1, 6) ~= "Fridge" then return "not a fridge" end
    resend(v, args.part)
    if not installed(v, args.part) then return "no fridge there" end
end }
RULES.msw.loadContainer = { files = { "msw", "menu", "loadContainer" }, id = "trailer", near = 6, show = { "container" }, judge = function(v, args)
    if args.container == nil then return end
    if not isIndex(args.container) then return "bad container id" end
    local container = getVehicleById(args.container)
    if container ~= nil and floorOf(container) ~= floorOf(v) then return "not on the same floor" end
end }
RULES.msw.unloadContainer = { files = { "msw", "menu", "unloadContainer" }, id = "trailer", near = 6, show = { "dir", "x", "y" }, judge = function(v, args)
    if v:getScript():getFullName() ~= "Base.SemiTrailerContainer" then return end
    local angle = type(args.dir) == "string" and ANGLE[args.dir]
    if not angle then return "unknown side" end
    -- 同上游選單的 computeContainerUnloadSquare
    local shape, x, y = v:getScript():getPhysicsChassisShape(), nil, nil
    if args.dir == "Back" then
        x, y = at(v, 0, -(shape:z() - 2 * 2.3769 + 1))
    else
        x, y = at(v, (shape:x() + 1) * (args.dir == "Left" and 1 or -1), 0)
    end
    args.z, args.angleOffset = floorOf(v), angle
    return placeAt(v, args, math.floor(x + 0.5), math.floor(y + 0.5))
end }
RULES.msw.loadVehicle = { files = { "msw", "menu", "loadVehicle" }, id = "trailer", near = 6, show = { "vehicle", "slot" }, judge = function(v, args)
    if args.vehicle == nil or v:getPartById("ATAMultiSlotWrecker") == nil then return end
    if not isIndex(args.vehicle) then return "bad vehicle id" end
    if args.slot ~= nil and not isIndex(args.slot) then return "bad slot" end
    local car = getVehicleById(args.vehicle)
    if car == nil then return end
    if NOT_CARRIED[car:getScript():getFullName()] then return "cannot be carried" end
    if floorOf(car) ~= floorOf(v) then return "not on the same floor" end
    -- 同上游選單的 getVehicleAtRearOfTrailer：車尾正後方 1～9 格，每半格看一次
    local rear = v:getScript():getPhysicsChassisShape():z() / 2
    for d = 1, 9, 0.5 do
        local x, y = at(v, 0, -rear - d)
        if within(car, x, y, OFF) then return end
    end
    return "not behind the trailer"
end }
RULES.msw.launchVehicle = { files = { "msw", "menu", "launchVehicle" }, id = "trailer", near = 6, show = { "slot", "x", "y" }, judge = function(v, args)
    local part = v:getPartById("ATAMultiSlotWrecker")
    if part == nil then return end
    -- 同上游選單的 launchVehicle
    local dist = tonumber((part:getTable("ATAMultiSlotWrecker") or {}).spawnDist) or 4
    local x, y = at(v, 0, -v:getScript():getPhysicsChassisShape():z() / 2 - dist)
    return placeAt(v, args, math.floor(x), math.floor(y))
end }

-- Kahlua 數字都是 double，用乘法找 10 的次方，不靠 tostring 的格式
local function isPowerOfTen(n)
    local p = 1
    while p < n do p = p * 10 end
    return p == n
end

-- 帳號與客戶端送來的值可以含換行等控制字元，寫進 log 前換掉；寫法同 MSP_SemiTruckArmorGuard.lua
local BAD = pcall(string.char, 0x2028) and ("[%c" .. string.char(0x80) .. "-" .. string.char(0x9F, 0x2028, 0x2029) .. "]") or "%c"
local function clean(x)
    -- 先截短再淨化；Kahlua 的 tostring(表) 會逐項展開，所以表只寫型別
    if type(x) == "string" then return (x:sub(1, 40):gsub(BAD, "?")) end
    return type(x) == "table" and "table" or tostring(x)
end

-- 坐在車上的只認那台車本身，或拖著它的車（裝卸才看，冷凍櫃與冰箱在車頭上）
local function present(rule, v, player)
    local tow, pv = nil, player:getVehicle()
    if rule.id == "trailer" then tow = v:getVehicleTowedBy() end
    if pv ~= nil then return pv == v or pv == tow end
    return beside(player, v, rule.near) or tow ~= nil and beside(player, tow, rule.near)
end

-- 回傳 true＝不套用
local function refused(rule, name, player, args)
    local id, v, why = args[rule.id], nil, nil
    if id == nil then return false end -- 上游也不動；Vehicle Manager 擋下的指令也走這裡
    if isIndex(id) then
        v = getVehicleById(id)
        if v == nil then return false end
        local near = present(rule, v, player)
        if near or rule.id == "vehicle" then why = rule.judge(v, args) end -- 冷凍櫃與冰箱不在旁邊也要重送
        if not near then why = why or "not in or next to it" end
        if not why then return false end
    else
        why = "bad vehicle id"
    end
    local counts, who = MSP_SemiTruckCargoGuard.rejected, tostring(player:getUsername())
    local n = (counts[who] or 0) + 1
    counts[who] = n
    if isPowerOfTen(n) then
        local sent = ""
        for _, key in ipairs(rule.show) do sent = sent .. " " .. key .. "=" .. clean(args[key]) end
        print(PREFIX .. " cargo request not applied: " .. name .. " " .. (v and v:getScript():getFullName() .. " vehicle=" .. v:getSqlId() or "vehicle=" .. clean(id))
            .. ", sent" .. sent .. " (" .. why .. ") by " .. clean(who) .. " (" .. n .. " total)")
    end
    return true
end

local function onClientCommand(module, command, player, args)
    local rule = RULES[module] and RULES[module][command]
    if not rule or type(args) ~= "table" then return end
    -- 一個回呼出錯不會擋下後面的回呼（Event.java:52-65），所以核對時出錯也要當成不套用
    local ok, stop = pcall(refused, rule, module .. "." .. command, player, args)
    if ok and not stop then return end
    args.vehicle, args.trailer, args.container = nil, nil, nil
    if not ok then print(PREFIX .. " cargo request not applied: " .. module .. "." .. command .. " check failed: " .. tostring(stop)) end
end

-- 讀不到檔（getModFileReader 回 nil 或拋錯）也當成不同：確認不了前提就不安裝。
-- 上游有德文註解：Kahlua 一個字元一個單位、離線的 Lua 一個位元組一個單位，所以非 ASCII 的都跳過
local function reviewed(file)
    local ok, matches = pcall(function()
        local reader = getModFileReader("rSemiTruck", file.path, false)
        if not reader then return false end
        local h, n = 0, 0
        local line = reader:readLine()
        while line do
            for i = 1, #line do
                local b = string.byte(line, i)
                if b < 128 then h = (h * 31 + b) % 2147483647 end
            end
            h = (h * 31 + 10) % 2147483647
            n = n + 1
            line = reader:readLine()
        end
        reader:close()
        return n == file.lines and h == file.hash
    end)
    return ok and matches
end

local same, active = {}, ""
for name, file in pairs(FILE) do same[name] = reviewed(file) end
for _, name in ipairs({ "W900.toggleFreezer", "W900.toggleFridge", "msw.loadContainer", "msw.unloadContainer", "msw.loadVehicle", "msw.launchVehicle" }) do
    local module, command = name:match("^(%w+)%.(%w+)$")
    local changed
    for _, key in ipairs(RULES[module][command].files) do changed = changed or not same[key] and FILE[key].path end
    if changed then
        RULES[module][command] = nil
        print(PREFIX .. " cargo guard NOT installed for " .. name .. ": " .. changed .. " differs from the reviewed version; upstream unchanged;"
            .. " re-check upstream.json recheck notes")
    else
        active = active .. " " .. name
    end
end
if active ~= "" then
    MSP_SemiTruckCargoGuard = MSP_SemiTruckCargoGuard or { rejected = {} }
    Events.OnClientCommand.Add(onClientCommand)
    print(PREFIX .. " cargo guard installed for" .. active)
end
