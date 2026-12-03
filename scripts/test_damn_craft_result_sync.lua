-- 離線測試：damnlib 製作產物同步補丁（MSP_DamnCraftResultSync）。載入「未修改的」上游（本機 Steam 訂閱副本）
--   damnlib <不高於遊戲版本的最大版本目錄>/media/lua/server/Crafting/DAMN_damnCraft.lua 的八個 DAMN.OnCreate
-- 假引擎：getAllConsumedItems／getAllCreatedItems 每次回新的清單（CraftRecipeData.java:1775-1801、1955-1963），
-- Base.ScrapMetal 耐久上限預設 10（Item.java:133）；syncItemFields 記下次數與當下的耐久、名稱、modData。
-- 每次製作都從 DAMN.OnCreate[name] 的現值呼叫，同引擎用名字找函式。
--   lua scripts/test_damn_craft_result_sync.lua             行為與邊界
--   lua scripts/test_damn_craft_result_sync.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local ROOT = "D:/SteamLibrary/steamapps/workshop/content/108600/3171167894/mods/damnlib/"
local MEDIA = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/damnlib/"
local PATCH = MEDIA .. "MSP_DamnCraftResultSync.lua"
local OTHER_PATCHES = { MEDIA .. "MSP_DamnRepairTarp.lua", MEDIA .. "MSP_DamnWeldingGunBattery.lua", MEDIA .. "MSP_DamnWeldingGunCharge.lua" }
local VERSION = U.pick(ROOT)
local UPSTREAM = ROOT .. VERSION .. "/media/lua/server/Crafting/DAMN_damnCraft.lua"
local UPSTREAM_SRC = U.readFile(UPSTREAM)
local RECIPES_SRC = U.readFile(ROOT .. VERSION .. "/media/scripts/USMIL/recipes_USMIL.txt")
local NAMES = { "PackStuff", "UnpackStuff", "PassSecondCond", "CombineFirstTwo", "CombineFirstFour",
    "MakePlasterMold", "RemoveOldPartFromMold", "PourPasteInMold" }
local SCRAP = "Base.ScrapMetal"

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, active, side, added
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
function getText(s) return s end
function ZombRandBetween(a) return a end

