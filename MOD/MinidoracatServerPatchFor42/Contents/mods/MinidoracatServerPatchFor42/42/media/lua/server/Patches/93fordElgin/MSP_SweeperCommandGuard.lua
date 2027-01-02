--[[
MSP_SweeperCommandGuard — 93 Ford CF8000 Elgin 掃街車四個指令的伺服器端驗證；收物品、清灰燼與整塊髒污改由伺服器做

【上游】93 Ford CF8000 Elgin Street Sweeper（Workshop 2969343830，mod id 93fordElgin，作者 KI5／bikinihorst；
42.23.0 載入 `42.20/`）。upstream.json 有登記。

【缺陷】42.20/media/lua/server/93fordElginSweeper_server.lua 的四個處理器（moveItemsToTrunk、clearTrunk、
removeBloodOnSquare、syncBrushes）缺少伺服器端驗證。細節不寫在公開檔。灰燼與整塊髒污沒有對應的處理器，多人時只有開車的人看不到。

【修法】在 OnInitGlobalModData 換掉 `CF8K.Sweeper.ServerHandlers` 的四個欄位（處理器在呼叫當下從表上查，上游同檔最後的
OnClientCommand，換欄位就生效）。
- clearTrunk、removeBloodOnSquare、syncBrushes：先檢查送的人、車與內容，不合格的整筆不交給上游。
- moveItemsToTrunk：不再呼叫上游。玩家端補丁（client/Patches/93fordElgin/MSP_SweeperCollect.lua）只送格子與物品編號，
  伺服器在自己的地圖上找到那一件、拿掉，再放進後車廂；其他寫法一律不收，所以「收雜物」「收屍體」在多人不會有東西進後車廂。
  同一個指令也帶清灰燼與整塊髒污的請求（格子、圖名、這格第幾個），伺服器認自己地圖上的圖，對得上才清掉，不進後車廂。
  兩種都核對它前面的地形物件數：移除通知只帶「這格第幾個」，兩邊不同時照送會讓那個玩家的畫面少掉別的東西。玩家端還沒收到「剛清掉
  灰燼」的通知時會多算灰燼，這種照做：通知照順序到（RemoveItemFromSquarePacket.java 是 RELIABLE_ORDERED），輪到後面那一則時那堆灰燼
  已經不在。指令本身不保證順序（PacketTypes.java:518 的 ClientCommand 是 RELIABLE），所以不能靠玩家端排順序。
判斷規則與理由寫在本 repo 不公開的維護文件。拒絕時每個玩家第 1、10、100…次各印一行。
只在 isServer()（專用服、合作主機）安裝：單機的指令在本機觸發，沒有別的玩家，照上游原樣。
四個處理器有缺就只換還在的，並印出缺哪幾個；已經是本補丁的包裝就不再包。
API（42.23.0）：IsoGridSquare.transmitRemoveItemFromSquare 在伺服器走 GameServer.RemoveItemFromMap，送給所有看得到那格的人，第二個
參數 false＝不連同多格物件的其他格一起拿掉；SafeHouse.isSafehouseAllowLoot（原版伺服器撿東西的同一個檢查，TransactionManager.java:109）、
isSafehouseAllowInteract（原版右鍵「清除灰燼」的同一個檢查，ISWorldObjectContextMenuLogic.java:563,709-710,861）；
ItemContainer.hasRoomFor、containsID、AddItem；sendAddItemToContainer。順序照原版 Transaction.java：先從地上拿掉，再放進容器。

【為什麼不改上游】上游宣告 On Lockdown（不得修改、重新打包或散布其檔案）。本補丁不含上游內容，只換表上的四個欄位。

【軟依賴】不 require 上游。不是伺服器、或 getActivatedMods() 沒有 93fordElgin（含 `\` 前綴寫法）就直接 return：
不註冊事件、不印 log。

【E2E】MSP_SweeperCommandGuard.original 是上游的處理器；負對照把它們放回 CF8K.Sweeper.ServerHandlers。

【上游更新時要重核】見 upstream.json 這一筆的 recheck；離線測試 scripts/test_sweeper.lua 的「前提」FAIL＝上游改了。
]]

local PREFIX = "[MinidoracatServerPatchFor42][93fordElgin]"

if not isServer() then return end
local mods = getActivatedMods()
if not (mods:contains("93fordElgin") or mods:contains("\\93fordElgin")) then return end

local CARS = { ["Base.93fordElgin"] = true, ["Base.93fordElginSpec"] = true }
local TRUNK, BRUSHES = "CF8KTrunk", "CF8KBrushes"
local BLOOD_FAR, ITEM_FAR = 50, 30 -- 格；開車時伺服器上的車位會落後
local MAX_ITEMS = 20 -- 一批最多收幾件；上游的緩衝滿 5 件就送
local SWEPT_MS = 2000 -- 夠一趟來回加重傳；最多記兩段＝4 秒，比玩家端 5 秒的重試短，畫面上多一堆伺服器沒有的灰燼時，重試不會靠同一筆過關

local function isPowerOfTen(n)
    local p = 1
    while p < n do p = p * 10 end
    return p == n
end

-- 給 log 用：截 80 字、換掉控制字元（同 MSP_TsarConvertApplianceGuard）
local BAD = pcall(string.char, 0x2028) and ("[%c" .. string.char(0x80) .. "-" .. string.char(0x9F, 0x2028, 0x2029) .. "]") or "%c"
local function clip(s) return (tostring(s):sub(1, 80):gsub(BAD, "?")) end

local function sweeper(v) return v ~= nil and CARS[v:getScript():getFullName()] == true end
local function allowed(kind) return (SandboxVars.CF8KSweeper or {})["Allow" .. kind] == true end

-- 不是數字、NaN 都不算在附近
local function near(v, x, y, far)
    return type(x) == "number" and type(y) == "number" and math.abs(x - v:getX()) <= far and math.abs(y - v:getY()) <= far
end

-- 送的人坐著的那台掃街車與它的後車廂零件；不合格時第二個回傳值是拒絕原因
local function trunkOf(player, args)
    local v = player:getVehicle()
    if not sweeper(v) or args.vehicleId ~= v:getId() then return nil, "not in that sweeper" end
    if args.container ~= TRUNK then return nil, "not the sweeper trunk" end
    return v, v:getPartById(TRUNK)
end

-- 圖名是灰燼或整塊髒污時，回傳管它的沙盒選項；灰燼照原版右鍵選單只認這兩張圖
local function dirt(name)
    if name == "floors_burnt_01_1" or name == "floors_burnt_01_2" then return "Ashes" end
    if type(name) == "string" and luautils.stringStarts(name, "overlay_grime_floor_01_") then return "Grime" end
end

-- 這一格剛清掉幾個灰燼與髒污，add＝true 是又清了一個。記得這一段與上一段 SWEPT_MS
local swept, sweptBefore, sweptTurn = {}, {}, 0
local function sweptOn(square, add)
    local turn, key = math.floor(getTimestampMs() / SWEPT_MS), square:getX() .. "," .. square:getY()
    if turn ~= sweptTurn then
        sweptBefore = turn == sweptTurn + 1 and swept or {}
        swept, sweptTurn = {}, turn
    end
    if add then swept[key] = (swept[key] or 0) + 1 end
    return (swept[key] or 0) + (sweptBefore[key] or 0)
end

-- 玩家端算的位置（前面 d.before 個地形物件，其中 d.dirt 個是灰燼或髒污）和伺服器的一樣，或只多了剛清掉的灰燼（見檔頭）
local function sameSpot(square, d, before, ashes)
    if type(d.before) ~= "number" or type(d.dirt) ~= "number" then return false end
    local more = d.before - before
    return more >= 0 and more <= sweptOn(square, false) and more == d.dirt - ashes
end

-- 清一格的灰燼或整塊髒污，不進後車廂。d.sprite 只是玩家端看到的圖名，伺服器同一個位置的圖也是它才清
local function clean(player, square, d)
    local kind = dirt(d.sprite)
    if not kind then return "not ashes or grime" end
    if not allowed(kind) then return "cleaning " .. kind .. " is off" end
    if not SafeHouse.isSafehouseAllowInteract(square, player) then return end
    local objects, before, ashes, hit = square:getObjects(), 0, 0, nil
    for i = 0, objects:size() - 1 do
        local o = objects:get(i)
        if not instanceof(o, "IsoWorldInventoryObject") and not instanceof(o, "IsoRadio") then
            local name = o:getSprite() and o:getSprite():getName()
            -- 燒成的灰燼沒有容器，也不會是 IsoThumpable（IsoGridSquare.java 的 Burn）
            -- 一樣的有好幾堆都對得上時取最後一堆：位置差最少，照順序到時就是玩家端指的那堆
            if name == d.sprite and sameSpot(square, d, before, ashes) and o:getContainerCount() == 0
                and not instanceof(o, "IsoThumpable") and not o:isFloor() then
                hit = o
            end
            before = before + 1
            if dirt(name) then ashes = ashes + 1 end
        end
    end
    if hit then
        square:transmitRemoveItemFromSquare(hit, false)
        sweptOn(square, true)
    end
end

-- 收一件進後車廂
local function collect(player, trunk, square, d)
    if not allowed("Items") then return "collecting items is off" end
    local objects, worldItem, before, ashes = square:getObjects(), nil, 0, 0
    for i = 0, objects:size() - 1 do
        local o = objects:get(i)
        if instanceof(o, "IsoWorldInventoryObject") then
            if o:getItem() and o:getItem():getID() == d.id then
                worldItem = o
                break
            end
        elseif not instanceof(o, "IsoRadio") then
            before = before + 1
            if o:getSprite() and dirt(o:getSprite():getName()) then ashes = ashes + 1 end
        end
    end
    if not worldItem or not sameSpot(square, d, before, ashes) then return end
    if not SafeHouse.isSafehouseAllowLoot(square, player) then return end
    local item = worldItem:getItem()
    if trunk:containsID(d.id) or not trunk:hasRoomFor(nil, item) then return end
    if instanceof(item, "Clothing") then item:flushWetness() end
    square:transmitRemoveItemFromSquare(worldItem)
    item:setWorldItem(nil)
    trunk:AddItem(item)
    sendAddItemToContainer(trunk, item)
end

-- 處理一筆，帶 id 是收東西、帶 sprite 是清灰燼或髒污，只能有一個。回傳拒絕原因；換了車、東西已經不在、放不下、順序對不上是
-- 正常情況，不做也不算拒絕：東西留著，玩家端晚點會再要一次
local function serve(player, v, trunk, d)
    if type(d) ~= "table" or type(d.vehicleId) ~= "number" or (d.id == nil) == (d.sprite == nil) then return "bad item" end
    if d.id ~= nil and type(d.id) ~= "number" then return "bad item" end
    if d.vehicleId ~= v:getId() then return end
    if not near(v, d.x, d.y, ITEM_FAR) then return "bad item" end
    local square = getCell():getGridSquare(d.x, d.y, 0)
    if not square then return end
    if d.sprite ~= nil then return clean(player, square, d) end
    return collect(player, trunk, square, d)
end

-- 每個規則回傳拒絕原因；nil＝已處理
local RULES = {
    moveItemsToTrunk = function(player, args)
        local v, part = trunkOf(player, args)
        if not v then return part end
        if type(args.items) ~= "table" then return "no items" end
        if #args.items > MAX_ITEMS then return "too many items" end
        local trunk, why = part:getItemContainer(), nil
        local n = trunk:getItems():size()
        for _, d in ipairs(args.items) do why = serve(player, v, trunk, d) or why end
        if trunk:getItems():size() ~= n then part:setContainerContentAmount(trunk:getCapacityWeight()) end
        return why
    end,
    -- 駕駛與乘客都有這個選單，不限駕駛
    clearTrunk = function(player, args, original)
        local v, part = trunkOf(player, args)
        if not v then return part end
        original(player, args)
        part:setContainerContentAmount(part:getItemContainer():getCapacityWeight()) -- 上游沒更新，車重會停在清空前
    end,
    removeBloodOnSquare = function(player, args, original)
        local v = player:getVehicle()
        if not sweeper(v) then return "not in a sweeper" end
        if not allowed("Blood") then return "cleaning blood is off" end
        if args.z ~= 0 or not near(v, args.x, args.y, BLOOD_FAR) then return "bad square" end
        original(player, args)
    end,
    -- 關刷子是下車當下送的，不看人在不在車上
    syncBrushes = function(player, args, original)
        local v = type(args.vehicleId) == "number" and getVehicleById(args.vehicleId) or nil
        -- getVehicleById 會把編號轉成整數，不是原本那個編號的不轉送
        if not sweeper(v) or v:getId() ~= args.vehicleId or args.brushesPartId ~= BRUSHES or type(args.state) ~= "boolean" then
            return "not sweeper brushes"
        end
        if args.state and player:getVehicle() ~= v then return "not in that sweeper" end
        original(player, { vehicleId = args.vehicleId, brushesPartId = BRUSHES, state = args.state })
    end,
}
local NAMES = { "moveItemsToTrunk", "clearTrunk", "removeBloodOnSquare", "syncBrushes" }

local function install()
    local handlers = CF8K and CF8K.Sweeper and CF8K.Sweeper.ServerHandlers
    local guard = MSP_SweeperCommandGuard or { original = {}, wrapper = {}, rejected = {} }
    MSP_SweeperCommandGuard = guard
    local missing = {}
    for _, name in ipairs(NAMES) do
        local original = type(handlers) == "table" and handlers[name]
        if type(original) ~= "function" then
            missing[#missing + 1] = name
        elseif original ~= guard.wrapper[name] then
            guard.original[name] = original
            guard.wrapper[name] = function(player, args)
                local why = "no args"
                if type(args) == "table" then why = RULES[name](player, args, original) end
                if not why then return end
                local who = tostring(player:getUsername())
                local n = (guard.rejected[who] or 0) + 1
                guard.rejected[who] = n
                if isPowerOfTen(n) then
                    print(PREFIX .. " command guard: " .. name .. " from " .. clip(who) .. ": refused, " .. why .. " (" .. n .. " total)")
                end
            end
            handlers[name] = guard.wrapper[name]
        end
    end
    print(PREFIX .. " command guard " .. (#missing == 0 and "installed"
        or "NOT complete, missing " .. table.concat(missing, " ") .. "; re-check upstream.json recheck notes"))
end

Events.OnInitGlobalModData.Add(install)
