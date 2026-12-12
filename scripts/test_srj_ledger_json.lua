-- 離線測試：Skill Recovery Journal 帳本 JSON 包裝（MSP_SrjLedgerJson）。載入「未修改的」上游（本機 Steam 訂閱副本）
--   Skill Recovery Journal <不高於 42.22 的最大版本目錄>/media/lua/shared/Skill Recovery Journal ModData.lua
-- 必須在遊戲的 Kahlua 跑：Kahlua 字串是 UTF-16 code unit（string.char 可大於 255），gsub 回呼規則也和標準 Lua 不同
-- （StringLib.java:1429-1452、:1579-1587，42.22.2）；標準 Lua 下上游本來就正確，驗不到修補。
-- 用標準 Lua 執行時，本檔自己呼叫 scripts/KahluaRun.java（需要 PATH 上的 JDK；遊戲附的 JRE 沒有編譯器）。
--   lua scripts/test_srj_ledger_json.lua             行為與邊界
--   lua scripts/test_srj_ledger_json.lua --mutants   另對補丁植入錯誤，確認測試抓得到
-- 遊戲目錄預設 D:/SteamLibrary/steamapps/common/ProjectZomboid（PZ_GAME_DIR 可改），Workshop 目錄同（PZ_WORKSHOP_DIR）。
-- 標籤用英文：Kahlua 編譯器把字串字面值的非 ASCII 字元截成低位 byte（家族 pitfalls.md「非 ASCII 字串字面值」），中文標籤會印成亂碼。

if not KAHLUA_RUN then
    local game = os.getenv("PZ_GAME_DIR") or "D:/SteamLibrary/steamapps/common/ProjectZomboid"
    local workshop = os.getenv("PZ_WORKSHOP_DIR") or "D:/SteamLibrary/steamapps/workshop/content/108600"
    local extra = { '"' .. workshop .. '"' }
    for i = 1, #arg do extra[#extra + 1] = '"' .. arg[i] .. '"' end
    local ok = os.execute(string.format(
        'java -Dstdout.encoding=UTF-8 -cp "%s/projectzomboid.jar" scripts/KahluaRun.java "%s" scripts/test_srj_ledger_json.lua %s',
        game, game, table.concat(extra, " ")))
    os.exit(ok and 0 or 1)
end

-- ===== 以下在 Kahlua 內執行 =====
local WORKSHOP = arg[1]
local MUTANTS = arg[2] == "--mutants"
local ROOT = WORKSHOP .. "/2503622437/mods/Skill Recovery Journal/"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/SkillRecoveryJournal/MSP_SrjLedgerJson.lua"
local TMP = "temp/srj-ledger-roundtrip.json"
local GAME_VERSION = 42 * 1000 + 22 -- 42.22.2：載入不高於它的最大版本目錄（ZomboidFileSystem.java:463-479）