local List = {}
List.__index = List
function List:size() return #self end
function List:get(i) return self[i + 1] end
function List:add(x) self[#self + 1] = x; return true end
local function newList(t) return setmetatable(t, List) end
ArrayList = { new = function() return newList({}) end }

local Item = {}
Item.__index = Item
function Item:getCondition() return self.cond end
function Item:setCondition(c) self.cond = c end
function Item:getFullType() return self.type end
function Item:getDisplayName() return self.display end
function Item:setName(s) self.name = s end
function Item:getModData() return self.modData end
function Item:syncItemFields()
    self.syncs = self.syncs + 1
    self.synced = { cond = self.cond, name = self.name, origType = self.modData.damnOriginalItemType }
end
local function newItem(cond, fullType, modData)
    return setmetatable({ cond = cond, type = fullType or "USMIL.SmallViewport0", display = "Viewport",
        name = "default", modData = modData or {}, syncs = 0 }, Item)
end
local function copyList(items)
    local t = {}
    for i, v in ipairs(items) do t[i] = v end
    return newList(t)
end
local function newData(consumed, created)
    return {
        getAllConsumedItems = function() return copyList(consumed) end,
        getAllCreatedItems = function() return copyList(created) end,
    }
end
local function newPlayer() return { Say = function() end } end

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

-- opts.patch：nil＝不載入補丁；"after"＝上游先載入（正式服：damnlib 在 Mods= 前面）；"before"＝補丁先載入
-- opts.upstream＝"none"：連 DAMN 表都沒有；opts.override：上游載入後覆寫 DAMN.OnCreate 的欄位（模擬上游改名或改寫）
-- opts.others：一起載入既有的 damnlib 補丁
local function reset(opts)
    opts = opts or {}
    handlers, printed, added = {}, {}, {}
    active = opts.mods or { damnlib = true, MinidoracatServerPatchFor42 = true }
    side = opts.side or "server"
    DAMN, MSP_DamnCraftResultSync, MSP_DamnRepairTarp, MSP_DamnWeldingGunBattery, MSP_DamnWeldingGunCharge = nil, nil, nil, nil, nil
    local function upstream()
        if opts.upstream == "none" then return end
        assert(load(UPSTREAM_SRC, "@" .. UPSTREAM))()
        function DAMN.addItemsToPlayerInventory(_, args, _, player) added[#added + 1] = { args = args, player = player } end
        for k, v in pairs(opts.override or {}) do DAMN.OnCreate[k] = v or nil end
    end
    local function patches()
        loadPatch()
        for _, path in ipairs(opts.others and OTHER_PATCHES or {}) do
            local fh = io.open(path, "rb")
            if fh then fh:close(); assert(load(U.readFile(path), "@" .. path))() end
        end
    end
    if opts.patch == "before" then patches(); upstream()
    elseif opts.patch == "after" then upstream(); patches()
    else upstream() end
    fire("OnInitGlobalModData", true)
end
local lastPlayer
local function craft(name, consumed, created)
    lastPlayer = newPlayer()
    return pcall(DAMN.OnCreate[name], newData(consumed, created), lastPlayer)
end

-- 每個函式一組輸入；回傳 consumed、created（每次呼叫都是新物品）
local fixtures = {
    PackStuff = function() return { newItem(100), newItem(80), newItem(60), newItem(40) }, { newItem(100, "USMIL.SmallViewportPack0") } end,
    UnpackStuff = function()
        return { newItem(70, "USMIL.SmallViewportPack0") }, { newItem(100), newItem(100), newItem(100), newItem(100) }
    end,
    PassSecondCond = function() return { newItem(30), newItem(55) }, { newItem(100) } end,
    CombineFirstTwo = function() return { newItem(40), newItem(80), newItem(10, "Base.RubberStrip") }, { newItem(100) } end,
    CombineFirstFour = function()
        return { newItem(100), newItem(80), newItem(60), newItem(40), newItem(5, "Base.RubberStrip") }, { newItem(100) }
    end,
    MakePlasterMold = function()
        local part = newItem(77, "Base.Foo")
        part.display = "Foo"
        return { part }, { newItem(100, "damnCraft.PlasterMold") }
    end,
    RemoveOldPartFromMold = function()
        return { newItem(100, "damnCraft.PlasterMold", { damnOriginalItemType = "Base.Foo", damnOriginalDisplayName = "Foo",
            damnOriginalItemCond = 77 }) }, { newItem(100, "damnCraft.NegativeMold") }
    end,
    PourPasteInMold = function()
        return { newItem(100, "damnCraft.NegativeMold", { damnOriginalItemType = "Base.Foo", damnOriginalDisplayName = "Foo" }) },
            { newItem(100, "damnCraft.FilledMold") }
    end,
}
local function snapshot(created)
    local t = {}
    for i, it in ipairs(created) do
        local keys = {}
        for k, v in pairs(it.modData) do keys[#keys + 1] = k .. "=" .. tostring(v) end
        table.sort(keys)
        t[i] = tostring(it.cond) .. "|" .. it.name .. "|" .. table.concat(keys, ",")
    end
    return table.concat(t, ";")
end
local function syncs(created)
    local n, fresh = 0, true
    for _, it in ipairs(created) do
        n = n + it.syncs
        local s = it.synced
        if it.syncs ~= 1 or s.cond ~= it.cond or s.name ~= it.name or s.origType ~= it.modData.damnOriginalItemType then fresh = false end
    end
    return n, fresh
end
local function pack(conds)
    local consumed = {}
    for i, c in ipairs(conds) do consumed[i] = c == "scrap" and newItem(10, SCRAP) or newItem(c) end
    local result = newItem(100, "USMIL.SmallViewportPack0")
    local ok = craft("PackStuff", consumed, { result })
    return ok, result
end
local function body(name)
    local s = UPSTREAM_SRC:find("function DAMN.OnCreate." .. name .. "(", 1, true)
    if not s then return nil end
    local e = UPSTREAM_SRC:find("\nend", s, true)
    return UPSTREAM_SRC:sub(s, e)
end
local function recipe(name)
    local s = RECIPES_SRC:find("craftRecipe " .. name .. "%s")
    if not s then return "" end
    local e = RECIPES_SRC:find("craftRecipe ", s + 1, true) or #RECIPES_SRC
    return RECIPES_SRC:sub(s, e)
end

local function suite()
    -- 1. 前提（失敗＝上游改了，照 upstream.json damnlib 的 recheck 重核）
    local noSync = true
    for _, name in ipairs(NAMES) do
        local b = body(name)
        if not b or b:find("syncItemFields", 1, true) then noSync = false end
    end
    check("前提：上游八個函式都在、都沒有 syncItemFields", noSync)
    local methods, onlyTwo = {}, body("PackStuff") ~= nil
    for m in (body("PackStuff") or ""):gmatch("craftRecipeData:(%w+)") do methods[m] = true end
    for m in pairs(methods) do
        if m ~= "getAllConsumedItems" and m ~= "getAllCreatedItems" then onlyTwo = false end
    end
    check("前提：上游 PackStuff 只呼叫 data 的 getAllConsumedItems、getAllCreatedItems（代理只提供這兩個）",
        onlyTwo and methods.getAllConsumedItems and methods.getAllCreatedItems)
    local recipesOk = true
    for _, name in ipairs({ "USMILPackSmallViewports", "USMILPackLargeViewports" }) do
        local r = recipe(name)
        if not (r:find("OnCreate = DAMN.OnCreate.PackStuff,", 1, true) and r:find("item 1 [Base.ScrapMetal]", 1, true)) then
            recipesOk = false
        end
    end
    check("前提：USMIL 兩條打包配方仍用 PackStuff、仍含 Base.ScrapMetal", recipesOk)

    reset()
    local raw = {}
    local rawNoSync = true
    for _, name in ipairs(NAMES) do
        local consumed, created = fixtures[name]()
        local ok = craft(name, consumed, created)
        raw[name] = { ok = ok, snap = snapshot(created), n = #created }
        if not ok or syncs(created) ~= 0 then rawNoSync = false end
    end
    check("前提：上游原樣八個函式都跑得完、不同步產物", rawNoSync)
    local _, r1 = pack({ 100, 100, "scrap", 100, 100 })
    local _, r2 = pack({ 100, 80, "scrap", 60, 40 })
    check("前提：上游原樣 4×100＋廢金屬 → 82、100/80/60/40＋廢金屬 → 58", r1.cond == 82 and r2.cond == 58)

    -- 2. 兩種載入順序：每個函式的數值與上游原樣相同、每件產物在改完之後同步一次
    for _, order in ipairs({ "after", "before" }) do
        reset({ patch = order })
        local allWrapped = MSP_DamnCraftResultSync ~= nil
        for _, name in ipairs(NAMES) do
            local s = MSP_DamnCraftResultSync
            if not (s and DAMN.OnCreate[name] == s.wrappers[name] and type(s.originals[name]) == "function"
                and s.originals[name] ~= s.wrappers[name]) then allWrapped = false end
        end
        check(order .. "：OnInitGlobalModData 時八個都裝上、印一行 installed (8 handlers)", allWrapped and #printed == 1
            and printedMatching("craft result sync fix installed (8 handlers)") == 1)
        local moldPlayer
        for _, name in ipairs(NAMES) do
            local consumed, created = fixtures[name]()
            local ok = craft(name, consumed, created)
            if name == "RemoveOldPartFromMold" then moldPlayer = lastPlayer end
            local n, fresh = syncs(created)
            check(order .. "：" .. name .. " 數值與上游原樣相同、同步次數＝產物數（" .. #created .. "）、同步的是改後的值",
                ok and raw[name].ok and snapshot(created) == raw[name].snap and n == #created and fresh)
        end
        check(order .. "：RemoveOldPartFromMold 照上游把原零件退給做的那個玩家", #added == 1 and added[1].args.itemId == "Base.Foo"
            and added[1].args.condition == 77 and added[1].player ~= nil and added[1].player == moldPlayer)
    end

    -- 3. PackStuff：廢金屬不算進平均
    reset({ patch = "after" })
    local ok, r = pack({ 100, 100, "scrap", 100, 100 })
    check("打包 4×100＋廢金屬 → 100（上游原樣 82），同步一次", ok and r.cond == 100 and r.syncs == 1 and r.synced.cond == 100)
    ok, r = pack({ 100, 80, "scrap", 60, 40 })
    check("打包 100/80/60/40＋廢金屬 → 70（上游原樣 58）", ok and r.cond == 70 and r.syncs == 1)
    ok, r = pack({ "scrap", 100, 80, 60, 40 })
    check("廢金屬排在最前面也一樣 → 70", ok and r.cond == 70)
    ok, r = pack({ 100, 80, 60, 40 })
    check("沒有廢金屬：與上游相同 → 70", ok and r.cond == 70 and r.syncs == 1)
    local consumed = { newItem(10, SCRAP), newItem(4, SCRAP) }
    local result = newItem(100, "USMIL.SmallViewportPack0")
    ok = craft("PackStuff", consumed, { result })
    check("全是廢金屬：退回原 data，與上游相同 → 7", ok and result.cond == 7 and result.syncs == 1)

    -- 4. 上游 PackStuff 改用代理沒有的方法：包裝後呼叫會出錯（前提那項之外的第二道警報）
    reset({ patch = "after", override = { PackStuff = function(data)
        local items = data:getAllConsumedItems()
        local res = data:getFirstCreatedItem()
        res:setCondition(items:get(0):getCondition())
    end } })
    ok = pack({ 100, 100, "scrap", 100, 100 })
    check("上游改用代理沒有的方法：有廢金屬時呼叫出錯（會紅）", not ok)

    -- 5. E2E 負對照：把 originals 放回就是上游原樣
    reset({ patch = "after" })
    DAMN.OnCreate.PackStuff = MSP_DamnCraftResultSync.originals.PackStuff
    ok, r = pack({ 100, 100, "scrap", 100, 100 })
    check("負對照：放回 originals.PackStuff → 82、不同步", ok and r.cond == 82 and r.syncs == 0)

    -- 6. 安裝條件
    reset({ patch = "after", side = "sp", mods = { ["\\damnlib"] = true } })
    check("單機、mod id 寫成 \\damnlib：照樣裝上", MSP_DamnCraftResultSync ~= nil
        and DAMN.OnCreate.PackStuff == MSP_DamnCraftResultSync.wrappers.PackStuff
        and printedMatching("craft result sync fix installed (8 handlers)") == 1)
    reset({ patch = "after", mods = { MinidoracatServerPatchFor42 = true } })
    check("damnlib 沒啟用：不註冊事件、不設全域表、不印 log", count("OnInitGlobalModData") == 0
        and MSP_DamnCraftResultSync == nil and #printed == 0)
    reset({ patch = "after", side = "client" })
    check("MP 客戶端：不註冊事件、不換函式、不印 log", count("OnInitGlobalModData") == 0 and MSP_DamnCraftResultSync == nil
        and #printed == 0)
    reset({ patch = "after", override = { PassSecondCond = false, MakePlasterMold = false } })
    local s = MSP_DamnCraftResultSync
    check("缺兩個函式：各印一行 NOT installed，其餘 6 個照裝", s ~= nil
        and printedMatching("craft result sync fix NOT installed: PassSecondCond missing; re-check upstream.json recheck notes") == 1
        and printedMatching("craft result sync fix NOT installed: MakePlasterMold missing") == 1
        and printedMatching("craft result sync fix installed (6 handlers)") == 1
        and s.wrappers.PassSecondCond == nil and s.originals.MakePlasterMold == nil
        and DAMN.OnCreate.PassSecondCond == nil and DAMN.OnCreate.UnpackStuff == s.wrappers.UnpackStuff)
    ok, r = pack({ 100, 100, "scrap", 100, 100 })
    check("缺函式時其餘照常：打包 → 100", ok and r.cond == 100)
    reset({ patch = "after", upstream = "none" })
    check("damnlib 啟用但沒有 DAMN 表：八行 NOT installed、不報錯、沒有 installed、不設全域表",
        printedMatching("craft result sync fix NOT installed") == 8 and printedMatching("fix installed") == 0
        and MSP_DamnCraftResultSync == nil)

    -- 7. 與既有 damnlib 補丁並存（各自的鍵不重疊）
    for _, order in ipairs({ "after", "before" }) do
        reset({ patch = order, others = true })
        check(order .. "：與防水布、焊槍電池補丁並存，都裝上", MSP_DamnRepairTarp ~= nil
            and DAMN.OnCreate.RepairTarp == MSP_DamnRepairTarp.wrapper and MSP_DamnWeldingGunBattery ~= nil
            and DAMN.OnCreate.PlasticWeldingGunBatteryRemoval == MSP_DamnWeldingGunBattery.handler
            and DAMN.OnCreate.PackStuff == MSP_DamnCraftResultSync.wrappers.PackStuff
            and printedMatching("craft result sync fix installed (8 handlers)") == 1)
        ok, r = pack({ 100, 100, "scrap", 100, 100 })
        check(order .. "：並存時打包 → 100", ok and r.cond == 100 and r.syncs == 1)
    end

    -- 8. 補丁再載入、OnInitGlobalModData 再觸發：不重包，originals 仍是上游原函式
    reset({ patch = "after" })
    local first = MSP_DamnCraftResultSync.originals
    local firstPack = first.PackStuff
    loadPatch()
    fire("OnInitGlobalModData", true)
    local same = true
    for _, name in ipairs(NAMES) do
        if DAMN.OnCreate[name] ~= MSP_DamnCraftResultSync.wrappers[name]
            or MSP_DamnCraftResultSync.originals[name] ~= first[name] then same = false end
    end
    check("再觸發：不重包、originals 不變、只印一行 installed", same and MSP_DamnCraftResultSync.originals.PackStuff == firstPack
        and printedMatching("craft result sync fix installed") == 1)
    ok, r = pack({ 100, 100, "scrap", 100, 100 })
    check("再觸發後：打包照常 → 100、同步一次", ok and r.cond == 100 and r.syncs == 1)
end

rawPrint("== damnlib 製作產物同步補丁（上游 " .. VERSION .. "）")
suite()

if arg and arg[1] == "--mutants" then
    local mutants = {
        { "不同步", "        for i = 0, created:size() - 1 do created:get(i):syncItemFields() end\n", "" },
        { "只同步第一個", "for i = 0, created:size() - 1 do created:get(i):syncItemFields() end",
            "for i = 0, math.min(created:size() - 1, 0) do created:get(i):syncItemFields() end" },
        { "先同步才呼叫上游", "        original(data, character)\n        local created = data:getAllCreatedItems()\n"
            .. "        for i = 0, created:size() - 1 do created:get(i):syncItemFields() end\n",
            "        local created = data:getAllCreatedItems()\n"
            .. "        for i = 0, created:size() - 1 do created:get(i):syncItemFields() end\n        original(data, character)\n" },
        { "過濾條件反了", "it:getFullType() ~= FILLER", "it:getFullType() == FILLER" },
        { "沒傳代理", "        original({\n", "        original(data, {\n" },
        { "拿掉空清單保護", "        if parts:size() == 0 then return original(data, character) end\n", "" },
        { "不轉發 character", "        original(data, character)\n        local created", "        original(data)\n        local created" },
        { "一個都沒裝也設全域表", "    if n == 0 then return end\n", "" },
        { "PackStuff 沒內包", 'name == "PackStuff" and partsOnly(fn) or fn', "fn" },
        { "不擋重包", "if prev and fn and fn == prev.wrappers[name] then", "if false then" },
        { "缺一個就停", '" missing; re-check upstream.json recheck notes")', '" missing; re-check upstream.json recheck notes") do return end' },
        { "沒換上包裝", "            onCreate[name] = wrapper\n", "" },
        { "載入時就換", "Events.OnInitGlobalModData.Add(install)", "install()" },
        { "客戶端也裝", "if isClient() then return end", "" },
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
