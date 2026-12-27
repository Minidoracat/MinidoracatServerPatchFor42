-- 離線測試：雛菊郡 6 張自訂房 loot 表的補丁（MSP_DaisyLootTables）。載入原版 server/Items/Distributions.lua、
-- SuburbsDistributions.lua 與「未修改的」雛菊郡房表（本機副本，common 與版本目錄照遊戲的檔案表挑），依序觸發
-- OnPreDistributionMerge／OnDistributionMerge／OnPostDistributionMerge（IsoWorld.java:1899-1901），比上游原樣與補丁後的
-- SuburbsDistributions（ItemPickerJava.Parse 讀的就是它，ItemPickerJava.java:172-173）。
--   lua scripts/test_daisy_loot_tables.lua             前提、行為與邊界
--   lua scripts/test_daisy_loot_tables.lua --mutants   另對補丁植入錯誤，確認測試抓得到
-- 雛菊郡副本的位置：有設 PZ_WORKSHOP_DIR 就只認那裡（和 check_upstream.py --ack --source 指同一處），沒設才找 Steam 訂閱目錄、
-- SteamCMD 目錄（<根>/3390753141/…）。

local U = dofile("scripts/lib_upstream_version.lua")
local WID = "3390753141"
-- 有雛菊郡＝遊戲挑的版本目錄或 common 有 mod.info（ChooseGameInfo.java:193-199）
local function hasDaisy(ws)
    local root = ws .. "/" .. WID .. "/mods/Daisy County B42 version/"
    local dirs = U.listDirs("dirs", { root })[root]
    if not dirs then return false end
    for _, p in ipairs({ root .. U.pickVersion(dirs) .. "/mod.info", root .. "common/mod.info" }) do
        local fh = io.open(p, "rb")
        if fh then fh:close() return true end
    end
    return false
end
local WS
local envWS = os.getenv("PZ_WORKSHOP_DIR")
if envWS then
    assert(hasDaisy(envWS), "PZ_WORKSHOP_DIR=" .. envWS .. " 底下沒有雛菊郡（Workshop " .. WID .. "）")
    WS = envWS
else
    for _, cand in ipairs({ "D:/SteamLibrary/steamapps/workshop/content/108600", "C:/steamcmd/steamapps/workshop/content/108600" }) do
        if hasDaisy(cand) then WS = cand break end
    end
end
assert(WS, "找不到雛菊郡（Workshop " .. WID .. "）的本機副本；設 PZ_WORKSHOP_DIR")
local ROOT = WS .. "/" .. WID .. "/mods/Daisy County B42 version/"
local VER = U.pick(ROOT)
local COMMON, VERLUA = ROOT .. "common/media/lua/", ROOT .. VER .. "/media/lua/"
local VANILLA = "D:/SteamLibrary/steamapps/common/ProjectZomboid/media/lua/server/Items/"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/"
    .. "Daisy County B42 version/MSP_DaisyLootTables.lua"
local MOD_ID = "Daisy County B42 version"
-- 遊戲照版本目錄的 mod.info、沒有才讀 common 的（ChooseGameInfo.java:193-199）；在場案例用這個 id，上游改 id 時補丁的偵測會失效
local UPSTREAM_ID = U.modInfoId(ROOT .. VER .. "/mod.info")
if UPSTREAM_ID == nil then UPSTREAM_ID = U.modInfoId(ROOT .. "common/mod.info") end
assert(type(UPSTREAM_ID) == "string", "讀不到上游 mod.info 的 id")