-- 同 scripts/test_damn_repair_tarp.lua 的 versionKey／pickVersion（ZomboidFileSystem.java:463-479、:569-579）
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
local function split(text)
    local out = {}
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do if line ~= "" then out[#out + 1] = line end end
    return out
end
local VERSION = pickVersion(split(assert(listDir(ROOT), "cannot list " .. ROOT)))
local SHARED = ROOT .. VERSION .. "/media/lua/shared/"
local UPSTREAM = SHARED .. "Skill Recovery Journal ModData.lua"
local UPSTREAM_SRC = assert(readFile(UPSTREAM), "cannot read upstream " .. UPSTREAM)
local LEDGER_SRC = assert(readFile(SHARED .. "Skill Recovery Journal Ledger.lua"), "cannot read Ledger.lua")

local pass, fail = 0, 0
local rawPrint = stdout
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, active, side, module, requireMode
print = function(...)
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
isClient = function() return side == "client" end
isServer = function() return side == "server" end
getActivatedMods = function() return { contains = function(_, id) return active[id] == true end } end
require = function(name)
    if requireMode == "throw" then error("module not found: " .. name) end
    if requireMode == "nil" or name ~= "Skill Recovery Journal ModData" then return nil end
    return module
end

local MUTATION
local MISSING = "mutation text not found: "
local function loadPatch()
    local source = assert(readFile(PATCH))
    if MUTATION then
        local s, e = source:find(MUTATION[1], 1, true)
        assert(s, MISSING .. MUTATION[1])
        source = source:sub(1, s - 1) .. MUTATION[2] .. source:sub(e + 1)
    end
    assert(loadstring(source, "@" .. PATCH))()
end
local function freshModule() return assert(loadstring(UPSTREAM_SRC, "@" .. UPSTREAM))() end

-- opts.patch："after"＝上游先載入；"before"＝補丁先載入；nil＝不載入補丁。opts.prepare(module) 在安裝前改上游表
local function reset(opts)
    opts = opts or {}
    handlers, printed = {}, {}
    active = opts.mods or { SkillRecoveryJournal = true, MinidoracatServerPatchFor42 = true }
    side = opts.side or "server"
    requireMode = opts.require
    MSP_SrjLedgerJson = nil
    if opts.patch == "before" then loadPatch() end
    module = freshModule()
    if opts.prepare then opts.prepare(module) end
    if opts.patch == "after" then loadPatch() end
    fire("OnInitGlobalModData", true)
end

local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
local function roundtrips(value)
    local ok, result = pcall(function() return same(module.jsonDecode(module.jsonEncode(value)), value) end)
    return ok and result == true
end

local NATIVE = string.char(0x6e2c, 0x8a66, 0x73a9, 0x5bb6) .. "-123"
local ZH = string.char(0x6e2c, 0x8a66)

local function suite()
    -- 1. 前提（失敗＝上游可能已修或改了結構，照 upstream.json SkillRecoveryJournal 的 recheck 重核）
    check("premise: Ledger calls jsonEncode/jsonDecode through the module table",
        LEDGER_SRC:find('require "Skill Recovery Journal ModData"', 1, true) ~= nil
        and LEDGER_SRC:find("SRJ_ModDataHandler.jsonEncode(", 1, true) ~= nil
        and LEDGER_SRC:find("SRJ_ModDataHandler.jsonDecode(", 1, true) ~= nil)
    reset()
    local origEncode, origDecode = module.jsonEncode, module.jsonDecode
    check("premise: upstream table has both codec functions", type(origEncode) == "function" and type(origDecode) == "function")
    check("premise: upstream as-is breaks a CJK account name", not roundtrips(NATIVE))
    check("premise: upstream as-is breaks e-acute followed by ASCII", not roundtrips(string.char(0xe9) .. "abc"))

    -- 2. 兩種載入順序都裝上
    for _, order in ipairs({ "after", "before" }) do
        reset({ patch = order })
        check(order .. ": installs at OnInitGlobalModData, one event, one 'installed' line",
            count("OnInitGlobalModData") == 1 and #printed == 1 and printedMatching("ledger JSON fix installed") == 1
            and MSP_SrjLedgerJson ~= nil and module.jsonEncode == MSP_SrjLedgerJson.encode
            and module.jsonDecode == MSP_SrjLedgerJson.decode
            and type(MSP_SrjLedgerJson.original.encode) == "function" and type(MSP_SrjLedgerJson.original.decode) == "function")
    end

    -- 3. 存讀往返
    reset({ patch = "after" })
    local enc, dec = module.jsonEncode, module.jsonDecode
    local up = MSP_SrjLedgerJson and MSP_SrjLedgerJson.original or { encode = origEncode, decode = origDecode }
    check("round trip: CJK account name", roundtrips(NATIVE))
    check("round trip: ASCII account name", roundtrips("Player_123-name"))
    check("round trip: e-acute, e-acute + ASCII, 0xF7 lead", roundtrips(string.char(0xe9)) and roundtrips(string.char(0xe9) .. "abc")
        and roundtrips(string.char(0xf7, 0x41)))
    check("round trip: emoji (surrogate pair)", roundtrips(string.char(0xd83d, 0xde00)))
    check("round trip: quote, backslash, newline, tab", roundtrips('quote " slash \\ newline\n tab\t'))
    local controlsOk = true
    for cp = 0, 31 do controlsOk = controlsOk and roundtrips(string.char(cp)) end
    check("round trip: each control char 0-31", controlsOk)
    check("round trip: \\1, \\1 + 4 hex digits, literal \\u", roundtrips("\1") and roundtrips("\1" .. "0041")
        and roundtrips("\\u0001") and roundtrips("\\u6e2c"))
    check("round trip: DEL, U+FFFE, U+FFFF", roundtrips(string.char(0x7f, 0xfffe, 0xffff)))
    local units = {}
    local list = {}
    for cp = 0, 0x3ff do list[#list + 1] = cp end
    for _, cp in ipairs({ 0xd7ff, 0xd800, 0xdbff, 0xdc00, 0xdfff, 0xe000, 0xfffd }) do list[#list + 1] = cp end
    for _, cp in ipairs(list) do
        units["v" .. cp] = string.char(cp)
        units[string.char(cp) .. "k"] = cp
    end
    check("round trip: code units 0-0x3FF and surrogate edges, as values and keys", roundtrips(units))
    check("writes CJK raw, not escaped", enc(NATIVE) == '"' .. NATIVE .. '"')
    check("reads a legacy \\u-escaped account name", dec('"\\u6e2c\\u8a66\\u73a9\\u5bb6-123"') == NATIVE)
    check("reads an escaped surrogate pair", dec('"\\ud83d\\ude00"') == string.char(0xd83d, 0xde00))
    check("does not decode a literal \\\\u twice", dec('"\\\\u6e2c"') == "\\u6e2c")
    check("reads \\b and \\f", dec('"\\b\\f"') == string.char(8, 12))
    check("reads \\u below 0x80 (quote, backslash)", dec('"a\\u0022b\\u005cc"') == 'a"b\\c')
    local first, second = string.char(0xc3, 0xa9), string.char(0xe9)
    local distinct = {}
    distinct[first] = 11
    distinct[second] = 22
    local restored = dec(enc(distinct))
    check("distinct keys stay distinct", restored and restored[first] == 11 and restored[second] == 22)

    local ledger = { journals = {} }
    ledger.journals[NATIVE] = {
        author = ZH,
        identity = { username = NATIVE },
        gainedXP = { Cooking = 18825, Mechanics = 42.5 },
        usedXP = { Cooking = 15, flat = { Cooking = 2 } },
        list = { ZH, "ascii", 42.5 },
    }
    local stable = true
    local current = ledger
    for _ = 1, 3 do
        current = dec(enc(current))
        stable = stable and same(current, ledger)
    end
    check("ledger shape survives 3 save/load cycles (nested CJK, arrays, decimals)", stable)

    -- 4. ASCII 資料：包裝前後寫出的位元組相同、形狀解讀相同
    local ascii = { journals = { Player_1 = { gainedXP = { Cooking = 18825 } } }, list = { 1, 2.5, 'a"b\\c\nd' } }
    check("ASCII ledger: output identical to upstream as-is", enc(ascii) == up.encode(ascii))
    local shapesOk = true
    for _, t in ipairs({ { 1, 2, 3 }, { [1] = 1, [3] = 3 }, {}, { a = {} }, { 1, { x = 2 } } }) do
        shapesOk = shapesOk and same(dec(enc(t)), up.decode(up.encode(t)))
    end
    check("array, sparse, empty, mixed: same shape as upstream as-is", shapesOk)

    -- 5. 原版寫的帳本讀得回（CJK 的 code unit 都 ≥ 0xF8，上游原樣寫得對、讀不對）
    local legacy = up.encode({ journals = { [ZH] = { gainedXP = { Cooking = 7 } } } })
    local legacyRead = dec(legacy)
    check("ledger written by upstream as-is (\\u escapes) reads back", legacy:find("\\u", 1, true) ~= nil and legacyRead
        and legacyRead.journals[ZH] and legacyRead.journals[ZH].gainedXP.Cooking == 7)

    -- 6. 錯誤約定照上游
    local a1, a2 = dec("{")
    local b1, b2 = up.decode("{")
    check("broken JSON: nil plus the same error as upstream", a1 == nil and a2 ~= nil and a2 == b2 and b1 == nil)
    check("nil and empty string: nil", dec(nil) == nil and dec("") == nil)

    -- 7. 落檔：Java 用 UTF-8 寫再讀回（孤立 surrogate 要寫成 \u，否則 UTF-8 寫不出來）
    local file = { journals = {} }
    file.journals[NATIVE] = { identity = { username = NATIVE }, gainedXP = { Cooking = 18825 } }
    local controls = {}
    for cp = 0, 31 do controls[#controls + 1] = string.char(cp) end
    file.controls = table.concat(controls)
    file.literalEscape = "\\u6e2c"
    file.orphans = {}
    file.orphans[string.char(0xd800)] = 11
    file.orphans[string.char(0xdc00)] = 22
    file.orphanValues = { string.char(0xd800), string.char(0xdc00) }
    file.distinct = distinct
    file.emoji = string.char(0xd83d, 0xde00)
    check("UTF-8 file write and read back: unchanged", writeFileUtf8(TMP, enc(file)) and same(dec(readFile(TMP)), file))
end

local function installCases()
    -- 8. 上游已修好（或檔案已被改寫）：探針通過就不包、印 not needed
    reset({ patch = "after" })
    local fixedEncode, fixedDecode = module.jsonEncode, module.jsonDecode
    reset({ patch = "after", prepare = function(m) m.jsonEncode, m.jsonDecode = fixedEncode, fixedDecode end })
    check("upstream codec already correct: 'not needed', no wrap, no global", printedMatching("ledger JSON fix not needed") == 1
        and #printed == 1 and module.jsonEncode == fixedEncode and module.jsonDecode == fixedDecode and MSP_SrjLedgerJson == nil)

    -- 9. 包裝自檢不過：不動上游、印 NOT installed
    local brokenEncode
    reset({ patch = "after", prepare = function(m)
        local raw = m.jsonEncode
        brokenEncode = function(v, ...) return (raw(v, ...):gsub("\1", "\\u0001")) end
        m.jsonEncode = brokenEncode
    end })
    check("upstream escapes \\1: wrapper self-test fails, 'NOT installed', table untouched",
        printedMatching("ledger JSON fix NOT installed") == 1 and module.jsonEncode == brokenEncode and MSP_SrjLedgerJson == nil)

    -- 10. 找不到 codec
    reset({ patch = "after", prepare = function(m) m.jsonEncode = nil end })
    check("no jsonEncode field: 'NOT installed'", printedMatching("ledger JSON fix NOT installed") == 1 and MSP_SrjLedgerJson == nil)
    reset({ patch = "after", require = "nil" })
    check("require returns nil: 'NOT installed', no error", printedMatching("ledger JSON fix NOT installed") == 1)
    reset({ patch = "after", require = "throw" })
    check("require throws: 'NOT installed', no error", printedMatching("ledger JSON fix NOT installed") == 1)

    -- 11. 安裝條件
    reset({ patch = "after", side = "sp", mods = { ["\\SkillRecoveryJournal"] = true } })
    check("single player, mod id written as \\SkillRecoveryJournal: installs", printedMatching("ledger JSON fix installed") == 1
        and MSP_SrjLedgerJson ~= nil)
    reset({ patch = "after", mods = { MinidoracatServerPatchFor42 = true } })
    check("SRJ not active: no event, no global, no log", count("OnInitGlobalModData") == 0 and MSP_SrjLedgerJson == nil
        and #printed == 0)
    reset({ patch = "after", side = "client" })
    check("MP client: no event, no wrap, no log", count("OnInitGlobalModData") == 0 and MSP_SrjLedgerJson == nil
        and #printed == 0)

    -- 12. 再觸發：不重包
    reset({ patch = "after" })
    local wrapped = module.jsonEncode
    loadPatch()
    fire("OnInitGlobalModData", true)
    check("fires again: no double wrap, no second line", module.jsonEncode == wrapped and #printed == 1)
end

rawPrint("== Skill Recovery Journal ledger JSON wrapper (upstream " .. VERSION .. ", Kahlua)")
check("version dir picked like the game: 42.20.1 over 42.19, nothing above 42.22",
    pickVersion({ "42.19", "42.20.1", "42.23", "common", "mod.info" }) == "42.20.1")
local function all()
    suite()
    installCases()
end
all()

if MUTANTS then
    local mutants = {
        { "unescape pattern with a capture", [==["\\.%x?%x?%x?%x?"]==], [==["\\(.)%x?%x?%x?%x?"]==] },
        { "string keys not converted", '        if type(k) == "string" then k = sanitize(k) end\n', "" },
        { "\\1 itself not escaped", [==["[^\t\n\r\32-\126]"]==], [==["[^\1\t\n\r\32-\126]"]==] },
        { "lone surrogates written raw", "if cp < 0x20 or (cp >= 0xD800 and cp <= 0xDFFF) then", "if cp < 0x20 then" },
        { "\\u below 0x80 also converted", "if cp >= 0x80 then return string.char(cp) end", "return string.char(cp)" },
        { "no deep copy", "out[k] = copy(x)", "out[k] = x" },
        { "\\b not handled", [==[    elseif e == "b" then return "\8" .. m:sub(3)
]==], "" },
        { "restore pattern with a capture", [==["\1%x%x%x%x"]==], [==["\1(%x%x%x%x)"]==] },
        { "upstream as-is not probed first", "if probe(encode, decode) then", "if false then" },
        { "wrapper installed without self-test", "if not probe(wrappedEncode, wrappedDecode) then", "if false then" },
        { "no re-wrap guard", "    if MSP_SrjLedgerJson and encode == MSP_SrjLedgerJson.encode then return end\n", "" },
        { "installs at load time", "Events.OnInitGlobalModData.Add(install)", "install()" },
        { "installs on MP client", "if isClient() then return end", "" },
        { "no active-mod check",
            [==[if not (mods:contains("SkillRecoveryJournal") or mods:contains("\\SkillRecoveryJournal")) then return end]==], "" },
        { "\\SkillRecoveryJournal not recognized", [==[ or mods:contains("\\SkillRecoveryJournal")]==], "" },
        { "require not guarded by pcall", 'pcall(require, "Skill Recovery Journal ModData")', 'true, require("Skill Recovery Journal ModData")' },
    }
    rawPrint("== mutants")
    local survived = 0
    for _, m in ipairs(mutants) do
        MUTATION = { m[2], m[3] }
        local before, beforePass = fail, pass
        quiet = true
        local ok, err = pcall(all)
        quiet = false
        local missing = not ok and tostring(err):find(MISSING, 1, true) ~= nil
        local killed = not missing and (not ok or fail > before)
        fail, pass = before, beforePass
        if not killed then survived = survived + 1 end
        rawPrint((killed and "  KILLED    " or "  SURVIVED  ") .. m[1] .. (ok and "" or " (" .. tostring(err):sub(1, 80) .. ")"))
    end
    MUTATION = nil
    check("every mutant is killed", survived == 0)
end

rawPrint(string.format("result: %d PASS, %d FAIL", pass, fail))
return fail
