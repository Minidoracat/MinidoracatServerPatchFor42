-- 離線測試：Neat Building 玻璃牆／大門送新物件（MSP_NeatBuildingReplaceObject）。載入「未修改的」上游（本機 Steam 訂閱副本）
--   Neat_Building <不高於 42.23 的最大版本目錄>/media/lua/server/buildrecipecode/nb_buildrecipecode.lua
-- 假引擎：格子有 special objects（AddSpecialObject 加入、transmitRemoveItemFromSquare 移除），instanceof 看類別名；
-- 建造結尾照抄原版 ISBuildIsoEntity:create 收到 OnCreate 回傳值之後的判斷（server/BuildingObjects/ISBuildIsoEntity.lua:755-779，42.23.0），
-- 每次都用名字從全域找 OnCreate，同引擎（BaseCraftingLogic.callLuaObject）。
--   lua scripts/test_neat_building_replace.lua             行為與邊界
--   lua scripts/test_neat_building_replace.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local WORKSHOP = (os.getenv("PZ_WORKSHOP_DIR") or "D:/SteamLibrary/steamapps/workshop/content/108600") .. "/"
local ROOT = WORKSHOP .. "3536052310/mods/Neat_Building/"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/Neat_Building/MSP_NeatBuildingReplaceObject.lua"
local readFile = U.readFile

