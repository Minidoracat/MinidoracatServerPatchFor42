-- 離線測試：damnlib 給物品指令來源檢查（MSP_DamnItemCommandGuard）。載入「未修改的」上游（本機 Steam 訂閱副本）
--   damnlib <不高於 42.23 的最大版本目錄>/media/lua/ 的 shared/DAMN_Shared.lua、server/DAMN_Server.lua、
--   server/Commands/DAMN_Items.lua、server/Crafting/DAMN_damnCraft.lua。
-- 假引擎：OnClientCommand 由測試直接觸發（MP 伺服器 GameServer.java:2335）；單機的 sendLibCommand 照 sendClientCommand →
-- SinglePlayerServer 在本機觸發 OnClientCommand（LuaManager.java:8872-8885、SinglePlayerServer.java:197）；
-- instanceItem／sendAddItemToContainer／Calendar 與 DAMN 的寫檔、log 換成假的。
-- 另掃 workshop 各 MOD 現行版本目錄（U.pick 選的版本目錄＋common），確認提到這個方法的 Lua 只有已知的伺服器端呼叫者。
--   lua scripts/test_damn_item_command_guard.lua             行為與邊界
--   lua scripts/test_damn_item_command_guard.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local ROOT = "D:/SteamLibrary/steamapps/workshop/content/108600/3171167894/mods/damnlib/"
local MEDIA = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/damnlib/"
local PATCH = MEDIA .. "MSP_DamnItemCommandGuard.lua"
local NAME = "addItemsToPlayerInventory"

local VERSION = U.pick(ROOT)
local LUA = ROOT .. VERSION .. "/media/lua/"
local UPSTREAM = { "shared/DAMN_Shared.lua", "server/DAMN_Server.lua", "server/Commands/DAMN_Items.lua",
    "server/Crafting/DAMN_damnCraft.lua" }
local SRC = {}
for _, f in ipairs(UPSTREAM) do SRC[f] = U.readFile(LUA .. f) end
-- 69mini（Workshop 2937786633）選中版本 server/69mini_server.lua 的製作回呼，照原文在假環境裡定義，驗證經過 guard 仍給產物
local MINI_ROOT = "D:/SteamLibrary/steamapps/workshop/content/108600/2937786633/mods/69mini/"
local okMiniSrc, miniSrc = pcall(function()
    return U.readFile(MINI_ROOT .. U.pick(MINI_ROOT) .. "/media/lua/server/69mini_server.lua")
end)
local MINI_FN = okMiniSrc and miniSrc:match("function MINI69%.OnCreate%.IllTakeThatBoxAlso%(.-\nend") or nil

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, active, side, spPlayer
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
local function fire(name, ...) for _, fn in ipairs(handlers[name] or {}) do fn(...) end end
local function count(name) return #(handlers[name] or {}) end

-- side：sp＝單機（兩個都 false）、server＝專用服、client＝MP 客戶端
function isClient() return side == "client" end
function isServer() return side == "server" end
function getDebug() return false end
function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
function getVehicleById() return nil end
function getPlayer() return spPlayer end
function ZombRandBetween(low) return low end
Calendar = { getInstance = function() return { getTime = function() return "t" end, getTimeInMillis = function() return 0 end } end }
function instanceItem(fullType)
    local it = { fullType = fullType, modData = {} }
    function it:getModData() return self.modData end
    function it:setCondition(c) self.cond = c end
    function it:setName(n) self.name = n end
    return it
end
local sent
function sendAddItemToContainer() sent = sent + 1 end

