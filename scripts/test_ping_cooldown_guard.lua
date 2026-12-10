-- 離線測試：Ping Items! Friends! 標記冷卻改成「送出就記」（MSP_PingCooldownGuard，伺服器）。
-- 載入「未修改的」上游 PingItemsFriends/common/media/lua/{shared/WorldPing/WorldPing_Shared.lua, shared/WorldPing/SandboxOptions.lua,
-- server/WorldPing_Server.lua} 與 PingItemsFriendsDefaultWheel 的輪盤，用上游自己的 OnClientCommand 處理請求，補丁排在它後面
-- （同遊戲：上游載入時註冊，補丁在 OnInitGlobalModData 註冊；每個 callback 各自 pcall，Event.java:52-64）。
-- 正當的請求序列和上游原樣逐步比對（送出的序號、冷卻時間、輪盤計數）；其餘只斷言補丁自己的行為。
-- 假引擎只有時間、沙盒、getCell（格子一律 nil）、getOnlinePlayers（nil，不廣播）；
-- 找物品換成計數的假函式（測的是冷卻，不是上游的物品比對）。
--   lua scripts/test_ping_cooldown_guard.lua             行為與邊界
--   lua scripts/test_ping_cooldown_guard.lua --mutants   另對補丁植入錯誤，確認測試抓得到
-- 上游路徑：PZ_WORKSHOP_DIR（預設 D:/SteamLibrary/steamapps/workshop/content/108600）下的 3776262249。