local function listLines(cmd)
    local p = assert(io.popen(cmd))
    local names = {}
    for name in p:lines() do names[#names + 1] = name end
    p:close()
    return names
end
local VERSION = U.pick(ROOT)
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
-- objects 是伺服器的物件順序，client 是客戶端畫面上的順序（同引擎：加入帶 index、移除只送 index）
local function indexOf(list, o)
    for i, x in ipairs(list) do if x == o then return i - 1 end end
    return -1
end
local function newSquare()
    local sq = { special = {}, objects = {}, client = {}, removed = {} }
    function sq:getSpecialObjects() return javaList(self.special) end
    function sq:getObjects() return javaList(self.objects) end
    function sq:AddSpecialObject(o, index)
        if index and index >= 0 and index <= #self.objects then table.insert(self.objects, index + 1, o)
        else self.objects[#self.objects + 1] = o end
        self.special[#self.special + 1] = o
        o.square = self
    end
    -- IsoGridSquare.transmitRemoveItemFromSquare → GameServer.RemoveItemFromMap：伺服器移除，客戶端移掉同 index 的物件
    function sq:transmitRemoveItemFromSquare(o)
        local index = indexOf(self.objects, o)
        if index < 0 then return -1 end
        table.remove(self.objects, index + 1)
        for i, x in ipairs(self.special) do if x == o then table.remove(self.special, i); break end end
        if index < #self.client then table.remove(self.client, index + 1) end -- RemoveItemFromSquarePacket.processClient
        self.removed[#self.removed + 1] = o
        return index -- 引擎不清 o.square：之後再送它，客戶端收到 index -1、加在最後（IsoObject.java:4451-4456、:4865-4874）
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
    function o:getObjectIndex() return self.square and indexOf(self.square.objects, self) or -1 end
    -- AddItemToMapPacket：客戶端照伺服器當下的 index 插入（IsoObject.loadFromRemoteBuffer）
    function o:transmitCompleteItemToClients()
        local sq = self.square
        if not sq then return end
        sq.sends = (sq.sends or 0) + 1
        local index = self:getObjectIndex()
        if index >= 0 and index <= #sq.client then table.insert(sq.client, index + 1, self)
        else sq.client[#sq.client + 1] = self end
    end
    for _, k in ipairs({ "setName", "setModData", "setKeyId", "setIsLocked", "setLockedByKey", "setHealth" }) do
        o[k] = function() end
    end
    return o
end
IsoWindow = { new = function(_, _, sprite) return newObject("IsoWindow", sprite) end }
IsoDoor = { new = function(_, _, sprite) return newObject("IsoDoor", sprite) end }

-- 原版 ISBuildIsoEntity:create 的結尾：thumpable 已經加到格子上（ISBuildIsoEntity.lua:749，42.23.0，可帶 replacedObjectIndex），
-- 呼叫 OnCreate，依回傳值決定送出哪個物件，送出的物件客戶端照 index 插入。
-- existing：格子上原有、客戶端也有的物件名稱；at：牆框插入的 index（nil＝最後）
local function build(onCreate, sprite, existing, at)
    local sq = newSquare()
    for _, name in ipairs(existing or {}) do
        local o = newObject("IsoObject", name)
        sq.objects[#sq.objects + 1] = o
        sq.client[#sq.client + 1] = o
        o.square = sq
    end
    local thumpable = newObject("IsoThumpable", sprite or "glass_wall_0")
    sq:AddSpecialObject(thumpable, at)
    return sq, thumpable, function(extra)
        if extra then for _, o in ipairs(extra) do sq:AddSpecialObject(o) end end
        local a, b, c = onCreate:match("^([%w_]+)%.([%w_]+)%.([%w_]+)$")
        local fn = _G[a][b][c]
        local result = fn({ thumpable = thumpable, craftRecipeData = {}, character = {}, facing = "S" })
        local sent = { thumpable }
        if result ~= nil then
            sent = {}
            if not result.objectAlreadyTransmitted and result.replaceObject and result.object ~= nil then sent = { result.object } end
        end
        for _, o in ipairs(sent) do o:transmitCompleteItemToClients() end
        return sent
    end
end
-- 客戶端畫面和伺服器一致（同一批物件、同順序）
local function clientMatches(sq)
    if #sq.client ~= #sq.objects then return false end
    for i, o in ipairs(sq.objects) do if sq.client[i] ~= o then return false end end
    return true
end
local DOOR_SQUARE = { "floor", "doorframe_W", "door_W", "grass" }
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
        #sent == 1 and sent[1] == thump and thump:getObjectIndex() == -1 and #sq.special == 1 and sq.special[1].cls == "IsoWindow")
    sq, thump, run = build(GATE)
    sent = run()
    check("前提：上游原樣，大門也送出已移除的 thumpable", #sent == 1 and sent[1] == thump and sq.special[1].cls == "IsoDoor")
    sq, thump, run = build(WINDOW, nil, DOOR_SQUARE, 1)
    local doorFrame = sq.objects[3]
    run()
    check("前提：上游原樣，牆框排在門框前時客戶端的門框被移掉、尾端多一個牆框殼（2026-12-12 實機同）",
        indexOf(sq.objects, doorFrame) >= 0 and indexOf(sq.client, doorFrame) < 0 and sq.client[#sq.client] == thump)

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
            and sent[1].square == sq and thump:getObjectIndex() == -1)
        sq, thump, run = build(GATE)
        sent = run()
        check(order .. "：大門送出的是格子上的新門", #sent == 1 and sent[1].cls == "IsoDoor" and sent[1].square == sq)
        sq, thump, run = build(WINDOW, nil, DOOR_SQUARE, 1)
        run()
        check(order .. "：玻璃牆的牆框排在門框前，客戶端和伺服器一致（門框還在、新窗在、沒有牆框殼）", clientMatches(sq))
        sq, thump, run = build(GATE, nil, DOOR_SQUARE, 1)
        run()
        check(order .. "：大門不先送（門類圖塊的排序沒驗過），只送新門一次", sq.sends == 1)
    end

    -- 2b. 牆框本來就在最後：客戶端收到的移除 index 超出範圍，不先送，只送新窗一次
    reset({ patch = "after" })
    sq, thump, run = build(WINDOW, nil, DOOR_SQUARE)
    run()
    check("牆框在最後：不先送牆框（只送新窗一次），客戶端和伺服器一致", sq.sends == 1 and clientMatches(sq))
    sq, thump, run = build(WINDOW, nil, DOOR_SQUARE)
    table.remove(sq.objects) -- 牆框有 square 卻不在物件清單裡（異常狀態）
    NB_BuildRecipeCode.WindowWall.OnCreate({ thumpable = thump })
    check("牆框不在格子的物件清單裡：不先送它", sq.sends == nil)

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

    -- 4b. 上游只補 return（正式服舊機制的改法）：回傳值那半退場，門框那半還要包裝
    local function onlyReturnFixed()
        local up = NB_BuildRecipeCode.WindowWall.OnCreate
        NB_BuildRecipeCode.WindowWall.OnCreate = function(params)
            local s = params.thumpable:getSquare()
            up(params)
            return { replaceObject = true, object = s.special[#s.special] }
        end
    end
    reset({ upstream = true })
    onlyReturnFixed()
    sq, thump, run = build(WINDOW, nil, DOOR_SQUARE, 1)
    run()
    local noPatch = clientMatches(sq)
    reset({ upstream = true })
    onlyReturnFixed()
    loadPatch()
    fire("OnInitGlobalModData", true)
    sq, thump, run = build(WINDOW, nil, DOOR_SQUARE, 1)
    run()
    check("上游只補 return：沒包裝仍掉門框，包了客戶端和伺服器一致", not noPatch and clientMatches(sq))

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
        { "窗用錯類別", 'wrap(original.WindowWall, "IsoWindow"', 'wrap(original.WindowWall, "IsoDoor"' },
        { "門用錯類別", 'wrap(original.BigGate, "IsoDoor"', 'wrap(original.BigGate, "IsoWindow"' },
        { "不包 BigGate", "        bigGate.OnCreate = wrapper.BigGate\n", "" },
        { "不擋重包", "    if MSP_NeatBuildingReplaceObject and windowWall.OnCreate == MSP_NeatBuildingReplaceObject.wrapper.WindowWall then return end\n", "" },
        { "載入時就換", "Events.OnInitGlobalModData.Add(install)", "install()" },
        { "客戶端也裝", "if isClient() then return end", "" },
        { "不檢查上游啟用", 'if not (mods:contains("Neat_Building") or mods:contains("\\\\Neat_Building")) then return end', "" },
        { "不認 \\Neat_Building", ' or mods:contains("\\\\Neat_Building")', "" },
        { "回錯形狀", "return { replaceObject = true, object = found }", "return { object = found }" },
        { "不先送牆框", "            if index >= 0 and index < square:getObjects():size() - 1 then thumpable:transmitCompleteItemToClients() end\n", "" },
        { "牆框在最後也先送", "index < square:getObjects():size() - 1 then", "index < square:getObjects():size() then" },
        { "不看牆框在不在清單", "if index >= 0 and index <", "if index <" },
        { "上游返回後又送牆框", "local result = original(params, ...)", "local result = original(params, ...); thumpable:transmitCompleteItemToClients()" },
        { "大門也先送", 'wrap(original.BigGate, "IsoDoor", false)', 'wrap(original.BigGate, "IsoDoor", true)' },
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
