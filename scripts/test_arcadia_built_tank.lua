-- 離線測試：MSP_ArcadiaBuiltTank（自建的大型丙烷儲罐不當地圖補充站）。載入「未修改的」上游檔（本機 Steam 訂閱副本）；
-- 地圖儲罐與上游原樣逐格比對。儲罐的圖塊排列直接讀 Machinery 的腳本檔，上游改排列時這裡會紅。
--   lua scripts/test_arcadia_built_tank.lua             行為、安裝、隨機差分
--   lua scripts/test_arcadia_built_tank.lua --mutants   另植入錯誤，確認上面的檢查抓得到
-- 引擎模擬：地圖物件＝IsoObject、照配方蓋的＝IsoThumpable＋isDismantable、管理員筆刷放的＝IsoThumpable 但不可拆；
-- 載入一格先跑 MapObjects 的圖塊分派再觸發 LoadGridsquare（IsoChunk.java doLoadGridsquare）。

local WS = "D:/SteamLibrary/steamapps/workshop/content/108600/"
local U = dofile("scripts/lib_upstream_version.lua")
local ARCADIA = WS .. "3786849936/mods/ArcadiaRefillablePropaneTanks_B42/"
ARCADIA = ARCADIA .. U.pick(ARCADIA) .. "/media/lua/"
local TANK_SCRIPT = WS .. "3780027195/mods/Machinery/"
TANK_SCRIPT = TANK_SCRIPT .. U.pick(TANK_SCRIPT) .. "/media/scripts/entities/machinery_propane_storage.txt"
local LUA = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/"
local PATCH = LUA .. "shared/Patches/ArcadiaRefillablePropaneTanks_B42/MSP_ArcadiaBuiltTank.lua"
local MOD = "ArcadiaRefillablePropaneTanks_B42"
local CAP = 1000

local function readFile(path)
    local fh = io.open(path, "r")
    if not fh then error("找不到檔案（上游需本機已訂閱）：" .. path) end
    local text = fh:read("a")
    fh:close()
    return text
end

