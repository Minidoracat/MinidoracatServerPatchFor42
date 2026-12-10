--[[
MSP_PingCooldownGuard — Ping Items! Friends! 標記冷卻的伺服器端補記

【上游】Ping Items! Friends!（Workshop 3776262249，mod id PingItemsFriends，核對版本 1.4.15）。upstream.json 有登記，Workshop 更新時 Action 會開 issue。

【缺陷】`common/media/lua/server/WorldPing_Server.lua` 的 handlePingRequest（:602-716）的冷卻與輪盤連按計數在伺服器端涵蓋不足。
細節不寫在公開檔。

【修法】在 OnInitGlobalModData（排在上游載入時註冊的 OnClientCommand 之後，Event.java:52-64 依註冊順序、各自 protectedCall）
另註冊一個 OnClientCommand：上游處理完同一則請求後，照上游的鍵與輪盤規則補記冷卻與連按，時間用上游判斷冷卻時讀的同一個值
（WorldPing.nowMs 包一層記下）。正常標記的結果和上游相同；判斷規則與理由寫在本 repo 不公開的維護文件。
沙盒 PingCooldown 設成沒有冷卻時，一般標記照上游不設限，補丁不記。

【為什麼不改上游】本服不重新發布他人 MOD；補丁只在上游處理完之後補記，不改上游的判斷與送出內容。

【軟依賴】不 require 上游。不是伺服器（單機在客戶端本機處理，不經伺服器）、或 getActivatedMods() 沒有 PingItemsFriends 就直接 return：
不註冊事件、不印 log。上游在場但 WorldPing.Server 的表、Settings.read 回傳的設定或函式形狀不符時印一行 NOT installed；
上游送出了標記卻沒經 WorldPing.nowMs 讀時間（讀時間的方式改了）時印一行 inactive，補丁照常退回、不記。

【上游更新時要重核】scripts/test_ping_cooldown_guard.lua 載入上游原檔，比對冷卻鍵、輪盤常數與上游原文；照 upstream.json 的 recheck。
]]

if not isServer() then return end
local mods = getActivatedMods()
if not (mods:contains("PingItemsFriends") or mods:contains("\\PingItemsFriends")) then return end

local PREFIX = "[MinidoracatServerPatchFor42][PingItemsFriends]"

-- 照抄 WorldPing_Server.lua:26-28（上游 local）；離線測試比對上游原文
local MANUAL_PING_STREAK_LIMIT = 5
local MANUAL_PING_STREAK_RESET_MS = 3000
local MANUAL_PING_LOCKOUT_MS = 5000

-- 照抄 WorldPing_Server.lua:40-52 的 playerKey
local function playerKey(player)
    local onlineId = nil
    pcall(function()
        onlineId = player:getOnlineID()
    end)
    if tonumber(onlineId) and tonumber(onlineId) >= 0 then
        return "id:" .. tostring(math.floor(tonumber(onlineId)))
    end
    return "user:" .. WorldPing.getPlayerUsername(player)
end

-- 照抄 WorldPing_Server.lua:577-600 的 noteManualBurstSent（狀態表照 :544-557 的形狀建）
local function noteManualBurst(S, key, now)
    local state = S.manualBurstByPlayer[key]
    if state == nil then
        state = { count = 0, lastAt = 0, blockedUntil = 0 }
        S.manualBurstByPlayer[key] = state
    end
    if state.blockedUntil ~= nil and state.blockedUntil ~= 0 and now >= state.blockedUntil then
        state.count = 0
        state.lastAt = 0
        state.blockedUntil = 0
    end
    if state.lastAt == nil or now - state.lastAt >= MANUAL_PING_STREAK_RESET_MS then
        state.count = 1
    else
        state.count = (state.count or 0) + 1
    end
    state.lastAt = now
    if state.count >= MANUAL_PING_STREAK_LIMIT then
        state.count = 0
        state.lastAt = 0
        state.blockedUntil = now + MANUAL_PING_LOCKOUT_MS
    end
end

local function shapeOk()
    local WP = WorldPing
    local S = type(WP) == "table" and WP.Server or nil
    if not (type(S) == "table" and type(S.lastPingByPlayer) == "table" and type(S.manualBurstByPlayer) == "table"
        and type(S.sequence) == "number" and type(WP.Settings) == "table" and type(WP.Settings.read) == "function"
        and type(WP.nowMs) == "function" and type(WP.getPlayerUsername) == "function"
        and type(WP.NET_MODULE) == "string" and type(WP.COMMAND_REQUEST) == "string") then
        return false
    end
    local ok, cfg = pcall(WP.Settings.read)
    return ok and type(cfg) == "table" and type(cfg.pingCooldown) == "number"
end

local function install()
    if MSP_PingCooldownGuard ~= nil then return end
    if not shapeOk() then
        print(PREFIX .. " cooldown guard NOT installed: WorldPing shape changed (server tables, settings or functions); re-check upstream.json recheck notes")
        return
    end
    local WP = WorldPing
    local S = WP.Server
    -- sequence 只在送出標記時遞增（WorldPing_Server.lua:690）：和上一則請求處理完時不同＝這一則送出了
    local seen = S.sequence
    -- 伺服器上只有上游 handlePingRequest 讀時間（WorldPing_Server.lua:647）：記下它判斷冷卻用的那個值，補記照同一個時間判斷；
    -- 自己再讀一次的話，兩次正好跨過期限時，剛被擋下的請求會被當成新的一次
    local stamp, warned = nil, false
    local nowMs = WP.nowMs
    WP.nowMs = function()
        stamp = nowMs()
        return stamp
    end

    local function after(module, command, player, args)
        -- 先取走時間再看是哪個指令：別的指令處理期間留下的值不會帶到下一則標記
        local now = stamp
        stamp = nil
        if module ~= WP.NET_MODULE or command ~= WP.COMMAND_REQUEST or player == nil or type(args) ~= "table" then return end
        local sent = S.sequence ~= seen
        seen = S.sequence
        if now == nil then -- 上游在讀時間之前就退回（格式不合）：沒有掃描，不記
            if sent and not warned then -- 送出了卻沒讀到時間：上游讀時間的方式變了，補丁不再作用
                warned = true
                print(PREFIX .. " cooldown guard inactive: upstream sent a ping without reading WorldPing.nowMs; re-check upstream.json recheck notes")
            end
            return
        end
        local key = playerKey(player)
        if args.manualPingType ~= nil then -- 上游的分流條件（:620）
            if sent then return end
            local state = S.manualBurstByPlayer[key]
            if state ~= nil and state.blockedUntil ~= nil and state.blockedUntil > now then return end
            noteManualBurst(S, key, now)
            return
        end
        -- 一般標記：沒有冷卻、或冷卻中（上游剛記過、或這次就是被冷卻擋下）不動，否則記這次（同上游 cooldownAllows :532-542 的條件）
        local last = S.lastPingByPlayer[key]
        local cooldownMs = WP.Settings.read().pingCooldown * 1000
        if cooldownMs <= 0 or (last ~= nil and now - last < cooldownMs) then return end
        S.lastPingByPlayer[key] = now
    end

    Events.OnClientCommand.Add(after)
    MSP_PingCooldownGuard = { after = after, playerKey = playerKey }
    print(PREFIX .. " cooldown guard installed")
end

Events.OnInitGlobalModData.Add(install)
