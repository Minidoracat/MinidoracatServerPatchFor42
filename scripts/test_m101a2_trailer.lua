-- 離線測試：MSP_M101A2Trailer（shared 載入時替 M101A2 軍用小拖車的 2 條配方補 MetaRecipe、替篷布拆裝補位置）。
-- 讀「未修改的」上游（本機 Steam 訂閱副本）86chevyCUCV 的配方、拖車、篷布範本與雜誌，建假 ScriptManager／CraftRecipe／VehicleScript，
-- 逐欄比對補丁前後：只能多出該補的那幾個值，其他一個字都不能變。
-- 假引擎照 ScriptParser.readBlock（:11-46，含子區塊結束後跳過一個字元）、CraftRecipe.Load（:354-491，只設 body 寫到的鍵、Tags 追加）、
-- VehicleScript.LoadPart／LoadTable（:909-1010、:1128-1147，併進既有的零件與表）、ScriptManager.getItemName（:1340-1343，第一個點之後）。
--   lua scripts/test_m101a2_trailer.lua             行為與邊界
--   lua scripts/test_m101a2_trailer.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local ROOT = "D:/SteamLibrary/steamapps/workshop/content/108600/3428008364/mods/86chevyCUCV/"
local TXT = ROOT .. U.pick(ROOT) .. "/media/scripts/vehicles/"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/shared/Patches/86chevyCUCV/MSP_M101A2Trailer.lua"
local MOD, TARP, LID = "86chevyCUCV", "M101A2.MakeTarp", "M101A2.MakeTrunkLid"

local function stripComments(s) return (s:gsub("/%*.-%*/", "")) end
local RAW = {
    recipes = stripComments(U.readFile(TXT .. "TrailerM101A2cargo_recipes.txt")),
    trailer = stripComments(U.readFile(TXT .. "TrailerM101A2cargo.txt")),
    tarp = stripComments(U.readFile(TXT .. "template_M101A2_bed_extras.txt")),
    lid = stripComments(U.readFile(TXT .. "template_M101A2_trunkdoor.txt")),
    items = stripComments(U.readFile(TXT .. "86chevyCUCV_vehiclesitems.txt")),
}

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

