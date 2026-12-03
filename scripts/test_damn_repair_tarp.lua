-- 離線測試：damnlib 修補防水布補丁（MSP_DamnRepairTarp）。載入「未修改的」上游（本機 Steam 訂閱副本）
--   damnlib <不高於 42.22 的最大版本目錄>/media/lua/server/Crafting/DAMN_damnCraft.lua（DAMN.OnCreate.RepairTarp）
-- 假引擎：Perks 只有 Mechanics（PerkFactory.java:355）、getPerkLevel 對不存在的技能回 0（IsoGameCharacter.java:4793-4796）、
-- ZombRand 記下參數並回下限；craftRecipeData 沒有 getPlayer（CraftRecipeData.java 沒有這個方法），引擎一定傳 character
-- （ISHandcraftAction.lua:237）。每次修補都從 DAMN.OnCreate.RepairTarp 的現值呼叫，同引擎用名字找函式。
--   lua scripts/test_damn_repair_tarp.lua             行為與邊界
--   lua scripts/test_damn_repair_tarp.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local ROOT = "D:/SteamLibrary/steamapps/workshop/content/108600/3171167894/mods/damnlib/"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/damnlib/MSP_DamnRepairTarp.lua"
local GAME_VERSION = 42 * 1000 + 22 -- 42.22.2：載入不高於它的最大版本目錄（ZomboidFileSystem.java:463-479）

local function readFile(path)
    local fh = assert(io.open(path, "rb"))
    local s = fh:read("a")
    fh:close()
    return s
end

-- 跟遊戲一樣把版本目錄名稱換成數字、挑目錄（同 scripts/test_damn_tire_pressure.lua 的 versionKey／pickVersion；
-- ZomboidFileSystem.java:463-479、:569-579）：用 . 切開只看前兩段，第二段最多 999，不是數字當 0；
-- 名稱（檔案也算）照列出的順序看，落在 42.0～遊戲版本、不小於目前最佳的就換成它
local function versionKey(name)
    local function int(s)
        local v = tonumber(s:match("^%s*([+-]?%d+)%s*$") or "")
        return (v and v >= -2147483648 and v <= 2147483647) and v or 0
    end
    if not name:find(".", 1, true) then return int(name) * 1000 end
    local a, b = name:match("^([^.]*)%.([^.]*)")
    return int(a) * 1000 + math.min(int(b), 999)
end
local function pickVersion(names)
    local best, bestKey = "42.0", 42000
    for _, name in ipairs(names) do
        local key = versionKey(name)
        if key >= bestKey and key <= GAME_VERSION then best, bestKey = name, key end
    end
    return best
