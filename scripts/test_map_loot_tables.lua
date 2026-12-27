-- 離線測試：地圖 MOD 自訂房 loot 表的補丁（MSP_MapLootTables；雛菊郡 6 張、綠葉鎮 1 張、蕁麻鎮 7 張）。載入原版
-- server/Items/Distributions.lua、SuburbsDistributions.lua 與「未修改的」上游房表（本機副本，common 與版本目錄照遊戲的檔案表挑），
-- 依序觸發 OnPreDistributionMerge／OnDistributionMerge／OnPostDistributionMerge（IsoWorld.java:1911-1913，42.23.0），比上游原樣與
-- 補丁後的 SuburbsDistributions（ItemPickerJava.Parse 讀的就是它，ItemPickerJava.java:172-173）。
--   lua scripts/test_map_loot_tables.lua             前提、行為與邊界
--   lua scripts/test_map_loot_tables.lua --mutants   另對補丁植入錯誤，確認測試抓得到
-- 上游副本的位置：有設 PZ_WORKSHOP_DIR 就只認那裡（和 check_upstream.py --ack --source 指同一處），沒設才逐張找 Steam 訂閱目錄、
-- SteamCMD 目錄（<根>/<Workshop ID>/…）。

local U = dofile("scripts/lib_upstream_version.lua")
local VANILLA = "D:/SteamLibrary/steamapps/common/ProjectZomboid/media/lua/server/Items/"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/MSP_MapLootTables.lua"

-- targets＝補丁要拿掉的房表；added＝核對過的版本替 SuburbsDistributions 加的全部鍵（多了新房表＝要決定要不要也拿掉，upstream.json recheck）；
-- subkey＝目標表唯一的鍵；other＝同一個 Workshop 項目裡不該觸發補丁的 mod id
local MAPS = {
    -- 2026-12-04 核對（Workshop 更新 2026-11-18）：28 張房表＋manghe（bag/manghe_Items.lua 經 Distributions 外掛表在 OnDistributionMerge 合併）
    { name = "雛菊郡", wid = "3390753141", dir = "Daisy County B42 version", id = "Daisy County B42 version", label = "[Daisy County]",
        targets = { "Qiushengzhilu", "Bier", "Kaifazhe", "Laosiji", "Dachui", "Yinhang" }, subkey = "all",
        added = { "Benzi", "Bier", "Dachui", "Daojudian", "Diancipao", "Dingzhen", "Famugongju", "Feiche", "Feiliaogongchang",
            "Guanzhuangshiwu", "Kaifazhe", "Laosiji", "Liewu", "Matongchuaizidian", "Mogu", "Qiushengzhilu", "Qiushengzhiluyinyue",
            "Shitou", "Sugarcane", "Teshuyaopin", "Tiaoweipin", "Wodeshijie", "Xiangyuanyazai", "Xianjing", "Xiaohuanxiong",
            "Yangjichang", "Yinhang", "Zaoyin", "manghe" },
        other = "Daisy County B42 version(items part)" },
    -- 2026-12-27 核對（Workshop 更新 2026-11-20）：1 張房表＋DamiaoBackPack（背包內容物，經外掛表合併，不拿掉）
    { name = "綠葉鎮", wid = "3602388131", dir = "Greenleaf", id = "Greenleaf B42 version", label = "[Greenleaf]",
        targets = { "damiao" }, subkey = "shelves", added = { "DamiaoBackPack", "damiao" }, other = "Greenleaf" },
    -- 2026-12-27 核對（Workshop 更新 2026-11-18）：7 張房表，全拿掉（後 5 張的房間只在隨機地下室）
    { name = "蕁麻鎮", wid = "3391349130", dir = "Nettle Township", id = "Nettle Township B42 version", label = "[Nettle Township]",
        targets = { "Bianpao", "Duanzao", "baizi", "lingyin", "qinxiang", "xingye", "yegong" }, subkey = "all",
        added = { "Bianpao", "Duanzao", "baizi", "lingyin", "qinxiang", "xingye", "yegong" },
        other = "Nettle Township B42 version(items part)" },
}

-- 有這張地圖＝遊戲挑的版本目錄或 common 有 mod.info（ChooseGameInfo.java:268-279）
local function hasMap(ws, m)
    local root = ws .. "/" .. m.wid .. "/mods/" .. m.dir .. "/"
    local dirs = U.listDirs("dirs", { root })[root]
    if not dirs then return false end
    for _, p in ipairs({ root .. U.pickVersion(dirs) .. "/mod.info", root .. "common/mod.info" }) do
        local fh = io.open(p, "rb")
        if fh then fh:close() return true end
    end
    return false
