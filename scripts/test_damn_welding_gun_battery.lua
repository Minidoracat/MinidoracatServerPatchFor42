-- 離線測試：damnlib 焊槍拆電池補丁（MSP_DamnWeldingGunBattery）。載入「未修改的」上游（本機 Steam 訂閱副本）
--   damnlib <不高於 42.22 的最大版本目錄>/media/lua/server/Crafting/DAMN_damnCraft.lua，並讀上游與原版的配方、物品腳本當前提。
-- 假引擎：drainable 照 Java 實作——getMaxUses＝floor(1/useDelta)（DrainableComboItem.java:66-69）、setCurrentUsesFloat 先夾在 0～1
-- 再四捨五入（:83-88）、setCurrentUsesFrom 截斷（InventoryItem.java:2603-2606）；製作時照引擎用名字找 OnCreate，
-- 找不到就不呼叫（CraftRecipeData.java:414-431、459-465）。
--   lua scripts/test_damn_welding_gun_battery.lua             行為與邊界
--   lua scripts/test_damn_welding_gun_battery.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local ROOT = "D:/SteamLibrary/steamapps/workshop/content/108600/3171167894/mods/damnlib/"
local VANILLA = "D:/SteamLibrary/steamapps/common/ProjectZomboid/media/scripts/generated/"
local MEDIA = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/damnlib/"
local PATCH = MEDIA .. "MSP_DamnWeldingGunBattery.lua"
local TARP_PATCH = MEDIA .. "MSP_DamnRepairTarp.lua"
local GAME_VERSION = 42 * 1000 + 22 -- 42.22.2：載入不高於它的最大版本目錄（ZomboidFileSystem.java:463-479）
local REMOVE = "DAMN.OnCreate.PlasticWeldingGunBatteryRemoval"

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
local RECIPES = readFile(ROOT .. VERSION .. "/media/scripts/damnCraft/recipes_damnCraft.txt")
local ITEMS = readFile(ROOT .. VERSION .. "/media/scripts/damnCraft/items_damnCraft.txt")
local ELECTRICAL = readFile(VANILLA .. "recipes/recipes_electrical.txt")
local DRAINABLE = readFile(VANILLA .. "items/drainable.txt")

