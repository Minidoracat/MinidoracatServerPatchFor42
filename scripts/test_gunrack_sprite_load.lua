-- 離線測試：Working Gun Rack 舊槍架修復改走圖塊分派（MSP_GunRackSpriteLoad）。載入「未修改的」上游 Config／RackTiles／
-- RackState／RackRepair（本機 Steam 訂閱副本），同一批格子各跑一次「上游原樣」與「補丁」，比對每件地上物品最後的位置、旋轉、
-- 釘住旗標與標記，並證明補丁只在有槍架圖塊的物件上進 Lua。
--   lua scripts/test_gunrack_sprite_load.lua            上游前提、等價差分、回退
--   lua scripts/test_gunrack_sprite_load.lua --mutants  另對補丁植入錯誤，確認測試抓得到
-- 引擎模擬（反編譯 42.22.2）：
-- - 專用伺服器依 Mods= 逐 MOD 載入 shared/ 再 server/（GameServer.java:1509-1511），之後讀沙盒、OnGameBoot（:1536），
--   世界在那之後才載入（:798 IsoWorld.init）。require 對已載入的檔回傳快取（LuaManager.java:1348-1351）。
-- - IsoChunk.doLoadGridsquare（IsoChunk.java:3803-3834）：有物件的格子先 MapObjects.loadGridSquare（MapObjects.java:184-218：
--   快照物件清單、物件已不在格子裡或是地上物品就跳過、圖塊名取 sprite.name 為 nil 時改用 spriteName、每個 callback 後物件被移走或圖塊變了就停），
--   再依註冊順序觸發 LoadGridsquare（Event.java:52-64）。
-- - 專用伺服器上地上物品的圖塊沒有名稱（IsoWorldInventoryObject.java:95,381,418）。

local MODROOT = "D:/SteamLibrary/steamapps/workshop/content/108600/3779642984/mods/WorkingGunRack/42/"
local UP = {
    Config = "media/lua/shared/GunRack/Config.lua",
    RackTiles = "media/lua/shared/GunRack/RackTiles.lua",
    RackState = "media/lua/shared/GunRack/RackState.lua",
    RackRepair = "media/lua/server/GunRack/RackRepair.lua",
}
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/"
    .. "WorkingGunRack/MSP_GunRackSpriteLoad.lua"
local ARGS = {}
for _, a in ipairs(arg or {}) do ARGS[a] = true end

local function readFile(path)
    local fh = io.open(path, "rb")
    if not fh then error("找不到檔案（上游需本機已訂閱）：" .. path) end
    local text = fh:read("a")
    fh:close()
    return text
end

local pass, fail = 0, 0
local rawPrint = print
local function check(name, cond)
    if cond then pass = pass + 1; rawPrint("  PASS  " .. name) else fail = fail + 1; rawPrint("  FAIL  " .. name) end
end