end
local envWS = os.getenv("PZ_WORKSHOP_DIR")
for _, m in ipairs(MAPS) do
    local ws
    for _, cand in ipairs(envWS and { envWS }
        or { "D:/SteamLibrary/steamapps/workshop/content/108600", "C:/steamcmd/steamapps/workshop/content/108600" }) do
        if hasMap(cand, m) then ws = cand break end
    end
    assert(ws, "找不到" .. m.name .. "（Workshop " .. m.wid .. "）的本機副本；"
        .. (envWS and "PZ_WORKSHOP_DIR=" .. envWS .. " 底下沒有" or "設 PZ_WORKSHOP_DIR"))
    m.root = ws .. "/" .. m.wid .. "/mods/" .. m.dir .. "/"
    m.ver = U.pick(m.root)
    -- 遊戲照版本目錄的 mod.info、沒有才讀 common 的（ChooseGameInfo.java:268-279）；在場案例用這個 id，上游改 id 時補丁的偵測會失效
    m.upstreamId = U.modInfoId(m.root .. m.ver .. "/mod.info")
    if m.upstreamId == nil then m.upstreamId = U.modInfoId(m.root .. "common/mod.info") end
    assert(type(m.upstreamId) == "string", "讀不到上游 mod.info 的 id：" .. m.name)
    m.targetSet = {}
    for _, room in ipairs(m.targets) do m.targetSet[room] = true end
