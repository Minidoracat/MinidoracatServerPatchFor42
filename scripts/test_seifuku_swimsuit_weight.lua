-- 離線測試：School's Out 泳裝權重補丁（MSP_SwimsuitWeight）。載入原版清單與「未修改的」School's Out 三個檔（本機 Steam 訂閱副本），
-- 依序觸發 OnInitGlobalModData（上游加東西）、OnLoadedMapZones（補丁修），比上游原樣與補丁後的整份清單，並數 ItemPickerJava.Parse 幾次。
--   lua scripts/test_seifuku_swimsuit_weight.lua             前提、行為與邊界
--   lua scripts/test_seifuku_swimsuit_weight.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local ROOT = (os.getenv("PZ_WORKSHOP_DIR") or "D:/SteamLibrary/steamapps/workshop/content/108600") .. "/3404301631/mods/School's Out - Clothes/"
local VANILLA = "D:/SteamLibrary/steamapps/common/ProjectZomboid/media/lua/server/Items/"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/seifuku/MSP_SwimsuitWeight.lua"
local OURS = "[MinidoracatServerPatchFor42][School's Out]"
local P = "Base.FemaleUniform_"
-- 上游把款式除數傳 0、顏色除數不是 0 的三處：{ 標準機率, 顏色除數 }
local BROKEN = { ClothingStoresSummer = { 6, 2 }, VacationStuff = { 6, 3 }, LaundryLoad6 = { 0.3, 5 } }

