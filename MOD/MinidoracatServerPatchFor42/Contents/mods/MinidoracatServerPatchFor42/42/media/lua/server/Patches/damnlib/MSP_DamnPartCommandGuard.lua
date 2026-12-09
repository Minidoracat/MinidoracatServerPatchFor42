--[[
MSP_DamnPartCommandGuard — damnlib 零件指令（補預設零件、門的動畫同步）的伺服器端驗證

【上游】that DAMN Library（Workshop 3171167894，mod id damnlib，作者 KI5／bikinihorst；42.22.2 載入 `42.20/`），
以及呼叫 DAMN.Parts:processConfigV2 的各 KI5 車輛 MOD（零件設定在各自的 server/*_server.lua）。upstream.json 有登記本補丁的各筆
都要照它的 recheck 重核（上游宣告 On Lockdown，repo 不留上游快照）。

【缺陷】42.20/media/lua/server/Commands/DAMN_Parts.lua 的兩個處理器缺少伺服器端驗證：silentPartInstall（補預設零件）與
syncPartAnimation（門的動畫，伺服器轉發給全部線上玩家；server/DAMN_Server.lua:37-43 也把 vehicle.setDoorOpen 轉給它）。
細節不寫在公開檔。正常遊玩時 silentPartInstall 只由載入那台車的客戶端在零件 Init 時送（shared/DAMN_Parts.lua 的 processDefaults、
shared/DAMN_BackCompat.lua 的 replaceLegacyItems）；syncPartAnimation 只在開關車門時送。

【修法】在 OnInitGlobalModData 包住這兩個處理器（處理器在呼叫當下從表上查，DAMN_Server.lua:36、:43，換表上的欄位就生效），
並包住 DAMN.Parts.initPartFn（伺服器每次載入車都對 damnlib 管的零件呼叫，VehicleParts.java:265-273；Init closure 在呼叫當下
從表上查，shared/DAMN_Parts.lua:117）：記下各車種零件的預設設定，並在零件 modData 標記已經處理過的槽（客戶端寫不了零件 modData，
BaseVehicle.java:8274-8281）。silentPartInstall 只放行上游客戶端會送的請求；syncPartAnimation 檢查送的人、零件與動畫名，
並限制每個玩家每秒的次數。不合格的不交給上游。判斷規則與理由寫在本 repo 不公開的維護文件。
行為差異：同一個空槽有幾個客戶端同時送時，先到的那筆裝上，後到的不再換掉（上游是後到的換掉）；伺服器載入時已經裝著東西、
或上游記過已補的槽，之後拆空不再自動補（上游有時會再補一次）。
記錄設定的那段出錯時印一行、上游的 Init 照跑（引擎用 protectedCallVoid 呼叫 Init，VehicleParts.java:443-448，出錯會讓上游的 Init 也不跑）；
讀不到舊車資料時那個空槽照上游原樣處理（上游的 MP 客戶端本來就不讀舊車資料，會再補一次）。
拒絕時每個玩家第 1、10、100…次各印一行（行數隨次數取對數成長）；log 只印伺服器查到的車種與零件，不印客戶端送的字串。
兩個處理器各自安裝：上游少了哪個就印 NOT installed、只包另一個。DAMN.Parts.initPartFn 不在時 silentPartInstall 照包，全部拒絕。
已經是本補丁的包裝就不再包；這次不包的欄位（上游少了它依賴的函式），表上還是上次的包裝就換回原函式。重包後舊包裝還留在別人的包裝裡時：同一筆請求已經過本補丁的另一層就直接交下去，
自己當入口時照樣檢查（狀態都放在全域表，各次安裝共用）。只在 isServer()（專用服、合作主機）安裝：
單機的指令經 SinglePlayerServer 在本機觸發 OnClientCommand（同 MSP_DamnItemCommandGuard），玩家沒有對手，不包。
API：BaseVehicle.getClosestPointOnExtents（BaseVehicle.java:5005-5031，回傳到車身矩形邊的距離平方）、getTimestampMs
（LuaManager.java:9231）、GameTime.getServerTimeMills（GameTime.java:158-172，伺服器是 nanoTime）、
VehiclePart.getItemType／getTable／getDoor／getModData／getInventoryItem、IsoMovingObject.getCurrentSquare
（IsoMovingObject.java:2024-2026）、IsoGridSquare.getZ（IsoGridSquare.java:7214-7216）。

【為什麼不改上游】上游宣告 On Lockdown（不得修改、重新打包或散布其檔案）。本補丁不含上游內容，只換三個表欄位；
上游會選哪些物品照上游 processDefaults 的寫法判斷。

【軟依賴】不 require 上游。不是伺服器、或 getActivatedMods() 沒有 damnlib 就直接 return：不註冊事件、不印 log、不設全域。

【E2E】MSP_DamnPartCommandGuard.original 是上游的處理器（名稱 → 函式，含 initPartFn）；負對照把 silentPartInstall、
syncPartAnimation 設回 DAMN.ServerHandlers。rejected／occupied／seen 以玩家帳號為鍵記次數或狀態。

【上游更新時要重核】離線測試 scripts/test_damn_part_command_guard.lua 的「前提」照 scripts/ki5trim/prodmods.txt 載入正式服 MOD：
送 silentPartInstall、syncPartAnimation、setDoorOpen 的地方，零件設定用到的欄位與 default 的寫法，舊物品替換表，上游幾段程式的內容要和現在相同；
不符就 FAIL，照印出的差異重核這裡。
]]

local PREFIX = "[MinidoracatServerPatchFor42][damnlib]"

if not isServer() then return end
local mods = getActivatedMods()
if not (mods:contains("damnlib") or mods:contains("\\damnlib")) then return end

local INSTALL, ANIM, INIT = "silentPartInstall", "syncPartAnimation", "initPartFn"
local MARK = "MSP_defaultFilled"
local NEAR = 6
local GRACE_MS = 10000
local RATE_MS, RATE_MAX = 1000, 8
local ANIMS = { Open = true, Close = true, Opened = true, Closed = true }
local NOT_DOOR = { TrunkDoor = true, EngineDoor = true } -- 上游 shared/Kludges/VanillaDoorAnimationSync.lua:9-13

-- Kahlua 數字都是 double，用乘法找 10 的次方，不靠 tostring 的格式
local function isPowerOfTen(n)
    local p = 1
    while p < n do p = p * 10 end
    return p == n
end

local closest = nil -- getClosestPointOnExtents 的輸出參數，值不用
local function related(player, v)
    local pv = player:getVehicle()
    if pv ~= nil then return pv == v end
    -- 車的樓層：getZ() 是整數就是樓層；不是整數（收到物理封包到下一次 update 之間是公尺）才看所在格子。
    -- 整數時不看格子：剛載入、還沒 postupdate 的車，格子一律是 0 樓那格（VehiclesDB2.java:507-509）
    local z = v:getZ()
    if z ~= math.floor(z) then
        local sq = v:getCurrentSquare()
        z = sq ~= nil and sq:getZ() or math.floor(z)
    end
    if math.floor(player:getZ()) ~= z then return false end
    closest = closest or Vector2f.new()
    return v:getClosestPointOnExtents(player:getX(), player:getY(), closest) <= NEAR * NEAR
end

-- 照上游 processDefaults（shared/DAMN_Parts.lua:349-399）：item 是上游客戶端可能選的那一個才算
local function offered(part, cfg, item)
    local types = part:getItemType()
    if types == nil or types:isEmpty() then return false end
    local list, first, found, n = cfg.allowedForRandom, nil, false, 0
    if list then
        n, first = #list, list[1]
        for i = 1, n do found = found or list[i] == item end
    elseif part:getTable("install") then
        n, first = types:size(), types:get(0)
        for i = 0, n - 1 do found = found or types:get(i) == item end
    end
    if n == 0 then return false end
    local d = cfg.default
    if d == "first" then return item == first end
    if d == "random" or d == "trve_random" then return found end
    return item == d
end

local function install()
    local H = DAMN and DAMN.ServerHandlers
    local P = DAMN and DAMN.Parts
    local prev = MSP_DamnPartCommandGuard or { original = {}, wrapper = {} }
    local function current(name)
        local t
        if name == INIT then t = P else t = H end
        local fn = type(t) == "table" and t[name] or nil
        return type(fn) == "function" and fn or nil
    end
    local managed = type(DAMN) == "table" and type(DAMN.vehicleIsManaged) == "function" -- syncPartAnimation 的包裝要用
    -- 裝過了，而且每個欄位都還是上次的樣子（本補丁的包裝，上次沒包的是原函式，或一樣不在），
    -- vehicleIsManaged 也沒有出現或消失：不再包
    if MSP_DamnPartCommandGuard ~= nil then
        local same = (prev.wrapper[ANIM] ~= nil) == (current(ANIM) ~= nil and managed)
        for _, name in ipairs({ INSTALL, ANIM, INIT }) do
            if current(name) ~= (prev.wrapper[name] or prev.original[name]) then same = false end
        end
        if same then return end
    end

    -- 上游 reload 只換掉一部分時，其他的拆回原函式再包，不包到自己的包裝
    local original = {}
    for _, name in ipairs({ INSTALL, ANIM, INIT }) do
        local fn = current(name)
        if fn ~= nil and fn == prev.wrapper[name] then fn = prev.original[name] end
        original[name] = fn
    end
    -- 狀態放在全域表：重包後還留著的舊包裝也讀同一份
    local state = { rejected = prev.rejected or {}, occupied = prev.occupied or {},
        -- initPartFn 不在時從空表開始：舊的設定不再更新，照它放行會過期
        configs = original[INIT] and prev.configs or {}, -- [車種][零件 id] = 上游的零件設定（有 default 的）
        swaps = original[INIT] and prev.swaps or {},     -- [車種][舊物品] = 新物品（上游的 piggybackPartsReplacements）
        rate = prev.rate or {},                           -- [帳號] = { t = 這一秒的起點, n = 已放行幾次 }
        seen = prev.seen or {} }                          -- [帳號] = { p = 角色, v = 車, t = 上次在場的單調時間 }
    local swept = nil -- 上次清 seen 過期紀錄的單調時間；重包時從頭算，只是早一點清
    local wrapper = {}
    -- 這筆請求已經過本補丁的另一層包裝（外層檢查完、正在交給別人的包裝）。每筆網路指令的 args 是新的表
    -- （GameServer.java:2292），上游出錯沒清掉也只留在那一筆上
    local function passed(args) return type(args) == "table" and MSP_DamnPartCommandGuard.passing == args end
    local function relay(fn, player, args)
        local G = MSP_DamnPartCommandGuard
        G.passing = args
        fn(player, args)
        G.passing = nil
    end

    local function reject(player, command, why)
        local rejected = MSP_DamnPartCommandGuard.rejected
        local name = player:getUsername()
        local n = (rejected[name] or 0) + 1
        rejected[name] = n
        if isPowerOfTen(n) then
            print(PREFIX .. " part command guard rejected " .. command .. " from " .. tostring(name) .. ": " .. why
                .. " (" .. n .. " total)")
        end
    end

    if original[INSTALL] then
        local recordFailed = false
        -- 車上已有上游客戶端處理完時設的旗標。舊車的旗標在 mule 零件上（上游收到這台車的指令時才複製到車身，
        -- server/DAMN_Server.lua:30；搬過的記號在車身 modData，客戶端改得到，不看）：只讀，不呼叫會搬資料的 DAMN:getModData
        local function flagged(vehicle, id)
            local key = "defaultPartSet_" .. id
            if vehicle:getModData()[key] ~= nil then return true end
            local B = DAMN.BackCompat
            if type(B) ~= "table" or type(B.getModData) ~= "function" then error("DAMN.BackCompat.getModData missing") end
            local old = B:getModData(vehicle)
            if type(old) ~= "table" then error("DAMN.BackCompat.getModData returned " .. type(old)) end
            return old[key] ~= nil
        end
        local function record(vehicle, part, cfg)
            if type(cfg) ~= "table" or vehicle:getPartById(cfg.partId) == nil then return end -- 上游 initPartFn :289-294 也不處理
            local G = MSP_DamnPartCommandGuard
            local script = vehicle:getScript():getFullName()
            if type(cfg.piggybackPartsReplacements) == "table" then
                local s = G.swaps[script] or {}
                G.swaps[script] = s
                for old, new in pairs(cfg.piggybackPartsReplacements) do s[old] = new end
            end
            if not cfg.default then return end
            local c = G.configs[script] or {}
            G.configs[script] = c
            c[part:getId()] = cfg
            -- 已經處理過的槽：裝著東西，或有上游的旗標（舊車在這裡補標記）。查旗標出錯時不記：記了就永久補不上，
            -- 不記等同上游原樣（MP 客戶端不讀舊車資料，shared/DAMN_Helpers.lua:19-33）
            local md = part:getModData()
            if md[MARK] == nil and (part:getInventoryItem() ~= nil or flagged(vehicle, part:getId())) then md[MARK] = true end
        end
        if original[INIT] then
            wrapper[INIT] = function(self, vehicle, part, cfg, ...)
                local ok, err = pcall(record, vehicle, part, cfg)
                if not ok and not recordFailed then
                    recordFailed = true
                    print(PREFIX .. " part command guard could not record part defaults: " .. tostring(err))
                end
                return original[INIT](self, vehicle, part, cfg, ...)
            end
        else
            print(PREFIX .. " part command guard: DAMN.Parts." .. INIT .. " missing, every " .. INSTALL
                .. " is refused; re-check upstream.json recheck notes")
        end

        wrapper[INSTALL] = function(player, args)
            if passed(args) or type(args) ~= "table" or args._vehicle == nil then return original[INSTALL](player, args) end
            local G = MSP_DamnPartCommandGuard
            local v, id, item = args._vehicle, args.part, args.item
            if not instanceof(v, "BaseVehicle") then return reject(player, INSTALL, "not a vehicle") end
            local part = type(id) == "string" and type(item) == "string" and v:getPartById(id) or nil
            if part == nil then return reject(player, INSTALL, "bad part or item") end
            local script, cur = v:getScript():getFullName(), part:getInventoryItem()
            if cur ~= nil then
                local s = G.swaps[script]
                if s ~= nil and s[cur:getFullType()] == item then return relay(original[INSTALL], player, args) end
                -- 載入那台車的每個客戶端都各送一筆，後到的是正常流量：不換掉、不算拒絕
                local name = player:getUsername()
                G.occupied[name] = (G.occupied[name] or 0) + 1
                return
            end
            local cfg = G.configs[script] and G.configs[script][id]
            if cfg == nil then return reject(player, INSTALL, "no default for " .. script .. " " .. id) end
            local md = part:getModData()
            if md[MARK] ~= nil then return reject(player, INSTALL, "already handled " .. script .. " " .. id) end
            if not offered(part, cfg, item) then return reject(player, INSTALL, "item not offered for " .. script .. " " .. id) end
            md[MARK] = true -- 先記再交給上游：上游中途出錯也不留第二次機會
            return relay(original[INSTALL], player, args)
        end
    else
        print(PREFIX .. " part command guard NOT installed for " .. INSTALL .. ": DAMN.ServerHandlers." .. INSTALL
            .. " missing; re-check upstream.json recheck notes")
    end

    if original[ANIM] and managed then
        wrapper[ANIM] = function(player, args)
            if passed(args) then return original[ANIM](player, args) end
            if type(args) ~= "table" then return end -- 上游讀 args.animation 就丟錯（DAMN_Parts.lua:68），不算拒絕
            if type(args.vehicle) ~= "number" then return reject(player, ANIM, "vehicle id is not a number") end
            local v = getVehicleById(args.vehicle)
            -- 車不在、或不是 damnlib 管的車：上游本來就不轉發（Vehicle Manager 拒絕後也會把 vehicle 改成 -1）
            if v == nil or not DAMN:vehicleIsManaged(v:getScript():getFullName()) then return end
            local script = v:getScript():getFullName()
            local part = type(args.part) == "string" and v:getPartById(args.part) or nil
            if part == nil or part:getDoor() == nil or NOT_DOOR[part:getId()] then
                return reject(player, ANIM, "not a door on " .. script)
            end
            if type(args.animation) ~= "string" or not ANIMS[args.animation] then
                return reject(player, ANIM, "bad animation for " .. script .. " " .. part:getId())
            end
            local G = MSP_DamnPartCommandGuard
            -- 寬限用單調時鐘：系統時鐘校時不會讓過期的寬限重新有效（起點可以是負數）
            local name, now, mono, rate, seen = player:getUsername(), getTimestampMs(), GameTime.getServerTimeMills(), G.rate, G.seen
            if swept == nil or mono - swept > GRACE_MS then -- 紀錄留著角色與車：過期的最多每 GRACE_MS 清一次，離線的人才不會留到重啟
                swept = mono
                local old = {}
                for k, e in pairs(seen) do if mono - e.t > GRACE_MS then old[#old + 1] = k end end
                for _, k in ipairs(old) do seen[k] = nil end
            end
            local s = seen[name]
            if related(player, v) then
                if s == nil then
                    s = {}
                    seen[name] = s
                end
                s.p, s.v, s.t = player, v, mono
            elseif not (s ~= nil and s.p == player and s.v == v and mono - s.t <= GRACE_MS
                and player:getVehicle() == nil) then
                return reject(player, ANIM, "not in or next to " .. script)
            end
            local r = rate[name]
            if r == nil or now < r.t or now - r.t >= RATE_MS then -- 系統時鐘可能被校時往回調
                r = { t = now, n = 0 }
                rate[name] = r
            end
            if r.n >= RATE_MAX then return reject(player, ANIM, "too many per second") end
            r.n = r.n + 1
            return relay(original[ANIM], player, args)
        end
    elseif original[ANIM] then
        print(PREFIX .. " part command guard NOT installed for " .. ANIM .. ": DAMN.vehicleIsManaged missing;"
            .. " re-check upstream.json recheck notes")
    else
        print(PREFIX .. " part command guard NOT installed for " .. ANIM .. ": DAMN.ServerHandlers." .. ANIM
            .. " missing; re-check upstream.json recheck notes")
    end

    for _, name in ipairs({ INSTALL, ANIM, INIT }) do
        local t = name == INIT and P or H
        if wrapper[name] then t[name] = wrapper[name]
        elseif prev.wrapper[name] ~= nil and current(name) == prev.wrapper[name] then t[name] = original[name] end -- 這次不包：拆掉上次的包裝
    end
    MSP_DamnPartCommandGuard = { original = original, wrapper = wrapper, rejected = state.rejected, occupied = state.occupied,
        configs = state.configs, swaps = state.swaps, rate = state.rate, seen = state.seen, MARK = MARK, NEAR = NEAR,
        RATE_MS = RATE_MS, RATE_MAX = RATE_MAX, GRACE_MS = GRACE_MS }
    if wrapper[INSTALL] or wrapper[ANIM] then print(PREFIX .. " part command guard installed") end
end

Events.OnInitGlobalModData.Add(install)