local U = dofile("scripts/lib_upstream_version.lua")
local WS = (os.getenv("PZ_WORKSHOP_DIR") or "D:/SteamLibrary/steamapps/workshop/content/108600"):gsub("\\", "/")
local ROOT = WS .. "/3776262249/mods/"
local LUA = ROOT .. "PingItemsFriends/common/media/lua/"
local WHEEL = ROOT .. "PingItemsFriendsDefaultWheel/common/media/lua/shared/WorldPing_DefaultWheel.lua"
local SERVER = LUA .. "server/WorldPing_Server.lua"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/PingItemsFriends/MSP_PingCooldownGuard.lua"
local PATCH_SRC = U.readFile(PATCH)
local UP_SRC = U.readFile(SERVER):gsub("\r\n", "\n")

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, active, side, now, scans, cooldownOption, tick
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
-- 引擎每個 callback 各自保護呼叫（Event.java:52-64）：一個丟錯，後面的照跑
local errors
local function fire(name, ...)
    for _, fn in ipairs(handlers[name] or {}) do
        local ok, err = pcall(fn, ...)
        if not ok then errors[#errors + 1] = tostring(err) end
    end
end
local function count(name) return #(handlers[name] or {}) end
function isClient() return side == "client" end
function isServer() return side == "server" end
function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
-- tick：每讀一次時間往後走幾毫秒（預設 0）
function getTimestampMs()
    local t = now
    now = now + tick
    return t
end
function getCell() return { getGridSquare = function() return nil end } end
function getOnlinePlayers() return nil end
function sendServerCommand() end
function getText(key) return key end
function getTextOrNull() return nil end
local loaded
function require(name)
    if loaded[name] then return end
    loaded[name] = true
    dofile(LUA .. "shared/" .. name .. ".lua")
end

local function newPlayer(id, name)
    return { getOnlineID = function() return id end, getUsername = function() return name end,
        getDisplayName = function() return name end, getX = function() return 100.5 end, getY = function() return 200.5 end,
        getZ = function() return 0 end, getInventory = function() return {} end }
end

-- withPatch：補丁要不要載入；opts.cooldown：沙盒 PingCooldown（1–4）；opts.src：植入錯誤後的補丁原始碼
local function boot(withPatch, opts)
    opts = opts or {}
    handlers, printed, errors, loaded = {}, {}, {}, {}
    active = { PingItemsFriends = true, PingItemsFriendsDefaultWheel = true }
    if opts.active then active = opts.active end
    side = opts.side or "server"
    now = 10000000
    tick = 0
    scans = 0
    WorldPing = nil
    MSP_PingCooldownGuard = nil
    SandboxVars = { WorldPingSystem = { PingCooldown = opts.cooldown or 2 } }
    require "WorldPing/WorldPing_Shared"
    require "WorldPing/SandboxOptions"
    dofile(WHEEL)
    dofile(SERVER)
    -- 找物品：itemId 42 找得到，其他都找不到；每次呼叫算一次掃描
    local item = { fake = true }
    WorldPing.findItemInContainer = function(_, itemId)
        scans = scans + 1
        if itemId == 42 then return item, {} end
        return nil
    end
    WorldPing.countMatchingItems = function() return 1 end
    WorldPing.formatItemDetail = function() return "item" end
    if opts.breakShape then WorldPing.Server.sequence = nil end
    if opts.breakSettings then WorldPing.Settings.read = function() return {} end end
    printed = {} -- 上游載入時自己印的（輪盤登記）不算
    if withPatch then
        local chunk = assert(load(opts.src or PATCH_SRC, "=" .. PATCH))
        chunk()
        fire("OnInitGlobalModData")
    end
end

local A = newPlayer(3, "alice")
local function req(player, args)
    args.v = WorldPing.PROTOCOL_VERSION
    fire("OnClientCommand", WorldPing.NET_MODULE, WorldPing.COMMAND_REQUEST, player, args)
end
local function world(player, extra)
    local a = { requestKind = WorldPing.REQUEST_WORLD, x = 101, y = 201, z = 0, anchorX = 101.5, anchorY = 201.5 }
    for k, v in pairs(extra or {}) do a[k] = v end
    req(player, a)
end
local function item(player, id, extra)
    local a = { requestKind = WorldPing.REQUEST_ITEM, sourceKind = WorldPing.ITEM_SOURCE_PLAYER, itemId = id }
    for k, v in pairs(extra or {}) do a[k] = v end
    req(player, a)
end

-- 一串 {時間差, 動作} 跑完，每步記下送出的序號、冷卻、輪盤狀態
local function trace(withPatch, steps, opts)
    boot(withPatch, opts)
    local out = {}
    for i, s in ipairs(steps) do
        now = now + s[1]
        s[2]()
        local st = WorldPing.Server.manualBurstByPlayer["id:3"]
        out[i] = table.concat({ WorldPing.Server.sequence, tostring(WorldPing.Server.lastPingByPlayer["id:3"]),
            st and (st.count .. "/" .. st.lastAt .. "/" .. st.blockedUntil) or "-", scans }, " ")
    end
    return out
end
local function same(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do if a[i] ~= b[i] then return false end end
    return true
end

local function run()
    -- 先決條件：上游的常數、冷卻鍵與輪盤計數和補丁照抄的一致
    local function body(src, name)
        local s = src:match("local function " .. name .. "%(.-\nend\n")
        return s and (s:gsub("%s+", " ")) or nil
    end
    for _, c in ipairs({ "MANUAL_PING_STREAK_LIMIT = 5", "MANUAL_PING_STREAK_RESET_MS = 3000", "MANUAL_PING_LOCKOUT_MS = 5000" }) do
        check("上游輪盤常數 " .. c, UP_SRC:find("local " .. c, 1, true) ~= nil)
    end
    local patchSrc = (MSP_TEST_SRC or PATCH_SRC):gsub("\r\n", "\n")
    check("補丁的 playerKey 和上游逐字相同（空白不計）", body(UP_SRC, "playerKey") ~= nil and body(UP_SRC, "playerKey") == body(patchSrc, "playerKey"))
    check("上游 :710-712 的冷卻與輪盤計數寫法和核對時相同",
        UP_SRC:find("noteManualBurstSent(key, now)\n    else\n        WorldPing.Server.lastPingByPlayer[key] = now\n    end\n\n    broadcastAcceptedPing", 1, true) ~= nil)
    local function nowCalls(src) local _, n = src:gsub("WorldPing%.nowMs%(%)", ""); local _, d = src:gsub("function WorldPing%.nowMs%(%)", ""); return n - d end
    -- 掃這個 Workshop 項目底下所有 shared／server 的 .lua（伺服器會載入的），不寫死檔名：上游新增檔也數得到
    local p = assert(io.popen('dir /b /s "' .. ROOT:gsub("/", "\\") .. '*.lua"'))
    local total, files = 0, 0
    for path in p:lines() do
        if path:find("\\media\\lua\\shared\\", 1, true) or path:find("\\media\\lua\\server\\", 1, true) then
            files = files + 1
            total = total + nowCalls(U.readFile(path))
        end
    end
    p:close()
    check("伺服器會載入的上游檔（" .. files .. " 個）只有一處讀 WorldPing.nowMs（伺服器檔 :647）", files >= 5 and total == 1
        and nowCalls(UP_SRC) == 1)
    local opts = { src = MSP_TEST_SRC }

    -- 正當的請求序列：補丁和上游原樣每一步都相同
    local legit = {
        { 0, function() world(A) end },
        { 500, function() world(A) end }, -- 冷卻中，上游擋下
        { 500, function() world(A) end },
        { 1500, function() item(A, 42) end },
        { 200, function() item(A, 42) end }, -- 冷卻中
        { 1000, function() world(A, { baitPing = true }) end },
        { 5000, function() world(A, { manualPingType = WorldPing.TYPE_ON_MY_WAY }) end },
        { 100, function() world(A, { manualPingType = WorldPing.TYPE_ON_MY_WAY }) end },
        { 100, function() item(A, 42, { manualPingType = WorldPing.TYPE_ON_MY_WAY }) end },
        { 100, function() world(A, { manualPingType = WorldPing.TYPE_ON_MY_WAY }) end },
        { 100, function() world(A, { manualPingType = WorldPing.TYPE_ON_MY_WAY }) end }, -- 第 5 次：鎖定
        { 100, function() world(A, { manualPingType = WorldPing.TYPE_ON_MY_WAY }) end }, -- 鎖定中
        { 5000, function() world(A, { manualPingType = WorldPing.TYPE_ON_MY_WAY }) end },
    }
    local up, pa = trace(false, legit, opts), trace(true, legit, opts)
    check("正當的請求序列：送出、冷卻、輪盤計數和上游每步相同", same(up, pa))
    check("正當的請求序列：補丁有裝上、沒有丟錯", count("OnClientCommand") == 2 and #errors == 0
        and printedMatching("cooldown guard installed") == 1)
    check("正當的請求序列：上游確實送出 10 次（測試本身有效）", tonumber(up[#up]:match("^(%d+)")) == 10)

    -- 找不到的物品：送出就記冷卻
    trace(true, {
        { 0, function() item(A, 7) end },
    }, opts)
    check("找不到的物品：第一次照上游掃描、沒有送出", scans == 1 and WorldPing.Server.sequence == 0)
    check("找不到的物品：補丁記下冷卻", WorldPing.Server.lastPingByPlayer["id:3"] == now)
    now = now + 100
    item(A, 7)
    check("冷卻內再送：不再掃描", scans == 1)
    now = now + 400
    item(A, 42)
    check("冷卻內送找得到的物品：一樣擋下（冷卻從上一則請求算）", scans == 1 and WorldPing.Server.sequence == 0)
    check("被冷卻擋下的請求不延長冷卻", WorldPing.Server.lastPingByPlayer["id:3"] == now - 500)
    now = now + 500
    item(A, 42)
    check("冷卻過了：照常送出", scans == 2 and WorldPing.Server.sequence == 1 and WorldPing.Server.lastPingByPlayer["id:3"] == now)
    now = now + 1000
    world(A, { x = 999999999 })
    check("座標不合格的請求也記冷卻", WorldPing.Server.lastPingByPlayer["id:3"] == now and WorldPing.Server.sequence == 1)

    -- 沒有線上 ID 的玩家：用上游的帳號鍵
    local B = newPlayer(-1, "bob")
    item(B, 7)
    now = now + 100
    item(B, 7)
    check("沒有線上 ID：用 user: 帳號鍵記冷卻，冷卻內不再掃描", scans == 3 and WorldPing.Server.lastPingByPlayer["user:bob"] == now - 100)

    -- 輪盤：沒送出的照上游規則計連按
    trace(true, {
        { 0, function() item(A, 7, { manualPingType = WorldPing.TYPE_ON_MY_WAY }) end },
        { 100, function() item(A, 7, { manualPingType = WorldPing.TYPE_ON_MY_WAY }) end },
        { 100, function() item(A, 7, { manualPingType = WorldPing.TYPE_ON_MY_WAY }) end },
        { 100, function() item(A, 7, { manualPingType = WorldPing.TYPE_ON_MY_WAY }) end },
    }, opts)
    local st = WorldPing.Server.manualBurstByPlayer["id:3"]
    check("輪盤沒送出 4 次：計 4 次、還沒鎖定", st ~= nil and st.count == 4 and st.blockedUntil == 0 and scans == 4)
    now = now + 100
    item(A, 7, { manualPingType = WorldPing.TYPE_ON_MY_WAY })
    check("輪盤沒送出第 5 次：照上游鎖定 5 秒", st.blockedUntil == now + 5000 and scans == 5)
    local lockedAt = now
    now = now + 4000
    item(A, 7, { manualPingType = WorldPing.TYPE_ON_MY_WAY })
    check("鎖定中再送：不掃描、不延長鎖定", scans == 5 and st.blockedUntil == lockedAt + 5000)
    now = lockedAt + 5000
    item(A, 42, { manualPingType = WorldPing.TYPE_ON_MY_WAY })
    check("鎖定過了：照常送出，計 1 次", scans == 6 and WorldPing.Server.sequence == 1 and st.count == 1)
    now = now + 100
    item(A, 42, { manualPingType = WorldPing.TYPE_ON_MY_WAY })
    check("輪盤送出不重複計（上游計過）", st.count == 2 and WorldPing.Server.sequence == 2)
    now = now + 100
    item(A, 7, { manualPingType = WorldPing.TYPE_ON_MY_WAY })
    check("送出之後再沒送出：照樣計", st.count == 3 and WorldPing.Server.sequence == 2)
    check("輪盤路徑不動一般冷卻", WorldPing.Server.lastPingByPlayer["id:3"] == nil)

    -- 輪盤：隔了 3 秒，連按重新計
    local wheel = function() item(A, 7, { manualPingType = WorldPing.TYPE_ON_MY_WAY }) end
    trace(true, { { 0, wheel }, { 100, wheel }, { 100, wheel }, { 100, wheel }, { 3000, wheel } }, opts)
    st = WorldPing.Server.manualBurstByPlayer["id:3"]
    check("輪盤隔 3 秒再按：連按重新計 1、沒有鎖定", st.count == 1 and st.blockedUntil == 0 and scans == 5)

    -- 時間：補丁用上游判斷冷卻時讀的同一個值（每讀一次時鐘走 1 毫秒，模擬兩次讀時間正好跨過期限）
    trace(true, { { 0, function() item(A, 7) end } }, opts)
    local t0 = WorldPing.Server.lastPingByPlayer["id:3"]
    now, tick = t0 + 999, 1
    item(A, 7)
    tick = 0
    check("上游判斷還在冷卻的請求：補丁不當成新的一次", scans == 1 and WorldPing.Server.lastPingByPlayer["id:3"] == t0)
    trace(true, { { 0, wheel }, { 100, wheel }, { 100, wheel }, { 100, wheel }, { 100, wheel } }, opts)
    st = WorldPing.Server.manualBurstByPlayer["id:3"]
    local lockEnd = st.blockedUntil
    now, tick = lockEnd - 1, 1
    wheel()
    tick = 0
    check("上游判斷還在鎖定的輪盤請求：補丁不計", scans == 5 and st.blockedUntil == lockEnd and st.count == 0)

    -- 上游處理途中丟錯：補丁照樣補記（引擎各自保護呼叫）
    boot(true, opts)
    WorldPing.findItemInContainer = function() scans = scans + 1; error("boom") end
    item(A, 7)
    check("上游掃描丟錯：補丁照樣記冷卻", #errors == 1 and scans == 1 and WorldPing.Server.lastPingByPlayer["id:3"] == now)

    -- 沙盒設成沒有冷卻：一般標記照上游不設限
    local noCd = {
        { 0, function() item(A, 7) end },
        { 10, function() item(A, 7) end },
        { 10, function() world(A) end },
        { 10, function() world(A) end },
    }
    local upNoCd = trace(false, noCd, { cooldown = 1, src = MSP_TEST_SRC })
    check("沙盒沒有冷卻：每步和上游相同（補丁不記）", same(upNoCd, trace(true, noCd, { cooldown = 1, src = MSP_TEST_SRC })))
    check("沙盒沒有冷卻：每則都掃描、都送出世界標記", scans == 2 and WorldPing.Server.sequence == 2)

    -- 別的指令與別的模組不碰
    boot(true, opts)
    fire("OnClientCommand", "Other", WorldPing.COMMAND_REQUEST, A, { manualPingType = WorldPing.TYPE_ON_MY_WAY })
    fire("OnClientCommand", WorldPing.NET_MODULE, "Other", A, {})
    fire("OnClientCommand", WorldPing.NET_MODULE, WorldPing.COMMAND_REQUEST, A, "x")
    check("別的模組、指令、參數不是表：補丁不記", next(WorldPing.Server.lastPingByPlayer) == nil
        and next(WorldPing.Server.manualBurstByPlayer) == nil and #errors == 0)

    -- 時間只用一次：上一則請求讀過的時間不會被下一則（在讀時間前就退回的）拿去用
    boot(true, opts)
    world(A)
    local Bob = newPlayer(5, "bob")
    fire("OnClientCommand", WorldPing.NET_MODULE, WorldPing.COMMAND_REQUEST, Bob, { v = -1, requestKind = WorldPing.REQUEST_ITEM, itemId = 7 })
    fire("OnClientCommand", WorldPing.NET_MODULE, WorldPing.COMMAND_REQUEST, Bob, { v = -1, manualPingType = WorldPing.TYPE_ON_MY_WAY })
    check("版本不合、在讀時間前退回的請求：不沿用上一則的時間", WorldPing.Server.sequence == 1
        and WorldPing.Server.lastPingByPlayer["id:5"] == nil and WorldPing.Server.manualBurstByPlayer["id:5"] == nil)
    boot(true, opts)
    WorldPing.nowMs() -- 別的模組的指令處理期間讀了時間
    fire("OnClientCommand", "Other", "x", A, {})
    fire("OnClientCommand", WorldPing.NET_MODULE, WorldPing.COMMAND_REQUEST, Bob, { v = -1, requestKind = WorldPing.REQUEST_ITEM, itemId = 7 })
    check("別的指令期間讀的時間：不帶到下一則在讀時間前退回的請求", WorldPing.Server.lastPingByPlayer["id:5"] == nil and #errors == 0)

    -- 上游改了讀時間的方式（不經 WorldPing.nowMs）：送出時印一次 inactive
    boot(true, opts)
    WorldPing.nowMs = function() return now end
    world(A)
    now = now + 2000
    world(A)
    check("上游送出卻沒經 WorldPing.nowMs 讀時間：印一次 inactive、不記、沒丟錯", WorldPing.Server.sequence == 2
        and printedMatching("cooldown guard inactive") == 1 and #errors == 0)

    -- 安裝條件
    boot(true, { breakShape = true, src = MSP_TEST_SRC })
    check("上游形狀不符：印 NOT installed、不註冊", printedMatching("NOT installed") == 1 and count("OnClientCommand") == 1)
    boot(true, { breakSettings = true, src = MSP_TEST_SRC })
    check("沙盒設定形狀不符：印 NOT installed、不註冊", printedMatching("NOT installed") == 1 and count("OnClientCommand") == 1)
    boot(true, { active = {}, src = MSP_TEST_SRC })
    check("上游缺席：不註冊事件、不印 log", count("OnInitGlobalModData") == 0 and count("OnClientCommand") == 1 and #printed == 0)
    boot(true, { side = "client", src = MSP_TEST_SRC })
    check("不是伺服器：不註冊事件、不印 log", count("OnInitGlobalModData") == 0 and #printed == 0)
    boot(true, { active = { ["\\PingItemsFriends"] = true }, src = MSP_TEST_SRC })
    check("mod id 帶反斜線也認得", count("OnClientCommand") == 2)
    fire("OnInitGlobalModData")
    check("OnInitGlobalModData 再觸發：不重複註冊", count("OnClientCommand") == 2)
end

run()
rawPrint(string.format("%d passed, %d failed", pass, fail))
local baseFail = fail

if arg[1] == "--mutants" then
    local src = PATCH_SRC:gsub("\r\n", "\n")
    local mutants = {
        { "先看指令才取走時間", "        local now = stamp\n        stamp = nil\n        if module ~= WP.NET_MODULE or command ~= WP.COMMAND_REQUEST or player == nil or type(args) ~= \"table\" then return end\n",
            "        if module ~= WP.NET_MODULE or command ~= WP.COMMAND_REQUEST or player == nil or type(args) ~= \"table\" then return end\n        local now = stamp\n        stamp = nil\n" },
        { "一般路徑被擋也記（延長冷卻）", "if cooldownMs <= 0 or (last ~= nil and now - last < cooldownMs) then return end\n", "" },
        { "沒有冷卻也記", "cooldownMs <= 0 or ", "" },
        { "自己再讀一次時間", "        local now = stamp\n", "        local now = nowMs()\n" },
        { "時間沒清（沿用到下一則）", "        stamp = nil\n", "" },
        { "inactive 每次都印", "if sent and not warned then", "if sent then" },
        { "連按重置時間錯", "MANUAL_PING_STREAK_RESET_MS = 3000", "MANUAL_PING_STREAK_RESET_MS = 4000" },
        { "不驗沙盒設定形狀", "return ok and type(cfg) == \"table\" and type(cfg.pingCooldown) == \"number\"", "return true" },
        { "輪盤送出也再計一次", "            if sent then return end\n", "" },
        { "輪盤鎖定中也計", "if state ~= nil and state.blockedUntil ~= nil and state.blockedUntil > now then return end", "" },
        { "冷卻鍵格式錯", '"id:" .. tostring', '"ID:" .. tostring' },
        { "寫進非數字", "S.lastPingByPlayer[key] = now\n", "S.lastPingByPlayer[key] = tostring(now)\n" },
        { "沒更新上一則的序號", "        seen = S.sequence\n", "" },
        { "輪盤上限錯", "MANUAL_PING_STREAK_LIMIT = 5", "MANUAL_PING_STREAK_LIMIT = 6" },
        { "安裝前不看上游在不在", "if not (mods:contains(\"PingItemsFriends\") or mods:contains(\"\\\\PingItemsFriends\")) then return end", "" },
    }
    local caught = 0
    for _, m in ipairs(mutants) do
        local a, b = src:find(m[2], 1, true)
        assert(a, "突變點不存在：" .. m[1])
        MSP_TEST_SRC = src:sub(1, a - 1) .. m[3] .. src:sub(b + 1)
        pass, fail, quiet = 0, 0, true
        local ok = pcall(run)
        quiet = false
        local got = not ok or fail > 0
        if got then caught = caught + 1 end
        rawPrint((got and "  CAUGHT  " or "  MISSED  ") .. m[1])
    end
    MSP_TEST_SRC = nil
    rawPrint(string.format("mutants: %d/%d caught", caught, #mutants))
    if caught < #mutants then baseFail = baseFail + 1 end
end
os.exit(baseFail == 0 and 0 or 1)
