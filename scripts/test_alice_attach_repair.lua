-- 離線測試：Alice's Weapon Sling 掛上 hotbar 後補掛期間物品已離開主背包不再本機拉回（MSP_AliceAttachRepair）。
-- 載入「未修改的」上游 shared／client 檔（本機 Steam 訂閱副本）與原版 ISHotbar.lua，用假引擎做「上游原樣 vs 補丁」差分。
--   lua scripts/test_alice_attach_repair.lua            上游前提、差分、邊界、安裝條件
--   lua scripts/test_alice_attach_repair.lua --mutants  另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local WS = "D:/SteamLibrary/steamapps/workshop/content/108600/"
local ROOT = WS .. "3775549570/mods/alicesWeaponSling/"
local RADIAL_ROOT = WS .. "3775549570/mods/alicesWeaponSlingRadialMenu/"
local VERSION = U.pick(ROOT)
local DELAYS = { 1, 2, 5, 10, 15, 30 }
local UPLUA = ROOT .. VERSION .. "/media/lua/"
local UP_SHARED = UPLUA .. "shared/TimedActions/ISAttachItemHotbar_AliceWeaponSling.lua"
local UP_CLIENT = UPLUA .. "client/AliceWeaponSling_ISHotbar.lua"
local VANILLA_HOTBAR = "D:/SteamLibrary/steamapps/common/ProjectZomboid/media/lua/client/Hotbar/ISHotbar.lua"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/"
    .. "client/Patches/alicesWeaponSling/MSP_AliceAttachRepair.lua"

local UP_SHARED_RAW = U.readFile(UP_SHARED)
local UP_SHARED_SRC = UP_SHARED_RAW:gsub("\r\n", "\n")
local UP_CLIENT_SRC = U.readFile(UP_CLIENT):gsub("\r\n", "\n")
local VANILLA_HOTBAR_SRC = U.readFile(VANILLA_HOTBAR):gsub("\r\n", "\n")