-- BufferedReader.readLine 的切行（\n、\r\n、\r；最後一行沒有換行也算一行）：getModFileReader 回傳的就是它
local function javaLines(text)
    local lines, pos = {}, 1
    while pos <= #text do
        local s, e = text:find("\r\n?", pos)
        local n = text:find("\n", pos, true)
        if n and (not s or n < s) then s, e = n, n end
        if not s then lines[#lines + 1] = text:sub(pos); break end
        lines[#lines + 1] = text:sub(pos, s - 1)
        pos = e + 1
    end
    return lines
end

-- ===== 1. 上游前提 =====
rawPrint("上游前提（upstream.json recheck）")
local upstreamCurrent = true
do
    local patchSource = readFile(PATCH)
    for key, path in pairs(UP) do
        if key ~= "Config" then
            local text = readFile(MODROOT .. path)
            local h, lines = 0, javaLines(text)
            for _, line in ipairs(lines) do
                for i = 1, #line do h = (h * 31 + line:byte(i)) % 2147483647 end
                h = (h * 31 + 10) % 2147483647
            end
            local pl, ph = patchSource:match('path = "' .. path:gsub("%p", "%%%0") .. '", lines = (%d+), hash = (%d+)')
            local same = tonumber(pl) == #lines and tonumber(ph) == h
            upstreamCurrent = upstreamCurrent and same
            check(string.format("補丁核對的 %s 和本機副本相同（本機 lines = %d, hash = %d）", path, #lines, h), same)
            check(path .. " 是純 ASCII（離線按位元組算、引擎按 UTF-16 字元算）", not text:find("[\128-\255]"))
        end
    end
    local repair = readFile(MODROOT .. UP.RackRepair)
    check("RackRepair.lua 仍以 Events.LoadGridsquare.Add(RackRepair.onLoadGridsquare) 註冊、只註冊這一個事件",
        select(2, repair:gsub("Events%.", "")) == 1
        and repair:find("Events.LoadGridsquare.Add(RackRepair.onLoadGridsquare)", 1, true) ~= nil)
end

-- ===== 2. 假引擎 =====
local env -- 每次 boot 重設
local function newEvent(name)
    local event = { list = {}, name = name }
    event.Add = function(fn) if type(fn) == "function" then event.list[#event.list + 1] = fn end end
    event.Remove = function(fn)
        for i, f in ipairs(event.list) do if f == fn then table.remove(event.list, i); return end end
    end
    return event
end
local function trigger(event, ...)
    local n = 1
    while n <= #event.list do
        local fn = event.list[n]
        if event.name == "LoadGridsquare" then env.entries = env.entries + 1 end
        local ok, err = pcall(fn, ...)
        if not ok then env.errors[#env.errors + 1] = event.name .. ": " .. tostring(err) end
        local still = false
        for _, f in ipairs(event.list) do if f == fn then still = true; break end end
        if still then n = n + 1 end
    end
end

-- MapObjects.OnLoadWithSprite（MapObjects.java:134-182）：同圖塊同優先度取代、優先度高的排前面
MapObjects = {
    OnLoadWithSprite = function(names, fn, priority)
        if type(names) == "string" then names = { names } end
        assert(type(names) == "table" and next(names) ~= nil and type(fn) == "function" and type(priority) == "number")
        for _, name in pairs(names) do
            assert(type(name) == "string" and name ~= "")
            local list = env.sprites[name] or {}
            env.sprites[name] = list
            local placed = false
            for i, entry in ipairs(list) do
                if entry.priority < priority then table.insert(list, i, { fn = fn, priority = priority }); placed = true; break end
                if entry.priority == priority then entry.fn = fn; placed = true; break end
            end
            if not placed then list[#list + 1] = { fn = fn, priority = priority } end
        end
    end,
}

local function javaList(items)
    return {
        size = function() return #items end,
        get = function(_, i) return items[i + 1] end,
        isEmpty = function() return #items == 0 end,
    }
end

function isServer() return env.server end
function isClient() return not env.server end
function getActivatedMods() return { contains = function(_, id) return env.mods[id] == true end } end
function print(...)
    local line = table.concat({ ... }, " ")
    if line:find("MinidoracatServerPatchFor42", 1, true) then env.printed[#env.printed + 1] = line end
end
-- getModFileReader（LuaManager.java:5970-6025）：opts.files[path] 為 false＝讀不到（回 nil）、error＝拋錯、字串＝換掉內容
function getModFileReader(modId, path)
    if modId ~= "WorkingGunRack" then return nil end
    local override = env.files[path]
    if override == false then return nil end
    if override == error then error("boom") end
    local fh = override == nil and io.open(MODROOT .. path, "rb")
    if override == nil and not fh then return nil end
    local text = override or fh:read("a")
    if fh then fh:close() end
    local lines, i = javaLines(text), 0
    return { readLine = function() i = i + 1; return lines[i] end, close = function() end }
end

-- require：已載入的上游檔回傳快取；第一次 require 時才載入（同引擎）
function require(name)
    if env.requireFails then error("require failed") end
    local key = name:match("^GunRack/(.+)$")
    if not key or not UP[key] then error("unexpected require " .. name) end
    if env.modules[key] == nil then
        local text = readFile(MODROOT .. UP[key])
        env.modules[key] = assert(load(text, "@" .. MODROOT .. UP[key]))() or true
    end
    return env.modules[key]
end

local MUTATION
local function loadPatch()
    local source = readFile(PATCH)
    for _, e in ipairs(MUTATION and MUTATION.edits or {}) do
        local s, f = source:find(e.from, 1, true)
        if not s then error("突變片段不在原始碼中：" .. MUTATION.name) end
        source = source:sub(1, s - 1) .. e.to .. source:sub(f + 1)
    end
    assert(load(source, "@" .. PATCH))()
end

local function boot(opts)
    opts = opts or {}
    env = { server = opts.server ~= false, mods = {}, printed = {}, errors = {}, sprites = {}, modules = {}, entries = 0,
        files = opts.files or {}, requireFails = false }
    for _, id in ipairs(opts.mods or { "WorkingGunRack" }) do env.mods[id] = true; env.mods["\\" .. id] = true end
    Events = setmetatable({}, { __index = function(t, k) local e = newEvent(k); rawset(t, k, e); return e end })
    SandboxVars = {}
    local present = env.mods.WorkingGunRack
    local function upstreamServer() if present then require("GunRack/RackRepair") end end
    if present then require("GunRack/Config"); require("GunRack/RackState"); require("GunRack/RackTiles") end
    if opts.patchFirst then
        if not opts.noPatch then loadPatch() end
        upstreamServer()
    else
        upstreamServer()
        if not opts.noPatch then loadPatch() end
    end
    env.upstreamHandler = present and type(env.modules.RackRepair) == "table" and env.modules.RackRepair.onLoadGridsquare
    SandboxVars.MinidoracatServerPatchFor42 = { SlimGunRackLoad = opts.slim ~= false }
    if opts.beforeBoot then opts.beforeBoot() end
    trigger(Events.OnGameBoot)
end

-- ===== 3. 世界 =====
local RACK_S, RACK_E = "location_shop_generic_01_110", "location_shop_generic_01_111"

-- name＝IsoSprite.name（getSprite():getName()；nameless 時為 nil）；spriteName＝IsoObject.spriteName 欄位（Java 分派的備用名）；
-- noSprite＝物件沒有 sprite（Java 不分派）
local function newTile(spriteName, opts)
    opts = opts or {}
    local object = { name = not opts.nameless and spriteName or nil, spriteName = opts.field or spriteName }
    if not opts.noSprite then object.sprite = { getName = function() return object.name end } end
    function object:getSprite() return object.sprite end
    return object
end
-- MapObjects.loadGridSquare 用的圖塊名（MapObjects.java:194-195）；沒有 sprite 就不分派
local function dispatchName(o)
    if not o.sprite then return nil end
    if o.name ~= nil then return o.name end
    return o.spriteName
end
-- 地上物品：專用伺服器上圖塊沒有名稱
local function newItem(tag, off)
    local item = { modData = tag or {}, rot = { 0, 0, 0 } }
    function item:getModData() return self.modData end
    function item:setWorldXRotation(v) self.rot[1] = v end
    function item:setWorldYRotation(v) self.rot[2] = v end
    function item:setWorldZRotation(v) self.rot[3] = v end
    function item:isRequiresEquippedBothHands() return false end
    local wo = { worldItem = true, item = item, off = { off[1], off[2], off[3] }, ext = off[4] == true, spriteName = RACK_S }
    function wo:getSprite() return { getName = function() return nil end } end
    function wo:getItem() return self.item end
    function wo:getOffX() return self.off[1] end
    function wo:getOffY() return self.off[2] end
    function wo:isExtendedPlacement() return self.ext end
    function wo:setExtendedPlacement(v) self.ext = v end
    function wo:setOffset(x, y, z) self.off = { x, y, z } end
    return wo
end

local function newSquare(id, objects)
    local square = { id = id, objects = objects, world = {} }
    for _, o in ipairs(objects) do if o.worldItem then square.world[#square.world + 1] = o end end
    function square:getObjects() return javaList(self.objects) end
    function square:getWorldObjects() return javaList(self.world) end
    for _, o in ipairs(objects) do o.getSquare = function() return square end end
    return square
end

-- 槍位座標照上游 RackTiles.slot 算（不經上游函式，免得上游壞了兩邊一起錯）：S 面 x 沿列、y＝0.10；E 面 x＝0.07、y 沿列
local function slotXY(facing, row, slot, width)
    local from, to = facing == "S" and 0 or 1, facing == "S" and 1 or 0
    local along = from + (to - from) / 2 * (slot - 1 + width / 2)
    if facing == "S" then return along, 0.10 end
    return 0.07, along
end

local function buildWorld(seed, n)
    math.randomseed(seed)
    local R = math.random
    local squares = {}
    for id = 1, n do
        local kind = R(1, 12)
        local objects = { newTile("floors_interior_tilesandwood_01_" .. R(0, 40)) }
        local facing = R(1, 2) == 1 and "S" or "E"
        local rackName = facing == "S" and RACK_S or RACK_E
        if kind <= 6 then
            -- kind 4：圖塊名是槍架、spriteName 欄位不是（兩邊都看圖塊名，都認得）；
            -- kind 6：圖塊沒名稱、spriteName 欄位是槍架（Java 照 spriteName 分派進 Lua；rackOn 只看 getName()，認不出、槍不動）
            objects[#objects + 1] = newTile(rackName, { nameless = kind == 6, field = kind == 4 and "fixtures_misc_01_0" or nil })
            if kind == 5 then objects[#objects + 1] = newTile(rackName) end -- 同一格兩個槍架
            for _ = 1, R(0, 4) do
                local row, slot, width = R(0, 5), R(1, 2), R(1, 2)
                if slot + width - 1 > 2 then slot = 1 end
                local x, y = slotXY(facing, row, slot, width)
                local style = R(1, 6)
                local tag = { GunRackRow = row, GunRackSlot = slot, GunRackWidth = width, GunRackFlip = R(1, 3) == 1 or nil }
                if style == 1 then -- 已釘住
                    objects[#objects + 1] = newItem(tag, { x, y, 0.75, true })
                elseif style == 2 then -- 拿下來丟在同格：標記還在、位置不在槍位
                    objects[#objects + 1] = newItem(tag, { 0.5, 0.5, 0, false })
                elseif style == 3 then -- 一般物品
                    objects[#objects + 1] = newItem(nil, { R(), R(), 0, false })
                else -- 0.2.0 以前掛上、被桌子打落（x／y 在槍位、z 掉下來）或仍在原高度
                    objects[#objects + 1] = newItem(tag, { x, y, R(1, 2) == 1 and 0.4 or 0.65, false })
                end
            end
        elseif kind == 7 then -- 有標記的槍但沒有槍架
            local x, y = slotXY("S", 1, 1, 1)
            objects[#objects + 1] = newItem({ GunRackRow = 1, GunRackSlot = 1, GunRackWidth = 1 }, { x, y, 0.4, false })
        elseif kind == 8 then -- 槍架圖塊只是地上物品（沒有名稱）＋槍
            local x, y = slotXY("S", 1, 1, 1)
            objects[#objects + 1] = newItem(nil, { 0.2, 0.2, 0, false })
            objects[#objects + 1] = newItem({ GunRackRow = 1, GunRackSlot = 1, GunRackWidth = 1 }, { x, y, 0.4, false })
        elseif kind == 9 then
            objects = {} -- 沒有物件：引擎不觸發
        elseif kind == 10 then -- 圖塊名不是槍架、spriteName 欄位是（兩邊都認不出）＋有標記的槍
            local x, y = slotXY("S", 1, 1, 1)
            objects[#objects + 1] = newTile("furniture_shelving_01_0", { field = RACK_S })
            objects[#objects + 1] = newItem({ GunRackRow = 1, GunRackSlot = 1, GunRackWidth = 1 }, { x, y, 0.4, false })
        else
            for _ = 1, R(0, 3) do objects[#objects + 1] = newItem(nil, { R(), R(), 0, false }) end
        end
        if R(1, 4) == 1 then table.insert(objects, R(1, #objects + 1), newTile("walls_interior_house_01_" .. R(0, 40))) end
        squares[#squares + 1] = newSquare(id, objects)
    end
    return squares
end

local function contains(square, o)
    for _, x in ipairs(square.objects) do if x == o then return true end end
    return false
end
-- IsoChunk.doLoadGridsquare 的一格
local function loadSquare(square)
    if #square.objects == 0 then return end
    local snapshot = {}
    for i, o in ipairs(square.objects) do snapshot[i] = o end
    for _, o in ipairs(snapshot) do
        local name = not o.worldItem and contains(square, o) and dispatchName(o)
        for _, entry in ipairs(name and name ~= "" and env.sprites[name] or {}) do
            env.entries = env.entries + 1
            local ok, err = pcall(entry.fn, o)
            if not ok then env.errors[#env.errors + 1] = "MapObjects: " .. tostring(err) end
            if not contains(square, o) or dispatchName(o) ~= name then break end
        end
    end
    trigger(Events.LoadGridsquare, square)
end

local function stateOf(squares)
    local out = {}
    for _, sq in ipairs(squares) do
        for i, wo in ipairs(sq.world) do
            local md = wo.item.modData
            out[#out + 1] = string.format("%d.%d off=%.4f,%.4f,%.4f ext=%s rot=%s,%s,%s tag=%s/%s/%s", sq.id, i, wo.off[1],
                wo.off[2], wo.off[3], tostring(wo.ext), wo.item.rot[1], wo.item.rot[2], wo.item.rot[3],
                tostring(md.GunRackRow), tostring(md.GunRackSlot), tostring(md.GunRackWidth))
        end
    end
    return out
end

-- 開機＋載入（每格載兩次：第二次是重新載入）
local function run(opts, seed)
    boot(opts)
    local squares = buildWorld(seed or 7, 400)
    local before = stateOf(squares)
    for _ = 1, 2 do for _, sq in ipairs(squares) do loadSquare(sq) end end
    local registered = false
    for _, fn in ipairs(Events.LoadGridsquare.list) do if fn == env.upstreamHandler then registered = true end end
    local rackObjects, loaded = 0, 0
    for _, sq in ipairs(squares) do
        if #sq.objects > 0 then loaded = loaded + 1 end
        for _, o in ipairs(sq.objects) do
            if not o.worldItem and (dispatchName(o) == RACK_S or dispatchName(o) == RACK_E) then rackObjects = rackObjects + 1 end
        end
    end
    local changed = 0
    local after = stateOf(squares)
    for i = 1, #after do if after[i] ~= before[i] then changed = changed + 1 end end
    return { state = after, changed = changed, entries = env.entries, registered = registered, errors = env.errors,
        printed = env.printed, sprites = env.sprites, rackObjects = rackObjects * 2, loaded = loaded * 2 }
end

local function printedHas(r, text)
    for _, line in ipairs(r.printed) do if line:find(text, 1, true) then return true end end
    return false
end
local function sameState(a, b)
    if #a.state ~= #b.state then return false end
    for i = 1, #a.state do if a.state[i] ~= b.state[i] then return false end end
    return true
end
local function spriteCount(r) local n = 0; for _ in pairs(r.sprites) do n = n + 1 end; return n end

-- ===== 4. 情境 =====
local function scenarios(expect)
    local base = run({ noPatch = true })
    expect("上游原樣：有槍被修（世界有覆蓋到修復路徑）、沒有錯誤", base.changed > 0 and #base.errors == 0 and base.registered)

    for _, case in ipairs({ { "本 MOD 在上游後面", {} }, { "本 MOD 的 server 檔先載入", { patchFirst = true } } }) do
        local r = run(case[2])
        expect("安裝（" .. case[1] .. "）：每件地上物品的位置、旋轉、釘住、標記都和上游原樣相同", sameState(base, r))
        expect("安裝（" .. case[1] .. "）：印一行 installed、上游不在 LoadGridsquare、兩個槍架圖塊都登記、沒有錯誤",
            printedHas(r, "sprite load installed (2 rack sprites") and not r.registered and r.sprites[RACK_S] ~= nil
            and r.sprites[RACK_E] ~= nil and #r.errors == 0)
        expect(string.format("安裝（%s）：只在槍架物件上進 Lua（%d 次；上游 %d 次）", case[1], r.entries, base.entries),
            r.entries == r.rackObjects and base.entries == base.loaded)
    end
    -- 別的 MOD 在檔案載入時以原版慣用的優先度 5 登記同圖塊（MapObjects.java:148-151 同優先度會取代）
    local observed = 0
    local shared = run({ beforeBoot = function()
        MapObjects.OnLoadWithSprite({ RACK_S, RACK_E }, function() observed = observed + 1 end, 5)
    end })
    expect("別的 MOD 先以優先度 5 登記同圖塊：它和修復都執行（" .. observed .. " 次）、結果同上游",
        sameState(base, shared) and observed == shared.rackObjects and #shared.errors == 0)
    for seed = 11, 20 do
        local u, p = run({ noPatch = true }, seed), run({}, seed)
        expect("隨機世界 " .. seed .. "：等價（修了 " .. u.changed .. " 件）", sameState(u, p) and #p.errors == 0 and not p.registered)
    end

    -- 固定案例：分派細節（MapObjects.java:190-211），裝好補丁後載一格、直接數進 Lua 幾次
    local function single(tileOpts, extra)
        boot({})
        if extra then extra() end
        local x, y = slotXY("S", 1, 1, 1)
        local gun = newItem({ GunRackRow = 1, GunRackSlot = 1, GunRackWidth = 1 }, { x, y, 0.4, false })
        loadSquare(newSquare(0, { newTile(RACK_S, tileOpts), gun }))
        return env.entries, gun.ext
    end
    local n, pinned = single({})
    expect("固定：槍架進 Lua 1 次、槍釘住（" .. n .. " 次）", n == 1 and pinned == true)
    n, pinned = single({ nameless = true })
    expect("固定：圖塊沒名稱改用 spriteName 分派，進 Lua 1 次、上游認不出不動槍（" .. n .. " 次）", n == 1 and pinned == false)
    n, pinned = single({ noSprite = true })
    expect("固定：沒有 sprite 不分派（" .. n .. " 次）", n == 0 and pinned == false)
    n, pinned = single({}, function() MapObjects.OnLoadWithSprite(RACK_S, function(o) o.sprite = nil end, 3) end)
    expect("固定：先跑的回呼清掉 sprite，修復這次不跑（" .. n .. " 次）", n == 1 and pinned == false)

    -- 上游同條件（同樣改過的模組表）跑一次當對照
    local function fallback(name, opts, text)
        local r = run(opts)
        opts.noPatch = true
        local u = run(opts)
        expect(name .. "：印 " .. text .. "、上游照樣在 LoadGridsquare、不登記圖塊、結果同上游",
            printedHas(r, text) and r.registered and spriteCount(r) == 0 and sameState(u, r) and r.entries == r.loaded)
    end
    fallback("沙盒關閉", { slim = false }, "disabled by sandbox option")
    for _, key in ipairs({ "RackRepair", "RackState", "RackTiles" }) do
        fallback(key .. ".lua 改過", { files = { [UP[key]] = readFile(MODROOT .. UP[key]) .. "-- changed\n" } }, "differs from")
        -- 行數不變、只改一個字：只有雜湊抓得到
        local sameLines = readFile(MODROOT .. UP[key]):gsub("Rack", "RacK", 1)
        fallback(key .. ".lua 同行數改一字", { files = { [UP[key]] = sameLines } }, "differs from")
    end
    fallback("RackRepair.lua 讀不到", { files = { [UP.RackRepair] = false } }, "differs from")
    fallback("讀 RackState.lua 拋錯", { files = { [UP.RackState] = error } }, "differs from")
    fallback("onLoadGridsquare 不見了", { beforeBoot = function() env.modules.RackRepair.onLoadGridsquare = nil end },
        "upstream shape changed")
    fallback("require 失敗", { beforeBoot = function() env.requireFails = true end }, "upstream shape changed")
    fallback("SPRITES 是空的", { beforeBoot = function() env.modules.RackTiles.SPRITES = {} end }, "no rack sprites")

    for _, case in ipairs({ { "沒有啟用 WorkingGunRack", { mods = {} } }, { "客戶端", { server = false } } }) do
        local r = run(case[2])
        expect(case[1] .. "：零行為（不印 log、不登記圖塊、不註冊 OnGameBoot）",
            #r.printed == 0 and spriteCount(r) == 0 and #Events.OnGameBoot.list == 0)
    end
end

rawPrint("\n等價差分、回退")
if upstreamCurrent then scenarios(check) else rawPrint("  （補丁核對的不是本機這版，差分略過；重核後更新補丁常數）") end

-- ===== 5. 突變 =====
if ARGS["--mutants"] and upstreamCurrent then
    rawPrint("\n突變測試（每個突變都必須讓上面至少一項失敗）")
    local MUTANTS = {
        { name = "沒移除上游的 LoadGridsquare", edits = { { from = "Events.LoadGridsquare.Remove(onLoad)", to = "local _ = onLoad" } } },
        { name = "回呼傳物件而不是格子", edits = { { from = "onLoad(object:getSquare())", to = "onLoad(object)" } } },
        { name = "只登記一個槍架圖塊", edits = { { from = "names[#names + 1] = name", to = "names[1] = name" } } },
        { name = "不核對上游雜湊", edits = { { from = "if not upstreamMatches(file) then", to = "if false then" } } },
        { name = "只比行數不比雜湊", edits = { { from = "return n == file.lines and h == file.hash",
            to = "return n == file.lines" } } },
        { name = "優先度和原版同為 5", edits = { { from = "local PRIORITY = 1", to = "local PRIORITY = 5" } } },
        { name = "讀不到上游檔當成相符", edits = { { from = "if not reader then return false end",
            to = "if not reader then return true end" } } },
        { name = "不看沙盒", edits = { { from = "options.SlimGunRackLoad == false", to = "options.SlimGunRackLoad == 0" } } },
        { name = "載入時就安裝（沙盒還沒讀）", edits = { { from = "Events.OnGameBoot.Add(install)", to = "install()" } } },
        { name = "沒有圖塊時仍移除上游", edits = { { from = "if #names == 0 then",
            to = "if #names == 0 then Events.LoadGridsquare.Remove(RackRepair.onLoadGridsquare)" } } },
        { name = "不擋客戶端", edits = { { from = "if not isServer() or not", to = "if not" } } },
    }
    for _, mutant in ipairs(MUTANTS) do
        MUTATION = mutant
        local failed, first = 0, nil
        local ok, err = pcall(scenarios, function(name, cond)
            if not cond then failed = failed + 1; first = first or name end
        end)
        MUTATION = nil
        local missing = not ok and tostring(err):find("突變片段不在原始碼中", 1, true) ~= nil
        local why = ok and first or ("執行錯誤：" .. tostring(err))
        local cut = why and utf8.offset(why, 61)
        check("突變被抓到：" .. mutant.name .. (why and ("（" .. (cut and why:sub(1, cut - 1) or why) .. "）") or ""),
            not missing and (not ok or failed > 0))
    end
end

rawPrint(string.format("\n%d passed, %d failed", pass, fail))
if fail > 0 then os.exit(1) end
