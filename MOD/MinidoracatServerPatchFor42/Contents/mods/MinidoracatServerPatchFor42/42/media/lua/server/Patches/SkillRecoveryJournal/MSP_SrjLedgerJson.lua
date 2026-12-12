--[[
MSP_SrjLedgerJson — Skill Recovery Journal 的帳本 JSON 存讀會把中文等非 ASCII 字壞掉

【上游】Skill Recovery Journal（Workshop 2503622437，mod id SkillRecoveryJournal，作者 Chuckleberry Finn；42.22.2 載入 `42.20.1/`）。
upstream.json 有登記（上游 LICENSE 禁止散布其檔案，repo 不留上游快照）。

【缺陷】帳本（每個帳號一個 JSON 檔）由 shared/Skill Recovery Journal ModData.lua 的 local jsonEncode／jsonDecode 存讀，
經表欄位 SRJ_ModDataHandler.jsonEncode／jsonDecode 給 Ledger 用（同檔掛表處；Ledger.lua 存檔與讀檔時才取欄位）。
Kahlua 的字串是 UTF-16 code unit（StringLib.java:720-769，42.22.2），上游卻把它當 UTF-8 位元組處理：
- encode：code unit 0x80～0xF7 被當成多位元組 UTF-8 的開頭，吃掉後面的字元，寫出錯的 \uXXXX；
- decode：每個 \uXXXX 都轉成 UTF-8 位元組串，所以連原版自己寫的 \u 中文也讀不回原字。
結果是帳號名、作者名含中文的帳本存讀後鍵對不上，日誌讀不回技能。上游 issue #154。

【修法】包住兩個表欄位，不含、不改上游程式：
- encode：深拷貝值，值與字串鍵裡每個不在 \t \n \r、空白～~ 的 code unit（含 "\1" 本身）換成 "\1" 加 4 位 hex，
  交上游 encode（它只會看到 ASCII，不會拆壞）；輸出裡的 "\1XXXX" 換回：小於 0x20 或任何 surrogate（emoji 的成對 surrogate 也算，
  一次只看一個 code unit 分不出成對）寫 \uXXXX，其他寫原字。
  深拷貝是必要的：上游遞迴呼叫的是 local jsonEncode，只換表欄位攔不到內層。
- decode：先把 \uXXXX（≥ 0x80）換成那一個 code unit、\b \f 換成控制字元，其餘反斜線組合原樣保留，再交上游（錯誤照上游回 nil, err）。
和以前的伺服器修補寫出的檔互相讀得回（只差在 \n \r \t 舊修補寫成 \u000a 這類）；原版寫的 \u 帳本與原樣 UTF-8 帳本也都讀得回。
Kahlua 的 gsub 和標準 Lua 不同（StringLib.java:1429-1452、:1579-1587）：pattern 有 capture 時回呼只收到第一個 capture，
回 nil 時填回第一個 capture 而不是整段比對、回 false 寫成 "null"。所以兩個回呼的 pattern 都不放 capture，每條路都回字串。

【自檢】OnInitGlobalModData 先用探針（中文、é、emoji、孤立 surrogate、"\1"、控制字元、引號反斜線、字面 \\u、巢狀表與非 ASCII 鍵）
測上游原樣往返：正確就不包、印 not needed（上游已修好，或檔案已被別的方式改寫；那種檔再疊包裝反而會壞）。
不正確才測包裝，包裝也不正確就不動上游、印 NOT installed；通過才寫進表、印 installed。
安裝時機：SRJ 只在玩家建立、收到客戶端指令、存檔、加經驗之後碰帳本（Shared Events.lua），都在 OnInitGlobalModData
（GlobalModData.java:51-55）之後；require 回傳的是上游載入時的同一張表（LuaManager.java:1349-1351、:5701-5716 的 loaded 快取）。

【為什麼不改上游】上游 LICENSE 禁止修改、散布其檔案；包裝只是呼叫它的兩個函式。上游修好後探針通過，本補丁自動不作用。

【軟依賴】不 require 上游 MOD。MP 客戶端（帳本只在伺服器與單機存讀，Ledger.lua isAuthoritative）、或 getActivatedMods() 沒有
SkillRecoveryJournal 就直接 return：不註冊事件、不印 log。

【E2E】MSP_SrjLedgerJson.original 是上游原本的兩個函式；負對照在該場第一次存讀帳本之前放回表欄位。
正式服監控（scripts/remote/patch_status_watch.py）看 "ledger JSON fix" 這行，改字樣要一起改。

【上游更新時要重核】見 upstream.json SkillRecoveryJournal 那筆的 recheck；離線測試 scripts/test_srj_ledger_json.lua 的「前提」FAIL＝上游改了。
]]

