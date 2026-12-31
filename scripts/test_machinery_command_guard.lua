-- 離線測試：Machinery 指令伺服器端驗證（MSP_MachineryCommandGuard）。載入「未修改的」上游（本機 Steam 訂閱副本）
--   Machinery <版本目錄>/media/lua/shared/Machinery/Service.lua（它 require Registry、MoveableProps 與全部 Machines/*.lua），
-- 上游原樣與補丁各跑一次比對。搬運用照原版資料流寫的假 ISMoveableSpriteProps 與 ISBuildIsoEntity（拿起先把 entity 元件移到物品、
-- 複製 movableData（IsoThumpable 改存整份物件 modData 到 modData.modData）、觸發 OnObjectAboutToBeRemoved 再移除，專用服多格物件
-- 整組一起移除；放下時物品有元件就移到物件、沒有就照圖塊的 EntityScriptName 建 entity，建成 IsoThumpable、還原 modData.modData、
-- 複製 movableData 或沒有時抄物品 modData 的每個鍵；多格單一物品只有錨點拿真物品、只從背包移除；旋轉拿起不建物品、逐格放回），
-- 「前提」比對原版檔的文字特徵。區塊載入照引擎順序：先跑各物件的載入函式，再觸發 LoadChunk。物件沒有 entity 腳本時上游用 sprite
-- 認機器（地圖機器），有腳本時用腳本名（做出來的機器）。SpriteConfig 的圖塊讀上游 scripts/entities 的真圖塊，另加假的 craft_<名稱>_0/1。
--   lua scripts/test_machinery_command_guard.lua             行為與邊界
--   lua scripts/test_machinery_command_guard.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local ROOT = "D:/SteamLibrary/steamapps/workshop/content/108600/3780027195/mods/Machinery/"
local VER = U.pick(ROOT)
local LUA = ROOT .. VER .. "/media/lua/"
local SHARED = LUA .. "shared/"
-- 上游 entity 腳本 SpriteConfig 的真圖塊：各 face 的 row（SpriteConfigManager.java:119-139 載入時把 EntityScriptName 設在這些圖塊上）
local ENTITY_FILES = { "machinery_bench_grinder_station", "machinery_concrete_mixer", "machinery_hydraulic_press", "machinery_metal_bandsaw",
    "machinery_metalwork_lathe", "machinery_propane_storage", "machinery_standing_drill_press", "machinery_table_saws" }
local realTiles = {}
for _, file in ipairs(ENTITY_FILES) do
    local cur
    for line in U.readFile(ROOT .. VER .. "/media/scripts/entities/" .. file .. ".txt"):gmatch("[^\r\n]+") do
        local name = line:match("^%s*entity%s+([%w_]+)")
        if name then
            cur = name
            realTiles[cur] = realTiles[cur] or {}
        end
        local row = line:match("^%s*row%s*=(.*)$")
        if row and cur then
            for tile in row:gmatch("[%w_]+") do table.insert(realTiles[cur], tile) end
        end
    end
end
local function tilesOf(name)
    local t = { "craft_" .. name .. "_0", "craft_" .. name .. "_1" }
    for _, tile in ipairs(realTiles[name] or {}) do t[#t + 1] = tile end
    return t
end
local GAME = "D:/SteamLibrary/steamapps/common/ProjectZomboid/media/lua/"
local VANILLA = GAME .. "shared/Moveables/ISMoveableSpriteProps.lua"
local BUILD = GAME .. "server/BuildingObjects/ISBuildIsoEntity.lua"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/Machinery/MSP_MachineryCommandGuard.lua"
local TAG = "MSP_MachineryCommandGuard"
local LOG = "[MinidoracatServerPatchFor42][Machinery] command guard "

local pass, fail = 0, 0
local rawPrint, rawPcall, rawError = print, pcall, error
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, active, loaded, squares, gmd, loadReg, nextId, worldAge, serverFlag, dropEntity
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
function triggerEvent(name, ...) fire(name, ...) end

function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
function isServer() return serverFlag end
function isClient() return false end
function sendAddItemToContainer() end
function sendRemoveItemFromContainer() end
function sendItemStats() end
-- 假物件以 isa 表標類別
function instanceof(o, cls) return type(o) == "table" and type(o.isa) == "table" and o.isa[cls] == true end
local function enum() return setmetatable({}, { __index = function(_, k) return k end }) end
ItemTag, WeaponCategory, Fluid, BodyPartType = enum(), enum(), enum(), enum()
local SCRIPT_TYPE, SPRITE_CONFIG = {}, {}
local function jlist(t) return { size = function() return #t end, get = function(_, i) return t[i + 1] end } end

function copyTable(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do out[k] = copyTable(v) end
    return out
end

function getGameTime() return { getWorldAgeHours = function() return worldAge end } end
ModData = {
    getOrCreate = function(tag) gmd[tag] = gmd[tag] or {} return gmd[tag] end,
    get = function(tag) return gmd[tag] end,
    add = function(tag, t) gmd[tag] = t end,
}
MapObjects = { OnLoadWithSprite = function(names, fn, priority)
    for _, name in ipairs(names) do loadReg[name] = { fn = fn, priority = priority } end
end }

function getScriptManager()
    return {
        getItemsTag = function() return jlist({}) end,
        -- 每個 Machinery entity 腳本給 tilesOf 的圖塊，另加一個不相干的腳本
        getAllGameEntities = function()
            local names = {}
            for name in pairs(Machinery.Registry.entityToMachine) do names[#names + 1] = name end
            table.sort(names)
            names[#names + 1] = "SomeOtherEntity"
            local list = {}
            for _, name in ipairs(names) do
                if name ~= dropEntity then
                    list[#list + 1] = {
                        getName = function() return name end,
                        getComponentScriptFor = function(_, t)
                            assert(t == SPRITE_CONFIG, "getComponentScriptFor 的參數不是 ComponentType.SpriteConfig")
                            return { getAllTileNames = function() return jlist(tilesOf(name)) end }
                        end,
                    }
                end
            end
            return jlist(list)
        end,
    }
end

local function getSquare(x, y, z)
    local k = x .. "," .. y .. "," .. z
    local s = squares[k]
    if not s then
        s = { x = x, y = y, z = z, objs = {}, isa = { IsoGridSquare = true } }
        function s:getX() return self.x end
        function s:getY() return self.y end
        function s:getZ() return self.z end
        function s:getObjects() return jlist(self.objs) end
        function s:AddWorldInventoryItem(item) item.world = { square = self } return item end
        squares[k] = s
    end
    return s
end
function getCell()
    return { getGridSquare = function(_, x, y, z) return squares[x .. "," .. y .. "," .. z] end }
end

-- script：entity 腳本名（做出來的機器）；nil＝地圖機器，上游用 sprite 認
local function newObject(sprite, script)
    local o = { md = {}, spr = sprite, script = script, transmits = 0 }
    function o:getSprite() return { getName = function() return o.spr end } end
    function o:getEntityScript() return self.script and { getName = function() return o.script end } or nil end
    function o:hasComponents() return self.script ~= nil end
    function o:getModData() return self.md end
    function o:hasModData() return next(self.md) ~= nil end
    function o:getSquare() return self.sq end
    function o:getObjectIndex()
        for i, x in ipairs(self.sq and self.sq.objs or {}) do if x == self then return i - 1 end end
        return -1
    end
    function o:transmitModData() self.transmits = self.transmits + 1 end
    return o
end
local function put(o, x, y, z)
    local s = getSquare(x, y, z)
    s.objs[#s.objs + 1] = o
    o.sq = s
    return o
end
-- 移除後 getSquare 仍是原格（IsoObject.removeFromSquare 不清 square，IsoObject.java:4580-4585）
local function removeObject(o)
    for i, x in ipairs(o.sq.objs) do if x == o then table.remove(o.sq.objs, i) break end end
end
-- 伺服器載入區塊：照 MapObjects.loadGridSquare 呼叫這個圖塊登記的函式
local function loadObject(o)
    local reg = loadReg[o.spr]
    if reg then reg.fn(o) end
    return o
end
-- 那一格所在的區塊載入完（8×8 格；LoadChunk 在 MapObjects 的載入函式之後，IsoChunk.java:3828、:3968）
local function loadChunk(x, y)
    local bx, by = math.floor(x / 8) * 8, math.floor(y / 8) * 8
    fire("LoadChunk", {
        getMinLevel = function() return -1 end,
        getMaxLevel = function() return 1 end,
        getGridSquare = function(_, cx, cy, z) return squares[(bx + cx) .. "," .. (by + cy) .. "," .. z] end,
    })
end

local function newItem(fullType)
    nextId = nextId + 1
    local it = { id = nextId, type = fullType, md = {}, cond = 10, condMax = 10,
        isa = { Moveable = fullType:find("^Moveables%.") ~= nil } }
    function it:getID() return self.id end
    function it:getFullType() return self.type end
    function it:getModData() return self.md end
    function it:hasModData() return next(self.md) ~= nil end
    function it:getCondition() return self.cond end
    function it:getConditionMax() return self.condMax end
    function it:setCondition(v) self.cond = v end
    function it:getContainer() return self.cont end
    function it:getWorldItem() return self.world end
    function it:getWorldSprite() return self.type:match("^Moveables%.(.+)$") end
    return it
end
local baseSaw = {}
for tile in U.readFile(GAME .. "../scripts/generated/entities/blacksmith/workstations/entity_metalbandsaw.txt"):gmatch("row%s*=%s*([%w_]+)") do
    baseSaw[tile] = true
end
-- 圖塊的 EntityScriptName：原版帶鋸與 Machinery 的 entity 腳本（getAllGameEntities 拿掉的不算）
local function tileEntity(sprite)
    if baseSaw[sprite] then return "MetalBandsaw" end
    for name in pairs(Machinery.Registry.entityToMachine) do
        if name ~= dropEntity then
            for _, tile in ipairs(tilesOf(name)) do if tile == sprite then return name end end
        end
    end
end
local TOOL = { getCondition = function() return 1 end }
local function newPlayer(z)
    local inv = { list = {} }
    function inv:AddItem(x)
        local it = type(x) == "string" and newItem(x) or x
        self.list[#self.list + 1] = it
        it.cont = self
        return it
    end
    function inv:Remove(it)
        for i, y in ipairs(self.list) do if y == it then table.remove(self.list, i) break end end
        if it.cont == self then it.cont = nil end
    end
    function inv:getItemById(id) for _, y in ipairs(self.list) do if y.id == id then return y end end end
    function inv:getItems() return jlist(self.list) end
    function inv:getFirstTagEvalRecurse() return TOOL end
    function inv:getFirstTypeEvalRecurse() return TOOL end
    local p = { z = z or 0, inv = inv, isa = { IsoGameCharacter = true, IsoPlayer = true } }
    function p:getZ() return self.z end
    function p:getVehicle() return nil end
    function p:DistToProper() return self.dist or 1 end
    function p:getInventory() return self.inv end
    function p:getUsername() return "tester" end
    return p
end
local function countType(p, fullType)
    local n = 0
    for _, it in ipairs(p.inv.list) do if it.type == fullType then n = n + 1 end end
    return n
end

-- 原版搬運的資料流（ISMoveableSpriteProps.lua、ISBuildIsoEntity.lua；「前提」比對這裡依賴的文字）。
-- props 欄位：objects（地圖上的各格，照格序、錨點第一格）、isMultiSprite、isForceSingleItem、breaks（拿起摔壞）、
-- script（放下或做出來的物件帶的 entity 腳本）、sprites／dx／dy（旋轉後的各格圖塊與方向）
local function installProps()
    local P = {}
    P.__index = P
    ISMoveableSpriteProps = P
    -- sprite：原版 props 的圖塊；多格時 getSpriteGrid():getAnchorSprite() 是錨點（地上的第一格）
    function P.new(fields)
        fields = fields or {}
        local first = fields.objects and fields.objects[1]
        if first and not fields.sprite then
            local anchor = first.spr
            local function named() return { getName = function() return anchor end } end
            fields.sprite = named()
            fields.sprite.getSpriteGrid = function() return { getAnchorSprite = named } end
        end
        return setmetatable(fields, P)
    end
    function P:instanceItem(sprite) return newItem("Moveables." .. sprite) end
    function P:getSpriteGridInfo(square, getWorldObjects)
        local grid = {}
        for i, o in ipairs(self.objects or {}) do
            if o:getObjectIndex() == -1 then return false end
            grid[i] = { square = o.sq, object = o, sprite = { getName = function() return o.spr end } }
        end
        return grid
    end
    -- :1376-1431。專用服移除多格物件的一格時整組一起移除、各格先觸發 OnObjectAboutToBeRemoved
    -- （IsoGridSquare.java:5929-5959、GameServer.java:3012-3020、RemoveItemFromSquarePacket.java:150-163）
    function P:pickUpMoveableInternal(character, square, object, sprInstance, spriteName, createItem, rotating)
        self.args = { createItem = createItem, rotating = rotating }
        local item = self:instanceItem(spriteName)
        item.script, object.script = object.script, nil -- GameEntityFactory.TransferComponents（:1383）：entity 元件先移到物品
        if not (not rotating and self.breaks) then -- doBreakTest：摔壞的物品不複製、不放進任何地方
            if object.thump then
                -- saveThumpableParameters：整份物件 modData 存到 modData.modData（:1400-1401、:1330-1331）
                if object:hasModData() then item:getModData().modData = copyTable(object:getModData()) end
            elseif object:hasModData() and object:getModData().movableData then
                item:getModData().movableData = copyTable(object:getModData().movableData)
            end
            if createItem then
                if self.isMultiSprite then square:AddWorldInventoryItem(item) else character:getInventory():AddItem(item) end
            end
        end
        if object:getObjectIndex() ~= -1 then
            for _, o in ipairs(self.isMultiSprite and self.objects or { object }) do
                if o:getObjectIndex() ~= -1 then
                    triggerEvent("OnObjectAboutToBeRemoved", o)
                    if not self.keep then removeObject(o) end -- keep：觸發移除事件後沒移除（原版沒移除成）
                end
            end
        end
        return item
    end
    function P:pickUpMoveable(character, square, createItem, forceAllow)
        self.forceAllow = forceAllow
        local items = {}
        if self.isMultiSprite then
            local grid = self:getSpriteGridInfo(square, true)
            if not grid then return false end
            local ci = createItem and not self.isForceSingleItem
            for _, m in ipairs(grid) do
                table.insert(items, self:pickUpMoveableInternal(character, m.square, m.object, m.sprInstance, m.sprite:getName(), ci, forceAllow))
            end
            if createItem and self.isForceSingleItem then
                local it = self:instanceItem(grid[1].sprite:getName())
                -- 原版對點的那格（IsoThumpable）存一份（:1290-1293）
                if self.objects[1].thump and self.objects[1]:hasModData() then it.md.modData = copyTable(self.objects[1].md) end
                character:getInventory():AddItem(it)
            end
        else
            self:pickUpMoveableInternal(character, square, self.objects[1], nil, self.objects[1].spr, createItem, forceAllow)
        end
        return items
    end
    -- fail：丟錯；noPlaceFirst：第一格沒放成（回 nil）；nested：放好第一格後跑一次（模擬別的程式在加入物件時又搬東西）
    function P:placeMoveableInternal(character, square, item, spriteName)
        if self.fail then error("place failed") end
        if self.noPlaceFirst then self.noPlaceFirst = nil return nil end
        -- :2529-2533：物品沒有元件時照圖塊的 EntityScriptName 建 entity，有就把元件移到物件
        local obj = newObject(spriteName, item and item.script or tileEntity(spriteName))
        obj.thump = true -- 一般家具放下建成 IsoThumpable（:2379）
        local md = item and item:hasModData() and item:getModData()
        if md then
            -- restoreThumpableParameters 直接放進同一個表（:2394、:1346-1348）
            if type(md.modData) == "table" then for k, v in pairs(md.modData) do obj.md[k] = v end end
            if md.movableData then
                obj.md.movableData = copyTable(md.movableData) -- :2423-2425
            else
                for k, v in pairs(md) do obj.md[k] = v end -- :2427-2436
            end
        end
        put(obj, square.x, square.y, square.z)
        if self.nested then
            local f = self.nested
            self.nested = nil
            f()
        end
        return obj
    end
    -- 照格序放下，只有錨點（第一格）拿真物品，其他格用新物品（:2033-2038）；最後只從背包移除（:2041、:2052），
    -- 從地上拿來放的物品（findInInventoryMultiSprite 回 "floor"）留在地上
    function P:placeMoveable(character, square, sprites, item, dx, dy)
        local placed = {}
        for i, spr in ipairs(sprites) do
            local gridItem = self:instanceItem(spr)
            if i == 1 then gridItem = item end
            placed[i] = self:placeMoveableInternal(character, getSquare(square.x + (i - 1) * (dx or 0), square.y + (i - 1) * (dy or 0), square.z), gridItem, spr)
        end
        character:getInventory():Remove(item)
        return placed
    end
    -- 原版旋轉（:2881-2902）：單格拿起後找背包中第一件同圖塊物品放下；多格按格序放回暫時物品。
    function P:rotateMoveable(character, square, orig)
        if not self.isMultiSprite then
            orig:pickUpMoveable(character, square, true, true)
            for _, it in ipairs(character.inv.list) do
                if it:getWorldSprite() == orig.objects[1].spr then
                    self.placed = self:placeMoveable(character, square, self.sprites, it)
                    break
                end
            end
            return
        end
        local items = orig:pickUpMoveable(character, square, false, true)
        self.placed = {}
        for i, spr in ipairs(self.sprites) do
            self.placed[i] = self:placeMoveableInternal(character, getSquare(square.x + (i - 1) * self.dx, square.y + (i - 1) * self.dy, square.z), items[i], spr)
        end
    end
    -- :604-772：建 IsoThumpable 物件（CreateIsoObjectEntity）後 AddSpecialObject，不觸發 OnObjectAdded
    ISBuildIsoEntity = { setInfo = function(self, square, north, sprite, openSprite)
        self.openSprite = openSprite
        put(newObject(sprite, self.script), square.x, square.y, square.z).thump = true
    end }
end

function require(name)
    if loaded[name] ~= nil then return loaded[name] end
    if name == "Fluids/ISFluidContainer" then loaded[name] = true return true end
    assert(name:find("^Machinery/"), "沒預期的 require：" .. name)
    local path = SHARED .. name .. ".lua"
    local result = assert(load(U.readFile(path), "@" .. path))()
    loaded[name] = result == nil and true or result
    return loaded[name]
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

local PROPS = { "pickUpMoveableInternal", "pickUpMoveable", "placeMoveableInternal", "placeMoveable", "rotateMoveable" }
-- opts.patch=false 上游原樣；opts.mods、opts.server、opts.upstream=false；opts.gmd 存檔裡的 GlobalModData；opts.age 世界時間；
-- opts.before() 在 OnInitGlobalModData 前改環境
local G, upstreamExecute, upstreamProps
local function reset(opts)
    opts = opts or {}
    handlers, printed, loaded, squares, loadReg = {}, {}, {}, {}, {}
    gmd, worldAge, nextId, dropEntity = opts.gmd or {}, opts.age or 100, 1000, opts.dropEntity
    serverFlag = opts.server ~= false
    active = {}
    for _, id in ipairs(opts.mods or { "Machinery" }) do active[id] = true end
    Machinery, MSP_MachineryCommandGuard = nil, nil
    ComponentType = { Script = SCRIPT_TYPE, SpriteConfig = SPRITE_CONFIG }
    installProps()
    if opts.upstream ~= false then require("Machinery/Service") end
    if opts.patch ~= false then loadPatch() end
    if opts.before then opts.before() end
    upstreamExecute = Machinery and Machinery.Service and Machinery.Service.execute
    upstreamProps = { setInfo = ISBuildIsoEntity and ISBuildIsoEntity.setInfo }
    for _, name in ipairs(PROPS) do upstreamProps[name] = ISMoveableSpriteProps and ISMoveableSpriteProps[name] end
    fire("OnInitGlobalModData", false)
    G = MSP_MachineryCommandGuard
end
-- 七個函式都是原樣（缺的表不算）
local function untouched()
    local S, P, B = Machinery and Machinery.Service, ISMoveableSpriteProps, ISBuildIsoEntity
    if S and S.execute ~= upstreamExecute then return false end
    if B and B.setInfo ~= upstreamProps.setInfo then return false end
    for _, name in ipairs(PROPS) do if P and P[name] ~= upstreamProps[name] then return false end end
    return true
end

local GRINDER, GRINDER_ID = "industry_04_20", "benchGrinderStation"
local WHEEL, WHEEL_MAX = "Base.MachineryGrindingWheel", 400
-- 車床四個方向的格序（錨點第一格）；機器圖塊是 _0、_1、_3、_4、_8、_9、_11、_12
local LATHE_W = { "industry_03_2", "industry_03_1", "industry_03_0" }
local LATHE_N = { "industry_03_3", "industry_03_4", "industry_03_5" }
local LATHE_S = { "industry_03_8", "industry_03_9", "industry_03_10" }
local LATHE_E = { "industry_03_13", "industry_03_12", "industry_03_11" }
local TOOLING, TOOLING_TYPE, TOOLING_MAX = "latheTooling", "Base.MachineryLatheToolSet", 360

local function stateOf(o) local md = o.md.movableData return type(md) == "table" and md.Machinery or nil end
local function forge(o, state)
    o.md.movableData = o.md.movableData or {}
    o.md.movableData.Machinery = state
end
local function wheelState(condition)
    return { machineId = GRINDER_ID, parts = { grindingWheel = { itemType = WHEEL, condition = condition, maxCondition = WHEEL_MAX } } }
end
local function toolingState()
    return { parts = { [TOOLING] = { itemType = TOOLING_TYPE, condition = TOOLING_MAX, maxCondition = TOOLING_MAX } } }
end
local function keyOf(o, id) return o.sq.x .. "," .. o.sq.y .. "," .. o.sq.z .. "," .. id end
local function cmd(p, o, command, extra)
    local args = { x = o.sq.x, y = o.sq.y, z = o.sq.z, index = o:getObjectIndex() }
    for k, v in pairs(extra or {}) do args[k] = v end
    return Machinery.Service.execute(p, command, args)
end
local function install(p, o, partId, itemType)
    local it = p.inv:AddItem(itemType or WHEEL)
    return cmd(p, o, "installPart", { partId = partId or "grindingWheel", itemId = it.id })
end
local function removePart(p, o, partId) return cmd(p, o, "removePart", { partId = partId or "grindingWheel" }) end
local function size(t) local n = 0 for _ in pairs(t or {}) do n = n + 1 end return n end
local function ser(v)
    if type(v) ~= "table" then return tostring(v) end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = tostring(k) .. "=" .. ser(v[k]) end
    return "{" .. table.concat(out, ",") .. "}"
end
local function same(a, b) return ser(a) == ser(b) end
-- 沒有狀態，或上游 getState(create) 建的空狀態
local function emptyState(s) return not s or same(s, { machineId = s.machineId, parts = {} }) end
-- GlobalModData 存檔往返：只留字串、數字、布林、表（GlobalModData.save 用 KahluaTable.save）
local function scrub(v)
    if type(v) == "table" then
        local out = {}
        for k, x in pairs(v) do
            if type(k) == "string" or type(k) == "number" then out[k] = scrub(x) end
        end
        return out
    end
    if type(v) == "string" or type(v) == "number" or type(v) == "boolean" then return v end
    return nil
end
-- 名字以 machineId 開頭的第一個 entity 腳本（排序後），做出來的機器用
local function scriptFor(machineId)
    local names = {}
    for name, id in pairs(Machinery.Registry.entityToMachine) do if id == machineId then names[#names + 1] = name end end
    table.sort(names)
    return names[1]
end

-- 地圖上的車床（載入時登記）
local function lathe(sprites, x, y, dx, dy)
    local t = {}
    for i, spr in ipairs(sprites) do t[i] = loadObject(put(newObject(spr), x + (i - 1) * dx, y + (i - 1) * dy, 0)) end
    return t
end
-- 物件上帶刀具的格序（例 "2"、"2,3"）
local function toolings(objs)
    local at = {}
    for i, x in ipairs(objs) do
        local s = stateOf(x)
        if s and type(s.parts) == "table" and s.parts[TOOLING] then at[#at + 1] = i end
    end
    return table.concat(at, ",")
end
-- 各機器格依序拆刀具，回拆得下的格序（會拆掉）
local function extract(p, objs)
    local at = {}
    for i, x in ipairs(objs) do
        if Machinery.Registry.getForEntity(x) and removePart(p, x, TOOLING) == true then at[#at + 1] = i end
    end
    return table.concat(at, ",")
end
local function pickSingle(p, objs)
    ISMoveableSpriteProps.new({ isMultiSprite = true, isForceSingleItem = true, objects = objs }):pickUpMoveable(p, objs[1].sq, true, true)
    return p.inv.list[#p.inv.list]
end
local function placeAt(p, item, sprites, x, y, dx, dy)
    return ISMoveableSpriteProps.new({ isMultiSprite = #sprites > 1, isForceSingleItem = true })
        :placeMoveable(p, getSquare(x, y, 0), sprites, item, dx, dy)
end
local function rotate(p, objs, sprites, dx, dy)
    local orig = ISMoveableSpriteProps.new({ isMultiSprite = true, isForceSingleItem = true, objects = objs })
    local target = ISMoveableSpriteProps.new({ isMultiSprite = true, isForceSingleItem = true, sprites = sprites, dx = dx, dy = dy })
    target:rotateMoveable(p, objs[1].sq, orig)
    return target.placed
end
local function pickOne(p, o)
    ISMoveableSpriteProps.new({ objects = { o } }):pickUpMoveable(p, o.sq, true, true)
    return p.inv.list[#p.inv.list]
end

-- 上游原樣與補丁各跑一次的合法流程：裝、重裝、拆、再拆、未知指令、搬到別格再拆
local function legalTrace(patched)
    reset({ patch = patched })
    local p = newPlayer(0)
    local o = loadObject(put(newObject(GRINDER), 10, 10, 0))
    local t = {}
    -- 補丁固定回 4 個值、上游有的只回 1 個（呼叫端 ServerCommands.lua 照收 4 個）：統一記前 4 個
    local function rec(...) local a = { ... } for i = 1, 4 do a[i] = tostring(a[i]) end t[#t + 1] = table.concat(a, ",", 1, 4) end
    rec(install(p, o))
    rec(ser(stateOf(o)))
    rec(install(p, o))
    rec(removePart(p, o))
    rec(countType(p, WHEEL), ser(stateOf(o)))
    rec(removePart(p, o))
    rec(cmd(p, o, "probe"))
    rec(install(p, o))
    local moved = placeAt(p, pickOne(p, o), { GRINDER }, 12, 10)[1]
    rec(ser(stateOf(moved)))
    rec(removePart(p, moved))
    rec(removePart(p, moved))
    rec(countType(p, WHEEL))
    return table.concat(t, " | ")
end

-- 前提要的原始碼掃描（突變不影響，只掃一次）
local COMMON = ROOT .. "common/media/lua/"
local effective, listed = {}, U.listDirs("lua", { COMMON, LUA })
for _, base in ipairs({ COMMON, LUA }) do
    for _, rel in ipairs(listed[base] or {}) do effective[rel:lower()] = { rel = rel, path = base .. rel } end
end
-- 伺服器會跑的檔（shared、server）裡讀、寫或傳機器狀態的地方，記成「檔案|所在函式|寫法」
local STATE_PATTERNS = { "getState%(", "transmitModData%(", "transmitState%(", "movableData", "MOD_DATA_KEY" }
local stateSites, serverExecuteCall = {}, false
for _, f in pairs(effective) do
    if f.rel:find("^shared/") or f.rel:find("^server/") then
        local code = U.luaCode(U.readFile(f.path))
        local heads = {}
        for pos, name in code:gmatch("()function%s+([%w_%.:]+)%s*%(") do heads[#heads + 1] = { pos = pos, name = name } end
        local seen = {}
        for _, pattern in ipairs(STATE_PATTERNS) do
            local init = 1
            while true do
                local s, e = code:find(pattern, init)
                if not s then break end
                init = e + 1
                local fn = "<top>"
                for _, h in ipairs(heads) do if h.pos < s then fn = h.name end end
                local site = f.rel .. "|" .. fn .. "|" .. pattern:gsub("%%", "")
                if not seen[site] then seen[site] = true stateSites[#stateSites + 1] = site end
            end
        end
        if f.rel == "server/Machinery/ServerCommands.lua" then
            serverExecuteCall = code:find("Machinery.Service.execute(player, command, args or {})", 1, true) ~= nil
        end
    end
end
table.sort(stateSites)
local EXPECTED_STATE_SITES = {
    "shared/Machinery/Service.lua|<top>|MOD_DATA_KEY",
    "shared/Machinery/Service.lua|Service.getDrumUnits|getState(",
    "shared/Machinery/Service.lua|Service.getOperationStatus|getState(",
    "shared/Machinery/Service.lua|Service.getState|MOD_DATA_KEY",
    "shared/Machinery/Service.lua|Service.getState|getState(",
    "shared/Machinery/Service.lua|Service.getState|movableData",
    "shared/Machinery/Service.lua|installPart|getState(",
    "shared/Machinery/Service.lua|installPart|transmitState(",
    "shared/Machinery/Service.lua|operate|getState(",
    "shared/Machinery/Service.lua|operate|transmitState(",
    "shared/Machinery/Service.lua|removePart|getState(",
    "shared/Machinery/Service.lua|removePart|transmitState(",
    "shared/Machinery/Service.lua|transferPropane|getState(",
    "shared/Machinery/Service.lua|transferPropane|transmitState(",
    "shared/Machinery/Service.lua|transmitState|transmitModData(",
    "shared/Machinery/Service.lua|transmitState|transmitState(",
}
local serviceSrc = U.readFile(SHARED .. "Machinery/Service.lua")
local vanillaSrc = U.readFile(VANILLA)
local buildSrc = U.readFile(BUILD)
local function body(src, header)
    local s = src:find(header, 1, true)
    if not s then return "" end
    local e = src:find("\nfunction ", s + #header, true) or #src
    return src:sub(s, e)
end
local pickBody = body(vanillaSrc, "function ISMoveableSpriteProps:pickUpMoveableInternal(_character, _square, _object, _sprInstance, _spriteName, _createItem, _rotating)")
local pickUpBody = body(vanillaSrc, "function ISMoveableSpriteProps:pickUpMoveable(_character, _square, _createItem, _forceAllow)")
local placeBody = body(vanillaSrc, "function ISMoveableSpriteProps:placeMoveableInternal(_character, _square, _item, _spriteName)")
local placeMoveableBody = body(vanillaSrc, "function ISMoveableSpriteProps:placeMoveable(_character, _square, _origSpriteName, _forceAllow)")
local rotateBody = body(vanillaSrc, "function ISMoveableSpriteProps:rotateMoveable(_character, _square, _origSpriteName)")
local floorBody = body(vanillaSrc, "function ISMoveableSpriteProps:findInInventoryMultiSprite(_character, _spriteName)")
local setInfoBody = body(buildSrc, "function ISBuildIsoEntity:setInfo(square, north, sprite, openSprite)")
local function occurrences(src, text)
    local n, init = 0, 1
    while true do
        local s, e = src:find(text, init, true)
        if not s then return n end
        n, init = n + 1, e + 1
    end
end
local function at(src, text) return src:find(text, 1, true) or math.huge end

local function sawMoves()
    local blade, oil = "Base.MachineryBandsawBlade", "Base.MachineryMachineOil"
    local function turn(p, o, tile)
        local target = ISMoveableSpriteProps.new({ sprites = { tile } })
        target:rotateMoveable(p, o.sq, ISMoveableSpriteProps.new({ objects = { o } }))
        return target.placed
    end
    check("5b. 原版帶鋸四個朝向", size(baseSaw) == 4)
    for tile in pairs(baseSaw) do
        for _, part in ipairs({ "bandsawBlade", "lubricant" }) do
            reset()
            local p = newPlayer()
            local messages = {}
            local env = setmetatable({
                getPlayer = function() return p end,
                getText = function(key) return key end,
                HaloTextHelper = { addBadText = function(player, text)
                    if player == p then messages[#messages + 1] = text end
                end }
            }, { __index = _G })
            assert(load(U.readFile(LUA .. "client/Machinery/ClientCommands.lua"), "ClientCommands", "t", env))()
            function sendServerCommand(player, module, command, args)
                if player == p then fire("OnServerCommand", module, command, args) end
            end
            local label = "5b. " .. tile .. " " .. part
            local o = loadObject(put(newObject(tile), 22, 21, 0))
            local kind = part == "lubricant" and oil or blade
            local spare = p.inv:AddItem("Moveables." .. tile)
            local key = keyOf(o, "metalBandsaw")
            assert(install(p, o, part, kind))
            local before = copyTable(G.store.obj[key])
            o.md.movableData = nil
            ISMoveableSpriteProps.new({ objects = { o } }):pickUpMoveable(p, o.sq, true)
            check(label .. " 拒絕拿起、補回鏡像", o:getObjectIndex() == 0 and same(stateOf(o), before)
                and #p.inv.list == 1 and size(G.store.item) == 0)
            local dest = tile == "industry_02_267" and "industry_02_264" or "industry_02_267"
            local placed = turn(p, o, dest)
            check(label .. " 拒絕旋轉、同款備機未被消耗", not placed and #o.sq.objs == 1 and o.sq.objs[1] == o
                and p.inv.list[1] == spare and #p.inv.list == 1 and same(G.store.obj[key], before)
                and printedMatching("left over") == 0)
            check(label .. " 兩次都由上游顯示拆件提示", same(messages, { "IGUI_MSP_RemoveBandsawParts", "IGUI_MSP_RemoveBandsawParts" }))
            sendServerCommand = nil
            reset({ gmd = copyTable(gmd) })
            o = loadObject(put(o, 22, 21, 0))
            check(label .. " 重載後只拆回一份", same(G.store.obj[key], before) and removePart(p, o, part)
                and not removePart(p, o, part) and countType(p, kind) == 1)
            p.inv:Remove(spare)
            placed = turn(p, o, dest)
            check(label .. " 拆空可旋轉，仍是原版工作站", placed and placed[1].script == "MetalBandsaw"
                and not Machinery.Registry.getForEntity(placed[1]) and #p.inv.list == 1
                and printedMatching("action=rotate sprite=" .. dest .. " entity=MetalBandsaw queued=1 used=0 remaining=1 empty=1 parts=0 stock=0 other=0") == 1)
            local moved = placeAt(p, pickOne(p, placed[1]), { tile }, 24, 21)[1]
            check(label .. " 原版空機可搬動", moved.script == "MetalBandsaw" and printedMatching(LOG
                .. "dropped 1 machine records left over from one move action=place sprite=" .. tile .. " entity=MetalBandsaw") == 1)
        end
    end

    reset()
    local p = newPlayer()
    local mod = loadObject(put(newObject("machinery_metal_bandsaw_01_1", "MachineryMetalBandsaw"), 14, 11, 0))
    assert(install(p, mod, "bandsawBlade", blade))
    local moved = turn(p, mod, "machinery_metal_bandsaw_01_0")[1]
    moved = placeAt(p, pickOne(p, moved), { "machinery_metal_bandsaw_01_2" }, 16, 11)[1]
    check("5b. 自製帶鋸可帶件旋轉及搬動", removePart(p, moved, "bandsawBlade") and countType(p, blade) == 1
        and printedMatching("left over") == 0)
    local component = loadObject(put(newObject("industry_02_265", "MachineryMetalBandsaw"), 16, 12, 0))
    assert(install(p, component, "lubricant", oil))
    moved = placeAt(p, pickOne(p, component), { "industry_02_264" }, 16, 13)[1]
    check("5b. 能移轉元件的帶鋸不擋", removePart(p, moved, "lubricant") and countType(p, oil) == 1)

    local it = p.inv:AddItem("Moveables.test")
    G.store.item[it.id] = { false, false, { parts = {} }, { parts = { a = {} }, drumUnits = 1 },
        { propaneUnits = 3 }, { drumUnits = 0 }, { parts = { b = {} } }, { unrelated = "private" } }
    placeAt(p, it, { GRINDER, "unknown_tile" }, 32, 32, 1, 0)
    check("5c. 只分類未取用的紀錄；零件及正存量可重疊，不輸出私人內容", printed[#printed] == LOG
        .. "dropped 7 machine records left over from one move action=place sprite=other entity=none"
        .. " queued=8 used=1 remaining=7 empty=2 parts=2 stock=2 other=2")
end

local function suite()
    -- ===== 前提：上游與原版原樣 =====
    check("前提：isPlayerNear 仍不比樓層（上游修好時這段補丁要退場）",
        serviceSrc:find("return player and object and not player:getVehicle() and player:DistToProper(object) <= 4", 1, true) ~= nil)
    local exec = body(serviceSrc, "function Service.execute(player, command, args)")
    check("前提：Service.execute 從 args 找物件、用 Registry.getForEntity 認機器、isPlayerNear 回 TooFar",
        exec:find("local object = Service.getObjectFromArgs(args)", 1, true) ~= nil
        and exec:find("local machine = Machinery.Registry.getForEntity(object)", 1, true) ~= nil
        and exec:find('if not Service.isPlayerNear(player, object) then return false, "IGUI_Machinery_Error_TooFar" end', 1, true) ~= nil)
    check("前提：伺服器指令在呼叫當下查 Machinery.Service.execute（ServerCommands.lua）", serverExecuteCall)
    local sitesOk = #stateSites == #EXPECTED_STATE_SITES
    for i, s in ipairs(EXPECTED_STATE_SITES) do if stateSites[i] ~= s then sitesOk = false end end
    check("前提：伺服器端讀、寫、傳機器狀態的地方只在已知的函式（新的寫入會被補丁當成偽造還原）"
        .. (sitesOk and "" or "（現在：" .. table.concat(stateSites, "；") .. "）"), sitesOk)
    check("前提：原版拿起先把元件移到物品，再複製 movableData、移除物件，回傳 item",
        at(pickBody, "GameEntityFactory.TransferComponents(_object, item);") < at(pickBody, "item:getModData().movableData = copyTable(_object:getModData().movableData)")
        and at(pickBody, "item:getModData().movableData = copyTable(_object:getModData().movableData)") < at(pickBody, "_square:transmitRemoveItemFromSquare(_object)")
        and pickBody:find("return item;", 1, true) ~= nil and pickBody:find("self:doBreakTest(_character)", 1, true) ~= nil)
    check("前提：原版拿起移除物件前都觸發 OnObjectAboutToBeRemoved（窗戶除外）",
        occurrences(pickBody, "_square:transmitRemoveItemFromSquare(_object)") == occurrences(pickBody, 'triggerEvent("OnObjectAboutToBeRemoved", _object)') + 1)
    check("前提：原版拿起 IsoThumpable 改存整份物件 modData（不寫最上層 movableData）、多格單一物品另存點的那格",
        at(pickBody, 'if instanceof(_object, "IsoThumpable") then') < at(pickBody, "self:saveThumpableParameters(item:getModData(), _object);")
        and pickUpBody:find("self:saveThumpableParameters(item:getModData(), obj);", 1, true) ~= nil
        and vanillaSrc:find("_table.modData = copyTable(_object:getModData())", 1, true) ~= nil)
    check("前提：原版多格拿起照 getSpriteGridInfo 逐格呼叫 pickUpMoveableInternal，單一物品另做一件錨點物品放進背包",
        pickUpBody:find("local sgrid = self:getSpriteGridInfo(_square, true);", 1, true) ~= nil
        and pickUpBody:find("table.insert(items, self:pickUpMoveableInternal(", 1, true) ~= nil
        and pickUpBody:find("local createItem = _createItem and not self.isForceSingleItem;", 1, true) ~= nil
        and pickUpBody:find("local item = self:instanceItem(spriteGrid:getAnchorSprite():getName());", 1, true) ~= nil
        and pickUpBody:find("_character:getInventory():AddItem(item);", 1, true) ~= nil)
    check("前提：原版放下還原 modData.modData、複製 movableData，沒有 movableData 時抄物品 modData 的每個鍵，回傳 obj",
        placeBody:find("obj:getModData().movableData = copyTable(_item:getModData().movableData);", 1, true) ~= nil
        and placeBody:find("self:restoreThumpableParameters(_item:getModData(), obj)", 1, true) ~= nil
        and placeBody:find("if obj and _item and _item:hasModData() and _item:getModData().movableData == nil then", 1, true) ~= nil
        and vanillaSrc:find("obj:getModData()[key] = value", 1, true) ~= nil
        and placeBody:find("return obj", 1, true) ~= nil)
    check("前提：原版放下時物品沒有元件就照圖塊的 EntityScriptName 建 entity，有就把元件移到物件（假引擎照這個建 entity）",
        at(placeBody, "if obj and not _item:hasComponents() then") < at(placeBody, "GameEntityFactory.CreateIsoEntityFromCellLoading(obj)")
        and at(placeBody, "GameEntityFactory.CreateIsoEntityFromCellLoading(obj)") < at(placeBody, "GameEntityFactory.TransferComponents(_item, obj);")
        and placeBody:find("GameEntityFactory.TransferComponents(_item, obj);", 1, true) ~= nil)
    check("前提：原版多格單一物品放下只有錨點拿真物品、只從背包移除；物品可能從地上找來",
        placeMoveableBody:find("gridItem = item;", 1, true) ~= nil
        and placeMoveableBody:find("_character:getInventory():Remove(item);", 1, true) ~= nil
        and floorBody:find('return item, "floor";', 1, true) ~= nil)
    check("前提：原版單格旋轉先拿起再用同一個 self 放下",
        at(rotateBody, "origProps:pickUpMoveable(_character, _square, true, true)") < at(rotateBody, "self:placeMoveable(_character, _square, _origSpriteName, true)")
        and rotateBody:find("self:placeMoveable(_character, _square, _origSpriteName, true)", 1, true) ~= nil)
    check("前提：原版多格旋轉拿起不建物品、照新方向格序把暫時物品逐格放回",
        rotateBody:find("local items = origProps:pickUpMoveable(_character, _square, false, true);", 1, true) ~= nil
        and rotateBody:find("self:placeMoveableInternal(_character, gridMember.square, items[i], gridMember.sprite:getName())", 1, true) ~= nil)
    check("前提：原版做出 entity 物件後只 AddSpecialObject，不觸發 OnObjectAdded",
        setInfoBody:find("square:AddSpecialObject(thumpable, replacedObjectIndex);", 1, true) ~= nil
        and setInfoBody:find("OnObjectAdded", 1, true) == nil)

    local A = legalTrace(false)
    local p, o, ok, err
    reset({ patch = false })
    p = newPlayer(0)
    o = loadObject(put(newObject(GRINDER), 10, 10, 0))
    forge(o, wheelState(WHEEL_MAX))
    ok = removePart(p, o)
    check("前提：上游原樣，物件上的狀態照單全收（removePart 成功）", ok == true and countType(p, WHEEL) == 1)
    p.z = 1
    ok = install(p, o)
    check("前提：上游原樣，樓上的玩家也能操作", ok == true)
    check("上游原樣不印本補丁的 log", #printed == 0)

    -- ===== 1. 合法流程與上游逐值相同、沒有 log =====
    local B = legalTrace(true)
    check("1. 合法的裝、拆、搬運：每一步結果與上游原樣相同" .. (A == B and "" or "（上游 " .. A .. "；補丁 " .. B .. "）"), A == B)
    check("1. 合法流程不印 installed 以外的 log", #printed == 1 and printedMatching(LOG .. "installed") == 1)

    -- ===== 2. 載入後偽造物件狀態 =====
    reset()
    p = newPlayer(0)
    o = loadObject(put(newObject(GRINDER), 10, 10, 0))
    check("2. 載入時記一份（地圖機器沒有狀態記成 false）", G.store.obj[keyOf(o, GRINDER_ID)] == false)
    forge(o, wheelState(WHEEL_MAX))
    ok, err = removePart(p, o)
    check("2. 偽造後 removePart：回 NoPartInstalled、背包沒多零件",
        ok == false and err == "IGUI_Machinery_Error_NoPartInstalled" and countType(p, WHEEL) == 0)
    check("2. 物件狀態寫回紀錄（上游 removePart 再建空狀態）並 transmitModData、紀錄沒有零件",
        emptyState(stateOf(o)) and o.transmits >= 1 and emptyState(G.store.obj[keyOf(o, GRINDER_ID)]))
    check("2. 印一行 restored", printedMatching(LOG .. "restored recorded state at 10,10,0," .. GRINDER_ID .. " for tester (1 total)") == 1)
    forge(o, wheelState(WHEEL_MAX))
    removePart(p, o)
    check("2. 同一個玩家第 2 次不再印", printedMatching(LOG .. "restored") == 1 and G.counts["state|tester"] == 2)

    -- ===== 3. 偽造 condition、propaneUnits、drumUnits =====
    o = loadObject(put(newObject(GRINDER), 11, 10, 0))
    local w = p.inv:AddItem(WHEEL)
    w.md.MachineryRemaining, w.md.MachineryCapacity = 100, WHEEL_MAX
    cmd(p, o, "installPart", { partId = "grindingWheel", itemId = w.id })
    forge(o, wheelState(WHEEL_MAX))
    ok = removePart(p, o)
    local back = p.inv.list[#p.inv.list]
    check("3. 偽造 condition：拆下的零件剩紀錄裡的 100", ok == true and back.type == WHEEL and back.md.MachineryRemaining == 100)
    for _, case in ipairs({ { "propaneStorage", "propaneUnits" }, { "concreteMixer", "drumUnits" } }) do
        local script = scriptFor(case[1])
        local m = loadObject(put(newObject("craft_" .. script .. "_0", script), 20, 20, 0))
        local key = keyOf(m, case[1])
        local recBefore = G.store.obj[key]
        forge(m, { machineId = case[1], parts = {}, [case[2]] = 999 })
        ok, err = cmd(p, m, "probe")
        check("3. 偽造 " .. case[2] .. "（" .. script .. "，做出來的機器）：交給上游前寫回紀錄",
            recBefore == false and err == "IGUI_Machinery_Error_InvalidCommand" and stateOf(m) == nil and G.store.obj[key] == false)
        removeObject(m)
    end

    -- ===== 4. 樓層與距離 =====
    reset()
    p = newPlayer(1)
    o = loadObject(put(newObject(GRINDER), 10, 10, 0))
    ok, err = install(p, o)
    check("4. 玩家 z=1、機器 z=0：回 TooFar、零件沒裝", ok == false and err == "IGUI_Machinery_Error_TooFar" and stateOf(o) == nil)
    check("4. 印一行 another floor", printedMatching(LOG .. "rejected a command from another floor at 10,10,0," .. GRINDER_ID) == 1)
    p.z = 0.5
    check("4. 玩家 z=0.5（樓梯上）、機器 z=0：放行", install(p, o) == true)
    local low = loadObject(put(newObject(GRINDER), 10, 10, -1))
    p.z = -0.5
    check("4. 玩家 z=-0.5、機器 z=-1（地下室）：放行", install(p, low) == true)
    p.z = 0
    o = put(newObject(GRINDER), 11, 10, 0) -- 沒經過載入登記
    forge(o, wheelState(WHEEL_MAX))
    p.dist = 10
    ok, err = removePart(p, o)
    check("4. 同一層但太遠：交給上游回 TooFar，不收下、不同步、不記次數",
        ok == false and err == "IGUI_Machinery_Error_TooFar" and G.store.obj[keyOf(o, GRINDER_ID)] == nil
        and o.transmits == 0 and G.counts["unrecorded|tester"] == nil)
    p.dist = nil

    -- ===== 5. 單格搬運 =====
    reset()
    p = newPlayer(0)
    o = loadObject(put(newObject(GRINDER), 10, 10, 0))
    local oldKey = keyOf(o, GRINDER_ID)
    local item = pickOne(p, o)
    check("5. 拿起：紀錄跟著物品（一筆）、舊位置紀錄刪掉", same(G.store.item[item.id], { false }) and G.store.obj[oldKey] == nil)
    item.md.movableData = { Machinery = wheelState(WHEEL_MAX) }
    local moved = placeAt(p, item, { GRINDER }, 12, 10)[1]
    check("5. 偽造物品後放下：新物件照紀錄（沒有零件）、transmitModData、物品紀錄清掉",
        stateOf(moved) == nil and moved.transmits >= 1 and G.store.item[item.id] == nil and G.store.obj[keyOf(moved, GRINDER_ID)] == false)
    ok, err = removePart(p, moved)
    check("5. 放下後拆不出零件", ok == false and err == "IGUI_Machinery_Error_NoPartInstalled" and countType(p, WHEEL) == 0)
    install(p, moved)
    item = pickOne(p, moved)
    item.md.modData.movableData.Machinery.parts.grindingWheel.condition = 1 -- 放下的是 IsoThumpable：狀態在 modData.modData
    moved = placeAt(p, item, { GRINDER }, 14, 10)[1]
    check("5. 合法搬運：零件跟著走、condition 照紀錄", same(stateOf(moved), wheelState(WHEEL_MAX)))
    stateOf(moved).parts.grindingWheel.condition = 3
    check("5. 放下時寫回物件的是複本（再改物件不動紀錄）", G.store.obj[keyOf(moved, GRINDER_ID)].parts.grindingWheel.condition == WHEEL_MAX)
    stateOf(moved).parts.grindingWheel.condition = WHEEL_MAX
    local first = removePart(p, moved)
    ok, err = removePart(p, moved)
    check("5. 零件只拆得出一份", first == true and ok == false and countType(p, WHEEL) == 1)

    sawMoves()

    -- ===== 6. 沒紀錄的物品與物件：記成沒有狀態 =====
    reset()
    p = newPlayer(0)
    item = p.inv:AddItem("Moveables." .. GRINDER)
    item.md.movableData = { Machinery = wheelState(WHEEL_MAX) }
    moved = placeAt(p, item, { GRINDER }, 10, 10)[1]
    check("6. 沒紀錄、帶狀態的物品（補丁前拿起或偽造）：放下記成沒有狀態、拿掉物件上的狀態並同步",
        stateOf(moved) == nil and G.store.obj[keyOf(moved, GRINDER_ID)] == false and moved.transmits == 1)
    check("6. 印一行 ignored", printedMatching(LOG .. "ignored unrecorded state at 10,10,0," .. GRINDER_ID .. " for tester (1 total)") == 1)
    ok, err = removePart(p, moved)
    check("6. 放下後拆不出零件", ok == false and err == "IGUI_Machinery_Error_NoPartInstalled" and countType(p, WHEEL) == 0)
    o = put(newObject(GRINDER), 11, 10, 0) -- 沒經過載入登記
    forge(o, wheelState(WHEEL_MAX))
    ok, err = removePart(p, o)
    check("6. 沒紀錄的物件：第一次指令不照物件收下（記成沒有狀態），和物品共用 ignored 的次數",
        ok == false and err == "IGUI_Machinery_Error_NoPartInstalled" and countType(p, WHEEL) == 0
        and G.store.obj[keyOf(o, GRINDER_ID)] == false and G.counts["unrecorded|tester"] == 2)
    item = p.inv:AddItem("Moveables." .. GRINDER)
    printed = {}
    moved = placeAt(p, item, { GRINDER }, 12, 10)[1]
    check("6. 沒有狀態的物品放下不印 log、不算次數", G.store.obj[keyOf(moved, GRINDER_ID)] == false and #printed == 0
        and G.counts["unrecorded|tester"] == 2)
    item = p.inv:AddItem("Moveables." .. GRINDER)
    item.md.movableData = { Machinery = { machineId = GRINDER_ID, parts = {} } } -- 上游 getState(create) 建的空狀態
    moved = placeAt(p, item, { GRINDER }, 14, 10)[1]
    check("6. 物品上是空狀態：記成 false（不是空表）、不印 log、不算次數", G.store.obj[keyOf(moved, GRINDER_ID)] == false
        and #printed == 0 and G.counts["unrecorded|tester"] == 2)

    -- ===== 7. 多格單一物品（車床）=====
    reset()
    p = newPlayer(0)
    local W = lathe(LATHE_W, 20, 20, 0, 1)
    local LATHE_ID = Machinery.Registry.getForEntity(W[3]).id
    check("7. 前提：車床 W 向錨點不是機器圖塊、另兩格是",
        Machinery.Registry.getForEntity(W[1]) == nil and Machinery.Registry.getForEntity(W[2]) ~= nil)
    check("7. 車床裝刀具", install(p, W[3], TOOLING, TOOLING_TYPE) == true)
    -- 另一格機器裝了又拆：上游留下空狀態，紀錄記成 false（不是空表）
    check("7. 另一格裝了又拆", install(p, W[2], TOOLING, TOOLING_TYPE) == true and removePart(p, W[2], TOOLING) == true)
    local base = countType(p, TOOLING_TYPE)
    p.inv:AddItem("Moveables." .. GRINDER) -- 背包原本就有別的家具物品
    p.inv:AddItem("Moveables." .. LATHE_W[1]) -- 和要拿起的車床同圖塊的舊物品
    local single = pickSingle(p, W)
    local bundle = G.store.item[single.id]
    check("7. 拿成單一物品：三格（錨點放下後也是機器）的紀錄照格序掛在背包新增的那一件、舊位置紀錄刪掉",
        single.type == "Moveables." .. LATHE_W[1] and type(bundle) == "table" and #bundle == 3 and bundle[1] == false
        and bundle[2] == false and bundle[3] and bundle[3].parts[TOOLING] ~= nil and size(G.store.item) == 1
        and G.store.obj[keyOf(W[3], LATHE_ID)] == nil and G.store.obj[keyOf(W[2], LATHE_ID)] == nil)
    check("7. 物品帶鏡像：movableData 是第一筆有狀態的紀錄、不寫整串",
        stateOf(single) ~= nil and stateOf(single).parts[TOOLING] ~= nil and single.md[TAG] == nil)
    local N = placeAt(p, single, LATHE_N, 30, 30, 1, 0)
    check("7. N 向放下：三格都是機器，紀錄照格序給 _3、_4、_5，刀具在 _5、物品紀錄清空", toolings(N) == "3" and size(G.store.item) == 0)
    local W2 = placeAt(p, pickSingle(p, N), LATHE_W, 40, 40, 0, 1)
    check("7. 再搬成 W 向：刀具回到 _0、錨點沒有機器狀態", toolings(W2) == "3" and stateOf(W2[1]) == nil)
    check("7. 搬兩次後刀具只拆得出一份", extract(p, W2) == "3" and countType(p, TOOLING_TYPE) == base + 1)
    local T = lathe(LATHE_W, 50, 50, 0, 1)
    install(p, T[2], TOOLING, TOOLING_TYPE)
    install(p, T[3], TOOLING, TOOLING_TYPE)
    check("7. 兩格機器都有刀具：搬完兩格都還在", extract(p, placeAt(p, pickSingle(p, T), LATHE_W, 60, 50, 0, 1)) == "2,3")
    local F = lathe(LATHE_W, 70, 70, 0, 1)
    forge(F[2], toolingState())
    forge(F[3], toolingState())
    check("7. 多格拿起前偽造機器格（專用服第一格移除時整組先移除）：放下後不帶刀具",
        extract(p, placeAt(p, pickSingle(p, F), LATHE_N, 80, 70, 1, 0)) == "")
    local legacy = p.inv:AddItem("Moveables." .. LATHE_W[1])
    legacy.md.movableData = { Machinery = toolingState() }
    local LW = placeAt(p, legacy, LATHE_W, 90, 90, 0, 1)
    check("7. 沒紀錄、帶刀具的 W 向車床物品：放下後三格都是機器、都不帶刀具，錨點印 ignored",
        toolings(LW) == "" and printedMatching(LOG .. "ignored unrecorded state at 90,90,0," .. LATHE_ID) == 1)

    -- ===== 7b. 從地上放下 =====
    local FN = lathe(LATHE_N, 100, 100, 1, 0)
    install(p, FN[1], TOOLING, TOOLING_TYPE)
    single = pickSingle(p, FN)
    single.md[TAG] = { toolingState() } -- 舊版補丁寫的整串鏡像
    p.inv:Remove(single)
    getSquare(100, 101, 0):AddWorldInventoryItem(single)
    local F1 = placeAt(p, single, LATHE_N, 100, 102, 1, 0)
    check("7b. 從地上放下（原版只從背包移除）：刀具在錨點、地上那件留空紀錄",
        toolings(F1) == "1" and same(G.store.item[single.id], {}))
    local F2 = placeAt(p, single, LATHE_N, 100, 104, 1, 0)
    check("7b. 同一件再放一次：不照物品上的鏡像收下、拆不出刀具", extract(p, F2) == "")
    check("7b. 地上那件的鏡像拿掉了", single.md[TAG] == nil and stateOf(single) == nil)
    local leg = newItem("Moveables." .. LATHE_N[1])
    leg.md.movableData = { Machinery = toolingState() }
    leg.md[TAG] = { toolingState() }
    getSquare(140, 141, 0):AddWorldInventoryItem(leg)
    local L1 = placeAt(p, leg, LATHE_N, 140, 142, 1, 0)
    local L2 = placeAt(p, leg, LATHE_N, 140, 144, 1, 0)
    check("7b. 地上的舊物品（沒有紀錄、帶鏡像）放下後還在：兩次都不帶刀具，物品照舊沒有紀錄",
        toolings(L1) == "" and G.store.item[leg.id] == nil and extract(p, L2) == "")

    -- ===== 7c. 旋轉 =====
    reset()
    p = newPlayer(0)
    W = lathe(LATHE_W, 20, 20, 0, 1)
    install(p, W[3], TOOLING, TOOLING_TYPE)
    forge(W[1], toolingState()) -- 非機器錨點
    forge(W[2], toolingState()) -- 機器格，紀錄是沒有狀態
    N = rotate(p, W, LATHE_N, 1, 0)
    check("7c. 旋轉 W→N：刀具照格序到 _5、偽造的兩格沒帶過去並同步、沒有剩下的紀錄",
        toolings(N) == "3" and stateOf(N[1]) == nil and N[1].transmits >= 1 and stateOf(N[2]) == nil
        and size(G.store.item) == 0 and printedMatching("left over") == 0)
    W2 = rotate(p, N, LATHE_W, 0, 1)
    check("7c. 再轉回 W：刀具回到 _0、只拆得出一份", toolings(W2) == "3" and extract(p, W2) == "3")
    local E = lathe(LATHE_E, 120, 120, 0, 1)
    install(p, E[3], TOOLING, TOOLING_TYPE)
    local S = rotate(p, E, LATHE_S, 0, 1)
    check("7c. 旋轉 E→S：_11 的刀具照格序到 _10", toolings(S) == "3")
    local fresh = p.inv:AddItem("Moveables." .. LATHE_W[1])
    check("7c. 旋轉後再放一台新車床：不帶任何刀具", extract(p, placeAt(p, fresh, LATHE_W, 130, 130, 0, 1)) == "")
    local RW = lathe(LATHE_W, 150, 150, 0, 1)
    install(p, RW[3], TOOLING, TOOLING_TYPE)
    local base = nextId -- 三個暫時物品接著拿 base+1..base+3，先讓別件物品的紀錄佔住這些 ID
    for i = 1, 3 do G.store.item[base + i] = { toolingState() } end
    local okRot, RN = pcall(rotate, p, RW, LATHE_N, 1, 0)
    check("7c. 暫時物品的 ID 撞到別件物品的紀錄：旋轉照格序、那些紀錄不動",
        okRot and toolings(RN) == "3" and same(G.store.item[base + 1], { toolingState() })
        and same(G.store.item[base + 2], { toolingState() }) and same(G.store.item[base + 3], { toolingState() }))

    -- ===== 7d. 拿起時背包多出別的物品 =====
    reset()
    p = newPlayer(0)
    N = lathe(LATHE_N, 20, 20, 1, 0)
    install(p, N[1], TOOLING, TOOLING_TYPE)
    local extraType = "Moveables.other_0"
    Events.OnObjectAboutToBeRemoved.Add(function()
        if extraType then p.inv:AddItem(extraType) extraType = nil end
    end)
    single = pickSingle(p, N)
    check("7d. 拿起時背包另外多出別的家具：紀錄照樣掛在錨點圖塊的那一件",
        single.type == "Moveables." .. LATHE_N[1] and G.store.item[single.id] and #G.store.item[single.id] == 3
        and printedMatching(LOG .. "could not tell") == 0)
    N = lathe(LATHE_N, 30, 20, 1, 0)
    install(p, N[1], TOOLING, TOOLING_TYPE)
    extraType = "Moveables." .. LATHE_N[1]
    local before7d = size(G.store.item)
    pickSingle(p, N)
    check("7d. 多出兩件錨點圖塊的物品：分不出，紀錄丟掉、印一行",
        size(G.store.item) == before7d and printedMatching(LOG .. "could not tell") == 1)

    -- ===== 8. 搬壞 =====
    reset()
    p = newPlayer(0)
    o = loadObject(put(newObject(GRINDER), 10, 10, 0))
    install(p, o)
    oldKey = keyOf(o, GRINDER_ID)
    -- 第 4 個參數 _forceAllow 會當成 _rotating 傳下去（ISMoveableSpriteProps.lua:1299），為真時不做摔壞判定
    ISMoveableSpriteProps.new({ objects = { o }, breaks = true }):pickUpMoveable(p, o.sq, true, false)
    check("8. 拿起時摔壞：舊紀錄刪掉、不留物品紀錄", G.store.obj[oldKey] == nil and size(G.store.item) == 0)

    -- ===== 9. 拆毀事件 =====
    o = loadObject(put(newObject(GRINDER), 11, 10, 0))
    local chair = loadObject(put(newObject("furniture_seating_indoor_01_0"), 12, 10, 0))
    local before = size(G.store.obj)
    triggerEvent("OnObjectAboutToBeRemoved", chair)
    check("9. 非機器物件移除不動紀錄", size(G.store.obj) == before)
    triggerEvent("OnObjectAboutToBeRemoved", o)
    check("9. 機器移除時刪紀錄", G.store.obj[keyOf(o, GRINDER_ID)] == nil and size(G.store.obj) == before - 1)

    -- ===== 10. 存檔往返 =====
    reset()
    p = newPlayer(0)
    local o2 = loadObject(put(newObject(GRINDER), 11, 10, 0))
    o = loadObject(put(newObject(GRINDER), 10, 10, 0))
    w = p.inv:AddItem(WHEEL)
    -- 帶小數的 condition（12.5／400 是二進位整除，上游換算後還是 12.5）
    w.md.MachineryRemaining, w.md.MachineryCapacity = 12.5, WHEEL_MAX
    cmd(p, o, "installPart", { partId = "grindingWheel", itemId = w.id })
    forge(o2, wheelState(WHEEL_MAX)) -- 偽造後沒再下指令就存檔
    local saved, savedMd, savedMd2 = scrub(gmd[TAG]), scrub(o.md), scrub(o2.md)
    reset({ gmd = { [TAG] = saved }, age = 100 })
    p = newPlayer(0)
    o2 = put(newObject(GRINDER), 11, 10, 0)
    o2.md = savedMd2
    loadObject(o2)
    o = put(newObject(GRINDER), 10, 10, 0)
    o.md = savedMd
    loadObject(o)
    ok = removePart(p, o)
    check("10. 存檔往返後不誤判（不還原、不印 restored）、零件拆得下來",
        ok == true and printedMatching(LOG .. "restored") == 0 and p.inv.list[1].md.MachineryRemaining == 12.5)
    ok, err = removePart(p, o2)
    check("10. 存檔前偽造、重開後載入不蓋掉紀錄：拆不出零件",
        ok == false and err == "IGUI_Machinery_Error_NoPartInstalled" and countType(p, WHEEL) == 1)

    -- ===== 11. 心跳與紀錄表 =====
    reset({ gmd = { [TAG] = { obj = { ["1,1,0," .. GRINDER_ID] = false }, item = { [5] = { false } }, chunk = { ["0,0"] = "1" }, seen = 98.9 } }, age = 100 })
    check("11. 和存檔的世界時間差超過 1 小時：紀錄與區塊記號清空、印一行",
        size(G.store.obj) == 0 and size(G.store.item) == 0 and size(G.store.chunk) == 0
        and printedMatching(LOG .. "records were not kept") == 1 and G.store.seen == 100)
    reset({ gmd = { [TAG] = { obj = { ["1,1,0," .. GRINDER_ID] = false }, item = {}, seen = "x" } }, age = 100 })
    check("11. seen 不是數字：紀錄作廢", size(G.store.obj) == 0 and printedMatching(LOG .. "records were not kept") == 1)
    reset({ gmd = { [TAG] = { obj = { ["1,1,0," .. GRINDER_ID] = false }, item = {}, seen = 99.5 } }, age = 100 })
    check("11. 差 1 小時以內：紀錄保留", size(G.store.obj) == 1 and printedMatching(LOG .. "records were not kept") == 0)
    gmd[TAG] = {}
    fire("OnReceiveGlobalModData", "OtherTag", {})
    check("11. 收到別的 tag 不動", gmd[TAG] ~= G.store and printedMatching(LOG .. "records were replaced") == 0)
    fire("OnReceiveGlobalModData", TAG, {})
    check("11. 收到這個 tag 時紀錄表被換掉：立刻放回、印一行", gmd[TAG] == G.store and printedMatching(LOG .. "records were replaced") == 1)
    worldAge = 100.25
    gmd[TAG] = {}
    fire("EveryOneMinute")
    check("11. 心跳（每遊戲分鐘）：紀錄表被換掉時放回、印一行、更新時間",
        gmd[TAG] == G.store and printedMatching(LOG .. "records were replaced") == 2 and G.store.seen == 100.25)
    fire("EveryOneMinute")
    check("11. 表沒被換掉時不印", printedMatching(LOG .. "records were replaced") == 2)

    -- ===== 12. 上游丟錯 =====
    reset()
    p = newPlayer(0)
    o = loadObject(put(newObject(GRINDER), 10, 10, 0))
    -- 上游先改狀態（裝上零件、拿走物品）才丟錯（Service.lua installPart 的 onInstalled）
    Machinery.Registry.machines[GRINDER_ID].parts.grindingWheel.onInstalled = function() rawError("boom from upstream") end
    local levels = {}
    -- 模擬 Kahlua：pcall 失敗回 false、訊息、堆疊、例外；error 第二參數是堆疊字串（patches.md）
    pcall = function(f, ...)
        local r = table.pack(rawPcall(f, ...))
        if not r[1] then return false, r[2], "TRACE", "EXCEPTION" end
        return table.unpack(r, 1, r.n)
    end
    error = function(msg, level) levels[#levels + 1] = level rawError(msg, 0) end
    local okCall, msg = rawPcall(install, p, o)
    pcall, error = rawPcall, rawError
    check("12. 上游丟的錯原樣丟出、帶上游的堆疊",
        not okCall and tostring(msg):find("boom from upstream", 1, true) ~= nil and levels[1] == "TRACE")
    check("12. 出錯時紀錄照抄物件當下狀態（零件已裝上）", same(G.store.obj[keyOf(o, GRINDER_ID)], stateOf(o))
        and stateOf(o) ~= nil and stateOf(o).parts.grindingWheel ~= nil and countType(p, WHEEL) == 0)

    -- ===== 13. 安裝 =====
    reset()
    local wrapped = Machinery.Service.execute == G.wrapper.execute and G.original.execute == upstreamExecute
        and ISBuildIsoEntity.setInfo == G.wrapper.setInfo and G.original.setInfo == upstreamProps.setInfo
    for _, name in ipairs(PROPS) do
        wrapped = wrapped and ISMoveableSpriteProps[name] == G.wrapper[name] and G.original[name] == upstreamProps[name]
    end
    check("13. 換上七個包裝、original 是原函式", wrapped and size(G.original) == 7)
    local reg = loadReg[GRINDER]
    local craftName = "craft_" .. scriptFor(GRINDER_ID) .. "_1"
    check("13. 載入圖塊：地圖機器與 entity 腳本 SpriteConfig 的圖塊（含車床錨點、鋸台側面）都登記、優先度不是 5、1 或 27893、entity 腳本都找得到",
        reg and loadReg[craftName] and loadReg[LATHE_W[2]] and loadReg[LATHE_W[1]] and loadReg["machinery_table_saws_01_5"]
        and loadReg["craft_SomeOtherEntity_0"] == nil
        and reg.priority ~= 5 and reg.priority ~= 1 and G.unresolved == 0 and G.loadSprites == size(loadReg)
        -- 大型丙烷儲罐的圖塊 Arcadia 丙烷 MOD 也登記（優先度 27893），同優先度會蓋掉它的補充站
        and loadReg["industry_02_64"] and loadReg["industry_02_66"] and loadReg["industry_02_281"] and reg.priority ~= 27893)
    check("13. 印一行 installed（含圖塊數、0 個找不到）",
        printedMatching(LOG .. "installed (" .. G.loadSprites .. " load sprites, 0 entity scripts unresolved)") == 1 and #printed == 1)
    check("13. 註冊區塊載入、移除、收到 GlobalModData 與心跳事件各一次",
        count("LoadChunk") == 1 and count("OnObjectAboutToBeRemoved") == 1 and count("OnReceiveGlobalModData") == 1
        and count("EveryOneMinute") == 1)
    fire("OnInitGlobalModData", false)
    check("13. 再觸發不重包、不再印", Machinery.Service.execute == G.wrapper.execute and G.original.execute == upstreamExecute
        and printedMatching(LOG .. "installed") == 1 and count("EveryOneMinute") == 1 and count("LoadChunk") == 1)
    reset({ dropEntity = scriptFor(GRINDER_ID) })
    check("13. 找不到的 entity 腳本記數、印在 installed 那行", G.unresolved == 1 and printedMatching("1 entity scripts unresolved") == 1)
    reset({ mods = { "\\Machinery" } })
    check("13. mod id 帶 \\ 前綴也會裝", G ~= nil and printedMatching(LOG .. "installed") == 1)
    reset({ mods = {}, upstream = false })
    check("13. 沒有 Machinery：不註冊事件、不設全域、不印 log", count("OnInitGlobalModData") == 0 and G == nil and #printed == 0)
    reset({ server = false })
    check("13. 不是伺服器（單機、客戶端）：不註冊事件、不設全域、不印 log",
        count("OnInitGlobalModData") == 0 and G == nil and #printed == 0)
    local missing = {
        { "Machinery.Service", function() Machinery.Service = nil end },
        { "ISMoveableSpriteProps", function() ISMoveableSpriteProps = nil end },
        { "ISBuildIsoEntity", function() ISBuildIsoEntity = nil end },
        { "Machinery.Service.execute", function() Machinery.Service.execute = nil end },
        { "Machinery.Service.getState", function() Machinery.Service.getState = nil end },
        { "Machinery.Service.getObjectFromArgs", function() Machinery.Service.getObjectFromArgs = nil end },
        { "Machinery.Service.isPlayerNear", function() Machinery.Service.isPlayerNear = nil end },
        { "Machinery.Service.MOD_DATA_KEY", function() Machinery.Service.MOD_DATA_KEY = nil end },
        { "Machinery.Registry.getForEntity", function() Machinery.Registry.getForEntity = nil end },
        { "Machinery.Registry.spriteToMachine", function() Machinery.Registry.spriteToMachine = nil end },
        { "Machinery.Registry.entityToMachine", function() Machinery.Registry.entityToMachine = nil end },
        { "pickUpMoveableInternal", function() ISMoveableSpriteProps.pickUpMoveableInternal = nil end },
        { "pickUpMoveable", function() ISMoveableSpriteProps.pickUpMoveable = nil end },
        { "placeMoveableInternal", function() ISMoveableSpriteProps.placeMoveableInternal = nil end },
        { "placeMoveable", function() ISMoveableSpriteProps.placeMoveable = nil end },
        { "rotateMoveable", function() ISMoveableSpriteProps.rotateMoveable = nil end },
        { "getSpriteGridInfo", function() ISMoveableSpriteProps.getSpriteGridInfo = nil end },
        { "ISBuildIsoEntity.setInfo", function() ISBuildIsoEntity.setInfo = nil end },
        { "MapObjects", function() MapObjects = nil end },
        { "ComponentType.SpriteConfig", function() ComponentType.SpriteConfig = nil end },
    }
    local savedMapObjects = MapObjects
    for _, m in ipairs(missing) do
        local okReset = rawPcall(reset, { before = m[2] })
        MapObjects = savedMapObjects
        check("13. 少了 " .. m[1] .. "：不出錯、印 NOT installed、什麼都不換",
            okReset and G == nil and printedMatching(LOG .. "NOT installed") == 1 and #printed == 1 and untouched()
            and size(loadReg) == 0 and count("EveryOneMinute") == 0 and count("LoadChunk") == 0 and count("OnObjectAboutToBeRemoved") == 0
            and count("OnReceiveGlobalModData") == 0)
    end

    -- ===== 14. 把 A 的狀態抄到 B =====
    reset()
    p = newPlayer(0)
    local a = loadObject(put(newObject(GRINDER), 10, 10, 0))
    local b = loadObject(put(newObject(GRINDER), 11, 10, 0))
    install(p, a)
    forge(b, copyTable(stateOf(a)))
    ok, err = removePart(p, b)
    check("14. A 的狀態抄到 B 無效", ok == false and err == "IGUI_Machinery_Error_NoPartInstalled" and emptyState(stateOf(b)))
    forge(a, { machineId = GRINDER_ID, parts = {} })
    cmd(p, a, "probe")
    check("14. 拿掉狀態裡的零件也會寫回（紀錄有、物件沒有的鍵）", stateOf(a) and stateOf(a).parts.grindingWheel ~= nil)

    -- ===== 15. 紀錄是複本 =====
    stateOf(a).parts.grindingWheel.condition = 1
    check("15. 改物件 modData 不動到紀錄", G.store.obj[keyOf(a, GRINDER_ID)].parts.grindingWheel.condition == WHEEL_MAX)
    removePart(p, a) -- 還原後交給上游
    install(p, a)
    forge(a, wheelState(5))
    cmd(p, a, "probe") -- 寫回紀錄
    stateOf(a).parts.grindingWheel.condition = 2
    check("15. 寫回物件的是複本（再改物件不動紀錄）", G.store.obj[keyOf(a, GRINDER_ID)].parts.grindingWheel.condition == WHEEL_MAX)
    -- 上游之後改小了零件上限：紀錄照上游同一套修整再比，不當成被改過
    o = loadObject(put(newObject(GRINDER), 12, 10, 0))
    local wide = { machineId = GRINDER_ID, parts = { grindingWheel = { itemType = WHEEL, condition = WHEEL_MAX + 100, maxCondition = WHEEL_MAX + 100 } } }
    G.store.obj[keyOf(o, GRINDER_ID)] = copyTable(wide)
    forge(o, copyTable(wide))
    printed = {}
    cmd(p, o, "probe")
    check("15. 上游改了零件定義：照上游修整後再比，不印 restored、不同步", printedMatching(LOG .. "restored") == 0 and o.transmits == 0)

    -- ===== 16. 做出來的機器 =====
    reset()
    p = newPlayer(0)
    local script = scriptFor(GRINDER_ID)
    local builder = { script = script }
    ISBuildIsoEntity.setInfo(builder, getSquare(50, 50, 0), false, "craft_" .. script .. "_0", "OPEN")
    local built = getSquare(50, 50, 0).objs[#getSquare(50, 50, 0).objs]
    local builtKey = keyOf(built, GRINDER_ID)
    check("16. 做出來的機器記成沒有狀態、多的參數原樣轉給原版", G.store.obj[builtKey] == false and builder.openSprite == "OPEN")
    forge(built, wheelState(WHEEL_MAX))
    ok, err = removePart(p, built)
    check("16. 做出來後偽造：拆不出零件", ok == false and err == "IGUI_Machinery_Error_NoPartInstalled" and countType(p, WHEEL) == 0)
    install(p, built)
    item = pickOne(p, built)
    check("16. 拿起做出來的機器（元件先移到物品、移除事件認不出機器）：舊位置紀錄照樣刪掉、零件跟著物品",
        G.store.obj[builtKey] == nil and G.store.item[item.id] and G.store.item[item.id][1].parts.grindingWheel ~= nil)

    -- ===== 17. movableData 不是表 =====
    o = loadObject(put(newObject(GRINDER), 60, 60, 0))
    o.md.movableData = 5
    local okRun
    okRun, ok, err = rawPcall(removePart, p, o)
    check("17. movableData 不是表：不出錯、換掉並同步、交給上游（沒有零件）",
        okRun and ok == false and err == "IGUI_Machinery_Error_NoPartInstalled" and type(o.md.movableData) == "table" and o.transmits >= 1)
    local mixScript = scriptFor("concreteMixer")
    local mixer = loadObject(put(newObject("craft_" .. mixScript .. "_0", mixScript), 62, 60, 0))
    mixer.md.movableData = 7
    cmd(p, mixer, "probe")
    check("17. 有鼓的機器 movableData 不是表：指令後拿掉、上游讀鼓的存量不出錯",
        mixer.md.movableData == nil and rawPcall(Machinery.Service.getDrumUnits, mixer, Machinery.Registry.getForEntity(mixer)))
    local num = put(newObject(GRINDER), 63, 60, 0)
    num.md.movableData = 9
    check("17. 載入時 movableData 不是表：不出錯、記成沒有狀態", rawPcall(loadObject, num) and G.store.obj[keyOf(num, GRINDER_ID)] == false)

    -- ===== 18. 多的參數原樣轉給原版 =====
    o = loadObject(put(newObject(GRINDER), 61, 60, 0))
    local props = ISMoveableSpriteProps.new({ objects = { o } })
    props:pickUpMoveable(p, o.sq, true, "FA")
    check("18. 拿起：第 4 個參數轉給原版、再轉給 pickUpMoveableInternal", props.forceAllow == "FA" and props.args.rotating == "FA")

    -- ===== 19. 沒有紀錄的機器（物件的圖塊被換成機器）與區塊記號 =====
    reset()
    p = newPlayer(0)
    -- 區塊 x 208..215（跨過 10 的倍數，抓區塊大小寫錯）、y 200..207；區塊原點 (208,200,0) 沒有格子，記號要往下找
    local chair = put(newObject("furniture_seating_indoor_01_0"), 209, 203, 0)
    loadChunk(209, 203)
    chair.spr = GRINDER
    forge(chair, wheelState(WHEEL_MAX))
    ok, err = removePart(p, chair)
    check("19. 沒有紀錄的機器：指令不照物件收下、寫回並同步、印 ignored，執行後紀錄仍是 false（上游建的空狀態不記成表）",
        ok == false and err == "IGUI_Machinery_Error_NoPartInstalled" and countType(p, WHEEL) == 0 and chair.transmits >= 1
        and G.store.obj[keyOf(chair, GRINDER_ID)] == false
        and printedMatching(LOG .. "ignored unrecorded state at 209,203,0," .. GRINDER_ID .. " for tester (1 total)") == 1)
    local lamp = put(newObject("furniture_seating_indoor_01_1"), 210, 203, 0)
    lamp.spr = GRINDER
    forge(lamp, wheelState(WHEEL_MAX))
    moved = placeAt(p, pickOne(p, lamp), { GRINDER }, 212, 205)[1]
    ok = removePart(p, moved)
    check("19. 沒有紀錄的機器拿起：物品紀錄沒有狀態、放下拆不出零件", ok == false and countType(p, WHEEL) == 0)
    local crate = put(newObject("furniture_seating_indoor_01_2"), 213, 204, 0)
    crate.spr = GRINDER
    forge(crate, wheelState(WHEEL_MAX))
    loadObject(crate) -- 區塊重新載入
    check("19. 載入過的區塊重新載入時冒出沒有紀錄的機器：記成沒有狀態、拿掉物件上的狀態、不同步、印一行（沒有玩家）",
        G.store.obj[keyOf(crate, GRINDER_ID)] == false and stateOf(crate) == nil and crate.transmits == 0
        and printedMatching(LOG .. "ignored unrecorded state at 213,204,0," .. GRINDER_ID .. " (1 total)") == 1)
    check("19. 重新載入後拆不出零件", removePart(p, crate) == false and countType(p, WHEEL) == 0)
    for _, at in ipairs({ { 216, 203, "x 方向隔壁" }, { 209, 208, "y 方向隔壁" }, { 300, 300, "別的 32×32 區" } }) do
        local fresh = put(newObject(GRINDER), at[1], at[2], 0)
        forge(fresh, wheelState(WHEEL_MAX))
        loadObject(fresh)
        check("19. 沒載入過的區塊（" .. at[3] .. "）第一次載入：照存檔收下（裝補丁前裝的零件）",
            same(G.store.obj[keyOf(fresh, GRINDER_ID)], wheelState(WHEEL_MAX)))
    end
    local chunksBefore = ser(G.store.chunk)
    check("19. 沒有格子的區塊載入：不出錯、不記", rawPcall(loadChunk, 1000, 1000) and ser(G.store.chunk) == chunksBefore)
    reset({ gmd = { [TAG] = scrub(gmd[TAG]) }, age = 100 })
    local back = put(newObject(GRINDER), 211, 206, 0)
    forge(back, wheelState(WHEEL_MAX))
    loadObject(back)
    check("19. 存檔往返後區塊記號還在：同一區塊冒出的機器不收", G.store.obj[keyOf(back, GRINDER_ID)] == false)
    local staleGmd = scrub(gmd[TAG])
    staleGmd.seen = 90
    reset({ gmd = { [TAG] = staleGmd }, age = 100 })
    back = put(newObject(GRINDER), 211, 206, 0)
    forge(back, wheelState(WHEEL_MAX))
    loadObject(back)
    check("19. 紀錄作廢時區塊記號一起清：照存檔收下",
        size(G.store.chunk) == 0 and same(G.store.obj[keyOf(back, GRINDER_ID)], wheelState(WHEEL_MAX)))

    -- ===== 20. 放下過的機器（IsoThumpable）拿起後狀態只在物品的 modData.modData =====
    reset()
    p = newPlayer(0)
    o = loadObject(put(newObject(GRINDER), 10, 10, 0))
    install(p, o)
    local placed = placeAt(p, pickOne(p, o), { GRINDER }, 12, 10)[1]
    item = pickOne(p, placed)
    check("20. 前提（假引擎）：拿起 IsoThumpable 的物品最上層沒有 movableData、狀態在 modData.modData",
        placed.thump and item.md.movableData == nil and item.md.modData.movableData.Machinery ~= nil)
    G.store.item = {} -- 紀錄作廢，或裝補丁前拿起
    moved = placeAt(p, item, { GRINDER }, 14, 10)[1]
    check("20. 沒有紀錄時不照 modData.modData 收下、拆不出零件",
        stateOf(moved) == nil and removePart(p, moved) == false and countType(p, WHEEL) == 0)

    -- ===== 21. 多格單一物品紀錄作廢 =====
    reset()
    p = newPlayer(0)
    local T2 = lathe(LATHE_W, 20, 20, 0, 1)
    install(p, T2[3], TOOLING, TOOLING_TYPE)
    single = pickSingle(p, T2)
    G.store.item = {}
    check("21. 紀錄作廢後放下：不照物品上的鏡像收下，三格都不帶刀具", toolings(placeAt(p, single, LATHE_N, 30, 30, 1, 0)) == "")
    T2 = lathe(LATHE_W, 40, 20, 0, 1)
    T2[1].thump = true -- 放下過的家具：原版拿成單一物品時把錨點的 modData 存到物品（:1290-1293）
    forge(T2[1], toolingState())
    single = pickSingle(p, T2)
    G.store.item = {}
    check("21. 錨點偽造、各格都沒有狀態：物品上原版存的錨點狀態拿掉，紀錄作廢後放下也不帶刀具",
        single.md.modData.movableData.Machinery == nil and toolings(placeAt(p, single, LATHE_N, 50, 30, 1, 0)) == "")

    -- ===== 22. 原版放下丟錯或沒放成 =====
    reset()
    p = newPlayer(0)
    o = loadObject(put(newObject(GRINDER), 10, 10, 0))
    install(p, o)
    item = pickOne(p, o)
    local failing = ISMoveableSpriteProps.new({ isForceSingleItem = true, fail = true })
    local okPlace = rawPcall(failing.placeMoveable, failing, p, getSquare(12, 10, 0), { GRINDER }, item)
    check("22. 原版放下丟錯：錯誤照丟、物品的紀錄留著",
        not okPlace and G.store.item[item.id] and G.store.item[item.id][1].parts.grindingWheel ~= nil)
    moved = placeAt(p, item, { GRINDER }, 12, 10)[1]
    check("22. 之後照常放下：零件跟著走", same(stateOf(moved), wheelState(WHEEL_MAX)) and size(G.store.item) == 0)
    local LN = lathe(LATHE_N, 20, 20, 1, 0)
    install(p, LN[1], TOOLING, TOOLING_TYPE) -- 刀具在第一筆（錨點）：錨點沒放成時，下一格機器若照拿就會拿到它
    single = pickSingle(p, LN)
    local skip = ISMoveableSpriteProps.new({ isMultiSprite = true, isForceSingleItem = true, noPlaceFirst = true })
    local NN = skip:placeMoveable(p, getSquare(30, 30, 0), LATHE_N, single, 1, 0)
    check("22. 錨點沒放成：其他格不拿這件的紀錄、紀錄留在物品",
        toolings({ NN[2], NN[3] }) == "" and G.store.item[single.id] and #G.store.item[single.id] == 3)

    -- ===== 23. 原版搬運途中別的程式又搬東西 =====
    reset()
    p = newPlayer(0)
    local LA = lathe(LATHE_W, 20, 20, 0, 1)
    install(p, LA[3], TOOLING, TOOLING_TYPE)
    single = pickSingle(p, LA)
    local g1 = loadObject(put(newObject(GRINDER), 10, 10, 0))
    install(p, g1)
    local gItem = pickOne(p, g1)
    local outer = ISMoveableSpriteProps.new({ isMultiSprite = true, isForceSingleItem = true })
    outer.nested = function() placeAt(p, gItem, { GRINDER }, 50, 10) end
    local NA = outer:placeMoveable(p, getSquare(30, 30, 0), LATHE_N, single, 1, 0)
    check("23. 放下途中別的程式用 placeMoveable 放另一台：各自拿自己的紀錄",
        toolings(NA) == "3" and same(stateOf(getSquare(50, 10, 0).objs[1]), wheelState(WHEEL_MAX)) and size(G.store.item) == 0)
    single = pickSingle(p, NA)
    local g2 = loadObject(put(newObject(GRINDER), 11, 10, 0))
    install(p, g2)
    gItem = pickOne(p, g2)
    outer = ISMoveableSpriteProps.new({ isMultiSprite = true, isForceSingleItem = true })
    outer.nested = function() ISMoveableSpriteProps.new({}):placeMoveableInternal(p, getSquare(51, 10, 0), gItem, GRINDER) end
    local WA = outer:placeMoveable(p, getSquare(40, 40, 0), LATHE_W, single, 0, 1)
    check("23. 放下途中別的程式直接 placeMoveableInternal 放另一台：各自拿自己的紀錄",
        toolings(WA) == "3" and same(stateOf(getSquare(51, 10, 0).objs[1]), wheelState(WHEEL_MAX)))
    local RW = lathe(LATHE_W, 60, 60, 0, 1)
    install(p, RW[3], TOOLING, TOOLING_TYPE)
    local g3 = loadObject(put(newObject(GRINDER), 12, 10, 0))
    install(p, g3)
    local fired = false
    Events.OnObjectAboutToBeRemoved.Add(function()
        if not fired then
            fired = true
            ISMoveableSpriteProps.new({}):pickUpMoveableInternal(p, g3.sq, g3, nil, GRINDER, false)
        end
    end)
    check("23. 旋轉途中別的程式直接拿起另一台：旋轉的紀錄不被插隊", toolings(rotate(p, RW, LATHE_N, 1, 0)) == "3")

    -- ===== 24. 放下後物品還在：拿掉物品上的鏡像不動到物件 =====
    reset()
    p = newPlayer(0)
    item = newItem("Moveables." .. LATHE_N[1])
    item.md.modData = { movableData = { Machinery = toolingState() } } -- 從放下過的車床（IsoThumpable）拿起
    G.store.item[item.id] = { toolingState() }
    getSquare(20, 21, 0):AddWorldInventoryItem(item)
    W = placeAt(p, item, LATHE_N, 20, 20, 1, 0)
    check("24. 從地上放下、物品還在：物品上的鏡像拿掉，物件上的刀具還在（原版把物品的表直接放進物件）",
        item.md.modData.movableData.Machinery == nil and toolings(W) == "1")

    -- ===== 25. 普通物件換成只在 SpriteConfig 的機器圖塊（鋸台側面）=====
    reset()
    p = newPlayer(0)
    local SAW, BLADE = "machinery_table_saws_01_5", "Base.CircularSawblade"
    local sawState = { parts = { blade = { itemType = BLADE, condition = 1000, maxCondition = 1000 } } }
    check("25. 前提：鋸台側面圖塊不在上游圖塊表、在 entity 腳本的 SpriteConfig（放下時照圖塊建 entity）",
        Machinery.Registry.spriteToMachine[SAW] == nil and tileEntity(SAW) ~= nil and loadReg[SAW] ~= nil)
    o = loadObject(put(newObject("furniture_seating_indoor_01_0"), 10, 10, 0))
    o.spr = SAW -- 圖塊被換掉，物件沒有 entity
    forge(o, sawState)
    item = pickOne(p, o)
    check("25. 拿起：不是機器也記成沒有狀態、物品上原版複製的狀態拿掉", same(G.store.item[item.id], { false }) and stateOf(item) == nil)
    moved = placeAt(p, item, { SAW }, 12, 10)[1]
    local saw = Machinery.Registry.getForEntity(moved)
    ok, err = removePart(p, moved, "blade")
    check("25. 放下後是機器、不收偽造的鋸片、拆不出來",
        saw ~= nil and G.store.obj[keyOf(moved, saw.id)] == false and ok == false and countType(p, BLADE) == 0)
    o = loadObject(put(newObject("furniture_seating_indoor_01_0"), 20, 10, 0))
    o.spr, o.thump = SAW, true
    forge(o, sawState)
    item = pickOne(p, o)
    G.store.item = {} -- 紀錄作廢
    moved = placeAt(p, item, { SAW }, 22, 10)[1]
    check("25. 放下過的家具（IsoThumpable）換圖塊：紀錄作廢後放下也不收",
        stateOf(moved) == nil and removePart(p, moved, "blade") == false)
    item = pickOne(p, loadObject(put(newObject("furniture_seating_indoor_01_0"), 30, 10, 0)))
    check("25. 一般家具拿起不留紀錄", G.store.item[item.id] == nil)
    item = p.inv:AddItem("Moveables.furniture_seating_indoor_01_0")
    item.md.movableData = { Machinery = sawState }
    moved = placeAt(p, item, { "furniture_seating_indoor_01_0" }, 40, 10)[1]
    check("25. 帶機器狀態的一般家具物品：放下後拿掉並同步", stateOf(moved) == nil and moved.transmits == 1)

    -- ===== 26. 原版觸發移除事件後沒移除 =====
    reset()
    p = newPlayer(0)
    o = loadObject(put(newObject(GRINDER), 10, 10, 0))
    install(p, o)
    ISMoveableSpriteProps.new({ objects = { o }, keep = true }):pickUpMoveable(p, o.sq, true, true)
    local kept = G.store.obj[keyOf(o, GRINDER_ID)]
    check("26. 移除事件刪了紀錄、物件卻還在：紀錄放回、零件拆得下來",
        o:getObjectIndex() ~= -1 and kept and kept.parts.grindingWheel ~= nil and removePart(p, o) == true)

    -- ===== 27. 各格都不在上游圖塊表的多格機器（地圖上只有圖塊的丙烷槽，取兩格）=====
    reset()
    p = newPlayer(0)
    local TANK = realTiles.LargePropaneStorage
    local tank = { loadObject(put(newObject(TANK[1]), 10, 10, 0)), loadObject(put(newObject(TANK[2]), 11, 10, 0)) }
    check("27. 前提：丙烷槽的圖塊都不在上游圖塊表（地圖上只有圖塊的丙烷槽不是機器）",
        Machinery.Registry.getForEntity(tank[1]) == nil and Machinery.Registry.getForEntity(tank[2]) == nil)
    tank[1].thump = true
    forge(tank[1], { machineId = "propaneStorage", parts = {}, propaneUnits = 999 })
    W = placeAt(p, pickSingle(p, tank), { TANK[1], TANK[2] }, 20, 10, 1, 0)
    check("27. 拿成單一物品再放下：兩格都是機器、記成沒有狀態，不收錨點上偽造的丙烷",
        size(G.store.item) == 0 and stateOf(W[1]) == nil and G.store.obj[keyOf(W[1], "propaneStorage")] == false
        and G.store.obj[keyOf(W[2], "propaneStorage")] == false and printedMatching(LOG .. "ignored") == 0)

    -- ===== 負對照 =====
    reset()
    p = newPlayer(1)
    o = loadObject(put(newObject(GRINDER), 10, 10, 0))
    for name, fn in pairs(G.original) do
        local owner = name == "execute" and Machinery.Service or name == "setInfo" and ISBuildIsoEntity or ISMoveableSpriteProps
        owner[name] = fn
    end
    forge(o, wheelState(WHEEL_MAX))
    check("負對照：放回 original 就回到上游原樣（E2E 靠這個）", untouched() and removePart(p, o) == true and countType(p, WHEEL) == 1)
end

rawPrint("== Machinery 指令伺服器端驗證（Machinery " .. VER .. "）")
suite()

if arg and arg[1] == "--mutants" then
    local mutants = {
        { "拿掉樓層", { "if math.floor(player:getZ()) ~= object:getSquare():getZ() then", "if false then" } },
        { "遠處先動紀錄", { "        if not S.isPlayerNear(player, object) then return O.execute(player, command, args) end\n", "" } },
        { "不還原", { "            write(o, rec)\n            if send then o:transmitModData() end\n", "" } },
        { "還原不送出", { "            if send then o:transmitModData() end\n", "" } },
        { "還原不印", { "            note(player, kind, text .. key)\n", "" } },
        { "執行時收養", { "            rec, kind, text = false, \"unrecorded\", \"ignored unrecorded state at \"\n            store.obj[key] = false\n",
            "            rec = snapshot(o, m)\n            store.obj[key] = rec\n" } },
        { "不回抄", { "        store.obj[key] = snapshot(object, machine)\n        if not ok", "        if not ok" } },
        { "紀錄存參照", { "return s and not blank(s) and copyTable(s) or false", "return s and not blank(s) and s or false" } },
        { "空狀態照表記", { "return s and not blank(s) and copyTable(s) or false", "return s and copyTable(s) or false" } },
        { "寫回存參照", { "md.movableData[KEY] = rec and copyTable(rec) or nil", "md.movableData[KEY] = rec or nil" } },
        { "寫回不換掉非表", { "        if type(md.movableData) ~= \"table\" then md.movableData = rec and {} or nil end\n", "" } },
        { "比對不看非表", { "        if mv ~= nil and type(mv) ~= \"table\" then return false end\n", "" } },
        { "movableData 不是表照讀", { "        if type(o:getModData().movableData) ~= \"table\" then return nil end\n", "" } },
        { "不正規化比較", { "same(cur, normalize(rec, m))", "same(cur, rec)" } },
        { "載入時覆寫既有紀錄", { "        if not key or store.obj[key] ~= nil then return end\n", "        if not key then return end\n" } },
        { "載入過的區塊照收", { "if seenChunk(sq:getX(), sq:getY()) then", "if false then" } },
        { "不記區塊", { "        local sq = chunkSquare(chunk)\n", "        local sq = nil\n" } },
        { "區塊只看原點", { "        if sq then return sq end\n        for z", "        do return sq end\n        for z" } },
        { "區塊序號不看 y", { "(wy % REGION) * REGION + wx % REGION + 1", "wx % REGION + 1" } },
        { "區塊大小寫錯", { "local CHUNK, REGION = 8, 32", "local CHUNK, REGION = 10, 32" } },
        { "作廢不清區塊", { "store.obj, store.item, store.chunk = {}, {}, {}", "store.obj, store.item = {}, {}" } },
        { "不清過期紀錄", { "        store.obj, store.item, store.chunk = {}, {}, {}\n", "" } },
        { "拿起不帶紀錄", { "                store.item[item:getID()] = { rec }\n", "" } },
        { "摔壞照帶紀錄", { "elseif item and (item:getContainer() or item:getWorldItem()) then", "elseif item then" } },
        { "不用拿起前的鍵刪", { "            if key then store.obj[key] = nil end\n            if not createItem then", "            if not createItem then" } },
        { "拿起不轉參數", { "sprInstance, spriteName, createItem, ...)\n        scope = s", "sprInstance, spriteName, createItem)\n        scope = s" } },
        { "拿起不藏暫存", { "        scope = nil\n        local item = O.pickUpMoveableInternal", "        local item = O.pickUpMoveableInternal" } },
        { "多格拿起不預先記", { "                    pre[o] = { key = key, rec = resolve(o, machine, key, character, true) }\n", "" } },
        { "旋轉不收紀錄", { "                if s and s.collect then s.collect[#s.collect + 1] = rec end\n", "" } },
        { "不包旋轉", { "        if not self.isMultiSprite then return run({ turn = self }, O.rotateMoveable, self, ...) end", "        do return O.rotateMoveable(self, ...) end" } },
        { "帶鋸零件不保護", { "if needsRemoval(object, machine, rec) then", "if false then" } },
        { "拒絕旋轉還放下", { "if turning and scope.blocked then return end", "" } },
        { "診斷重算已取用的格", { "for i = head, #queue do", "for i = 1, #queue do" } },
        { "存量零也算正", { "r.drumUnits > 0", "r.drumUnits >= 0" } },
        { "單一物品只留一筆", { "store.item[found:getID()] = s.collect", "store.item[found:getID()] = { s.collect[1] }" } },
        { "單一物品不寫鏡像", { "                        write(found, r)\n", "" } },
        { "新物品不比 ID", { "if not known[it:getID()] and instanceof(it, \"Moveable\")", "if instanceof(it, \"Moveable\")" } },
        { "新物品不比圖塊", { " and it:getWorldSprite() == anchor then", " then" } },
        { "分不出照綁", { "            if found and not extra then", "            if found then" } },
        { "放下後物品還在也清掉", { "                store.item[id] = {}\n                clearMirror(item)", "                store.item[id] = nil\n                clearMirror(item)" } },
        { "放下後物品不清", { "            else\n                store.item[id] = nil\n            end", "            else\n                store.item[id] = {}\n            end" } },
        { "還在的物品不清鏡像", { "                clearMirror(item)\n", "" } },
        { "放下不寫回", { "                if not matches(obj, machine, rec) then\n                    write(obj, rec)", "                if false then\n                    write(obj, rec)" } },
        { "非機器格不清", { "                    mv[KEY] = nil\n                    obj:transmitModData()\n", "" } },
        { "非機器格不送出", { "                    mv[KEY] = nil\n                    obj:transmitModData()\n", "                    mv[KEY] = nil\n" } },
        { "旋轉看暫時物品", { "if item and not s.rotate then", "if item then" } },
        { "沒紀錄的物品照收", { "if unrecorded then rec = false else", "if unrecorded then rec = snapshot(obj, machine) else" } },
        { "沒紀錄的物品不印", { "                    if unrecorded then note(character, \"unrecorded\", \"ignored unrecorded state at \" .. key) end\n", "" } },
        { "有紀錄照印", { "if unrecorded then note(", "if true then note(" } },
        { "沒有狀態也印", { "                    if unrecorded then note(character, \"unrecorded\", \"ignored unrecorded state at \" .. key) end\n                end\n", "                end\n                if unrecorded then note(character, \"unrecorded\", \"ignored unrecorded state at \" .. key) end\n" } },
        { "不清舊鏡像", { "        md[TAG] = nil -- 舊版補丁寫在物品上的整串鏡像\n", "" } },
        { "沒放成照用掉", { "            if obj then s.used[id] = from else s.queue, s.head = {}, 1 end\n", "            s.used[id] = from\n" } },
        { "沒放成不清 queue", { "            if obj then s.used[id] = from else s.queue, s.head = {}, 1 end\n", "            if obj then s.used[id] = from end\n" } },
        { "丟錯前就算用掉", { "                s.queue, s.head, from = bundle, 1, item\n",
            "                s.queue, s.head, from = bundle, 1, item\n                s.used[id] = item\n" } },
        { "放下不藏暫存", { "        local saved = scope\n        scope = nil\n", "        local saved = scope\n" } },
        { "不包做出來的機器", { "                if key then store.obj[key] = snapshot(o, machine) end\n                break", "                break" } },
        { "拿掉 pcall", { "local ok, a, b, c, d = pcall(O.execute, player, command, args)", "local ok, a, b, c, d = true, O.execute(player, command, args)" } },
        { "丟錯不帶堆疊", { "error(a, b or 0)", "error(a, 0)" } },
        { "優先度改 5", { "local LOAD_PRIORITY = 3", "local LOAD_PRIORITY = 5" } },
        { "優先度改 27893", { "local LOAD_PRIORITY = 3", "local LOAD_PRIORITY = 27893" } },
        { "不拿掉移除的機器紀錄", { "keyOf(object, machine)\n        if key then store.obj[key] = nil end", "keyOf(object, machine)\n" } },
        { "拿起不認潛在機器格", { "rec, tracked = false, machineTile(object)", "rec, tracked = false, false" } },
        { "潛在機器格不清鏡像", { "                if not key then clearMirror(item) end\n", "" } },
        { "潛在格不看圖塊表", { "return name ~= nil and listed[name] == true", "return name ~= nil" } },
        { "多格拿起不記潛在格", { "elseif machineTile(o) then", "elseif false then" } },
        { "單一物品不清錨點鏡像", { "                clearMirror(found)\n", "" } },
        { "鏡像改原表", { "                mv = copyTable(mv)\n", "" } },
        { "移除沒成不放回", { "        elseif key and store.obj[key] == nil then\n", "        elseif false then\n" } },
        { "seen 型別不檢查", { "(type(store.seen) ~= \"number\" or math.abs", "(math.abs" } },
        { "心跳不寫時間", { "        store.seen = getGameTime():getWorldAgeHours()\n        putBack()", "        putBack()" } },
        { "放回不放", { "            ModData.add(TAG, store)\n", "" } },
        { "收到時不放回", { "        if tag == TAG then putBack() end", "" } },
        { "不檢查 isServer", { "if not isServer() then return end", "" } },
        { "不檢查 mod", { 'if not (mods:contains("Machinery") or mods:contains("\\\\Machinery")) then return end', "" } },
        { "不擋重包", { "    if MSP_MachineryCommandGuard then return end\n", "" } },
        { "不檢查形狀", { 'if type(S) ~= "table" or type(R) ~= "table" or type(P) ~= "table" or type(B) ~= "table"', "if false" } },
        { "空狀態不算空", { "elseif k ~= \"machineId\" then\n            return false", "else\n            return false" } },
        { "只比一邊的鍵", { "    for k in pairs(b) do\n        if a[k] == nil then return false end\n    end\n", "" } },
    }
    rawPrint("== 突變")
    local survived = 0
    for _, m in ipairs(mutants) do
        MUTATION = { table.unpack(m, 2) }
        local beforeFail, beforePass = fail, pass
        quiet = true
        local ok, err = rawPcall(suite)
        quiet = false
        pcall, error = rawPcall, rawError
        local missing = not ok and tostring(err):find("突變找不到原文", 1, true) ~= nil
        local killed = not missing and (not ok or fail > beforeFail)
        fail, pass = beforeFail, beforePass
        if not killed then survived = survived + 1 end
        rawPrint((killed and "  KILLED    " or "  SURVIVED  ") .. m[1] .. (ok and "" or "（" .. tostring(err):sub(1, 100) .. "）"))
    end
    MUTATION = nil
    check("所有突變都被抓到", survived == 0)
end

rawPrint(string.format("結果：%d PASS，%d FAIL", pass, fail))
os.exit(fail == 0 and 0 or 1)