local TARGETS = { "Qiushengzhilu", "Bier", "Kaifazhe", "Laosiji", "Dachui", "Yinhang" }
-- 2026-12-04 核對的版本（Workshop 更新 2026-11-18）替 SuburbsDistributions 加的鍵：28 張房表＋manghe（bag/manghe_Items.lua
-- 經 Distributions 外掛表在 OnDistributionMerge 合併）。多了新房表＝要決定要不要也拿掉（upstream.json recheck）
local EXPECTED_ADDED = { "Benzi", "Bier", "Dachui", "Daojudian", "Diancipao", "Dingzhen", "Famugongju", "Feiche",
    "Feiliaogongchang", "Guanzhuangshiwu", "Kaifazhe", "Laosiji", "Liewu", "Matongchuaizidian", "Mogu", "Qiushengzhilu",
    "Qiushengzhiluyinyue", "Shitou", "Sugarcane", "Teshuyaopin", "Tiaoweipin", "Wodeshijie", "Xiangyuanyazai", "Xianjing",
    "Xiaohuanxiong", "Yangjichang", "Yinhang", "Zaoyin", "manghe" }

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, active
function print(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    printed[#printed + 1] = table.concat(parts, " ")
end
local EVENTS = { "OnPreDistributionMerge", "OnDistributionMerge", "OnPostDistributionMerge" }
Events = setmetatable({}, { __index = function(_, name)
    return { Add = function(fn)
        handlers[name] = handlers[name] or {}
        table.insert(handlers[name], fn)
    end }
end })
-- 每個事件註冊了幾個處理器（全部事件，不只合併事件）
local function counts()
    local out = {}
    for name, list in pairs(handlers) do out[name] = #list end
    return out
end
-- n 相對 base 多（少）註冊的事件，"名稱+差" 依名稱排序、逗號分隔；完全相同是 ""
local function extra(n, base)
    local names, out = {}, {}
    for name in pairs(n) do names[#names + 1] = name end
    for name in pairs(base) do if n[name] == nil then names[#names + 1] = name end end
    table.sort(names)
    for _, name in ipairs(names) do
        local d = (n[name] or 0) - (base[name] or 0)
        if d ~= 0 then out[#out + 1] = name .. (d > 0 and "+" or "") .. d end
    end
    return table.concat(out, ",")
end
function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
function getContainerOverlays() return { addOverlays = function() end } end -- WorldFiller_Daisy.lua
function require(name)
    assert(name == "Items/Distributions", "沒預期的 require：" .. name)
    return true -- 原版 Distributions.lua 在每次 run 一開始就載過
end

local function chunk(path)
    return assert(load(U.readFile(path), "@" .. path))
end
-- 原版 server/Items/ 照檔名順序：Distribution_*.lua（Distributions.lua 讀的 BagsAndContainers、ClutterTables）、Distributions.lua、
-- SuburbsDistributions.lua（掛合併事件）
local vanillaChunks = {}
local vanillaNames = U.listDir(VANILLA)
table.sort(vanillaNames)
for _, name in ipairs(vanillaNames) do
    if name:find("^Distribution_.*%.lua$") then vanillaChunks[#vanillaChunks + 1] = chunk(VANILLA .. name) end
end
vanillaChunks[#vanillaChunks + 1] = chunk(VANILLA .. "Distributions.lua")
vanillaChunks[#vanillaChunks + 1] = chunk(VANILLA .. "SuburbsDistributions.lua")

-- 遊戲每個 MOD 先載 common 再載版本目錄，同路徑後者蓋前者（lib_upstream_version.lua prodLuaFiles 的註解）
local effective, listed = {}, U.listDirs("lua", { COMMON, VERLUA })
for _, base in ipairs({ COMMON, VERLUA }) do
    for _, rel in ipairs(listed[base] or {}) do effective[rel:lower()] = { rel = rel, path = base .. rel } end
end
local itemFiles, distMentions = {}, {}
for key, f in pairs(effective) do
    if key:find("^server/items/") then itemFiles[#itemFiles + 1] = f end
    if U.luaCode(U.readFile(f.path)):find("Distributions", 1, true) then distMentions[#distMentions + 1] = f.rel end
end
table.sort(itemFiles, function(a, b) return a.rel:lower() < b.rel:lower() end)
local daisyChunks = {}
for i, f in ipairs(itemFiles) do daisyChunks[i] = chunk(f.path) end

local function loadPatch()
    local src = U.readFile(PATCH)
    for _, pair in ipairs(MUTATION or {}) do
        local s, e = src:find(pair[1], 1, true)
        assert(s, "突變找不到原文：" .. pair[1])
        src = src:sub(1, s - 1) .. pair[2] .. src:sub(e + 1)
    end
    assert(load(src, "@" .. PATCH))()
end

-- opts.daisy 載上游房表；opts.mods 啟用的 mod id（預設雛菊郡）；opts.order "before"／"after"／nil（不載補丁）；
-- opts.addon() 回一張 Distributions 外掛表；opts.beforeEvents() 觸發事件前改環境。回傳合併後的 SuburbsDistributions 與事件處理器數
local function run(opts)
    handlers, printed, active = {}, {}, {}
    for _, id in ipairs(opts.mods or { UPSTREAM_ID }) do active[id] = true end
    SuburbsDistributions, Distributions, BagsAndContainers, ClutterTables = nil, nil, nil, nil
    for _, c in ipairs(vanillaChunks) do c() end
    if opts.order == "before" then loadPatch() end
    if opts.daisy then for _, c in ipairs(daisyChunks) do c() end end
    if opts.order == "after" then loadPatch() end
    if opts.addon then table.insert(Distributions, opts.addon()) end
    if opts.beforeEvents then opts.beforeEvents() end
    for _, name in ipairs(EVENTS) do
        for _, fn in ipairs(handlers[name] or {}) do fn() end
    end
    return SuburbsDistributions, counts() -- 觸發完才數：回呼裡又註冊的也算
end

local function same(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
-- a 的鍵扣掉 skip 之後，和 b 的鍵一樣、值也一樣
local function sameExcept(a, b, skip)
    for k, v in pairs(a) do if not skip[k] and not same(v, b[k]) then return false end end
    for k in pairs(b) do if not skip[k] and a[k] == nil then return false end end
    return true
end
local TARGET_SET = {}
for _, room in ipairs(TARGETS) do TARGET_SET[room] = true end
local function allNil(t, rooms)
    for _, room in ipairs(rooms) do if t[room] ~= nil then return false end end
    return true
end
local function printedMatching(text)
    local n = 0
    for _, line in ipairs(printed) do if line:find(text, 1, true) then n = n + 1 end end
    return n
end
local OURS = "[MinidoracatServerPatchFor42]"
local REMOVED6 = OURS .. "[Daisy County] removed 6 custom room loot tables"

-- 前提用的上游原樣（突變不影響，只算一次）
local vanillaOnly, vanillaCounts = run({})
local upstream, upstreamCounts = run({ daisy = true })

local function suite()
    -- ===== 前提：上游原樣 =====
    local outside = {}
    for _, rel in ipairs(distMentions) do
        if not rel:lower():find("^server/items/") then outside[#outside + 1] = rel end
    end
    check("前提：碰 Distributions 的 " .. #distMentions .. " 個檔都在 server/items/（其他：" .. table.concat(outside, ", ") .. "）",
        #distMentions > 0 and #outside == 0)
    local added, vanillaKept = {}, true
    for k in pairs(upstream) do if vanillaOnly[k] == nil then added[#added + 1] = k end end
    for k, v in pairs(vanillaOnly) do vanillaKept = vanillaKept and same(v, upstream[k]) end
    table.sort(added)
    check("前提：上游替 SuburbsDistributions 加的鍵是 28 張房表＋manghe（實際：" .. table.concat(added, ", ") .. "）",
        table.concat(added, ",") == table.concat(EXPECTED_ADDED, ","))
    check("前提：上游不改原版既有的鍵", vanillaKept)
    local shaped = true
    for _, room in ipairs(TARGETS) do
        local t = upstream[room]
        local keys = 0
        for _ in pairs(t or {}) do keys = keys + 1 end
        shaped = shaped and keys == 1 and type(t.all) == "table" and type(t.all.rolls) == "number"
            and type(t.all.items) == "table" and #t.all.items > 0
    end
    check("前提：6 張目標表都只有 all（rolls、items）", shaped)
    check("前提：上游 server/items/ 的檔不註冊事件（多的：" .. extra(upstreamCounts, vanillaCounts) .. "）",
        extra(upstreamCounts, vanillaCounts) == "")
    check("前提：上游 mod.info 的 id 是 " .. MOD_ID .. "（實際：" .. UPSTREAM_ID .. "）", UPSTREAM_ID == MOD_ID)

    -- ===== 行為：補丁 vs 上游原樣，兩種載入順序 =====
    for _, order in ipairs({ "before", "after" }) do
        local patched, n = run({ daisy = true, order = order })
        check(order .. "：6 個鍵都是 nil", allNil(patched, TARGETS))
        check(order .. "：其他鍵與上游原樣相同（含另外 22 張房表、manghe、原版的表）", sameExcept(patched, upstream, TARGET_SET))
        check(order .. "：只多註冊一個 OnPostDistributionMerge（全部事件比）", extra(n, upstreamCounts) == "OnPostDistributionMerge+1")
        check(order .. "：印一行 removed 6", printedMatching(OURS) == 1 and printedMatching(REMOVED6) == 1)
    end

    -- ===== 上游缺席：零行為 =====
    local absent, n = run({ order = "after", mods = {} })
    check("沒有雛菊郡：不註冊事件、不印 log、表和原版相同",
        extra(n, vanillaCounts) == "" and printedMatching(OURS) == 0 and same(absent, vanillaOnly))
    absent, n = run({ order = "before", mods = { "Daisy County B42 version(items part)" } })
    check("只有 items part：零行為", extra(n, vanillaCounts) == "" and printedMatching(OURS) == 0 and same(absent, vanillaOnly))

    -- ===== 邊界 =====
    local patched = run({ daisy = true, order = "after", mods = { "\\" .. UPSTREAM_ID } })
    check("mod id 帶 \\ 前綴也會清", allNil(patched, TARGETS) and printedMatching(REMOVED6) == 1)

    patched = run({ daisy = true, order = "after", addon = function() return { Qiushengzhilu = { all = { rolls = 1, items = { "Base.Pistol", 100 } } } } end })
    check("外掛表在 OnDistributionMerge 加回同名鍵：照樣清掉", allNil(patched, TARGETS))

    local ok
    ok, patched = pcall(run, { daisy = true, order = "after", beforeEvents = function() SuburbsDistributions.Bier = nil end })
    check("上游少一張表：不出錯、其餘照清、印 not found",
        ok and allNil(patched, TARGETS) and printedMatching(OURS) == 1
        and printedMatching("removed 5/6 custom room loot tables; not found: Bier") == 1)
end

rawPrint("== 雛菊郡自訂房 loot 表補丁（" .. ROOT .. VER .. "，" .. #itemFiles .. " 個 server/items 檔）")
suite()

if arg and arg[1] == "--mutants" then
    -- { 名稱, { 原文, 換成 }, ... }
    local mutants = {
        { "不檢查 mod", { 'if not (mods:contains(MOD_ID) or mods:contains("\\\\" .. MOD_ID)) then return end', "" } },
        { "不認 \\ 前綴", { ' or mods:contains("\\\\" .. MOD_ID)', "" } },
        { "mod id 寫錯", { 'local MOD_ID = "Daisy County B42 version"', 'local MOD_ID = "Daisy County"' } },
        { "少一張", { '"Dachui", "Yinhang" }', '"Dachui" }' } },
        { "多拿一張", { '"Dachui", "Yinhang" }', '"Dachui", "Yinhang", "Benzi" }' } },
        { "載入時就清", { "Events.OnPostDistributionMerge.Add(removeTables)", "removeTables()" } },
        { "合併前就清", { "Events.OnPostDistributionMerge.Add(removeTables)", "Events.OnPreDistributionMerge.Add(removeTables)" } },
        { "換成空表", { "        SuburbsDistributions[room] = nil\n", "        SuburbsDistributions[room] = {}\n" } },
        { "缺的不報", { "        if SuburbsDistributions[room] == nil then missing[#missing + 1] = room end\n", "" } },
        { "多註冊別的事件", { "Events.OnPostDistributionMerge.Add(removeTables)",
            "Events.OnPostDistributionMerge.Add(removeTables)\nEvents.OnInitWorld.Add(removeTables)" } },
        { "缺席也註冊", { "local mods = getActivatedMods()", "Events.OnGameBoot.Add(function() end)\nlocal mods = getActivatedMods()" } },
        { "回呼裡又註冊事件", { "local function removeTables()\n", "local function removeTables()\n    Events.OnGameBoot.Add(function() end)\n" } },
    }
    rawPrint("== 突變")
    local survived = 0
    for _, m in ipairs(mutants) do
        MUTATION = { table.unpack(m, 2) }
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
