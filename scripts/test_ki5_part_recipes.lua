-- 離線測試：MSP_KI5PartRecipes（shared 載入時把空殼配方就地 Load 成 KI5 零件的製作配方）。
-- 用真的資料表 MSP_KI5PartRecipesData.lua 與空殼檔 MSP_KI5PartRecipes.txt 建假 ScriptManager／CraftRecipe／CraftRecipeManager；
-- 假 CraftRecipe:Load 照 CraftRecipe.java:354-491（只設 body 寫到的鍵、Tags 追加）與 LoadIO :534-605（inputs／outputs 逐行追加）。
-- 上游 KI5 宣告 On Lockdown，測試不讀上游內容；資料表和上游的一致性（產物存在、上游沒配方、meta 在雜誌、範本逐字出自上游）
-- 由 scripts/ki5recipes/build.py --check 負責。
--   lua scripts/test_ki5_part_recipes.lua             行為與邊界
--   lua scripts/test_ki5_part_recipes.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local MEDIA = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/"
local MAIN = MEDIA .. "lua/shared/Patches/MSP_KI5PartRecipes.lua"
local HIDE = "RightClickOnly"

local function readFile(path)
    local fh = assert(io.open(path, "rb"))
    local text = fh:read("a")
    fh:close()
    return text
end

local DATA = assert(load(readFile(MEDIA .. "lua/shared/Patches/MSP_KI5PartRecipesData.lua")))()
local SHELL_TXT = readFile(MEDIA .. "scripts/recipes/MSP_KI5PartRecipes.txt"):gsub("/%*.-%*/", "")

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
local function short(full) return full:match("^[^.]+%.(.+)$") end
local function nameOf(part) return "MSPMake" .. short(part.item) end

