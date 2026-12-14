-- 離線測試：'67 GT500／'69 Mustang／'82 911 裝甲程式呼叫的 KI5:sendVehicleCommandWrapper（MSP_KI5ArmorCommandWrapper）。
-- 載入「未修改的」上游（本機 Steam 訂閱副本，照 scripts/ki5trim/prodmods.txt 取正式服會執行的那份）：damnlib 的
-- shared/DAMN_Shared、DAMN_Helpers、DAMN_Parts（建全域 KI5）、DAMN_Armor_Shared、client/DAMN_Armor_Client（setPartCondition 與送伺服器的 buffer），
-- 各車包的 client/*_armor.lua，同一組案例跑上游原樣與加補丁兩次（差分）。
-- 假引擎：車、零件、物品、玩家；ZombRand／ZombRandBetween 固定回下限加一。
-- 前提：正式服 MOD（不含本 MOD）只有 EXPECTED_CALLS 列出的呼叫，送的是 setPartCondition 與 condition，且沒有人定義它。
-- 上游改了就 FAIL，照 upstream.json 各車包的 recheck 重核（上游自己定義了就退場）。
--   lua scripts/test_ki5_armor_command_wrapper.lua             行為與邊界
--   lua scripts/test_ki5_armor_command_wrapper.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local WORKSHOP = "D:/SteamLibrary/steamapps/workshop/content/108600/"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/client/Patches/MSP_KI5ArmorCommandWrapper.lua"
local FN = "sendVehicleCommandWrapper"
local DAMN_FILES = { "shared/damn_shared.lua", "shared/damn_helpers.lua", "shared/damn_parts.lua", "shared/damn_armor_shared.lua",
    "client/damn_armor_client.lua" }
local ARMOR = { gt = "client/67gt500_armor.lua", mst = "client/69fordmustang_armor.lua", prs = "client/82porsche911_armor.lua" }
local EXPECTED_CALLS = { ["67gt500 " .. ARMOR.gt] = 2, ["69fordMustang " .. ARMOR.mst] = 2, ["82porsche911 " .. ARMOR.prs] = 2 }

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

local FILES = U.prodLuaFiles("scripts/ki5trim/prodmods.txt", WORKSHOP)
for rel, f in pairs(FILES) do if f.id == "MinidoracatServerPatchFor42" then FILES[rel] = nil end end
local SRC = {}
for _, rel in ipairs(DAMN_FILES) do SRC[rel] = U.readFile(FILES[rel].path) end
for _, rel in pairs(ARMOR) do SRC[rel] = U.readFile(FILES[rel].path) end

local function premise()
    local calls, bad = {}, {}
    for rel, f in pairs(FILES) do
        local lines = {}
        for l in (U.readFile(f.path) .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = l end
        for i, line in ipairs(lines) do
            local l = line:gsub("%-%-.*$", "")
            if l:find(FN, 1, true) then
                local key = f.id .. " " .. rel
                calls[key] = (calls[key] or 0) + 1
                local nextLine = lines[i + 1] or ""
                if not (l:match('^%s*KI5:' .. FN .. '%(player, %a+, "setPartCondition", {%s*$')
                    and (nextLine:match("^%s*condition = partCond%s*$") or nextLine:match("^%s*condition = cond%s*$"))) then
                    bad[#bad + 1] = key .. ":" .. i .. "  " .. line:gsub("^%s+", "")
                end
            end
        end
    end
    local a, b = {}, {}
    for k, n in pairs(calls) do a[#a + 1] = k .. "=" .. n end
    for k, n in pairs(EXPECTED_CALLS) do b[#b + 1] = k .. "=" .. n end
    table.sort(a)
    table.sort(b)
    check("前提：正式服呼叫 KI5:" .. FN .. " 的只有三車的 armor 檔各 2 處", table.concat(a, ", ") == table.concat(b, ", "))
    if table.concat(a, ", ") ~= table.concat(b, ", ") then rawPrint("        現在：" .. table.concat(a, ", ")) end
    check("前提：每處都是 (player, 零件, \"setPartCondition\", { condition = partCond 或 cond })，沒有人定義這個函式", #bad == 0)
    for _, l in ipairs(bad) do rawPrint("        " .. l) end
    check("前提：damnlib 建全域 KI5（shared/DAMN_Parts.lua）", SRC["shared/damn_parts.lua"]:find("\nKI5 = KI5 or {};", 1, true) ~= nil)
end

-- ===== 假引擎 =====
local printed, active, side
function print(...) printed[#printed + 1] = table.concat({ ... }, " ") end
local boot
Events = setmetatable({}, { __index = function(_, name)
    return { Add = function(fn) if name == "OnGameBoot" then boot[#boot + 1] = fn end end, Remove = function() end }
end })
function isClient() return side == "client" end
function isServer() return side == "server" end
function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
function require() return true end
function ZombRand(n) return n > 1 and 1 or 0 end
function ZombRandBetween(a, b) return b - a > 1 and a + 1 or a end

-- parts：{ [id] = { item＝裝著的物品, cond, save＝modData.saveCond } }；沒列的零件 getPartById 回 nil
local function newVehicle(parts)
    local v = { parts = {} }
    function v:getPartById(id) return self.parts[id] end
    for id, s in pairs(parts) do
        local part = { cond = s.cond or 100, modData = { saveCond = s.save },
            item = s.item and { getFullType = function() return s.item end } }
        function part:getId() return id end
        function part:getInventoryItem() return self.item end
        function part:getCondition() return self.cond end
        function part:setCondition(c) self.cond = c end
        function part:getModData() return self.modData end
        v.parts[id] = part
    end
    return v
end
local PLAYER = {}

local MUTATION
local function loadPatch()
    local source = U.readFile(PATCH)
    if MUTATION then
        local s, e = source:find(MUTATION[1], 1, true)
        assert(s, "突變找不到原文：" .. MUTATION[1])
        source = source:sub(1, s - 1) .. MUTATION[2] .. source:sub(e + 1)
    end
    assert(load(source, "@" .. PATCH))()
end

-- opts.patch 加補丁；opts.mods 啟用的 MOD；opts.side（預設 client）；opts.ki5＝"none" 沒有 KI5 表、"defined" 已有這個函式、
-- "late" 補丁之後才載入的 client 檔用 `or` 寫法定義、"noArmor" DAMN.Armor.setPartCondition 不在
local DEFINED = function() end
local function reset(opts)
    opts = opts or {}
    printed, boot = {}, {}
    active = opts.mods or { damnlib = true, ["67gt500"] = true, ["69fordMustang"] = true, ["82porsche911"] = true, MinidoracatServerPatchFor42 = true }
    side = opts.side or "client"
    DAMN, KI5, GT500, MST69, PRS82 = nil, nil, nil, nil, nil
    for _, rel in ipairs(DAMN_FILES) do assert(load(SRC[rel], "@" .. FILES[rel].path))() end
    for _, rel in pairs(ARMOR) do assert(load(SRC[rel], "@" .. FILES[rel].path))() end
    if opts.ki5 == "none" then KI5 = nil elseif opts.ki5 == "defined" then KI5[FN] = DEFINED end
    if opts.ki5 == "noArmor" then DAMN.Armor.setPartCondition = nil end
    boot = {} -- 只觸發補丁註冊的 OnGameBoot（上游 DAMN_Shared 的要用到 getDebug 等引擎函式）
    if opts.patch then loadPatch() end
    if opts.ki5 == "late" then KI5[FN] = KI5[FN] or DEFINED end
    for _, fn in ipairs(boot) do fn() end
end
local function both(fn, mods)
    local out = {}
    for _, mode in ipairs({ "raw", "patched" }) do
        reset({ patch = mode == "patched", mods = mods })
        out[mode] = fn()
    end
    return out
end

-- 拆掉引擎蓋、裝著強化前保險桿、引擎耐久低於存下的值；後保險桿不是原廠款、後車廂蓋也低於存下的值（同一拍後半段）
local function gtCar(front, hood)
    return newVehicle({
        DAMNBumperFront = { item = front or "Base.67gt500FrontBumper2", cond = 60 },
        DAMNBumperRear = { item = "Base.67gt500RearBumper2", cond = 50 },
        EngineDoor = { item = hood, cond = 40, save = 70 },
        Engine = { cond = 50, save = 80 },
        TrunkDoor = { item = "Base.67gt500TrunkDoor", cond = 70, save = 90 },
    })
end
local function mustang()
    return newVehicle({
        DAMNBumperFront = { item = "Base.69fordMustangFrontBumperA", cond = 60 },
        DAMNBumperRear = { item = "Base.69fordMustangRearBumperA", cond = 50 },
        EngineDoor = {}, Engine = { cond = 50, save = 80 },
        TrunkDoor = { item = "Base.69fordMustangTrunkDoor3", cond = 70, save = 90 },
    })
end
local function prsCar()
    return newVehicle({
        DAMNBumperFront = { item = "Base.82porsche911BumperFront2", cond = 60 },
        DAMNBumperRear = { item = "Base.82porsche911BumperRear2", cond = 50 },
        Engine = { cond = 50, save = 80 },
        TrunkDoor = { item = "Base.82porsche911TrunkDoor", cond = 70, save = 90 },
        Windshield = { item = "Base.Windshield", cond = 100 }, WindshieldRear = { item = "Base.WindshieldRear", cond = 100 },
        DAMNWindshieldArmor = {}, DAMNWindshieldRearArmor = {},
    })
end
local function tick(fn, v)
    local ok, err = pcall(fn, PLAYER, v)
    local buf = DAMN.Armor.partUpdateBuffer
    return { ok = ok, err = tostring(err), engine = v:getPartById("Engine"):getCondition(), bumper = v:getPartById("DAMNBumperFront"):getCondition(),
        trunk = v:getPartById("TrunkDoor"):getCondition(), hood = v:getPartById("EngineDoor") and v:getPartById("EngineDoor"):getCondition(),
        bufEngine = buf.Engine, bufBumper = buf.DAMNBumperFront }
end

local function suite()
    -- 各車包單獨啟用，避免別的車包先補上函式而漏測。
    for _, c in ipairs({
        { "67gt500", function() return GT500.activeArmor end, gtCar },
        { "69fordMustang", function() return MST69.activeArmor end, mustang },
        { "82porsche911", function() return PRS82.activeArmor end, prsCar },
    }) do
        local r = both(function() return tick(c[2](), c[3]()) end, { damnlib = true, [c[1]] = true })
        check(c[1] .. "：上游原樣丟「呼叫 nil」、引擎沒補回、同一拍後半段沒跑", not r.raw.ok and r.raw.err:find(FN, 1, true) ~= nil
            and r.raw.engine == 50 and r.raw.trunk == 70)
        check(c[1] .. "：補丁補回引擎到存下的值、保險桿扣耐久、兩者放進送伺服器的 buffer、後半段照跑", r.patched.ok and r.patched.engine == 80
            and r.patched.bumper < 60 and r.patched.bumper >= 56 and r.patched.bufEngine == 80 and r.patched.bufBumper == r.patched.bumper
            and r.patched.trunk == 90)
    end
    -- 2. 引擎蓋裝著、原廠保險桿：不經這個函式，原樣與補丁相同
    for _, c in ipairs({ { "引擎蓋裝著", "Base.67gt500FrontBumper2", "Base.67gt500EngineDoor" }, { "原廠保險桿", "Base.67gt500FrontBumper0", nil } }) do
        local r = both(function() return tick(GT500.activeArmor, gtCar(c[2], c[3])) end)
        check("GT500 " .. c[1] .. "：原樣與補丁結果相同、都不出錯", r.raw.ok and r.patched.ok and r.raw.engine == r.patched.engine
            and r.raw.bumper == r.patched.bumper and r.raw.hood == r.patched.hood and r.raw.trunk == r.patched.trunk)
    end
    -- 3. 其他指令、args 不是表：不做事、不出錯
    reset({ patch = true })
    local v = gtCar()
    local ok = pcall(KI5[FN], KI5, PLAYER, v:getPartById("Engine"), "somethingElse", { condition = 100 })
    local ok2 = pcall(KI5[FN], KI5, PLAYER, v:getPartById("Engine"), "setPartCondition", nil)
    check("其他指令、args 不是表：不做事、不出錯", ok and ok2 and v:getPartById("Engine"):getCondition() == 50
        and DAMN.Armor.partUpdateBuffer.Engine == nil)
    -- 4. 退場與軟依賴
    reset({ patch = true, side = "server" })
    check("伺服器：不定義", KI5[FN] == nil)
    reset({ patch = true, mods = { ["67gt500"] = true, ["69fordMustang"] = true, ["82porsche911"] = true } })
    check("damnlib 沒啟用：不註冊、不定義", #boot == 0 and KI5[FN] == nil)
    reset({ patch = true, mods = { damnlib = true } })
    check("三車都沒啟用：不定義", KI5[FN] == nil)
    reset({ patch = true, mods = { damnlib = true, ["82porsche911"] = true } })
    check("只有 911 啟用：定義", type(KI5[FN]) == "function")
    reset({ patch = true, mods = { ["\\damnlib"] = true, ["\\67gt500"] = true } })
    check("\\ 前綴寫法啟用：定義", type(KI5[FN]) == "function")
    reset({ patch = true, ki5 = "defined" })
    check("已經有人定義：不蓋掉", KI5[FN] == DEFINED and #printed == 0)
    reset({ patch = true, ki5 = "late" })
    check("補丁之後才載入的 client 檔定義：等 OnGameBoot 再看，不搶先定義", KI5[FN] == DEFINED and #printed == 0)
    reset({ patch = true, ki5 = "none" })
    check("沒有 KI5 表：不建表、不出錯", KI5 == nil and #printed == 0)
    reset({ patch = true, ki5 = "noArmor" })
    check("DAMN.Armor.setPartCondition 不在：不定義、印一行 NOT installed", KI5[FN] == nil and #printed == 1
        and printed[1]:find("armor command wrapper NOT installed", 1, true) ~= nil)
    reset({ patch = true, mods = { damnlib = true } })
    check("三車都沒啟用：不註冊 OnGameBoot", #boot == 0)
    reset({ patch = true })
    local first = KI5[FN]
    for _, fn in ipairs(boot) do fn() end
    check("OnGameBoot 再觸發一次：不換掉、不印 log", type(first) == "function" and KI5[FN] == first and #printed == 0)
end

rawPrint("== KI5 裝甲程式的 " .. FN .. "（67gt500 " .. FILES[ARMOR.gt].path:match("67gt500/([^/]+)/") .. "、82porsche911 "
    .. FILES[ARMOR.prs].path:match("82porsche911/([^/]+)/") .. "、69fordMustang " .. FILES[ARMOR.mst].path:match("69fordMustang/([^/]+)/") .. "）")
premise()
suite()

if arg and arg[1] == "--mutants" then
    local mutants = {
        { "忽略 condition", "args.condition)", "100)" },
        { "換錯零件", "DAMN.Armor:setPartCondition(part,", "DAMN.Armor:setPartCondition(player," },
        { "其他指令也轉送", 'if command == "setPartCondition" and ', "if " },
        { "args 不是表也呼叫", ' and type(args) == "table" then', " then" },
        { "蓋掉已存在的定義", " or KI5.sendVehicleCommandWrapper ~= nil", "" },
        { "自己建 KI5 表", 'if type(KI5) ~= "table" or', 'KI5 = KI5 or {} if' },
        { "載入時就定義", "Events.OnGameBoot.Add(function()", "pcall(function()" },
        { "不檢查 setPartCondition", 'and type(DAMN.Armor.setPartCondition) == "function"', "" },
        { "不檢查 damnlib", 'active("damnlib") and ', "" },
        { "不檢查車包啟用", '(active("67gt500") or active("69fordMustang") or active("82porsche911"))', "true" },
        { "漏掉野馬", ' or active("69fordMustang")', "" },
        { "只認 67gt500", ' or active("69fordMustang") or active("82porsche911")', "" },
        { "伺服器也定義", "if isServer() then return end", "" },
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
