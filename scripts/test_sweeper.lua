-- 離線測試：93 Ford CF8000 Elgin 掃街車的三支補丁
--   server/Patches/93fordElgin/MSP_SweeperCommandGuard.lua（指令檢查、伺服器收東西、清灰燼與整塊髒污）
--   client/Patches/93fordElgin/MSP_SweeperCollect.lua（玩家端只提出請求）
--   client/Patches/93fordElgin/MSP_SweeperEmptyConfirm.lua（清空後車廂按「否」不清空）
-- 載入「未修改的」上游（本機 Steam 訂閱副本）玩家端與伺服器端原檔、damnlib 的輪盤掛點、原版 ISModalDialog.lua。
-- 伺服器和每個玩家端各跑在自己的一份全域裡（各有各的地圖物件、車廂、物品），中間是有延遲的假網路，照 42.23.0：
--   伺服器拿掉地上的東西只通知「這格第幾個」，玩家端照自己的順序刪（RemoveItemFromSquarePacket.java）；
--   玩家端拿掉的不會通知伺服器（IsoGridSquare.transmitRemoveItemFromSquare 的 !GameServer.server 分支）；
--   放進車廂的通知帶一份複本，同編號已經在裡面就略過（AddInventoryItemToContainerPacket.java）。
--   lua scripts/test_sweeper.lua             行為與邊界
--   lua scripts/test_sweeper.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local W = "D:/SteamLibrary/steamapps/workshop/content/108600/"
local CAR_ROOT, DAMN_ROOT = W .. "2969343830/mods/93fordElgin/", W .. "3171167894/mods/damnlib/"
local CAR_VER, DAMN_VER = U.pick(CAR_ROOT), U.pick(DAMN_ROOT)
local CAR = CAR_ROOT .. CAR_VER .. "/media/"
local OURS = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/"
local SRC = {
    upServer = U.readFile(CAR .. "lua/server/93fordElginSweeper_server.lua"),
    upClient = U.readFile(CAR .. "lua/client/93fordElginSweeper_client.lua"),
    upMenu = U.readFile(CAR .. "lua/client/93fordElgin_client.lua"),
    damnMenu = U.readFile(DAMN_ROOT .. DAMN_VER .. "/media/lua/client/Hooks/DAMN_VehicleMenu.lua"),
    modal = U.readFile("D:/SteamLibrary/steamapps/common/ProjectZomboid/media/lua/client/ISUI/ISModalDialog.lua"),
    guard = U.readFile(OURS .. "server/Patches/93fordElgin/MSP_SweeperCommandGuard.lua"),
    collect = U.readFile(OURS .. "client/Patches/93fordElgin/MSP_SweeperCollect.lua"),
    confirm = U.readFile(OURS .. "client/Patches/93fordElgin/MSP_SweeperEmptyConfirm.lua"),
}

local pass, fail, quiet = 0, 0, false
local function check(name, cond, note)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then print((cond and "  PASS  " or "  FAIL  ") .. name .. (note and "  [" .. note .. "]" or "")) end
end

-- 植入錯誤：MUTATION = { 檔名鍵, { 原文, 換成 }, ... }
local MUTATION
local function code(key)
    local src = SRC[key]:gsub("\r\n", "\n")
    if MUTATION and MUTATION[1] == key then
        for i = 2, #MUTATION do
            local s, e = src:find(MUTATION[i][1], 1, true)
            assert(s, "突變找不到原文：" .. MUTATION[i][1])
            src = src:sub(1, s - 1) .. MUTATION[i][2] .. src:sub(e + 1)
        end
    end
    return src
end

-- ===== 假引擎 =====
local clock, wire, sides, commands
local ALL_ON = { AllowItems = true, AllowTiles = true, AllowCorpses = true, AllowBlood = true, AllowGrime = true, AllowAshes = true,
    AllowUserAutoDelete = true, SpriteWhitelist = "trash_01_;" }
local MODS = { "93fordElgin", "damnlib" }