local function newPlayer(name)
    local inv = { items = {} }
    function inv:AddItem(item) self.items[#self.items + 1] = item end
    return { inv = inv, getUsername = function() return name end, getInventory = function() return inv end }
end
local function itemCount(p) return #p.inv.items end
local function clientCommand(p)
    fire("OnClientCommand", "that_damn_lib", NAME, p, { items = { itemId = "Test.Item" }, source = "test" })
end
-- 伺服器的製作回呼：上游 DAMN_damnCraft.lua 的 MakeRubberStrips 經 DAMN:addItemsToPlayerInventory 給產物
local function craftStrips(p)
    local tire = { getCondition = function() return 50 end }
    local data = { getAllConsumedItems = function() return { get = function() return tire end } end }
    return pcall(DAMN.OnCreate.MakeRubberStrips, data, p)
end

local MUTATION
local function loadPatch()
    local source = U.readFile(PATCH)
    if MUTATION then
        local from, to = MUTATION[1], MUTATION[2]
        local s, e = source:find(from, 1, true)
        assert(s, "突變找不到原文：" .. from)
        source = source:sub(1, s - 1) .. to .. source:sub(e + 1)
    end
    assert(load(source, "@" .. PATCH))()
end
local function loadUpstreamFile(f) assert(load(SRC[f], "@" .. LUA .. f))() end

-- opts.patch：nil＝不載入補丁；"after"＝上游先載入（正式服：damnlib 在 Mods= 前面）；"before"＝補丁先載入
-- opts.upstream＝"none"：連 DAMN 表都沒有；opts.remove＝"handler"／"shared"：上游少了那個函式
local up
local function reset(opts)
    opts = opts or {}
    handlers, printed, sent = {}, {}, 0
    active = opts.mods or { damnlib = true, MinidoracatServerPatchFor42 = true }
    side = opts.side or "server"
    spPlayer = newPlayer("sp")
    DAMN, MSP_DamnItemCommandGuard = nil, nil
    up = {}
    local function upstream()
        if opts.upstream == "none" then return end
        -- DAMN_Helpers.lua 的寫檔與 log、client/DAMN_Client.lua 的 sendLibCommand 換成假的（每個上游檔都是 DAMN = DAMN or {}）
        DAMN = {
            appendLineToFile = function() end, log = function() end, pruneLog = function() end, logArray = function() end,
            sendLibCommand = function(_, method, args)
                assert(side == "sp", "只有單機會走到 sendLibCommand")
                fire("OnClientCommand", "that_damn_lib", method, getPlayer(), args)
            end,
        }
        for _, f in ipairs(UPSTREAM) do loadUpstreamFile(f) end
        if opts.remove == "handler" then DAMN.ServerHandlers[NAME] = nil end
        if opts.remove == "shared" then DAMN[NAME] = nil end
        up.handler, up.shared = DAMN.ServerHandlers[NAME], DAMN[NAME]
    end
    if opts.patch == "before" then loadPatch(); upstream()
    elseif opts.patch == "after" then upstream(); loadPatch()
    else upstream() end
    fire("OnInitGlobalModData", true)
end
local function guarded()
    local g = MSP_DamnItemCommandGuard
    return g ~= nil and DAMN.ServerHandlers[NAME] == g.wrapper and DAMN[NAME] == g.sharedWrapper
        and g.original == up.handler and g.sharedOriginal == up.shared and type(up.handler) == "function"
        and type(up.shared) == "function"
end
local function untouched() return DAMN.ServerHandlers[NAME] == up.handler and DAMN[NAME] == up.shared end

local function suite()
    -- 1. 前提（失敗＝上游改了，照 upstream.json damnlib 的 recheck 重核）
    reset()
    local p = newPlayer("alice")
    clientCommand(p)
    check("前提：上游分派仍會把 that_damn_lib 指令交給處理器", itemCount(p) == 1 and sent == 1)
    local ok = craftStrips(p)
    check("前提：上游製作回呼仍經 DAMN:addItemsToPlayerInventory 給產物",
        ok and itemCount(p) == 4 and p.inv.items[4].fullType == "damnCraft.RubberStrip")
    reset({ side = "sp" })
    ok = craftStrips(nil)
    check("前提：單機製作仍走 sendLibCommand → 本機 OnClientCommand", ok and itemCount(spPlayer) == 3)

    -- 2. 兩種載入順序：客戶端來源擋下、製作照常
    for _, order in ipairs({ "after", "before" }) do
        reset({ patch = order })
        check(order .. "：OnInitGlobalModData 時包上兩邊、印一行 installed", guarded() and #printed == 1
            and printedMatching("[MinidoracatServerPatchFor42][damnlib] item command guard installed") == 1)
        p = newPlayer("alice")
        clientCommand(p)
        check(order .. "：客戶端來源不給物品、不送封包、印一行帶玩家名與次數", itemCount(p) == 0 and sent == 0
            and #printed == 2 and printedMatching("alice (1 total)") == 1)
        ok = craftStrips(p)
        check(order .. "：同一伺服器的製作回呼照常給產物", ok and itemCount(p) == 3 and sent == 3)
        clientCommand(p)
        check(order .. "：製作之後客戶端來源仍擋下", itemCount(p) == 3)
    end

    -- 3. log 節流：每個玩家第 1、10、100、1000…次
    reset({ patch = "after" })
    p = newPlayer("alice")
    local lines = {}
    for i = 1, 1000 do
        clientCommand(p)
        lines[i] = #printed - 1
    end
    local function at(...)
        local want = { ... }
        for k = 1, #want, 2 do if lines[want[k]] ~= want[k + 1] then return false end end
        return true
    end
    check("節流：第 1、9、10、99、100、101、999、1000 次後 log 為 1、1、2、2、3、3、3、4 行",
        at(1, 1, 9, 1, 10, 2, 99, 2, 100, 3, 101, 3, 999, 3, 1000, 4) and printedMatching("alice (1000 total)") == 1
        and itemCount(p) == 0)
    check("節流：累計次數記在全域表", MSP_DamnItemCommandGuard.rejected.alice == 1000)
    local bob = newPlayer("bob")
    clientCommand(bob)
    check("節流：各玩家分開算，別人第 1 次也印", #printed == 6 and printedMatching("bob (1 total)") == 1)

    -- 4. 製作回呼丟錯：計數一定歸零、錯誤照丟
    reset({ patch = "after" })
    ok = craftStrips(nil)
    check("製作回呼丟錯時照丟", not ok)
    p = newPlayer("alice")
    clientCommand(p)
    check("丟錯之後客戶端來源仍擋下", itemCount(p) == 0 and printedMatching("alice (1 total)") == 1)
    ok = craftStrips(p)
    check("丟錯之後製作照常", ok and itemCount(p) == 3)
    -- Kahlua：pcall 失敗多回一個堆疊字串，error 的第二個參數是堆疊（KahluaThread.java:1456-1463、BaseLib.java:248-256）
    local rawPcall, rawError, gotTrace = pcall, error, nil
    pcall = function(f, ...)
        local r = table.pack(rawPcall(f, ...))
        if r[1] then return table.unpack(r, 1, r.n) end
        return false, r[2], "kahlua stack"
    end
    error = function(msg, trace) gotTrace = trace; rawError(msg, 0) end
    local _, okK = rawPcall(craftStrips, nil)
    pcall, error = rawPcall, rawError
    check("Kahlua 的 pcall 有堆疊時，照丟的錯誤帶回同一份堆疊", okK == false and gotTrace == "kahlua stack")

    -- 5. 安裝條件
    reset({ patch = "after", side = "sp", mods = { ["\\damnlib"] = true } })
    ok = craftStrips(nil)
    check("單機：不註冊事件、不包、不印 log，單機製作照常", count("OnInitGlobalModData") == 0
        and MSP_DamnItemCommandGuard == nil and untouched() and #printed == 0 and ok and itemCount(spPlayer) == 3)
    reset({ patch = "after", side = "client" })
    check("MP 客戶端：不註冊事件、不包、不印 log", count("OnInitGlobalModData") == 0 and MSP_DamnItemCommandGuard == nil
        and untouched() and #printed == 0)
    reset({ patch = "after", mods = { ["\\damnlib"] = true } })
    check("專用服、mod id 寫成 \\damnlib：照樣包上", guarded())
    reset({ patch = "after", mods = { MinidoracatServerPatchFor42 = true } })
    check("damnlib 沒啟用：不註冊事件、不包、不印 log", count("OnInitGlobalModData") == 0
        and MSP_DamnItemCommandGuard == nil and untouched() and #printed == 0)
    reset({ patch = "after", upstream = "none" })
    check("damnlib 啟用但沒有 DAMN 表：印一行 NOT installed、不報錯", MSP_DamnItemCommandGuard == nil and #printed == 1
        and printedMatching("item command guard NOT installed: DAMN.ServerHandlers." .. NAME
            .. " missing; re-check upstream.json recheck notes") == 1)
    reset({ patch = "after", remove = "handler" })
    check("上游缺處理器：印一行 NOT installed、什麼都不包", MSP_DamnItemCommandGuard == nil and untouched()
        and #printed == 1 and printedMatching("NOT installed: DAMN.ServerHandlers." .. NAME .. " missing") == 1)
    reset({ patch = "after", remove = "shared" })
    p = newPlayer("alice")
    clientCommand(p)
    check("上游缺 DAMN." .. NAME .. "：處理器照包、客戶端來源不新增物品、印說明與 installed 各一行",
        MSP_DamnItemCommandGuard ~= nil and DAMN.ServerHandlers[NAME] == MSP_DamnItemCommandGuard.wrapper
        and MSP_DamnItemCommandGuard.original == up.handler and MSP_DamnItemCommandGuard.sharedOriginal == nil
        and DAMN[NAME] == nil and itemCount(p) == 0 and sent == 0
        and printedMatching("[MinidoracatServerPatchFor42][damnlib] item command guard: DAMN." .. NAME
            .. " missing; all item requests rejected") == 1
        and printedMatching("item command guard installed") == 1 and printedMatching("NOT installed") == 0)
    local count1 = #printed
    fire("OnInitGlobalModData", true)
    check("上游缺 DAMN." .. NAME .. " 時再觸發：不重包、不再印", #printed == count1
        and MSP_DamnItemCommandGuard ~= nil and DAMN.ServerHandlers[NAME] == MSP_DamnItemCommandGuard.wrapper)
    -- 石膏模退回原零件、取出新零件（上游 0.9906b 起取出新零件也帶玩家）：都是伺服器自己的製作回呼，guard 要放行
    for _, fn in ipairs({ "RemoveOldPartFromMold", "RemoveNewPartFromMold" }) do
        reset({ patch = "after" })
        p = newPlayer("alice")
        local mold = { getModData = function() return { damnOriginalItemType = "Test.Part", damnOriginalDisplayName = "Part", damnOriginalItemCond = 50 } end }
        local result = { getModData = function() return {} end, setName = function() end, syncItemFields = function() end }
        local function one(it) return function() return { get = function() return it end } end end
        ok = pcall(DAMN.OnCreate[fn], { getAllConsumedItems = one(mold), getAllCreatedItems = one(result) }, p)
        check("石膏模 " .. fn .. " 經 guard 仍給零件、沒有 rejected 行",
            ok and itemCount(p) == 1 and p.inv.items[1].fullType == "Test.Part" and printedMatching("rejected") == 0)
    end

    -- 6. 再觸發不重包；上游只 reload 一個檔時重包、不包到自己的包裝
    reset({ patch = "after" })
    loadPatch()
    fire("OnInitGlobalModData", true)
    p = newPlayer("alice")
    clientCommand(p)
    ok = craftStrips(p)
    check("再觸發：不重包、只印一行 installed、擋下與製作照常", guarded() and printedMatching("installed") == 1
        and itemCount(p) == 3 and ok)
    reset({ patch = "after" })
    loadUpstreamFile("server/Commands/DAMN_Items.lua")
    up.handler = DAMN.ServerHandlers[NAME]
    fire("OnInitGlobalModData", true)
    p = newPlayer("alice")
    clientCommand(p)
    ok = craftStrips(p)
    check("上游 reload DAMN_Items.lua 後再觸發：處理器包新的、DAMN 方法仍是上游原函式、擋下與製作照常",
        guarded() and printedMatching("item command guard installed") == 2 and itemCount(p) == 3 and ok)

    -- 7. 69mini 的製作回呼經 guard 仍給產物（行為驗證；全目錄掃描另外找新增的呼叫檔）
    reset({ patch = "after" })
    local miniOk = false
    if MINI_FN then
        MINI69 = { OnCreate = {} }
        local chunk = load(MINI_FN, "@69mini_server.lua")
        if chunk and pcall(chunk) and type(MINI69.OnCreate.IllTakeThatBoxAlso) == "function" then
            p = newPlayer("carol")
            local okCall = pcall(MINI69.OnCreate.IllTakeThatBoxAlso, {}, p)
            miniOk = okCall and guarded() and itemCount(p) == 1 and p.inv.items[1].fullType == "Base.69miniTeaCrate"
                and printedMatching("rejected") == 0
        end
        MINI69 = nil
    end
    check("69mini 製作回呼 IllTakeThatBoxAlso 經 guard 仍給產物、沒有 rejected 行"
        .. (MINI_FN and "" or "（取不到函式，照 upstream.json 69mini 的 recheck 重核）"), miniOk)
end

-- 前提：workshop 各 MOD 現行版本目錄（U.pick 選的版本目錄＋common；遊戲只從這兩處載入，ZomboidFileSystem.java:463-479）
-- 裡提到這個方法的 Lua，只有 damnlib 上游與 69mini 的伺服器檔。多出來的檔要人工核對：在 client/、shared/ 呼叫就可能被誤擋。
-- 只跑一次（約 1～2 秒），不放進 suite，突變不重掃。
local WORKSHOP = "D:/SteamLibrary/steamapps/workshop/content/108600/"
-- 列舉失敗（權限、壞連結）就印出路徑並以非零結束，測試把非零與非路徑行都當失敗，不會少掃還顯示綠燈。
local SCANNER = [[
import os, sys
root = sys.argv[1]
def fail(e):
    print("SCAN ERROR: %s: %s" % (e.filename, e))
    sys.exit(2)
for top, _, files in os.walk(root, onerror=fail, followlinks=True):
    for name in files:
        if name.lower().endswith(".lua"):
            p = os.path.join(top, name)
            with open(p, "rb") as h:
                if b"addItemsToPlayerInventory" in h.read():
                    print(os.path.relpath(p, root).replace(os.sep, "/"))
]]
local function scanCallers()
    local tmp = os.getenv("TEMP") .. "\\msp_damn_item_scan.py"
    local fh = assert(io.open(tmp, "wb"))
    fh:write(SCANNER)
    fh:close()
    local listing = io.popen('python "' .. tmp .. '" "' .. WORKSHOP .. '" 2>&1')
    local found, picked, errors = {}, {}, {}
    for line in listing:lines() do
        local wid, mod, vdir = line:match("^(%d+)/mods/([^/]+)/([^/]+)/media/lua/.+$")
        -- 本 MOD 的訂閱版（3794834559）裡補丁檔本身含這個名字，不是呼叫者
        if wid and wid ~= "3794834559" then
            local modRoot = WORKSHOP .. wid .. "/mods/" .. mod .. "/"
            picked[modRoot] = picked[modRoot] or U.pick(modRoot)
            if vdir:lower() == "common" or vdir == picked[modRoot] then found[line:lower()] = line end
        elseif not line:match("^%d+/") then
            errors[#errors + 1] = line
        end
    end
    local ok = listing:close()
    os.remove(tmp)
    if not ok or #errors > 0 then error("掃 workshop 失敗：\n" .. table.concat(errors, "\n"), 0) end
    return found
end
local function callerScan()
    local expected = {}
    for _, f in ipairs(UPSTREAM) do
        if SRC[f]:find(NAME, 1, true) then expected[("3171167894/mods/damnlib/" .. VERSION .. "/media/lua/" .. f):lower()] = true end
    end
    local okMini, miniVersion = pcall(U.pick, WORKSHOP .. "2937786633/mods/69mini/")
    if okMini then expected[("2937786633/mods/69mini/" .. miniVersion .. "/media/lua/server/69mini_server.lua"):lower()] = true end
    local found, extra, missing = scanCallers(), {}, {}
    for key, path in pairs(found) do if not expected[key] then extra[#extra + 1] = path end end
    for key in pairs(expected) do if not found[key] then missing[#missing + 1] = key end end
    table.sort(extra)
    table.sort(missing)
    check("前提：workshop 現行版本目錄裡提到 " .. NAME .. " 的 Lua 只有 damnlib 上游與 69mini server/69mini_server.lua",
        okMini and #extra == 0 and #missing == 0)
    for _, path in ipairs(extra) do rawPrint("        多出來（人工核對呼叫端在哪一側）：" .. path) end
    for _, path in ipairs(missing) do rawPrint("        少了（上游改了，照 recheck 重核）：" .. path) end
end

rawPrint("== damnlib 給物品指令來源檢查（上游 " .. VERSION .. "）")
callerScan()
suite()

if arg and arg[1] == "--mutants" then
    local mutants = {
        { "不檢查 depth", "if depth > 0 then return original", "if true then return original" },
        { "depth 判斷永遠拒絕", "if depth > 0 then return original", "if false then return original" },
        { "depth 沒還原（錯誤路徑）", "local ok, err, trace = pcall(sharedOriginal, self, ...)\n            depth = depth - 1\n",
            "sharedOriginal(self, ...)\n            depth = depth - 1\n            local ok, err, trace = true\n" },
        { "吞掉製作回呼的錯誤", "                if trace then error(err, trace) else error(err, 0) end\n", "" },
        { "錯誤堆疊不傳回", "if trace then error(err, trace) else error(err, 0) end", "error(err, 0)" },
        { "單機也裝", "if not isServer() then return end", "if isClient() then return end" },
        { "只包處理器", "        DAMN[NAME] = sharedWrapper\n", "" },
        { "只包 DAMN 方法", "    handlers[NAME] = wrapper\n", "" },
        { "log 不節流", "if isPowerOfTen(n) then", "if true then" },
        { "log 改回每 100 次", "if isPowerOfTen(n) then", "if n == 1 or n % 100 == 0 then" },
        { "次數不分玩家", "rejected[name] or 0) + 1\n        rejected[name] = n", "rejected.all or 0) + 1\n        rejected.all = n" },
        { "共用方法不在就整個不裝", "    -- 只有一邊被上游 reload 換掉時", "    if not shared then return end\n    -- 只有一邊被上游 reload 換掉時" },
        { "處理器不在仍裝", "            .. \" missing; re-check upstream.json recheck notes\")\n        return\n",
            "            .. \" missing; re-check upstream.json recheck notes\")\n" },
        { "不擋重包", "    if prev.wrapper ~= nil and handler == prev.wrapper and shared == prev.sharedWrapper then return end\n", "" },
        { "reload 後包到自己的包裝",
            "    if shared ~= nil and shared == prev.sharedWrapper then sharedOriginal = prev.sharedOriginal end\n", "" },
        { "載入時就裝", "Events.OnInitGlobalModData.Add(install)", "install()" },
        { "不檢查上游啟用", 'if not (mods:contains("damnlib") or mods:contains("\\\\damnlib")) then return end', "" },
        { "不認 \\damnlib", ' or mods:contains("\\\\damnlib")', "" },
    }
    rawPrint("== 突變")
    local survived = 0
    for _, m in ipairs(mutants) do
        MUTATION = { m[2], m[3] }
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
