--[[
MSP_SemiTruckTrailerGuard — W900 半聯結拖車電池與車燈同步的伺服器端驗證

【上游】rSemiTruck（Workshop 3409472393，mod id rSemiTruck；檔案在 common/）。upstream.json 有登記，Workshop 更新時 Action 會開 issue。

【缺陷】拖車電池與車燈的同步（common/media/lua/server/rLib.Commands.lua）伺服器端驗證不足。細節不寫在公開檔。

【修法】在 OnInitGlobalModData 包住 rLib.Commands.Server_SetVehicleBattery 與 Server_SetVehicleHeadlights：上游的 OnClientCommand
處理器執行時才從這張表取函式（:80-83）。通過核對的才交給上游；正常掛卸與開關燈的結果和上游相同。
判斷規則與理由寫在本 repo 不公開的維護文件。
核對後拒絕的請求，每個玩家第 1、10、100…次各印一行 trailer request not applied。
API：BaseVehicle.getVehicleTowedBy、getBatteryCharge、getHeadlightsOn、getMovingSquare、getClosestPointOnExtents、getSqlId；
在場的判斷同 damnlib/MSP_DamnPartCommandGuard.lua 的 related()。

【為什麼不改上游】他人的 Workshop MOD，本服不重新發布；只在上游套用之前核對，套用與同步都由上游執行。

【軟依賴】不 require 上游。不是伺服器、或 getActivatedMods() 沒有 rSemiTruck 就直接 return：不註冊事件、不印 log。
上游在場但 REVIEWED 的兩個檔和核對過的不同（或讀不到）：印一行 NOT installed，兩個都不包；檔案相同但少了函式：缺的那個印一行。都是上游原樣。

【上游更新時要重核】離線測試 scripts/test_semitruck_trailer_guard.lua 載入上游的客戶端程式與指令處理器原樣跑；照 upstream.json 的 recheck。
]]

if not isServer() then return end
local mods = getActivatedMods()
if not (mods:contains("rSemiTruck") or mods:contains("\\rSemiTruck")) then return end

local PREFIX = "[MinidoracatServerPatchFor42][rSemiTruck]"
-- 核對過的上游檔：行數與雜湊，算法同 damnlib/MSP_DamnSpawnIndex.lua；離線測試會印出本機副本的值
local REVIEWED = {
    { path = "media/lua/server/rLib.Commands.lua", lines = 88, hash = 1971290348 },
    { path = "media/lua/client/rSemiTruck.lua", lines = 516, hash = 179024673 },
}
local NEAR = 6 -- 離拖車或拖它的車車身幾格內算在旁邊；上游的掛卸動作本身要求離掛鉤 4 格內
-- 同上游 client/rSemiTruck.lua 的 IsSemiTrailer 與 IsSemiTruckAny
local TRAILER = {
    ["Base.SemiTrailerVan"] = true, ["Base.SemiTrailerVan_mil"] = true, ["Base.SemiTrailerVanCattle"] = true,
    ["Base.SemiTrailerCistern"] = true, ["Base.SemiTrailerContainer"] = true, ["Base.SemiTrailerCartrailer"] = true,
}
local TRUCK = {
    ["Base.SemiTruck"] = true, ["Base.SemiTruckLite"] = true, ["Base.SemiTruckBox"] = true,
    ["Base.82oshkoshM911"] = true, ["Base.82oshkoshM911B"] = true,
}

local closest = nil -- getClosestPointOnExtents 的輸出參數，值不用
local function beside(player, v)
    -- 車的樓層看 postupdate 寫的格子，不看 getZ()：收到物理封包到下一次 update 之間 getZ() 是公尺
    local sq = v:getMovingSquare()
    local z = sq ~= nil and sq:getZ() or math.floor(v:getZ())
    if math.floor(player:getZ()) ~= z then return false end
    closest = closest or Vector2f.new()
    return v:getClosestPointOnExtents(player:getX(), player:getY(), closest) <= NEAR * NEAR
end

local function present(player, v, tow)
    local pv = player:getVehicle()
    if pv ~= nil then return pv == v or pv == tow end
    return beside(player, v) or tow ~= nil and beside(player, tow)
end