end
local function listDir(dir)
    local p = assert(io.popen('dir /b "' .. dir:gsub("/", "\\") .. '"'))
    local names = {}
    for name in p:lines() do names[#names + 1] = name end
    assert(p:close(), "列不出目錄：" .. dir)
    return names
end
local VERSION = pickVersion(listDir(ROOT))
local UPSTREAM = ROOT .. VERSION .. "/media/lua/server/Crafting/DAMN_damnCraft.lua"
local UPSTREAM_SRC = readFile(UPSTREAM)

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, active, side, rolls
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
function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
function ZombRand(a, b)
    rolls[#rolls + 1] = { a, b }
    return a
end

local function newTarp(cond, max)
    local t = { cond = cond, max = max or 100, syncs = 0 }
    function t:getCondition() return self.cond end
    function t:getConditionMax() return self.max end
    function t:setCondition(c) self.cond = c end
    function t:syncItemFields() self.syncs = self.syncs + 1 end
    return t
end
local function newPlayer(level)
    return { getPerkLevel = function(_, perk) return perk ~= nil and perk == Perks.Mechanics and level or 0 end }
end
local function newData(tarp)
    return { getFirstInputItemWithFlag = function(_, flag) if flag == "IsDamaged" then return tarp end end }
end

local MUTATION
local function loadPatch()
    local source = readFile(PATCH)
    if MUTATION then
        local from, to = MUTATION[1], MUTATION[2]
        local s, e = source:find(from, 1, true)
        assert(s, "突變找不到原文：" .. from)
        source = source:sub(1, s - 1) .. to .. source:sub(e + 1)
    end
    assert(load(source, "@" .. PATCH))()
end
local function loadUpstream() assert(load(UPSTREAM_SRC, "@" .. UPSTREAM))() end

-- opts.patch：nil＝不載入補丁；"after"＝上游先載入（正式服：damnlib 在 Mods= 前面）；"before"＝補丁先載入（E2E 工具的順序）
-- opts.upstream＝false：上游檔不載入（只有空的 DAMN.OnCreate，模擬上游改名）；"none"：連 DAMN 表都沒有
local function reset(opts)
    opts = opts or {}
    handlers, printed, rolls = {}, {}, {}
    active = opts.mods or { damnlib = true, MinidoracatServerPatchFor42 = true }
    side = opts.side or "server"
    Perks = { Mechanics = { name = "Mechanics" } }
    DAMN, MSP_DamnRepairTarp = nil, nil
    item, skill = opts.item, opts.skill
    local function upstream()
        if opts.upstream == false then DAMN = { OnCreate = {} } elseif opts.upstream ~= "none" then loadUpstream() end
    end
    if opts.patch == "before" then loadPatch(); upstream()
    elseif opts.patch == "after" then upstream(); loadPatch()
    else upstream() end
    fire("OnInitGlobalModData", true)
end
local function repair(tarp, player)
    return pcall(DAMN.OnCreate.RepairTarp, newData(tarp), player)
end

local function suite()
    -- 1. 前提：上游原樣的兩個問題（失敗＝上游可能已修，照 upstream.json damnlib 的 recheck 重核）
    reset()
    local a, b = newTarp(10), newTarp(10)
    repair(a, newPlayer(10))
    check("前提：上游原樣，技工 10 只照 0 級算（ZombRand(2, 5)，A 10→12）",
        a.cond == 12 and rolls[1] and rolls[1][1] == 2 and rolls[1][2] == 5)
    repair(b, newPlayer(10))
    check("前提：上游原樣，第二次修補加在第一塊上（A 12→14、B 不變）", a.cond == 14 and b.cond == 10 and b.syncs == 0)
    check("前提：上游原樣，全域 item 留著第一塊、skill 是 0", item == a and skill == 0)
    reset({ item = newTarp(50) })
    local leaked = item
    a = newTarp(10)
    repair(a, newPlayer(10))
    check("前提：上游原樣，別的 MOD 外漏全域 item 時改到那個物品", a.cond == 10 and leaked.cond == 52)

    -- 2. 兩種載入順序：每塊照自己的技工等級加在自己身上，全域前後不變
    for _, order in ipairs({ "after", "before" }) do
        reset({ patch = order })
        check(order .. "：OnInitGlobalModData 時裝上、印一行 installed",
            MSP_DamnRepairTarp ~= nil and DAMN.OnCreate.RepairTarp == MSP_DamnRepairTarp.wrapper
            and type(MSP_DamnRepairTarp.original) == "function" and #printed == 1
            and printedMatching("repair tarp fix installed") == 1)
        a, b = newTarp(10), newTarp(10)
        local okA = repair(a, newPlayer(10))
        check(order .. "：技工 10 修 A，ZombRand(52, 105)、A 10→62、同步一次",
            okA and a.cond == 62 and a.syncs == 1 and rolls[1][1] == 52 and rolls[1][2] == 105)
        local okB = repair(b, newPlayer(3))
        check(order .. "：技工 3 修 B，B 10→27、A 不動", okB and b.cond == 27 and b.syncs == 1 and a.cond == 62 and a.syncs == 1)
        check(order .. "：全域 item／skill 還原成 nil", item == nil and skill == nil)
    end
    reset({ patch = "after" })
    a = newTarp(90)
    repair(a, newPlayer(10))
    check("上限照上游：90 加到超過 100 時設成 100", a.cond == 100)

    -- 3. 別的 MOD 先外漏了全域：補丁照樣修對的那塊，呼叫後放回原值
    local other = newTarp(50)
    reset({ patch = "after", item = other, skill = 7 })
    a = newTarp(10)
    repair(a, newPlayer(10))
    check("外漏全域：修的是這一塊（A 10→62），外漏的物品不動", a.cond == 62 and other.cond == 50 and other.syncs == 0)
    check("外漏全域：呼叫後 item、skill 放回原值", item == other and skill == 7)
    reset({ patch = "after", item = "text", skill = {} })
    local keepSkill = skill
    a = newTarp(10)
    local okText = repair(a, newPlayer(2))
    check("外漏非物品值：不報錯、照技工 2 修（A 10→22），之後放回", okText and a.cond == 22 and item == "text" and skill == keepSkill)

    -- 4. 上游出錯：錯誤照丟、全域照樣還原
    reset({ patch = "after", item = other, skill = 7 })
    local okNil, errNil = repair(nil, newPlayer(10))
    check("這一次沒有防水布：上游的錯誤照丟，全域放回原值", not okNil and errNil ~= nil and item == other and skill == 7)
    local okNoChar = pcall(DAMN.OnCreate.RepairTarp, newData(newTarp(10)), nil)
    check("沒傳 character：上游的錯誤照丟（craftRecipeData 沒有 getPlayer），全域放回原值",
        not okNoChar and item == other and skill == 7)
    local thrower = { getPerkLevel = function() error("perk lookup failed") end }
    local okThrow = pcall(DAMN.OnCreate.RepairTarp, newData(newTarp(10)), thrower)
    check("取技能等級就出錯：錯誤照丟，全域放回原值", not okThrow and item == other and skill == 7)
    -- Kahlua：pcall 失敗多回一個堆疊字串，error 的第二個參數是堆疊（KahluaThread.java:1456-1463、BaseLib.java:248-256）
    local rawPcall, rawError, gotTrace = pcall, error, nil
    pcall = function(f, ...)
        local r = table.pack(rawPcall(f, ...))
        if r[1] then return table.unpack(r, 1, r.n) end
        return false, r[2], "kahlua stack"
    end
    error = function(msg, trace) gotTrace = trace; rawError(msg, 0) end
    local _, okK = rawPcall(repair, nil, newPlayer(10))
    pcall, error = rawPcall, rawError
    check("Kahlua 的 pcall 有堆疊時，照丟的錯誤帶回同一份堆疊", okK == false and gotTrace == "kahlua stack")

    -- 5. 安裝條件
    reset({ patch = "after", side = "sp", mods = { ["\\damnlib"] = true } })
    check("單機、mod id 寫成 \\damnlib：照樣裝上", MSP_DamnRepairTarp ~= nil
        and DAMN.OnCreate.RepairTarp == MSP_DamnRepairTarp.wrapper and printedMatching("repair tarp fix installed") == 1)
    a = newTarp(10)
    repair(a, newPlayer(10))
    check("單機：修補照技工等級", a.cond == 62)
    reset({ patch = "after", mods = { MinidoracatServerPatchFor42 = true } })
    check("damnlib 沒啟用：不註冊事件、不設全域表、不印 log", count("OnInitGlobalModData") == 0
        and MSP_DamnRepairTarp == nil and #printed == 0)
    reset({ patch = "after", side = "client" })
    check("MP 客戶端：不註冊事件、不換函式、不印 log", count("OnInitGlobalModData") == 0 and MSP_DamnRepairTarp == nil
        and #printed == 0 and DAMN.OnCreate.RepairTarp ~= nil)
    reset({ patch = "after", upstream = false })
    check("上游沒有 RepairTarp：印 NOT installed、不放包裝", MSP_DamnRepairTarp == nil and DAMN.OnCreate.RepairTarp == nil
        and printedMatching("repair tarp fix NOT installed") == 1)
    reset({ patch = "after", upstream = "none" })
    check("damnlib 啟用但沒有 DAMN 表：印 NOT installed、不報錯", MSP_DamnRepairTarp == nil and DAMN == nil
        and printedMatching("repair tarp fix NOT installed") == 1)

    -- 6. 補丁再載入、OnInitGlobalModData 再觸發：不重包，original 仍是上游原函式
    reset({ patch = "after" })
    local first = MSP_DamnRepairTarp.original
    loadPatch()
    fire("OnInitGlobalModData", true)
    check("再觸發：不重包、original 不變、只印一行 installed", DAMN.OnCreate.RepairTarp == MSP_DamnRepairTarp.wrapper
        and MSP_DamnRepairTarp.original == first and printedMatching("repair tarp fix installed") == 1)
    a = newTarp(10)
    repair(a, newPlayer(10))
    check("再觸發後：修補照常（A 10→62）", a.cond == 62 and item == nil and skill == nil)
end

rawPrint("== damnlib 修補防水布補丁（上游 " .. VERSION .. "）")
check("版本目錄照遊戲選：42.20 與 42.22.2 並存選 42.22.2，高於 42.22 的不選",
    pickVersion({ "42.20", "42.22.2", "42.23", "common", "mod.info" }) == "42.22.2"
    and versionKey("42.1000") == 42999 and versionKey("common") == 0)
suite()

if arg and arg[1] == "--mutants" then
    local mutants = {
        { "不清 item", "item, skill = nil, level", "skill = level" },
        { "不設技能", "item, skill = nil, level", "item = nil" },
        { "技能沿用舊值", "item, skill = nil, level", "item, skill = nil, skill or level" },
        { "先清 item 才取技能", "        local level = character and character:getPerkLevel(Perks.Mechanics)\n"
            .. "        local savedItem, savedSkill = item, skill\n        item, skill = nil, level\n",
            "        local savedItem, savedSkill = item, skill\n        item = nil\n"
            .. "        local level = character and character:getPerkLevel(Perks.Mechanics)\n        skill = level\n" },
        { "不擋重包", "    if MSP_DamnRepairTarp and original == MSP_DamnRepairTarp.wrapper then return end\n", "" },
        { "perk 拼成 Mechanical", "getPerkLevel(Perks.Mechanics)", "getPerkLevel(Perks.Mechanical)" },
        { "不還原 item", "item, skill = savedItem, savedSkill", "skill = savedSkill" },
        { "不還原 skill", "item, skill = savedItem, savedSkill", "item = savedItem" },
        { "還原成 nil", "item, skill = savedItem, savedSkill", "item, skill = nil, nil" },
        { "出錯不還原", "        item, skill = savedItem, savedSkill\n        if not ok then error(err, trace or 0) end",
            "        if not ok then error(err, trace or 0) end\n        item, skill = savedItem, savedSkill" },
        { "吞掉錯誤", "        if not ok then error(err, trace or 0) end\n", "" },
        { "錯誤堆疊不傳回", "error(err, trace or 0)", "error(err, 0)" },
        { "少傳 character", "pcall(original, data, character)", "pcall(original, data)" },
        { "載入時就換", "Events.OnInitGlobalModData.Add(install)", "install()" },
        { "客戶端也裝", "if isClient() then return end", "" },
        { "只在專用服裝", "if isClient() then return end", "if not isServer() then return end" },
        { "不檢查上游啟用", 'if not (mods:contains("damnlib") or mods:contains("\\\\damnlib")) then return end', "" },
        { "不認 \\damnlib", ' or mods:contains("\\\\damnlib")', "" },
        { "不檢查形狀", 'if type(original) ~= "function" then', "if false then" },
        { "沒換上包裝", "    onCreate.RepairTarp = repairTarp\n", "" },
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