local pass, fail, quiet, rawPrint, MUTATION = 0, 0, false, print, nil
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, active, client, parses, parsedBad, defines
function print(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    printed[#printed + 1] = table.concat(parts, " ")
end
Events = setmetatable({}, { __index = function(_, name)
    return { Add = function(fn)
        handlers[name] = handlers[name] or {}
        table.insert(handlers[name], fn)
    end }
end })
function isClient() return client end
function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
function require() return true end -- 原版清單在每次 run 一開始就載過
-- 引擎在 Parse 當下把權重抄走：記下那時還有幾個不是有限數字
local nonFinite
ItemPickerJava = { Parse = function() parses, parsedBad = parses + 1, nonFinite({ ProceduralDistributions.list }) end }
-- defines：nil＝上游真檔、字串＝改過的內容、false＝讀不到
function getModFileReader(modId, path)
    if modId ~= "seifuku" or defines == false then return nil end
    local next = (defines or U.readFile(ROOT .. "common/" .. path)):gmatch("([^\r\n]*)\r?\n")
    return { readLine = function() return next() end, close = function() end }
end

local function chunk(path) return assert(load(U.readFile(path), "@" .. path)) end
local vanillaChunks, names = {}, U.listDir(VANILLA)
table.sort(names)
for _, name in ipairs(names) do
    if name:find("^Distribution_.*%.lua$") then vanillaChunks[#vanillaChunks + 1] = chunk(VANILLA .. name) end
end
vanillaChunks[#vanillaChunks + 1] = chunk(VANILLA .. "ProceduralDistributions.lua")
vanillaChunks[#vanillaChunks + 1] = chunk(VANILLA .. "Distributions.lua")

local COMMON = ROOT .. "common/media/lua/"
local UPSTREAM = { "shared/seifuku_defines.lua", "server/items/seifuku_Distributions.lua", "server/items/seifuku_ProceduralDistributions.lua" }
local upstreamChunks, upstreamSrc = {}, ""
for i, rel in ipairs(UPSTREAM) do
    upstreamChunks[i] = chunk(COMMON .. rel)
    upstreamSrc = upstreamSrc .. U.luaCode(U.readFile(COMMON .. rel))
end

-- 上游自己的沙盒預設值，泳裝款式與倍率再蓋成正式服的（新款、0.8）
local DEFAULTS = {}
for name, body in U.readFile(ROOT .. "common/media/sandbox-options.txt"):gmatch("option%s+SchoolsOut%.(%w+)%s*(%b{})") do
    local v = body:match("default%s*=%s*([^,%s}]+)")
    DEFAULTS[name] = tonumber(v) or v == "true"
end
assert(DEFAULTS.SpawnChanceToggle == true and DEFAULTS.WhiteSwimsuitToggle == false, "讀不到上游的沙盒預設值")
DEFAULTS.SwimsuitStyle, DEFAULTS.SpawnChanceModifier = 3, 0.8

local function loadPatch()
    local src = U.readFile(PATCH)
    for i = 1, #(MUTATION or {}), 2 do
        local s, e = src:find(MUTATION[i], 1, true)
        assert(s, "突變找不到原文：" .. MUTATION[i])
        src = src:sub(1, s - 1) .. MUTATION[i + 1] .. src:sub(e + 1)
    end
    assert(load(src, "@" .. PATCH))()
end
local function fire(name) for _, fn in ipairs(handlers[name] or {}) do fn() end end

-- opts.sandbox 蓋過預設沙盒；opts.order "before"／"after"（補丁先載或上游先載）／nil（不載補丁）；opts.mods 啟用的 mod id；
-- opts.upstream=false 不載上游；opts.client 當 MP 客戶端；opts.defines 換掉補丁讀到的 seifuku_defines.lua；opts.tamper(list) 在上游加完、補丁修之前改清單；opts.twice 再觸發一次
-- 回傳 { 清單, Suburbs, 上游 Parse 次數, 補丁 Parse 次數, 補丁印的行, OnLoadedMapZones 處理器數, 補丁多註冊的事件數 }
local function run(opts)
    handlers, printed, active, client, parses, defines = {}, {}, {}, opts.client or false, 0, opts.defines
    for _, id in ipairs(opts.mods or { "seifuku" }) do active[id] = true end
    SandboxVars = { SchoolsOut = {} }
    for k, v in pairs(DEFAULTS) do SandboxVars.SchoolsOut[k] = v end
    for k, v in pairs(opts.sandbox or {}) do SandboxVars.SchoolsOut[k] = v end
    ProceduralDistributions, Distributions, BagsAndContainers, ClutterTables = nil, nil, nil, nil
    for _, c in ipairs(vanillaChunks) do c() end
    SuburbsDistributions = Distributions[1]
    if opts.order == "before" then loadPatch() end
    if opts.upstream ~= false then for _, c in ipairs(upstreamChunks) do c() end end
    if opts.order == "after" then loadPatch() end
    fire("OnInitGlobalModData")
    local r = { list = ProceduralDistributions.list, suburbs = SuburbsDistributions, upstreamParses = parses, events = 0 }
    if opts.tamper then opts.tamper(r.list) end
    parses, parsedBad = 0, nil
    fire("OnLoadedMapZones")
    r.parses, r.parsedBad = parses, parsedBad
    if opts.twice then fire("OnLoadedMapZones") r.secondParses = parses - r.parses end
    r.lines = {}
    for _, line in ipairs(printed) do if line:find(OURS, 1, true) then r.lines[#r.lines + 1] = line end end
    for _, l in pairs(handlers) do r.events = r.events + #l end
    r.zones = #(handlers.OnLoadedMapZones or {})
    return r
end

local function finite(n) return type(n) == "number" and n - n == 0 end
-- 兩份清單的差異：回傳 "清單 物品" → { 原值, 新值 }，結構不同直接記一筆 "!…"
local function diff(a, b, path, out)
    for k, v in pairs(a) do
        local w = b[k]
        if type(v) == "table" and type(w) == "table" then diff(v, w, path .. "/" .. tostring(k), out)
        elseif v ~= w and not (v ~= v and w ~= w) then out[path .. "/" .. tostring(k)] = { v, w, a[k - 1] } end
    end
    for k in pairs(b) do if a[k] == nil then out["!" .. path .. "/" .. tostring(k)] = {} end end
    return out
end
local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
local function weights(list, name, item)
    local out, items = {}, list[name].items
    for i = 1, #items, 2 do if items[i] == P .. item then out[#out + 1] = items[i + 1] end end
    return out
end
local function near(a, b) return finite(a) and math.abs(a - b) < 1e-12 end
function nonFinite(tables)
    local n, seen = 0, {}
    local function walk(t)
        if seen[t] then return end
        seen[t] = true
        for _, v in pairs(t) do if type(v) == "table" then walk(v) elseif type(v) == "number" and not finite(v) then n = n + 1 end end
    end
    for _, t in ipairs(tables) do walk(t) end
    return n
end

local function suite()
    -- ===== 前提：上游原樣 =====
    check("前提：上游 mod.info 的 id 是 seifuku", U.modInfoId(ROOT .. "common/mod.info") == "seifuku")
    check("前提：上游只有 common/（沒有會蓋掉它的版本目錄）", table.concat(U.listDir(ROOT), ",") == "common")
    check("前提：上游這三個檔只在 OnInitGlobalModData 加東西", select(2, upstreamSrc:gsub("Events%.[%w_]+%.Add", "")) == 3
        and select(2, upstreamSrc:gsub("Events%.OnInitGlobalModData%.Add", "")) == 3)
    local callers = {}
    for _, rel in ipairs(U.listDirs("lua", { COMMON })[COMMON]) do
        if U.luaCode(U.readFile(COMMON .. rel)):find("distributeSwimsuits", 1, true) then callers[#callers + 1] = rel end
    end
    table.sort(callers)
    check("前提：上游只有這三個檔用到 distributeSwimsuits", table.concat(callers, ",")
        == "server/items/seifuku_Distributions.lua,server/items/seifuku_ProceduralDistributions.lua,shared/seifuku_defines.lua")
    local up = run({})
    local bad = 0
    for name in pairs(BROKEN) do if weights(up.list, name, "SukumizuWhite")[1] == math.huge then bad = bad + 1 end end
    check("前提：正式服沙盒下三張清單的 SukumizuWhite 都是無限大，全部清單也只有這 3 個",
        bad == 3 and nonFinite({ up.list, up.suburbs }) == 3)
    for _, name in ipairs({ "UniversityWardrobe", "UniversitySideTable", "CrateRandomJunk" }) do
        check("依據：款式除數給 1 的 " .. name .. "，兩件白色泳裝權重相同",
            near(weights(up.list, name, "SukumizuWhite")[1], weights(up.list, name, "SukumizuWhiteNewType")[1]))
    end

    -- ===== 補丁：每種沙盒組合、兩種載入順序 =====
    for _, style in ipairs({ 1, 2, 3 }) do
        for _, white in ipairs({ false, true }) do
            for _, modifier in ipairs({ 0, 0.8, 1, 5 }) do
                local sandbox = { SwimsuitStyle = style, WhiteSwimsuitToggle = white, SpawnChanceModifier = modifier }
                -- 壞的那件＝不是選定款式、也不是選定顏色
                local item = "Sukumizu" .. (white and "" or "White") .. (style == 3 and "" or "NewType")
                local before = run({ sandbox = sandbox })
                for _, order in ipairs({ "before", "after" }) do
                    local label = string.format("款式 %d、白色 %s、倍率 %s、補丁%s載", style, tostring(white), modifier, order == "before" and "先" or "後")
                    local r = run({ sandbox = sandbox, order = order, twice = true })
                    local d, right = diff(before.list, r.list, "", {}), true
                    for name, p in pairs(BROKEN) do
                        local w = weights(r.list, name, item)
                        right = right and #w == 1 and near(w[1], p[1] / p[2] * modifier)
                    end
                    for _, x in pairs(d) do right = right and x[3] == P .. item and not finite(x[1]) end
                    check(label .. "：只有三張清單的 " .. item .. " 變成 標準÷顏色除數×倍率，其餘逐項相同",
                        right and count(d) == 3 and count(diff(before.suburbs, r.suburbs, "", {})) == 0 and nonFinite({ r.list, r.suburbs }) == 0)
                    check(label .. "：改完才重讀 1 次、再觸發不重讀、印 1 行",
                        r.parses == 1 and r.parsedBad == 0 and r.secondParses == 0 and #r.lines == 1 and r.lines[1]:find("swimsuit weight fixed: ", 1, true) ~= nil)
                end
            end
        end
    end

    -- ===== 什麼都不做的情況 =====
    local r = run({ order = "after", sandbox = { SpawnChanceToggle = false } })
    check("沙盒關掉制服物資：不改、不重讀、不印", r.parses == 0 and #r.lines == 0)
    r = run({ order = "after", tamper = function(list)
        for name, p in pairs(BROKEN) do
            local items = list[name].items
            for i = 1, #items, 2 do if items[i] == P .. "SukumizuWhite" then items[i + 1] = p[1] / 7 end end
        end
    end })
    check("上游自己修好（有限數字）：不改、不重讀、不印", r.parses == 0 and #r.lines == 0
        and near(weights(r.list, "VacationStuff", "SukumizuWhite")[1], 6 / 7))
    local vanilla = run({ upstream = false, mods = {} })
    r = run({ upstream = false, mods = { "seifukuBodies" }, order = "after" })
    check("沒裝 School's Out（只有身體包）：不註冊事件、不重讀、不印、清單和原版相同",
        r.events == vanilla.events and r.parses == 0 and #r.lines == 0 and count(diff(vanilla.list, r.list, "", {})) == 0)
    r = run({ order = "after", client = true })
    check("MP 客戶端：不註冊、不改、不印", r.zones == 0 and r.parses == 0 and #r.lines == 0 and nonFinite({ r.list }) == 3)
    r = run({ order = "after", mods = { "\\seifuku" } })
    check("mod id 帶 \\ 前綴也會修", r.parses == 1 and nonFinite({ r.list }) == 0)

    -- ===== 裝了但對不上：不改、印原因；其他清單照修 =====
    local function shifted(list) -- VacationStuff 壞的那件前面插進別的東西
        local items = list.VacationStuff.items
        for i = 1, #items, 2 do
            if items[i] == P .. "SukumizuWhite" then
                table.insert(items, i, 1)
                table.insert(items, i, "Base.Spoon")
                return
            end
        end
    end
    r = run({ order = "after", tamper = shifted })
    check("前一對不是同色另一款：那張不改、印 NOT fixed，另外兩張照修、重讀 1 次",
        weights(r.list, "VacationStuff", "SukumizuWhite")[1] == math.huge and nonFinite({ r.list }) == 1 and r.parses == 1 and #r.lines == 2
        and r.lines[1]:find("NOT fixed in VacationStuff: no finite Base.FemaleUniform_SukumizuWhiteNewType right before", 1, true) ~= nil)
    r = run({ order = "after", tamper = function(list)
        for name in pairs(BROKEN) do
            local items = list[name].items
            for i = 1, #items, 2 do if items[i] == P .. "SukumizuWhiteNewType" then items[i + 1] = math.huge end end
        end
    end })
    check("前一對自己也是無限大：不改、不重讀、每件印原因", r.parses == 0 and nonFinite({ r.list }) == 6 and #r.lines == 6)
    local real = U.readFile(COMMON .. "shared/seifuku_defines.lua")
    local function rewritten(from, to)
        local s, e = real:find(from, 1, true)
        return real:sub(1, s - 1) .. to .. real:sub(e + 1)
    end
    for label, text in pairs({
        ["上游改寫了那條除法"] = rewritten("int_standard_chance / int_alt_type_divisor", "int_standard_chance / int_alt_type_divisor * 0.5"),
        ["上游改寫了用商數的那一行"] = rewritten("int_alt_chance / int_alt_color_divisor", "int_alt_chance / int_alt_color_divisor * 0.5"),
        ["讀不到上游的檔"] = false }) do
        r = run({ order = "after", defines = text })
        check(label .. "：不改、不重讀、三張各印一行原因", r.parses == 0 and nonFinite({ r.list }) == 3 and #r.lines == 3
            and r.lines[1]:find("NOT fixed in ClothingStoresSummer: upstream changed its swimsuit formula", 1, true) ~= nil)
    end
    r = run({ order = "after", tamper = function(list)
        list.Gifts.items = { P .. "SukumizuWhiteNewType", 1, P .. "SukumizuWhite", math.huge }
        list.LaundryLoad6 = nil
        table.insert(list.VacationStuff.items, P .. "SukumizuWhite")
    end })
    check("別的清單有同樣一對、少一張清單、清單尾巴少一格：只改剩下兩張，不出錯",
        nonFinite({ r.list }) == 1 and r.parses == 1 and #r.lines == 1 and r.lines[1]:find("VacationStuff", 1, true) ~= nil)
    r = run({ order = "after", tamper = function(list)
        for name in pairs(BROKEN) do
            local items = list[name].items
            for i = 1, #items, 2 do if items[i] == P .. "SukumizuWhite" then items[i + 1] = -math.huge end end
        end
    end })
    check("負無限大也會改", r.parses == 1 and nonFinite({ r.list }) == 0)
    r = run({ order = "after", tamper = function(list)
        table.insert(list.Gifts.items, "Base.Spoon") table.insert(list.Gifts.items, math.huge)
        list.MspEmpty = {}
    end })
    check("別的物品是無限大、清單沒有 items：不碰、不出錯", nonFinite({ r.list }) == 1 and r.parses == 1 and #r.lines == 1)
end

rawPrint("== School's Out 泳裝權重補丁（" .. ROOT .. "）")
suite()

if arg and arg[1] == "--mutants" then
    -- { 名稱, 原文, 換成, … }
    local mutants = {
        { "不檢查 mod", 'if not (mods:contains(MOD_ID) or mods:contains("\\\\" .. MOD_ID)) then return end', "" },
        { "不認 \\ 前綴", ' or mods:contains("\\\\" .. MOD_ID)', "" },
        { "mod id 寫錯", 'local MOD_ID = "seifuku"', 'local MOD_ID = "seifukuBodies"' },
        { "客戶端也做", "if isClient() then return end", "" },
        { "太早做", "Events.OnLoadedMapZones.Add(fixWeights)", "Events.OnInitGlobalModData.Add(fixWeights)" },
        { "忘了重讀", "    ItemPickerJava.Parse()\n", "" },
        { "每次都重讀", "    if #fixed == 0 then return end\n", "" },
        { "重讀兩次", "    ItemPickerJava.Parse()\n", "    ItemPickerJava.Parse()\n    ItemPickerJava.Parse()\n" },
        { "只認無限大、不認 NaN", "not isFinite(weight) then", "weight == math.huge then" },
        { "有限的也改", ' and type(weight) == "number" and not isFinite(weight) then', " then" },
        { "不管物品都改", "local other, weight = SAME_COLOR[items[i]], items[i + 1]", "local other, weight = items[i - 2], items[i + 1]" },
        { "寫成 0", "items[i + 1] = items[i - 1]", "items[i + 1] = 0" },
        { "不核對前一對的名稱", "items[i - 2] == other and ", "" },
        { "不核對前一對的數字", " and isFinite(items[i - 1]) then", " then" },
        { "對不上不報", 'print(PREFIX .. " swimsuit weight NOT fixed in "', 'local _ = (PREFIX .. " swimsuit weight NOT fixed in "' },
        { "清單不見就出錯", "list and list.items or {}", "list.items" },
        { "先重讀才改", "items[i + 1] = items[i - 1]\n", "if #fixed == 0 then ItemPickerJava.Parse() end items[i + 1] = items[i - 1]\n", "    ItemPickerJava.Parse()\n    print", "    print" },
        { "不看上游公式", "unchanged = formulaUnchanged()", "unchanged = true" },
        { "讀不到檔就出錯", "local ok, found = pcall(function()", "local ok, found = true, (function()", "        return n == 2\n    end)", "        return n == 2\n    end)()" },
        { "少看一行公式", "return n == 2", "return n >= 1" },
        { "掃到別的清單", 'local LISTS = { "ClothingStoresSummer", "VacationStuff", "LaundryLoad6" }', 'local LISTS = { "ClothingStoresSummer", "VacationStuff", "LaundryLoad6", "Gifts" }' },
        { "少認一件", '    ["Base.FemaleUniform_SukumizuNewType"] = "Base.FemaleUniform_Sukumizu",\n', "" },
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
        rawPrint((killed and "  KILLED    " or "  SURVIVED  ") .. m[1] .. (ok and "" or "（" .. tostring(err):sub(1, 90) .. "）"))
    end
    MUTATION = nil
    check("所有突變都被抓到", survived == 0)
end

rawPrint(string.format("結果：%d PASS，%d FAIL", pass, fail))
os.exit(fail == 0 and 0 or 1)
