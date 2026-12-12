-- 離線測試：Neat Building 玻璃牆／大門送新物件（MSP_NeatBuildingReplaceObject）。載入「未修改的」上游（本機 Steam 訂閱副本）
--   Neat_Building <不高於 42.22 的最大版本目錄>/media/lua/server/buildrecipecode/nb_buildrecipecode.lua
-- 假引擎：格子有 special objects（AddSpecialObject 加入、transmitRemoveItemFromSquare 移除），instanceof 看類別名；
-- 建造結尾照抄原版 ISBuildIsoEntity:create 收到 OnCreate 回傳值之後的判斷（server/BuildingObjects/ISBuildIsoEntity.lua:748-771，42.22.2），
-- 每次都用名字從全域找 OnCreate，同引擎（BaseCraftingLogic.callLuaObject）。
--   lua scripts/test_neat_building_replace.lua             行為與邊界
--   lua scripts/test_neat_building_replace.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local WORKSHOP = (os.getenv("PZ_WORKSHOP_DIR") or "D:/SteamLibrary/steamapps/workshop/content/108600") .. "/"
local ROOT = WORKSHOP .. "3536052310/mods/Neat_Building/"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/Neat_Building/MSP_NeatBuildingReplaceObject.lua"
local GAME_VERSION = 42 * 1000 + 22 -- 42.22.2：載入不高於它的最大版本目錄（ZomboidFileSystem.java:463-479）

local function readFile(path)
    local fh = assert(io.open(path, "rb"))
    local s = fh:read("a")
    fh:close()
    return s