local function javaList(t)
    return { size = function() return #t end, get = function(_, i) return t[i + 1] end, raw = t }
end
local function indexOf(t, o) for i, x in ipairs(t) do if x == o then return i end end end
local function drop(t, o) local i = indexOf(t, o) if i then table.remove(t, i) end end

local function newItem(def)
    local it = { def = def, class = def.class or "InventoryItem" }
    function it:getID() return def.id end
    function it:getWeight() return def.shown or def.weight end
    function it:getUnequippedWeight() return def.weight end
    function it:getWorldItem() return self.world end
    function it:setWorldItem(w) self.world = w end
    function it:flushWetness() it.flushedOnGround = self.world ~= nil end
    return it
end

local function newContainer(capacity)
    local c = { items = {}, capacity = capacity }
    function c:getItems() return javaList(self.items) end
    function c:containsID(id) for _, i in ipairs(self.items) do if i:getID() == id then return true end end return false end
    function c:AddItem(i) if self:containsID(i:getID()) then return nil end table.insert(self.items, i) return i end
    function c:Remove(i) drop(self.items, i) end
    function c:getCapacityWeight() local w = 0 for _, i in ipairs(self.items) do w = w + i:getUnequippedWeight() end return w end
    function c:isItemAllowed(i) return i.class ~= "AnimalInventoryItem" end
    -- 物品或重量兩種寫法；引擎先把已裝的重量四捨五入到小數兩位再比（ItemContainer.java:156-159）
    function c:hasRoomFor(_, i)
        self.asked = (self.asked or 0) + 1
        local w = type(i) == "number" and i or self:isItemAllowed(i) and i:getUnequippedWeight() or 1 / 0
        return math.floor(self:getCapacityWeight() * 100 + 0.5) / 100 + w <= self.capacity
    end
    return c
end

-- 一邊：伺服器、玩家端或單機。world 是格子內容的定義，每邊照它各建一份
local function newSide(kind, opts)
    local side = { kind = kind, handlers = {}, printed = {}, squares = {}, vehicles = {}, forbidden = opts.forbidden or {} }
    local G = { string = string, table = table, math = math, pairs = pairs, ipairs = ipairs, type = type, tostring = tostring,
        tonumber = tonumber, setmetatable = setmetatable, pcall = pcall, error = error, select = select }
    side.G = G
    G._G = G
    function G.print(...)
        local p = {}
        for i = 1, select("#", ...) do p[i] = tostring((select(i, ...))) end
        side.printed[#side.printed + 1] = table.concat(p, " ")
    end
    G.Events = setmetatable({}, { __index = function(_, name) return {
        Add = function(f) side.handlers[name] = side.handlers[name] or {} table.insert(side.handlers[name], f) end,
        Remove = function(f) if side.handlers[name] then drop(side.handlers[name], f) end end,
    } end })
    function side:fire(name, ...) for _, f in ipairs({ table.unpack(self.handlers[name] or {}) }) do f(...) end end
    function side:count(text)
        local n = 0
        for _, l in ipairs(self.printed) do if l:find(text, 1, true) then n = n + 1 end end
        return n
    end
    function side:load(key) return assert(load(code(key), "@" .. key, "t", G))() end

    local active = {}
    for _, id in ipairs(opts.mods or MODS) do active[id] = true end
    function G.getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
    function G.isServer() return kind == "server" end
    function G.isClient() return kind == "client" end
    function G.getAccessLevel() return "user" end
    function G.getText(k) return k end
    function G.getTexture(t) return t end
    function G.require() end
    function G.triggerEvent() end
    function G.ZombRand(a) return a end
    function G.instanceof(o, c) return type(o) == "table" and o.class == c end
    function G.getTimestampMs() return clock end
    G.Calendar = { getInstance = function() return { getTimeInMillis = function() return clock end } end }
    G.IsoUtils = { DistanceTo = function(a, b, c, d) return math.sqrt((a - c) ^ 2 + (b - d) ^ 2) end }
    G.luautils = { stringStarts = function(s, p) return s:sub(1, #p) == p end }
    G.ISInventoryPane = { sortItemsByWeight = function(_, t)
        table.sort(t, function(a, b) return a:getUnequippedWeight() < b:getUnequippedWeight() end)
    end }
    G.ISMoveableSpriteProps = { new = function() return { isMoveable = false } end }
    G.ISVehicleMenu = {}
    G.SandboxVars = { CF8KSweeper = opts.sandbox or ALL_ON }
    -- forbidden[格] = true（都不行）、"loot"（不能拿東西）或 "interact"（不能動）：伺服器允許搜刮安全屋時兩種答案不同（SafeHouse.java:245-272）
    local function may(kind) return function(sq, player)
        local no = side.forbidden[sq:getX() .. "," .. sq:getY()]
        return not (player ~= nil and (no == true or no == kind))
    end end
    G.SafeHouse = { isSafehouseAllowLoot = may("loot"), isSafehouseAllowInteract = may("interact") }

    local function newSquare(x, y, defs)
        local s = { x = x, y = y, objects = {}, blood = defs.blood == true, bodies = {} }
        local function add(def)
            local o
            if def.sprite then
                o = { class = def.class or "IsoObject", spriteName = def.sprite, multi = def.multi }
                function o:getSprite() return self.spriteName and { getName = function() return self.spriteName end } end
                function o:getContainerCount() return def.containers or 0 end
                function o:isFloor() return def.floor == true end
                function o:getAttachedAnimSprite() end
            else
                local item = newItem(def)
                o = { class = "IsoWorldInventoryObject", item = item }
                item.world = o
                function o:getSprite() end
                function o:getAttachedAnimSprite() end
                function o:getItem() return self.item end
                function o:getWorldPosX() return x + 0.5 end
                function o:getWorldPosY() return y + 0.5 end
            end
            function o:getX() return x end
            function o:getY() return y end
            function o:getSquare() return s end
            table.insert(s.objects, o)
            if def.radio then table.insert(s.objects, { class = "IsoRadio", of = def.id, getSprite = function() end,
                getAttachedAnimSprite = function() end, getX = o.getX, getY = o.getY }) end
        end
        for _, def in ipairs(defs) do add(def) end
        if defs.body then s.bodies[1] = { getItem = function() return newItem({ id = -1, weight = 1 }) end, getX = function() return x end,
            getY = function() return y end } end
        s.add = add
        function s:removeAt(i)
            local o = table.remove(self.objects, i)
            if o.class == "IsoWorldInventoryObject" then
                -- 玩家端收到移除通知才清物品的反向參照，伺服器端要自己清（RemoveItemFromSquarePacket.java）
                if kind ~= "server" then o.item.world = nil end
                for k, r in ipairs(self.objects) do if r.class == "IsoRadio" and r.of == o.item:getID() then table.remove(self.objects, k) break end end
            end
        end
        function s:getX() return x end
        function s:getY() return y end
        function s:getZ() return 0 end
        function s:getObjects() return setmetatable({ remove = function(_, o) drop(self.objects, o) end }, { __index = javaList(self.objects) }) end
        function s:getWorldObjects()
            local t = {}
            for _, o in ipairs(self.objects) do if o.class == "IsoWorldInventoryObject" then t[#t + 1] = o end end
            return javaList(t)
        end
        function s:getDeadBodys() return javaList(self.bodies) end
        function s:removeCorpse(b) drop(self.bodies, b) end
        function s:haveBlood() return self.blood end
        function s:removeBlood() self.blood = false end
        function s:removeGrime() end
        function s:RecalcProperties() end
        function s:RecalcAllWithNeighbours() end
        function s:removeWorldObject(o) drop(self.objects, o) end
        function s:transmitRemoveItemFromSquare(o, whole)
            local i = indexOf(self.objects, o)
            if not i then return -1 end
            if o.multi and whole ~= false then -- 引擎預設連同多格物件的其他格一起拿掉（IsoGridSquare.java:5889-5918）
                o.multi = nil
                for _, other in pairs(side.squares) do for _, p in ipairs({ table.unpack(other.objects) }) do
                    if p.multi then p.multi = nil other:transmitRemoveItemFromSquare(p) end
                end end
            end
            if kind == "server" then side:broadcast({ "remove", x, y, i }) end
            self:removeAt(i)
            return i
        end
        function s:ids()
            local t = {}
            for _, o in ipairs(self.objects) do if o.item then t[#t + 1] = o.item:getID() end end
            table.sort(t)
            return table.concat(t, ",")
        end
        side.squares[x .. "," .. y] = s
        return s
    end
    for key, defs in pairs(opts.world or {}) do
        local x, y = key:match("(%d+),(%d+)")
        newSquare(tonumber(x), tonumber(y), defs)
    end
    local cell = {}
    function cell:getGridSquare(x, y) return side.squares[math.floor(x) .. "," .. math.floor(y)] end
    function cell:getOrCreateGridSquare(x, y) return self:getGridSquare(x, y) or newSquare(x, y, {}) end
    function G.getCell() return cell end
    function side:square(x, y) return cell:getOrCreateGridSquare(x, y) end

    local function newVehicle(id, script, x)
        local v = { class = "BaseVehicle", x = x, y = 100, parts = {} }
        local function part(pid, container, door)
            local p = {}
            function p:getId() return pid end
            function p:getItemContainer() return container end
            function p:getDoor() return door end
            function p:getContainerCapacity() return container.capacity end
            function p:setContainerContentAmount(n) self.content, self.updates = n, (self.updates or 0) + 1 end
            v.parts[pid] = p
        end
        part("CF8KTrunk", newContainer(opts.capacity or 400))
        part("GloveBox", newContainer(7))
        local open = false
        part("CF8KBrushes", nil, { isOpen = function() return open end, setOpen = function(_, s) open = s end })
        function v:getId() return id end
        function v:getScript() return { getFullName = function() return script end } end
        function v:getPartById(p) return self.parts[p] end
        function v:isEngineRunning() return true end
        function v:getLightbarLightsMode() return 0 end
        function v:setLightbarLightsMode() end
        function v:playPartAnim() end
        function v:playPartSound() end
        function v:getX() return self.x end
        function v:getY() return self.y end
        function v:getSquare() return cell:getOrCreateGridSquare(math.floor(self.x), self.y) end
        function v:getCurrentSpeedKmHour() return v.kmh or 5 end
        function v:getMaxSpeed() return 30 end
        side.vehicles[id] = v
    end
    newVehicle(7, "Base.93fordElgin", 100)
    newVehicle(8, "Base.93fordElginSpec", 104)
    newVehicle(9, "Base.CarNormal", 100)
    function G.getVehicleById(id) return side.vehicles[math.floor(id)] end -- 引擎轉成整數再查
    function side:trunk(id) return self.vehicles[id or 7].parts.CF8KTrunk:getItemContainer() end
    function side:trunkIds(id)
        local t = {}
        for _, i in ipairs(self:trunk(id).items) do t[#t + 1] = i:getID() end
        table.sort(t)
        return table.concat(t, ",")
    end

    side.players = {}
    function side:player(name)
        if not self.players[name] then
            local p = { class = "IsoPlayer", halo = {} }
            function p:getVehicle() return self.v end
            function p:getUsername() return name end
            function p:getPlayerNum() return 0 end
            function p:setHaloNote(t) self.halo[#self.halo + 1] = t end
            function p:reportEvent() end
            function p:getEmitter() return { isPlaying = function() return true end } end
            function p:getJoypadBind() return -1 end
            self.players[name] = p
        end
        return self.players[name]
    end
    function G.getPlayer() return side.me end

    -- 網路：玩家端指令送到伺服器，伺服器通知送給每個玩家端，都晚 LAG 毫秒、照送出順序到；sides.late＝第一批收東西的指令重傳，再晚這麼多
    function side:broadcast(msg)
        for _, s in ipairs(sides) do if s.kind == "client" then wire[#wire + 1] = { at = clock + sides.lag, to = s, msg = msg } end end
    end
    local function wireCopy(v)
        if type(v) ~= "table" then return v end
        if v.class then return newItem(v.def) end
        local t = {}
        for k, x in pairs(v) do t[k] = wireCopy(x) end
        return t
    end
    function G.sendClientCommand(player, module, command, args)
        if module ~= "cf8k" then return end
        commands[command] = (commands[command] or 0) + 1
        if kind ~= "client" then return side:fire("OnClientCommand", module, command, player, args) end
        local late = command == "moveItemsToTrunk" and sides.late or 0
        if late > 0 then sides.late = nil end
        wire[#wire + 1] = { at = clock + sides.lag + late, to = sides[1], msg = { "command", player:getUsername(), command, wireCopy(args) } }
    end
    function G.sendServerCommand(_, command, args) side:broadcast({ "serverCommand", command, args }) end
    function G.sendAddItemToContainer(container, item)
        for id, v in pairs(side.vehicles) do for pid, p in pairs(v.parts) do
            if p:getItemContainer() == container then side:broadcast({ "add", id, pid, item.def }) end
        end end
    end
    function G.sendRemoveItemFromContainer(container, item)
        for id, v in pairs(side.vehicles) do for pid, p in pairs(v.parts) do
            if p:getItemContainer() == container then side:broadcast({ "take", id, pid, item:getID() }) end
        end end
    end
    function side:receive(m)
        if m[1] == "seat" then self:player(m[2]).v = self.vehicles[m[3]] return end
        if m[1] == "command" then return self:fire("OnClientCommand", "cf8k", m[3], self:player(m[2]), m[4]) end
        if m[1] == "serverCommand" then return self:fire("OnServerCommand", "cf8k", m[2], m[3]) end
        if m[1] == "remove" then
            local s = self.squares[m[2] .. "," .. m[3]]
            if s and s.objects[m[4]] then s:removeAt(m[4]) end
            return
        end
        local c = self.vehicles[m[2]].parts[m[3]]:getItemContainer()
        if m[1] == "add" then c:AddItem(newItem(m[4])) else
            for _, i in ipairs(c.items) do if i:getID() == m[4] then c:Remove(i) break end end
        end
    end
    return side
end

local function advance(ms)
    local stop = clock + ms
    while clock < stop do
        clock = clock + 20
        local i = 1
        while wire[i] do
            if wire[i].at <= clock then
                local e = table.remove(wire, i)
                e.to:receive(e.msg)
            else i = i + 1 end
        end
        for _, s in ipairs(sides) do if s.kind ~= "server" and s.me then s:fire("OnPlayerUpdate", s.me) end end
    end
end

local function newServer(opts)
    local s = newSide("server", opts)
    s:load("upServer")
    if opts.prepare then opts.prepare(s) end
    if not opts.noPatch then s:load("guard") end
    s:fire("OnInitGlobalModData")
    return s
end
local function newClient(name, opts, kind)
    local c = newSide(kind or "client", opts)
    c:load("damnMenu")
    c:load("upClient")
    c.G.DAMN.Parts = { partIsInstalled = function() return true end }
    c.G.DAMN.VehicleMenu.addWindowOpenCloseSlice = function() end
    c:load("upMenu")
    if kind == "sp" then c:load("upServer") end
    if not opts.noPatch then c:load("collect") c:load("confirm") c:load("guard") end
    c:fire("OnInitGlobalModData")
    c:fire("OnGameBoot")
    c:fire("OnGameStart")
    c.me = c:player(name)
    return c
end
-- 開一局：伺服器＋玩家端。opts.lag 單程延遲（毫秒，預設 100）
local function game(opts, names)
    opts = opts or {}
    clock, wire, commands = 1000000, {}, {}
    sides = { lag = opts.lag or 100 }
    sides[1] = newServer(opts)
    for i, name in ipairs(names or { "driver" }) do sides[i + 1] = newClient(name, opts) end
    return table.unpack(sides)
end
-- 上下車也走網路：前面還有指令在路上就排在後面
local function seat(client, id)
    local msg = { "seat", client.me:getUsername(), id }
    if #wire == 0 then sides[1]:receive(msg) else wire[#wire + 1] = { at = clock + sides.lag, to = sides[1], msg = msg } end
end
local function board(client, id)
    client.me.v = client.vehicles[id]
    seat(client, id)
    client:fire("OnEnterVehicle", client.me)
end
local function leave(client) -- 引擎先讓人離開車，再觸發事件（ISExitVehicle.lua:49-62）
    client.me.v = nil
    seat(client, nil)
    client:fire("OnExitVehicle", client.me)
end
local function send(name, command, args) sides[1]:receive({ "command", name, command, args }) end
local function refused(server)
    local n = 0
    for _, k in pairs(server.G.MSP_SweeperCommandGuard.rejected) do n = n + k end
    return n
end
local function allIds(from, to) local t = {} for i = from, to do t[#t + 1] = i end return table.concat(t, ",") end
local function slices(client)
    local t = {}
    client.G.DAMN.VehicleMenu:onShowRadialMenu({ addSlice = function(_, text, texture, action) t[text] = { texture = texture, action = action } end },
        client.me, client.me.v)
    return t
end

-- 原版確認視窗：ISModalDialog.lua 原檔，外框與按鈕用假的
local function loadModal(client)
    local G = client.G
    G.UIFont = {}
    function G.getTextManager() return { getFontHeight = function() return 14 end, MeasureStringX = function() return 50 end } end
    function G.getSpecificPlayer() return client.me end
    G.UIManager = { setShowPausedMessage = function() end, getSpeedControls = function() end }
    G.MainScreen = {}
    G.JoypadState = { players = {} }
    function G.setJoypadFocus(_, ui) client.focus = ui if ui then ui:onGainJoypadFocus({}) end end
    G.string = setmetatable({ split = function(t) return { t } end }, { __index = string })
    string.split = string.split or function(t) return { t } end
    local panel = {}
    function panel:derive() return setmetatable({}, { __index = self }) end
    function panel:new(x, y, w, h) return setmetatable({ x = x, y = y, width = w, height = h }, { __index = self }) end
    for _, m in ipairs({ "setX", "setY", "setVisible", "removeFromUIManager", "onGainJoypadFocus", "onLoseJoypadFocus", "initialise", "addChild" }) do
        panel[m] = function() end
    end
    function panel:getMouseX() return 0 end
    function panel:getMouseY() return 0 end
    function panel:getWidth() return self.width end
    function panel:getHeight() return self.height end
    function panel:addToUIManager() client.dialog = self end
    function panel:setISButtonForA(b) self.a = b end
    function panel:setISButtonForB(b) self.b = b end
    G.ISPanel, G.ISPanelJoypad = panel, panel
    G.ISButton = { new = function(_, _, _, _, _, title, target, onclick)
        local b = { title = title, target = target, onclick = onclick }
        for _, m in ipairs({ "initialise", "instantiate", "enableAcceptColor", "enableCancelColor" }) do b[m] = function() end end
        function b:press() self.onclick(self.target, self) end
        return b
    end }
    client:load("modal")
end

-- ===== 情境 =====
local function premises()
    local function n(src, text) return select(2, src:gsub(text:gsub("%p", "%%%0"), "")) end
    local names = {}
    for name in SRC.upServer:gmatch("function CF8K%.Sweeper%.ServerHandlers%.([%w_]+)") do names[#names + 1] = name end
    table.sort(names)
    check("前提：上游伺服器處理器仍是這四個、從表上查", table.concat(names, " ") == "clearTrunk moveItemsToTrunk removeBloodOnSquare syncBrushes"
        and n(SRC.upServer, "CF8K.Sweeper.ServerHandlers[command](playerObj, args)") == 1)
    local cf8k = {}
    for name in SRC.upClient:gmatch('"cf8k", "([%w_]+)"') do cf8k[#cf8k + 1] = name end
    table.sort(cf8k)
    check("前提：上游玩家端送出點仍是四個", table.concat(cf8k, " ") == "clearTrunk moveItemsToTrunk removeBloodOnSquare syncBrushes")
    local c = newSide("client", {})
    c:load("upClient")
    local cars = {}
    for name, cfg in pairs(c.G.CF8K.Sweeper.allowedVehicles) do cars[#cars + 1] = name .. ":" .. cfg.trunkPart .. ":" .. cfg.brushesPart end
    table.sort(cars)
    check("前提：車種與兩個零件名", table.concat(cars, " ") == "Base.93fordElgin:CF8KTrunk:CF8KBrushes Base.93fordElginSpec:CF8KTrunk:CF8KBrushes")
    check("前提：選單的 slice 名與「清空後車廂」文字", n(SRC.upMenu, '"toggle_SweeperFunctions"') == 1 and n(SRC.upMenu, 'getText("IGUI_StreetSweeper_EmptyTrunk")') == 1)
end

local GROUND = {}
do -- 3×3 格、每格最多 6 件，共 50 件；夾著灰燼、整塊汙漬、血跡、收音機、椅子、雜物與屍體
    local id = 0
    for x = 99, 101 do for y = 99, 101 do
        local sq = { { sprite = "floors_exterior_01_1" }, blood = true, body = true }
        for k = 1, 6 do
            if k == 2 then sq[#sq + 1] = { sprite = "floors_burnt_01_1" } end
            if k == 4 then sq[#sq + 1] = { sprite = "furniture_seating_01_1" } end
            if k == 5 then sq[#sq + 1] = { sprite = "overlay_grime_floor_01_1" } end
            id = id + 1
            if id <= 50 then sq[#sq + 1] = { id = id, weight = 0.5 + (k % 3), shown = 0.5, radio = k == 3, class = k == 1 and "Clothing" or nil } end
        end
        sq[#sq + 1] = { sprite = "trash_01_1" }
        GROUND[x .. "," .. y] = sq
    end end
end
local function shape(side) -- 每格依序是哪些東西
    local t = {}
    for x = 99, 101 do for y = 99, 101 do
        local s, row = side.squares[x .. "," .. y], {}
        for _, o in ipairs(s.objects) do row[#row + 1] = o.item and o.item:getID() or o.of and "r" .. o.of or o.spriteName end
        t[#t + 1] = table.concat(row, " ")
    end end
    return table.concat(t, "|")
end
local function sprites(side, prefix) return select(2, shape(side):gsub(prefix, "")) end

local function suite()
    -- 正常清掃整趟
    for _, lag in ipairs({ 20, 100, 400 }) do
        local s, a, b = game({ world = GROUND, lag = lag }, { "driver", "friend" })
        board(a, 7)
        a.G.CF8K.Sweeper:start()
        advance(20000)
        local n = "延遲 " .. lag .. " ms："
        check(n .. "50 件都在後車廂、每件一份，三邊一樣", s:trunkIds() == allIds(1, 50) and a:trunkIds() == allIds(1, 50) and b:trunkIds() == allIds(1, 50),
            #s:trunk().items .. " 件")
        local left = 0
        for _, side in ipairs({ s, a, b }) do for _, sq in pairs(side.squares) do if sq:ids() ~= "" then left = left + 1 end end end
        check(n .. "地上 0 件，三邊一樣", left == 0)
        check(n .. "整趟 0 次拒絕", refused(s) == 0, "指令 " .. commands.moveItemsToTrunk .. " 筆")
        check(n .. "灰燼、整塊髒污三邊都是 0", sprites(s, "floors_burnt") + sprites(s, "overlay_grime") + sprites(a, "floors_burnt")
            + sprites(a, "overlay_grime") + sprites(b, "floors_burnt") + sprites(b, "overlay_grime") == 0)
        check(n .. "地板、椅子、雜物 9 格都還在，物件順序三邊相同", shape(b) == shape(s) and shape(a) == shape(s)
            and sprites(s, "floors_exterior") == 9 and sprites(s, "furniture") == 9 and sprites(s, "trash") == 9)
        check(n .. "屍體沒動、血跡清掉", #s:square(100, 100).bodies == 1 and #a:square(100, 100).bodies == 1 and not s:square(100, 100).blood)
        check(n .. "後車廂重量寫回零件", s.vehicles[7].parts.CF8KTrunk.content == s:trunk():getCapacityWeight())
        local flushed, onGround = true, 0
        for _, i in ipairs(s:trunk().items) do
            if i.class == "Clothing" and not i.flushedOnGround then flushed = false end
            if i:getWorldItem() ~= nil then onGround = onGround + 1 end
        end
        check(n .. "衣服先結算濕度再離地", flushed)
        check(n .. "後車廂裡的東西不再指著地上", onGround == 0)
        a.G.CF8K.Sweeper:clearTrunk()
        leave(a)
        advance(1000)
        check(n .. "下車前清空、下車關刷子：0 次拒絕，朋友那邊刷子停", refused(s) == 0 and #s:trunk().items == 0
            and not b.vehicles[7].parts.CF8KBrushes:getDoor():isOpen())
        check(n .. "清空後零件的重量也歸零", s.vehicles[7].parts.CF8KTrunk.content == 0)
    end

    -- 對照：同樣的地面，單機上游原樣收完的地上與後車廂，和多人補丁一樣
    do
        local only = { AllowItems = true, AllowBlood = true, AllowAshes = true, AllowGrime = true }
        clock, wire, commands, sides = 1000000, {}, {}, { lag = 20 }
        local plain = newClient("driver", { world = GROUND, sandbox = only, noPatch = true }, "sp")
        sides[1] = plain
        plain.me.v = plain.vehicles[7]
        plain:fire("OnEnterVehicle", plain.me)
        plain.G.CF8K.Sweeper:start()
        advance(20000)
        local s, a = game({ world = GROUND, sandbox = only })
        board(a, 7) a.G.CF8K.Sweeper:start() advance(20000)
        check("和單機上游原樣比：後車廂同樣 50 件、灰燼與髒污都清掉、地面同樣剩下的東西", plain:trunkIds() == allIds(1, 50)
            and s:trunkIds() == plain:trunkIds() and a:trunkIds() == plain:trunkIds() and shape(s) == shape(plain) and shape(a) == shape(plain)
            and sprites(plain, "floors_burnt") + sprites(plain, "overlay_grime") == 0)
    end

    local function pile(n, weight, from) -- 同一格 n 件
        local sq = { { sprite = "floors_exterior_01_1" } }
        for i = 1, n do sq[#sq + 1] = { id = (from or 0) + i, weight = weight or 1 } end
        return { ["100,100"] = sq }
    end
    local function item(id, before, extra)
        local d = { vehicleId = 7, x = 100, y = 100, id = id, before = before or 1, dirt = 0 } -- 要缺 before 就事後拿掉
        for k, v in pairs(extra or {}) do d[k] = v end
        return d
    end
    local function move(name, items, id) send(name, "moveItemsToTrunk", { vehicleId = id or 7, container = "CF8KTrunk", items = items }) end

    local s, a, b = game({ world = pile(5) }, { "driver", "friend" })
    board(a, 7)
    move("driver", { item(3) })
    advance(200)
    check("同格 5 件只要第 3 件：只拿到那件，三邊一樣", s:trunkIds() == "3" and s:square(100, 100):ids() == "1,2,4,5"
        and a:square(100, 100):ids() == "1,2,4,5" and b:square(100, 100):ids() == "1,2,4,5" and a:trunkIds() == "3")
    move("driver", { item(3) })
    move("driver", { item(3), item(3) })
    check("同一件重送：只收一次、不算拒絕", s:trunkIds() == "3" and refused(s) == 0)

    s, a, b = game({ world = pile(1) }, { "driver", "friend" })
    board(a, 7) board(b, 8)
    move("driver", { item(1) }) move("friend", { item(1, 1, { vehicleId = 8 }) }, 8)
    advance(200)
    check("兩台車搶同一件：只有一台拿到", s:trunkIds(7) == "1" and s:trunkIds(8) == "" and b:trunkIds(7) == "1" and b:trunkIds(8) == "")

    s, a = game({ world = pile(10, 1), capacity = 7 })
    board(a, 7) a.G.CF8K.Sweeper:start() advance(8000)
    check("車廂只放得下 7 件：剛好滿，其他留在地上，兩邊一樣", #s:trunk().items == 7 and a:trunkIds() == s:trunkIds()
        and a:square(100, 100):ids() == s:square(100, 100):ids() and #s:square(100, 100):getWorldObjects().raw == 3 and refused(s) == 0)
    check("車廂滿時有提示", table.concat(a.me.halo, "|"):find("TrunkFull", 1, true) ~= nil)
    move("driver", { item(8), item(9), item(10) })
    local updates = s.vehicles[7].parts.CF8KTrunk.updates
    move("driver", { item(8) })
    check("車廂滿了直接要：伺服器不收，也不重算車重", #s:trunk().items == 7 and refused(s) == 0 and s.vehicles[7].parts.CF8KTrunk.updates == updates)

    -- 滿了停在一堆東西旁：一秒內一樣重的只問一次；比較輕的照收
    s, a = game({ world = pile(100, 3), capacity = 2 })
    board(a, 7) a.G.CF8K.Sweeper:start() advance(3000)
    check("滿了停在 100 件一樣重的東西旁 3 秒：最多問 4 次放不放得下", a:trunk().asked >= 2 and a:trunk().asked <= 4, a:trunk().asked .. " 次")
    s, a = game({ world = { ["99,99"] = { { id = 1, weight = 9 } }, ["100,100"] = { { id = 2, weight = 3 }, { id = 3, weight = 1 } } }, capacity = 2 })
    board(a, 7) a.G.CF8K.Sweeper:start() advance(900)
    local _, notes = table.concat(a.me.halo, "|"):gsub("TrunkFull", "")
    check("放不下的旁邊有更輕的：同一秒內照收，幾種重量放不下也只提示一次", s:trunkIds() == "3" and notes == 1, notes .. " 次")

    -- 滿了之後後車廂清出空間：不用等滿一秒
    s, a = game({ world = pile(1, 2), capacity = 2 })
    for _, side in ipairs({ s, a }) do side:trunk().items = { newItem({ id = 90, weight = 2 }) } end
    board(a, 7) a.G.CF8K.Sweeper:start() advance(200)
    local held = s:trunkIds()
    send("driver", "clearTrunk", { vehicleId = 7, container = "CF8KTrunk" })
    advance(500)
    check("滿了之後清空：半秒內就繼續收", held == "90" and s:trunkIds() == "1", s:trunkIds())

    -- 重的（裝了東西的包）：看實際重量，不看顯示的重量
    s, a = game({ world = { ["100,100"] = { { id = 1, weight = 20, shown = 1 } } }, capacity = 10 })
    board(a, 7) a.G.CF8K.Sweeper:start() advance(3000)
    check("裝滿東西的包放不下：不送請求，留在地上", commands.moveItemsToTrunk == nil and a:square(100, 100):ids() == "1")
    check("放不下時一秒提示一次", #a.me.halo >= 2 and #a.me.halo <= 4, #a.me.halo .. " 次")
    s, a = game({ world = { ["99,99"] = { { id = 1, weight = 20, shown = 1 } }, ["100,100"] = { { id = 2, weight = 1 }, blood = true } }, capacity = 10 })
    board(a, 7) a.G.CF8K.Sweeper:start() advance(3000)
    check("前一格的包放不下：後面放得下的東西和血跡照清", s:trunkIds() == "2" and s:square(99, 99):ids() == "1" and not s:square(100, 100).blood)
    s, a = game({ world = { ["100,100"] = { { id = 1, weight = 1.3, shown = 1 } } } })
    for _, side in ipairs({ s, a }) do side:trunk().items = { newItem({ id = 90, weight = 398.70001 }) } end
    board(a, 7) a.G.CF8K.Sweeper:start() advance(3000)
    check("剛好裝滿（398.7＋1.3）：照引擎的算法收", s:trunk():containsID(1) and s:square(100, 100):ids() == "")

    -- 送出的那筆沒被處理：東西留著、重量先扣，5 秒後再要一次
    s, a = game({ world = pile(1, 5) })
    board(a, 7) a.G.CF8K.Sweeper:start()
    s.forbidden["100,100"] = true
    advance(4000)
    check("伺服器不收：東西留在地上，等回覆時先扣重量、不重複送", a:square(100, 100):ids() == "1" and s:square(100, 100):ids() == "1"
        and commands.moveItemsToTrunk == 1 and a.G.CF8K.Sweeper:getSpaceRemaining() == 395 and #a:trunk().items == 0)
    s.forbidden = {}
    advance(3000)
    check("逾時後可以再撿到", s:trunkIds() == "1" and a:trunkIds() == "1" and commands.moveItemsToTrunk == 2 and a.G.CF8K.Sweeper:getSpaceRemaining() == 395)

    s, a = game({ world = pile(2), forbidden = { ["100,100"] = true } })
    board(a, 7) a.G.CF8K.Sweeper:start() advance(3000)
    check("別人安全屋裡的東西：玩家端不要、也不擋別的", commands.moveItemsToTrunk == nil)
    move("driver", { item(1) })
    check("別人安全屋裡的東西：直接要，伺服器也不收", s:trunkIds() == "" and s:square(100, 100):ids() == "1,2")

    s, a = game({ world = { ["100,100"] = { { sprite = "floors_exterior_01_1" }, { id = 1, weight = 1, class = "AnimalInventoryItem" }, { id = 2, weight = 2 } } } })
    board(a, 7) a.G.CF8K.Sweeper:start() advance(3000)
    check("動物不收也不要，同格其他東西照收", s:trunkIds() == "2" and s:square(100, 100):ids() == "1" and a.G.CF8K.Sweeper:getSpaceRemaining() == 398)

    for _, weight in ipairs({ 1, 3 }) do -- 輕的先收：收音機先、收音機後
        s, a = game({ world = { ["100,100"] = { { sprite = "floors_exterior_01_1" }, { id = 1, weight = weight, radio = true }, { id = 2, weight = 2 } } } })
        board(a, 7) a.G.CF8K.Sweeper:start() advance(1000)
        check("收音機（重 " .. weight .. "）和排在它後面的東西同一批：一次都收到", s:trunkIds() == "1,2" and a:trunkIds() == "1,2"
            and commands.moveItemsToTrunk == 1 and #s:square(100, 100).objects == 1 and #a:square(100, 100).objects == 1)
    end

    -- 物件順序兩邊不同：不收
    s, a = game({ world = pile(4) })
    board(a, 7)
    local noBefore = item(4)
    noBefore.before = nil
    move("driver", { item(1, 0), item(2, 2), item(3, "1"), noBefore })
    check("這格的地形物件和伺服器不同、數量是字串或沒帶：不收", s:trunkIds() == "" and s:square(100, 100):ids() == "1,2,3,4")
    move("driver", { item(4) })
    check("同一件數量對了就收", s:trunkIds() == "4")

    -- 灰燼與整塊髒污：伺服器清掉，三邊都不見
    local FLOOR, ASH, ASH2, GRIME, CHAIR = { sprite = "floors_exterior_01_1" }, { sprite = "floors_burnt_01_1" }, { sprite = "floors_burnt_01_2" },
        { sprite = "overlay_grime_floor_01_43" }, { sprite = "furniture_seating_01_1" }
    local function row(side, x) -- 一格依序是哪些東西
        local t = {}
        for _, o in ipairs(side:square(x or 100, 100).objects) do t[#t + 1] = o.item and o.item:getID() or o.of and "r" .. o.of or o.spriteName end
        return table.concat(t, " ")
    end
    local function same(text, x) return row(s, x) == text and row(a, x) == text and row(b, x) == text end
    local REST = "floors_exterior_01_1 furniture_seating_01_1"

    -- 收物品關著（伺服器與玩家端都關）：灰燼照清，別人接著拿走東西時不會拿錯
    s, a, b = game({ world = { ["100,100"] = { FLOOR, ASH, { id = 1, weight = 1 }, GRIME, { id = 2, weight = 1 }, CHAIR, ASH2 } },
        sandbox = { AllowAshes = true, AllowGrime = true, SpriteWhitelist = "" } }, { "driver", "friend" })
    board(a, 7) a.G.CF8K.Sweeper:start() advance(1000)
    check("收物品關著：灰燼兩種圖與髒污都清掉，東西與椅子沒動，三邊一樣", same("floors_exterior_01_1 1 2 furniture_seating_01_1") and refused(s) == 0, row(s))
    check("灰燼與髒污不進後車廂、不重算車重、不重複要", #s:trunk().items == 0 and s.vehicles[7].parts.CF8KTrunk.updates == nil and commands.moveItemsToTrunk == 1)
    s:square(100, 100):transmitRemoveItemFromSquare(s:square(100, 100).objects[2])
    advance(500)
    check("灰燼清掉後別人拿走第 1 件：三邊看到的都是第 1 件不見", same("floors_exterior_01_1 2 furniture_seating_01_1"))

    -- 同一格灰燼＋一批收不完的東西＋椅子：不用等 5 秒再要一次就全部做完
    for _, lag in ipairs({ 20, 100, 400 }) do
        local sq = { FLOOR, ASH, { id = 90, weight = 1, radio = true } }
        for i = 1, 12 do sq[#sq + 1] = { id = i, weight = 1 } end
        sq[#sq + 1] = CHAIR
        sq[#sq + 1] = GRIME
        s, a, b = game({ world = { ["100,100"] = sq }, lag = lag }, { "driver", "friend" })
        board(a, 7) a.G.CF8K.Sweeper:start() advance(1800 + 2 * lag)
        check("延遲 " .. lag .. " ms：同格灰燼、髒污、13 件東西、椅子：一輪做完，只剩地板與椅子，三邊一樣", same(REST)
            and s:trunkIds() == allIds(1, 12) .. ",90" and a:trunkIds() == s:trunkIds() and refused(s) == 0, row(s))
    end

    -- 灰燼先清掉、收東西的那批晚到：東西一件都不漏，不用等 5 秒再要一次
    for _, late in ipairs({ 0, 800 }) do
        s, a, b = game({ world = { ["100,100"] = { FLOOR, ASH, { id = 1, weight = 1 }, { id = 2, weight = 1 }, GRIME, { id = 3, weight = 1 }, { id = 4, weight = 1 },
            { id = 5, weight = 1 }, { id = 6, weight = 1 }, CHAIR, ASH2 } }, lag = 100 }, { "driver", "friend" })
        sides.late = late
        board(a, 7) a.G.CF8K.Sweeper:start() advance(1800)
        check("第一批晚 " .. late .. " ms 到：6 件都收到、灰燼與髒污清掉，三邊一樣", same(REST) and s:trunkIds() == "1,2,3,4,5,6" and a:trunkIds() == s:trunkIds(), row(s))
    end
    -- 一格的灰燼分成兩批、第一批晚到，車已經開走
    s, a, b = game({ world = { ["100,100"] = { FLOOR, ASH, GRIME, ASH2, CHAIR, GRIME, ASH, GRIME, ASH2 } } }, { "driver", "friend" })
    sides.late = 800
    board(a, 7) a.G.CF8K.Sweeper:start() advance(600)
    a.vehicles[7].x = 103 s.vehicles[7].x = 103
    advance(1500)
    check("一格 7 堆分兩批、第一批晚到、車已開走：都清掉", same(REST) and commands.moveItemsToTrunk == 2, row(s))
    -- 開得快、每次清的間隔比來回長：前一堆的通知先到，才掃到下一堆一樣的
    s, a, b = game({ world = { ["100,100"] = { FLOOR, ASH, ASH, ASH, CHAIR, GRIME } }, lag = 20 }, { "driver", "friend" })
    board(a, 7) a.vehicles[7].kmh = 26 a.G.CF8K.Sweeper:start() advance(2000)
    check("間隔比來回長：4 堆在 2 秒內清完，不用等 5 秒再要", same(REST), row(s))
    -- 開過去就離開那一格，來回要 800 毫秒：在刷子下要過的都清得掉
    s, a, b = game({ world = { ["100,100"] = { FLOOR, ASH, { id = 1, weight = 1 }, { id = 2, weight = 1 }, { id = 3, weight = 1 }, { id = 4, weight = 1 },
        { id = 5, weight = 1 }, CHAIR } }, lag = 400 }, { "driver", "friend" })
    board(a, 7) a.G.CF8K.Sweeper:start() advance(600)
    a.vehicles[7].x = 103 s.vehicles[7].x = 103
    advance(2000)
    check("還沒回覆就開走：東西與灰燼都清掉", same(REST) and s:trunkIds() == "1,2,3,4,5", row(s))
    -- 伺服器一直不給的東西不擋灰燼
    s, a, b = game({ world = { ["100,100"] = { FLOOR, ASH, { id = 1, weight = 1 }, { id = 2, weight = 1 }, { id = 3, weight = 1 }, { id = 4, weight = 1 },
        { id = 5, weight = 1 } } } }, { "driver", "friend" })
    s.forbidden["100,100"] = "loot"
    board(a, 7) a.G.CF8K.Sweeper:start() advance(1000)
    check("伺服器不給的東西不會讓灰燼一直等", same("floors_exterior_01_1 1 2 3 4 5") and #s:trunk().items == 0, row(s))

    -- 收不了的東西不擋灰燼
    s, a, b = game({ world = { ["100,100"] = { FLOOR, ASH, { id = 1, weight = 9 } } }, capacity = 2 }, { "driver", "friend" })
    board(a, 7) a.G.CF8K.Sweeper:start() advance(1000)
    check("後車廂放不下旁邊的東西：灰燼照清", same("floors_exterior_01_1 1") and #s:trunk().items == 0)

    -- 安全屋：能不能動照原版清灰燼的規則，和能不能拿東西分開
    for _, where in ipairs({ "兩端", "伺服器" }) do
        s, a, b = game({ world = { ["100,100"] = { FLOOR, { id = 1, weight = 1 }, CHAIR, ASH }, ["101,100"] = { FLOOR, GRIME, { id = 2, weight = 1 } } } }, { "driver", "friend" })
        s.forbidden = { ["100,100"] = "interact", ["101,100"] = "loot" }
        if where == "兩端" then a.forbidden = s.forbidden end
        board(a, 7) a.G.CF8K.Sweeper:start() advance(1500)
        check("安全屋（" .. where .. "看得到）：不能動的格子灰燼留著、東西照收；不能拿東西的格子反過來", same(REST .. " floors_burnt_01_1")
            and same("floors_exterior_01_1 2", 101) and s:trunkIds() == "1" and refused(s) == 0, row(s) .. "｜" .. row(s, 101))
        if where == "兩端" then
            local sent = commands.moveItemsToTrunk
            advance(6000)
            check("安全屋：玩家端一直不要那堆灰燼", commands.moveItemsToTrunk == sent)
        else
            s.forbidden = {}
            local sent = commands.moveItemsToTrunk
            advance(2000)
            check("伺服器沒清：5 秒內不重複要", row(s) == REST .. " floors_burnt_01_1" and commands.moveItemsToTrunk == sent)
            advance(4000)
            check("伺服器沒清：5 秒後再要一次就清掉", same(REST) and row(s, 101) == "floors_exterior_01_1")
        end
    end

    -- 換車：舊車要過、還沒清掉的，新車馬上能要
    s, a, b = game({ world = { ["100,100"] = { FLOOR, ASH } } }, { "driver", "friend" })
    s.forbidden["100,100"] = true
    board(a, 7) a.G.CF8K.Sweeper:start() advance(600)
    leave(a) s.forbidden = {}
    a.vehicles[8].x = 100 s.vehicles[8].x = 100
    board(a, 8) a.G.CF8K.Sweeper:start() advance(600)
    check("換車後：舊車沒清掉的灰燼，新車馬上能清", same("floors_exterior_01_1"))

    -- 直接送請求的反面
    local function ground(list, opts)
        opts = opts or {}
        opts.world = { ["100,100"] = list }
        s, a, b = game(opts, { "driver", "friend" })
        board(a, 7)
    end
    local function dirt(before, sprite, extra)
        local d, n = { vehicleId = 7, x = 100, y = 100, sprite = sprite or "floors_burnt_01_1", before = before, dirt = 0 }, 0
        for _, o in ipairs(a:square(100, 100).objects) do -- 駕駛畫面上前面有幾堆
            if not o.item and not o.of then
                if n == before then break end
                n = n + 1
                if o.spriteName:find("^floors_burnt_01_[12]$") or o.spriteName:find("^overlay_grime_floor_01_") then d.dirt = d.dirt + 1 end
            end
        end
        for k, v in pairs(extra or {}) do d[k] = v end
        return d
    end
    ground({ FLOOR, ASH, CHAIR, ASH, GRIME })
    local all = row(s)
    move("friend", { dirt(1) })
    check("清灰燼：不在車上，拒絕，灰燼還在", refused(s) == 1 and row(s) == all)
    move("driver", { dirt(2, "furniture_seating_01_1") }) move("driver", { dirt(0, "floors_exterior_01_1") }) move("driver", { dirt(1, "floors_burnt_01_0") })
    move("driver", { dirt(4, "overlay_grime_wall_01_1") }) move("driver", { dirt(1, 5) }) move("driver", { dirt(1, { "floors_burnt_01_1" }) })
    check("清灰燼：指定椅子、地板、燒焦地板、牆上髒污、不是圖名，都拒絕，什麼都沒動", refused(s) == 7 and row(s) == all)
    move("driver", { dirt(1, nil, { x = 131 }) }) move("driver", { dirt(1, nil, { x = 0 / 0 }) }) move("driver", { dirt(1, nil, { vehicleId = "7" }) })
    check("清灰燼：超過 30 格、座標不是數、沒有車號，都拒絕", refused(s) == 10 and row(s) == all)
    move("driver", { dirt(1, nil, { id = 1 }) }) move("driver", { { vehicleId = 7, x = 100, y = 100, before = 1 } })
    move("driver", { { vehicleId = 7, x = 100, y = 100, id = "1", before = 1 } }) move("driver", { dirt(1, nil, { id = "1" }) })
    check("同時說要收東西又要清灰燼、兩個都沒說、編號不是數字，都拒絕", refused(s) == 14 and row(s) == all)
    move("driver", { dirt(2) }) move("driver", { dirt(0) }) move("driver", { dirt(4) }) move("driver", { dirt(9) }) move("driver", { dirt("1") })
    move("driver", { dirt(nil) }) move("driver", { dirt(1, "floors_burnt_01_2") }) move("driver", { dirt(1, nil, { vehicleId = 8 }) })
    check("清灰燼：那個位置是椅子、地板、髒污或沒有東西，圖名不同，別台車要的：不清、不算拒絕", refused(s) == 14 and row(s) == all)
    move("driver", { dirt(3) })
    advance(300)
    check("清灰燼：同格兩堆只清指定的那一堆", same("floors_exterior_01_1 floors_burnt_01_1 furniture_seating_01_1 overlay_grime_floor_01_43"))
    move("driver", { dirt(3) }) -- 重送：那個位置已經是髒污
    check("清灰燼：重送不會清到遞補上來的髒污", row(s):find("overlay_grime", 1, true) ~= nil and refused(s) == 14)
    s.vehicles[7].x = 130
    move("driver", { dirt(3, "overlay_grime_floor_01_43") })
    check("清髒污：車位落後 30 格以內照清", not row(s):find("overlay_grime", 1, true) and refused(s) == 14)

    ground({ FLOOR, { id = 1, weight = 1, radio = true }, ASH, { id = 2, weight = 1 }, { sprite = "floors_burnt_01_1", containers = 1 },
        { sprite = "floors_burnt_01_1", class = "IsoThumpable" }, { sprite = "floors_burnt_01_1", floor = true } })
    for i = 2, 4 do move("driver", { dirt(i) }) end
    check("有容器的、玩家蓋的、當地板用的，圖是灰燼也不清", #s:square(100, 100).objects == 8 and refused(s) == 0)
    move("driver", { dirt(1) })
    check("地上的東西與收音機不算位置", #s:square(100, 100).objects == 7 and s:square(100, 100):ids() == "1,2")

    -- 位置核對：比伺服器多的要剛好是剛清掉的灰燼；少的、多別的、多太多的、隔太久的都不收
    local function pick(id, before, n) return { vehicleId = 7, x = 100, y = 100, id = id, before = before, dirt = n } end
    local function heap() ground({ FLOOR, ASH, CHAIR, GRIME, { id = 1, weight = 1 }, { id = 2, weight = 1 }, { id = 3, weight = 1 } }) end
    heap()
    move("driver", { pick(1, 5, 3) }) move("driver", { pick(1, 3, 1) })
    check("沒清過灰燼：多一堆、少一堆都不收", s:trunkIds() == "")
    move("driver", { dirt(3, "overlay_grime_floor_01_43"), pick(1, 5, 3), pick(1, 2, 0), pick(1, 4, 1), pick(1, 3, 2) })
    check("清掉一堆：多兩堆、少一堆、多的是椅子、少椅子多灰燼，都不收", s:trunkIds() == "")
    move("driver", { pick(1, "4", 2), pick(1, 4, "2"), pick(1, 0 / 0, 2), pick(1, 4, 0 / 0), pick(1, nil, 2), pick(1, 4) })
    check("位置缺了或不是數字：不收", s:trunkIds() == "")
    move("driver", { pick(1, 4, 2), dirt(1), pick(2, 4, 2), pick(3, 2, 0) })
    advance(500)
    check("清掉一堆收一件、清掉兩堆再收：多一堆、多兩堆、一樣多都收，三邊一樣", s:trunkIds() == "1,2,3" and same(REST), row(s))
    for _, e in ipairs({ { 1900, true }, { 4100, false } }) do -- 時鐘從 2 秒分界的整點開始
        heap()
        move("driver", { dirt(1) })
        advance(e[1])
        move("driver", { pick(1, 4, 2) })
        check("清掉灰燼 " .. e[1] .. " ms 後才到的舊位置：" .. (e[2] and "收" or "不收"), (s:trunkIds() == "1") == e[2])
    end
    heap()
    move("driver", { dirt(1) }) advance(1900) move("driver", { dirt(2, "overlay_grime_floor_01_43") }) advance(300)
    move("driver", { pick(1, 4, 2) })
    check("清掉後換了一次表：還是算", s:trunkIds() == "1")
    heap()
    move("driver", { dirt(1) }) advance(3900) move("driver", { pick(9, 4, 2) }) advance(300)
    move("driver", { pick(1, 4, 2) })
    check("中間有別的請求來問過，也不會記超過 4 秒", s:trunkIds() == "")
    s, a, b = game({ world = { ["100,100"] = { FLOOR, ASH }, ["101,100"] = { FLOOR, { id = 1, weight = 1 } } } }, { "driver", "friend" })
    board(a, 7)
    local next = { vehicleId = 7, x = 101, y = 100, id = 1, before = 2, dirt = 1 }
    move("driver", { dirt(1), next })
    check("別格剛清掉的不算這一格的", s:trunkIds() == "")
    -- 同格兩堆灰燼的兩個請求到的順序反過來
    heap()
    local late = dirt(3, "overlay_grime_floor_01_43")
    move("driver", { dirt(1) }) move("driver", { late }) advance(300)
    check("前面那堆先清掉：後面那堆的舊位置照樣認得", same(REST .. " 1 2 3"), row(s))
    -- 兩堆一樣的灰燼、後面剛清掉一堆髒污：要哪一堆就清哪一堆，不清前面那堆（玩家端記的是這一堆，清錯的話它 5 秒內不再要）
    ground({ FLOOR, ASH, ASH, GRIME })
    move("driver", { dirt(3, "overlay_grime_floor_01_43") }) advance(300)
    local first, second = a:square(100, 100).objects[2], a:square(100, 100).objects[3]
    move("driver", { dirt(2) }) advance(300)
    local left = a:square(100, 100).objects
    check("一樣的灰燼有兩堆：清的是指定的那堆", #left == 2 and left[2] == first and left[2] ~= second, row(s))
    -- 駕駛的畫面多一張伺服器沒有的椅子，同一格又剛清過灰燼：不收，他的畫面才不會少掉真的那張
    s, a, b = game({ world = { ["100,100"] = { FLOOR, ASH, CHAIR, { id = 1, weight = 1 } } } }, { "driver", "friend" })
    table.insert(a:square(100, 100).objects, 3, a:square(100, 100).objects[3])
    board(a, 7) a.G.CF8K.Sweeper:start() advance(1500)
    check("剛清過灰燼、畫面上多一張椅子：東西留著", row(s) == REST .. " 1" and row(a) == "floors_exterior_01_1 furniture_seating_01_1 furniture_seating_01_1 1", row(a))
    -- 多的是一堆灰燼也一樣，5 秒後重試也不收
    s, a, b = game({ world = { ["100,100"] = { FLOOR, ASH, ASH2, CHAIR, { id = 1, weight = 1 } } } }, { "driver", "friend" })
    s:square(100, 100):removeAt(3)
    board(a, 7) a.G.CF8K.Sweeper:start() advance(12000)
    check("畫面上多一堆伺服器沒有的灰燼：重試也不收，椅子還在", row(s) == REST .. " 1" and row(a) == "floors_exterior_01_1 floors_burnt_01_2 furniture_seating_01_1 1", row(s) .. "｜" .. row(a))

    s, a, b = game({ world = { ["100,100"] = { FLOOR, { sprite = "floors_burnt_01_1", multi = true } },
        ["101,100"] = { FLOOR, { sprite = "furniture_seating_01_1", multi = true } } } }, { "driver", "friend" })
    board(a, 7) move("driver", { dirt(1) }) advance(300)
    check("多格家具只燒掉一格：清灰燼不連累旁邊那格", same("floors_exterior_01_1") and same(REST, 101))

    -- 伺服器的沙盒選項各關一個，玩家端以為都開著：同一批只擋關掉的那種
    for _, off in ipairs({ "AllowItems", "AllowAshes", "AllowGrime" }) do
        ground({ FLOOR, ASH, CHAIR, GRIME, { id = 1, weight = 1 } })
        local set = {}
        for k, v in pairs(ALL_ON) do set[k] = v end
        set[off] = nil
        s.G.SandboxVars.CF8KSweeper = set
        move("driver", { dirt(3, "overlay_grime_floor_01_43"), { vehicleId = 7, x = 100, y = 100, id = 1, before = off == "AllowGrime" and 4 or 3, dirt = off == "AllowGrime" and 2 or 1 }, dirt(1) })
        advance(300)
        local want = { AllowItems = REST .. " 1", AllowAshes = "floors_exterior_01_1 floors_burnt_01_1 furniture_seating_01_1",
            AllowGrime = REST .. " overlay_grime_floor_01_43" }
        check(off .. " 關著：只擋那一種，同批其他照做，算一次拒絕", same(want[off]) and refused(s) == 1 and #s:trunk().items == (off == "AllowItems" and 0 or 1), row(s))
    end

    -- 換車：上一台還沒送出的，不會進下一台
    s, a = game({ world = pile(3) })
    board(a, 7) a.G.CF8K.Sweeper:start() advance(60)
    local pending = #a.G.CF8K.itemMoveBuffer
    leave(a) board(a, 8) a.G.CF8K.Sweeper:start() a.vehicles[8].x = 200 s.vehicles[8].x = 120
    advance(1000)
    check("換車：上一台沒送完的不會進這一台", pending > 0 and s:trunkIds(8) == "" and s:square(100, 100):ids() == "1,2,3" and refused(s) == 0, "剩 " .. pending .. " 件")

    -- 換車：舊車還在等的，不佔新車的空間、新車也能收
    s, a = game({ world = { ["100,100"] = { { id = 1, weight = 2 } }, ["104,100"] = { { id = 2, weight = 1 } } }, capacity = 2 })
    s.forbidden["100,100"] = true
    board(a, 7) a.G.CF8K.Sweeper:start() advance(400)
    leave(a) board(a, 8) a.G.CF8K.Sweeper:start() advance(400)
    check("換車後 1 秒內：新車旁邊的東西照收，不被舊車在等的擋住", s:trunkIds(8) == "2", "剩餘 " .. a.G.CF8K.Sweeper:getSpaceRemaining())
    a.vehicles[8].x = 100 s.vehicles[8].x = 100
    s.forbidden = {}
    a:trunk(8).capacity = 9 s:trunk(8).capacity = 9
    advance(400)
    check("換車後：舊車沒收到的，新車馬上能收", s:trunkIds(8) == "1,2")

    -- 停掃：最後不滿一批的先送出，下車時不會被當成不在車上
    s, a = game({ world = pile(3) })
    board(a, 7) a.G.CF8K.Sweeper:start() advance(60)
    pending = #a.G.CF8K.itemMoveBuffer
    a.G.CF8K.Sweeper:stop()
    advance(500)
    leave(a)
    advance(500)
    check("停掃再下車：已經掃到的都收進後車廂、0 次拒絕", pending > 0 and #s:trunk().items == pending and refused(s) == 0, pending .. " 件")

    -- 收東西的反面
    s, a = game({ world = pile(4) }, { "driver", "friend" })
    board(a, 7)
    local copy = newItem({ id = 77, weight = 1 })
    for _, bad in ipairs({ "Base.ScrapMetal", copy, 5 }) do move("driver", { bad }) end
    check("字串、物品、數字：都不收、算拒絕", s:trunkIds() == "" and refused(s) == 3)
    move("driver", { item(1, 1, { x = 0 / 0 }) }) move("driver", { item(1, 1, { x = "100" }) }) move("driver", { item(1, 1, { x = 131 }) })
    move("driver", { item(1, 1, { y = 69 }) })
    check("座標不是數、超過 30 格：拒絕", refused(s) == 7)
    move("driver", { item(1, 1, { vehicleId = 8, x = 500 }) })
    check("上一台車留下的：再遠也不收、不算拒絕", refused(s) == 7 and s:trunkIds() == "")
    move("driver", { {} }) move("driver", "x") move("driver", nil)
    move("friend", { item(1) })
    local many = {}
    for i = 1, 21 do many[i] = item(i) end
    move("driver", many)
    check("一批超過 20 件：整批拒絕", refused(s) == 12 and s:trunkIds() == "")
    send("driver", "moveItemsToTrunk", { vehicleId = 7, container = "GloveBox", items = { item(1) } })
    move("driver", { item(1, 1, { vehicleId = 8 }) }, 8)
    check("不在車上、別的車、別的容器、沒帶東西：都拒絕，什麼都沒動", refused(s) == 14 and s:trunkIds() == "" and s:trunkIds(8) == ""
        and #s.vehicles[7].parts.GloveBox:getItemContainer().items == 0 and s:square(100, 100):ids() == "1,2,3,4")
    s.vehicles[7].x = 130
    move("driver", { item(1) })
    check("車位落後 30 格以內：照收", s:trunkIds() == "1" and refused(s) == 14)
    s.G.SandboxVars.CF8KSweeper = { AllowItems = false }
    s.vehicles[7].x = 100
    move("driver", { item(2) })
    check("收物品關著：拒絕", s:trunkIds() == "1" and refused(s) == 15)

    -- 其他三個指令
    s, a = game({ world = { ["100,100"] = { blood = true } } }, { "driver", "friend" })
    board(a, 7)
    local function fill() s:trunk().items = { newItem({ id = 1, weight = 1 }) } end
    fill()
    send("friend", "clearTrunk", { vehicleId = 7, container = "CF8KTrunk" })
    s:player("friend").v = s.vehicles[8]
    send("friend", "clearTrunk", { vehicleId = 7, container = "CF8KTrunk" })
    s:player("friend").v = s.vehicles[9]
    send("friend", "clearTrunk", { vehicleId = 9, container = "CF8KTrunk" })
    s.vehicles[7].parts.GloveBox:getItemContainer().items = { newItem({ id = 2, weight = 1 }) }
    send("driver", "clearTrunk", { vehicleId = 7, container = "GloveBox" })
    check("清空：不在車上、別的車、別的車種、別的容器都拒絕", refused(s) == 4 and #s:trunk().items == 1
        and #s.vehicles[7].parts.GloveBox:getItemContainer().items == 1)
    s:player("friend").v = s.vehicles[7]
    send("friend", "clearTrunk", { vehicleId = 7, container = "CF8KTrunk" })
    check("清空：乘客可以", #s:trunk().items == 0 and refused(s) == 4)
    s:player("friend").v = nil
    local sq = s:square(100, 100)
    local function blood(name, x, y, z) send(name, "removeBloodOnSquare", { x = x, y = y, z = z }) end
    blood("friend", 100, 100, 0) blood("driver", 0 / 0, 100, 0) blood("driver", "100", 100, 0) blood("driver", 100, 100, 1)
    blood("driver", 100, nil, 0)
    s.vehicles[7].x = 151 blood("driver", 100, 100, 0)
    check("清血跡：不在車上、座標不對、別的樓層、超過 50 格都拒絕", refused(s) == 10 and sq.blood)
    s.vehicles[7].x = 150 blood("driver", 100, 100, 0)
    check("清血跡：車位落後 50 格以內照清", not sq.blood and refused(s) == 10)
    s.G.SandboxVars.CF8KSweeper = { AllowBlood = false }
    blood("driver", 100, 100, 0)
    s.G.SandboxVars.CF8KSweeper = nil
    blood("driver", 100, 100, 0)
    check("清血跡關著、沒有這組設定：拒絕", refused(s) == 12)
    local function brushes(name, args) wire = {} send(name, "syncBrushes", args) return #wire > 0 and wire[1].msg[3] end
    check("刷子：不在車上不能開", not brushes("friend", { vehicleId = 7, brushesPartId = "CF8KBrushes", state = true }) and refused(s) == 13)
    local got = brushes("driver", { vehicleId = 7, brushesPartId = "CF8KBrushes", state = true, extra = "x" })
    check("刷子：車上的人能開，只轉送三個欄位", got and got.state == true and got.vehicleId == 7 and got.brushesPartId == "CF8KBrushes" and got.extra == nil)
    got = brushes("friend", { vehicleId = 7, brushesPartId = "CF8KBrushes", state = false })
    check("刷子：下了車也能關", got and got.state == false and refused(s) == 13)
    local none = true
    for _, args in ipairs({ { vehicleId = 9, brushesPartId = "CF8KBrushes", state = false }, { vehicleId = 7, brushesPartId = "GloveBox", state = false },
        { vehicleId = 7, brushesPartId = "CF8KBrushes" }, { vehicleId = "7", brushesPartId = "CF8KBrushes", state = false },
        { vehicleId = 99, brushesPartId = "CF8KBrushes", state = false }, { vehicleId = 7.5, brushesPartId = "CF8KBrushes", state = false } }) do
        if brushes("driver", args) then none = false end
    end
    check("刷子：別的車種、別的零件、沒帶狀態、沒有這台車、編號不是整數都不轉送", none and refused(s) == 19)
    local ok = true
    for _, name in ipairs({ "clearTrunk", "removeBloodOnSquare", "syncBrushes", "moveItemsToTrunk" }) do ok = pcall(send, "driver", name, nil) and ok end
    check("沒帶內容：不丟錯、算拒絕", ok and refused(s) == 23)
    s.printed = {}
    send("a\nb", "clearTrunk", {})
    check("帳號有換行：log 仍是一行", #s.printed == 1 and s.printed[1]:find("from a?b: refused", 1, true) ~= nil)
    s.printed = {}
    for _ = 1, 1000 do send("spammer", "clearTrunk", {}) end
    check("同一人連續 1,000 次拒絕只印 4 行", #s.printed == 4 and s.printed[1]:find("clearTrunk from spammer: refused, not in that sweeper (1 total)", 1, true) ~= nil)

    -- 清空後車廂的確認視窗
    for _, kind in ipairs({ "client", "sp" }) do
        clock, wire, commands = 1000000, {}, {}
        sides = { lag = 20 }
        sides[1] = kind == "client" and newServer({}) or nil
        local c = newClient("driver", {}, kind)
        sides[#sides + 1] = c
        loadModal(c)
        local n = kind == "sp" and "單機" or "多人"
        local home = kind == "sp" and c or sides[1]
        c.me.v = c.vehicles[7] home:player("driver").v = home.vehicles[7]
        c:fire("OnEnterVehicle", c.me)
        local function open() c.dialog = nil slices(c).IGUI_StreetSweeper_EmptyTrunk.action() return c.dialog end
        home:trunk().items = { newItem({ id = 1, weight = 1 }) }
        local d = open()
        check(n .. "：視窗內容照上游", d and d.text == "IGUI_StreetSweeper_EmptyTrunk_Confirm" and d.yesno == true and d.player == 0)
        check(n .. "：沒用手把時不搶焦點", c.focus == nil)
        d.no:press()
        c.G.JoypadState.players[1] = {}
        d = open()
        check(n .. "：用手把時焦點在視窗上", c.focus == d)
        d.b:press()
        c.G.JoypadState.players[1] = nil
        d = open() d.removeIfJoypadDeactivated = true d:onJoypadBeforeDeactivate({})
        d = open() d:destroy()
        advance(200)
        check(n .. "：按「否」、手把取消、關掉視窗都不清空", commands.clearTrunk == nil and #home:trunk().items == 1)
        d = open() d.yes:press()
        advance(200)
        check(n .. "：按「是」清空", commands.clearTrunk == 1 and #home:trunk().items == 0)
        d = open()
        c.me.v = nil c:fire("OnExitVehicle", c.me)
        check(n .. "：視窗開著時下車，按「是」不出錯、不清空", pcall(d.yes.press, d.yes) and commands.clearTrunk == 1)
        c.me.v = c.vehicles[7] c:fire("OnEnterVehicle", c.me)
        d = open()
        c.me.v = nil c:fire("OnExitVehicle", c.me)
        c.me.v = c.vehicles[8] c:fire("OnEnterVehicle", c.me)
        d.yes:press()
        check(n .. "：視窗開著時換到另一台，按「是」不清空", commands.clearTrunk == 1)
    end
    do -- 對照：上游原樣按「否」也清空；這項 FAIL＝上游自己修好了，確認視窗補丁可以退場
        clock, wire, commands, sides = 1000000, {}, {}, { lag = 20 }
        local c = newClient("driver", { noPatch = true }, "sp")
        sides[1] = c
        loadModal(c)
        c.me.v = c.vehicles[7] c:fire("OnEnterVehicle", c.me)
        c:trunk().items = { newItem({ id = 1, weight = 1 }) }
        slices(c).IGUI_StreetSweeper_EmptyTrunk.action()
        c.dialog.no:press()
        check("對照：上游原樣按「否」會清空", commands.clearTrunk == 1 and #c:trunk().items == 0)
    end

    -- 選單其他片照上游；多人不顯示自動刪除
    s, a = game()
    board(a, 7)
    local list = slices(a)
    check("多人：選單有開始清掃與清空、沒有自動刪除", list.IGUI_TRANSLATION_FOR_START_SWEEPING ~= nil and list.IGUI_StreetSweeper_EmptyTrunk ~= nil
        and list.IGUI_StreetSweeper_ToggleAutoDelete == nil and list.IGUI_StreetSweeper_EmptyTrunk.texture == "media/textures/Slice_CF8K_del.png")
    list.IGUI_TRANSLATION_FOR_START_SWEEPING.action()
    check("多人：開始清掃照上游執行", a.G.CF8K.Sweeper:isActive() == true)

    -- 安裝條件
    check("伺服器與玩家端各印自己的 installed", s:count("[93fordElgin] command guard installed") == 1 and #s.printed == 1
        and a:count("[93fordElgin] collect via server installed") == 1 and a:count("[93fordElgin] empty trunk confirm fix installed") == 1
        and a:count("command guard") == 0)
    local w, orig = s.G.CF8K.Sweeper.ServerHandlers.clearTrunk, s.G.MSP_SweeperCommandGuard.original.clearTrunk
    s:fire("OnInitGlobalModData") a:fire("OnGameStart") a:fire("OnGameBoot")
    check("再觸發一次：不重包", s.G.CF8K.Sweeper.ServerHandlers.clearTrunk == w and s.G.MSP_SweeperCommandGuard.original.clearTrunk == orig
        and a:count("collect via server installed") == 1 and a:count("confirm fix installed") == 1)
    s, a = game({ mods = { "\\93fordElgin", "\\damnlib" } })
    check("\\ 前綴的 mod id 也裝", s.G.MSP_SweeperCommandGuard ~= nil and a.G.MSP_SweeperCollect ~= nil and a.G.MSP_SweeperEmptyConfirm ~= nil)
    s, a = game({ mods = { "damnlib" } })
    local bare = game({ mods = { "damnlib" }, noPatch = true })
    check("沒裝這台車：不註冊、不設全域表、不印 log", s.handlers.OnInitGlobalModData == nil and a.handlers.OnGameStart == nil and a.handlers.OnGameBoot == nil
        and #s.printed == 0 and #a.printed == 0 and s.G.MSP_SweeperCommandGuard == nil and a.G.MSP_SweeperCollect == nil
        and a.G.MSP_SweeperEmptyConfirm == nil and bare.handlers.OnInitGlobalModData == nil)
    s, a = game({ mods = { "93fordElgin" } })
    check("沒有 damnlib：確認視窗補丁不裝", a.G.MSP_SweeperEmptyConfirm == nil and a.handlers.OnGameBoot == nil)
    local sp = newClient("driver", {}, "sp")
    check("單機：不換收東西的函式、不裝伺服器檢查", sp.G.MSP_SweeperCollect == nil and sp.G.MSP_SweeperCommandGuard == nil
        and sp:count("collect via server") == 0 and sp:count("command guard") == 0 and sp.G.MSP_SweeperEmptyConfirm ~= nil)
    s = newServer({ prepare = function(x) x.G.CF8K.Sweeper.ServerHandlers.syncBrushes = nil end })
    check("上游少一個處理器：其他照裝、印出缺哪個", s:count("command guard NOT complete, missing syncBrushes") == 1
        and s.G.CF8K.Sweeper.ServerHandlers.clearTrunk == s.G.MSP_SweeperCommandGuard.wrapper.clearTrunk)
    s = newServer({ prepare = function(x) x.G.CF8K = nil end })
    check("上游整個不見：不出錯、印出缺四個", s:count("missing moveItemsToTrunk clearTrunk removeBloodOnSquare syncBrushes") == 1)
    local c = newSide("client", {})
    c:load("upClient") c.G.CF8K.Sweeper.removeAshes = nil
    local kept = c.G.CF8K.Sweeper.removeWorldItem
    c:load("collect") c:load("confirm") c:fire("OnGameStart") c:fire("OnGameBoot")
    check("玩家端少一個函式：全部不換、印 NOT installed", c:count("collect via server NOT installed: removeAshes missing") == 1
        and c.G.CF8K.Sweeper.removeWorldItem == kept and c.G.MSP_SweeperCollect == nil)
    check("找不到選單的 slice：印 NOT installed", c:count("empty trunk confirm fix NOT installed") == 1 and c.G.MSP_SweeperEmptyConfirm == nil)
end

print("== 掃街車補丁（93fordElgin " .. CAR_VER .. "、damnlib " .. DAMN_VER .. "）")
premises()
suite()

if arg and arg[1] == "--mutants" then
    local mutants = {
        { "先放進車廂、不從地上拿掉", "guard", { "    square:transmitRemoveItemFromSquare(worldItem)\n", "" } },
        { "不核對編號", "guard", { "o:getItem():getID() == d.id", "true" } },
        { "不核對物件順序", "guard", { "if not worldItem or not sameSpot(square, d, before, ashes) then return end", "if not worldItem then return end" } },
        { "少算也收", "guard", { "more >= 0 and more <=", "more <=" } },
        { "多幾堆都收", "guard", { "more <= sweptOn(square, false) and ", "" } },
        { "多什麼都收", "guard", { " and more == d.dirt - ashes", "" } },
        { "玩家端不分灰燼", "collect", { "if isDirt(o) then dirt = dirt + 1 end", "" } },
        { "玩家端不認髒污", "collect", { ' or name ~= nil and luautils.stringStarts(name, "overlay_grime_floor_01_")', "" } },
        { "不認剛清掉的灰燼", "guard", { "        sweptOn(square, true)\n", "" } },
        { "剛清掉的一直記著", "guard", { "if turn ~= sweptTurn then", "if sweptTurn == 0 then" } },
        { "換表時丟掉上一張", "guard", { "turn == sweptTurn + 1 and swept or {}", "{}" } },
        { "隔很久還留上一張", "guard", { "turn == sweptTurn + 1 and swept or {}", "swept" } },
        { "剛清掉的不分格子", "guard", { 'square:getX() .. "," .. square:getY()', '"x"' } },
        { "位置不是數字也算", "guard", { '    if type(d.before) ~= "number" or type(d.dirt) ~= "number" then return false end\n', "" } },
        { "收音機算進順序", "guard", { 'elseif not instanceof(o, "IsoRadio") then', "else" } },
        { "玩家端收音機算進順序", "collect", { ' and not instanceof(o, "IsoRadio")', "" } },
        { "不看安全屋", "guard", { "if not SafeHouse.isSafehouseAllowLoot(square, player) then return end", "" } },
        { "不看放不放得下", "guard", { " or not trunk:hasRoomFor(nil, item)", "" } },
        { "不看哪台車收的", "guard", { "    if d.vehicleId ~= v:getId() then return end\n", "" } },
        { "不看收物品開關", "guard", { 'if not allowed("Items") then', "if false then" } },
        { "收東西距離放大", "guard", { "BLOOD_FAR, ITEM_FAR = 50, 30", "BLOOD_FAR, ITEM_FAR = 50, 50" } },
        { "收東西距離縮小", "guard", { "BLOOD_FAR, ITEM_FAR = 50, 30", "BLOOD_FAR, ITEM_FAR = 50, 20" } },
        { "血跡距離縮小", "guard", { "BLOOD_FAR, ITEM_FAR = 50, 30", "BLOOD_FAR, ITEM_FAR = 30, 30" } },
        { "不收濕度", "guard", { 'if instanceof(item, "Clothing") then item:flushWetness() end', "" } },
        { "不通知車廂多一件", "guard", { "    sendAddItemToContainer(trunk, item)\n", "" } },
        { "不寫回車廂重量", "guard", { "part:setContainerContentAmount(trunk:getCapacityWeight())", "" } },
        { "清空後不更新重量", "guard", { "part:setContainerContentAmount(part:getItemContainer():getCapacityWeight())", "" } },
        { "收進來還指著地上", "guard", { "    item:setWorldItem(nil)\n", "" } },
        { "一批不限件數", "guard", { 'if #args.items > MAX_ITEMS then return "too many items" end', "" } },
        { "沒收到也重算車重", "guard", { "if trunk:getItems():size() ~= n then", "if true then" } },
        { "上一台車留下的算拒絕", "guard", { "if d.vehicleId ~= v:getId() then return end", 'if d.vehicleId ~= v:getId() then return "bad item" end' } },
        { "刷子的編號不核對", "guard", { "v:getId() ~= args.vehicleId or args.brushesPartId", "args.brushesPartId" } },
        { "帳號原樣印", "guard", { "clip(who)", "who" } },
        { "座標不檢查型別", "guard", { 'type(x) == "number" and type(y) == "number" and ', "" } },
        { "不看坐哪台車", "guard", { "or args.vehicleId ~= v:getId() then return nil", "then return nil" } },
        { "不看車種", "guard", { "CARS[v:getScript():getFullName()] == true", "true" } },
        { "不看容器", "guard", { 'if args.container ~= TRUNK then return nil, "not the sweeper trunk" end', "" } },
        { "不看清血跡開關", "guard", { 'if not allowed("Blood") then', "if false then" } },
        { "不看樓層", "guard", { "args.z ~= 0 or ", "" } },
        { "開刷子不看人在不在車上", "guard", { "if args.state and player:getVehicle() ~= v then", "if false then" } },
        { "關刷子也要在車上", "guard", { "if args.state and player:getVehicle() ~= v then", "if player:getVehicle() ~= v then" } },
        { "刷子照原樣轉送", "guard", { "original(player, { vehicleId = args.vehicleId, brushesPartId = BRUSHES, state = args.state })", "original(player, args)" } },
        { "每次拒絕都印", "guard", { "if isPowerOfTen(n) then", "if true then" } },
        { "缺內容不檢查", "guard", { 'if type(args) == "table" then why', "if true then why" } },
        { "單機也裝伺服器檢查", "guard", { "if not isServer() then return end\n", "" } },
        { "伺服器補丁不檢查 mod", "guard", { 'if not (mods:contains("93fordElgin") or mods:contains("\\\\93fordElgin")) then return end', "" } },
        { "重包一層", "guard", { "elseif original ~= guard.wrapper[name] then", "else" } },
        { "玩家端先拿掉自己畫面上的", "collect", { "        self:notifyAboutTrunkCapacity()", "        square:transmitRemoveItemFromSquare(worldItem)\n        self:notifyAboutTrunkCapacity()" } },
        { "玩家端先放一份進車廂", "collect", { "        self:notifyAboutTrunkCapacity()", "        self.trunkPart:getItemContainer():AddItem(item)\n        self:notifyAboutTrunkCapacity()" } },
        { "等回覆中照樣再要", "collect", { "if waiting(item) or not trunk", "if not trunk" } },
        { "換車後還等舊車的", "collect", { "a.car == S.currentVehicle and ", "" } },
        { "放不下的擋住後面的", "collect", { "            self:trunkFull()\n        end\n        return false", "            self:trunkFull()\n        end\n        return true" } },
        { "每次更新都提示", "collect", { "if now >= fullTill then", "if true then" } },
        { "放不下的每件每次都問", "collect", { "if now < fullTill and size == fullSize and weight >= tooHeavy then return false end", "" } },
        { "放不下一件就都不問", "collect", { " and weight >= tooHeavy then", " then" } },
        { "清出空間也等滿一秒", "collect", { " and size == fullSize", "" } },
        { "剩餘空間自己比", "collect", { "if trunk:hasRoomFor(nil, pendingWeight() + weight) then", "if self:getSpaceRemaining() >= weight then" } },
        { "停掃不送剩下的", "collect", { "            CF8K:flushItemMoveBuffer()\n", "" } },
        { "逾時不放手", "collect", { "and getTimestampMs() < a.till", "" } },
        { "不扣等回覆的重量", "collect", { "        return weight\n", "        return 0\n" } },
        { "用顯示的重量", "collect", { "now, size = item:getUnequippedWeight()", "now, size = item:getWeight()" } },
        { "玩家端不看安全屋", "collect", { "SafeHouse.isSafehouseAllowLoot(worldItem:getSquare(), CF8K:getPlayer())", "true" } },
        { "玩家端不看收不收得了", "collect", { "not trunk:isItemAllowed(item)", "false" } },
        { "雜物照上游收", "collect", { 'kind ~= "Tiles" and ', "" } },
        { "屍體照上游收", "collect", { 'kind ~= "Corpses" and ', "" } },
        { "灰燼照上游拿掉", "collect", { "        self:playAshesRemovalSound()\n", "        original.removeAshes(self, ashes, square)\n" } },
        { "等清的照樣再要", "collect", { "c and c.car == car and now < c.till or ", "" } },
        { "等清的擋住後面的", "collect", { "isSafehouseAllowInteract(square, CF8K:getPlayer()) then return false end", "isSafehouseAllowInteract(square, CF8K:getPlayer()) then return true end" } },
        { "沒清掉不再要", "collect", { " and now < c.till or", " or" } },
        { "換車後還等舊車要的灰燼", "collect", { "c.car == car and ", "" } },
        { "玩家端清灰燼不看安全屋", "collect", { "not SafeHouse.isSafehouseAllowInteract(square, CF8K:getPlayer())", "false" } },
        { "玩家端清灰燼看成拿東西的規則", "collect", { "not SafeHouse.isSafehouseAllowInteract(", "not SafeHouse.isSafehouseAllowLoot(" } },
        { "伺服器不清灰燼", "guard", { "        square:transmitRemoveItemFromSquare(hit, false)\n", "" } },
        { "清前面那堆一樣的", "guard", { "                hit = o\n", "                hit = hit or o\n" } },
        { "多格家具整組拿掉", "guard", { "transmitRemoveItemFromSquare(hit, false)", "transmitRemoveItemFromSquare(hit)" } },
        { "收東西和清灰燼可以一起說", "guard", { " or (d.id == nil) == (d.sprite == nil) then", " then" } },
        { "編號不是數字也放行", "guard", { '    if d.id ~= nil and type(d.id) ~= "number" then return "bad item" end\n', "" } },
        { "任何圖都能清", "guard", { 'if not kind then return "not ashes or grime" end', 'kind = kind or "Ashes"' } },
        { "不核對伺服器的圖", "guard", { "if name == d.sprite and sameSpot", "if sameSpot" } },
        { "只看圖名就清", "guard", { "if name == d.sprite and sameSpot(square, d, before, ashes) and", "if name == d.sprite and" } },
        { "燒焦地板也算灰燼", "guard", { 'name == "floors_burnt_01_1" or name == "floors_burnt_01_2"', 'type(name) == "string" and luautils.stringStarts(name, "floors_burnt_01_")' } },
        { "牆上髒污也算", "guard", { '"overlay_grime_floor_01_"', '"overlay_grime_"' } },
        { "只認一種灰燼圖", "guard", { ' or name == "floors_burnt_01_2"', "" } },
        { "有容器也清", "guard", { " and o:getContainerCount() == 0", "" } },
        { "玩家蓋的也清", "guard", { ' and not instanceof(o, "IsoThumpable")', "" } },
        { "當地板的也清", "guard", { " and not o:isFloor()", "" } },
        { "不看清灰燼開關", "guard", { 'if not allowed(kind) then return "cleaning " .. kind .. " is off" end', "" } },
        { "灰燼看髒污的開關", "guard", { 'then return "Ashes" end', 'then return "Grime" end' } },
        { "收物品關著就整批不做", "guard", { '        if type(args.items) ~= "table" then return "no items" end', '        if not allowed("Items") then return "off" end\n        if type(args.items) ~= "table" then return "no items" end' } },
        { "遇到一筆拒絕就停", "guard", { "do why = serve(player, v, trunk, d) or why end", "do why = serve(player, v, trunk, d) if why then break end end" } },
        { "伺服器清灰燼不看安全屋", "guard", { "if not SafeHouse.isSafehouseAllowInteract(square, player) then return end", "" } },
        { "伺服器清灰燼看成拿東西的規則", "guard", { "if not SafeHouse.isSafehouseAllowInteract(", "if not SafeHouse.isSafehouseAllowLoot(" } },
        { "收音機算進灰燼的位置", "guard", { 'if not instanceof(o, "IsoWorldInventoryObject") and not instanceof(o, "IsoRadio") then', 'if not instanceof(o, "IsoWorldInventoryObject") then' } },
        { "東西算進灰燼的位置", "guard", { 'if not instanceof(o, "IsoWorldInventoryObject") and not instanceof(o, "IsoRadio") then', 'if not instanceof(o, "IsoRadio") then' } },
        { "自動刪除照上游", "collect", { "function wrapper.allowAutoRemoveBtn() return false end", "function wrapper.allowAutoRemoveBtn(self) return original.allowAutoRemoveBtn(self) end" } },
        { "單機也換收東西", "collect", { "    if not isClient() then return end\n", "" } },
        { "收東西不檢查 mod", "collect", { 'if not (mods:contains("93fordElgin") or mods:contains("\\\\93fordElgin")) then return end', "" } },
        { "按哪個鈕都清空", "confirm", { 'button.internal == "YES" and ', "" } },
        { "按「否」才清空", "confirm", { 'if button.internal == "YES"', 'if button.internal ~= "YES"' } },
        { "不看還在不在原來那台車", "confirm", { " and CF8K.Sweeper.currentVehicle == vehicle and playerObj:getVehicle() == vehicle then", " then" } },
        { "只看有沒有坐車", "confirm", { " and CF8K.Sweeper.currentVehicle == vehicle and playerObj:getVehicle() == vehicle then", " and CF8K.Sweeper.currentVehicle then" } },
        { "手把焦點沒交給視窗", "confirm", { "if JoypadState.players[playerNum + 1] then setJoypadFocus(playerNum, modal) end", "" } },
        { "選單其他片的動作不見", "confirm", { "radialMenu:addSlice(text, texture, action, ...)", "radialMenu:addSlice(text, texture)" } },
        { "確認補丁不檢查 damnlib", "confirm", { 'active("damnlib") and active("93fordElgin")', 'active("93fordElgin")' } },
        { "確認補丁重包", "confirm", { "    if MSP_SweeperEmptyConfirm and original == MSP_SweeperEmptyConfirm.wrapper then return end\n", "" } },
    }
    print("== 突變")
    local survived = 0
    for _, m in ipairs(mutants) do
        MUTATION = { table.unpack(m, 2) }
        local keepFail, keepPass = fail, pass
        quiet = true
        local ok, err = pcall(suite)
        quiet = false
        local killed = (not ok or fail > keepFail) and not tostring(err):find("突變找不到原文", 1, true)
        fail, pass = keepFail, keepPass
        if not killed then survived = survived + 1 end
        print((killed and "  KILLED    " or "  SURVIVED  ") .. m[1] .. (ok and "" or "（" .. tostring(err):sub(1, 90) .. "）"))
    end
    MUTATION = nil
    check("所有突變都被抓到", survived == 0, #mutants .. " 個")
end

print(string.format("結果：%d PASS，%d FAIL", pass, fail))
os.exit(fail == 0 and 0 or 1)
