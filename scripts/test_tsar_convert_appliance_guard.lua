-- 離線測試：tsarslib 家電轉換的伺服器端驗證（MSP_TsarConvertApplianceGuard）。載入「未修改的」上游（本機 Steam 訂閱副本）：
--   tsarslib <版本目錄>/media/lua/shared/TimedActions/TCISConvertAppliance.lua（動作）
--   tsarslib <版本目錄>/media/lua/client/CommonTemplates/Moveables/TCInvContextMovable.lua（物品欄右鍵選單）
--   tsarslib <版本目錄>/media/scripts/commonlibrary/transport_item.txt（轉換出來的物品 script）
--   tsarslib 42.23/ 的 shared/CommonTemplates/TsarActionRules.lua（共用表 TsarTransportAppliance）、動作與選單（遊戲 42.23 才載入）
--   原版 ISPriorityTable、ISMenuContext、ISMenuElement、ISMenuContextInventory、ISContextManager：右鍵選單從原版入口走
-- 假伺服器照引擎：用客戶端動作表上與 new 參數同名的欄位重建動作（NetTimedAction.java:36-52、:142-171），只跑 complete，
-- 丟錯＝拒絕（:132-139）。AddItem 用名稱找物品 script、沒有模組時找 Base（ScriptManager.java:1418-1440），找不到回 nil；
-- Remove 只收 InventoryItem（別的型別 Kahlua 找不到對應的 Java 方法而丟錯），並先從手上拿掉（ItemContainer.java:2084-2087）。
-- 前提：正式服（scripts/ki5trim/prodmods.txt，不含本 MOD）在遊戲載入的版本會執行的 Lua 裡，程式碼提到 TCISConvertAppliance 的只有
-- 上面的動作與選單；提到 TsarTransportAppliance、TsarActionRules 的只有 tsarslib 自己（沒有別的 MOD 改共用表）。
-- log 換掉 C1 控制字元與 U+2028、U+2029 只在 Kahlua（字串以 Java 字元為單位）生效，這裡的標準 Lua 驗不到，由實機 E2E 驗。
--   lua scripts/test_tsar_convert_appliance_guard.lua             行為與邊界
--   lua scripts/test_tsar_convert_appliance_guard.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local W = "D:/SteamLibrary/steamapps/workshop/content/108600/"
local ROOT = W .. "3402491515/mods/tsarslib/"
local VER = U.pick(ROOT)
local VANILLA = "D:/SteamLibrary/steamapps/common/ProjectZomboid/media/lua/"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/tsarslib/MSP_TsarConvertApplianceGuard.lua"
local ACTION_REL, MENU_REL = "shared/TimedActions/TCISConvertAppliance.lua", "client/CommonTemplates/Moveables/TCInvContextMovable.lua"
local RULES_REL = "shared/CommonTemplates/TsarActionRules.lua"
local function upstream(ver, rel) return ROOT .. ver .. "/media/lua/" .. rel end
local SRC = {}
local function run(path)
    SRC[path] = SRC[path] or U.readFile(path)
    assert(load(SRC[path], "@" .. path))()