end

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
local function listLines(cmd)
    local p = assert(io.popen(cmd))
    local names = {}
    for name in p:lines() do names[#names + 1] = name end
    p:close()
    return names
end
local VERSION = pickVersion(listLines('dir /b "' .. ROOT:gsub("/", "\\") .. '"'))
local UPSTREAM = ROOT .. VERSION .. "/media/lua/server/buildrecipecode/nb_buildrecipecode.lua"
local UPSTREAM_SRC = readFile(UPSTREAM)

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, active, side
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

function isClient() return side == "client" end
function isServer() return side == "server" end
function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
function getCell() return {} end
function copyTable(t) local o = {} for k, v in pairs(t) do o[k] = v end return o end
function instanceof(o, cls) return type(o) == "table" and o.cls == cls end

local function javaList(items)
    return { size = function() return #items end, get = function(_, i) return items[i + 1] end }
end
local function newSquare()
    local sq = { special = {}, removed = {} }
    function sq:getSpecialObjects() return javaList(self.special) end
    function sq:AddSpecialObject(o) self.special[#self.special + 1] = o; o.square = self end
    function sq:transmitRemoveItemFromSquare(o)
        for i, x in ipairs(self.special) do if x == o then table.remove(self.special, i); break end end
        self.removed[#self.removed + 1] = o
        o.square = nil
    end
    return sq
end
local function newObject(cls, sprite)
    local o = { cls = cls, sprite = sprite, md = {} }
    function o:getSquare() return self.square end
    function o:getSprite() return self.sprite end
    function o:getNorth() return true end
    function o:getName() return "name" end
    function o:getModData() return self.md end
    function o:getKeyId() return 7 end
    function o:getHealth() return 300 end
    for _, k in ipairs({ "setName", "setModData", "setKeyId", "setIsLocked", "setLockedByKey", "setHealth" }) do
        o[k] = function() end
    end
    return o
end
IsoWindow = { new = function(_, _, sprite) return newObject("IsoWindow", sprite) end }
IsoDoor = { new = function(_, _, sprite) return newObject("IsoDoor", sprite) end }

-- 原版 ISBuildIsoEntity:create 的結尾：thumpable 已經加到格子上，呼叫 OnCreate，依回傳值決定送出哪個物件
local function build(onCreate, sprite)
    local sq = newSquare()
    local thumpable = newObject("IsoThumpable", sprite or "glass_wall_0")
    sq:AddSpecialObject(thumpable)
    return sq, thumpable, function(extra)
        if extra then for _, o in ipairs(extra) do sq:AddSpecialObject(o) end end
        local a, b, c = onCreate:match("^([%w_]+)%.([%w_]+)%.([%w_]+)$")
        local fn = _G[a][b][c]
        local result = fn({ thumpable = thumpable, craftRecipeData = {}, character = {}, facing = "S" })
        if result ~= nil then
            if result.objectAlreadyTransmitted then return {} end
            if result.replaceObject and result.object ~= nil then return { result.object } end
            return {}
        end
        return { thumpable }
    end
end
local WINDOW, GATE = "NB_BuildRecipeCode.WindowWall.OnCreate", "NB_BuildRecipeCode.BigGate.OnCreate"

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

-- opts.patch：nil＝不載入補丁；"after"＝上游先載入；"before"＝補丁先載入
-- opts.upstream：false＝NB 表在但沒有 WindowWall.OnCreate；"nogate"＝拿掉 BigGate.OnCreate；"none"＝連 NB 表都沒有
local function reset(opts)
    opts = opts or {}
    handlers, printed = {}, {}
    active = opts.mods or { Neat_Building = true, MinidoracatServerPatchFor42 = true }
    side = opts.side or "server"
    NB_BuildRecipeCode, MSP_NeatBuildingReplaceObject = nil, nil
    local function upstream()
        if opts.upstream == "none" then return end
        loadUpstream()
        if opts.upstream == false then NB_BuildRecipeCode.WindowWall.OnCreate = nil end
        if opts.upstream == "nogate" then NB_BuildRecipeCode.BigGate.OnCreate = nil end
    end
    if opts.patch == "before" then loadPatch(); upstream()
    elseif opts.patch == "after" then upstream(); loadPatch()
    else upstream() end
    fire("OnInitGlobalModData", true)
end

local function suite()
    -- 1. 前提：上游原樣送出的是已移除的牆框（失敗＝上游可能已修，照 upstream.json Neat_Building 的 recheck 重核）
    reset()
    local sq, thump, run = build(WINDOW)
    local sent = run()
    check("前提：上游原樣，玻璃牆送出的是已移除的牆框、新窗沒送",
        #sent == 1 and sent[1] == thump and thump.square == nil and #sq.special == 1 and sq.special[1].cls == "IsoWindow")
    sq, thump, run = build(GATE)
    sent = run()
    check("前提：上游原樣，大門也送出已移除的 thumpable", #sent == 1 and sent[1] == thump and sq.special[1].cls == "IsoDoor")

    -- 2. 兩種載入順序：送出新窗／新門
    for _, order in ipairs({ "after", "before" }) do
        reset({ patch = order })
        check(order .. "：OnInitGlobalModData 時裝上兩個、印一行 installed",
            MSP_NeatBuildingReplaceObject ~= nil
            and NB_BuildRecipeCode.WindowWall.OnCreate == MSP_NeatBuildingReplaceObject.wrapper.WindowWall
            and NB_BuildRecipeCode.BigGate.OnCreate == MSP_NeatBuildingReplaceObject.wrapper.BigGate
            and #printed == 1 and printedMatching("window wall fix installed (new windows and gates") == 1)
        sq, thump, run = build(WINDOW)
        sent = run()
        check(order .. "：玻璃牆送出的是格子上的新窗", #sent == 1 and sent[1] ~= thump and sent[1].cls == "IsoWindow"
            and sent[1].square == sq and thump.square == nil)
        sq, thump, run = build(GATE)
        sent = run()
        check(order .. "：大門送出的是格子上的新門", #sent == 1 and sent[1].cls == "IsoDoor" and sent[1].square == sq)
    end

    -- 3. 格子上已有別的窗：只認這次新加的
    reset({ patch = "after" })
    sq, thump, run = build(WINDOW)
    local old = newObject("IsoWindow", "glass_wall_0")
    sent = run({ old })
    check("格子上原本就有同 sprite 的窗：送的是新窗，不是舊窗", #sent == 1 and sent[1] ~= old and sent[1].cls == "IsoWindow"
        and sent[1] ~= thump)

    -- 4. 上游自己回值（作者修好，或檔案被別的方式改寫）：原樣轉交
    reset({ upstream = true })
    local up = NB_BuildRecipeCode.WindowWall.OnCreate
    local marker = { replaceObject = true, object = newObject("IsoWindow", "x") }
    NB_BuildRecipeCode.WindowWall.OnCreate = function(params) up(params); return marker end
    loadPatch()
    fire("OnInitGlobalModData", true)
    sq, thump, run = build(WINDOW)
    local result = NB_BuildRecipeCode.WindowWall.OnCreate({ thumpable = thump })
    check("上游已回傳值：原樣轉交同一個表", result == marker)
    local already = { objectAlreadyTransmitted = true }
    reset({ upstream = true })
    NB_BuildRecipeCode.WindowWall.OnCreate = function() return already end
    loadPatch()
    fire("OnInitGlobalModData", true)
    sq, thump, run = build(WINDOW)
    check("上游回 objectAlreadyTransmitted：原樣轉交、不另外送", #run() == 0)

    -- 5. 上游出錯：錯誤照丟
    reset({ upstream = true })
    NB_BuildRecipeCode.WindowWall.OnCreate = function() error("upstream boom") end
    loadPatch()
    fire("OnInitGlobalModData", true)
    local ok, err = pcall(NB_BuildRecipeCode.WindowWall.OnCreate, { thumpable = newObject("IsoThumpable", "g") })
    check("上游出錯：錯誤照丟", not ok and tostring(err):find("upstream boom", 1, true) ~= nil)
    reset({ patch = "after" })
    local okNil = pcall(NB_BuildRecipeCode.WindowWall.OnCreate, nil)
    check("params 是 nil：上游的錯誤照丟，包裝自己不先出錯", not okNil)

    -- 6. 新物件不只一個：不猜，回 nil（等於上游原樣）
    reset({ upstream = true })
    NB_BuildRecipeCode.WindowWall.OnCreate = function(params)
        local s = params.thumpable:getSquare()
        s:AddSpecialObject(newObject("IsoWindow", "a"))
        s:AddSpecialObject(newObject("IsoWindow", "b"))
        s:transmitRemoveItemFromSquare(params.thumpable)
    end
    loadPatch()
    fire("OnInitGlobalModData", true)
    sq, thump, run = build(WINDOW)
    sent = run()
    check("兩個新窗：回 nil，原版照舊送 thumpable", #sent == 1 and sent[1] == thump)
    reset({ upstream = true })
    NB_BuildRecipeCode.WindowWall.OnCreate = function() end
    loadPatch()
    fire("OnInitGlobalModData", true)
    sq, thump, run = build(WINDOW)
    sent = run()
    check("沒有新窗：回 nil，原版照舊", #sent == 1 and sent[1] == thump)

    -- 7. 安裝條件
    reset({ patch = "after", side = "sp", mods = { ["\\Neat_Building"] = true } })
    check("單機、mod id 寫成 \\Neat_Building：照樣裝上", MSP_NeatBuildingReplaceObject ~= nil
        and printedMatching("window wall fix installed") == 1)
    reset({ patch = "after", mods = { MinidoracatServerPatchFor42 = true } })
    check("Neat_Building 沒啟用：不註冊事件、不設全域表、不印 log", count("OnInitGlobalModData") == 0
        and MSP_NeatBuildingReplaceObject == nil and #printed == 0)
    reset({ patch = "after", side = "client" })
    check("MP 客戶端：不註冊事件、不換函式、不印 log", count("OnInitGlobalModData") == 0
        and MSP_NeatBuildingReplaceObject == nil and #printed == 0)
    reset({ patch = "after", upstream = false })
    check("上游沒有 WindowWall.OnCreate：印 NOT installed、不設全域表、BigGate 不動", MSP_NeatBuildingReplaceObject == nil
        and printedMatching("window wall fix NOT installed") == 1 and printedMatching("fix installed") == 0)
    reset({ patch = "after", upstream = "none" })
    check("啟用但沒有 NB 表：印 NOT installed、不報錯", MSP_NeatBuildingReplaceObject == nil
        and printedMatching("window wall fix NOT installed") == 1)
    reset({ patch = "after", upstream = "nogate" })
    check("上游沒有 BigGate：只包 WindowWall、仍算 installed", MSP_NeatBuildingReplaceObject ~= nil
        and MSP_NeatBuildingReplaceObject.wrapper.BigGate == nil
        and printedMatching("window wall fix installed (new windows reach") == 1)
    sq, thump, run = build(WINDOW)
    sent = run()
    check("上游沒有 BigGate：玻璃牆照樣送新窗", #sent == 1 and sent[1].cls == "IsoWindow")

    -- 8. 再觸發：不重包
    reset({ patch = "after" })
    local first = MSP_NeatBuildingReplaceObject.original.WindowWall
    loadPatch()
    fire("OnInitGlobalModData", true)
    check("再觸發：不重包、original 不變、只印一行 installed",
        NB_BuildRecipeCode.WindowWall.OnCreate == MSP_NeatBuildingReplaceObject.wrapper.WindowWall
        and MSP_NeatBuildingReplaceObject.original.WindowWall == first and printedMatching("window wall fix installed") == 1)
    sq, thump, run = build(WINDOW)
    sent = run()
    check("再觸發後：照樣送新窗", #sent == 1 and sent[1].cls == "IsoWindow")
end

-- 前提：哪些建造腳本引用這兩個 OnCreate（掃上游選到的版本目錄）
local refs = { WindowWall = 0, BigGate = 0 }
for _, path in ipairs(listLines('dir /s /b "' .. (ROOT .. VERSION .. "/media/scripts"):gsub("/", "\\") .. '\\*.txt" 2>nul')) do
    local text = readFile(path)
    for name in pairs(refs) do
        if text:find("NB_BuildRecipeCode." .. name .. ".OnCreate", 1, true) then refs[name] = refs[name] + 1 end
    end
end
rawPrint("== Neat Building 玻璃牆送新物件補丁（上游 " .. VERSION .. "）")
check("前提：6 個建造腳本引用 WindowWall.OnCreate（變了就重核哪些東西會走這個包裝）", refs.WindowWall == 6)
check("前提：沒有腳本引用 BigGate.OnCreate（變了就要補大門的實機驗證）", refs.BigGate == 0)
suite()

if arg and arg[1] == "--mutants" then
    local mutants = {
        { "不記呼叫前的物件", "for i = 0, list:size() - 1 do before[list:get(i)] = true end", "" },
        { "呼叫後才取格子", "local square = thumpable and thumpable:getSquare()", "local square = nil" },
        { "不轉交上游回傳值", "if result ~= nil or not square then return result end", "if not square then return result end" },
        { "多個新物件也回第一個", "if found then return nil end", "" },
        { "窗用錯類別", 'wrap(original.WindowWall, "IsoWindow")', 'wrap(original.WindowWall, "IsoDoor")' },
        { "門用錯類別", 'wrap(original.BigGate, "IsoDoor")', 'wrap(original.BigGate, "IsoWindow")' },
        { "不包 BigGate", "        bigGate.OnCreate = wrapper.BigGate\n", "" },
        { "不擋重包", "    if MSP_NeatBuildingReplaceObject and windowWall.OnCreate == MSP_NeatBuildingReplaceObject.wrapper.WindowWall then return end\n", "" },
        { "載入時就換", "Events.OnInitGlobalModData.Add(install)", "install()" },
        { "客戶端也裝", "if isClient() then return end", "" },
        { "不檢查上游啟用", 'if not (mods:contains("Neat_Building") or mods:contains("\\\\Neat_Building")) then return end', "" },
        { "不認 \\Neat_Building", ' or mods:contains("\\\\Neat_Building")', "" },
        { "回錯形狀", "return { replaceObject = true, object = found }", "return { object = found }" },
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