local rawPrint, printed = print, {}
local pass, failures = 0, {}
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else failures[#failures + 1] = name end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end
function print(...) printed[#printed + 1] = table.concat({ ... }, " ") end
local function printedWith(text)
    local n = 0
    for _, line in ipairs(printed) do if line:find(text, 1, true) then n = n + 1 end end
    return n
end

-- ===== 儲罐排列（Machinery 腳本）=====
local FACES = {}
for face, body in readFile(TANK_SCRIPT):gmatch("face (%u)%s*(%b{})") do
    local tiles, y = {}, 0
    for row in body:gmatch("row = ([^,\n]+)") do
        local x = 0
        for name in row:gmatch("%S+") do
            tiles[#tiles + 1] = { name = name, x = x, y = y }
            x = x + 1
        end
        y = y + 1
    end
    FACES[face] = tiles
end
-- 哪些圖塊歸哪一份存量（上游 1.9.9 認的 12 張）；其餘 20 張上游不認
local HALVES = {
    W = { industry_02_64 = { 64, 65, 68, 69 }, industry_02_66 = { 66, 67, 70, 71 } },
    E = { industry_02_281 = { 280, 281, 282, 283 } },
}
local ANCHOR_OF = {}
for _, halves in pairs(HALVES) do
    for anchor, list in pairs(halves) do
        for _, n in ipairs(list) do ANCHOR_OF["industry_02_" .. n] = anchor end
    end
end

-- ===== 假引擎 =====
local activeMods, client, server, spriteCallbacks, priorities, squares, extraLookups, rng, replies, menuShown

local function newEvent()
    local list = {}
    return { list = list, Add = function(fn) list[#list + 1] = fn end, Remove = function(fn)
        for i, f in ipairs(list) do if f == fn then table.remove(list, i); return end end
    end }
end
local function trigger(event, ...) for _, fn in ipairs({ table.unpack(event.list) }) do fn(...) end end
local function javaList(items)
    return { size = function() return #items end, get = function(_, i) return items[i + 1] end, isEmpty = function() return #items == 0 end }
end

function isClient() return client end
function isServer() return server end
function getActivatedMods()
    local ids = {}
    for id in pairs(activeMods) do ids[#ids + 1] = id end
    local list = javaList(ids)
    list.contains = function(_, id) return activeMods[id] == true end
    return list
end
function instanceof(object, class)
    if class == "IsoThumpable" then extraLookups = extraLookups + 1 end
    return type(object) == "table" and object.class == class
end
function ZombRand(n) rng = (rng * 1103515245 + 12345) % 2147483648; return rng % n end
function getText(key) return key end
function sendItemStats() end
function sendServerCommand(_, _, command, args) replies[#replies + 1] = command .. ":" .. tostring(args.key) end
function getCell()
    return { getGridSquare = function(_, x, y, z)
        extraLookups = extraLookups + 1
        return squares[x .. "," .. y .. "," .. z]
    end }
end
MapObjects = { OnLoadWithSprite = function(names, fn, priority) -- 圖塊名收單一字串或一張表
    for _, name in ipairs(type(names) == "string" and { names } or names) do
        spriteCallbacks[name] = spriteCallbacks[name] or {}
        table.insert(spriteCallbacks[name], fn)
        priorities[name] = priority
    end
end }
ISWorldObjectContextMenu = { setTest = function() menuShown = true; return true end }
ISBaseTimedAction = { derive = function(self) local t = setmetatable({}, { __index = self }); t.__index = t; return t end,
    new = function(self, character) return setmetatable({ character = character }, self) end }
luautils = {}

local function squareAt(x, y, z)
    local key = x .. "," .. y .. "," .. z
    local square = squares[key]
    if not square then
        square = { x = x, y = y, z = z, objects = {} }
        function square:getX() return self.x end
        function square:getY() return self.y end
        function square:getZ() return self.z end
        function square:getObjects() return javaList(self.objects) end
        function square:getVehicleContainer() return nil end
        function square:getCell() return getCell() end
        squares[key] = square
    end
    return square
end
-- kind：map／built／brush
local function place(kind, name, x, y, z, amount)
    local square = squareAt(x, y, z or 0)
    local object = { class = kind == "map" and "IsoObject" or "IsoThumpable", kind = kind, name = name, square = square,
        modData = amount ~= nil and { ArcadiaRefillablePropaneAmount = amount } or nil, sent = 0 }
    function object:getSprite() return self.name and { getName = function() return self.name end } or nil end
    function object:getSquare() return self.square end
    function object:isDismantable() return self.kind == "built" end
    function object:hasModData() return self.modData ~= nil and next(self.modData) ~= nil end
    function object:getModData() self.modData = self.modData or {}; return self.modData end
    function object:transmitModData() self.sent = self.sent + 1 end
    function object:getObjectIndex() return self.gone and -1 or 0 end
    square.objects[#square.objects + 1] = object
    return object
end
-- amounts：{ [錨點圖塊] = 存量 }。回 { [圖塊] = 物件 }
local function tank(kind, face, x, y, amounts, z)
    local parts = {}
    for _, t in ipairs(FACES[face]) do parts[t.name] = place(kind, t.name, x + t.x, y + t.y, z, amounts and amounts[t.name]) end
    return parts
end
local function newItem(id, fraction)
    return { class = "DrainableComboItem", id = id, fraction = fraction, getID = function(self) return self.id end,
        getFullType = function() return "Base.PropaneTank" end, getDisplayName = function() return "tank" end,
        getCurrentUsesFloat = function(self) return self.fraction end, setUsedDelta = function(self, v) self.fraction = v end,
        updateWeight = function() end, syncItemFields = function() end }
end
local function newPlayer(x, y, items)
    local inventory = { getItemWithIDRecursiv = function(_, id) for _, i in ipairs(items) do if i.id == id then return i end end end,
        containsRecursive = function(_, item) for _, i in ipairs(items) do if i == item then return true end end return false end }
    return { getInventory = function() return inventory end, getX = function() return x + 0.5 end, getY = function() return y + 0.5 end,
        getZ = function() return 0 end, getOnlineID = function() return 1 end, getPlayerNum = function() return 0 end,
        isLocalPlayer = function() return false end, getVehicle = function() return nil end }
end
local PLAYER

local mutate
local function loadPatch(path)
    local source = readFile(path)
    if path == PATCH and mutate then
        local s, e = source:find(mutate.from, 1, true)
        if not s then error("突變片段不在原始碼中：" .. mutate.name) end
        source = source:sub(1, s - 1) .. mutate.to .. source:sub(e + 1)
    end
    return assert(load(source, "@" .. path))()
end

-- 補丁自己的 pcall 接到錯誤時，遊戲仍會印堆疊、錯誤計數加一，所以這裡要數
local realPcall, caughtErrors = pcall, 0
function pcall(...)
    local r = table.pack(realPcall(...))
    if not r[1] then caughtErrors = caughtErrors + 1 end
    return table.unpack(r, 1, r.n)
end

-- opts：patch（預設裝）、scan（拿掉 MapObjects，上游退回逐格掃描）、mods（額外啟用的 MOD）、mode（server／client／sp）、before（裝補丁前改上游）、
-- absent（上游沒啟用）、ids（MOD 清單怎麼寫 ID：預設裸的與帶反斜線的都有）
local function boot(opts)
    opts = opts or {}
    local mode = opts.mode or "server"
    client, server = mode == "client", mode == "server"
    activeMods, spriteCallbacks, priorities, squares, printed, replies, extraLookups, rng = {}, {}, {}, {}, {}, {}, 0, 12345
    caughtErrors = 0
    PLAYER = newPlayer(0, 0, {}) -- 沒有玩家時上游的選單直接 return，「沒有選單」的檢查會白過
    for _, prefix in ipairs(opts.ids or { "", "\\" }) do
        for _, id in ipairs(opts.mods or {}) do activeMods[prefix .. id] = true end
        if not opts.absent then activeMods[prefix .. MOD] = true end
    end
    Events = setmetatable({}, { __index = function(t, k) local e = newEvent(); rawset(t, k, e); return e end })
    ArcadiaRefillablePropane, ArcadiaRefillablePropaneServer, ArcadiaRefillablePropaneClient, MSP_ArcadiaBuiltTank = nil, nil, nil, nil
    SandboxVars = { ArcadiaRefillablePropaneTanks = { Capacity = CAP } }
    function require() return ArcadiaRefillablePropane end
    local function loadServer()
        local M = MapObjects
        if opts.scan then MapObjects = nil end
        dofile(ARCADIA .. "server/ArcadiaRefillablePropane_Server.lua")
        MapObjects = M
    end
    if not opts.absent then
        dofile(ARCADIA .. "shared/ArcadiaRefillablePropane_Shared.lua")
        dofile(ARCADIA .. "shared/TimedActions/ISArcadiaRefillPropaneAction.lua")
        dofile(ARCADIA .. "client/ArcadiaRefillablePropane_Client.lua")
        if mode == "server" then loadServer() end
    end
    if opts.patch ~= false then loadPatch(PATCH) end
    trigger(Events.OnGameBoot)
    if not opts.absent and mode ~= "server" then loadServer() end -- 單機與客戶端：server/ 在 OnGameBoot 之後才載入
    if opts.before then opts.before(ArcadiaRefillablePropane, ArcadiaRefillablePropaneServer) end
    trigger(Events.OnInitGlobalModData, false)
end
-- 重新載入所有格子
local function loadAll()
    local keys = {}
    for key in pairs(squares) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do
        for _, object in ipairs(squares[key].objects) do
            for _, fn in ipairs(spriteCallbacks[object.name] or {}) do fn(object) end
        end
        trigger(Events.LoadGridsquare, squares[key])
    end
end
local function amountOf(object) return object.modData and object.modData.ArcadiaRefillablePropaneAmount end
-- 儲罐上所有存量紀錄，例「industry_02_64=1000 …」；任何上游欄位都算
local function records(parts)
    local out = {}
    for name, object in pairs(parts) do
        for key, value in pairs(object.modData or {}) do
            if key:find("ArcadiaRefillablePropane", 1, true) == 1 then out[#out + 1] = name .. "." .. key:sub(25) .. "=" .. tostring(value) end
        end
    end
    table.sort(out)
    return table.concat(out, " ")
end
local function count(parts)
    local n = 0
    for _, object in pairs(parts) do if amountOf(object) ~= nil then n = n + 1 end end
    return n
end
-- 右鍵：上游真正的選單回呼（test=true 有選項時呼叫 setTest）
local function menu(object)
    menuShown = false
    ArcadiaRefillablePropaneClient.onFillWorldObjectContextMenu(0, {}, { object }, true)
    return menuShown
end
local function valid(object, item, direction)
    PLAYER = newPlayer(object.square.x, object.square.y, { item })
    return ISArcadiaRefillPropaneAction.isValid(setmetatable({ character = PLAYER, object = object, itemId = item.id, direction = direction },
        { __index = ISArcadiaRefillPropaneAction }))
end
function getSpecificPlayer() return PLAYER end
-- 站在那一格上灌（depot_to_item）或存（item_to_depot）；回 { ok, 桶裡比例 }
local function use(object, fraction, direction)
    local item = newItem(7, fraction)
    PLAYER = newPlayer(object.square.x, object.square.y, { item })
    local S = ArcadiaRefillablePropaneServer
    local ok = (direction == "item_to_depot" and S.completeItemToDepot or S.completeTimedAction)(PLAYER, object, 7)
    return ok, item.fraction
end

local TRUCKS = { "B42FRUsedCarsAnimAlpha", "RVs_HeavyDuty_Trailers" }
local LOADERS = {
    { "圖塊分派", {} }, { "退回逐格掃描", { scan = true } },
    { "丙烷車 " .. TRUCKS[1], { mods = { TRUCKS[1] } } }, { "丙烷車 " .. TRUCKS[2], { mods = { TRUCKS[2] } } },
    { "單機", { mode = "sp" } },
}
local function suite()
    -- 1. 前提
    local names, total = {}, 0
    for _, face in ipairs({ "W", "E", "N", "S" }) do
        for _, t in ipairs(FACES[face] or {}) do names[t.name] = true; total = total + 1 end
    end
    boot({ patch = false })
    local known = 0
    for name in pairs(names) do if ArcadiaRefillablePropane.SPRITES[name] then known = known + 1 end end
    local same = true
    for name, anchor in pairs(ANCHOR_OF) do
        if (ArcadiaRefillablePropane.SHARED_TANK_ANCHORS[name] or name) ~= anchor then same = false end
    end
    check("前提：Machinery 四個朝向共 32 張圖，上游認其中 12 張、錨點分組相同", total == 32 and known == 12 and same)
    -- 同圖塊同優先度時後登記的蓋掉先登記的（MapObjects.java:148-151）；test_machinery_command_guard.lua 用這個數字確認 Machinery 不會撞到
    check("前提：上游載入登記的優先度仍是 27893", priorities.industry_02_64 == 27893 and priorities.industry_02_66 == 27893
        and priorities.industry_02_281 == 27893)

    -- 2. 載入
    for _, l in ipairs(LOADERS) do
        boot(l[2])
        -- 真的走到要驗的那條路：圖塊登記或整格掃描；丙烷車 MOD 啟用時另外逐格找車
        local loader = (next(spriteCallbacks) == nil) == (l[2].scan == true)
            and #Events.LoadGridsquare.list == ((l[2].scan or l[2].mods) and 1 or 0)
        local W, E, N, S = tank("built", "W", 0, 0), tank("built", "E", 20, 0), tank("built", "N", 40, 0), tank("built", "S", 60, 0)
        local M, B = tank("map", "W", 80, 0), tank("brush", "E", 100, 0)
        loadAll()
        local sent = 0
        for _, parts in ipairs({ W, E, N, S }) do for _, o in pairs(parts) do sent = sent + o.sent end end
        check(l[1] .. "：載入後自建的四個朝向都沒有紀錄、沒有同步；地圖與筆刷放的照舊", records(W) .. records(E) .. records(N) .. records(S) == ""
            and loader and sent == 0 and count(M) == 2 and amountOf(M.industry_02_64) == CAP and amountOf(B.industry_02_281) == CAP)
    end

    -- 3. 不經載入，直接用
    for _, face in ipairs({ "W", "E", "N", "S" }) do
        local after = {}
        for _, t in ipairs(FACES[face]) do
            boot()
            local parts = tank("built", face, 0, 0)
            local ok, fraction = use(parts[t.name], 0)
            local ok2, fraction2 = use(parts[t.name], 1, "item_to_depot")
            local item = newItem(7, 0)
            if ok or fraction ~= 0 or ok2 or fraction2 ~= 1 or records(parts) ~= "" or #replies ~= 2
                or replies[1] ~= "error:UI_RPT_NotReady" or menu(parts[t.name]) or valid(parts[t.name], item)
                or valid(parts[t.name], newItem(7, 0.5), "item_to_depot") then
                after[#after + 1] = t.name
            end
            -- 丙烷車與儲罐互灌的兩個入口；車子那一側不是這裡要驗的，用假的
            local D, S = ArcadiaRefillablePropane, ArcadiaRefillablePropaneServer
            D.getFilibusterPropanePart = function() return {} end
            replies = {}
            if S.completeDepotToVehicle(PLAYER, parts[t.name], {}, "x") or S.completeVehicleToDepot(PLAYER, parts[t.name], {}, "x")
                or table.concat(replies, " ") ~= "error:UI_RPT_NotReady error:UI_RPT_NotReady" or records(parts) ~= "" then
                after[#after + 1] = t.name .. "（丙烷車）"
            end
        end
        check("自建朝" .. face .. "：8 格都不當補充站（沒有選單、灌與存與丙烷車互灌都不成立、不留紀錄）" .. table.concat(after, " "), #after == 0)
    end

    -- 4. 已有紀錄
    boot()
    local W = tank("built", "W", 0, 0, { industry_02_64 = 900, industry_02_66 = 350 })
    local E = tank("built", "E", 20, 0, { industry_02_281 = 0 })
    loadAll()
    check("已有紀錄：載入後數字不變", amountOf(W.industry_02_64) == 900 and amountOf(W.industry_02_66) == 350 and amountOf(E.industry_02_281) == 0)
    local bad = {}
    for _, parts in ipairs({ W, E }) do
        for name, anchor in pairs(ANCHOR_OF) do
            if parts[name] and (not menu(parts[name]) or ArcadiaRefillablePropane.resolveDepotObject(parts[name]) ~= parts[anchor]) then bad[#bad + 1] = name end
        end
    end
    check("已有紀錄：12 格都有選單、都指到自己那一份 " .. table.concat(bad, " "), #bad == 0)
    local ok1, f1 = use(W.industry_02_69, 0)
    local ok2, f2 = use(W.industry_02_71, 1, "item_to_depot")
    local ok3, f3 = use(E.industry_02_283, 1, "item_to_depot")
    check("已有紀錄：點罐身能灌（900→800）、能存（350→450），空的（0）也能存（0→100）", ok1 and f1 == 1 and ok2 and f2 == 0 and ok3 and f3 == 0
        and amountOf(W.industry_02_64) == 800 and amountOf(W.industry_02_66) == 450 and amountOf(E.industry_02_281) == 100)

    for _, have in ipairs({ "industry_02_64", "industry_02_66" }) do
        boot()
        W = tank("built", "W", 0, 0, { [have] = 900 })
        loadAll()
        bad = {}
        for name, anchor in pairs(ANCHOR_OF) do
            if W[name] and menu(W[name]) ~= (anchor == have) then bad[#bad + 1] = name end
        end
        check("朝西只有 " .. have .. " 有紀錄：那一半照用、另一半不補也沒有選單 " .. table.concat(bad, " "),
            #bad == 0 and count(W) == 1 and amountOf(W[have]) == 900)
    end
    boot()
    W = tank("built", "W", 0, 0)
    W.industry_02_64.modData = { ArcadiaRefillablePropane = true, ArcadiaRefillablePropaneVersion = 1, ["need:Base.MetalPipe"] = "12" }
    check("只有上游的標記、沒有存量：不算有紀錄", not menu(W.industry_02_64) and not ArcadiaRefillablePropaneServer.ensureDepot(W.industry_02_64)
        and amountOf(W.industry_02_64) == nil)

    -- 5. 拆掉重蓋
    boot()
    W = tank("built", "W", 0, 0, { industry_02_64 = 900, industry_02_66 = 900 })
    for _, o in pairs(W) do o.gone = true; o.square.objects = {} end
    W = tank("built", "W", 0, 0)
    loadAll()
    check("原地拆掉重蓋：新的那座一樣不當補充站", records(W) == "" and not menu(W.industry_02_64))

    -- 6. 緊貼地圖儲罐
    boot()
    local top, mid, bottom = tank("map", "W", 0, 0), tank("built", "W", 0, 2), tank("map", "W", 0, 4)
    local mapE, builtE = tank("map", "E", 20, 0), tank("built", "E", 24, 0)
    loadAll()
    bad = {}
    for _, parts in ipairs({ top, bottom, mapE }) do
        for name, anchor in pairs(ANCHOR_OF) do
            if parts[name] and ArcadiaRefillablePropane.resolveDepotObject(parts[name]) ~= parts[anchor] then bad[#bad + 1] = name end
        end
    end
    check("自建夾在地圖儲罐之間：地圖儲罐每一格都指到自己那一份 " .. table.concat(bad, " "), #bad == 0)
    check("自建夾在地圖儲罐之間：自建的沒有選單、沒有紀錄", not menu(mid.industry_02_69) and not menu(mid.industry_02_64)
        and not menu(builtE.industry_02_280) and records(mid) .. records(builtE) == "")

    boot()
    mid = tank("built", "W", 0, 0)
    mid.industry_02_64.square.objects = {}
    place("map", "industry_02_64", 0, 1, 0, 900)
    check("自建罐身旁邊的錨點格換成地圖原有的：罐身不跟著變成補充站", not menu(mid.industry_02_69) and not menu(mid.industry_02_65))

    -- 7. 隨機世界：有補丁的完整世界，要和「上游原樣、但把沒紀錄的自建儲罐拿掉」的世界逐格相同
    local seed = 7
    local function random(n) seed = (seed * 48271) % 2147483647; return seed % n end
    local mismatch
    for round = 1, quiet and 4 or 60 do -- 突變輪少跑幾個世界，只為省時間
        local plan = {}
        for slot = 0, 11 do
            local face = ({ "W", "E", "W", "E", "N", "S" })[random(6) + 1]
            local kind = ({ "map", "built", "built", "brush" })[random(4) + 1]
            local tall = face == "N" or face == "S"
            local amounts = {}
            for anchor in pairs(HALVES[face] or {}) do if random(2) == 0 then amounts[anchor] = random(5) * 200 end end
            -- 朝北、朝南是 2×4，放樓上免得和 4×2 的重疊
            plan[#plan + 1] = { kind = kind, face = face, x = (slot % 3) * 4, y = (slot // 3) * 2, z = tall and 1 or 0, amounts = amounts }
        end
        local function build(reduced)
            local all = {}
            for i, p in ipairs(plan) do
                for _, t in ipairs(FACES[p.face]) do
                    local anchor = ANCHOR_OF[t.name] or t.name
                    if not (reduced and p.kind == "built" and p.amounts[anchor] == nil) then
                        all[i .. t.name] = place(p.kind, t.name, p.x + t.x, p.y + t.y, p.z, p.amounts[t.name])
                    end
                end
            end
            return all
        end
        local function snapshot(objects)
            local out = {}
            for key, object in pairs(objects) do
                local target = ArcadiaRefillablePropane.resolveDepotObject(object)
                out[key] = tostring(amountOf(object)) .. "|" .. tostring(menu(object)) .. "|"
                    .. (target and target.name .. "@" .. target.square.x .. "," .. target.square.y or "-")
            end
            return out
        end
        boot({ patch = false })
        local want = build(true)
        loadAll()
        want = snapshot(want)
        boot()
        local got = build(false)
        loadAll()
        got = snapshot(got)
        for key, value in pairs(got) do
            if value ~= (want[key] or "nil|false|-") then mismatch = mismatch or ("round " .. round .. " " .. key .. "：" .. value .. " ≠ " .. tostring(want[key])) end
        end
    end
    check("隨機 60 個世界：其餘每一格的存量、選單、指到哪一份都和上游原樣相同 " .. (mismatch or ""), not mismatch)

    -- 8. 不多做事
    boot()
    local plain = place("built", "carpentry_02_1", 0, 0)
    extraLookups = 0
    ArcadiaRefillablePropane.isDepotObject(plain)
    ArcadiaRefillablePropane.isDepotObject(nil)
    ArcadiaRefillablePropane.isDepotObject(place("map", nil, 1, 0))
    check("不是儲罐的物件：不查類別、不查格子", extraLookups == 0)
    W = tank("built", "W", 0, 0)
    ArcadiaRefillablePropane.isDepotObject(W.industry_02_64)
    check("查過之後不在物件上留空表", W.industry_02_64.modData == nil)
    W.industry_02_64.square = nil
    W.industry_02_69.square = nil
    check("物件已經不在格子上：不出錯", not ArcadiaRefillablePropane.isDepotObject(W.industry_02_64) and not ArcadiaRefillablePropane.isDepotObject(W.industry_02_69))

    -- 9. 安裝
    for _, mode in ipairs({ "server", "client", "sp" }) do
        boot({ mode = mode })
        trigger(Events.OnInitGlobalModData, false)
        check(mode .. "：裝上一次、只印一行", MSP_ArcadiaBuiltTank == true and printedWith("built tank check installed") == 1
            and printedWith("NOT installed: upstream shape") == 0 and caughtErrors == 0)
    end
    for _, prefix in ipairs({ "", "\\" }) do
        boot({ ids = { prefix } })
        check("MOD 清單寫成「" .. prefix .. "<ID>」：一樣會裝", MSP_ArcadiaBuiltTank == true)
    end
    boot({ mode = "client" })
    check("客戶端：沒有紀錄的自建儲罐沒有選單、有紀錄的有", not menu(tank("built", "W", 0, 0).industry_02_64)
        and menu(tank("built", "E", 20, 0, { industry_02_281 = 5 }).industry_02_283))
    boot({ absent = true })
    check("上游沒裝：不註冊事件、不留全域、不印 log", #Events.OnInitGlobalModData.list == 0 and MSP_ArcadiaBuiltTank == nil and #printed == 0)

    local SHAPES = {
        { "getSpriteName 不見了", function(D) D.getSpriteName = nil end },
        { "MODDATA_AMOUNT 不見了", function(D) D.MODDATA_AMOUNT = nil end },
        { "MODDATA_AMOUNT 改名", function(D) D.MODDATA_AMOUNT = "ArcadiaRefillablePropaneStored" end },
        { "SPRITES 不見了", function(D) D.SPRITES = nil end },
        { "PERSISTENT_ANCHOR_SPRITES 不見了", function(D) D.PERSISTENT_ANCHOR_SPRITES = nil end },
        { "SHARED_TANK_ANCHORS 不見了", function(D) D.SHARED_TANK_ANCHORS = nil end },
        { "69 不再歸 64", function(D) D.SHARED_TANK_ANCHORS.industry_02_69 = nil end },
        { "283 改歸別的錨點", function(D) D.SHARED_TANK_ANCHORS.industry_02_283 = "industry_02_282" end },
        { "66 改歸 64", function(D) D.SHARED_TANK_ANCHORS.industry_02_66 = "industry_02_64" end },
        { "新增 285 並歸給 281", function(D) D.SPRITES.industry_02_285 = true; D.SHARED_TANK_ANCHORS.industry_02_285 = "industry_02_281" end },
        { "getSpriteName 改成 Depot:getSpriteName(物件)", function(D)
            local get = D.getSpriteName
            D.getSpriteName = function(_, o) return get(o) end
            D.isDepotObject = function(o) return D.SPRITES[D:getSpriteName(o) or ""] == true end
            D.isPersistentAnchorObject = function(o) return D.PERSISTENT_ANCHOR_SPRITES[D:getSpriteName(o) or ""] == true end
            D.resolveDepotObject = function(o) return D.isDepotObject(o) and o or nil end
        end },
        { "isDepotObject 不見了", function(D) D.isDepotObject = nil end },
        { "isDepotObject 改成直接讀物件", function(D)
            local get = D.getSpriteName
            D.isDepotObject = function(o) return D.SPRITES[get(o)] == true end
        end },
        { "isPersistentAnchorObject 改成直接讀物件", function(D)
            local get = D.getSpriteName
            D.isPersistentAnchorObject = function(o) return D.PERSISTENT_ANCHOR_SPRITES[get(o)] == true end
        end },
        { "resolveDepotObject 不再先問 isDepotObject", function(D) D.resolveDepotObject = function(o) return o end end },
        { "ensureDepot 不再先問 isDepotObject", function(D, S)
            S.ensureDepot = function(o) D.getData(o)[D.MODDATA_AMOUNT] = 1; o:transmitModData(); return true end
        end },
        { "ensureDepot 改用先存下來的函式", function(D, S)
            local get = D.getSpriteName
            S.ensureDepot = function(o)
                if not D.SPRITES[get(o)] then return false end
                D.getData(o)[D.MODDATA_AMOUNT] = 1
                return true
            end
        end },
        { "ensureDepot 不見了", function(_, S) S.ensureDepot = nil end },
        { "伺服器檔沒載到", function() ArcadiaRefillablePropaneServer = nil end },
        { "上游的表不見了", function() ArcadiaRefillablePropane = nil end },
    }
    for _, shape in ipairs(SHAPES) do
        local before, get
        boot({ before = function(D, S)
            shape[2](D, S)
            before = {}
            for k, v in pairs(D) do before[k] = v end
            get = D
        end })
        local untouched = true
        for k, v in pairs(before) do if get[k] ~= v then untouched = false end end
        for k in pairs(get) do if before[k] == nil then untouched = false end end
        check("形狀不符（" .. shape[1] .. "）：只印一行 NOT installed、沒有錯誤、上游原樣", MSP_ArcadiaBuiltTank == nil and untouched
            and printedWith("built tank check NOT installed") == 1 and printedWith("built tank check installed") == 0 and caughtErrors == 0)
    end
end

rawPrint("上游：" .. ARCADIA .. "\n      " .. TANK_SCRIPT)
suite()
rawPrint(string.format("%d passed, %d failed", pass, #failures))
local failed = #failures > 0

if arg[1] == "--mutants" then
    local MUTANTS = {
        { "不看可拆旗標", 'instanceof(object, "IsoThumpable") and object:isDismantable()', 'instanceof(object, "IsoThumpable")' },
        { "不看類別", 'instanceof(object, "IsoThumpable") and object:isDismantable()', "object:isDismantable() or object.kind == 'map'" },
        { "存量 0 當成沒有紀錄", "[AMOUNT] ~= nil", "[AMOUNT] ~= nil and object:getModData()[AMOUNT] > 0" },
        { "有 modData 就算有紀錄", "object:hasModData() and object:getModData()[AMOUNT] ~= nil", "object:hasModData()" },
        { "沒先問有沒有 modData", "object:hasModData() and object:getModData()", "object:getModData()" },
        { "69 的 y 位移反向", 'industry_02_69 = { -1, 1, "industry_02_64" }', 'industry_02_69 = { -1, -1, "industry_02_64" }' },
        { "283 的位移少一格", 'industry_02_283 = { -2, 0, "industry_02_281" }', 'industry_02_283 = { -1, 0, "industry_02_281" }' },
        { "71 看另一半", 'industry_02_71 = { -1, 1, "industry_02_66" }', 'industry_02_71 = { -3, 1, "industry_02_64" }' },
        { "罐身一律擋", "if original(anchor) == own[3] and", "if false and" },
        { "錨點不看是不是自建", "built(anchor) and recorded(anchor)", "recorded(anchor)" },
        { "錨點不看有沒有紀錄", "built(anchor) and recorded(anchor)", "built(anchor)" },
        { "不看上游的三張表在不在", 'if type(Depot[key]) ~= "table" then return false end', "" },
        { "不還原暫換的函式", "    Depot.getSpriteName = original\n    return ok and result", "    return ok and result" },
        { "不檢查上游有沒有經過 getSpriteName", "shaped(Depot) and routed(Depot)", "shaped(Depot)" },
        { "不先看型別與分組", "shaped(Depot) and routed(Depot)", "type(Depot) == 'table' and routed(Depot)" },
        { "不比錨點分組", "(anchors[name] or name) ~= (own[3] or name)", "false" },
        { "只比罐身的分組", "(anchors[name] or name) ~= (own[3] or name)", "own[3] and anchors[name] ~= own[3]" },
        { "不看 ensureDepot 有沒有查過", "ensureDepot(probe) and asked", "ensureDepot(probe)" },
        { "不看問的是不是假物件", "if object ~= probe then return nil end", "" },
        { "假物件沒有方法", "local probe = { getSprite = nothing, getSquare = nothing, transmitModData = nothing, getModData = function() return {} end }", "local probe = {}" },
        { "不檢查 ensureDepot", "return isClient() or not ArcadiaRefillablePropaneServer.ensureDepot(probe) and asked", "return true" },
        { "不擋重複安裝", "if MSP_ArcadiaBuiltTank then return end", "" },
        { "上游沒裝也註冊", 'if not (mods:contains(MOD_ID) or mods:contains("\\\\" .. MOD_ID)) then return end', "" },
        { "改在 OnGameBoot 裝", "Events.OnInitGlobalModData.Add(install)", "Events.OnGameBoot.Add(install)" },
        { "每個物件都查類別", "if not own or not built(object)", "if not built(object) or not own" },
    }
    quiet = true
    for _, m in ipairs(MUTANTS) do
        mutate = { name = m[1], from = m[2], to = m[3] }
        failures = {}
        local ok, err = pcall(suite)
        local caught = not ok or #failures > 0
        rawPrint((caught and "  PASS  " or "  FAIL  ") .. "突變「" .. m[1] .. "」" .. (caught and "被抓到：" .. tostring(failures[1] or err):sub(1, 90) or "沒被抓到"))
        failed = failed or not caught
    end
end
os.exit(failed and 1 or 0)
