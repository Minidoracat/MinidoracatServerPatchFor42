-- 離線測試：Lock-Mart M577 砲塔 slice 補丁（MSP_M577Turret）。載入「未修改的」上游（本機 Steam 訂閱副本）
--   damnlib <版本目錄>/media/lua/client/Hooks/DAMN_VehicleMenu.lua（conditionalSlices 與 showRadialMenu 掛點）
--   lockMartM577 <版本目錄>/media/lua/client/lockMartM577_client.lua（slice toggle_M577RemoteTurret）
-- 假引擎：playPartSound 的第二個參數照 Kahlua 型別檢查（LuaJavaInvoker.java:78-86，42.22.2）——不是 nil 也不是 IsoPlayer
-- 就在呼叫前丟「expected argument of type IsoPlayer, got Double」；nil 時 MP 客戶端在 Java 裡 NPE、被 MethodCaller 吞掉
-- （MethodCaller.java:34-44），這裡當成沒聲音照跑。ISVehicleMenu.onOpenDoor／onCloseDoor 只記下呼叫（原版是排開關門動作，
-- 由伺服器改門）。輪盤從 ISVehicleMenu.showRadialMenu 走，同引擎。
--   lua scripts/test_m577_turret.lua             行為與邊界
--   lua scripts/test_m577_turret.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local W = "D:/SteamLibrary/steamapps/workshop/content/108600/"
local DAMN_ROOT, M577_ROOT = W .. "3171167894/mods/damnlib/", W .. "3652371248/mods/lockMartM577/"
local DAMN_VER, M577_VER = U.pick(DAMN_ROOT), U.pick(M577_ROOT)
local MENU = DAMN_ROOT .. DAMN_VER .. "/media/lua/client/Hooks/DAMN_VehicleMenu.lua"
local CLIENT = M577_ROOT .. M577_VER .. "/media/lua/client/lockMartM577_client.lua"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/client/Patches/lockMartM577/MSP_M577Turret.lua"
local MENU_SRC, CLIENT_SRC = U.readFile(MENU), U.readFile(CLIENT)

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, active, queued, loaded, radial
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
function getText(key) return "text:" .. key end
function getTexture(path) return "tex:" .. path end
local uuid = 0
function getRandomUUID() uuid = uuid + 1 return "uuid-" .. uuid end
function getPlayerRadialMenu() return radial end

-- 引擎 require：同名只跑一次
function require(name)
    if loaded[name] then return true end
    loaded[name] = true
    if name == "Hooks/DAMN_VehicleMenu" then
        assert(load(MENU_SRC, "@" .. MENU))()
    elseif name == "Hooks/DAMN_EnterAnimations" then
        DAMN.EnterAnimations = { registerVehicleScript = function() end }
    elseif name ~= "Vehicles/ISUI/ISVehicleMenu" then
        error("沒預期的 require：" .. name)
    end
    return true
end

local function newPlayer()
    local p = { isPlayer = true }
    function p:getVehicle() return self.vehicle end
    function p:getPlayerNum() return 0 end
    return p