-- 回傳要交給上游的值；nil＝不套用，第二個值是要記 log 的原因（正常客戶端也會送的沒有原因）。每一條的理由見維護文件。
local JUDGE = {
    Server_SetVehicleBattery = function(tow, args)
        if args.partId ~= nil and args.partId ~= "Battery" then return nil, "not the battery" end
        if args.battery == 0 then return 0 end
        if tow == nil then return nil, "trailer not attached" end
        -- 上游只從這幾款車頭同步電量，而且沒電時不送
        if not TRUCK[tow:getScript():getFullName()] or tow:getPartById("Battery") == nil or tow:getPartById("Battery1") ~= nil then return nil end
        local charge = tow:getBatteryCharge()
        return charge > 0 and charge or nil
    end,
    Server_SetVehicleHeadlights = function(tow, args, player)
        if args.set == false then return false end
        if args.set ~= true then return nil, "neither on nor off" end
        if tow == nil then return nil, "trailer not attached" end
        return player:getVehicle() == tow or tow:getHeadlightsOn() or nil -- 不成立是 nil（不套用），不是 false（關燈）
    end,
}
local FIELD = { Server_SetVehicleBattery = "battery", Server_SetVehicleHeadlights = "set" }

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

local function reject(player, name, v, args, why)
    local counts, who = MSP_SemiTruckTrailerGuard.rejected, tostring(player:getUsername())
    local n = (counts[who] or 0) + 1
    counts[who] = n
    if isPowerOfTen(n) then
        print(PREFIX .. " trailer request not applied: " .. FIELD[name] .. " " .. v:getScript():getFullName() .. " vehicle=" .. v:getSqlId()
            .. " part=" .. clean(args.partId) .. " value=" .. clean(args[FIELD[name]]) .. " (" .. why .. ") by " .. clean(who) .. " (" .. n .. " total)")
    end
end

local function guard(name, inner)
    return function(player, args)
        if type(args.vehicleId) ~= "number" then return end
        local v = getVehicleById(args.vehicleId)
        if v == nil then return end -- 上游也不動；Vehicle Manager 擋下的指令也走這裡
        if not TRAILER[v:getScript():getFullName()] then return reject(player, name, v, args, "not a semi trailer") end
        local tow = v:getVehicleTowedBy()
        if not present(player, v, tow) then return reject(player, name, v, args, "not in or next to it") end
        local value, why = JUDGE[name](tow, args, player)
        if why then return reject(player, name, v, args, why) end
        if value == nil then return end
        return inner(player, { vehicleId = v:getId(), [FIELD[name]] = value })
    end
end

-- 讀不到檔（getModFileReader 回 nil 或拋錯）也當成不同：確認不了前提就不安裝
local function reviewed(file)
    local ok, matches = pcall(function()
        local reader = getModFileReader("rSemiTruck", file.path, false)
        if not reader then return false end
        local h, n = 0, 0
        local line = reader:readLine()
        while line do
            for i = 1, #line do h = (h * 31 + string.byte(line, i)) % 2147483647 end
            h = (h * 31 + 10) % 2147483647
            n = n + 1
            line = reader:readLine()
        end
        reader:close()
        return n == file.lines and h == file.hash
    end)
    return ok and matches
end

local function install()
    for _, file in ipairs(REVIEWED) do
        if not reviewed(file) then
            print(PREFIX .. " trailer guard NOT installed: " .. file.path .. " differs from the reviewed version; upstream unchanged;"
                .. " re-check upstream.json recheck notes")
            return
        end
    end
    local commands = type(rLib) == "table" and type(rLib.Commands) == "table" and rLib.Commands or {}
    local prev = MSP_SemiTruckTrailerGuard or { original = {}, wrapper = {}, rejected = {} }
    local state = { original = {}, wrapper = {}, rejected = prev.rejected }
    for _, name in ipairs({ "Server_SetVehicleBattery", "Server_SetVehicleHeadlights" }) do
        local inner = commands[name]
        if inner ~= nil and inner == prev.wrapper[name] then
            state.original[name], state.wrapper[name] = prev.original[name], inner
        elseif type(inner) == "function" then
            state.original[name], state.wrapper[name] = inner, guard(name, inner)
            commands[name] = state.wrapper[name]
            print(PREFIX .. " trailer guard installed for " .. name)
        else
            print(PREFIX .. " trailer guard NOT installed for " .. name .. ": rLib.Commands." .. name .. " missing; re-check upstream.json recheck notes")
        end
    end
    MSP_SemiTruckTrailerGuard = state
end

Events.OnInitGlobalModData.Add(install)