-- 腳本區塊：從「<kind> <name>」那一行到下一個同類宣告（沒有就到檔尾）
local function block(src, kind, name)
    local s = src:find("%f[%w]" .. kind .. "%s+" .. name .. "%s*\r?\n")
    if not s then return nil end
    local e = src:find("\n%s*" .. kind .. "%s+[%w_]+%s*\r?\n", s + 1)
    return src:sub(s, (e or #src + 1) - 1)
end
local function has(text, pattern) return text ~= nil and text:find(pattern) ~= nil end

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

-- side：sp＝單機（兩個都 false）、server＝專用服、client＝MP 客戶端
function isClient() return side == "client" end
function isServer() return side == "server" end
function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end

local GUN_DELTA, BATTERY_DELTA = 0.0009, 0.007
local function newDrainable(delta, uses)
    local it = { delta = delta, syncs = 0 }
    it.max = math.floor(1 / delta)
    it.uses = uses or it.max
    function it:getCurrentUses() return self.uses end
    function it:getMaxUses() return self.max end
    function it:setCurrentUses(n) self.uses = n end
    function it:getCurrentUsesFloat() return self.uses * self.delta end
    function it:setCurrentUsesFloat(f)
        f = math.max(0, math.min(1, f))
        self.uses = math.floor(f / self.delta + 0.5)
    end
    function it:setCurrentUsesFrom(other)
        self.uses = math.floor(other:getCurrentUses() / other:getMaxUses() * self.max)
    end
    function it:syncItemFields() self.syncs = self.syncs + 1 end
    return it
end
local function list(items)
    return { size = function() return #items end, get = function(_, i) return items[i + 1] end }
end
local function newData(gun, created)
    return {
        getFirstInputItemWithFlag = function(_, flag) if flag == "NotEmpty" then return gun end end,
        getAllCreatedItems = function() return list(created) end,
    }
end
-- 引擎做配方：產出物先建好（新電池滿電），再用名字找 OnCreate，找得到才呼叫（呼叫時傳 data 與 character）
local function craft(gunUses, opts)
    opts = opts or {}
    local gun = opts.gun ~= false and newDrainable(GUN_DELTA, gunUses) or nil
    local battery = newDrainable(BATTERY_DELTA)
    local created = opts.noOutput and {} or { battery }
    local fn = DAMN and DAMN.OnCreate and DAMN.OnCreate.PlasticWeldingGunBatteryRemoval
    local ok, err = true, nil
    if fn then ok, err = pcall(fn, newData(gun, created), {}) end
    return gun, battery, ok, err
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
-- opts.upstream＝"none"：連 DAMN 表都沒有；opts.define＝<函式>：上游自己定義了同名函式
local function reset(opts)
    opts = opts or {}
    handlers, printed = {}, {}
    active = opts.mods or { damnlib = true, MinidoracatServerPatchFor42 = true }
    side = opts.side or "server"
    DAMN, MSP_DamnWeldingGunBattery, MSP_DamnRepairTarp = nil, nil, nil
    local function upstream()
        if opts.upstream == "none" then return end
        loadUpstream()
        if opts.define then DAMN.OnCreate.PlasticWeldingGunBatteryRemoval = opts.define end
        if opts.tarp then assert(load(readFile(TARP_PATCH), "@" .. TARP_PATCH))() end
    end
    if opts.patch == "before" then loadPatch(); upstream()
    elseif opts.patch == "after" then upstream(); loadPatch()
    else upstream() end
    fire("OnInitGlobalModData", true)
end

local function suite()
    -- 1. 前提（失敗＝上游或原版改了，照 upstream.json damnlib 的 recheck 重核）
    local remove = block(RECIPES, "craftRecipe", "damnCraftRemoveBatteryFromPlasticWeldingGun")
    local insert = block(RECIPES, "craftRecipe", "damnCraftInsertBatteryIntoPlasticWeldingGun")
    check("前提：拆電池配方用 " .. REMOVE .. "、焊槍 mode:keep flags[NotEmpty]、產出 Base.Battery、沒有 InheritUsesAndEmpty",
        has(remove, "OnCreate%s*=%s*DAMN%.OnCreate%.PlasticWeldingGunBatteryRemoval%s*,")
        and has(remove, "%[damnCraft%.PlasticWeldingGun%]%s+mode:keep%s+flags%[NotEmpty%]")
        and has(remove, "item%s+1%s+Base%.Battery") and not has(remove, "InheritUses"))
    check("前提：裝電池配方的焊槍 mode:destroy flags[IsEmpty]、沒有 ItemCount（永遠做不了，本補丁不補）",
        has(insert, "%[damnCraft%.PlasticWeldingGun%]%s+mode:destroy%s+flags%[IsEmpty%]") and not has(insert, "ItemCount"))
    local gunItem = block(ITEMS, "item", "PlasticWeldingGun")
    check("前提：焊槍 DisappearOnUse FALSE、UseDelta 0.0009、tag base:usesbattery",
        has(gunItem, "DisappearOnUse%s*=%s*FALSE") and has(gunItem, "UseDelta%s*=%s*0%.0009%s*,")
        and has(gunItem, "base:usesbattery"))
    local vRemove = block(ELECTRICAL, "craftRecipe", "RemoveBattery")
    local vInsert = block(ELECTRICAL, "craftRecipe", "InsertBattery")
    check("前提：原版 RemoveBattery（InheritUsesAndEmpty）與 InsertBattery 仍收 base:usesbattery",
        has(vRemove, "base:usesbattery") and has(vRemove, "InheritUsesAndEmpty") and has(vInsert, "base:usesbattery")
        and has(vInsert, "torchBatteryInsert"))
    check("前提：原版電池 UseDelta 0.007（142 次）", has(block(DRAINABLE, "item", "Battery"), "UseDelta%s*=%s*0%.007%s*,"))
    reset()
    check("前提：上游原檔載入後兩個 OnCreate 都是 nil",
        type(DAMN) == "table" and type(DAMN.OnCreate) == "table" and DAMN.OnCreate.PlasticWeldingGunBatteryRemoval == nil
        and DAMN.OnCreate.PlasticWeldingGunBatteryInsert == nil)
    local gun, battery = craft(556)
    check("前提：上游原樣拆電池，焊槍 556 不變、電池 142（滿）", gun.uses == 556 and battery.uses == 142)

    -- 2. 兩種載入順序：電量照比例搬到電池、焊槍歸 0
    for _, order in ipairs({ "after", "before" }) do
        reset({ patch = order })
        check(order .. "：OnInitGlobalModData 時補上、印一行 installed",
            MSP_DamnWeldingGunBattery ~= nil and DAMN.OnCreate.PlasticWeldingGunBatteryRemoval == MSP_DamnWeldingGunBattery.handler
            and #printed == 1 and printedMatching("welding gun battery fix installed") == 1)
        gun, battery = craft(556)
        check(order .. "：556/1111 → 電池 71/142、焊槍 0、電池同步一次、焊槍不同步（引擎同步 keep 輸入）",
            battery.uses == 71 and gun.uses == 0 and battery.syncs == 1 and gun.syncs == 0)
        gun, battery = craft(1111)
        check(order .. "：滿電 1111 → 142（不是 143）", battery.uses == 142 and gun.uses == 0)
        gun, battery = craft(1)
        check(order .. "：剩 1 次 → 電池 0、焊槍 0", battery.uses == 0 and gun.uses == 0)
    end
    local beforeKeys = {}
    for k in pairs(_G) do beforeKeys[k] = true end
    local g1, b1 = craft(1000)
    local g2, b2 = craft(300)
    check("兩次拆各算各的（1000 → 127、300 → 38）", b1.uses == 127 and b2.uses == 38 and g1.uses == 0 and g2.uses == 0)
    local extra = nil
    for k in pairs(_G) do if not beforeKeys[k] then extra = k end end
    check("拆電池不寫全域", extra == nil)

    -- 3. 守衛
    local ok
    gun, battery, ok = craft(0)
    check("焊槍已是 0（上游改用 InheritUsesAndEmpty 的情況）：電池不動、不同步", ok and battery.uses == 142 and battery.syncs == 0)
    gun, battery, ok = craft(556, { noOutput = true })
    check("沒有產出物：焊槍不動、不報錯", ok and gun.uses == 556 and gun.syncs == 0)
    gun, battery, ok = craft(nil, { gun = false })
    check("找不到 NotEmpty 輸入：不報錯、電池不動", ok and battery.uses == 142 and battery.syncs == 0)

    -- 4. 安裝條件
    reset({ patch = "after", side = "sp", mods = { ["\\damnlib"] = true } })
    gun, battery = craft(556)
    check("單機、mod id 寫成 \\damnlib：照樣補上", MSP_DamnWeldingGunBattery ~= nil
        and printedMatching("welding gun battery fix installed") == 1 and battery.uses == 71 and gun.uses == 0)
    reset({ patch = "after", mods = { MinidoracatServerPatchFor42 = true } })
    check("damnlib 沒啟用：不註冊事件、不設全域表、不印 log", count("OnInitGlobalModData") == 0
        and MSP_DamnWeldingGunBattery == nil and #printed == 0 and DAMN.OnCreate.PlasticWeldingGunBatteryRemoval == nil)
    reset({ patch = "after", side = "client" })
    check("MP 客戶端：不註冊事件、不補函式、不印 log", count("OnInitGlobalModData") == 0 and MSP_DamnWeldingGunBattery == nil
        and #printed == 0 and DAMN.OnCreate.PlasticWeldingGunBatteryRemoval == nil)
    reset({ patch = "after", upstream = "none" })
    check("damnlib 啟用但沒有 DAMN 表：印 NOT installed、不報錯", MSP_DamnWeldingGunBattery == nil and DAMN == nil
        and printedMatching("welding gun battery fix NOT installed") == 1)
    local upstreamFn = function() end
    reset({ patch = "after", define = upstreamFn })
    check("上游自己定義了同名函式：不覆蓋、印一行 NOT installed（退場）", MSP_DamnWeldingGunBattery == nil
        and DAMN.OnCreate.PlasticWeldingGunBatteryRemoval == upstreamFn and printedMatching("retire this patch") == 1)
    for _, order in ipairs({ "after", "before" }) do
        reset({ patch = order, tarp = true })
        check(order .. "：和防水布補丁並存，兩個都裝上", MSP_DamnRepairTarp ~= nil
            and DAMN.OnCreate.RepairTarp == MSP_DamnRepairTarp.wrapper
            and DAMN.OnCreate.PlasticWeldingGunBatteryRemoval == MSP_DamnWeldingGunBattery.handler
            and printedMatching("installed") == 2)
    end

    -- 5. 補丁再載入、OnInitGlobalModData 再觸發：不重裝、不印 NOT installed
    reset({ patch = "after" })
    loadPatch()
    fire("OnInitGlobalModData", true)
    gun, battery = craft(556)
    check("再觸發：不重裝、只印一行 installed、拆電池照常", #printed == 1
        and DAMN.OnCreate.PlasticWeldingGunBatteryRemoval == MSP_DamnWeldingGunBattery.handler
        and battery.uses == 71 and gun.uses == 0)
end

rawPrint("== damnlib 焊槍拆電池補丁（上游 " .. VERSION .. "）")
suite()

if arg and arg[1] == "--mutants" then
    local mutants = {
        { "不抄電量", "    battery:setCurrentUsesFrom(gun)\n", "" },
        { "不清焊槍", "    gun:setCurrentUsesFloat(0)\n", "" },
        { "先清再抄", "    battery:setCurrentUsesFrom(gun)\n    gun:setCurrentUsesFloat(0)\n",
            "    gun:setCurrentUsesFloat(0)\n    battery:setCurrentUsesFrom(gun)\n" },
        { "改用浮點電量", "battery:setCurrentUsesFrom(gun)", "battery:setCurrentUsesFloat(gun:getCurrentUsesFloat())" },
        { "不同步電池", "    battery:syncItemFields()\n", "" },
        { "也同步焊槍", "    battery:syncItemFields()\n", "    battery:syncItemFields()\n    gun:syncItemFields()\n" },
        { "拿掉焊槍 nil 守衛", "if not gun or gun:getCurrentUses() <= 0", "if gun:getCurrentUses() <= 0" },
        { "拿掉焊槍已空守衛", "not gun or gun:getCurrentUses() <= 0 or ", "not gun or " },
        { "拿掉沒有產出物守衛", " or created:size() == 0 then", " then" },
        { "覆蓋上游已有的函式", "    if existing ~= nil then\n", "    if false then\n" },
        { "不擋重裝", "    if MSP_DamnWeldingGunBattery and existing == MSP_DamnWeldingGunBattery.handler then return end\n", "" },
        { "載入時就裝", "Events.OnInitGlobalModData.Add(install)", "install()" },
        { "客戶端也裝", "if isClient() then return end", "" },
        { "不檢查上游啟用", 'if not (mods:contains("damnlib") or mods:contains("\\\\damnlib")) then return end', "" },
        { "不認 \\damnlib", ' or mods:contains("\\\\damnlib")', "" },
        { "裝到 Insert 的名字", "onCreate.PlasticWeldingGunBatteryRemoval = removeBattery",
            "onCreate.PlasticWeldingGunBatteryInsert = removeBattery" },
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
