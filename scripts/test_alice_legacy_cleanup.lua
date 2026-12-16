-- 離線測試：Alice's Weapon Sling 在多人模式清舊版零件（MSP_AliceLegacyCleanup 客戶端＋MSP_AliceLegacyCleanupServer 伺服器）。
-- 載入「未修改的」上游（本機 Steam 訂閱副本）alicesWeaponSling <不高於 42.23 的最大版本目錄>/media/lua/shared/AliceWeaponSling_Cleanup.lua，
-- 差分：同一份背包（主背包、袋子、袋中袋的散件，主背包、袋子、手上裝著舊零件的武器，對照用的別的零件與 modData 舊鍵），
-- 「上游原樣在單機」的結果＝「MP 客戶端送指令、伺服器處理後」的結果；MP 客戶端不動零件，只送指令。
-- 伺服器卸零件後 modData 空了的武器：上游原樣的同步封包不帶 modData、客戶端沿用上一包的（SyncHandWeaponFieldsPacket.java:185-194、222-229，
-- 照引擎的收法套到客戶端那份）；補丁先放標記，清理的同步與之後原版的同步都帶 modData（各種到達順序都試；只比 modData 與零件，不模擬彈量）。
-- 假引擎：背包與袋子（getItems 0 起算、Remove、containsEvalRecurse／getItemWithIDRecursiv 會進袋子，ItemContainer.java:1194、1263-1290、3125；
-- getCharacter 沿袋子往上找主人）、HandWeapon（getWeaponPart、detachWeaponPart 不放回容器，HandWeapon.java:1814-1840）、
-- sendRemoveItemFromContainer、syncHandWeaponFields、sendClientCommand、getTimestampMs、getOnlinePlayers、
-- OnCreatePlayer／OnGameStart／OnTick 換成假的。
--   lua scripts/test_alice_legacy_cleanup.lua             行為與邊界
--   lua scripts/test_alice_legacy_cleanup.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local ROOT = (os.getenv("PZ_WORKSHOP_DIR") or "D:/SteamLibrary/steamapps/workshop/content/108600") .. "/3775549570/mods/alicesWeaponSling/"
local MEDIA = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/"
local CLIENT = MEDIA .. "client/Patches/alicesWeaponSling/MSP_AliceLegacyCleanup.lua"
local SERVER = MEDIA .. "server/Patches/alicesWeaponSling/MSP_AliceLegacyCleanupServer.lua"
local VERSION = U.pick(ROOT)
local UPLUA = ROOT .. VERSION .. "/media/lua/"
local UPFILE = UPLUA .. "shared/AliceWeaponSling_Cleanup.lua"
local UPSRC = U.readFile(UPFILE):gsub("\r\n", "\n")
local ITEMS = U.readFile(ROOT .. VERSION .. "/media/scripts/clothing/AliceWeaponSling_items.txt"):gsub("\r\n", "\n")
local LEGACY, KEY = "Base.AliceWeaponSlingWeightReductionPart", "AliceWeaponSlingWeightReductionPart"
local MODULE, COMMAND, MARKER = "MinidoracatServerPatchFor42", "aliceLegacyCleanup", "MSP_AliceLegacyCleaned"
local INTERVAL = 10000

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, active, side, log, clock, players, online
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
    end, Remove = function(fn)
        for i, f in ipairs(handlers[name] or {}) do if f == fn then table.remove(handlers[name], i) return end end
    end }
end })
local function fire(name, ...)
    for _, fn in ipairs({ table.unpack(handlers[name] or {}) }) do fn(...) end