local PREFIX = "[MinidoracatServerPatchFor42][SkillRecoveryJournal] ledger JSON fix"

if isClient() then return end
local mods = getActivatedMods()
if not (mods:contains("SkillRecoveryJournal") or mods:contains("\\SkillRecoveryJournal")) then return end

local function hexOf(c) return string.format("\1%04x", c:byte()) end
local function sanitize(s) return (s:gsub("[^\t\n\r\32-\126]", hexOf)) end

local function copy(v)
    local t = type(v)
    if t == "string" then return sanitize(v) end
    if t ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do
        if type(k) == "string" then k = sanitize(k) end
        out[k] = copy(x)
    end
    return out
end

local function restore(m)
    local hex = m:sub(2)
    local cp = tonumber(hex, 16)
    if cp < 0x20 or (cp >= 0xD800 and cp <= 0xDFFF) then return "\\u" .. hex end
    return string.char(cp)
end

local function unescape(m)
    local e = m:sub(2, 2)
    if e == "u" and #m == 6 then
        local cp = tonumber(m:sub(3), 16)
        if cp >= 0x80 then return string.char(cp) end
    elseif e == "b" then return "\8" .. m:sub(3)
    elseif e == "f" then return "\12" .. m:sub(3)
    end
    return m
end

local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

-- 探針只在 Kahlua 建（string.char 大於 255 在標準 Lua 會丟錯）
local function probe(encode, decode)
    local zh = string.char(0x6e2c, 0x8a66, 0x73a9, 0x5bb6)
    local controls = {}
    for cp = 0, 31 do controls[#controls + 1] = string.char(cp) end
    local record = {
        zh = zh,
        latin = string.char(0xe9) .. "t" .. string.char(0xe9),
        mixed = string.char(0xc3, 0xa9, 0xf7) .. "abc",
        emoji = string.char(0xd83d, 0xde00),
        high = string.char(0xd800),
        low = string.char(0xdc00),
        sentinel = "\1",
        fakeSentinel = "\1" .. "0041",
        literal = "\\u6e2c",
        quoted = 'q " b \\ n\n r\r t\t',
        controls = table.concat(controls),
        edge = string.char(0x7f, 0xfffe, 0xffff),
        list = { zh, "ascii", 42.5, 18825 },
    }
    record[zh] = { [string.char(0xe9)] = 1, [string.char(0xd800)] = 2, plain = "x" }
    local ok, result = pcall(function()
        local text = encode(record)
        if type(text) ~= "string" then return false end
        return same(decode(text), record)
    end)
    return ok and result == true
end

local function install()
    local ok, handler = pcall(require, "Skill Recovery Journal ModData")
    local encode = ok and type(handler) == "table" and handler.jsonEncode
    local decode = ok and type(handler) == "table" and handler.jsonDecode
    if type(encode) ~= "function" or type(decode) ~= "function" then
        print(PREFIX .. " NOT installed: SRJ_ModDataHandler.jsonEncode/jsonDecode not found; re-check upstream.json recheck notes")
        return
    end
    if MSP_SrjLedgerJson and encode == MSP_SrjLedgerJson.encode then return end
    if probe(encode, decode) then
        print(PREFIX .. " not needed (upstream codec already round-trips non-ASCII text)")
        return
    end
    local function wrappedEncode(val, ...)
        local text = encode(copy(val), ...)
        if not text:find("\1", 1, true) then return text end -- 全是 ASCII 的帳本不必再掃一次
        return (text:gsub("\1%x%x%x%x", restore))
    end
    local function wrappedDecode(str)
        if type(str) ~= "string" or not str:find("\\", 1, true) then return decode(str) end
        return decode((str:gsub("\\.%x?%x?%x?%x?", unescape)))
    end
    if not probe(wrappedEncode, wrappedDecode) then
        print(PREFIX .. " NOT installed: wrapped codec failed its self-test; re-check upstream.json recheck notes")
        return
    end
    handler.jsonEncode, handler.jsonDecode = wrappedEncode, wrappedDecode
    MSP_SrjLedgerJson = { original = { encode = encode, decode = decode }, encode = wrappedEncode, decode = wrappedDecode }
    print(PREFIX .. " installed (ledger files keep non-ASCII names intact)")
end

Events.OnInitGlobalModData.Add(install)