end

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, active, queue, loaded, players, containers, sent, nextId, serverMode, rulesVer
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
function isServer() return serverMode end
function getText(key, arg) return key .. "|" .. tostring(arg) end
function getSpecificPlayer(n) return players[n] end
function sendAddItemToContainer(c, it) sent[#sent + 1] = { "add", c, it } end
function sendRemoveItemFromContainer(c, it) sent[#sent + 1] = { "remove", c, it } end
ISTimedActionQueue = { add = function(action) queue[#queue + 1] = action return action end }
ISMenuContextWorld = { new = function() return { init = function() end } end }
ISMenuContextBuild = ISMenuContextWorld

-- 物品 script：tsarslib 的 transport_item.txt，加上測試要用的幾個原版物品
local KNOWN = { ["Base.Katana"] = true, ["Base.Nails"] = true, ["Base.Bag_Schoolbag"] = true }
do
    local module
    for line in io.lines(ROOT .. VER .. "/media/scripts/commonlibrary/transport_item.txt") do
        module = line:match("^%s*module%s+([%w_]+)") or module
        local item = line:match("^%s*item%s+([%a_][%w_]*)") -- 配方的材料行（item 4 [Base.Plank]）不算
        if item then KNOWN[module .. "." .. item] = true end
    end
end
function getItem(name) if KNOWN[name] then return { getDisplayName = function() return "name:" .. name end } end end

local CLASSES = {
    Moveable = { Moveable = true, InventoryItem = true },
    InventoryItem = { InventoryItem = true },
    InventoryContainer = { InventoryContainer = true, InventoryItem = true },
    IsoObject = { IsoObject = true },
    IsoPlayer = { IsoPlayer = true, IsoGameCharacter = true },
    IsoZombie = { IsoZombie = true, IsoGameCharacter = true },
}
function instanceof(o, class) return type(o) == "table" and o.kind ~= nil and CLASSES[o.kind][class] == true end

local Item = {}
Item.__index = Item
function Item:getContainer() return self.container end
function Item:getFullType() return self.fullType end
function Item:setJobDelta() end
function Item:getWorldSprite()
    if self.kind ~= "Moveable" then error("no getWorldSprite on " .. self.kind) end
    return self.sprite
end
local function newItem(fullType, kind, sprite)
    nextId = nextId + 1
    return setmetatable({ id = nextId, fullType = fullType, kind = kind or "InventoryItem", sprite = sprite }, Item)
end
local function moveable(sprite) return newItem("Moveables.Moveable", "Moveable", sprite) end

local Container = {}
Container.__index = Container
local function newContainer(owner)
    local c = setmetatable({ items = {}, owner = owner }, Container)
    containers[#containers + 1] = c
    return c
end
function Container:AddItem(x)
    local it = x
    if type(x) == "string" then
        local full = x:find(".", 1, true) and x or "Base." .. x
        if not KNOWN[full] then return nil end
        it = newItem(full)
    elseif not instanceof(x, "InventoryItem") then
        error("No implementation found for ItemContainer:AddItem(" .. type(x) .. ")")
    end
    self.items[#self.items + 1] = it
    it.container = self
    return it
end
function Container:Remove(it)
    if not instanceof(it, "InventoryItem") then error("No implementation found for ItemContainer:Remove") end
    local o = self.owner
    if o and o.primary == it then o.primary = nil end
    if o and o.secondary == it then o.secondary = nil end
    for i, x in ipairs(self.items) do
        if x == it then
            table.remove(self.items, i)
            it.container = nil
            return
        end
    end
end
function Container:contains(it)
    for _, x in ipairs(self.items) do if x == it then return true end end
    return false
end

local Player = {}
Player.__index = Player
function Player:getInventory() return self.inv end
function Player:getPrimaryHandItem() return self.primary end
function Player:getSecondaryHandItem() return self.secondary end
function Player:getUsername() return self.name end
function Player:isTimedActionInstant() return false end
function Player:setMetabolicTarget() end
local function newPlayer(name, kind)
    local p = setmetatable({ name = name, kind = kind or "IsoPlayer" }, Player)
    p.inv = newContainer(p)
    return p
end

local function newWorld()
    containers, sent, queue, nextId = {}, {}, {}, 0
    players = { [0] = newPlayer("alice"), [1] = newPlayer("bob") }
end

-- 每個容器的物品（照建立順序），比對前後有沒有變
local function snapshot()
    local out = {}
    for i, c in ipairs(containers) do
        local names = {}
        for _, it in ipairs(c.items) do names[#names + 1] = it.fullType .. "#" .. it.id end
        out[#out + 1] = i .. ":" .. table.concat(names, ",")
    end
    return table.concat(out, " | ")
end

-- where：main 主物品欄／armed 主物品欄、兩手拿著別的物品／primary、secondary 主物品欄並拿在手上／bag 主物品欄裡的書包／
-- world 地上的容器／other 別的玩家的主物品欄
local WHERE = { "main", "armed", "primary", "secondary", "bag", "world", "other" }
local function place(where, it)
    local p = players[0]
    if where == "main" or where == "armed" or where == "primary" or where == "secondary" then
        p.inv:AddItem(it)
        if where == "primary" then p.primary = it elseif where == "secondary" then p.secondary = it end
        if where == "armed" then p.primary, p.secondary = newItem("Base.Hammer"), newItem("Base.Nails") end
    elseif where == "bag" then
        local bag = newItem("Base.Bag_Schoolbag", "InventoryContainer")
        bag.inv = newContainer(nil)
        p.inv:AddItem(bag)
        bag.inv:AddItem(it)
    elseif where == "world" then
        newContainer(nil):AddItem(it)
    else
        players[1].inv:AddItem(it)
    end
    return it
end

-- 引擎 require：同名只跑一次
local function baseTimedAction()
    local B = { Type = "ISBaseTimedAction" }
    B.__index = B
    function B:derive(type)
        local o = {}
        setmetatable(o, self)
        self.__index = self
        o.Type = type
        return o
    end
    function B:new(character) -- 同原版 shared/TimedActions/ISBaseTimedAction.lua:173-184
        local o = {}
        setmetatable(o, self)
        self.__index = self
        o.character = character
        o.stopOnWalk, o.stopOnRun, o.stopOnAim, o.caloriesModifier, o.maxTime = true, true, true, 1, -1
        return o
    end
    return B
end
function require(name)
    if loaded[name] then return true end
    loaded[name] = true
    if name == "TimedActions/ISBaseTimedAction" then
        ISBaseTimedAction = baseTimedAction()
    elseif name == "CommonTemplates/TsarActionRules" then
        run(upstream(rulesVer, RULES_REL))
    elseif name ~= "ATA2WreckerTable" then -- 42.23 規則檔開頭 require 的拖吊表，家電轉換用不到
        error("沒預期的 require：" .. name)
    end
    return true
end

local MUTATION
local function loadPatch()
    local src = U.readFile(PATCH)
    for _, pair in ipairs(MUTATION or {}) do
        local s, e = src:find(pair[1], 1, true)
        assert(s, "突變找不到原文：" .. pair[1])
        src = src:sub(1, s - 1) .. pair[2] .. src:sub(e + 1)
    end
    assert(load(src, "@" .. PATCH))()
end

-- opts.ver 上游版本目錄（預設遊戲載入的那個）；opts.mods 啟用的 mod id；opts.server 預設 true；
-- opts.order "after"（預設）／"before"／false（不載補丁）；opts.noAction 不載上游的動作檔
local UPSTREAM -- 上游原樣的 complete（補丁安裝前取）
local function reset(opts)
    opts = opts or {}
    handlers, printed, loaded = {}, {}, {}
    active = {}
    for _, id in ipairs(opts.mods or { "tsarslib" }) do active[id] = true end
    serverMode = opts.server ~= false
    rulesVer = opts.ver or VER
    MSP_TsarConvertApplianceGuard, TCISConvertAppliance, TsarActionRules, TsarTransportAppliance = nil, nil, nil, nil
    ISInventoryMenuElements, ISContextManager, ISMenuContextInventory, ISMenuContext, ISMenuElement, ISPriorityTable = nil, nil, nil, nil, nil, nil
    newWorld()
    for _, rel in ipairs({ "shared/Util/ISPriorityTable.lua", "client/Context/ISMenuContext.lua", "client/Context/ISMenuElement.lua",
        "client/Context/ISMenuContextInventory.lua", "client/Context/ISContextManager.lua" }) do
        run(VANILLA .. rel)
    end
    local order = opts.order == nil and "after" or opts.order
    if order == "before" then loadPatch() end
    if not opts.noAction then run(upstream(rulesVer, ACTION_REL)) end
    run(upstream(rulesVer, MENU_REL))
    if order == "after" then loadPatch() end
    UPSTREAM = TCISConvertAppliance and TCISConvertAppliance.complete
    fire("OnGameStart")
    fire("OnInitGlobalModData", false)
end

-- 伺服器收到客戶端的動作表：照 new 的參數名稱取欄位、重建動作（不成功回 nil）
local function paramNames(fn)
    local names, i = {}, 2
    while debug.getlocal(fn, i) do
        names[#names + 1] = debug.getlocal(fn, i)
        i = i + 1
    end
    return names
end
local function serverParse(clientAction)
    local class = _G[getmetatable(clientAction).Type]
    local names, args = paramNames(class.new), {}
    for i, n in ipairs(names) do args[i] = clientAction[n] end
    local ok, action = pcall(class.new, class, table.unpack(args, 1, #names))
    if ok and action then action.netAction = {} return action end
end
-- 回 complete 的結果（丟錯＝false）與錯誤訊息
local function serverComplete(action)
    local ok, result = pcall(action.complete, action)
    return ok and result == true, not ok and tostring(result) or nil
end
local function serverRun(clientAction)
    local action = serverParse(clientAction)
    if not action then return false, "new failed" end
    return serverComplete(action)
end

-- 不經選單、直接排入的動作（參數任意）
local function forge(character, item, name)
    return setmetatable({ character = character, item = item, newItemName = name }, TCISConvertAppliance)
end

-- 原版物品欄右鍵選單（OnFillInventoryObjectContextMenu → ISMenuContextInventory → 上游元件）列出的轉換
local function menuOptions(item)
    local ctx = { options = {} }
    function ctx:addOption(text, target, fn, a, b)
        self.options[#self.options + 1] = { text = text, target = target, fn = fn, item = a, name = b }
    end
    fire("OnFillInventoryObjectContextMenu", 0, ctx, { item })
    return ctx.options
end
-- 從選單選 name：回排進佇列的動作表；選單沒有這個選項回 nil
local function viaMenu(item, name)
    for _, opt in ipairs(menuOptions(item)) do
        if opt.name == name then
            opt.fn(opt.target, opt.item, opt.name)
            return queue[#queue]
        end
    end
end

-- 在新的世界跑一次：build 擺好物品、回客戶端送出的動作表（nil＝沒送）；complete 給了就暫時換上它
local function trial(build, complete)
    newWorld()
    local action = build()
    if action == nil then return nil end
    local before = snapshot()
    local saved = TCISConvertAppliance.complete
    if complete then TCISConvertAppliance.complete = complete end
    local ok, err = serverRun(action)
    TCISConvertAppliance.complete = saved
    local after = snapshot()
    return { ok = ok, err = err, changed = after ~= before, after = after, sent = #sent }
end

local function menuTable()
    local el = ISInventoryMenuElements.TCContextMovable()
    local i = 1
    while true do
        local name, value = debug.getupvalue(el.createMenu, i)
        if name == nil then return nil end
        if name == "transportAppliance" then return value end
        i = i + 1
    end
end
local function sameTable(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, list in pairs(a) do
        local other = b[k]
        if type(other) ~= "table" or #other ~= #list then return false end
        for i = 1, #list do if list[i] ~= other[i] then return false end end
    end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
local function has(list, x)
    for _, v in ipairs(list or {}) do if v == x then return true end end
    return false
end

-- ===== 前提（不隨突變變動，只跑一次）=====
local MENU_TABLE, SPRITES, NAMES
local function premise()
    rawPrint("== 前提（tsarslib " .. VER .. "）")
    local files = U.prodLuaFiles("scripts/ki5trim/prodmods.txt", W)
    local hits, shared = {}, {}
    for rel, f in pairs(files) do
        if f.id ~= "MinidoracatServerPatchFor42" then
            local code = U.luaCode(U.readFile(f.path))
            if code:find("TCISConvertAppliance", 1, true) then hits[#hits + 1] = f.id .. " " .. rel .. " " .. f.path end
            if f.id ~= "tsarslib" and (code:find("TsarTransportAppliance", 1, true) or code:find("TsarActionRules", 1, true)) then shared[#shared + 1] = f.id .. " " .. rel end
        end
    end
    table.sort(hits)
    check("正式服 " .. VER .. " 提到 TCISConvertAppliance 的 Lua 只有 tsarslib 的動作與選單（" .. #hits .. " 個）", #hits == 2
        and hits[1] == "tsarslib client/commontemplates/moveables/tcinvcontextmovable.lua " .. upstream(VER, MENU_REL)
        and hits[2] == "tsarslib shared/timedactions/tcisconvertappliance.lua " .. upstream(VER, ACTION_REL))
    check("正式服 " .. VER .. " 只有 tsarslib 自己提到 TsarTransportAppliance、TsarActionRules" .. (#shared > 0 and "：" .. table.concat(shared, "、") or ""), #shared == 0)

    reset({ order = false })
    MENU_TABLE = menuTable()
    check("選單表取得到（TCContextMovable 的 transportAppliance）", type(MENU_TABLE) == "table")
    SPRITES, NAMES = { "furniture_seating_indoor_01_0", "appliances_cooking_01_16" }, { "Base.Katana" }
    for sprite, list in pairs(MENU_TABLE or {}) do
        SPRITES[#SPRITES + 1] = sprite
        for _, n in ipairs(list) do if not has(NAMES, n) then NAMES[#NAMES + 1] = n end end
    end
    table.sort(SPRITES)
    table.sort(NAMES)

    reset({ order = false, ver = "42.23" })
    check("上游 42.23 的共用表與 " .. VER .. " 的選單表相同", sameTable(TsarTransportAppliance, MENU_TABLE))
end

-- ===== 行為 =====
local function suite()
    reset()
    check("安裝：OnInitGlobalModData 時換上包裝、印一行 installed", MSP_TsarConvertApplianceGuard ~= nil
        and TCISConvertAppliance.complete == MSP_TsarConvertApplianceGuard.wrapper and MSP_TsarConvertApplianceGuard.original == UPSTREAM
        and printedMatching("appliance conversion guard installed") == 1)
    check("補丁的表與選單表相同", MSP_TsarConvertApplianceGuard ~= nil and sameTable(MSP_TsarConvertApplianceGuard.TRANSPORT, MENU_TABLE))

    -- 每種圖塊 × 位置 × 名稱：放行的正好是選單列出的那些（主物品欄、沒拿在手上、表上有、物品 script 存在），結果同上游；
    -- 其餘不動任何物品
    local offered, refused, bad = 0, 0, {}
    for _, sprite in ipairs(SPRITES) do
        for _, where in ipairs(WHERE) do
            for _, name in ipairs(NAMES) do
                local key = sprite .. " " .. where .. " " .. name
                local menu = trial(function() return viaMenu(place(where, moveable(sprite)), name) end)
                local allow = (where == "main" or where == "armed") and has(MENU_TABLE[sprite], name) and KNOWN[name] == true
                if (menu ~= nil) ~= allow then bad[#bad + 1] = (allow and "選單少了 " or "選單多了 ") .. key end
                if menu and not (menu.ok and menu.changed and menu.sent == 2) then bad[#bad + 1] = "選單轉換失敗 " .. key end
                local build = function() return forge(players[0], place(where, moveable(sprite)), name) end
                local p = trial(build)
                if allow then
                    offered = offered + 1
                    local u = trial(build, UPSTREAM)
                    if p.ok ~= u.ok or p.after ~= u.after then bad[#bad + 1] = "放行的結果和上游不同 " .. key end
                else
                    refused = refused + 1
                    if p.ok or p.changed or p.sent > 0 or p.err then bad[#bad + 1] = "沒擋下 " .. key .. " " .. tostring(p.err) end
                end
            end
        end
    end
    check(string.format("選單列出的 %d 個轉換成功且結果同上游、其餘 %d 個不動物品%s", offered, refused,
        #bad > 0 and "：" .. table.concat(bad, "；", 1, math.min(#bad, 3)) or ""), #bad == 0 and offered > 0)

    -- 物品型別與動作者
    local nails = trial(function() return forge(players[0], place("main", newItem("Base.Nails")), "ATA2.TransportOven") end)
    check("不是家具的物品：拒絕、不動物品", nails and not nails.ok and not nails.changed and not nails.err)
    local obj = trial(function()
        local o = { kind = "IsoObject", container = newContainer(nil) }
        function o:getContainer() return self.container end
        return forge(players[0], o, "ATA2.TransportOven")
    end)
    check("其他型別的物件：拒絕、不動物品", obj and not obj.ok and not obj.changed and not obj.err)
    local zombie = trial(function()
        local z = newPlayer("zombie", "IsoZombie")
        return forge(z, z.inv:AddItem(moveable("appliances_cooking_01_0")), "ATA2.TransportOven")
    end)
    check("動作者不是玩家（殭屍的物品欄）：拒絕", zombie and not zombie.ok and not zombie.changed and not zombie.err)
    for i = 1, 4 do
        local odd = ({ 5, {}, false })[i] -- 第 4 個是 nil
        local r = trial(function() return forge(players[0], place("main", moveable("appliances_cooking_01_0")), odd) end)
        check("名稱不是字串（" .. type(odd) .. "）：拒絕、不丟錯", r and not r.ok and not r.changed and not r.err)
    end
    local n0, errors0 = MSP_TsarConvertApplianceGuard.rejected.alice or 0, printedMatching("tsarLib ERROR")
    local medicine = trial(function() return forge(players[0], place("main", moveable("fixtures_bathroom_01_38")), "TransportMedicine") end)
    check("表上有、物品 script 不存在（同選單不列）：拒絕、不交給上游", medicine and not medicine.ok and not medicine.changed
        and printedMatching("tsarLib ERROR") == errors0 and MSP_TsarConvertApplianceGuard.rejected.alice == n0 + 1)

    -- 動作排進去以後物品被移走
    local function queued(move)
        newWorld()
        local fridge = place("main", moveable("appliances_refrigeration_01_0"))
        local action = serverParse(forge(players[0], fridge, "ATA2.TransportFridge"))
        move(fridge)
        local before, n = snapshot(), MSP_TsarConvertApplianceGuard.rejected.alice or 0
        local ok, err = serverComplete(action)
        -- 42.23 上游自己也查還在不在原容器，要補丁自己擋下（記次數）才算
        return not ok and not err and snapshot() == before and MSP_TsarConvertApplianceGuard.rejected.alice == n + 1
    end
    check("排入後物品移到書包：拒絕、不動物品", queued(function(it) players[0].inv:Remove(it) place("bag", it) end))
    check("排入後物品欄清空（物品還記著原容器）：拒絕、不動物品", queued(function() players[0].inv.items = {} end))
    check("物品記的容器和實際所在不同：拒絕、不動物品", queued(function(it) it.container = newContainer(nil) end))

    -- 重複觸發；complete 被換掉後再觸發
    local wrapper = TCISConvertAppliance.complete
    fire("OnInitGlobalModData", false)
    check("重複觸發不重包", TCISConvertAppliance.complete == wrapper and MSP_TsarConvertApplianceGuard.original == UPSTREAM
        and printedMatching("appliance conversion guard installed") == 1)
    local calls = 0
    local replaced = function(self) calls = calls + 1 return UPSTREAM(self) end
    TCISConvertAppliance.complete = replaced
    fire("OnInitGlobalModData", false)
    local blocked = trial(function() return forge(players[0], place("main", moveable("appliances_cooking_01_0")), "Base.Katana") end)
    local legit = trial(function() return viaMenu(place("main", moveable("appliances_cooking_01_0")), "ATA2.TransportOven") end)
    check("complete 被換掉後 OnInitGlobalModData 再觸發：包新的那個，合格的交給它、不合格的照樣擋",
        MSP_TsarConvertApplianceGuard.original == replaced and TCISConvertAppliance.complete ~= replaced
        and blocked and not blocked.ok and not blocked.changed and legit and legit.ok and calls == 1)

    -- log：每個玩家第 1、10、100 次各一行；帳號、圖塊、名稱去掉控制字元、截短，名稱不是字串只記型別
    reset()
    for _ = 1, 100 do trial(function() return forge(players[0], place("main", moveable("appliances_cooking_01_0")), "Base.Katana") end) end
    trial(function() return forge(players[0], place("other", moveable("appliances_cooking_01_0")), "ATA2.TransportOven") end)
    local lines = {}
    for _, line in ipairs(printed) do if line:find("appliance conversion rejected from alice", 1, true) then lines[#lines + 1] = line end end
    check("alice 被擋 101 次只印 3 行（第 1、10、100 次）", #lines == 3 and lines[1]:find("(1 total)", 1, true) ~= nil
        and lines[2]:find("(10 total)", 1, true) ~= nil and lines[3]:find("(100 total)", 1, true) ~= nil
        and lines[1]:find("appliances_cooking_01_0 -> Base.Katana", 1, true) ~= nil)
    newWorld()
    serverRun(forge(players[1], place("other", moveable("appliances_cooking_01_0")), "Base.K\natana" .. string.rep("x", 200)))
    lines = {}
    for _, line in ipairs(printed) do if line:find("rejected from bob", 1, true) then lines[#lines + 1] = line end end
    check("bob 的第 1 次另外計、名稱去掉控制字元並截成 80 字", #lines == 1 and lines[1]:find("(1 total)", 1, true) ~= nil
        and lines[1]:find("Base.K?atana", 1, true) ~= nil and #(lines[1]:match(" %-> (.*) %(1 total%)$") or "") == 80)
    newWorld()
    players[1].name = "carol"
    serverRun(forge(players[1], place("other", moveable("appliances_cooking_01_0")), {}))
    players[0].name = "da\nve" .. string.rep("v", 100)
    serverRun(forge(players[0], place("main", moveable("odd\nsprite" .. string.rep("s", 100))), "ATA2.TransportOven"))
    local carol, dave
    for _, line in ipairs(printed) do
        if line:find("rejected from carol", 1, true) then carol = line end
        if line:find("rejected from da?ve", 1, true) then dave = line end
    end
    check("名稱不是字串：只記型別", carol ~= nil and carol:find(" -> table (1 total)", 1, true) ~= nil)
    check("帳號與圖塊也去掉控制字元、截成 80 字", dave ~= nil and not dave:find("\n", 1, true)
        and dave:find("from da?ve" .. string.rep("v", 75) .. ": no conversion odd?sprite" .. string.rep("s", 70)
            .. " -> ATA2.TransportOven (1 total)", 1, true) ~= nil)

    -- 42.22：42.17/ 的選單用自己的表；別的 MOD 先放了一張共用表也照選單的表
    reset({ ver = "42.17" })
    TsarTransportAppliance = { mod_test_0 = { "ATA2.TransportOven" } }
    local menuOven = trial(function() return viaMenu(place("main", moveable("appliances_cooking_01_0")), "ATA2.TransportOven") end)
    local sharedOnly = trial(function() return forge(players[0], place("main", moveable("mod_test_0")), "ATA2.TransportOven") end)
    check("42.17 選單、伺服器有別的 MOD 放的共用表：選單的轉換照常成功，只在共用表上的照樣拒絕", menuOven and menuOven.ok
        and menuOven.changed and sharedOnly and not sharedOnly.ok and not sharedOnly.changed)

    -- 42.23（TsarTransportAppliance）：照當下的共用表
    reset({ ver = "42.23" })
    local legit, total = 0, 0
    for sprite in pairs(MENU_TABLE) do
        for _, name in ipairs(MENU_TABLE[sprite]) do
            if KNOWN[name] then
                total = total + 1
                local r = trial(function() return viaMenu(place("main", moveable(sprite)), name) end)
                if r and r.ok and r.changed then legit = legit + 1 end
            end
        end
    end
    check(string.format("42.23：選單的 %d 個轉換照常成功", total), total > 0 and legit == total)
    TsarTransportAppliance.mod_test_0 = { "ATA2.TransportOven" }
    TsarTransportAppliance.appliances_cooking_01_0 = nil
    local n23, refused23 = MSP_TsarConvertApplianceGuard.rejected.alice or 0, printedMatching("appliance conversion refused")
    local added = trial(function() return viaMenu(place("main", moveable("mod_test_0")), "ATA2.TransportOven") end)
    local removed = trial(function() return forge(players[0], place("main", moveable("appliances_cooking_01_0")), "ATA2.TransportOven") end)
    check("42.23：共用表新增的照樣放行；拿掉的由補丁拒絕（記次數、不交給上游、不丟錯）", added and added.ok and removed
        and not removed.ok and not removed.changed and not removed.err and MSP_TsarConvertApplianceGuard.rejected.alice == n23 + 1
        and printedMatching("appliance conversion refused") == refused23)

    -- 安裝條件
    reset({ order = "before" })
    local first = trial(function() return viaMenu(place("main", moveable("appliances_cooking_01_0")), "ATA2.TransportOven") end)
    local forged = trial(function() return forge(players[0], place("main", moveable("appliances_cooking_01_0")), "Base.Katana") end)
    check("補丁比上游先載入：照樣在 OnInitGlobalModData 裝上", printedMatching("appliance conversion guard installed") == 1
        and first and first.ok and forged and not forged.ok)
    reset({ mods = { "\\tsarslib" } })
    check("mod id 寫成 \\tsarslib：照樣安裝", printedMatching("appliance conversion guard installed") == 1)
    for _, case in ipairs({ { "tsarslib 缺席", { mods = {} } }, { "不是伺服器", { server = false } } }) do
        reset(case[2])
        check(case[1] .. "：不註冊、不設全域、不印 log、不換函式", count("OnInitGlobalModData") == 0 and MSP_TsarConvertApplianceGuard == nil
            and #printed == 0 and TCISConvertAppliance.complete == UPSTREAM)
    end
    reset({ noAction = true })
    check("tsarslib 在場、動作不在：印一行 NOT installed", printedMatching("appliance conversion guard NOT installed") == 1
        and MSP_TsarConvertApplianceGuard == nil)
end

rawPrint("== tsarslib 家電轉換驗證補丁（tsarslib " .. VER .. "）")
premise()
rawPrint("== 行為")
suite()

if arg and arg[1] == "--mutants" then
    -- { 名稱, { 原文, 換成 }, ... }：一個突變可改好幾處
    local mutants = {
        { "不檢查家具", { 'if not instanceof(item, "Moveable") then return "not a movable" end', "" } },
        { "不檢查主物品欄", { " or container ~= chr:getInventory()", "" } },
        { "不檢查動作者是玩家", { 'not instanceof(chr, "IsoPlayer") or ', "" } },
        { "不比對物品記的容器", { "item:getContainer() ~= container or ", "" } },
        { "不檢查容器裡有物品", { " or not container:contains(item)", "" } },
        { "不檢查手上", { 'if chr:getPrimaryHandItem() == item or chr:getSecondaryHandItem() == item then return "item in hand" end', "" } },
        { "手上有東西就拒絕", { "chr:getPrimaryHandItem() == item or chr:getSecondaryHandItem() == item",
            "chr:getPrimaryHandItem() ~= nil or chr:getSecondaryHandItem() ~= nil" } },
        { "不檢查名稱", { 'if not listed(conversions(item:getWorldSprite()), name) then return "no conversion" end', "" } },
        { "不檢查物品 script", { 'if getItem(name) == nil then return "unknown item" end', "" } },
        { "不認共用表", { 'if type(TsarActionRules) == "table" and TsarActionRules.canConvertAppliance ~= nil then', "if false then" } },
        { "有共用表就用它", { 'type(TsarActionRules) == "table" and TsarActionRules.canConvertAppliance ~= nil', 'type(TsarTransportAppliance) == "table"' } },
        { "共用表沒有就退回自帶的表", { "TsarTransportAppliance[sprite] or nil", "TsarTransportAppliance[sprite] or TRANSPORT[sprite]" } },
        { "表少一項", { "or i >= 40 then", "or i >= 41 then" } },
        { "表多一項", { "(i <= 15 or i >= 20", "(i <= 16 or i >= 20" } },
        { "不擋重包", { "if current ~= nil and current == prev.wrapper then return end", "" } },
        { "不檢查 mod", { 'if not (mods:contains("tsarslib") or mods:contains("\\\\tsarslib")) then return end', "" } },
        { "不認 \\ 前綴", { ' or mods:contains("\\\\tsarslib")', "" } },
        { "不檢查伺服器", { "if not isServer() then return end", "" } },
        { "載入時就裝", { "Events.OnInitGlobalModData.Add(install)", "install()" } },
        { "類別不在時不印", { 'print(PREFIX .. " appliance conversion guard NOT installed', '(function() end)(PREFIX .. "' } },
        { "每次都印", { "if isPowerOfTen(n) then", "if true then" } },
        { "不分玩家計次", { "(rejected[who] or 0)", "(rejected.all or 0)" }, { "rejected[who] = n", "rejected.all = n" } },
        { "不去控制字元", { ':gsub(BAD, "?")', "" } },
        { "不截短", { ":sub(1, 80)", "" } },
        { "帳號不清理", { "clip(who)", "who" } },
        { "圖塊不清理", { "clip(self.item:getWorldSprite())", "self.item:getWorldSprite()" } },
        { "名稱不是字串照印", { 'type(name) == "string" and clip(name) or type(name)', "clip(name)" } },
        { "放行時不交給上游", { "if why == nil then return original(self) end", "if why == nil then return true end" } },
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