end
local function count(name) return #(handlers[name] or {}) end
function isClient() return side == "client" end
function isServer() return side == "server" end
function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
function instanceof(o, cls) return type(o) == "table" and o.class == cls end
function getTimestampMs() return clock end
function getNumActivePlayers() return #players + 1 end
function getSpecificPlayer(i) return players[i] end
local function javaList(t) return { size = function() return #t end, get = function(_, i) return t[i + 1] end } end
function getOnlinePlayers() return javaList(online) end
local function copyTable(t)
    local c = {}
    for k, v in pairs(t) do c[k] = v end
    return c
end
function sendRemoveItemFromContainer(c, it) log[#log + 1] = { "remove", c, it } end
-- md：封包帶的 modData，空表不帶（hasModData 是假，SyncHandWeaponFieldsPacket.java:100）
function syncHandWeaponFields(p, w) log[#log + 1] = { "sync", p, w, md = next(w.modData) ~= nil and copyTable(w.modData) or nil } end
function sendClientCommand(p, module, command, args) log[#log + 1] = { "command", p, module, command, args } end
table.wipe = table.wipe or function(t) for k in pairs(t) do t[k] = nil end end
local lastId = 0

local function newContainer(owner)
    local c = { list = {}, owner = owner }
    function c:getItems() return javaList(self.list) end
    function c:AddItem(it)
        self.list[#self.list + 1] = it
        it.container = self
        return it
    end
    function c:Remove(it)
        for i, x in ipairs(self.list) do if x == it then table.remove(self.list, i) it.container = nil return end end
    end
    function c:getCharacter()
        if self.owner then return self.owner end
        local bag = self.containingItem
        return bag and bag.container and bag.container:getCharacter() or nil
    end
    function c:containsEval(fn)
        for _, x in ipairs(self.list) do if fn(x) == true then return true end end
        return false
    end
    function c:containsEvalRecurse(fn)
        if self:containsEval(fn) then return true end
        for _, x in ipairs(self.list) do if x.inner and x.inner:containsEvalRecurse(fn) then return true end end
        return false
    end
    function c:collect(fn, out)
        for _, x in ipairs(self.list) do if fn(x) == true then out[#out + 1] = x end end
        for _, x in ipairs(self.list) do if x.inner then x.inner:collect(fn, out) end end
        return out
    end
    function c:getItemWithIDRecursiv(id) return self:collect(function(x) return x.id == id end, {})[1] end
    return c
end
local function newItem(fullType, name, class)
    lastId = lastId + 1
    local it = { class = class or "InventoryItem", fullType = fullType, name = name, modData = {}, id = lastId }
    function it:getID() return self.id end
    function it:hasModData() return next(self.modData) ~= nil end
    function it:getFullType() return self.fullType end
    function it:getModData() return self.modData end
    function it:getContainer() return self.container end
    return it
end
local function newWeapon(name, parts)
    local w = newItem("Base.HuntingRifle", name, "HandWeapon")
    w.parts = {}
    for t, fullType in pairs(parts) do w.parts[t] = newItem(fullType, name .. "." .. t, "WeaponPart") end
    function w:getWeaponPart(t) return self.parts[t] end
    -- 上游先呼叫 (character, part)，失敗才 (part)
    function w:detachWeaponPart(a, b)
        local part = b or a
        for t, x in pairs(self.parts) do
            if x == part then
                self.parts[t] = nil
                log[#log + 1] = { "detach", self, part }
            end
        end
    end
    return w
end
local function newBag(container, name)
    local bag = newItem("Base.Bag_Schoolbag", name, "InventoryContainer")
    bag.inner = newContainer()
    bag.inner.containingItem = bag
    function bag:getInventory() return self.inner end
    container:AddItem(bag)
    return bag
end
local function newPlayer(name)
    local p = { class = "IsoPlayer", onlineID = 0, current = {}, square = {} }
    p.inv = newContainer(p)
    function p:getUsername() return name end
    function p:getOnlineID() return self.onlineID end
    function p:getSquare() return self.current or self.square end -- IsoMovingObject.java:553-555
    function p:getMovingObjectIndex() return self.square and 0 or -1 end -- IsoObject.java:4877-4879
    function p:getInventory()
        if self.failInventory then
            self.failInventory = false
            error("inventory not ready")
        end
        return self.inv
    end
    function p:getPrimaryHandItem() return self.primary end
    function p:getSecondaryHandItem() return self.secondary end
    function p:isDead() return self.dead == true end
    return p
end

-- which：all（全部）、none（沒有舊零件）、deep（只在袋中袋有散件）、weapon（只有裝在武器上的）
local function fixture(p, which)
    which = which or "all"
    local r = {}
    local inv = p.inv
    local bag = newBag(inv, "bag")
    local bag2 = newBag(bag.inner, "bag2")
    if which == "all" then
        r.mainLoose = inv:AddItem(newItem(LEGACY, "mainLoose"))
        r.bagLoose = bag.inner:AddItem(newItem(LEGACY, "bagLoose"))
    end
    if which == "all" or which == "deep" then r.deepLoose = bag2.inner:AddItem(newItem(LEGACY, "deepLoose")) end
    if which == "all" or which == "weapon" then
        r.mainRifle = inv:AddItem(newWeapon("mainRifle", { Sling = LEGACY, Scope = "Base.x2Scope" }))
        r.bagRifle = bag.inner:AddItem(newWeapon("bagRifle", { Sling = LEGACY }))
    end
    if which == "all" then
        r.handRifle = inv:AddItem(newWeapon("handRifle", { Sling = LEGACY }))
        p.primary = r.handRifle
    end
    r.otherSling = inv:AddItem(newWeapon("otherSling", { Sling = "Base.OtherSling" }))
    r.plain = inv:AddItem(newWeapon("plain", {}))
    r.plain.modData[KEY] = true
    r.apple = inv:AddItem(newItem("Base.Apple", "apple"))
    return r
end

-- 背包樹的內容（名稱、零件、modData 舊鍵），排序後比對
local function snapshot(p)
    local out = {}
    local function walk(c, path)
        for _, it in ipairs(c.list) do
            local s = path .. "/" .. it.name
            if it.parts then
                local ps = {}
                for t, part in pairs(it.parts) do ps[#ps + 1] = t .. "=" .. part.fullType end
                table.sort(ps)
                s = s .. "[" .. table.concat(ps, ",") .. "]" .. (it.modData[KEY] and "{key}" or "")
            end
            out[#out + 1] = s
            if it.inner then walk(it.inner, s) end
        end
    end
    walk(p.inv, "")
    table.sort(out)
    return table.concat(out, "\n")
end
local function logged(kind)
    local out = {}
    for _, e in ipairs(log) do if e[1] == kind then out[#out + 1] = e end end
    return out
end
local function loggedNames(kind)
    local out = {}
    for _, e in ipairs(logged(kind)) do out[#out + 1] = e[3].name end
    table.sort(out)
    return table.concat(out, ",")
end

local MUTATION
local function loadFile(path)
    local source = U.readFile(path)
    if MUTATION and MUTATION[1] == path then
        local s, e = source:find(MUTATION[2], 1, true)
        assert(s, "突變找不到原文：" .. MUTATION[2])
        source = source:sub(1, s - 1) .. MUTATION[3] .. source:sub(e + 1)
    end
    assert(load(source, "@" .. path))()
end
local function isUpstream(fn) return type(fn) == "function" and debug.getinfo(fn, "S").source == "@" .. UPFILE end
local function aws() return AliceWeaponSling and AliceWeaponSling.WeightReductionPart end

-- opts.side：client（MP 客戶端）、sp（單機）、server；opts.mods：啟用的 MOD；opts.upstream＝false 不載上游；
-- opts.shape(AWS)：載完上游、載入補丁前改上游表。兩個補丁檔每一側都載入，守衛要自己擋掉不該在這一側的。
local function reset(opts)
    opts = opts or {}
    handlers, printed, log, clock = {}, {}, {}, opts.clock or 100000
    active = opts.mods or { alicesWeaponSling = true, MinidoracatServerPatchFor42 = true }
    side = opts.side or "client"
    AliceWeaponSling, MSP_AliceLegacyCleanup, MSP_AliceLegacyCleanupServer = nil, nil, nil
    players = { [0] = newPlayer("alice") }
    online = { players[0] }
    if opts.upstream ~= false then assert(load(UPSRC, "@" .. UPFILE))() end
    if opts.shape then opts.shape(aws()) end
    loadFile(CLIENT)
    loadFile(SERVER)
    return players[0]
end
local function login(p)
    fire("OnCreatePlayer", 0, p)
    fire("OnGameStart")
end
local function ticks(n) for _ = 1, n do fire("OnTick") end end
local function command(p, module, command_)
    fire("OnClientCommand", module or MODULE, command_ or COMMAND, p, {})
end

local function suite()
    -- 1. 前提（失敗＝上游改了，照 upstream.json 3775549570 的 recheck 重核）
    local function occurrences(src, text)
        local n, at = 0, 1
        while true do
            local s, e = src:find(text, at, true)
            if not s then return n end
            n, at = n + 1, e + 1
        end
    end
    check("前提：上游的常數、登入排程與經表呼叫的入口沒變",
        UPSRC:find('AWS.PART_FULL_TYPE = "Base.AliceWeaponSlingWeightReductionPart"', 1, true)
        and UPSRC:find('AWS.PART_TYPE = "Sling"', 1, true) and UPSRC:find('AWS.MODDATA_KEY = "AliceWeaponSlingWeightReductionPart"', 1, true)
        and UPSRC:find("for _, delay in ipairs({ 1, 10, 30, 60 }) do", 1, true)
        and UPSRC:find("Events.OnCreatePlayer.Add(onCreatePlayer)\nEvents.OnGameStart.Add(onGameStart)", 1, true)
        and UPSRC:find("function AliceWeaponSling.removeLegacyWeaponPart(character, weapon)\n    return AWS.remove(character, weapon)\nend", 1, true)
        and occurrences(UPSRC, "AWS.cleanCharacter") == 3 and occurrences(UPSRC, "AWS.remove") == 5
        and occurrences(UPSRC, "function AWS.cleanCharacter(") == 1 and occurrences(UPSRC, "function AWS.remove(") == 1
        and occurrences(UPSRC, "cleanCharacter") == 3)
    -- 新增的呼叫者可能在補丁換表之前先抓住上游函式。
    local files = U.listDirs("lua", { UPLUA, ROOT .. "common/media/lua/" })
    local callers, other = {}, {}
    local menu, action, otherSender
    for dir, list in pairs(files) do
        for _, rel in ipairs(list) do
            if dir .. rel ~= UPFILE then
                local raw = U.readFile(dir .. rel)
                -- 清理表可能用字串鍵存取，物品型別也是字串；這兩項要在移除字串前查。
                if raw:find("cleanCharacter", 1, true) or raw:find("WeightReductionPart", 1, true) then other[#other + 1] = rel end
                local src = U.luaCode(raw)
                local n = occurrences(src, "removeLegacyWeaponPart(")
                if n > 0 then callers[#callers + 1] = rel .. "=" .. n end
                if rel == "client/AliceWeaponSling_TextureToggle.lua" then menu = src:gsub("%s+", " ") end
                if rel == "shared/TimedActions/ISClothingExtraAction_AliceWeaponSling.lua" then
                    action = src:gsub("%s+", " ")
                elseif src:find("send%w+Item%w*Container") then
                    otherSender = rel
                end
            end
        end
    end
    table.sort(callers)
    check("前提：上游其他檔只有 hotbar 的五個 removeLegacyWeaponPart 呼叫點，沒有直接用清理表",
        table.concat(callers, ";") == "client/AliceWeaponSling_ISHotbar.lua=3;shared/TimedActions/ISAttachItemHotbar_AliceWeaponSling.lua=2"
        and #other == 0)
    check("前提：外觀選單先轉移，再排換裝動作；清理與換裝以外不送物品異動",
        not otherSender and menu and menu:find("ISInventoryPaneContextMenu.transferIfNeeded(playerObj, item) ISTimedActionQueue.add(ISClothingExtraAction:new(", 1, true))
    check("前提：換裝動作驗外觀型別，未穿著的背帶由 complete 切換",
        action and action:find("function ISClothingExtraAction:isValidExtra()", 1, true)
        and action:find("if targetType and targetType == self.extra then return true", 1, true)
        and action:match("function ISClothingExtraAction:complete%(%) if isTextureToggleAction%(self%) [^;]-not self.character:isEquippedClothing%(self.item%) then return completeUnwornTextureToggle%(self%)")
        and occurrences(action, "completeUnwornTextureToggle") == 2
        and occurrences(action, "sendRemoveItemFromContainer(") == 1 and occurrences(action, "sendAddItemToContainer(") == 1)
    local block = ITEMS:match("item AliceWeaponSlingWeightReductionPart%s*(%b{})")
    check("前提：舊零件是 Sling 槽的 weaponpart、沒有 OnDetach／CanDetach 回呼",
        block ~= nil and block:find("ItemType = base:weaponpart", 1, true) and block:find("PartType = Sling", 1, true)
        and block:find("Detach", 1, true) == nil)

    -- 2. 單機：補丁零行為，上游原樣清掉散件、卸掉舊零件、清掉 modData 舊鍵（＝差分的基準）
    local p = reset({ side = "sp" })
    local r = fixture(p)
    login(p)
    ticks(61)
    local spSnap, spRemoved, spSynced = snapshot(p), loggedNames("remove"), loggedNames("sync")
    check("單機：補丁不設全域表、不換上游函式、不註冊指令、不印 log", MSP_AliceLegacyCleanup == nil and MSP_AliceLegacyCleanupServer == nil
        and isUpstream(aws().cleanCharacter) and isUpstream(aws().remove) and count("OnClientCommand") == 0
        and count("OnServerCommand") == 0 and #printed == 0)
    check("單機：上游清掉三件散件、卸掉三把武器的舊零件、不動別的零件與 Sling 槽的別種零件",
        spRemoved == "bagLoose,deepLoose,mainLoose" and spSynced == "bagRifle,handRifle,mainRifle"
        and r.mainRifle.parts.Sling == nil and r.mainRifle.parts.Scope ~= nil and r.otherSling.parts.Sling ~= nil
        and r.plain.modData[KEY] == nil and #logged("command") == 0)

    -- 3. MP 客戶端：不動物品，連上之後才送指令
    p = reset()
    p.onlineID = -1
    r = fixture(p)
    local before = snapshot(p)
    login(p)
    check("MP 客戶端：OnCreatePlayer／OnGameStart 當下（onlineID -1）不送指令、不動物品",
        #logged("command") == 0 and #logged("remove") == 0 and #logged("detach") == 0 and snapshot(p) == before)
    p.onlineID = 7
    ticks(61)
    local cmds = logged("command")
    local wellFormed = #cmds > 0
    for _, c in ipairs(cmds) do
        if c[2] ~= p or c[3] ~= MODULE or c[4] ~= COMMAND or type(c[5]) ~= "table" or next(c[5]) ~= nil then wellFormed = false end
    end
    check("MP 客戶端：上游的 tick 排程連上後送指令（沒有參數），客戶端自己不刪不拆、不送刪除", wellFormed
        and #logged("remove") == 0 and #logged("detach") == 0 and #logged("sync") == 0 and snapshot(p) == before)
    check("MP 客戶端：換上補丁的兩個函式、不印 log", aws().cleanCharacter == MSP_AliceLegacyCleanup.clean
        and aws().remove == MSP_AliceLegacyCleanup.remove and isUpstream(MSP_AliceLegacyCleanup.upstreamClean)
        and isUpstream(MSP_AliceLegacyCleanup.upstreamRemove) and #printed == 0)
    log = {}
    AliceWeaponSling.removeLegacyWeaponPart(p, r.mainRifle)
    check("MP 客戶端：hotbar 入口（removeLegacyWeaponPart）不拆、送一筆指令", #logged("command") == 1 and #logged("detach") == 0
        and r.mainRifle.parts.Sling ~= nil)
    log = {}
    AliceWeaponSling.removeLegacyWeaponPart(p, r.otherSling)
    AliceWeaponSling.removeLegacyWeaponPart(p, r.plain)
    AliceWeaponSling.removeLegacyWeaponPart(p, r.apple)
    p.onlineID = -1
    AliceWeaponSling.removeLegacyWeaponPart(p, r.mainRifle)
    check("MP 客戶端：hotbar 入口遇到別種零件、沒零件、不是武器或還沒連上都不送", #logged("command") == 0 and r.otherSling.parts.Sling ~= nil)
    for _, case in ipairs({ { "none", 0, "沒有舊零件：整輪 0 筆" }, { "deep", 1, "只有袋中袋的散件：會送" },
        { "weapon", 1, "只有裝在武器上的：會送" } }) do
        p = reset()
        fixture(p, case[1])
        login(p)
        ticks(61)
        check("MP 客戶端：" .. case[3], (#logged("command") > 0 and 1 or 0) == case[2] and #logged("remove") == 0 and #logged("detach") == 0)
    end

    -- 伺服器卸零件後的武器同步照引擎的收法套到客戶端那份：封包帶零件清單；沒帶 modData 而客戶端那把 hasModData 為真，就套上一包的
    local function staleFixture(pl)
        local onlyKey = pl.inv:AddItem(newWeapon("onlyKey", { Sling = LEGACY }))
        onlyKey.modData[KEY] = true
        local withData = pl.inv:AddItem(newWeapon("withData", { Sling = LEGACY }))
        withData.modData[KEY], withData.modData.other = true, "A"
        return withData, onlyKey
    end
    local function apply(packets, map)
        local cached
        for _, e in ipairs(packets) do
            local w = map[e[3]]
            if e.md then cached = e.md end
            if w:hasModData() and cached then
                table.wipe(w.modData)
                for k, v in pairs(cached) do w.modData[k] = v end
            end
            w.parts.Sling = nil
        end
    end
    p = reset({ side = "server" })
    local sa, sb = staleFixture(p)
    aws().cleanCharacter(p)
    local packets = logged("sync")
    local ca, cb = staleFixture(newPlayer("client"))
    apply(packets, { [sa] = ca, [sb] = cb })
    check("前提：上游原樣先同步帶 modData 的那把，只有舊鍵的那把同步時不帶 modData，客戶端那把就變成另一把的 modData",
        #packets == 2 and packets[1][3] == sa and packets[1].md ~= nil and packets[2][3] == sb and packets[2].md == nil
        and cb.modData.other == "A")
    p = reset({ side = "server" })
    sa, sb = staleFixture(p)
    command(p)
    packets = logged("sync")
    check("伺服器：兩把都先放標記再讓上游清，同步都帶 modData，呼叫完換回 AWS.remove",
        #packets == 2 and packets[1].md ~= nil and packets[1].md[MARKER] and packets[1].md.other == "A"
        and packets[2].md ~= nil and packets[2].md[MARKER] and packets[2].md[KEY] == nil and isUpstream(aws().remove))
    log = {}
    syncHandWeaponFields(p, sb)
    local reload = logged("sync")[1]
    local ordersOk = reload.md ~= nil
    for _, order in ipairs({ { packets[1], packets[2], reload }, { packets[1], reload, packets[2] }, { reload, packets[1], packets[2] },
        { packets[2], packets[1] } }) do
        ca, cb = staleFixture(newPlayer("client"))
        apply(order, { [sa] = ca, [sb] = cb })
        ordersOk = ordersOk and ca.modData.other == "A" and ca.parts.Sling == nil and cb.parts.Sling == nil
            and cb.modData.other == nil and cb.modData[KEY] == nil
    end
    check("MP 客戶端：清理的兩包與之後原版對那把的同步（例如上彈）不論先後，兩把都卸掉舊零件，只有舊鍵的那把不沾另一把的 modData",
        ordersOk)

    -- 4. 伺服器：處理一筆指令的結果＝單機上游的結果
    p = reset({ side = "server" })
    r = fixture(p)
    check("伺服器：註冊一個處理器、印一行 installed、不換上游函式", count("OnClientCommand") == 1 and #printed == 1
        and printedMatching("legacy cleanup fix installed") == 1 and isUpstream(aws().cleanCharacter) and MSP_AliceLegacyCleanup == nil)
    command(p)
    local ownerOk = #logged("remove") == 3
    for _, e in ipairs(logged("remove")) do if e[2]:getCharacter() ~= p then ownerOk = false end end
    check("差分：伺服器處理後的背包樹＝單機上游的結果", snapshot(p) == spSnap)
    check("差分：伺服器送的刪除與武器同步＝單機上游呼叫的（刪除的容器主人是送的人）",
        loggedNames("remove") == spRemoved and loggedNames("sync") == spSynced and ownerOk)
    local marked = true
    for _, e in ipairs(logged("sync")) do if not (e.md and e.md[MARKER]) then marked = false end end
    check("伺服器：上游清到的武器先放標記（同步都帶 modData），只有舊鍵、沒零件的那把也放；別種零件的那把不放",
        marked and r.plain.modData[MARKER] == true and r.plain.modData[KEY] == nil and next(r.otherSling.modData) == nil)

    -- 節流：同一個人 INTERVAL 內只處理一次，時間在呼叫上游前記下
    local loose = p.inv:AddItem(newItem(LEGACY, "again"))
    command(p)
    clock = clock + INTERVAL - 1
    command(p)
    check("伺服器：同一個人 MIN_INTERVAL_MS 內的指令不處理", loose.container == p.inv)
    clock = clock + 1
    command(p)
    check("伺服器：過了 MIN_INTERVAL_MS 再處理", loose.container == nil)
    loose = p.inv:AddItem(newItem(LEGACY, "trailing"))
    command(p)
    ticks(3)
    local early = loose.container == p.inv and count("OnTick") == 1
    clock = clock + INTERVAL
    ticks(1)
    check("伺服器：期間的指令到期補做一次（不必再送）；到期前的 tick 不做，做完清掉待辦、拿掉 OnTick",
        early and loose.container == nil and count("OnTick") == 0 and next(MSP_AliceLegacyCleanupServer.pending) == nil)
    clock = clock - 5000
    loose = p.inv:AddItem(newItem(LEGACY, "backwards"))
    command(p)
    check("伺服器：時鐘倒退就放行", loose.container == nil)
    clock = clock + INTERVAL
    loose = p.inv:AddItem(newItem(LEGACY, "noSquare"))
    p.square = nil
    command(p)
    ticks(2)
    local held = loose.container == p.inv and count("OnTick") == 1
    p.square = {}
    ticks(1)
    check("伺服器：角色的 square 欄位還是 nil（getSquare 已回 current）先不做，有值之後的 tick 才做", held and loose.container == nil
        and count("OnTick") == 0)
    loose = p.inv:AddItem(newItem(LEGACY, "offline"))
    command(p)
    online = {}
    clock = clock + INTERVAL
    ticks(1)
    online = { p }
    check("伺服器：到期時人已離線就不補做、清掉待辦、拿掉 OnTick", loose.container == p.inv and count("OnTick") == 0
        and next(MSP_AliceLegacyCleanupServer.pending) == nil)
    loose = p.inv:AddItem(newItem(LEGACY, "dead"))
    p.square, p.dead = nil, true
    command(p)
    ticks(1)
    p.square, p.dead = {}, nil
    check("伺服器：角色死了（死亡畫面不在格子裡）就丟待辦、不清、拿掉 OnTick", loose.container == p.inv and count("OnTick") == 0
        and next(MSP_AliceLegacyCleanupServer.pending) == nil)
    command(p)
    loose = p.inv:AddItem(newItem(LEGACY, "replaced"))
    command(p)
    local p2 = newPlayer("alice")
    local p2Loose = p2.inv:AddItem(newItem(LEGACY, "p2Loose"))
    online = { p2 }
    clock = clock + INTERVAL
    ticks(1)
    online = { p }
    check("伺服器：到期時同名換了一個角色就不補做，兩個角色的背包都不動", loose.container == p.inv and p2Loose.container == p2.inv
        and count("OnTick") == 0)
    local b = newPlayer("bob")
    local bobLoose = b.inv:AddItem(newItem(LEGACY, "bobLoose"))
    loose = p.inv:AddItem(newItem(LEGACY, "afterBob"))
    command(b)
    check("伺服器：節流分玩家、只清送的人的背包", bobLoose.container == nil and loose.container == p.inv)
    for _, case in ipairs({ { "Other", COMMAND, p }, { MODULE, "aliceSlingToggle", p }, { MODULE, COMMAND, nil } }) do
        clock = clock + INTERVAL
        command(case[3], case[1], case[2])
    end
    check("伺服器：別的 module／command 或沒有玩家不處理", loose.container == p.inv)
    clock = clock + INTERVAL
    p.failInventory = true
    local ok = pcall(command, p)
    check("伺服器：上游丟錯時印一行、處理器不丟錯、換回 AWS.remove", ok
        and printedMatching("legacy cleanup failed for alice") == 1 and isUpstream(aws().remove))
    command(p)
    check("伺服器：上游丟錯後同一段時間內不重試（時間在呼叫前記下）", loose.container == p.inv)

    -- 5. 負對照（E2E 用）：enabled＝false 兩個入口都照上游原樣
    p = reset()
    fixture(p)
    MSP_AliceLegacyCleanup.enabled = false
    login(p)
    ticks(61)
    check("enabled＝false：MP 客戶端照上游自己刪、自己送刪除（原本被踢的那條路），不送指令",
        snapshot(p) == spSnap and loggedNames("remove") == spRemoved and #logged("command") == 0)
    p = reset()
    r = fixture(p, "weapon")
    MSP_AliceLegacyCleanup.enabled = false
    AliceWeaponSling.removeLegacyWeaponPart(p, r.mainRifle)
    check("enabled＝false：hotbar 入口照上游在本機拆", r.mainRifle.parts.Sling == nil and #logged("command") == 0)

    -- 6. 安裝條件
    reset({ upstream = false, mods = { MinidoracatServerPatchFor42 = true } })
    check("上游缺席（客戶端）：不設全域表、不印 log", MSP_AliceLegacyCleanup == nil and #printed == 0)
    reset({ side = "server", upstream = false, mods = { MinidoracatServerPatchFor42 = true } })
    check("上游缺席（伺服器）：不註冊、不設全域表、不印 log", count("OnClientCommand") == 0 and MSP_AliceLegacyCleanupServer == nil and #printed == 0)
    reset({ mods = { ["\\alicesWeaponSling"] = true, MinidoracatServerPatchFor42 = true } })
    check("mod id 寫成 \\alicesWeaponSling：客戶端照樣裝", MSP_AliceLegacyCleanup ~= nil)
    reset({ side = "server", mods = { ["\\alicesWeaponSling"] = true, MinidoracatServerPatchFor42 = true } })
    check("mod id 寫成 \\alicesWeaponSling：伺服器照樣裝", MSP_AliceLegacyCleanupServer ~= nil and count("OnClientCommand") == 1)
    for _, case in ipairs({ { "缺 remove", function(a) a.remove = nil end }, { "缺 cleanCharacter", function(a) a.cleanCharacter = nil end },
        { "PART_TYPE 不是字串", function(a) a.PART_TYPE = 1 end }, { "PART_FULL_TYPE 不是字串", function(a) a.PART_FULL_TYPE = nil end } }) do
        reset({ shape = case[2] })
        check("上游形狀不符（" .. case[1] .. "）：客戶端印一行 NOT installed、不換", MSP_AliceLegacyCleanup == nil
            and printedMatching("legacy cleanup fix NOT installed") == 1 and #printed == 1
            and (aws().cleanCharacter == nil or isUpstream(aws().cleanCharacter)) and (aws().remove == nil or isUpstream(aws().remove)))
    end
    for _, case in ipairs({ { "缺 cleanCharacter", function(a) a.cleanCharacter = nil end }, { "缺 remove", function(a) a.remove = nil end },
        { "MODDATA_KEY 不是字串", function(a) a.MODDATA_KEY = nil end }, { "PART_FULL_TYPE 不是字串", function(a) a.PART_FULL_TYPE = nil end } }) do
        reset({ side = "server", shape = case[2] })
        check("上游形狀不符（" .. case[1] .. "）：伺服器印一行 NOT installed、不註冊", MSP_AliceLegacyCleanupServer == nil
            and count("OnClientCommand") == 0 and printedMatching("legacy cleanup fix NOT installed") == 1 and #printed == 1)
    end
    reset()
    check("伺服器檔在客戶端不載入", MSP_AliceLegacyCleanupServer == nil and count("OnClientCommand") == 0)
    loadFile(CLIENT)
    check("客戶端重複載入：還是第一次換上的、記的上游是原函式", aws().cleanCharacter == MSP_AliceLegacyCleanup.clean
        and isUpstream(MSP_AliceLegacyCleanup.upstreamClean) and isUpstream(MSP_AliceLegacyCleanup.upstreamRemove))
    reset({ side = "server" })
    loadFile(SERVER)
    check("客戶端檔在伺服器不載入；伺服器重複載入只註冊一次", MSP_AliceLegacyCleanup == nil and isUpstream(aws().cleanCharacter)
        and isUpstream(aws().remove) and count("OnClientCommand") == 1)
end

rawPrint("== Alice's Weapon Sling 多人模式清舊零件（上游 " .. VERSION .. "）")
suite()

if arg and arg[1] == "--mutants" then
    local mutants = {
        { CLIENT, "單機也換", "if not isClient() or MSP_AliceLegacyCleanup then return end", "if isServer() or MSP_AliceLegacyCleanup then return end" },
        { CLIENT, "只換 cleanCharacter", "AWS.cleanCharacter, AWS.remove = clean, remove", "AWS.cleanCharacter = clean" },
        { CLIENT, "包裝裡照樣呼叫上游", "    if not MSP_AliceLegacyCleanup.enabled then return upstreamClean(character) end\n",
            "    upstreamClean(character)\n" },
        { CLIENT, "沒連上也送", "    if character:getOnlineID() ~= -1 then sendClientCommand(character, MODULE, COMMAND, {}) end\n",
            "    sendClientCommand(character, MODULE, COMMAND, {})\n" },
        { CLIENT, "不進袋子", "containsEvalRecurse(isLegacy)", "containsEval(isLegacy)" },
        { CLIENT, "只看散件", " or hasLegacyPart(item) end", " end" },
        { CLIENT, "沒東西也送", "if character and character:getInventory():containsEvalRecurse(isLegacy) then", "if character then" },
        { CLIENT, "enabled＝false 不回上游（cleanCharacter）",
            "    if not MSP_AliceLegacyCleanup.enabled then return upstreamClean(character) end\n", "" },
        { CLIENT, "enabled＝false 不回上游（remove）",
            "    if not MSP_AliceLegacyCleanup.enabled then return upstreamRemove(character, weapon) end\n", "" },
        { CLIENT, "不看形狀", ' or type(AWS.remove) ~= "function"', "" },
        { CLIENT, "別種 Sling 零件也算", "return part ~= nil and part:getFullType() == AWS.PART_FULL_TYPE", "return part ~= nil" },
        { CLIENT, "客戶端不檢查上游啟用", 'if not (mods:contains("alicesWeaponSling") or mods:contains("\\\\alicesWeaponSling")) then return end', "" },
        { SERVER, "不節流", "    return t == nil or now < t or now - t >= MIN_INTERVAL_MS\n", "    return true\n" },
        { SERVER, "失敗不記時間", "    local ok, err = pcall(upstream, player)\n",
            "    local ok, err = pcall(upstream, player)\n    if not ok then last[name] = nil end\n" },
        { SERVER, "節流不分玩家", "local name, now = player:getUsername(), getTimestampMs()", 'local name, now = "all", getTimestampMs()' },
        { SERVER, "時鐘倒退不放行", "t == nil or now < t or now - t", "t == nil or now - t" },
        { SERVER, "期間的指令丟掉不補做", "    pending[name] = player\n", "" },
        { SERVER, "補做不等到期", "        elseif due(name, now) and ready(player) then\n", "        elseif ready(player) then\n" },
        { SERVER, "補做不等站上地圖", "        elseif due(name, now) and ready(player) then\n", "        elseif due(name, now) then\n" },
        { SERVER, "指令不等站上地圖", "if due(name, now) and ready(player) then return run", "if due(name, now) then return run" },
        { SERVER, "用 getSquare 判斷", "local function ready(player) return player:getMovingObjectIndex() >= 0 end",
            "local function ready(player) return player:getSquare() ~= nil end" },
        { SERVER, "補做不看在線", "        if not online[player] or player:isDead() then\n", "        if player:isDead() then\n" },
        { SERVER, "死了不丟待辦", " or player:isDead()", "" },
        { SERVER, "做完不清待辦", "    last[name], pending[name] = now, nil\n", "    last[name] = now\n" },
        { SERVER, "離線不清待辦", "            pending[name] = nil\n", "" },
        { SERVER, "補做完不拿掉 OnTick", "        Events.OnTick.Remove(onTick)\n", "" },
        { SERVER, "還有沒到期的也拿掉 OnTick", "            waiting = true\n", "" },
        { SERVER, "不加標記", "then data[MARKER] = true end", "then end" },
        { SERVER, "每把武器都加標記",
            "if data[AWS.MODDATA_KEY] ~= nil or (part ~= nil and part:getFullType() == AWS.PART_FULL_TYPE) then", "if true then" },
        { SERVER, "只看零件不看舊鍵", "if data[AWS.MODDATA_KEY] ~= nil or (part", "if (part" },
        { SERVER, "不換回 AWS.remove", "    AWS.remove = remove\n", "" },
        { SERVER, "伺服器不看形狀", ' or type(AWS.remove) ~= "function" or type(AWS.MODDATA_KEY) ~= "string"', "" },
        { SERVER, "不 pcall", "local ok, err = pcall(upstream, player)", "local ok, err = true, upstream(player)" },
        { SERVER, "不比對 command", "if module ~= MODULE or command ~= COMMAND or player == nil", "if module ~= MODULE or player == nil" },
        { SERVER, "伺服器檔在客戶端也載入", "if not isServer() or MSP_AliceLegacyCleanupServer then return end",
            "if MSP_AliceLegacyCleanupServer then return end" },
        { SERVER, "伺服器不檢查上游啟用", 'if not (mods:contains("alicesWeaponSling") or mods:contains("\\\\alicesWeaponSling")) then return end', "" },
    }
    rawPrint("== 突變")
    local survived = 0
    for _, m in ipairs(mutants) do
        MUTATION = { m[1], m[3], m[4] }
        local before, beforePass = fail, pass
        quiet = true
        local ok, err = pcall(suite)
        quiet = false
        local missing = not ok and tostring(err):find("突變找不到原文", 1, true) ~= nil
        local killed = not missing and (not ok or fail > before)
        fail, pass = before, beforePass
        if not killed then survived = survived + 1 end
        rawPrint((killed and "  KILLED    " or "  SURVIVED  ") .. m[2] .. (ok and "" or "（" .. tostring(err):sub(1, 80) .. "）"))
    end
    MUTATION = nil
    check("所有突變都被抓到", survived == 0)
end

rawPrint(string.format("結果：%d PASS，%d FAIL", pass, fail))
os.exit(fail == 0 and 0 or 1)
