-- 離線測試：Machinery 地圖砂輪機補丁（MSP_MachineryWorldGrinder）。載入「未修改的」上游（本機 Steam 訂閱副本）
--   Machinery <版本目錄>/media/lua/shared/Machinery/Service.lua（它 require Registry、MoveableProps 與全部 Machines/*.lua）
-- 假引擎：物件的 getEntityScript 照 GameEntity.java:137-145 讀 Script 元件；元件四種：
--   item    原版物品腳本 Mov_BenchGrinder（地圖或放下時 CustomItem 分支生的，isOriginalIsItem 為 true，GameEntityFactory.java:83-103）
--   regitem 來自物品、但名字是 Machinery 登記過的 entity 腳本（假想的擴充 MOD 用物品腳本名登記機器）：要照上游
--   machine Machinery 自己的 entity 腳本（照配方做的），entity 其他非物品 entity 腳本；nil＝沒有元件
-- 伺服器入口 Service.execute 也一起比（getCell 回放著這個物件的格子，玩家在旁邊）。
--   lua scripts/test_machinery_world_grinder.lua             行為與邊界
--   lua scripts/test_machinery_world_grinder.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local ROOT = "D:/SteamLibrary/steamapps/workshop/content/108600/3780027195/mods/Machinery/"
local VER = U.pick(ROOT)
local LUA = ROOT .. VER .. "/media/lua/"
local SHARED = LUA .. "shared/"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/shared/Patches/Machinery/MSP_MachineryWorldGrinder.lua"

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, active, loaded, cellObject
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

function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
-- 載入時只當名字用的列舉
local function enum() return setmetatable({}, { __index = function(_, k) return k end }) end
ItemTag, WeaponCategory, Fluid, BodyPartType = enum(), enum(), enum(), enum()
function getScriptManager() return { getItemsTag = function() return { size = function() return 0 end } end } end
function getCell()
    return { getGridSquare = function()
        return { getObjects = function()
            return { size = function() return 1 end, get = function() return cellObject end }
        end }
    end }
end
local PLAYER = { getVehicle = function() return nil end, DistToProper = function() return 1 end }

local SCRIPT_TYPE = setmetatable({}, { __tostring = function() return "ComponentType.Script" end })

-- 引擎 require：同名只跑一次，回傳檔案的回傳值
function require(name)
    if loaded[name] ~= nil then return loaded[name] end
    if name == "Fluids/ISFluidContainer" then loaded[name] = true return true end
    assert(name:find("^Machinery/"), "沒預期的 require：" .. name)
    local path = SHARED .. name .. ".lua"
    local result = assert(load(U.readFile(path), "@" .. path))()
    loaded[name] = result == nil and true or result
    return loaded[name]
end

local SCRIPT_NAMES = { item = "Mov_BenchGrinder", regitem = "MachineryBenchGrinderStation", machine = "MachineryBenchGrinderStation", entity = "SomeOtherEntity" }
-- kind：nil 沒有元件，或 SCRIPT_NAMES 的鍵
local function newObject(sprite, kind)
    local info = kind and {
        getScript = function() return { getName = function() return SCRIPT_NAMES[kind] end } end,
        isOriginalIsItem = function() return kind == "item" or kind == "regitem" end,
    }
    local o = {}
    function o:getSprite() return sprite and { getName = function() return sprite end } or nil end
    function o:getEntityScript() return info and info:getScript() or nil end
    function o:getComponent(t)
        assert(t == SCRIPT_TYPE, "getComponent 的參數不是 ComponentType.Script")
        return info
    end
    return o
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

-- opts.mods 啟用的 mod id；opts.order "before"／"after"／nil（不載補丁）；opts.upstream=false 不載上游；
-- opts.beforeBoot(env) 在 OnGameBoot 前改環境；回傳 OnGameBoot 前的上游函式
local upstreamFn
local function reset(opts)
    opts = opts or {}
    handlers, printed, loaded = {}, {}, {}
    active = {}
    for _, id in ipairs(opts.mods or { "Machinery" }) do active[id] = true end
    Machinery, MSP_MachineryWorldGrinder = nil, nil
    ComponentType = { Script = SCRIPT_TYPE }
    if opts.order == "before" then loadPatch() end
    if opts.upstream ~= false then require("Machinery/Service") end
    if opts.order == "after" then loadPatch() end
    if opts.beforeBoot then opts.beforeBoot() end
    upstreamFn = Machinery and Machinery.Registry and Machinery.Registry.getEntityScriptName
    fire("OnGameBoot")
end

local function variantKey(machine, variant)
    if not variant then return "nil" end
    if machine and variant == machine.defaultVariant then return "default" end
    for k, v in pairs(machine and machine.variants or {}) do if v == variant then return k end end
    return "?"
end

-- 上游會用到 getEntityScriptName 的每個結果，串成一個字串（不同次載入之間可比）
local function observe(o)
    local R = Machinery.Registry
    local m = R.getForEntity(o)
    local match = R.getSpriteMatch(o)
    cellObject = o
    local _, err = Machinery.Service.execute(PLAYER, "probe", { x = 1, y = 2, z = 0, index = 0 })
    return table.concat({
        tostring(R.getEntityScriptName(o)),
        match and (match.machineId .. "/" .. match.scriptName) or "nil",
        m and m.id or "nil",
        tostring(R.getVariantName(nil, o)), tostring(R.getVariantName(m, o)),
        tostring(R.isAdoptedWorldObject(o)),
        variantKey(m, R.getVariant(m, o)),
        R.getPowerConfig(m, o).type,
        tostring(err),
    }, "|")
end

local KINDS = { "none", "item", "regitem", "machine", "entity" }
local function sprites()
    local list = {}
    for name in pairs(Machinery.Registry.spriteToMachine) do list[#list + 1] = name end
    table.sort(list)
    list[#list + 1] = "furniture_tables_high_01_0" -- 不是機器的 sprite
    list[#list + 1] = false -- 沒有 sprite
    return list
end
local function observeAll(list)
    local out = {}
    for _, sprite in ipairs(list) do
        for _, kind in ipairs(KINDS) do
            out[tostring(sprite) .. "#" .. kind] = observe(newObject(sprite or nil, kind ~= "none" and kind or nil))
        end
    end
    return out
end

local GRINDERS = { "industry_04_20", "industry_04_21", "industry_04_22", "industry_04_23" }
local INSTALLED = "[MinidoracatServerPatchFor42][Machinery] world grinder fix installed"
local MISSING = "[MinidoracatServerPatchFor42][Machinery] world grinder fix NOT installed"

-- 前提要的上游原始碼掃描（突變不影響，只掃一次）。遊戲每個 MOD 先載 common 再載版本目錄，同路徑後者蓋前者
-- （lib_upstream_version.lua prodLuaFiles 的註解）：兩棵樹都列，只掃勝出的那份
local COMMON = ROOT .. "common/media/lua/"
local effective, listed = {}, U.listDirs("lua", { COMMON, LUA })
for _, base in ipairs({ COMMON, LUA }) do
    for _, rel in ipairs(listed[base] or {}) do effective[rel:lower()] = { rel = rel, path = base .. rel } end
end
-- 寫 Registry.entityToMachine 的寫法：Registry.register { … }／( … ) 的呼叫或定義、對表的 [ ] 或點號賦值、
-- 整張表換掉（都不含 == 比較）
local REGISTRY_WRITES = { "Registry%.register%s*[{(]", "entityToMachine%s*%[[^%]]*%]%s*=[^=]",
    "entityToMachine%s*%.%s*[%a_][%w_]*%s*=[^=]", "entityToMachine%s*=[^=]" }
local function writesRegistry(code)
    for _, pattern in ipairs(REGISTRY_WRITES) do
        if code:find(pattern) then return true end
    end
    return false
end
local scriptCalls, nameUses, nameCalls, adoptedGate, registrars = {}, 0, 0, false, {}
for _, f in pairs(effective) do
    local code = U.luaCode(U.readFile(f.path))
    for _ in code:gmatch("getEntityScript%(") do scriptCalls[#scriptCalls + 1] = f.rel end
    for _ in code:gmatch("getEntityScriptName") do nameUses = nameUses + 1 end
    for _ in code:gmatch("Registry%.getEntityScriptName%(") do nameCalls = nameCalls + 1 end
    if f.rel == "client/Machinery/WorldMachines.lua" then
        adoptedGate = code:find("if not Machinery.Registry.isAdoptedWorldObject(object) then return nil end", 1, true) ~= nil
    end
    if writesRegistry(code) then registrars[#registrars + 1] = f.rel end
end

-- rels 裡沒被行為測試的 require 鏈載入的檔（假 require 只載得到版本目錄 shared/ 底下的檔）
local function notLoaded(rels)
    local inChain, out = {}, {}
    for name in pairs(loaded) do inChain[name:lower()] = true end
    for _, rel in ipairs(rels) do
        local name = rel:match("^shared/(.+)%.lua$")
        if not (name and inChain[name:lower()]) then out[#out + 1] = rel end
    end
    table.sort(out)
    return out
end

local function suite()
    -- ===== 前提：上游原樣 =====
    check("前提：整棵 Lua 樹（common 與版本目錄）只有 shared/Machinery/Registry.lua 一處 getEntityScript()",
        #scriptCalls == 1 and scriptCalls[1] == "shared/Machinery/Registry.lua")
    check("前提：getEntityScriptName 每次出現都是 Registry.getEntityScriptName( 定義或查表呼叫（沒被存成別的參照）",
        nameUses > 0 and nameUses == nameCalls)
    check("前提：右鍵 Use 由 isAdoptedWorldObject 把關（WorldMachines.lua）", adoptedGate)

    reset()
    -- 補丁用 entityToMachine 判斷，遊戲自動載入的登記檔若不在 require 鏈裡，實機的表會和這裡不同
    local missing = notLoaded(registrars)
    check("前提：會登記機器的有效檔（Registry.register、寫 entityToMachine）都在 Service.lua 的 require 鏈裡"
        .. (#missing > 0 and "（沒載入：" .. table.concat(missing, "、") .. "）" or ""), #registrars > 1 and #missing == 0)
    check("閘門自檢：require 鏈外的登記檔（例：另一個檔替 Mov_BenchGrinder 登記別名）會被列出",
        writesRegistry('Machinery.Registry.entityToMachine["Mov_BenchGrinder"] = "benchGrinderStation"')
        and writesRegistry("Machinery.Registry.entityToMachine.Mov_BenchGrinder = 'benchGrinderStation'")
        and writesRegistry("Machinery.Registry.entityToMachine = { Mov_BenchGrinder = 'benchGrinderStation' }")
        and writesRegistry('Machinery.Registry.register { id = "alias" }')
        and not writesRegistry('Machinery.Registry.registerOperation("x", op)')
        and not writesRegistry("if Registry.entityToMachine[name] == id then")
        and #notLoaded({ "shared/Machinery/Aliases.lua", "client/Machinery/Extra.lua", "shared/Machinery/Machines/TableSaw.lua" }) == 2)
    local list = sprites()
    local A = observeAll(list)
    for _, g in ipairs(GRINDERS) do
        check("前提：上游原樣，帶原版物品腳本的 " .. g .. " 認不得、伺服器回 InvalidMachine",
            A[g .. "#item"] == "Mov_BenchGrinder|nil|nil|Mov_BenchGrinder|Mov_BenchGrinder|false|nil|none|IGUI_Machinery_Error_InvalidMachine")
        check("前提：上游原樣，沒有元件的 " .. g .. " 認得是 benchGrinderStation",
            A[g .. "#none"] == "nil|benchGrinderStation/MachineryBenchGrinderStation|benchGrinderStation|MachineryBenchGrinderStation|MachineryBenchGrinderStation|true|MachineryBenchGrinderStation|electric|IGUI_Machinery_Error_InvalidCommand")
    end
    check("上游原樣不印本補丁的 log", #printed == 0)

    -- ===== 補丁：兩種載入順序 =====
    for _, order in ipairs({ "after", "before" }) do
        reset({ order = order })
        local B = observeAll(sprites())
        check("[" .. order .. "] OnGameBoot 換上包裝、印一次 installed",
            Machinery.Registry.getEntityScriptName == MSP_MachineryWorldGrinder.wrapper
            and MSP_MachineryWorldGrinder.original == upstreamFn and printedMatching(INSTALLED) == 1 and #printed == 1)
        local unchanged, itemLikeBare = true, true
        for _, sprite in ipairs(list) do
            local s = tostring(sprite)
            for _, kind in ipairs(KINDS) do
                local key = s .. "#" .. kind
                if kind == "item" then
                    if B[key] ~= A[s .. "#none"] then itemLikeBare = false end
                elseif B[key] ~= A[key] then
                    unchanged = false
                end
            end
        end
        check("[" .. order .. "] 沒有元件、Machinery 自己的、別的非物品 entity、名字有登記的物品來源：每個 sprite 的結果都和上游一樣", unchanged)
        check("[" .. order .. "] 帶原版物品腳本的物件：結果和上游對同 sprite、沒有元件的物件一樣", itemLikeBare)
        for _, g in ipairs(GRINDERS) do
            local o = newObject(g, "item")
            local m = Machinery.Registry.getForEntity(o)
            cellObject = o
            local ok, err = Machinery.Service.execute(PLAYER, "probe", { x = 1, y = 2, z = 0, index = 0 })
            check("[" .. order .. "] 搬過的 " .. g .. "：benchGrinderStation、算地圖機器、electric、伺服器通過機器檢查",
                m and m.id == "benchGrinderStation" and Machinery.Registry.isAdoptedWorldObject(o)
                and Machinery.Registry.getPowerConfig(m, o).type == "electric"
                and Machinery.Registry.getVariantName(m, o) == "MachineryBenchGrinderStation"
                and ok == false and err == "IGUI_Machinery_Error_InvalidCommand")
        end
    end

    -- ===== 邊界 =====
    reset({ order = "after" })
    fire("OnGameBoot")
    check("OnGameBoot 再觸發：不重包，original 仍是上游函式，不再印 log",
        Machinery.Registry.getEntityScriptName == MSP_MachineryWorldGrinder.wrapper
        and MSP_MachineryWorldGrinder.original == upstreamFn and printedMatching(INSTALLED) == 1)
    check("nil 物件回 nil", Machinery.Registry.getEntityScriptName(nil) == nil)
    local boom = newObject("industry_04_20", "item")
    function boom:getEntityScript() error("boom from upstream") end
    local ok, err = pcall(Machinery.Registry.getEntityScriptName, boom)
    check("上游丟的錯照樣丟出", not ok and tostring(err):find("boom from upstream", 1, true) ~= nil)
    Machinery.Registry.getEntityScriptName = MSP_MachineryWorldGrinder.original
    check("負對照：放回 original 就回到上游原樣（E2E 靠這個）",
        Machinery.Registry.getForEntity(newObject("industry_04_20", "item")) == nil)

    reset({ order = "after", mods = { "\\Machinery" } })
    check("mod id 帶 \\ 前綴也會裝", MSP_MachineryWorldGrinder ~= nil and printedMatching(INSTALLED) == 1)

    reset({ order = "after", mods = {}, upstream = false })
    check("沒有 Machinery：不註冊事件、不設全域、不印 log",
        count("OnGameBoot") == 0 and MSP_MachineryWorldGrinder == nil and #printed == 0)

    ok = pcall(reset, { order = "after", upstream = false })
    check("Machinery 啟用但沒有 Registry：不出錯、印一次 NOT installed、不設全域",
        ok and printedMatching(MISSING) == 1 and #printed == 1 and MSP_MachineryWorldGrinder == nil)

    ok = pcall(reset, { order = "after", beforeBoot = function() Machinery.Registry.getEntityScriptName = nil end })
    check("上游改名（沒有 getEntityScriptName）：不出錯、印 NOT installed、不設全域",
        ok and printedMatching(MISSING) == 1 and MSP_MachineryWorldGrinder == nil)

    ok = pcall(reset, { order = "after", beforeBoot = function() ComponentType = nil end })
    check("沒有 ComponentType：不出錯、印 NOT installed、上游函式不動",
        ok and printedMatching(MISSING) == 1 and MSP_MachineryWorldGrinder == nil
        and Machinery.Registry.getEntityScriptName == upstreamFn)

    ok = pcall(reset, { order = "after", beforeBoot = function() Machinery.Registry.entityToMachine = nil end })
    check("上游改名（沒有 entityToMachine）：不出錯、印 NOT installed、上游函式不動",
        ok and printedMatching(MISSING) == 1 and MSP_MachineryWorldGrinder == nil
        and Machinery.Registry.getEntityScriptName == upstreamFn)
end

rawPrint("== Machinery 地圖砂輪機補丁（Machinery " .. VER .. "）")
suite()

if arg and arg[1] == "--mutants" then
    -- { 名稱, { 原文, 換成 }, ... }：一個突變可改好幾處
    local mutants = {
        { "不看 isOriginalIsItem", { " and entity:getComponent(SCRIPT):isOriginalIsItem() then", " then" } },
        { "條件反過來", { "and entity:getComponent(SCRIPT):isOriginalIsItem() then", "and not entity:getComponent(SCRIPT):isOriginalIsItem() then" } },
        { "回原名", { "isOriginalIsItem() then return nil end", "isOriginalIsItem() then return name end" } },
        { "不看登記表", { " and not registry.entityToMachine[name]", "" } },
        { "不檢查 entityToMachine", { ' or type(registry.entityToMachine) ~= "table"', "" } },
        { "不擋重包", { "    if MSP_MachineryWorldGrinder and original == MSP_MachineryWorldGrinder.wrapper then return end\n", "" } },
        { "不檢查 mod", { 'if not (mods:contains("Machinery") or mods:contains("\\\\Machinery")) then return end', "" } },
        { "不認 \\ 前綴", { ' or mods:contains("\\\\Machinery")', "" } },
        { "載入時就裝", { "Events.OnGameBoot.Add(install)", "install()" } },
        { "不檢查形狀", { 'if type(original) ~= "function" or type(registry.entityToMachine) ~= "table" or not SCRIPT then', "if false then" } },
        { "不檢查 ComponentType", { ' or not SCRIPT then', " then" } },
        { "沒換上包裝", { "    registry.getEntityScriptName = wrapper\n", "" } },
        { "吞掉上游的錯", { "local name = original(entity)", "local _, name = pcall(original, entity)" } },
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