end

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function checkRaw(name, cond)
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
function getContainerOverlays() return { addOverlays = function() end } end -- WorldFiller_*.lua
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
for _, m in ipairs(MAPS) do
    local bases = { m.root .. "common/media/lua/", m.root .. m.ver .. "/media/lua/" }
    local effective, listed, itemFiles = {}, U.listDirs("lua", bases), {}
    for _, base in ipairs(bases) do
        for _, rel in ipairs(listed[base] or {}) do effective[rel:lower()] = { rel = rel, path = base .. rel } end
    end
    m.distMentions, m.chunks = {}, {}
    for key, f in pairs(effective) do
        if key:find("^server/items/") then itemFiles[#itemFiles + 1] = f end
        if U.luaCode(U.readFile(f.path)):find("Distributions", 1, true) then m.distMentions[#m.distMentions + 1] = f.rel end
    end
    table.sort(itemFiles, function(a, b) return a.rel:lower() < b.rel:lower() end)
    for i, f in ipairs(itemFiles) do m.chunks[i] = chunk(f.path) end
end

local function loadPatch()
    local src = U.readFile(PATCH)
    for _, pair in ipairs(MUTATION or {}) do
        local s, e = src:find(pair[1], 1, true)
        assert(s, "突變找不到原文：" .. pair[1])
        src = src:sub(1, s - 1) .. pair[2] .. src:sub(e + 1)
    end
    assert(load(src, "@" .. PATCH))()
end

-- opts.maps 載哪幾張地圖的上游房表；opts.mods 啟用的 mod id（預設就是 opts.maps 的）；opts.order "before"／"after"／nil（不載補丁）；
-- opts.addon() 回一張 Distributions 外掛表；opts.beforeEvents() 觸發事件前改環境。回傳合併後的 SuburbsDistributions 與事件處理器數
local function run(opts)
    handlers, printed, active = {}, {}, {}
    local maps = opts.maps or {}
    for _, id in ipairs(opts.mods or {}) do active[id] = true end
    if not opts.mods then for _, m in ipairs(maps) do active[m.upstreamId] = true end end
    SuburbsDistributions, Distributions, BagsAndContainers, ClutterTables = nil, nil, nil, nil
    for _, c in ipairs(vanillaChunks) do c() end
    if opts.order == "before" then loadPatch() end
    for _, m in ipairs(maps) do for _, c in ipairs(m.chunks) do c() end end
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
local function removedLine(m)
    return OURS .. m.label .. " removed " .. #m.targets .. " custom room loot tables; those rooms use the \"all\" tables"
end
-- 補丁印的全部行（照順序）正好是 lines
local function printedLines(lines)
    local ours = {}
    for _, line in ipairs(printed) do if line:find(OURS, 1, true) then ours[#ours + 1] = line end end
    return table.concat(ours, "\n") == table.concat(lines, "\n")
end

-- 前提用的上游原樣（突變不影響，只算一次）
local vanillaOnly, vanillaCounts = run({})
for _, m in ipairs(MAPS) do m.upstream, m.upstreamCounts = run({ maps = { m } }) end
local upstreamAll = run({ maps = MAPS })

local function mapSuite(m)
    local upstream, n0 = m.upstream, #m.targets
    local function check(name, cond) checkRaw(m.name .. "：" .. name, cond) end
    -- ===== 前提：上游原樣 =====
    local outside = {}
    for _, rel in ipairs(m.distMentions) do
        if not rel:lower():find("^server/items/") then outside[#outside + 1] = rel end
    end
    check("前提：碰 Distributions 的 " .. #m.distMentions .. " 個檔都在 server/items/（其他：" .. table.concat(outside, ", ") .. "）",
        #m.distMentions > 0 and #outside == 0)
    local added, vanillaKept = {}, true
    for k in pairs(upstream) do if vanillaOnly[k] == nil then added[#added + 1] = k end end
    for k, v in pairs(vanillaOnly) do vanillaKept = vanillaKept and same(v, upstream[k]) end
    table.sort(added)
    check("前提：上游替 SuburbsDistributions 加的 " .. #m.added .. " 個鍵沒變（實際：" .. table.concat(added, ", ") .. "）",
        table.concat(added, ",") == table.concat(m.added, ","))
    check("前提：上游不改原版既有的鍵", vanillaKept)
    local shaped = true
    for _, room in ipairs(m.targets) do
        local t = upstream[room]
        local keys = 0
        for _ in pairs(t or {}) do keys = keys + 1 end
        local sub = t and t[m.subkey]
        shaped = shaped and keys == 1 and type(sub) == "table" and type(sub.rolls) == "number" and type(sub.items) == "table" and #sub.items > 0
    end
    check("前提：" .. n0 .. " 張目標表都只有 " .. m.subkey .. "（rolls、items）", shaped)
    check("前提：上游 server/items/ 的檔不註冊事件（多的：" .. extra(m.upstreamCounts, vanillaCounts) .. "）",
        extra(m.upstreamCounts, vanillaCounts) == "")
    check("前提：上游 mod.info 的 id 是 " .. m.id .. "（實際：" .. m.upstreamId .. "）", m.upstreamId == m.id)

    -- ===== 行為：補丁 vs 上游原樣，兩種載入順序 =====
    for _, order in ipairs({ "before", "after" }) do
        local patched, n = run({ maps = { m }, order = order })
        check(order .. "：" .. n0 .. " 個鍵都是 nil", allNil(patched, m.targets))
        check(order .. "：其他鍵與上游原樣相同（含上游其他房表、外掛表、原版的表）", sameExcept(patched, upstream, m.targetSet))
        check(order .. "：只多註冊一個 OnPostDistributionMerge（全部事件比）", extra(n, m.upstreamCounts) == "OnPostDistributionMerge+1")
        check(order .. "：只印一行 removed " .. n0, printedLines({ removedLine(m) }))
    end

    -- ===== 沒啟用：零行為 =====
    local absent, n = run({ order = "before", mods = { m.other } })
    check("只有 " .. m.other .. "：零行為", extra(n, vanillaCounts) == "" and printedMatching(OURS) == 0 and same(absent, vanillaOnly))

    -- ===== 邊界 =====
    local patched = run({ maps = { m }, order = "after", mods = { "\\" .. m.upstreamId } })
    check("mod id 帶 \\ 前綴也會清", allNil(patched, m.targets) and printedMatching(removedLine(m)) == 1)

    local first, last = m.targets[1], m.targets[n0]
    patched = run({ maps = { m }, order = "after", addon = function() return { [first] = { all = { rolls = 1, items = { "Base.Pistol", 100 } } } } end })
    check("外掛表在 OnDistributionMerge 加回同名鍵：照樣清掉", allNil(patched, m.targets))

    local ok
    ok, patched = pcall(run, { maps = { m }, order = "after", beforeEvents = function() SuburbsDistributions[last] = nil end })
    check("上游少一張表：不出錯、其餘照清、印 not found",
        ok and allNil(patched, m.targets) and printedMatching(OURS) == 1
        and printedMatching(m.label .. " removed " .. (n0 - 1) .. "/" .. n0 .. " custom room loot tables; not found: " .. last .. " (") == 1)

    -- 三張地圖的房表都在、只啟用這一張：別張的不動（各圖分開裝）
    patched = run({ maps = MAPS, order = "after", mods = { m.upstreamId } })
    local kept = true
    for _, other in ipairs(MAPS) do
        if other ~= m then for _, room in ipairs(other.targets) do kept = kept and same(patched[room], other.upstream[room]) end end
    end
    check("只啟用這一張：別張地圖的房表不動、只印一行", allNil(patched, m.targets) and kept and printedMatching(OURS) == 1)
end

local function suite()
    for _, m in ipairs(MAPS) do mapSuite(m) end
    local absent, n = run({ order = "after", mods = {} })
    checkRaw("三張都沒有：不註冊事件、不印 log、表和原版相同",
        extra(n, vanillaCounts) == "" and printedMatching(OURS) == 0 and same(absent, vanillaOnly))
    local lines, targets = {}, {}
    for i, m in ipairs(MAPS) do
        lines[i] = removedLine(m)
        for _, room in ipairs(m.targets) do targets[room] = true end
    end
    local all = run({ maps = MAPS, order = "before" })
    checkRaw("三張一起裝：只少 14 個目標鍵、各印一行", printedLines(lines) and sameExcept(all, upstreamAll, targets)
        and allNil(all, MAPS[1].targets) and allNil(all, MAPS[2].targets) and allNil(all, MAPS[3].targets))
    run({ maps = MAPS, order = "before", beforeEvents = function()
        SuburbsDistributions.Bier, SuburbsDistributions.Yinhang = nil, nil
    end })
    lines[1] = OURS .. MAPS[1].label .. " removed 4/6 custom room loot tables; not found: Bier, Yinhang (re-check upstream.json recheck notes)"
    checkRaw("三張一起裝、第一張少兩張表：只有第一張印 not found，其他兩張照常", printedLines(lines))
end

for _, m in ipairs(MAPS) do
    rawPrint("== " .. m.name .. "自訂房 loot 表補丁（" .. m.root .. m.ver .. "，" .. #m.chunks .. " 個 server/items 檔）")
end
suite()

if arg and arg[1] == "--mutants" then
    local ADD = "Events.OnPostDistributionMerge.Add(function() removeTables(map) end)"
    -- { 名稱, { 原文, 換成 }, ... }
    local mutants = {
        { "不檢查 mod", { 'if mods:contains(map.id) or mods:contains("\\\\" .. map.id) then', "if true then" } },
        { "不認 \\ 前綴", { ' or mods:contains("\\\\" .. map.id)', "" } },
        { "雛菊郡 id 寫錯", { 'id = "Daisy County B42 version"', 'id = "Daisy County"' } },
        { "綠葉鎮 id 寫錯", { 'id = "Greenleaf B42 version"', 'id = "Greenleaf"' } },
        { "蕁麻鎮 id 寫錯", { 'id = "Nettle Township B42 version"', 'id = "Nettle Township"' } },
        { "雛菊郡少一張", { '"Dachui", "Yinhang" }', '"Dachui" }' } },
        { "雛菊郡多拿一張", { '"Dachui", "Yinhang" }', '"Dachui", "Yinhang", "Benzi" }' } },
        { "綠葉鎮多拿一張", { '{ "damiao" }', '{ "damiao", "DamiaoBackPack" }' } },
        { "蕁麻鎮少一張", { '"xingye", "yegong" }', '"xingye" }' } },
        { "載入時就清", { ADD, "removeTables(map)" } },
        { "合併前就清", { ADD, "Events.OnPreDistributionMerge.Add(function() removeTables(map) end)" } },
        { "只處理第一張啟用的地圖", { ADD, ADD .. " break" } },
        { "換成空表", { "        SuburbsDistributions[room] = nil\n", "        SuburbsDistributions[room] = {}\n" } },
        { "缺的清單三張共用", { "    local missing = {}\n", "" }, { "local function removeTables(map)\n", "local missing = {}\nlocal function removeTables(map)\n" } },
        { "分隔符改掉", { 'table.concat(missing, ", ")', 'table.concat(missing, ",")' } },
        { "缺的不報", { "        if SuburbsDistributions[room] == nil then missing[#missing + 1] = room end\n", "" } },
        { "多註冊別的事件", { ADD, ADD .. "\nEvents.OnInitWorld.Add(removeTables)" } },
        { "缺席也註冊", { "local mods = getActivatedMods()", "Events.OnGameBoot.Add(function() end)\nlocal mods = getActivatedMods()" } },
        { "回呼裡又註冊事件", { "local function removeTables(map)\n", "local function removeTables(map)\n    Events.OnGameBoot.Add(function() end)\n" } },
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
    checkRaw("所有突變都被抓到", survived == 0)
end

rawPrint(string.format("結果：%d PASS，%d FAIL", pass, fail))
os.exit(fail == 0 and 0 or 1)