local pass, fail = 0, 0
local failedNames = {}
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1; failedNames[#failedNames + 1] = name end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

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

local function hashLines(lines)
    local h = 0
    for _, line in ipairs(lines) do
        for i = 1, #line do h = (h * 31 + line:byte(i)) % 2147483647 end
        h = (h * 31 + 10) % 2147483647
    end
    return h
end

local function occurrences(src, text)
    local n, at = 0, 1
    while true do
        local s, e = src:find(text, at, true)
        if not s then return n end
        n, at = n + 1, e + 1
    end
end

-- ===== 假引擎 =====
local handlers, printed, log, activeMods, side, filesOverride
local currentTick = 0
local serverOwners = {}
local MUTATION

local function resetLog() log = {} end
local function record(kind, ...)
    log[#log + 1] = { tick = currentTick, kind = kind, ... }
end

local function countKind(kind, filterFn)
    local n = 0
    for _, e in ipairs(log) do
        if e.kind == kind and (not filterFn or filterFn(e)) then n = n + 1 end
    end
    return n
end

local function logSignature(entries)
    local out = {}
    for _, e in ipairs(entries or log) do
        local parts = { tostring(e.tick), e.kind }
        for i = 1, #e do parts[#parts + 1] = tostring(e[i]) end
        out[#out + 1] = table.concat(parts, "|")
    end
    return table.concat(out, "\n")
end

local function prefixSignature(maxTick)
    local out = {}
    for _, e in ipairs(log) do
        if e.tick <= maxTick then
            local parts = { tostring(e.tick), e.kind }
            for i = 1, #e do parts[#parts + 1] = tostring(e[i]) end
            out[#out + 1] = table.concat(parts, "|")
        end
    end
    return table.concat(out, "\n")
end

local function printedMatching(text)
    local n = 0
    for _, line in ipairs(printed) do if line:find(text, 1, true) then n = n + 1 end end
    return n
end

function print(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    printed[#printed + 1] = table.concat(parts, " ")
end

local function newEvent()
    local list = {}
    return {
        list = list,
        Add = function(fn)
            if type(fn) == "function" then list[#list + 1] = fn end
        end,
        Remove = function(fn)
            for i, f in ipairs(list) do
                if f == fn then table.remove(list, i); return end
            end
        end,
    }
end

local function fire(name, ...)
    local ev = handlers[name]
    if not ev then return end
    local snap = {}
    for i, fn in ipairs(ev.list) do snap[i] = fn end
    for _, fn in ipairs(snap) do fn(...) end
end

local function listenerCount(name)
    return handlers[name] and #handlers[name].list or 0
end

local function upstreamListenerCount(name)
    local ev = handlers[name]
    if not ev then return 0 end
    local n = 0
    for _, fn in ipairs(ev.list) do
        if debug.getinfo(fn, "S").source == "@" .. UP_SHARED then n = n + 1 end
    end
    return n
end

function isClient() return side == "client" end
function isServer() return side == "server" end
function getActivatedMods() return { contains = function(_, id) return activeMods[id] == true end } end
local function defaultGetFilenameOfClosure(fn)
    if type(fn) ~= "function" then return nil end
    local src = debug.getinfo(fn, "S").source
    if src and src:sub(1, 1) == "@" then return src:sub(2) end
    return src
end
getFilenameOfClosure = defaultGetFilenameOfClosure
function getModFileReader(modId, path)
    if modId ~= "alicesWeaponSling" then return nil end
    local ov = filesOverride and filesOverride[path]
    if ov == false then return nil end
    if ov == error then error("reader error") end
    local text = ov
    if text == nil then
        if path == "media/lua/shared/TimedActions/ISAttachItemHotbar_AliceWeaponSling.lua" then
            text = UP_SHARED_RAW
        else
            return nil
        end
    end
    local lines, idx = javaLines(text), 0
    return {
        readLine = function() idx = idx + 1; return lines[idx] end,
        close = function() end,
    }
end

local function javaList(t)
    return {
        size = function() return #t end,
        get = function(_, i) return t[i + 1] end,
        isEmpty = function() return #t == 0 end,
    }
end

table.wipe = table.wipe or function(t) for k in pairs(t) do t[k] = nil end end

local function stubVanillaDeps()
    require = function() end
    ISPanelJoypad = {
        derive = function(cls, name)
            local sub = {}
            sub.__index = sub
            setmetatable(sub, { __index = cls })
            return sub
        end,
        new = function(cls, x, y, width, height)
            local o = { x = x, y = y, width = width or 400, height = height or 82 }
            setmetatable(o, cls)
            return o
        end,
        setWidth = function(self, w) self.width = w end,
        setX = function(self, x) self.x = x end,
        setY = function(self, y) self.y = y end,
        isVisible = function() return true end,
        setVisible = function() end,
        getMouseX = function() return -100 end,
        getMouseY = function() return -100 end,
        addToUIManager = function() end,
    }
    UIFont = { Small = "Small" }
    getTextManager = function()
        return {
            getFontHeight = function() return 14 end,
            MeasureStringX = function() return 40 end,
        }
    end
    getCore = function() return { getScreenWidth = function() return 1920 end, getScreenHeight = function() return 1080 end } end
    getTexture = function() return {} end
    JoypadState = { players = {} }
    ISInventoryPage = { renderDirty = false }
    ISTimedActionQueue = {
        queues = {},
        add = function(act) record("queueAdd", act) end,
    }
    ISInventoryPaneContextMenu = { transferIfNeeded = function() end }
    ISBaseTimedAction = {
        derive = function(cls, name)
            local sub = {}
            sub.__index = sub
            setmetatable(sub, { __index = cls })
            return sub
        end,
        new = function(cls, chr)
            local o = { character = chr }
            setmetatable(o, cls)
            return o
        end,
        perform = function(self) record("basePerform", self.item and self.item.name or "?") end,
        stop = function(self) record("baseStop", self.item and self.item.name or "?") end,
        adjustMaxTime = function(_, t) return t end,
    }
    ISAttachItemHotbar = ISBaseTimedAction:derive("ISAttachItemHotbar")
    ISDetachItemHotbar = { new = function(_, chr, item) return { chr = chr, item = item } end }
    ISHotbarAttachDefinition = {
        { type = "Back", name = "Back", animset = "back", attachments = { Rifle = "Rifle Back", Knife = "Belt Left" } },
        { type = "AliceSling", name = "AliceSling", animset = "sling", attachments = { Rifle = "AliceSlingRifle" } },
        { type = "AliceSlingAlt", name = "AliceSlingAlt", animset = "sling", attachments = { Rifle = "AliceSlingRifle2" } },
        replacements = {},
    }
    ISInventoryPane = { getActualItems = function(d) return d end }
    ISMouseDrag = {}
    UIManager = { getMoodleUI = function() return nil end, getSpeedControls = function() return nil end }
    getPlayerContextMenu = function() return nil end
    getPlayerScreenLeft = function() return 0 end
    getPlayerScreenTop = function() return 0 end
    getPlayerScreenWidth = function() return 1920 end
    getPlayerScreenHeight = function() return 1080 end
    getText = function(k) return k end
    getTextOrNull = function(k) return k end
    getTimestampMs = function() return 100000 end
    getPlayerData = function() return { playerInventory = { refreshBackpacks = function() end } } end
    getSpecificPlayer = function(num) return _G.__testPlayers and _G.__testPlayers[num] or nil end
    getPlayerHotbar = function(num) return _G.__testHotbars and _G.__testHotbars[num] or nil end
    instanceof = function(o, cls) return type(o) == "table" and o.class == cls end
end

local lastItemId = 0
local function newContainer(name)
    local c = { name = name, list = {} }
    function c:getItems() return javaList(self.list) end
    function c:contains(it)
        for _, x in ipairs(self.list) do if x == it then return true end end
        return false
    end
    function c:containsID(id)
        for _, x in ipairs(self.list) do if x.id == id then return true end end
        return false
    end
    function c:getItemById(id)
        for _, x in ipairs(self.list) do if x.id == id then return x end end
        return nil
    end
    function c:AddItem(it)
        self.list[#self.list + 1] = it
        it.container = self
        record("AddItem", self.name, it.name)
        return it
    end
    function c:Remove(it)
        for i, x in ipairs(self.list) do
            if x == it then
                table.remove(self.list, i)
                it.container = nil
                record("Remove", self.name, it.name)
                return
            end
        end
    end
    return c
end

local function newItem(name, attachmentType)
    lastItemId = lastItemId + 1
    local it = {
        id = lastItemId,
        name = name,
        attachmentType = attachmentType or "Rifle",
        attachedSlot = -1,
        attachedSlotType = nil,
        attachedToModel = nil,
        broken = false,
        class = "HandWeapon",
    }
    function it:getID() return self.id end
    function it:getAttachmentType() return self.attachmentType end
    function it:getAttachedSlot() return self.attachedSlot end
    function it:setAttachedSlot(v) self.attachedSlot = v end
    function it:getAttachedSlotType() return self.attachedSlotType end
    function it:setAttachedSlotType(v) self.attachedSlotType = v end
    function it:getAttachedToModel() return self.attachedToModel end
    function it:setAttachedToModel(v) self.attachedToModel = v end
    function it:getContainer() return self.container end
    function it:isBroken() return self.broken end
    function it:isRequiresEquippedBothHands() return false end
    function it:IsWeapon() return true end
    function it:canBeActivated() return false end
    return it
end

local function newPlayer(num)
    local chr = {
        playerNum = num or 0,
        attached = {},
        primary = nil,
        secondary = nil,
        worn = {},
        modData = {},
        vars = {},
        inv = newContainer("mainInv"),
    }
    function chr:getPlayerNum() return self.playerNum end
    function chr:getInventory() return self.inv end
    function chr:getPrimaryHandItem() return self.primary end
    function chr:setPrimaryHandItem(it) self.primary = it end
    function chr:getSecondaryHandItem() return self.secondary end
    function chr:setSecondaryHandItem(it) self.secondary = it end
    function chr:removeFromHands(it)
        if self.primary == it then self.primary = nil end
        if self.secondary == it then self.secondary = nil end
    end
    function chr:isEquipped(it) return self.primary == it or self.secondary == it end
    function chr:isHandItem(it) return self:isEquipped(it) end
    function chr:getAttachedItem(loc) return self.attached[loc] end
    function chr:setAttachedItem(loc, it)
        self.attached[loc] = it
        record("setAttachedItem", loc, it and it.name or "nil", it == nil and "nil" or (serverOwners[it] == "mainInv" and "valid" or "orphan"))
    end
    function chr:removeAttachedItem(it)
        for loc, x in pairs(self.attached) do
            if x == it then
                self.attached[loc] = nil
                record("removeAttachedItem", loc, it.name)
            end
        end
    end
    function chr:getModData() return self.modData end
    function chr:transmitModData() end
    function chr:SetVariable(k, v) self.vars[k] = v end
    function chr:isTimedActionInstant() return false end
    function chr:getWornItems()
        local w = self.worn
        return {
            size = function() return #w end,
            getItemByIndex = function(_, i) return w[i + 1] end,
        }
    end
    function chr:getVehicle() return nil end
    function chr:isDead() return false end
    function chr:isAttacking() return false end
    return chr
end

local function serverMoveItemOnly(item, toWhere)
    serverOwners[item] = toWhere
end

local function clientReceiveRemove(item, toWhere, targetContainer)
    if item.container then
        for i, x in ipairs(item.container.list) do
            if x == item then table.remove(item.container.list, i); break end
        end
    end
    if toWhere == "ground" then
        item.container = nil
    elseif toWhere == "bag" or toWhere == "mainInv" then
        targetContainer.list[#targetContainer.list + 1] = item
        item.container = targetContainer
    end
end

local function serverMoveItem(item, toWhere, targetContainer)
    serverMoveItemOnly(item, toWhere)
    clientReceiveRemove(item, toWhere, targetContainer)
end

local function loadPatch()
    local source = U.readFile(PATCH)
    if MUTATION then
        local s, e = source:find(MUTATION.from, 1, true)
        assert(s, "突變找不到原文：" .. MUTATION.name)
        source = source:sub(1, s - 1) .. MUTATION.to .. source:sub(e + 1)
    end
    assert(load(source, "@" .. PATCH))()
end

local function setupEnv(opts)
    opts = opts or {}
    handlers, printed, log, currentTick = {}, {}, {}, 0
    serverOwners = {}
    side = opts.side or "client"
    activeMods = opts.mods or { alicesWeaponSling = true, MinidoracatServerPatchFor42 = true }
    filesOverride = opts.files
    getFilenameOfClosure = defaultGetFilenameOfClosure
    AliceWeaponSling, MSP_AliceAttachRepair = nil, nil
    Events = setmetatable({}, {
        __index = function(t, name)
            local ev = newEvent()
            handlers[name] = ev
            rawset(t, name, ev)
            return ev
        end,
    })
    stubVanillaDeps()
    syncItemFields = function(chr, it)
        record("syncItemFields", it and it.name or "nil", serverOwners[it] == "mainInv" and "valid" or "orphan")
    end

    assert(load(VANILLA_HOTBAR_SRC, "@" .. VANILLA_HOTBAR))()
    local chr = newPlayer(0)
    _G.__testPlayers = { [0] = chr }
    local hb = ISHotbar:new(chr)
    _G.__testHotbars = { [0] = hb }

    if opts.upstream ~= false then
        assert(load(UP_SHARED_SRC, "@" .. UP_SHARED))()
        assert(load(UP_CLIENT_SRC, "@" .. UP_CLIENT))()
    end
    if opts.beforePatch then opts.beforePatch() end

    if opts.withPatch then loadPatch() end
    if opts.fireGameStart ~= false then fire("OnGameStart") end
    return chr, hb
end

local function makeAttach(chr, hb, item, slot, slotIndex, slotType)
    local slotDef = {
        type = slotType or "AliceSling",
        name = "AliceSling",
        animset = "sling",
        attachments = { Rifle = slot or "AliceSlingRifle" },
    }
    local act = ISAttachItemHotbar:new(chr, item, slot or "AliceSlingRifle", slotIndex or 2, slotDef)
    act.hotbar = hb
    return act
end

local function luaCodeKeepKey(src, keepKey)
    local out, i, n = {}, 1, #src
    while i <= n do
        local c = src:sub(i, i)
        local eq = src:match("^%[(=*)%[", c == "-" and i + 2 or i)
        if c == "-" and src:sub(i + 1, i + 1) == "-" then
            if eq then
                local _, e = src:find("]" .. eq .. "]", i + 4 + #eq, true)
                i = (e or n) + 1
            else
                i = src:find("\n", i + 2, true) or n + 1
            end
            out[#out + 1] = " "
        elseif c == "[" and eq then
            local cs, ce = src:find("]" .. eq .. "]", i + 2 + #eq, true)
            local body = cs and src:sub(i + 2 + #eq, cs - 1) or ""
            i = (ce or n) + 1
            out[#out + 1] = (body == keepKey) and src:sub(i - (ce and (ce - (i - 1)) or 0), ce or n) or '""'
        elseif c == '"' or c == "'" then
            local j = i + 1
            while j <= n do
                local d = src:sub(j, j)
                if d == "\\" then j = j + 2
                elseif d == c or d == "\n" then break
                else j = j + 1 end
            end
            local body = src:sub(i + 1, j - 1)
            out[#out + 1] = (body == keepKey) and src:sub(i, j) or '""'
            i = j + 1
        else
            local e = src:find("[-[\"']", i + 1) or n + 1
            out[#out + 1] = src:sub(i, e - 1)
            i = e
        end
    end
    return table.concat(out)
end

local function writesAttachPerform(rawSrc)
    local code = U.luaCode(rawSrc)
    return code:find("[^%w_]ISAttachItemHotbar%.perform%s*=[^=]") ~= nil
        or code:find("^ISAttachItemHotbar%.perform%s*=[^=]") ~= nil
        or code:find("[^%w_]function%s+ISAttachItemHotbar[%.:]perform%s*%(") ~= nil
        or code:find("^function%s+ISAttachItemHotbar[%.:]perform%s*%(") ~= nil
end

local function writesSyncItemFields(rawSrc)
    local code = luaCodeKeepKey(rawSrc, "syncItemFields")
    return code:find("[^%w_%.:]syncItemFields%s*=[^=]") ~= nil
        or code:find("^syncItemFields%s*=[^=]") ~= nil
        or code:find("[^%w_%.:]function%s+syncItemFields%s*%(") ~= nil
        or code:find("^function%s+syncItemFields%s*%(") ~= nil
        or code:find("[^%w_%.:]_G%.syncItemFields%s*=[^=]") ~= nil
        or code:find("^_G%.syncItemFields%s*=[^=]") ~= nil
        or code:find("[^%w_%.:]function%s+_G%.syncItemFields%s*%(") ~= nil
        or code:find("^function%s+_G%.syncItemFields%s*%(") ~= nil
        or code:find("[^%w_%.:]_G%s*%[%s*[\"']syncItemFields[\"']%s*%]%s*=[^=]") ~= nil
        or code:find("^_G%s*%[%s*[\"']syncItemFields[\"']%s*%]%s*=[^=]") ~= nil
end

-- ===== 1. 上游前提（失敗＝上游或正式服 MOD 改了，照 upstream.json recheck 重核）=====
local function checkPremises()
    local patchSrc = U.readFile(PATCH)
    local lines = javaLines(UP_SHARED_RAW)
    local computedHash = hashLines(lines)
    local pLines = tonumber(patchSrc:match("local UPSTREAM_LINES%s*=%s*(%d+)"))
    local pHash = tonumber(patchSrc:match("local UPSTREAM_HASH%s*=%s*(%d+)"))
    check(string.format("前提：上游 shared 檔純 ASCII、無 CR，且自算 lines=%d / hash=%d 與補丁常數一致", #lines, computedHash),
        not UP_SHARED_RAW:find("[\128-\255\r]") and pLines == #lines and pHash == computedHash)

    check("前提：上游補掛視窗、相鄰 safeSyncItem/scheduleRepairWindow、防呆特徵文字未改",
        UP_SHARED_SRC:find("local delays = { 1, 2, 5, 10, 15, 30 }", 1, true) ~= nil
        and UP_SHARED_SRC:find("safeSyncItem(character, item)\n    scheduleRepairWindow(action, slot)", 1, true) ~= nil
        and UP_SHARED_SRC:find("if itemInHands(character, data.item) then return end", 1, true) ~= nil
        and UP_SHARED_SRC:find("AliceWeaponSling.repairHotbarItem(hotbar, data.item, data.slotIndex, data.slotType, data.model)", 1, true) ~= nil
        and UP_SHARED_SRC:find("local slotType = action.slotDef and action.slotDef.type or nil\n\n    if not slotType or not slot then return end", 1, true) ~= nil
        and UP_SHARED_SRC:find("if not action or action.aliceWeaponSlingCommitted then return true end", 1, true) ~= nil)

    local sharedCode = U.luaCode(UP_SHARED_SRC)
    check("前提：anchorItemToMainInventory 恰為 1 定義 + 2 呼叫點",
        occurrences(sharedCode, "anchorItemToMainInventory(") == 3)

    local scanDirs = { UPLUA, ROOT .. "common/media/lua/" }
    local radialNames = U.listDirs("names", { RADIAL_ROOT })[RADIAL_ROOT]
    if radialNames then
        local radialVer = U.pickVersion(radialNames)
        scanDirs[#scanDirs + 1] = RADIAL_ROOT .. radialVer .. "/media/lua/"
        scanDirs[#scanDirs + 1] = RADIAL_ROOT .. "common/media/lua/"
    end
    local allLua = U.listDirs("lua", scanDirs)
    local repairCallers, moveFiles = {}, {}
    for dir, list in pairs(allLua) do
        for _, rel in ipairs(list) do
            local code = U.luaCode(U.readFile(dir .. rel))
            local rc = occurrences(code, "repairHotbarItem(")
            if rc > 0 then repairCallers[#repairCallers + 1] = rel .. "=" .. rc end
            if code:find(":AddItem(", 1, true) or code:find(".AddItem(", 1, true)
                or code:find(":Remove(", 1, true) or code:find(":DoRemoveItem(", 1, true)
                or code:find("AddItems(", 1, true) then
                moveFiles[#moveFiles + 1] = rel
            end
        end
    end
    table.sort(repairCallers)
    table.sort(moveFiles)
    check("前提：上游樹 repairHotbarItem 1 個定義 + 3 處呼叫",
        table.concat(repairCallers, ";") == "client/AliceWeaponSling_ISHotbar.lua=1;client/AliceWeaponSling_RadialMenu.lua=1;shared/TimedActions/ISAttachItemHotbar_AliceWeaponSling.lua=1;shared/TimedActions/ISClothingExtraAction_AliceWeaponSling.lua=1")
    check("前提：上游樹本機搬物品只有預期的 3 檔",
        table.concat(moveFiles, ";") == "client/AliceWeaponSling_TextureToggle.lua;shared/AliceWeaponSling_Cleanup.lua;shared/TimedActions/ISAttachItemHotbar_AliceWeaponSling.lua")

    local selfTestOk = not writesAttachPerform("local f = ISAttachItemHotbar.perform")
        and not writesAttachPerform("if ISAttachItemHotbar.perform == f then end")
        and not writesAttachPerform("ISAttachItemHotbar:perform()")
        and not writesAttachPerform("-- ISAttachItemHotbar.perform = f")
        and writesAttachPerform("ISAttachItemHotbar.perform = f")
        and writesAttachPerform("function ISAttachItemHotbar.perform(self) end")
        and writesAttachPerform("function ISAttachItemHotbar:perform() end")
        and not writesSyncItemFields("if syncItemFields then syncItemFields(c, i) end")
        and not writesSyncItemFields("if syncItemFields == f then end")
        and not writesSyncItemFields("local f = _G.syncItemFields")
        and not writesSyncItemFields('local g = _G["syncItemFields"]')
        and not writesSyncItemFields([[local s = '_G["syncItemFields"] = f']])
        and not writesSyncItemFields('-- _G["syncItemFields"] = f')
        and writesSyncItemFields("syncItemFields = f")
        and writesSyncItemFields("function syncItemFields(c, i) end")
        and writesSyncItemFields("_G.syncItemFields = f")
        and writesSyncItemFields('_G["syncItemFields"] = f')
        and writesSyncItemFields("_G['syncItemFields'] = f")
    check("前提：覆寫掃描器自檢（唯讀不算、各寫入型式皆命中）", selfTestOk)

    local prod = U.prodLuaFiles("scripts/ki5trim/prodmods.txt", WS)
    local performWriters, syncWriters = {}, {}
    for rel, info in pairs(prod) do
        if info.id ~= "MinidoracatServerPatchFor42" then
            local raw = U.readFile(info.path)
            if writesAttachPerform(raw) then
                performWriters[#performWriters + 1] = info.id .. ":" .. rel
            end
            if writesSyncItemFields(raw) then
                syncWriters[#syncWriters + 1] = info.id .. ":" .. rel
            end
        end
    end
    table.sort(performWriters)
    table.sort(syncWriters)
    check("前提：正式服啟用 MOD 只有 alicesWeaponSling 寫 ISAttachItemHotbar.perform，無人覆寫全域 syncItemFields",
        table.concat(performWriters, ";") == "alicesWeaponSling:shared/timedactions/isattachitemhotbar_aliceweaponsling.lua"
        and #syncWriters == 0)
end

-- ===== 2. 行為與差分測試 =====
local function suite()
    -- (A) 物品全程在主背包：逐 tick 呼叫序列完全一致，上游 OnTick 監聽數恆為 0
    do
        local function runFull(withPatch)
            local chr, hb = setupEnv({ withPatch = withPatch })
            local gun = newItem("RifleKeep")
            serverMoveItem(gun, "mainInv", chr:getInventory())
            local act = makeAttach(chr, hb, gun)
            resetLog()
            act:perform()
            local maxUpTick = upstreamListenerCount("OnTick")
            for t = 1, 35 do
                currentTick = t
                fire("OnTick")
                local u = upstreamListenerCount("OnTick")
                if u > maxUpTick then maxUpTick = u end
            end
            return logSignature(), listenerCount("OnTick"), maxUpTick, MSP_AliceAttachRepair
        end
        local rawSig, rawRem, rawUp = runFull(false)
        local fixSig, fixRem, fixUp, M = runFull(true)
        check("主背包全程：呼叫序列與上游逐 tick 相同，補丁下上游 OnTick 恆為 0，結束後監聽歸 0",
            rawSig == fixSig and rawRem == 0 and rawUp > 0 and fixRem == 0 and fixUp == 0
            and M.repaired == 6 and M.skipped == 0 and M.refused == 0)
    end

    -- (B) 第 k tick 被移走（k = 0..31；ground 與 bag 兩型）
    do
        local allOk = true
        local bag = newContainer("bag")
        for _, moveType in ipairs({ "ground", "bag" }) do
            for k = 0, 31 do
                local function runMove(withPatch)
                    local chr, hb = setupEnv({ withPatch = withPatch })
                    local gun = newItem("RifleMove")
                    serverMoveItem(gun, "mainInv", chr:getInventory())
                    local act = makeAttach(chr, hb, gun)
                    resetLog()
                    if k == 0 then
                        act:perform()
                        serverMoveItem(gun, moveType, bag)
                    else
                        act:perform()
                    end
                    for t = 1, 35 do
                        currentTick = t
                        fire("OnTick")
                        if t == k then serverMoveItem(gun, moveType, bag) end
                    end
                    return {
                        sig = logSignature(),
                        prefix = prefixSignature(k),
                        adds = countKind("AddItem"),
                        orphanSync = countKind("syncItemFields", function(e) return e[2] == "orphan" end),
                        orphanSet = countKind("setAttachedItem", function(e) return e[3] == "orphan" end),
                        remListeners = listenerCount("OnTick"),
                        upListeners = upstreamListenerCount("OnTick"),
                        skipped = MSP_AliceAttachRepair and MSP_AliceAttachRepair.skipped or 0,
                        repaired = MSP_AliceAttachRepair and MSP_AliceAttachRepair.repaired or 0,
                    }
                end
                local r = runMove(false)
                local f = runMove(true)
                local expRepaired, expSkipped = 0, 0
                for _, d in ipairs(DELAYS) do
                    if d <= k then expRepaired = expRepaired + 1 else expSkipped = expSkipped + 1 end
                end
                local prefixMatch = (r.prefix == f.prefix)
                local zeroBad = (f.adds == 0 and f.orphanSync == 0 and f.orphanSet == 0 and f.remListeners == 0 and f.upListeners == 0)
                local rawHadBug = k > 29 or (r.adds >= 1 and r.orphanSync >= 1 and r.orphanSet >= 1)
                local countsOk = ((k > 29 and f.repaired == 6 and f.skipped == 0) or (k <= 29 and f.skipped >= 1))
                    and f.repaired == expRepaired and f.skipped == expSkipped
                if not (prefixMatch and zeroBad and rawHadBug and countsOk) then
                    allOk = false
                    if not quiet then
                        rawPrint(string.format("    move fail type=%s k=%d prefix=%s zeroBad=%s rawBug=%s counts=%s",
                            moveType, k, tostring(prefixMatch), tostring(zeroBad), tostring(rawHadBug), tostring(countsOk)))
                    end
                    break
                end
            end
            if not allOk then break end
        end
        check("第 0..31 tick 移走（丟地與搬進袋子兩型）：k 之前前綴與原樣相同，補丁 0 AddItem / 0 孤兒封包，結束後監聽歸 0", allOk)
    end

    -- (B2) 真實槽位存在且隊列空時，ISHotbar:update() 在背包保留、移出才清掉、不會被 reloadIcons 黏回
    do
        local chr, hb = setupEnv({ withPatch = true })
        chr.worn[1] = {
            getAttachmentsProvided = function() return javaList({ "AliceSling" }) end,
            getAttachmentReplacement = function() return nil end,
            getTexture = function() return {} end,
        }
        hb:refresh()
        local gun = newItem("RifleOrphan")
        serverMoveItem(gun, "mainInv", chr:getInventory())
        local act = makeAttach(chr, hb, gun)
        act:perform()
        for t = 1, 8 do currentTick = t; fire("OnTick") end
        hb:update()
        local keptWhileInInv = (hb.availableSlot[2] ~= nil and hb.availableSlot[2].slotType == "AliceSling"
            and hb.attachedItems[2] == gun and gun:getAttachedSlot() == 2
            and chr:getAttachedItem("AliceSlingRifle") == gun)
        serverMoveItem(gun, "ground")
        for t = 9, 35 do currentTick = t; fire("OnTick") end
        resetLog()
        hb:update()
        hb:reloadIcons()
        check("真實槽位＋隊列空時 ISHotbar:update() 在背包保留、移走後清掉，不黏回",
            keptWhileInInv and hb.attachedItems[2] == nil and gun:getAttachedSlot() == -1 and chr:getAttachedItem("AliceSlingRifle") == nil)
    end

    -- (C) 視窗內在手上：主／副手切換兩邊等價，且不計入 skipped
    do
        local function runHands(withPatch)
            local chr, hb = setupEnv({ withPatch = withPatch })
            local gun = newItem("RifleHand")
            serverMoveItem(gun, "mainInv", chr:getInventory())
            local act = makeAttach(chr, hb, gun)
            resetLog()
            act:perform()
            for t = 1, 35 do
                currentTick = t
                if t == 2 then chr:setPrimaryHandItem(gun) end
                if t == 6 then chr:setPrimaryHandItem(nil); chr:setSecondaryHandItem(gun) end
                if t == 12 then chr:setSecondaryHandItem(nil) end
                fire("OnTick")
            end
            return logSignature(), MSP_AliceAttachRepair
        end
        local rawSig = runHands(false)
        local fixSig, M = runHands(true)
        -- 6 個時間點 {1, 2, 5, 10, 15, 30}：t=1 在主背包(repaired+1), t=2..10 在手上(2,5,10 略過), t=12 放回主背包, t=15,30 在主背包(repaired+2) → 共 3 次
        check("視窗內在手上（主／副手切換）：兩邊逐 tick 相同，在手上不誤計 skipped",
            rawSig == fixSig and M.skipped == 0 and M.repaired == 3)
    end

    -- (D) 兩把槍視窗重疊、同 tick 到期、丟其中一把（測不丟／丟 A／丟 B）
    do
        local function runTwo(withPatch, dropWhich)
            local chr, hb = setupEnv({ withPatch = withPatch })
            local gunA = newItem("RifleA")
            local gunB = newItem("RifleB")
            serverMoveItem(gunA, "mainInv", chr:getInventory())
            serverMoveItem(gunB, "mainInv", chr:getInventory())
            local actA = makeAttach(chr, hb, gunA, "AliceSlingRifle", 2, "AliceSling")
            local actB = makeAttach(chr, hb, gunB, "AliceSlingRifle2", 3, "AliceSlingAlt")
            resetLog()
            actA:perform()
            actB:perform()
            for t = 1, 35 do
                currentTick = t
                if t == 4 then
                    if dropWhich == "A" then serverMoveItem(gunA, "ground")
                    elseif dropWhich == "B" then serverMoveItem(gunB, "ground") end
                end
                fire("OnTick")
            end
            return logSignature(), countKind("AddItem"), countKind("syncItemFields", function(e) return e[2] == "orphan" end)
        end
        local rawBoth = runTwo(false, nil)
        local fixBoth, add0, syn0 = runTwo(true, nil)
        local _, addA, synA = runTwo(true, "A")
        local _, addB, synB = runTwo(true, "B")
        -- 丟 A 時，B 的所有呼叫應等同「沒丟時只看 B」
        local function filterGun(sig, name)
            local lines = {}
            for line in sig:gmatch("[^\n]+") do
                if line:find(name, 1, true) then lines[#lines + 1] = line end
            end
            return table.concat(lines, "\n")
        end
        local fixA = runTwo(true, "A")
        local fixB = runTwo(true, "B")
        check("兩把槍重疊同 tick 到期（都在主背包）：順序與上游完全相同（倒序）",
            rawBoth == fixBoth and add0 == 0 and syn0 == 0)
        check("兩把槍重疊丟 A 或丟 B：只略過被丟那把、無本機拉回與孤兒同步，另一把順序同上游",
            addA == 0 and synA == 0 and addB == 0 and synB == 0
            and filterGun(fixA, "RifleB") == filterGun(rawBoth, "RifleB")
            and filterGun(fixB, "RifleA") == filterGun(rawBoth, "RifleA"))
    end

    -- (E) 同槽換槍；"null" 分支（含會 sync 的假 removeItem）
    do
        local function runReplace(withPatch)
            local chr, hb = setupEnv({ withPatch = withPatch })
            local gun1 = newItem("RifleOld")
            local gun2 = newItem("RifleNew")
            serverMoveItem(gun1, "mainInv", chr:getInventory())
            serverMoveItem(gun2, "mainInv", chr:getInventory())
            local act1 = makeAttach(chr, hb, gun1, "AliceSlingRifle", 2, "AliceSling")
            act1:perform()
            for t = 1, 3 do currentTick = t; fire("OnTick") end
            resetLog()
            local act2 = makeAttach(chr, hb, gun2, "AliceSlingRifle", 2, "AliceSling")
            act2:perform()
            for t = 4, 40 do currentTick = t; fire("OnTick") end
            return logSignature(), listenerCount("OnTick")
        end
        local rawRep, rRem = runReplace(false)
        local fixRep, fRem = runReplace(true)
        check("同槽換槍：補丁與上游等價且監聽歸 0", rawRep == fixRep and rRem == 0 and fRem == 0)

        -- "null" 分支：假 removeItem 呼叫 syncItemFields(chr, item)，不應誤排補掛
        local chr, hb = setupEnv({ withPatch = true })
        local gun = newItem("RifleNull")
        serverMoveItem(gun, "mainInv", chr:getInventory())
        local realSync = syncItemFields
        hb.removeItem = function(self, it)
            syncItemFields(self.chr, it)
            record("fakeNullRemove", it.name)
        end
        local act = makeAttach(chr, hb, gun, "null", 2, "AliceSling")
        local origSlotDef = act.slotDef
        resetLog()
        act:perform()
        for t = 1, 35 do currentTick = t; fire("OnTick") end
        check('"null" 分支（removeItem 會 sync）：不誤排補掛，slotDef 與全域 syncItemFields 已還原',
            listenerCount("OnTick") == 0 and MSP_AliceAttachRepair.repaired == 0
            and act.slotDef == origSlotDef and syncItemFields == realSync and countKind("fakeNullRemove") == 1)
    end

    -- (F) perform 當下不在主背包（ground 與 bag）：不拉回、不掛、清模型、ISBaseTimedAction.perform 1 次
    do
        local bag = newContainer("bag")
        local okAll = true
        for _, loc in ipairs({ "ground", "bag" }) do
            local chr, hb = setupEnv({ withPatch = true })
            local gun = newItem("RifleAway")
            serverMoveItem(gun, loc, bag)
            chr:setAttachedItem("AliceSlingRifle", gun) -- 模擬 animEvent 已先掛上模型
            local act = makeAttach(chr, hb, gun)
            resetLog()
            act:perform()
            for t = 1, 35 do currentTick = t; fire("OnTick") end
            local okCase = (countKind("AddItem") == 0 and countKind("syncItemFields") == 0
                and countKind("setAttachedItem", function(e) return e[2] ~= "nil" end) == 0
                and countKind("basePerform") == 1
                and chr:getAttachedItem("AliceSlingRifle") == nil
                and act.aliceWeaponSlingCommitted == true
                and MSP_AliceAttachRepair.refused == 1
                and listenerCount("OnTick") == 0)
            if not okCase then okAll = false end
        end
        check("perform 當下不在主背包（ground／bag）：不拉回、不掛、不 sync、清模型、basePerform 1 次、refused=1", okAll)
    end

    -- (G) 上游 perform 丟錯（含模擬 Kahlua 4-return pcall 轉傳堆疊字串）
    do
        local expectedSync
        local chr, hb = setupEnv({
            withPatch = true,
            beforePatch = function()
                expectedSync = function() error("sync boom") end
                syncItemFields = expectedSync
            end,
        })
        local gun = newItem("RifleErr")
        serverMoveItem(gun, "mainInv", chr:getInventory())
        local act = makeAttach(chr, hb, gun)
        local errSlotDef = act.slotDef
        -- 注意上游 safeSyncItem 用 pcall 包住 syncItemFields，要從 ISBaseTimedAction.perform 丟錯才真正丟出 perform 外
        ISBaseTimedAction.perform = function() error("base boom") end
        local ok = pcall(function() act:perform() end)
        check("上游 perform 丟錯：錯誤照丟、slotDef 與 syncItemFields 還原、不排補掛",
            not ok and act.slotDef == errSlotDef and syncItemFields == expectedSync
            and listenerCount("OnTick") == 0 and MSP_AliceAttachRepair.repaired == 0)

        -- 模擬 Kahlua 4-return pcall + error(err, trace)（act 必須為未 committed 的新實例）
        local actK = makeAttach(chr, hb, gun)
        local savedPcall, savedError = pcall, error
        local capturedErr, capturedTrace
        pcall = function(fn, ...)
            local r = { savedPcall(fn, ...) }
            if not r[1] then return false, r[2], "KAHLUA_STACK_TRACE", r[2] end
            return table.unpack(r)
        end
        error = function(msg, lvl)
            capturedErr, capturedTrace = msg, lvl
            savedError(msg)
        end
        local okK = savedPcall(function() actK:perform() end)
        pcall, error = savedPcall, savedError
        check("Kahlua error(err, trace or 0) 堆疊字串照實轉傳",
            not okK and capturedTrace == "KAHLUA_STACK_TRACE" and tostring(capturedErr):find("base boom", 1, true) ~= nil)
    end

    -- (H) 巢狀 perform 與外部殘留 hook（active 旗標保護）
    do
        local chr, hb
        local outerAct, innerAct, gunOuter, gunInner
        local baseSync
        local leakedHook
        chr, hb = setupEnv({
            withPatch = true,
            beforePatch = function()
                local realSync = syncItemFields
                baseSync = function(c, it)
                    realSync(c, it)
                    if it == gunOuter and innerAct then
                        innerAct:perform()
                        -- 抓下外層 hook 參考，稍後驗證 perform 結束後殘留 hook 不再改動 outerAct.slotDef
                        leakedHook = syncItemFields
                    end
                end
                syncItemFields = baseSync
            end,
        })
        gunOuter = newItem("RifleOuter")
        gunInner = newItem("RifleInner")
        serverMoveItem(gunOuter, "mainInv", chr:getInventory())
        serverMoveItem(gunInner, "mainInv", chr:getInventory())
        outerAct = makeAttach(chr, hb, gunOuter, "AliceSlingRifle", 2, "AliceSling")
        innerAct = makeAttach(chr, hb, gunInner, "AliceSlingRifle2", 3, "AliceSlingAlt")
        local origOuterSlotDef = outerAct.slotDef
        outerAct:perform()
        local syncAfter = syncItemFields
        -- 即使外部拿著殘留 hook 再次呼叫，不應再改動 outerAct.slotDef
        if leakedHook then leakedHook(chr, gunOuter) end
        for t = 1, 35 do currentTick = t; fire("OnTick") end
        check("巢狀 perform 與 active 旗標：全域還原、slotDef 還原、殘留呼叫不影響舊 action、兩把皆補掛 6 次",
            syncAfter == baseSync and outerAct.slotDef == origOuterSlotDef and MSP_AliceAttachRepair.repaired == 12
            and listenerCount("OnTick") == 0)

        -- perform 期間由回呼把全域 syncItemFields 換成第三方函式：回來後不被補丁蓋回 prev
        local thirdPartySync, leakedHook2
        chr, hb = setupEnv({
            withPatch = true,
            beforePatch = function()
                local realSync = syncItemFields
                thirdPartySync = function(c, it) return realSync(c, it) end
                syncItemFields = function(c, it)
                    leakedHook2 = syncItemFields
                    syncItemFields = thirdPartySync
                    return realSync(c, it)
                end
            end,
        })
        local gun3 = newItem("RifleThirdParty")
        serverMoveItem(gun3, "mainInv", chr:getInventory())
        local act3 = makeAttach(chr, hb, gun3)
        local origSlotDef3 = act3.slotDef
        act3:perform()
        local syncAfterThird = syncItemFields
        local slotDefBeforeLeak = act3.slotDef
        if leakedHook2 then leakedHook2(chr, gun3) end
        local slotDefAfterLeak = act3.slotDef
        for t = 1, 35 do currentTick = t; fire("OnTick") end
        check("perform 期間全域 syncItemFields 被第三方替換：不被補丁蓋回 prev、舊 hook 不再改動 action",
            syncAfterThird == thirdPartySync and slotDefBeforeLeak == origSlotDef3
            and slotDefAfterLeak == origSlotDef3 and MSP_AliceAttachRepair.repaired == 6
            and listenerCount("OnTick") == 0)
    end

    -- (I) enabled = false 負對照：主背包與第 8 tick 移走都與上游逐呼叫相同
    do
        local function runDisabled(withPatch)
            local chr, hb = setupEnv({ withPatch = withPatch })
            if withPatch then MSP_AliceAttachRepair.enabled = false end
            local gun = newItem("RifleDisabled")
            serverMoveItem(gun, "mainInv", chr:getInventory())
            local act = makeAttach(chr, hb, gun)
            resetLog()
            act:perform()
            for t = 1, 35 do
                currentTick = t
                if t == 8 then serverMoveItem(gun, "ground") end
                fire("OnTick")
            end
            return logSignature()
        end
        check("enabled = false：與上游原樣逐呼叫相同", runDisabled(false) == runDisabled(true))
    end

    -- (J) 安裝條件全集
    do
        -- SP（isClient() == false）
        setupEnv({ side = "sp", withPatch = true })
        check("安裝條件 SP：零行為，全域表 nil，不印 log，perform 原樣",
            MSP_AliceAttachRepair == nil and #printed == 0 and getFilenameOfClosure(ISAttachItemHotbar.perform) == UP_SHARED)

        -- 伺服器（isServer() == true）
        setupEnv({ side = "server", withPatch = true })
        check("安裝條件 伺服器：零行為，全域表 nil，不印 log，perform 原樣",
            MSP_AliceAttachRepair == nil and #printed == 0 and getFilenameOfClosure(ISAttachItemHotbar.perform) == UP_SHARED)

        -- 上游缺席
        setupEnv({ upstream = false, mods = { MinidoracatServerPatchFor42 = true }, withPatch = true })
        check("安裝條件 上游缺席：零行為，全域表 nil，不印 log",
            MSP_AliceAttachRepair == nil and #printed == 0)

        -- \alicesWeaponSling
        setupEnv({ mods = { ["\\alicesWeaponSling"] = true, MinidoracatServerPatchFor42 = true }, withPatch = true })
        check("安裝條件 \\alicesWeaponSling：照常安裝",
            MSP_AliceAttachRepair ~= nil and MSP_AliceAttachRepair.installed == true and #printed == 0)

        -- nattachments 與 \nattachments
        for _, nid in ipairs({ "nattachments", "\\nattachments" }) do
            setupEnv({ mods = { alicesWeaponSling = true, [nid] = true, MinidoracatServerPatchFor42 = true }, withPatch = true })
            check("安裝條件 " .. nid .. "：靜默退場，全域表 nil，不印 log",
                MSP_AliceAttachRepair == nil and #printed == 0)
        end

        -- 雜湊不符三型（改內容／reader nil／reader 拋錯）
        for _, fcase in ipairs({
            { "內容不同", { ["media/lua/shared/TimedActions/ISAttachItemHotbar_AliceWeaponSling.lua"] = "-- changed\n" } },
            { "reader nil", { ["media/lua/shared/TimedActions/ISAttachItemHotbar_AliceWeaponSling.lua"] = false } },
            { "reader 拋錯", { ["media/lua/shared/TimedActions/ISAttachItemHotbar_AliceWeaponSling.lua"] = error } },
        }) do
            setupEnv({ files = fcase[2], withPatch = true })
            check("安裝條件 雜湊核對（" .. fcase[1] .. "）：印 NOT installed、不換 perform",
                MSP_AliceAttachRepair ~= nil and MSP_AliceAttachRepair.installed == false
                and printedMatching("attach repair fix NOT installed") == 1
                and getFilenameOfClosure(ISAttachItemHotbar.perform) == UP_SHARED)
        end

        -- perform 不是上游檔／缺 repairHotbarItem／缺 syncItemFields／缺 ISTimedActionQueue.queues
        for _, scase in ipairs({
            { "perform 非上游檔", function() ISAttachItemHotbar.perform = function() end end },
            { "缺 repairHotbarItem", function() AliceWeaponSling.repairHotbarItem = nil end },
            { "缺 syncItemFields", function() syncItemFields = nil end },
            { "缺 ISTimedActionQueue.queues", function() ISTimedActionQueue.queues = nil end },
        }) do
            local beforePerform
            setupEnv({
                beforePatch = function()
                    scase[2]()
                    beforePerform = ISAttachItemHotbar.perform
                end,
                withPatch = true,
            })
            check("安裝條件 形狀不符（" .. scase[1] .. "）：印 NOT installed、不換 perform",
                MSP_AliceAttachRepair ~= nil and MSP_AliceAttachRepair.installed == false
                and printedMatching("attach repair fix NOT installed") == 1
                and ISAttachItemHotbar.perform == beforePerform)
        end

        -- perform 來自其他 MOD 的同名相對路徑閉包
        local otherPerform = assert(load("return function() end",
            "@X:/mods/OtherMod/42/media/lua/shared/TimedActions/ISAttachItemHotbar_AliceWeaponSling.lua"))()
        setupEnv({
            beforePatch = function() ISAttachItemHotbar.perform = otherPerform end,
            withPatch = true,
        })
        check("安裝條件 形狀不符（其他 MOD 同名路徑閉包）：印 NOT installed、不換 perform",
            MSP_AliceAttachRepair ~= nil and MSP_AliceAttachRepair.installed == false
            and printedMatching("attach repair fix NOT installed") == 1
            and ISAttachItemHotbar.perform == otherPerform)

        -- Windows 反斜線、大小寫不同的 Alice 真檔
        local winPerform = assert(load("return function() end",
            "@D:\\SteamLibrary\\Mods\\AlicesWeaponSling\\42\\Media\\Lua\\Shared\\TimedActions\\ISAttachItemHotbar_AliceWeaponSling.lua"))()
        setupEnv({
            beforePatch = function() ISAttachItemHotbar.perform = winPerform end,
            withPatch = true,
        })
        check("安裝條件 Windows 反斜線與大小寫混合之 Alice 路徑：照常安裝",
            MSP_AliceAttachRepair ~= nil and MSP_AliceAttachRepair.installed == true
            and #printed == 0 and ISAttachItemHotbar.perform ~= winPerform)

        -- getFilenameOfClosure 對 Java 函式拋錯（模擬 Kahlua 參數轉換錯誤）
        local javaFn = function() end
        local okJava = pcall(setupEnv, {
            beforePatch = function()
                ISAttachItemHotbar.perform = javaFn
                getFilenameOfClosure = function(fn)
                    if fn == javaFn then error("cannot convert JavaFunction to LuaClosure") end
                    return defaultGetFilenameOfClosure(fn)
                end
            end,
            withPatch = true,
        })
        getFilenameOfClosure = defaultGetFilenameOfClosure
        check("安裝條件 getFilenameOfClosure 對 Java 函式拋錯：印 NOT installed、不丟錯、不換 perform",
            okJava and MSP_AliceAttachRepair ~= nil and MSP_AliceAttachRepair.installed == false
            and printedMatching("attach repair fix NOT installed") == 1
            and ISAttachItemHotbar.perform == javaFn)

        -- 重複載入（OnGameStart 前與後）
        local chr, hb = setupEnv({ withPatch = true })
        local wrappedBefore = ISAttachItemHotbar.perform
        loadPatch()
        fire("OnGameStart")
        check("安裝條件 重複載入：不重包、不重印 log",
            ISAttachItemHotbar.perform == wrappedBefore and #printed == 0 and MSP_AliceAttachRepair.installed == true)
        local _ = chr, hb
    end

    -- (K) 隊列空檔：伺服器已移出、客戶端尚未收到移除封包，期間玩家隊列有該物品的動作
    do
        local function runGap(withPatch)
            local chr, hb = setupEnv({ withPatch = withPatch })
            local gun = newItem("RifleGap")
            serverMoveItem(gun, "mainInv", chr:getInventory())
            local act = makeAttach(chr, hb, gun)
            resetLog()
            act:perform()
            for t = 1, 35 do
                currentTick = t
                if t == 3 then
                    serverMoveItemOnly(gun, "ground")
                    ISTimedActionQueue.queues[chr] = { queue = { { item = gun } } }
                end
                if t == 12 then
                    clientReceiveRemove(gun, "ground")
                    ISTimedActionQueue.queues[chr] = { queue = {} }
                end
                fire("OnTick")
            end
            return {
                adds = countKind("AddItem"),
                orphanSync = countKind("syncItemFields", function(e) return e[2] == "orphan" end),
                orphanSet = countKind("setAttachedItem", function(e) return e[3] == "orphan" end),
                gapOrphanSync = countKind("syncItemFields", function(e) return e.tick >= 3 and e.tick <= 11 and e[2] == "orphan" end),
                gapOrphanSet = countKind("setAttachedItem", function(e) return e.tick >= 3 and e.tick <= 11 and e[3] == "orphan" end),
                remListeners = listenerCount("OnTick"),
                upListeners = upstreamListenerCount("OnTick"),
                repaired = MSP_AliceAttachRepair and MSP_AliceAttachRepair.repaired or 0,
                skipped = MSP_AliceAttachRepair and MSP_AliceAttachRepair.skipped or 0,
            }
        end
        local raw = runGap(false)
        local fix = runGap(true)
        check("隊列空檔（伺服器已移出、客戶端未移除期間隊列有該物）：0 孤兒封包、0 AddItem、repaired=2 skipped=4、上游重現缺陷",
            fix.adds == 0 and fix.orphanSync == 0 and fix.orphanSet == 0
            and fix.repaired == 2 and fix.skipped == 4
            and fix.remListeners == 0 and fix.upListeners == 0
            and raw.gapOrphanSet == 2 and raw.gapOrphanSync == 2
            and raw.orphanSet >= 4 and raw.orphanSync >= 4 and raw.adds >= 1)

        local function runOtherQueue(withPatch)
            local chr, hb = setupEnv({ withPatch = withPatch })
            local gun = newItem("RifleKeepQueue")
            local other = newItem("OtherItem")
            serverMoveItem(gun, "mainInv", chr:getInventory())
            ISTimedActionQueue.queues[chr] = { queue = { { item = other }, {} } }
            local act = makeAttach(chr, hb, gun)
            resetLog()
            act:perform()
            for t = 1, 35 do
                currentTick = t
                fire("OnTick")
            end
            return {
                sig = logSignature(),
                adds = countKind("AddItem"),
                orphanSync = countKind("syncItemFields", function(e) return e[2] == "orphan" end),
                orphanSet = countKind("setAttachedItem", function(e) return e[3] == "orphan" end),
                remListeners = listenerCount("OnTick"),
                repaired = MSP_AliceAttachRepair and MSP_AliceAttachRepair.repaired or 0,
                skipped = MSP_AliceAttachRepair and MSP_AliceAttachRepair.skipped or 0,
            }
        end
        local rawOther = runOtherQueue(false)
        local fixOther = runOtherQueue(true)
        check("隊列只有別件物品的動作：照常補掛 6 次、skipped=0、逐 tick 與上游等價",
            rawOther.sig == fixOther.sig
            and fixOther.adds == 0 and fixOther.orphanSync == 0 and fixOther.orphanSet == 0
            and fixOther.repaired == 6 and fixOther.skipped == 0 and fixOther.remListeners == 0)
    end
end

rawPrint("== Alice's Weapon Sling hotbar 補掛修復（上游 " .. VERSION .. "）")
checkPremises()
suite()

if arg and arg[1] == "--mutants" then
    local mutants = {
        { "拿掉容器判斷", "item:getContainer() == inv and not queuedFor", "not queuedFor" },
        { "拿掉隊列判斷", "and not queuedFor(chr, item) then", " then" },
        { "容器不符時改成本機 AddItem", "M.skipped = M.skipped + 1",
            "local oldC = item:getContainer(); if oldC then oldC:Remove(item) end; inv:AddItem(item); AliceWeaponSling.repairHotbarItem(d.hotbar, item, d.slotIndex, d.slotType, d.model)" },
        { "鉤子不設 slotDef = nil", "self.slotDef = nil", "" },
        { "不還原 slotDef", "self.slotDef = slotDef", "" },
        { "不還原全域 syncItemFields", "if syncItemFields == hook then syncItemFields = prev end", "" },
        { "無條件蓋回全域 syncItemFields", "if syncItemFields == hook then syncItemFields = prev end", "syncItemFields = prev" },
        { "DELAYS 少一筆", "local DELAYS = { 1, 2, 5, 10, 15, 30 }", "local DELAYS = { 1, 2, 5, 10, 15 }" },
        { "DELAYS 改值", "local DELAYS = { 1, 2, 5, 10, 15, 30 }", "local DELAYS = { 1, 2, 6, 10, 15, 30 }" },
        { "改成正序遍歷", "for i = #pending, 1, -1 do", "for i = 1, #pending do" },
        { "拿掉在手上判斷", "if chr:getPrimaryHandItem() ~= item and chr:getSecondaryHandItem() ~= item then", "if true then" },
        { "拿掉事後判別", "and item:getAttachedSlot() == self.slotIndex", "" },
        { "拿掉 perform 前守衛", "if not inv or item:getContainer() ~= inv then", "if false and (not inv or item:getContainer() ~= inv) then" },
        { "perform 前守衛不清模型", "chr:removeAttachedItem(item)", "" },
        { "enabled 失效", "if not M.enabled or", "if" },
        { "非 MP 客戶端也裝", "if not isClient() or MSP_AliceAttachRepair then return end", "if isServer() or MSP_AliceAttachRepair then return end" },
        { "雜湊不符照裝", "or not upstreamMatches()", "" },
        { "上游丟錯被吞", "if not ok then error(err, trace or 0) end", "" },
        { "nattachments 啟用照裝", 'if mods:contains("\\\\nattachments") or mods:contains("nattachments") then return end', "" },
        { "perform 不是上游檔照裝", "string.sub(src, -#SOURCE_SUFFIX) ~= SOURCE_SUFFIX", 'not src:find("isattachitemhotbar_aliceweaponsling", 1, true)' },
        { "getFilenameOfClosure 拿掉 pcall", "local ok, src = pcall(getFilenameOfClosure, fn)", "local ok, src = true, getFilenameOfClosure(fn)" },
        { "缺 repairHotbarItem 照裝", 'or type(AliceWeaponSling.repairHotbarItem) ~= "function"', "" },
        { "缺 ISTimedActionQueue.queues 照裝", 'or type(ISTimedActionQueue) ~= "table" or type(ISTimedActionQueue.queues) ~= "table"', "" },
        { "佇列空時不移除 OnTick", "Events.OnTick.Remove(onTick)\n        ticking = false", "" },
    }
    rawPrint("== 突變")
    local survived = 0
    local queueKilledK = false
    for _, m in ipairs(mutants) do
        MUTATION = { name = m[1], from = m[2], to = m[3] }
        local beforeFail, beforePass = fail, pass
        failedNames = {}
        quiet = true
        local ok, err = pcall(suite)
        quiet = false
        local missing = not ok and tostring(err):find("突變找不到原文", 1, true) ~= nil
        local killed = not missing and (not ok or fail > beforeFail)
        if m[1] == "拿掉隊列判斷" then
            for _, fnName in ipairs(failedNames) do
                if fnName:find("隊列空檔", 1, true) then queueKilledK = true end
            end
        end
        fail, pass = beforeFail, beforePass
        if not killed then survived = survived + 1 end
        rawPrint((killed and "  KILLED    " or "  SURVIVED  ") .. m[1] .. (ok and "" or "（" .. tostring(err):sub(1, 80) .. "）"))
    end
    MUTATION = nil
    check("拿掉隊列判斷時 (K) 隊列空檔必 FAIL", queueKilledK)
    check("所有突變都被抓到", survived == 0)
end

rawPrint(string.format("結果：%d PASS，%d FAIL", pass, fail))
os.exit(fail == 0 and 0 or 1)