end
-- opts.script 預設 Base.lockMartM577；opts.part=false 沒有這個零件；opts.installed=false 零件沒裝；opts.open 門開著
local function newVehicle(opts)
    opts = opts or {}
    local v = { anims = {}, sounds = {} }
    local door = { open = opts.open == true }
    function door:isOpen() return self.open end
    function door:setOpen(b) self.open = b end
    local part = { door = door, installed = opts.installed ~= false }
    function part:getDoor() return self.door end
    function part:getVehicle() return v end
    function part:getId() return "M577RemoteTurret" end
    v.part, v.door = part, door
    function v:getPartById(id) if id == "M577RemoteTurret" and opts.part ~= false then return part end end
    function v:getScript() return { getFullName = function() return opts.script or "Base.lockMartM577" end } end
    function v:getSeat() return 0 end
    function v:playPartAnim(_, anim) self.anims[#self.anims + 1] = anim end
    function v:playPartSound(_, who, anim)
        if who ~= nil and not (type(who) == "table" and who.isPlayer) then
            error("expected argument of type IsoPlayer, got " .. (type(who) == "number" and "Double" or type(who)))
        end
        if who then self.sounds[#self.sounds + 1] = anim end
    end
    return v
end

-- 開車內輪盤（玩家坐在 vehicle 上），回傳加進來的 slice
local function openMenu(vehicle, playerObj)
    radial = { slices = {} }
    function radial:addSlice(text, texture, fn, ...)
        self.slices[#self.slices + 1] = { text = text, texture = texture, fn = fn, args = table.pack(...) }
    end
    playerObj.vehicle = vehicle
    ISVehicleMenu.showRadialMenu(playerObj)
    return radial.slices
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

-- opts.mods 啟用的 mod id；opts.order "before"／"after"／nil（不載補丁）；opts.m577=false 不載 lockMartM577 的檔；
-- opts.noMenu 不載 DAMN_VehicleMenu；opts.noPlayer 全域 player 是 nil（預設是原版設的數字 0）
local function reset(opts)
    opts = opts or {}
    handlers, printed, queued, loaded = {}, {}, {}, {}
    active = {}
    for _, id in ipairs(opts.mods or { "damnlib", "lockMartM577" }) do active[id] = true end
    MSP_M577Turret = nil
    if opts.noPlayer then player = nil else player = 0 end
    DAMN = { Parts = { partIsInstalled = function(_, part) return part.installed end }, eachPart = function() end }
    ISVehicleMenu = {
        showRadialMenu = function() end,
        onOpenDoor = function(p, part) queued[#queued + 1] = { "open", p, part } end,
        onCloseDoor = function(p, part) queued[#queued + 1] = { "close", p, part } end,
    }
    if opts.order == "before" then loadPatch() end
    if not opts.noMenu then require("Hooks/DAMN_VehicleMenu") end
    if opts.m577 ~= false and not opts.noMenu then assert(load(CLIENT_SRC, "@" .. CLIENT))() end
    if opts.order == "after" then loadPatch() end
    fire("OnGameBoot")
end

local ON_TOP, ON_BACK = "text:IGUI_TRANSLATION_FOR_TURRET_ON_TOP", "text:IGUI_TRANSLATION_FOR_TURRET_ON_BACK"
local TEXTURE = "tex:media/textures/Slice_M577_turret.png"

local function suite()
    -- ===== 前提：上游原樣 =====
    check("前提：上游 slice 仍用 id toggle_M577RemoteTurret 註冊", CLIENT_SRC:find('end, "toggle_M577RemoteTurret");', 1, true) ~= nil)
    check("前提：上游 slice 的 callback 仍讀全域 player",
        CLIENT_SRC:find('vehicle:playPartSound(part, player, "Open");', 1, true) ~= nil
        and CLIENT_SRC:find('vehicle:playPartSound(part, player, "Close");', 1, true) ~= nil)
    check("前提：damnlib 仍把 handler 存進 conditionalSlices[identifier]",
        MENU_SRC:find('DAMN.VehicleMenu["conditionalSlices"][identifier or getRandomUUID()] = handler;', 1, true) ~= nil)

    reset()
    local p, v = newPlayer(), newVehicle()
    local s = openMenu(v, p)
    check("前提：上游門關著加一個「升起」slice", #s == 1 and s[1].text == ON_TOP and s[1].texture == TEXTURE and s[1].args.n == 0)
    local ok, err = pcall(s[1].fn)
    check("前提：全域 player 是數字時上游 callback 丟 IsoPlayer 型別錯、砲塔沒升起",
        not ok and tostring(err):find("expected argument of type IsoPlayer, got Double", 1, true) ~= nil
        and v.door.open == false and v.anims[1] == "Open")
    reset({ noPlayer = true })
    p, v = newPlayer(), newVehicle()
    s = openMenu(v, p)
    s[1].fn()
    check("前提：全域 player 是 nil 時上游只在本機升起、沒聲音、沒排原版動作", v.door.open == true and #v.sounds == 0 and #queued == 0)
    reset()
    p, v = newPlayer(), newVehicle({ open = true })
    s = openMenu(v, p)
    check("前提：上游門開著加一個「收回」slice", #s == 1 and s[1].text == ON_BACK and s[1].texture == TEXTURE)

    -- ===== 補丁，兩種載入順序 =====
    for _, order in ipairs({ "before", "after" }) do
        local tag = "（補丁" .. (order == "before" and "先" or "後") .. "載）"
        reset({ order = order })
        local slices = DAMN.VehicleMenu.conditionalSlices
        check("裝上、印一行 installed" .. tag, printedMatching("[MinidoracatServerPatchFor42][lockMartM577] turret slice fix installed") == 1
            and #printed == 1 and MSP_M577Turret ~= nil and slices.toggle_M577RemoteTurret == MSP_M577Turret.wrapper
            and type(MSP_M577Turret.original) == "function" and MSP_M577Turret.original ~= MSP_M577Turret.wrapper)

        p, v = newPlayer(), newVehicle()
        s = openMenu(v, p)
        check("門關著：slice 文字、圖示同上游，動作是原版 onOpenDoor(playerObj, part)" .. tag,
            #s == 1 and s[1].text == ON_TOP and s[1].texture == TEXTURE and s[1].fn == ISVehicleMenu.onOpenDoor
            and s[1].args.n == 2 and s[1].args[1] == p and s[1].args[2] == v.part)
        ok = pcall(s[1].fn, table.unpack(s[1].args, 1, s[1].args.n))
        check("全域 player 是數字也不出錯：排一個原版開門動作，本機不自己改門、不動全域 player" .. tag,
            ok and #queued == 1 and queued[1][1] == "open" and queued[1][2] == p and queued[1][3] == v.part
            and v.door.open == false and #v.anims == 0 and player == 0)

        v.door.open = true
        s = openMenu(v, p)
        check("門開著：slice 是「收回」，動作是原版 onCloseDoor(playerObj, part)" .. tag,
            #s == 1 and s[1].text == ON_BACK and s[1].texture == TEXTURE and s[1].fn == ISVehicleMenu.onCloseDoor
            and s[1].args[1] == p and s[1].args[2] == v.part)

        local replaced = function() end
        ISVehicleMenu.onCloseDoor = replaced
        s = openMenu(v, p)
        check("開輪盤當下才取 ISVehicleMenu 的函式（別的 MOD 之後換掉也跟著用）" .. tag, #s == 1 and s[1].fn == replaced)

        check("別台車不加 slice" .. tag, #openMenu(newVehicle({ script = "Base.CarNormal" }), p) == 0)
        check("沒有砲塔零件不加 slice" .. tag, #openMenu(newVehicle({ part = false }), p) == 0)
        check("砲塔沒裝不加 slice" .. tag, #openMenu(newVehicle({ installed = false }), p) == 0)

        local other = 0
        DAMN.VehicleMenu:registerConditionalSlice(function() other = other + 1 end, "other")
        openMenu(newVehicle(), p)
        check("其他 conditional slice 照跑" .. tag, other == 1)

        local wrapper, original = MSP_M577Turret.wrapper, MSP_M577Turret.original
        fire("OnGameBoot")
        loadPatch()
        fire("OnGameBoot")
        check("再觸發、再載入不重包" .. tag, slices.toggle_M577RemoteTurret == wrapper and MSP_M577Turret.original == original
            and printedMatching("turret slice fix installed") == 1)
        s = openMenu(newVehicle(), p)
        check("再觸發後 slice 動作不變" .. tag, #s == 1 and s[1].fn == ISVehicleMenu.onOpenDoor)
    end

    -- ===== 啟用條件 =====
    reset({ order = "after", mods = { "\\damnlib", "\\lockMartM577" } })
    check("\\ 前綴的 mod id 也裝", printedMatching("turret slice fix installed") == 1 and MSP_M577Turret ~= nil)
    for _, case in ipairs({
        { "只有 damnlib：零行為", { "damnlib" } },
        { "只有 lockMartM577：零行為", { "lockMartM577" } },
        { "兩個都沒有：零行為", {} },
    }) do
        reset({ order = "after", mods = case[2] })
        local slices = DAMN.VehicleMenu.conditionalSlices
        check(case[1], count("OnGameBoot") == 0 and #printed == 0 and MSP_M577Turret == nil
            and slices.toggle_M577RemoteTurret ~= nil)
    end
    local MISSING = "[MinidoracatServerPatchFor42][lockMartM577] turret slice fix NOT installed: toggle_M577RemoteTurret missing; re-check upstream.json recheck notes"
    reset({ order = "after", m577 = false })
    check("找不到 slice：印 NOT installed、不裝", printedMatching(MISSING) == 1 and #printed == 1 and MSP_M577Turret == nil)
    ok = pcall(reset, { order = "after", noMenu = true })
    check("damnlib 沒有 DAMN.VehicleMenu：不出錯、印 NOT installed", ok and printedMatching(MISSING) == 1 and MSP_M577Turret == nil)
end

rawPrint("== Lock-Mart M577 砲塔 slice 補丁（damnlib " .. DAMN_VER .. "、lockMartM577 " .. M577_VER .. "）")
suite()

if arg and arg[1] == "--mutants" then
    -- { 名稱, { 原文, 換成 }, ... }：一個突變可改好幾處
    local mutants = {
        { "開關反了", { "isOpen() and ISVehicleMenu.onCloseDoor or ISVehicleMenu.onOpenDoor", "isOpen() and ISVehicleMenu.onOpenDoor or ISVehicleMenu.onCloseDoor" } },
        { "沒轉發文字", { "radialMenu:addSlice(text, texture, toggle,", "radialMenu:addSlice(nil, texture, toggle," } },
        { "沒轉發圖示", { "radialMenu:addSlice(text, texture, toggle,", "radialMenu:addSlice(text, nil, toggle," } },
        { "part 傳成 vehicle", { "toggle, playerObj, part)", "toggle, playerObj, vehicle)" } },
        { "玩家用全域 player", { "toggle, playerObj, part)", "toggle, player, part)" } },
        { "不擋重包", { "    if MSP_M577Turret and original == MSP_M577Turret.wrapper then return end\n", "" } },
        { "不檢查 mod", { 'if not (active("damnlib") and active("lockMartM577")) then return end', "" } },
        { "不檢查 lockMartM577", { 'active("damnlib") and active("lockMartM577")', 'active("damnlib")' } },
        { "不認 \\ 前綴", { ' or mods:contains("\\\\" .. id)', "" } },
        { "載入時就裝", { "Events.OnGameBoot.Add(install)", "install()" } },
        { "不檢查形狀", { 'if type(original) ~= "function" then', "if false then" } },
        { "沒換上包裝", { "    slices[SLICE] = wrapper\n", "" } },
        { "安裝時就取收回函式", { "    local function wrapper(", "    local onClose = ISVehicleMenu.onCloseDoor\n    local function wrapper(" },
            { "isOpen() and ISVehicleMenu.onCloseDoor", "isOpen() and onClose" } },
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