-- 區塊內的值：逗號結尾的一行算一個（ScriptParser.readBlock）
local function values(block)
    local out = {}
    for v in block:gmatch("[^,]+") do
        v = trim(v)
        if v ~= "" then out[#out + 1] = v end
    end
    return out
end

-- 範本 body 裡的 inputs 行、Tags、具名材料
local function templateInfo(t)
    local inputs = values(assert(t.body:match("inputs%s*(%b{})"), "template without inputs"):sub(2, -2))
    local tags = {}
    for tg in assert(t.body:match("Tags%s*=%s*([^,\n]+)"), "template without Tags"):gmatch("[^;]+") do tags[#tags + 1] = trim(tg) end
    local named = {}
    for _, line in ipairs(inputs) do
        local list = line:match("^item%s+%d+%s+(%b[])")
        if list then for full in list:sub(2, -2):gmatch("[^;]+") do named[trim(full)] = true end end
    end
    return { inputs = inputs, tags = tags, named = named }
end

-- ===== 假引擎 =====
local function jlist(items)
    local l = { items = items or {} }
    function l:size() return #self.items end
    function l:clear() self.items = {} end
    function l:add(x) self.items[#self.items + 1] = x; return true end
    function l:contains(x)
        for _, v in ipairs(self.items) do if v == x then return true end end
        return false
    end
    return l
end

local world
local function newRecipe(full, tags, outputs)
    local r = { full = full, tags = jlist(tags), inputs = jlist(), outputs = outputs or {}, learn = false,
                loads = 0, scriptsLoaded = 0, fields = {} }
    function r:getModTags() return self.tags end
    function r:getInputs() return self.inputs end
    function r:getOutputCount() return #self.outputs end
    function r:getOutputs()
        local o = self.outputs
        return { clear = function() for i = #o, 1, -1 do o[i] = nil end end }
    end
    function r:OnScriptsLoaded(x)
        assert(x == nil, "OnScriptsLoaded expects nil")
        self.scriptsLoaded = self.scriptsLoaded + 1
    end
    function r:Load(name, text)
        self.loads = self.loads + 1
        local sabotage = world.sabotage[name]
        if sabotage == "error" then error("engine API changed") end
        local head, inner = text:match("^%s*craftRecipe%s+(%S+)%s*(%b{})%s*$")
        assert(head == name, "Load body header must name the recipe: " .. tostring(head))
        inner = inner:sub(2, -2):gsub("(%a+)%s*(%b{})", function(kind, block)
            local list = kind:lower() == "inputs" and self.inputs.items or kind:lower() == "outputs" and self.outputs
            assert(list, "unexpected block " .. kind)
            for _, v in ipairs(values(block:sub(2, -2))) do list[#list + 1] = v end
            return ""
        end)
        for _, entry in ipairs(values(inner)) do
            local k, v = entry:match("^([%w_]+)%s*=%s*(.-)$")
            assert(k, "bad entry: " .. entry)
            k = k:lower()
            if k == "tags" then
                for tg in v:gmatch("[^;]+") do self.tags:add(trim(tg)) end
            elseif k == "needtobelearn" then self.learn = v:lower() == "true"
            elseif k == "metarecipe" then self.meta = trim(v)
            else self.fields[k] = v end
        end
        if sabotage == "nooutput" then self.outputs = {} end
        if sabotage == "shortinput" then table.remove(self.inputs.items) end -- outputs 進去了、inputs 數不符
    end
    return r
end

local SHELLS, shellBodies = {}, {}
for name, block in SHELL_TXT:gmatch("craftRecipe%s+([%w_]+)%s*(%b{})") do
    SHELLS[#SHELLS + 1] = name
    shellBodies[name] = block:gsub("%s", "")
end

-- opts.mods：啟用的 mod id 表（預設資料表全部）；dropItems：不存在的物品；renamed：getItem 回別的全名；dropRecipes：不存在的 meta
local function buildWorld(opts)
    opts = opts or {}
    world = { recipes = {}, items = {}, inits = 0, sabotage = opts.sabotage or {}, mods = {} }
    if opts.mods then
        for _, id in ipairs(opts.mods) do world.mods[id] = true end
    else
        for _, p in ipairs(DATA.parts) do world.mods[p.mod] = true end
    end
    for _, name in ipairs(SHELLS) do world.recipes["Base." .. name] = newRecipe("Base." .. name, { HIDE }) end
    local function addItem(full)
        if not (opts.dropItems and opts.dropItems[full]) then world.items[full] = full end
    end
    for _, p in ipairs(DATA.parts) do
        addItem(p.item)
        if p.meta and not (opts.dropRecipes and opts.dropRecipes[p.meta]) then
            world.recipes["Base." .. p.meta] = world.recipes["Base." .. p.meta]
                or newRecipe("Base." .. p.meta, { "InHandCraft" }, { "item 1 Base.Upstream" })
        end
    end
    for _, t in pairs(DATA.templates) do for _, full in ipairs(t.need) do addItem(full) end end
    for full, other in pairs(opts.renamed or {}) do world.items[full] = other end
end

function getScriptManager()
    return {
        getCraftRecipe = function(_, full) return world.recipes[full] end,
        getItem = function(_, full)
            local fn = world.items[full]
            if fn == nil then return nil end
            return { getFullName = function() return fn end }
        end,
    }
end
function getActivatedMods()
    return { contains = function(_, id) return world.mods[id] == true end }
end
CraftRecipeManager = { Init = function() world.inits = world.inits + 1 end }
function require(name)
    assert(name == "Patches/MSP_KI5PartRecipesData", "unexpected require " .. name)
    return DATA
end

local printed = {}
local rawPrint = print
function print(...)
    local line = table.concat({ ... }, " ")
    if line:find("[KI5PartRecipes]", 1, true) then printed[#printed + 1] = line else rawPrint(line) end
end

local SOURCE = readFile(MAIN)
local function runMain(source)
    printed = {}
    assert(load(source, "@MSP_KI5PartRecipes.lua"))()
end

-- ===== 測試 =====
local pass, fail = 0, 0
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

local function linesWith(s)
    local n = 0
    for _, l in ipairs(printed) do if l:find(s, 1, true) then n = n + 1 end end
    return n
end

local function same(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do if a[i] ~= b[i] then return false end end
    return true
end

local INFO = {}
for key, t in pairs(DATA.templates) do INFO[key] = templateInfo(t) end

local function shellOf(part) return world.recipes["Base." .. nameOf(part)] end

-- 填好：產物、inputs 逐行、Tags（不含 RightClickOnly）、學習設定都照資料表，Load 與 OnScriptsLoaded 各一次
local function filledOk(part)
    local r, info = shellOf(part), INFO[part.template]
    return r.loads == 1 and r.scriptsLoaded == 1
        and same(r.outputs, { "item 1 " .. part.item })
        and same(r.inputs.items, info.inputs)
        and same(r.tags.items, info.tags)
        and r.learn == (part.meta ~= nil) and r.meta == part.meta
end
-- 空殼原樣：只有 RightClickOnly、沒有 inputs／outputs、學習沒設
local function shellOk(part)
    local r = shellOf(part)
    return same(r.tags.items, { HIDE }) and r.inputs:size() == 0 and #r.outputs == 0 and not r.learn and r.meta == nil
end
-- 填失敗後還原：做不出來、哪裡都看不到就好（只有 RightClickOnly、沒有 inputs、沒有 outputs）；
-- Load 已寫入的 NeedToBeLearn／MetaRecipe 沒有入口可用，不要求清掉
local function restoredOk(part)
    local r = shellOf(part)
    return same(r.tags.items, { HIDE }) and r.inputs:size() == 0 and #r.outputs == 0
end

local function countWhere(pred)
    local n = 0
    for _, p in ipairs(DATA.parts) do if pred(p) then n = n + 1 end end
    return n
end
local function allParts(pred)
    for _, p in ipairs(DATA.parts) do if not pred(p) then return false, nameOf(p) end end
    return true
end
local function upstreamUntouched()
    for full, r in pairs(world.recipes) do
        if not full:find("^Base%.MSPMake") and (r.loads > 0 or not same(r.tags.items, { "InHandCraft" })) then return false end
    end
    return true
end

-- 資料表本身：空殼、資料表、範本彼此對得上（runtime 的驗證靠 template.inputs 與 need）
local function checkData()
    local names, dup = {}, false
    for _, p in ipairs(DATA.parts) do
        local n = nameOf(p)
        if names[n] then dup = true end
        names[n] = true
        check("data " .. n .. ": template " .. tostring(p.template) .. " exists", DATA.templates[p.template] ~= nil)
    end
    check("data: recipe names unique", not dup)
    local shellSet, plain = {}, true
    for _, n in ipairs(SHELLS) do
        shellSet[n] = true
        if shellBodies[n] ~= "{Tags=" .. HIDE .. ",}" then plain = false end
    end
    local sameSet = #SHELLS == #DATA.parts
    for n in pairs(names) do if not shellSet[n] then sameSet = false end end
    check(("shells: %d shells match the %d data parts"):format(#SHELLS, #DATA.parts), sameSet)
    check("shells: every shell is only `Tags = RightClickOnly,`", plain)
    for key, t in pairs(DATA.templates) do
        local info = INFO[key]
        local needSet, ok = {}, true
        for _, full in ipairs(t.need) do needSet[full] = true; if not info.named[full] then ok = false end end
        for full in pairs(info.named) do if not needSet[full] then ok = false end end
        check("template " .. key .. ": need lists exactly the named inputs", ok)
        check("template " .. key .. ": inputs count matches the body", t.inputs == #info.inputs)
        local hidden = false
        for _, tg in ipairs(info.tags) do if tg == HIDE then hidden = true end end
        check("template " .. key .. ": body does not carry RightClickOnly", not hidden)
    end
end

local function run(source)
    local p1 = DATA.parts[1]
    local metaPart
    for _, p in ipairs(DATA.parts) do if p.meta and not metaPart then metaPart = p end end

    -- 1. 上游全在：每條填好、重建索引一次、只印一行總結、上游配方不動
    buildWorld()
    runMain(source)
    local ok, bad = allParts(filledOk)
    check("all upstream active: every shell filled as the template says" .. (ok and "" or " (first bad " .. tostring(bad) .. ")"), ok)
    check("all upstream active: CraftRecipeManager.Init once", world.inits == 1)
    check("all upstream active: one summary line, no skip line",
        #printed == 1 and linesWith("installed " .. #DATA.parts .. " part recipes") == 1)
    check("all upstream active: upstream recipes untouched", upstreamUntouched())

    -- 2. 重跑（debug 單檔重載）：已填的不再 Load，不重建、不印
    runMain(source)
    check("rerun: no second Load, no Init, no log", allParts(filledOk) and world.inits == 1 and #printed == 0)

    -- 3. 啟用清單寫成 \id（正式服 Mods= 的寫法）
    local slashed = {}
    for _, p in ipairs(DATA.parts) do slashed[#slashed + 1] = "\\" .. p.mod end
    buildWorld({ mods = slashed })
    runMain(source)
    check("mods listed as \\id: every shell filled", allParts(filledOk) and world.inits == 1)

    -- 4. 上游都沒啟用：零行為
    buildWorld({ mods = { "MinidoracatServerPatchFor42", "rSemiTruck" } })
    local globals = {}
    for k in pairs(_G) do globals[k] = true end
    runMain(source)
    local newGlobal = false
    for k in pairs(_G) do if not globals[k] then newGlobal = true end end
    local loads = 0
    for _, r in pairs(world.recipes) do loads = loads + r.loads end
    check("no upstream active: no Load, no Init, no log, no global", loads == 0 and world.inits == 0 and #printed == 0 and not newGlobal)
    check("no upstream active: every shell stays hidden", allParts(shellOk))

    -- 5. 部分啟用：只填啟用的 mod 那幾條
    buildWorld({ mods = { p1.mod } })
    runMain(source)
    local n1 = countWhere(function(p) return p.mod == p1.mod end)
    check("only " .. p1.mod .. " active: its parts filled, others stay shells",
        allParts(function(p) if p.mod == p1.mod then return filledOk(p) end return shellOk(p) end))
    check("only " .. p1.mod .. " active: Init once, summary counts " .. n1,
        world.inits == 1 and #printed == 1 and linesWith("installed " .. n1 .. " part recipes") == 1)

    -- 6. 產物不存在：那條維持空殼並印原因，其他照填
    buildWorld({ dropItems = { [p1.item] = true } })
    runMain(source)
    check("product missing: that shell stays hidden, others filled",
        allParts(function(p) if p == p1 then return shellOk(p) end return filledOk(p) end))
    check("product missing: one skip line names the item",
        linesWith("skip " .. nameOf(p1) .. ": item " .. p1.item) == 1 and linesWith(" skip ") == 1 and world.inits == 1)

    -- 7. 產物名被 module imports 退回查到別的 module：當成不存在
    buildWorld({ renamed = { [p1.item] = "OtherModule." .. short(p1.item) } })
    runMain(source)
    check("product resolves to another module: treated as missing", shellOk(p1) and linesWith("skip " .. nameOf(p1)) == 1)

    -- 8. 材料不存在：用到該範本的每條都不填
    local need1 = DATA.templates[p1.template].need[1]
    buildWorld({ dropItems = { [need1] = true } })
    runMain(source)
    local usesNeed = function(p)
        for _, full in ipairs(DATA.templates[p.template].need) do if full == need1 then return true end end
        return false
    end
    check("material " .. need1 .. " missing: every part using it stays hidden",
        allParts(function(p) if usesNeed(p) then return shellOk(p) end return filledOk(p) end))
    check("material missing: one skip line per affected part",
        linesWith(": material " .. need1) == countWhere(usesNeed) and linesWith(" skip ") == countWhere(usesNeed))

    -- 9. meta 配方不存在：要學的那幾條不填
    if metaPart then
        buildWorld({ dropRecipes = { [metaPart.meta] = true } })
        runMain(source)
        local usesMeta = function(p) return p.meta == metaPart.meta end
        check("meta " .. metaPart.meta .. " missing: parts learning it stay hidden",
            allParts(function(p) if usesMeta(p) then return shellOk(p) end return filledOk(p) end)
            and linesWith(": meta recipe " .. metaPart.meta) == countWhere(usesMeta))
    else
        check("data has at least one part with meta", false)
    end

    -- 10. 引擎沒吃進 outputs：還原成空殼（含已填的 inputs），印原因，不算安裝
    buildWorld({ sabotage = { [nameOf(p1)] = "nooutput" } })
    runMain(source)
    check("Load did not take: shell restored (tag back, inputs cleared)", restoredOk(p1))
    check("Load did not take: logged, not counted",
        linesWith("skip " .. nameOf(p1) .. ": load did not take") == 1
        and linesWith("installed " .. (#DATA.parts - 1) .. " part recipes") == 1)

    -- 11. Lua 端錯誤（API 改名）：接住、還原、其他照填
    buildWorld({ sabotage = { [nameOf(p1)] = "error" } })
    local okRun = pcall(runMain, source)
    check("Lua error in Load: caught", okRun)
    check("Lua error in Load: shell restored, others filled",
        okRun and allParts(function(p) if p == p1 then return restoredOk(p) end return filledOk(p) end))
    check("Lua error in Load: logged as load failed", okRun and linesWith("skip " .. nameOf(p1) .. ": load failed") == 1)

    -- 12. 啟用的上游條目全部失敗：不重建索引、不印總結
    local only = {}
    for _, p in ipairs(DATA.parts) do if p.mod == p1.mod then only[nameOf(p)] = "nooutput" end end
    buildWorld({ mods = { p1.mod }, sabotage = only })
    runMain(source)
    check("nothing installed: no Init, no summary", world.inits == 0 and linesWith("installed") == 0)

    -- 13. outputs 進去了、inputs 少一行：連 outputs 一起清掉（殘留的 output 進世界會被解析、登記研究，OutputMapper.java:84-95）
    buildWorld({ sabotage = { [nameOf(p1)] = "shortinput" } })
    runMain(source)
    check("inputs short: shell restored with outputs cleared", restoredOk(p1))
    check("inputs short: logged, not counted", linesWith("skip " .. nameOf(p1) .. ": load did not take") == 1
        and linesWith("installed " .. (#DATA.parts - 1) .. " part recipes") == 1)
end

checkData()
run(SOURCE)

if arg[1] == "--mutants" then
    local MUTANTS = {
        { "ignore activation", [[if active%(part%.mod%) then]], "if true then" },
        { "ignore \\id form", [[ or mods:contains%("\\" %.%. id%)]], "" },
        { "skip product check", [[if not hasItem%(part%.item%) then return "item " %.%. part%.item end]], "" },
        { "skip material check", [[if not hasItem%(full%) then return "material " %.%. full end]], "" },
        { "skip meta check", [[if part%.meta and not sm:getCraftRecipe%("Base%." %.%. part%.meta%) then return "meta recipe " %.%. part%.meta end]], "" },
        { "no full-name compare", [[return item ~= nil and item:getFullName%(%) == full]], "return item ~= nil" },
        { "no Init", [[    CraftRecipeManager%.Init%(%)]], "" },
        { "Init per recipe", [[if ok and filled then loaded = loaded %+ 1]], "if ok and filled then loaded = loaded + 1; CraftRecipeManager.Init()" },
        { "no idempotence guard", [[elseif recipe:getOutputCount%(%) == 0 then]], "else" },
        { "keep RightClickOnly when filling", [[recipe:getModTags%(%):clear%(%)]], "" },
        { "skip OnScriptsLoaded", [[    recipe:OnScriptsLoaded%(nil%)]], "" },
        { "no validation", [[return recipe:getOutputCount%(%) == 1 and recipe:getInputs%(%):size%(%) == template%.inputs]], "return true" },
        { "no restore on failure", [[pcall%(hide, recipe%)]], "" },
        { "restore keeps partial inputs", [[recipe:getInputs%(%):clear%(%)]], "" },
        { "restore keeps outputs", [[recipe:getOutputs%(%):clear%(%)]], "" },
        { "no pcall", [[pcall%(fill, recipe, name, part, template%)]], "true, fill(recipe, name, part, template)" },
        { "meta without NeedToBeLearn", [["NeedToBeLearn = True, MetaRecipe = "]], [["MetaRecipe = "]] },
        { "wrong output count", [[outputs { item 1 " %.%. part%.item]], [[outputs { item 2 " .. part.item]] },
        { "always summarize", [[if loaded > 0 then]], "if true then" },
    }
    local caught = 0
    for _, mu in ipairs(MUTANTS) do
        local src, n = SOURCE:gsub(mu[2], function() return mu[3] end)
        assert(n == 1, "mutant pattern not found: " .. mu[1])
        local before, beforePass = fail, pass
        quiet = true
        local ok = pcall(run, src)
        quiet = false
        local hit = (not ok) or fail > before
        fail, pass = before, beforePass
        rawPrint((hit and "  CAUGHT  " or "  MISSED  ") .. mu[1])
        if hit then caught = caught + 1 end
    end
    if caught < #MUTANTS then fail = fail + (#MUTANTS - caught) end
end

rawPrint(("\n%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