-- ===== 假引擎 =====
local function readBlock(s, start, block)
    local i = start
    while i <= #s do
        local c = s:sub(i, i)
        if c == "{" then
            local words = {}
            for w in s:sub(start, i - 1):gmatch("%S+") do words[#words + 1] = w end
            local child = { type = words[1], id = words[2], values = {}, children = {} }
            block.children[#block.children + 1] = child
            i = readBlock(s, i + 1, child)
            start = i
        elseif c == "}" then
            return i + 1
        elseif c == "," then
            local k, v = s:sub(start, i - 1):match("^(.-)=(.*)$")
            block.values[#block.values + 1] = k and { trim(k), trim(v) } or { trim(s:sub(start, i - 1)), "" }
            start = i + 1
        end
        i = i + 1
    end
    return i
end
local function parse(s)
    local block = { values = {}, children = {} }
    readBlock(s, 1, block)
    return block
end
local function moduleBlocks(s, kind)
    local out = {}
    for _, b in ipairs(parse(s).children[1].children) do if b.type == kind then out[#out + 1] = b end end
    return out
end

local world
local Recipe = {}
Recipe.__index = Recipe
function Recipe:fill(name, block)
    self.name = name
    for _, kv in ipairs(block.values) do
        local k = kv[1]:lower()
        if k ~= "" and kv[2] ~= "" then
            if k == "tags" then self.tags[#self.tags + 1] = kv[2] else self.values[k] = kv[2] end
        end
    end
    for _, b in ipairs(block.children) do
        for _, kv in ipairs(b.values) do self.io[#self.io + 1] = b.type .. ": " .. kv[1] end
    end
end
function Recipe:Load(name, body)
    if world.sabotage[name] == "error" then error("engine API changed") end
    if world.sabotage[name] == "ignored" then return end
    world.loads = world.loads + 1
    self:fill(name, parse(body).children[1])
end
function Recipe:getMetaRecipe() return self.values.metarecipe end
function Recipe:getScriptObjectFullType() return "Base." .. self.name end

local function loadTable(block, existing)
    local t = existing or {}
    for _, kv in ipairs(block.values) do t[kv[1]] = kv[2] ~= "" and kv[2] or nil end
    for _, c in ipairs(block.children) do t[c.type] = loadTable(c, type(t[c.type]) == "table" and t[c.type] or nil) end
    return t
end
local Vehicle = {}
Vehicle.__index = Vehicle
function Vehicle:fill(block)
    for _, b in ipairs(block.children) do
        if b.type == "area" then self.areas[b.id] = b
        elseif b.type == "part" then
            local part = self.parts[b.id] or { values = {}, tables = {}, rest = {} }
            self.parts[b.id] = part
            for _, kv in ipairs(b.values) do part.values[kv[1]] = kv[2] end
            for _, c in ipairs(b.children) do
                if c.type == "table" then part.tables[c.id] = loadTable(c, part.tables[c.id])
                else part.rest[#part.rest + 1] = c end
            end
        end
    end
end
function Vehicle:Load(name, body)
    if world.sabotage[name] == "error" then error("engine API changed") end
    world.loads = world.loads + 1
    self.name = name
    self:fill(parse(body).children[1])
end
function Vehicle:getPartById(id) return self.parts[id] end
function Vehicle:getAreaById(id) return self.areas[id] end

-- opts：mods 啟用的 id、recipes／trailer／tarp 改過的上游文字、sabotage、noTrailer
local function build(opts)
    world = { recipes = {}, vehicles = {}, loads = 0, mods = {}, sabotage = opts.sabotage or {} }
    for _, id in ipairs(opts.mods or { MOD }) do world.mods[id] = true end
    for _, b in ipairs(moduleBlocks(opts.recipes or RAW.recipes, "craftRecipe")) do
        local r = setmetatable({ values = {}, tags = {}, io = {} }, Recipe)
        r:fill(b.id, b)
        world.recipes[b.id] = r
    end
    if not opts.noTrailer then
        local v = setmetatable({ name = "TrailerM101A2cargo", areas = {}, parts = {} }, Vehicle)
        for _, src in ipairs({ opts.tarp or RAW.tarp, RAW.lid }) do
            for _, b in ipairs(moduleBlocks(src, "template")) do v:fill(b) end
        end
        v:fill(moduleBlocks(opts.trailer or RAW.trailer, "vehicle")[1])
        world.vehicles.TrailerM101A2cargo = v
    end
end

-- 只切第一個點（ScriptManager.java:1340-1343）；切完還有點又查不到，就再切一次（ScriptBucket.java:252-254）
local function item(name) return (name:gsub("^[^.]*%.", "", 1)) end
function getScriptManager()
    return {
        getCraftRecipe = function(_, name) return world.recipes[item(name)] or world.recipes[item(item(name))] end,
        getVehicle = function(_, name) return world.vehicles[item(name)] end,
    }
end
function getActivatedMods() return { contains = function(_, id) return world.mods[id] == true end } end

-- 攤平成「路徑 = 值」的清單，拿來比補丁前後差在哪
local function dump()
    local out = {}
    local function walk(path, v)
        if type(v) ~= "table" then out[path .. " = " .. tostring(v)] = true return end
        for k, x in pairs(v) do walk(path .. "/" .. tostring(k), x) end
    end
    walk("recipe", world.recipes)
    walk("vehicle", world.vehicles)
    return out
end
local function added(before, after)
    local plus, minus = {}, {}
    for line in pairs(after) do if not before[line] then plus[#plus + 1] = line end end
    for line in pairs(before) do if not after[line] then minus[#minus + 1] = line end end
    table.sort(plus)
    return table.concat(plus, "\n"), #minus
end

local printed
local rawPrint = print
function print(...) printed[#printed + 1] = table.concat({ ... }, " ") end
local SOURCE = U.readFile(PATCH)
local function run(source)
    printed = {}
    assert(load(source, "@MSP_M101A2Trailer.lua"))()
end

-- ===== 玩家看得到的結果 =====
-- 讀完雜誌後角色身上的名字（上游真檔）；isRecipeKnown 比配方名與 MetaRecipe（IsoGameCharacter.java:11733-11741）
local TAUGHT = {}
for name in assert(RAW.items:match("item%s+86chevyCUCVMagazine%s*%b{}"):match("LearnedRecipes%s*=%s*([^,]+)")):gmatch("[^;%s]+") do TAUGHT[name] = true end
local function known(recipeName, learnt)
    local r = world.recipes[recipeName] or world.recipes[(recipeName:gsub("%.", ""))]
    return (r.values.needtobelearn or ""):lower() ~= "true" or learnt[r.name] == true or learnt[r:getMetaRecipe() or 0] == true
end
-- 裝或拆時走去的位置（ISVehiclePartMenu.lua:174、:209），拖車沒有這個位置就回 false
local function reach(work, partId)
    local v = world.vehicles.TrailerM101A2cargo
    local part = v.parts[partId or "M101A2Tarp"]
    local area = part.tables[work].area or part.values.area
    return v.areas[area] ~= nil and area
end

local pass, fail, quiet = 0, 0, false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end
local P = "[MinidoracatServerPatchFor42][M101A2Trailer]"
-- 每項剛好一行，照 want：true＝installed，字串＝skip 且含這段原因
local function lines(want)
    if #printed ~= 3 then return false end
    for i, what in ipairs({ "recipe M101A2.MakeTarp", "recipe M101A2.MakeTrunkLid", "tarp work position" }) do
        local head = P .. (want[i] == true and " installed " or " skip ") .. what
        if want[i] == true and printed[i] ~= head then return false end
        if want[i] ~= true and not (printed[i]:sub(1, #head + 2) == head .. ": " and printed[i]:find(want[i], 1, true)) then return false end
    end
    return true
end

local META_TARP = "recipe/M101A2.MakeTarp/values/metarecipe = M101A2MakeTarp"
local META_LID = "recipe/M101A2.MakeTrunkLid/values/metarecipe = M101A2MakeTrunkLid"
local AREAS = "vehicle/TrailerM101A2cargo/parts/M101A2Tarp/tables/install/area = TireFrontLeft\n"
    .. "vehicle/TrailerM101A2cargo/parts/M101A2Tarp/tables/uninstall/area = TireFrontLeft"

local function edit(s, pat, repl)
    local out, n = s:gsub(pat, repl)
    assert(n >= 1, "上游文字找不到 " .. pat)
    return out
end
local RECIPES_RENAMED = RAW.recipes:gsub("craftRecipe%s+M101A2%.", "craftRecipe M101A2")
local TRAILER_FIXED = RAW.trailer:gsub("area%s+TruckBed%s", "area TireRearLeft { xywh = 1 1 1 1, }\n\t\t%0", 1)

local function suite(source)
    -- 0. 前提：上游真的還是錯的。這裡 FAIL 代表上游修了，照 upstream.json 的 recheck 重核、該刪就刪補丁
    build({})
    check("premise: magazine teaches the undotted names", TAUGHT.M101A2MakeTarp and TAUGHT.M101A2MakeTrunkLid)
    check("premise: after reading, neither recipe is known", not known(TARP, TAUGHT) and not known(LID, TAUGHT))
    check("premise: tarp work position does not exist, trunk lid one does",
        not reach("install") and not reach("uninstall") and reach("install", "TrunkDoor") ~= false)

    -- 1. 三項都還是錯
    local before = dump()
    run(source)
    local plus, minus = added(before, dump())
    check("all broken: only the 2 meta names and the 2 areas are added, nothing else changes",
        plus == META_TARP .. "\n" .. META_LID .. "\n" .. AREAS and minus == 0)
    check("all broken: three installed lines", lines({ true, true, true }))
    check("all broken: magazine readers know both, others know neither",
        known(TARP, TAUGHT) and known(LID, TAUGHT) and not known(TARP, {}) and not known(LID, {}))
    check("all broken: tarp can be fitted and removed at TireFrontLeft",
        reach("install") == "TireFrontLeft" and reach("uninstall") == "TireFrontLeft")
    check("all broken: part.area untouched", world.vehicles.TrailerM101A2cargo.parts.M101A2Tarp.values.area == "TireRearLeft")

    -- 2. 重跑（debug 單檔重載）：結果不變
    local once = dump()
    run(source)
    plus, minus = added(once, dump())
    check("rerun: nothing changes", plus == "" and minus == 0 and lines({ "already learnt as M101A2MakeTarp", "already learnt as M101A2MakeTrunkLid", true }))

    -- 3. 啟用清單寫成 \id（正式服 Mods= 的寫法）
    build({ mods = { "\\" .. MOD } })
    run(source)
    check("mod listed as \\id: all applied", lines({ true, true, true }) and known(TARP, TAUGHT) and reach("install") ~= false)

    -- 4. 上游只修好配方（改名拿掉點）：配方不動、篷布照補
    build({ recipes = RECIPES_RENAMED })
    before = dump()
    run(source)
    plus, minus = added(before, dump())
    check("recipes renamed upstream: only the tarp position is applied", plus == AREAS and minus == 0
        and lines({ "no recipe with this name", "no recipe with this name", true }))
    check("recipes renamed upstream: still known after reading", known(TARP, TAUGHT) and known(LID, TAUGHT))

    -- 4b. 上游改名後，引擎會退回去找到別人的短名配方：不能動它
    build({ recipes = edit(RECIPES_RENAMED, "module%s+Base%s*{", "%0 craftRecipe MakeTarp { NeedToBeLearn = True, } craftRecipe MakeTrunkLid { Time = 5, }") })
    assert(getScriptManager():getCraftRecipe("Base." .. TARP).name == "MakeTarp", "假引擎沒有退回短名")
    before = dump()
    run(source)
    plus, minus = added(before, dump())
    check("recipes renamed upstream, unrelated short-named recipes exist: those are untouched", plus == AREAS and minus == 0
        and lines({ "no recipe with this name", "no recipe with this name", true }))

    -- 5. 上游自己補了 MetaRecipe：不蓋掉
    build({ recipes = edit(RAW.recipes, "NeedToBeLearn = True,", "NeedToBeLearn = True,\nMetaRecipe = SomethingElse,") })
    before = dump()
    run(source)
    plus = added(before, dump())
    check("upstream has its own MetaRecipe: left alone", plus == AREAS
        and lines({ "already learnt as SomethingElse", "already learnt as SomethingElse", true }))

    -- 6. 上游只修好一條配方：另一條照補
    build({ recipes = edit(RAW.recipes, "craftRecipe%s+M101A2%.MakeTarp", "craftRecipe M101A2MakeTarp") })
    run(source)
    check("one recipe renamed: the other one is still applied",
        lines({ "no recipe with this name", true, true }) and known(TARP, TAUGHT) and known(LID, TAUGHT))

    -- 7. 上游只修好位置（拖車補上 TireRearLeft）：位置不動、配方照補
    build({ trailer = TRAILER_FIXED })
    before = dump()
    run(source)
    plus, minus = added(before, dump())
    check("position fixed upstream: only the recipes are applied", plus == META_TARP .. "\n" .. META_LID and minus == 0
        and lines({ true, true, "TireRearLeft now" }))
    check("position fixed upstream: upstream position is used", reach("install") == "TireRearLeft" and reach("uninstall") == "TireRearLeft")

    -- 8. 上游改零件自己的 area：這裡看不出來，補了也還是裝得上（檔頭寫明）
    build({ tarp = edit(RAW.tarp, "area = TireRearLeft", "area = TruckBed3") })
    run(source)
    check("part.area fixed upstream: still reachable", reach("install") ~= false and reach("uninstall") ~= false)

    -- 9. 全部修好：什麼都不改，三行 skip
    build({ recipes = RECIPES_RENAMED, trailer = TRAILER_FIXED })
    before = dump()
    run(source)
    plus, minus = added(before, dump())
    check("everything fixed upstream: nothing changes, three skip lines", plus == "" and minus == 0 and world.loads == 0
        and lines({ "no recipe with this name", "no recipe with this name", "TireRearLeft now" }))

    -- 10. 沒裝 CUCV：什麼都不做、不印
    build({ mods = { "MinidoracatServerPatchFor42", "92amgeneralM998", "KI5trailers", "damnlib" } })
    before = dump()
    local globals = {}
    for k in pairs(_G) do globals[k] = true end
    run(source)
    plus, minus = added(before, dump())
    local leaked = false
    for k in pairs(_G) do if not globals[k] then leaked = true end end
    check("CUCV not active: nothing changes, no log, no global", plus == "" and minus == 0 and world.loads == 0 and #printed == 0 and not leaked)

    -- 11. 拖車、零件或 TireFrontLeft 不在：位置那項 skip、不丟錯，配方照補
    build({ noTrailer = true })
    run(source)
    check("trailer gone: recipes applied, position skipped", lines({ true, true, "trailer or tarp part not found" }))
    build({ tarp = edit(RAW.tarp, "part M101A2Tarp", "part RenamedTarp") })
    run(source)
    check("tarp part renamed: no new part is created", lines({ true, true, "trailer or tarp part not found" })
        and world.vehicles.TrailerM101A2cargo.parts.M101A2Tarp == nil)
    build({ trailer = edit(RAW.trailer, "area TireFrontLeft", "area TireMiddleLeft") })
    run(source)
    check("no TireFrontLeft: position skipped", lines({ true, true, "no TireFrontLeft" }) and not reach("install"))

    -- 12. 引擎沒吃進，或 Lua 端出錯：那項印原因，另外兩項照補
    build({ sabotage = { [TARP] = "ignored" } })
    run(source)
    check("Load did not take: reported, others applied", lines({ "load did not take", true, true }))
    build({ sabotage = { [TARP] = "error" } })
    check("Lua error in a recipe: caught, others applied", pcall(run, source) and lines({ "failed ", true, true }))
    build({ sabotage = { TrailerM101A2cargo = "error" } })
    check("Lua error in the trailer: caught, recipes applied", pcall(run, source) and lines({ true, true, "failed " }))
end

suite(SOURCE)

if arg[1] == "--mutants" then
    local MUTANTS = {
        { "recipe looked up without Base.", "sm:getCraftRecipe(full)", "sm:getCraftRecipe(name)" },
        { "no identity check", " or recipe:getScriptObjectFullType() ~= full", "" },
        { "ignore activation", 'if not (mods:contains("86chevyCUCV") or mods:contains("\\\\86chevyCUCV")) then return end', "" },
        { "ignore \\id form", ' or mods:contains("\\\\86chevyCUCV")', "" },
        { "overwrite upstream MetaRecipe", 'if recipe:getMetaRecipe() then return "already learnt as " .. recipe:getMetaRecipe() end', "" },
        { "no missing-recipe check", "not recipe or ", "" },
        { "Load under another name", "recipe:Load(name,", 'recipe:Load("MakeTarp",' },
        { "no result check", 'if recipe:getMetaRecipe() ~= learnt then return "load did not take" end', "" },
        { "resend inputs", '" { MetaRecipe = "', '" { inputs { item 1 [Base.Tarp], } MetaRecipe = "' },
        { "drop NeedToBeLearn", '" { MetaRecipe = "', '" { NeedToBeLearn = False, MetaRecipe = "' },
        { "wrong learnt name", '"M101A2.MakeTarp", "M101A2MakeTarp"', '"M101A2.MakeTarp", "M101A3MakeTarp"' },
        { "swap learnt names", '"M101A2.MakeTrunkLid", "M101A2MakeTrunkLid"', '"M101A2.MakeTrunkLid", "M101A2MakeTarp"' },
        { "skip trunk lid", 'apply("recipe M101A2.MakeTrunkLid", teach, "M101A2.MakeTrunkLid", "M101A2MakeTrunkLid")', "" },
        { "ignore TireRearLeft", 'if trailer:getAreaById("TireRearLeft") then return "the trailer has TireRearLeft now" end', "" },
        { "ignore missing TireFrontLeft", 'if not trailer:getAreaById("TireFrontLeft") then return "the trailer has no TireFrontLeft" end', "" },
        { "ignore missing part", ' or not trailer:getPartById("M101A2Tarp")', "" },
        { "change part.area instead", "part M101A2Tarp {\"", "part M101A2Tarp { area = TireFrontLeft,\"" },
        { "install only", " table uninstall { area = TireFrontLeft, }", "" },
        { "uninstall only", " table install { area = TireFrontLeft, }", "" },
        { "no pcall", "pcall(fn, ...)", "true, fn(...)" },
    }
    local caught = 0
    for _, mu in ipairs(MUTANTS) do
        local a, b = SOURCE:find(mu[2], 1, true)
        assert(a and not SOURCE:find(mu[2], b + 1, true), "mutant text not found exactly once: " .. mu[1])
        local src = SOURCE:sub(1, a - 1) .. mu[3] .. SOURCE:sub(b + 1)
        assert(load(src), "mutant does not compile: " .. mu[1])
        local f0, p0 = fail, pass
        quiet = true
        local ok = pcall(suite, src)
        quiet = false
        local hit = not ok or fail > f0
        fail, pass = f0, p0
        rawPrint((hit and "  CAUGHT  " or "  MISSED  ") .. mu[1])
        if hit then caught = caught + 1 end
    end
    if caught < #MUTANTS then fail = fail + (#MUTANTS - caught) end
end

rawPrint(("\n%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
