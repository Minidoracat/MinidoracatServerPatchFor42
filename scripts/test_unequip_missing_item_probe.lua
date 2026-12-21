-- 離線測試：MSP_UnequipMissingItemProbe（脫下請求在伺服器找不到物品時記 log，不改行為）。
--   lua scripts/test_unequip_missing_item_probe.lua             原版 vs 裝上探針
--   lua scripts/test_unequip_missing_item_probe.lua --mutants   另對補丁植入錯誤，確認抓得到
-- 載入遊戲目錄未修改的 shared/ISBaseObject.lua、TimedActions/ISBaseTimedAction.lua、ISWearClothing.lua、ISUnequipAction.lua，
-- 照伺服器接受請求的順序先 new、再沿類別找 serverStart 呼叫（NetTimedAction.start），和沒裝探針建出的動作比對。
-- Mirage 摘要另載入本機 Steam 訂閱、未修改的
-- shared/MirageWardrobeNetwork.lua，跑它的伺服器 Update 指令寫存檔，再讓探針讀；前提另檢查連帽部位名單與 mod id。
-- 假伺服器只提供 new 與記錄會碰到的引擎函式。
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/MirageWardrobe42/MSP_UnequipMissingItemProbe.lua"
local VANILLA = (os.getenv("PZ_GAME_LUA_DIR") or "D:/SteamLibrary/steamapps/common/ProjectZomboid/media/lua") .. "/shared/"
local WS = os.getenv("PZ_WORKSHOP_DIR") or "D:/SteamLibrary/steamapps/workshop/content/108600"
local UP = WS .. "/3770186452/mods/MirageWardrobe/42.0/"

local function readFile(path)
    local fh = io.open(path, "rb")
    if not fh then error("讀不到 " .. path) end
    local text = fh:read("a")
    fh:close()
    return text
end
local PATCH_SRC = readFile(PATCH)
local VANILLA_FILES = { "ISBaseObject.lua", "TimedActions/ISBaseTimedAction.lua", "TimedActions/ISWearClothing.lua",
    "TimedActions/ISUnequipAction.lua" }
local VANILLA_SRC = {}
for _, f in ipairs(VANILLA_FILES) do VANILLA_SRC[f] = readFile(VANILLA .. f) end
local UP_NET = readFile(UP .. "media/lua/shared/MirageWardrobeNetwork.lua")
local UP_CORE = readFile(UP .. "media/lua/client/MirageWardrobeCore.lua")
local UP_INFO = readFile(UP .. "mod.info")

local pass, fail = 0, 0
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then print((cond and "  PASS  " or "  FAIL  ") .. name) end
end

local MUTATION
local function patched(src)
    if not MUTATION then return src end
    local s, e = src:find(MUTATION.from, 1, true)
    if not s then error("突變片段不在補丁原始碼中：" .. MUTATION.name) end
    return src:sub(1, s - 1) .. MUTATION.to .. src:sub(e + 1)
end

local LIBS = { "pairs", "ipairs", "type", "tostring", "tonumber", "pcall", "error", "select", "table",
    "string", "math", "setmetatable", "getmetatable", "rawget", "rawset", "rawequal", "assert" }

local LOC = {}
local function loc(id)
    LOC[id] = LOC[id] or setmetatable({ id = id }, { __tostring = function(t) return t.id end })
    return LOC[id]
end

-- 假物品：getClothingItem 回 nil，原版 ISWearClothing.isStopOnWalk 一律 false
local nextId = 1000
local function newItem(fullType, container)
    nextId = nextId + 1
    return { fullType = fullType, id = nextId, container = container,
        getFullType = function(self) return self.fullType end, getID = function(self) return self.id end,
        getContainer = function(self) return self.container end, getClothingItem = function() return nil end }
end

-- 假玩家：worn 的元素是 { item, location }，WornItems.get(i) 回 WornItem（getItem／getLocation／isBandageOrWound）
local function newPlayer(name)
    nextId = nextId + 1
    local p = { isPlayer = true, name = name, oid = nextId, usernameCalls = 0, inv = { inventory = name }, worn = {} }
    local list = {}
    function list:size() return #p.worn end
    function list:get(i)
        local en = p.worn[i + 1]
        if p.wornBroken then error("worn list broken") end
        return { getItem = function() return en.item end, getLocation = function() return en.location end,
            isBandageOrWound = function()
                return tostring(en.location) == "base:bandage" or tostring(en.location) == "base:wound"
            end }
    end
    function list:getLocation(item)
        if p.locationBroken then error("worn location broken") end
        for _, en in ipairs(p.worn) do if en.item == item then return en.location end end
    end
    function p:getUsername() self.usernameCalls = self.usernameCalls + 1; return self.name end
    function p:getID() return self.oid end
    function p:getInventory() return self.inv end
    function p:getWornItems() return list end
    function p:getPrimaryHandItem() return self.primary end
    function p:getSecondaryHandItem() return self.secondary end
    function p:isAsleep() return self.asleep == true end
    function p:isTimedActionInstant() return false end
    function p:getPlayerNum() return 0 end
    function p:wear(fullType, location, container)
        local it = newItem(fullType, container == nil and self.inv or container or nil)
        self.worn[#self.worn + 1] = { item = it, location = loc(location) }
        return it
    end
    return p
end

-- opts: server（預設 true）、client（多人客戶端：isClient 真、isServer 假）、mirage（預設 true）、
--       modId（getActivatedMods 裡的 id，預設 MirageWardrobe42）、moddata（ModData 內容）、noUnequip、loads（補丁載入次數，預設 1）、
--       ownStart（載入前 ISUnequipAction 自己的 serverStart）、baseStart（載入後才加的 ISBaseTimedAction.serverStart）
local function newWorld(opts)
    opts = opts or {}
    local W = { printed = {}, now = 0, moddata = opts.moddata, moddataCalls = {} }
    local env = {}
    for _, k in ipairs(LIBS) do env[k] = _G[k] end
    env._G = env
    env.print = function(s) W.printed[#W.printed + 1] = tostring(s) end
    env.require = function() end
    env.isServer = function() return opts.server ~= false and not opts.client end
    env.isClient = function() return opts.client == true end
    env.getActivatedMods = function()
        return { contains = function(_, id) return opts.mirage ~= false and id == (opts.modId or "MirageWardrobe42") end }
    end
    env.instanceof = function(o, cls) return cls == "IsoPlayer" and type(o) == "table" and o.isPlayer == true end
    env.getTimestampMs = function() return W.now end
    env.getPlayerHotbar = function() return nil end
    env.ModData = {
        get = function(k) W.moddataCalls[#W.moddataCalls + 1] = "get"; return W.moddata and W.moddata[k] end,
        getOrCreate = function(k)
            W.moddataCalls[#W.moddataCalls + 1] = "getOrCreate"
            W.moddata = W.moddata or {}
            W.moddata[k] = W.moddata[k] or {}
            return W.moddata[k]
        end,
    }
    env.ItemBodyLocation = setmetatable({}, { __index = function(t, k)
        local v = loc("base:" .. k:lower()); rawset(t, k, v); return v
    end })
    if opts.mirage ~= false then env.MirageWardrobeCore = { APPEARANCE_MODDATA_KEY = "MirageWardrobeTransmogData" } end
    for _, f in ipairs(VANILLA_FILES) do assert(load(VANILLA_SRC[f], "@" .. f, "t", env))() end
    if opts.noUnequip then env.ISUnequipAction = nil end
    if opts.ownStart then env.ISUnequipAction.serverStart = opts.ownStart end
    if opts.baseBefore then env.ISBaseTimedAction.serverStart = opts.baseBefore end
    W.original = env.ISUnequipAction and env.ISUnequipAction.new
    for _ = 1, opts.loads or 1 do assert(load(patched(PATCH_SRC), "@MSP_UnequipMissingItemProbe.lua", "t", env))() end
    if opts.baseStart then env.ISBaseTimedAction.serverStart = opts.baseStart end
    W.env = env
    -- 引擎接受請求後：rawget("serverStart") 沿 metatable 找（KahluaTableImpl.java:100），有就呼叫
    function W.start(o)
        local fn = o.serverStart
        if fn then fn(o) end
        return o
    end
    function W.new(character, item, maxTimeInit, reason)
        return W.start(env.ISUnequipAction.new(env.ISUnequipAction, character, item, maxTimeInit, reason))
    end
    function W.orig(character, item, maxTimeInit, reason)
        return W.original(env.ISUnequipAction, character, item, maxTimeInit, reason)
    end
    return W
end

local function count(W, text)
    local n = 0
    for _, line in ipairs(W.printed) do if line:find(text, 1, true) then n = n + 1 end end
    return n
end
local function last(W, text)
    for i = #W.printed, 1, -1 do if W.printed[i]:find(text, 1, true) then return W.printed[i] end end
    return ""
end
local function has(line, text) return line:find(text, 1, true) ~= nil end

local function sameAction(a, b)
    if getmetatable(a) ~= getmetatable(b) then return false end
    for k, v in pairs(a) do if b[k] ~= v then return false end end
    for k, v in pairs(b) do if a[k] ~= v then return false end end
    return true
end

local MISSING = "unequip item missing:"

-- 未修改的上游 Network 檔另開一個環境載入，存檔寫進 W.moddata（探針那邊的 ModData.get 讀同一份）
local function upstreamCore(W)
    if W.upstream then return W.upstream end
    local env = setmetatable({}, { __index = _G })
    env.isServer = function() return true end
    env.isClient = function() return false end
    env.print = function() end
    env.sendServerCommand = function(_, _, command, args) if command == "Snapshot" then W.snapshot = args end end
    env.ModData = {
        getOrCreate = function(k) W.moddata = W.moddata or {}; W.moddata[k] = W.moddata[k] or {}; return W.moddata[k] end,
        add = function(k, v) W.moddata = W.moddata or {}; W.moddata[k] = v end,
    }
    env.Events = setmetatable({}, { __index = function(t, k)
        local e = { Add = function() end }; rawset(t, k, e); return e
    end })
    assert(load(UP_NET, "@MirageWardrobeNetwork.lua", "t", env))()
    env.MirageWardrobeCore.onWardrobeGlobalDataInit()
    W.upstream = env.MirageWardrobeCore
    return W.upstream
end
local function upstreamUpdate(W, name, args)
    local core = upstreamCore(W)
    local sender = { getUsername = function() return name end, getModData = function(self) self.md = self.md or {}; return self.md end }
    core.onClientCommand(core.NETWORK_MODULE, "Update", sender, args)
end
-- 上游 Request 送給這位玩家的 Snapshot 裡、某位玩家整理過的狀態（copyState 非嚴格，Network :1258／:1264）
local function upstreamSnapshot(W, name)
    local core = upstreamCore(W)
    W.snapshot = nil
    local sender = { getUsername = function() return name end, getModData = function(self) self.md = self.md or {}; return self.md end }
    core.onClientCommand(core.NETWORK_MODULE, "Request", sender, {})
    return W.snapshot and W.snapshot.players and W.snapshot.players[name]
end
local function summary(s)
    local function n(t) local c = 0; for _ in pairs(t or {}) do c = c + 1 end; return c end
    local t, slot, hidden, override = n(s.transmogTable), n(s.slotTransmogTable), n(s.hiddenItemsTable), n(s.originalClothingOverrides)
    if not s.cleanAppearance and not s.hideOriginalClothing and t + slot + hidden + override == 0 then return "idle" end
    return string.format("active(clean=%d hide=%d transmog=%d slot=%d hidden=%d override=%d)",
        s.cleanAppearance and 1 or 0, s.hideOriginalClothing and 1 or 0, t, slot, hidden, override)
end

local function suite()
    -- 前提：原版與上游仍是補丁假設的形狀
    do
        local lines = {}
        for line in (VANILLA_SRC["TimedActions/ISUnequipAction.lua"] .. "\n"):gmatch("(.-)\r?\n") do lines[#lines + 1] = line end
        check("前提 原版 ISUnequipAction.lua:118／:124 是 self.item:isTwoHandWeapon()（主手、副手分支）",
            has(lines[118] or "", "self.item:isTwoHandWeapon()") and has(lines[117] or "", "getPrimaryHandItem()") and
            has(lines[124] or "", "self.item:isTwoHandWeapon()") and has(lines[123] or "", "getSecondaryHandItem()"))
        check("前提 上游 ModData 鍵與 mod id",
            has(UP_NET, 'APPEARANCE_MODDATA_KEY or "MirageWardrobeTransmogData"') and has(UP_INFO, "id=MirageWardrobe42"))
        check("前提 上游每位玩家存一筆狀態，開橋相關的六個欄位仍在",
            has(UP_NET, "globalData[playerKey] = nextState") and has(UP_NET, "transmogTable = transmogTable,") and
            has(UP_NET, "slotTransmogTable = slotTransmogTable,") and has(UP_NET, "hiddenItemsTable = hiddenItemsTable,") and
            has(UP_NET, "originalClothingOverrides = originalClothingOverrides,") and
            has(UP_NET, "cleanAppearance = state.cleanAppearance == true,") and
            has(UP_NET, "hideOriginalClothing = state.hideOriginalClothing == true,"))
        check("前提 原版 ISUnequipAction、ISBaseTimedAction 沒有 serverStart",
            not has(VANILLA_SRC["TimedActions/ISUnequipAction.lua"], "serverStart") and
            not has(VANILLA_SRC["TimedActions/ISBaseTimedAction.lua"], "serverStart"))
        local track = UP_CORE:match("MirageWardrobeCore%.shouldTrackAppearance = function %(player, state%)(.-)\r?\nend\r?\n") or ""
        local _, returns = track:gsub("then return true end", "")
        check("前提 上游開橋函式仍是 8 個條件（伺服器看得到的 6 個＋只有客戶端知道的 2 個）",
            returns == 8 and has(track, "if MirageWardrobeCore.isCleanAppearanceEnabled(player) then return true end") and
            has(track, "if hasUnresolvedFixedTextureWornItem(player) then return true end") and
            has(track, "if hasRenderCompatibilityItem(player) then return true end"))
        local hoods = UP_CORE:match("local HOODIE_RENDER_SLOT_REPLACEMENTS = {(.-)\n}") or ""
        local _, hoodCount = hoods:gsub("%] = ", "")
        check("前提 上游連帽部位名單只有 3 個", hoodCount == 3)
        check("前提 上游讀舊格式（沒有 transmogTable）時把整張表當物品對照",
            has(UP_NET, "if not strict and transmogSource == nil then transmogSource = state end"))
        check("前提 上游開橋條件仍看這六個欄位",
            has(UP_CORE, "if getStateHideOriginalClothing(player, state) then return true end") and
            has(UP_CORE, "if not isMapEmpty(getStateTransmogTable(player, state)) then return true end") and
            has(UP_CORE, "if not isMapEmpty(getStateSlotTransmogTable(player, state)) then return true end") and
            has(UP_CORE, "if not isMapEmpty(getStateHiddenItemsTable(player, state)) then return true end") and
            has(UP_CORE, "if not isMapEmpty(getStateOriginalClothingOverrides(player, state)) then return true end"))
        check("前提 上游連帽部位名單仍是這三個",
            has(UP_CORE, '["base:jackethat_bulky"] = "base:jacket_bulky"') and
            has(UP_CORE, '["base:sweaterhat"] = "base:sweater"') and has(UP_CORE, '["base:jackethat"] = "base:jacket_down"'))
    end

    -- I：伺服器＋Mirage：類別上多一個 serverStart、new 不動、印一次 installed；原本的 serverStart 照跑
    do
        local W = newWorld()
        local probe = W.env.MSP_UnequipMissingItemProbe
        check("I 伺服器裝上：ISUnequipAction 有自己的 serverStart、new 是原版、installed 一次",
            probe and rawget(W.env.ISUnequipAction, "serverStart") == probe.serverStart and probe.previous == nil and
            W.env.ISUnequipAction.new == W.original and count(W, "unequip probe installed") == 1)

        local ownCalls = 0
        local O = newWorld({ ownStart = function(self) ownCalls = ownCalls + 1; self.ownRan = true end })
        local a = O.new(newPlayer("olga"), nil, 50)
        check("I 載入前就有的 ISUnequipAction.serverStart 照跑一次", ownCalls == 1 and a.ownRan == true and
            O.env.MSP_UnequipMissingItemProbe.previous ~= nil and count(O, MISSING) == 1)

        local B = newWorld({ baseStart = function(self) self.baseRan = (self.baseRan or 0) + 1 end })
        local p = newPlayer("bert")
        local b = B.new(p, p:wear("Base.Tshirt", "base:tshirt"), 50)
        check("I 載入後別人才加的 ISBaseTimedAction.serverStart 也照跑一次", b.baseRan == 1)
        local aCalls, bCalls = 0, 0
        local P = newWorld({ baseBefore = function() aCalls = aCalls + 1 end, baseStart = function() bCalls = bCalls + 1 end })
        P.new(newPlayer("pia"), nil, 50)
        check("I 載入前父類別就有、之後被換掉：跑換上的那支、不跑舊的，previous 是 nil",
            aCalls == 0 and bCalls == 1 and P.env.MSP_UnequipMissingItemProbe.previous == nil and count(P, MISSING) == 1)
        local X = newWorld({ baseStart = function() error("base broken") end })
        check("I 原本的 serverStart 丟錯照樣丟、不記", pcall(X.new, newPlayer("xena"), nil, 50) == false and count(X, MISSING) == 0)
    end

    -- G：不是伺服器、沒有 Mirage：不裝、不印、不留全域
    do
        local C = newWorld({ server = false })
        check("G 單機：沒有 serverStart、零 log", rawget(C.env.ISUnequipAction, "serverStart") == nil and #C.printed == 0 and
            C.env.MSP_UnequipMissingItemProbe == nil)
        local M = newWorld({ client = true })
        check("G 多人客戶端：沒有 serverStart、零 log", rawget(M.env.ISUnequipAction, "serverStart") == nil and #M.printed == 0 and
            M.env.MSP_UnequipMissingItemProbe == nil)
        local B = newWorld({ modId = "\\MirageWardrobe42" })
        check("G 啟用清單帶反斜線的 id 也裝", rawget(B.env.ISUnequipAction, "serverStart") ~= nil and
            count(B, "unequip probe installed") == 1)
        local A = newWorld({ mirage = false })
        check("G 上游缺席：沒有 serverStart、零 log", rawget(A.env.ISUnequipAction, "serverStart") == nil and #A.printed == 0 and
            A.env.MSP_UnequipMissingItemProbe == nil)
        local N = newWorld({ noUnequip = true })
        check("G ISUnequipAction 不在：印 NOT installed、不丟錯", count(N, "unequip probe NOT installed") == 1 and #N.printed == 1)
    end

    -- E：與原版建出的動作完全相同（item 是 nil 與不是 nil）
    do
        local W = newWorld()
        local p = newPlayer("alice")
        local shirt = p:wear("Base.Tshirt", "base:tshirt")
        check("E item 存在：欄位與 metatable 與原版相同", sameAction(W.new(p, shirt, 50), W.orig(p, shirt, 50)))
        check("E item 是 nil：欄位與 metatable 與原版相同", sameAction(W.new(p, nil, 50, "drop"), W.orig(p, nil, 50, "drop")))
        local npc = { isTimedActionInstant = function() return false end }
        local before = #W.printed
        check("E 非玩家角色：照原版建動作、不記", sameAction(W.new(npc, nil, 20), W.orig(npc, nil, 20)) and #W.printed == before)
    end

    -- L：log 內容
    do
        local W = newWorld({ moddata = { MirageWardrobeTransmogData = {
            alice = { cleanAppearance = true, transmogTable = { ["Base.A"] = "Base.B", ["Base.C"] = "Base.D" }, slotTransmogTable = {} },
            ivy = { cleanAppearance = false, hideOriginalClothing = false, transmogTable = {} } } } })
        local alice = newPlayer("alice")
        local bag = { inventory = "bag" }
        alice:wear("Base.HoodieUP_WhiteTINT", "base:jackethat_bulky")
        alice:wear("Base.Shirt_Lumberjack", "base:shirt", bag)
        alice:wear("Base.Bandage", "base:bandage", false)
        alice:wear("Base.Tshirt_DefaultTEXTURE", "base:tshirt")
        W.new(alice, nil, 50)
        local l1 = last(W, MISSING)
        check("L 主手空 → outcome=:118，玩家、時間長度、原因",
            has(l1, "player=alice n=1 maxTime=50 reason=nil outcome=:118 primary=none secondary=none"))
        check("L 第一行列完整穿戴清單、! 標不在主背包、繃帶只計數、連帽、Mirage 有資料",
            has(l1, "worn=4 notInMainInventory=1 bandageOrWound=1 hood=base:jackethat_bulky") and
            has(l1, "base:jackethat_bulky=Base.HoodieUP_WhiteTINT#") and has(l1, "base:tshirt=Base.Tshirt_DefaultTEXTURE#") and
            l1:match("base:shirt=Base%.Shirt_Lumberjack#%d+!") ~= nil and not has(l1, "Base.Bandage") and
            has(l1, "mirage=active(clean=1 hide=0 transmog=2 slot=0 hidden=0 override=0)") and has(l1, "asleep=false"))
        local hammer = newItem("Base.Hammer", alice.inv)
        alice.primary = hammer
        alice.asleep = true
        W.new(alice, nil, 20, "drop")
        local l2 = last(W, MISSING)
        check("L 主手有、副手空 → :124；後續行只列不在主背包的",
            has(l2, "n=2 maxTime=20 reason=drop outcome=:124 primary=Base.Hammer#" .. hammer.id .. " secondary=none asleep=true") and
            l2:match("list=%[base:shirt=Base%.Shirt_Lumberjack#%d+!%]") ~= nil)
        alice.secondary = newItem("Base.Torch", alice.inv)
        W.new(alice, nil, 1, "place")
        check("L 雙手都有 → done-noop", has(last(W, MISSING), "reason=place outcome=done-noop"))
        local bob = newPlayer("bob")
        W.new(bob, nil, 50)
        check("L 沒有這位玩家的 Mirage 資料 → mirage=no、hood=none", has(last(W, MISSING), "player=bob") and
            has(last(W, MISSING), "mirage=no") and has(last(W, MISSING), "hood=none"))
        W.new(newPlayer("ivy"), nil, 50)
        check("L Mirage 狀態沒有任何開橋設定 → mirage=idle", has(last(W, MISSING), "player=ivy") and
            has(last(W, MISSING), "mirage=idle "))
        local E = newWorld()
        E.new(newPlayer("carol"), nil, 50)
        local onlyGet = #E.moddataCalls > 0
        for _, c in ipairs(W.moddataCalls) do onlyGet = onlyGet and c == "get" end
        for _, c in ipairs(E.moddataCalls) do onlyGet = onlyGet and c == "get" end
        check("L 沒有 ModData → mirage=none，只用 ModData.get、不建表",
            has(last(E, MISSING), "mirage=none") and onlyGet and E.moddata == nil)
    end

    -- U：Mirage 摘要對上游自己寫的存檔（六個開橋設定各自單獨開、全關、舊格式）
    do
        local W = newWorld()
        local core = upstreamCore(W)
        local cases = {
            { "u1", "cleanAppearance", { cleanAppearance = true }, "active(clean=1 hide=0 transmog=0 slot=0 hidden=0 override=0)" },
            { "u2", "hideOriginalClothing", { hideOriginalClothing = true }, "active(clean=0 hide=1 transmog=0 slot=0 hidden=0 override=0)" },
            { "u3", "transmogTable", { transmogTable = { ["Base.Tshirt_DefaultTEXTURE"] = "Base.Tshirt_Rock" } },
              "active(clean=0 hide=0 transmog=1 slot=0 hidden=0 override=0)" },
            { "u4", "slotTransmogTable", { slotTransmogTable = { ["base:tshirt"] = "Base.Tshirt_Rock" } },
              "active(clean=0 hide=0 transmog=0 slot=1 hidden=0 override=0)" },
            { "u5", "hiddenItemsTable", { hiddenItemsTable = { ["Base.Hat_Beret"] = true } },
              "active(clean=0 hide=0 transmog=0 slot=0 hidden=1 override=0)" },
            { "u6", "originalClothingOverrides", { originalClothingOverrides = { ["base:hat"] = core.ORIGINAL_CLOTHING_HIDDEN } },
              "active(clean=0 hide=0 transmog=0 slot=0 hidden=0 override=1)" },
            { "u7", "全關", {}, "idle" },
        }
        for _, c in ipairs(cases) do
            upstreamUpdate(W, c[1], c[3])
            W.new(newPlayer(c[1]), nil, 50)
            local l = last(W, MISSING)
            check("U 上游 Update 只開 " .. c[2] .. " → mirage=" .. c[4],
                has(l, "player=" .. c[1] .. " ") and has(l, "mirage=" .. c[4] .. " "))
        end
        -- 舊版留下、沒整理過的存檔：探針摘要要等於上游 Request 送給客戶端的那份（copyState 非嚴格）
        local store = W.moddata[core.APPEARANCE_MODDATA_KEY]
        local many, wide = {}, {}
        for i = 1, 300 do many["Base.K" .. i] = "Base.V" .. i end
        for i = 1, 200 do wide["base:s" .. i] = "Base.V" .. i end
        local raw = {
            { "u8", "舊格式兩筆", { ["Base.Tshirt_DefaultTEXTURE"] = "Base.Tshirt_Rock", ["Base.Hat_Beret"] = "Base.Hat_Fedora" },
              "active(clean=0 hide=0 transmog=2 slot=0 hidden=0 override=0)" },
            { "u9", "舊格式混空字串、控制字元、數字", { ["Base.Tshirt"] = "", ["Base.C\n"] = "Base.D", ["Base.N"] = 5,
              ["Base.A"] = "Base.B", cleanAppearance = false }, "active(clean=0 hide=0 transmog=1 slot=0 hidden=0 override=0)" },
            { "u10", "舊格式 300 筆", many, "active(clean=0 hide=0 transmog=256 slot=0 hidden=0 override=0)" },
            { "u11", "對照有空字串、部位 200 筆", { transmogTable = { ["Base.A"] = "", ["Base.B"] = "Base.C" }, slotTransmogTable = wide },
              "active(clean=0 hide=0 transmog=1 slot=128 hidden=0 override=0)" },
            { "u12", "舊格式只有超長值", { ["Base.L"] = string.rep("x", 300) }, "idle" },
        }
        for _, c in ipairs(raw) do
            store[c[1]] = c[3]
            local s = upstreamSnapshot(W, c[1])
            W.new(newPlayer(c[1]), nil, 50)
            local l = last(W, MISSING)
            check("U " .. c[2] .. "：上游 Snapshot 讀成 " .. c[4] .. "，探針一樣",
                s ~= nil and summary(s) == c[4] and has(l, "player=" .. c[1] .. " ") and has(l, "mirage=" .. c[4] .. " "))
        end
    end

    -- S：客戶端送來的值與名字不原樣印
    do
        local W = newWorld()
        local p = newPlayer("bad\nname")
        W.new(p, nil, 50, "evil\n[MinidoracatServerPatchFor42] fake")
        local l = last(W, MISSING)
        check("S reason 只印分類、名字去掉控制字元",
            has(l, "player=bad?name") and has(l, "reason=other") and not has(l, "\n") and not has(l, "fake"))
        W.new(p, nil, 0 / 0)
        W.new(p, nil, 1e300)
        W.new(p, nil, 50.7)
        check("S NaN、超大值 → out-of-range，小數取整", has(W.printed[#W.printed - 2], "maxTime=out-of-range") and
            has(W.printed[#W.printed - 1], "maxTime=out-of-range") and has(W.printed[#W.printed], "maxTime=50 "))
        local odd = W.orig(p, nil, 50)
        odd.maxTimeInit = "x"
        W.start(odd)
        check("S 動作表上的時間長度不是數字 → out-of-range、不停用", has(last(W, MISSING), "maxTime=out-of-range") and
            count(W, "logging disabled") == 0)
    end

    -- T：節流
    do
        local W = newWorld()
        local p = newPlayer("dave")
        p:wear("Base.Tshirt", "base:tshirt")
        for _ = 1, 12 do W.new(p, nil, 50) end
        local probe = W.env.MSP_UnequipMissingItemProbe
        check("T 同一人 10 分鐘內最多 8 行；第一行之後不列主背包裡的",
            count(W, MISSING) == 8 and probe.stats.suppressed == 4 and probe.stats.missing == 12 and
            has(last(W, MISSING), "list=[]"))
        W.now = 599999
        W.new(p, nil, 50)
        check("T 未滿 10 分鐘仍壓住", count(W, MISSING) == 8)
        W.now = 600000
        for _ = 1, 9 do W.new(p, nil, 50) end
        local first = W.printed[#W.printed - 7]
        check("T 滿 10 分鐘再印 8 行，第一行重列完整清單，n 累計", count(W, MISSING) == 16 and has(first, "n=14") and
            has(first, "base:tshirt=Base.Tshirt#"))
        W.now = -5
        W.new(p, nil, 50)
        check("T 系統時鐘倒退：重開視窗", count(W, MISSING) == 17)

        local A = newWorld()
        local joe = newPlayer("joe")
        local shirt = joe:wear("Base.Tshirt", "base:tshirt")
        for _ = 1, 10 do A.new(joe, nil, 50); A.new(joe, shirt, 50) end
        local listed = 0
        for _, line in ipairs(A.printed) do if has(line, "base:tshirt=Base.Tshirt#") and has(line, MISSING) then listed = listed + 1 end end
        check("T 缺件與找到交替：兩種行每人各 8 行、完整清單只列一次",
            count(A, MISSING) == 8 and count(A, "found again") == 8 and listed == 1)
        A.now = 600000
        A.new(joe, nil, 50)
        check("T 交替之後滿 10 分鐘：新視窗再列完整清單",
            count(A, MISSING) == 9 and has(last(A, MISSING), "base:tshirt=Base.Tshirt#"))

        local K = newWorld()
        local kim = newPlayer("kim")
        for _ = 1, 9 do K.new(kim, nil, 50) end
        local back = newPlayer("kim")
        K.new(back, newItem("Base.Hat_Beret", back.inv), 50)
        check("T 連按失敗用完缺件額度後重登成功：found 行照印",
            count(K, MISSING) == 8 and has(last(K, "found again"), "afterMissing=9 sameCharacter=false"))

        local G = newWorld()
        for i = 1, 9 do
            local q = newPlayer("p" .. i)
            for _ = 1, 8 do G.new(q, nil, 50) end
        end
        check("T 全服每次開服最多 60 行，額滿說明只印一次",
            count(G, MISSING) == 60 and count(G, "reached 60 lines") == 1)
        local before = #G.printed
        G.new(newPlayer("p9"), newItem("Base.Hat", nil), 50)
        check("T 額滿後不再補 found again", #G.printed == before)

        local H = newWorld()
        for i = 1, 8 do
            local q = newPlayer("h" .. i)
            for _ = 1, (i < 8 and 8 or 4) do H.new(q, nil, 50) end
        end
        H.new(newPlayer("h10"), nil, 50)
        local bystander = newPlayer("h9")
        H.new(bystander, newItem("Base.Hat", bystander.inv), 50)
        check("T 印完第 60 行就丟掉玩家狀態、之後的缺件也不再建：其他人正常脫下不再進記錄",
            count(H, MISSING) == 60 and bystander.usernameCalls == 0)
    end

    -- R：之後第一次找得到物品的脫下補一行
    do
        local W = newWorld()
        local p = newPlayer("erin")
        local hoodie = p:wear("Base.HoodieUP_WhiteTINT", "base:jackethat_bulky")
        for _ = 1, 3 do W.new(p, nil, 50) end
        W.new(newPlayer("frank"), hoodie, 50)
        check("R 別人有 nil 紀錄時，沒有紀錄的玩家不印", #W.printed == 4)
        W.now = 1500
        W.new(p, hoodie, 50)
        check("R 補一行：次數、同一個角色、間隔、物品、部位", count(W, "found again") == 1 and
            has(last(W, "found again"), "player=erin afterMissing=3 sameCharacter=true afterMs=1500 item=Base.HoodieUP_WhiteTINT#" ..
                hoodie.id .. " location=base:jackethat_bulky"))
        W.new(p, hoodie, 50)
        check("R 只補一次", count(W, "found again") == 1 and #W.printed == 5)
        W.new(newPlayer("lee"), nil, 50)
        W.new(p, hoodie, 50)
        check("R 別人還有缺件時，已補過的玩家不再補", count(W, "found again") == 1 and #W.printed == 6)
        local hat = newItem("Base.Hat_Beret", p.inv)
        W.new(p, nil, 50)
        W.new(p, hat, 50)
        check("R 不在穿戴清單的物品 location=none", has(last(W, "found again"), "afterMissing=1") and
            has(last(W, "found again"), "location=none"))
        W.new(p, nil, 50)
        local relogged = newPlayer("erin")
        W.new(relogged, newItem("Base.Hat_Beret", relogged.inv), 50)
        check("R 重登（同名、新的角色物件）→ sameCharacter=false", has(last(W, "found again"), "sameCharacter=false"))
    end

    -- F：記錄出錯不影響動作
    do
        local W = newWorld()
        local p = newPlayer("gina")
        p:wear("Base.Tshirt", "base:tshirt")
        p.wornBroken = true
        local ok, a = pcall(W.new, p, nil, 50)
        local okB, b = pcall(W.new, p, nil, 50)
        check("F 記錄丟錯：照原版回傳動作", ok and okB and sameAction(a, W.orig(p, nil, 50)) and sameAction(b, a))
        p.wornBroken = false
        W.new(p, nil, 50)
        check("F 記錄錯誤只說明一次、之後停用", count(W, "unequip probe log failed; logging disabled") == 1 and
            count(W, MISSING) == 0)

        local P = newWorld()
        local q = newPlayer("kim")
        P.env.print = function() error("print broken") end
        local okP, c = pcall(P.new, q, nil, 50)
        check("F print 本身壞掉：說明也在保護內，照原版回傳動作", okP and sameAction(c, P.orig(q, nil, 50)))

        local Q = newWorld()
        local r = newPlayer("rita")
        local shirt = r:wear("Base.Tshirt", "base:tshirt")
        Q.new(r, nil, 50)
        r.locationBroken = true
        local okQ, d = pcall(Q.new, r, shirt, 50)
        check("F 補 found 行時出錯：照原版回傳動作、停用", okQ and sameAction(d, Q.orig(r, shirt, 50)) and
            count(Q, "logging disabled") == 1)

        local L = newWorld()
        local s = newPlayer("sam")
        local long = string.rep("x", 120)
        s.getWornItems = function() error(long) end
        L.new(s, nil, 50)
        check("F 停用說明保留較長的錯誤訊息", has(last(L, "logging disabled"), long))
    end

    -- D：同一環境重複載入不疊
    do
        local W = newWorld({ loads = 2 })
        local probe = W.env.MSP_UnequipMissingItemProbe
        W.new(newPlayer("hank"), nil, 50)
        check("D 重複載入：只裝一層、installed 一次、一次 nil 只一行",
            probe.previous == nil and count(W, "unequip probe installed") == 1 and count(W, MISSING) == 1)
    end
end

suite()
local baseFail = fail
print(string.format("\n%d passed, %d failed", pass, fail))

if arg and arg[1] == "--mutants" then
    local MUTANTS = {
        { name = "拿掉 isServer 閘門", from = "if not isServer() then return end\n", to = "" },
        { name = "拿掉上游閘門", from = [[if not (mods:contains("MirageWardrobe42") or mods:contains("\\MirageWardrobe42")) then return end
]], to = "" },
        { name = "不跑原本的 serverStart", from = "    if base then base(self) end\n", to = "" },
        { name = "吞掉原本 serverStart 的錯誤", from = "if base then base(self) end", to = "if base then pcall(base, self) end" },
        { name = "只在載入時查父類別", from = "local base = own or ISBaseTimedAction.serverStart", to = "local base = own" },
        { name = "記錄不包 pcall", from = "guarded(onMissing, self.character, self.maxTimeInit, self.reason)",
          to = "onMissing(self.character, self.maxTimeInit, self.reason)" },
        { name = "找到不包 pcall", from = "guarded(onFound, self.character, self.item, nil)", to = "onFound(self.character, self.item)" },
        { name = "時間長度不查型別", from = [[type(value) ~= "number" or ]], to = "" },
        { name = "停用說明截短", from = "text:sub(1, 300)", to = "text:sub(1, 64)" },
        { name = "用 getOrCreate 讀 ModData", from = "ModData.get(core.APPEARANCE_MODDATA_KEY", to = "ModData.getOrCreate(core.APPEARANCE_MODDATA_KEY" },
        { name = "reason 原樣印", from = "reasonText(reason), outcome", to = "tostring(reason), outcome" },
        { name = "時間長度原樣印", from = "timeText(maxTimeInit), reasonText", to = "tostring(maxTimeInit), reasonText" },
        { name = "名字不清控制字元", from = [[local text = tostring(value):gsub("%c", "?")]], to = "local text = tostring(value)" },
        { name = "拿掉每人上限", from = "if state[field] >= PLAYER_LINES or capReached() then", to = "if capReached() then" },
        { name = "拿掉全服上限", from = "if stats.printed < SESSION_LINES then return false end", to = "do return false end" },
        { name = "預測結果對調", from = [[primary == nil and ":118" or secondary == nil and ":124"]],
          to = [[secondary == nil and ":118" or primary == nil and ":124"]] },
        { name = "找到後不清這段缺件", from = "    state.streak = 0\n", to = "" },
        { name = "沒有 nil 紀錄也補行", from = "if not state or state.streak == 0 then return end", to = "if not state then return end" },
        { name = "找到行不算每人額度", from = "    if not allow(state, now, \"foundLines\") then return end\n    local location", to = "    local location" },
        { name = "找到行用缺件額度", from = [[allow(state, now, "foundLines")]], to = [[allow(state, now, "lines")]] },
        { name = "不比角色物件", from = "tostring(state.characterId == character:getID())", to = "tostring(true)" },
        { name = "印完第 60 行不丟玩家狀態", from = "    if stats.printed >= SESSION_LINES then players, pending = {}, 0 end", to = "" },
        { name = "舊格式當成沒有對照", from = "stringPairs(s.transmogTable == nil and s or s.transmogTable,", to = "stringPairs(s.transmogTable," },
        { name = "不照上游跳過不安全的字串", from = "if safeText(k, maxBytes) and safeText(v, maxBytes) then n = n + 1 end", to = "n = n + 1" },
        { name = "不照上游的掃描上限", from = "        if scanned > limit then break end\n", to = "" },
        { name = "不照上游的長度上限", from = " and #v <= maxBytes", to = "" },
        { name = "部位對照不照上游算", from = "local slot = stringPairs(s.slotTransmogTable, core.MAX_STATE_SLOT_TRANSMOG_ENTRIES or 128, maxBytes)",
          to = "local slot = size(s.slotTransmogTable)" },
        { name = "自有欄位改用一般索引", from = "local own\nfor k, v in pairs(ISUnequipAction) do\n    if k == \"serverStart\" then own = v end\nend",
          to = "local own = ISUnequipAction.serverStart" },
        { name = "額滿後缺件照建玩家狀態", from = "    if capReached() then\n        stats.suppressed = stats.suppressed + 1\n        return\n    end\n", to = "" },
        { name = "Mirage 不分 idle", from = "    if not cleanOn and not hide and t + slot + hidden + override == 0 then return \"idle\" end\n", to = "" },
        { name = "記錄出錯後不停用", from = "        stats.disabled = true\n", to = "" },
        { name = "停用後仍記錄", from = "    if stats.disabled then return end\n", to = "" },
        { name = "說明不包 pcall", from = "pcall(notice, err)", to = "notice(err)" },
        { name = "拿掉重複載入守衛", from = "if previous and ISUnequipAction.serverStart == previous.serverStart then return end\n", to = "" },
        { name = "每行都列完整清單", from = "local full = not state.listed", to = "local full = true" },
        { name = "新視窗不重列完整清單", from = "state.windowStart, state.lines, state.foundLines, state.listed = now, 0, 0, false",
          to = "state.windowStart, state.lines, state.foundLines = now, 0, 0" },
        { name = "時鐘倒退不重開視窗", from = " or now < state.windowStart", to = "" },
        { name = "繃帶算進不在主背包", from = "if entry:isBandageOrWound() then", to = "if false then" },
        { name = "非玩家也記", from = "local function onMissing(character, maxTimeInit, reason)\n    if not instanceof(character, \"IsoPlayer\") then return end",
          to = "local function onMissing(character, maxTimeInit, reason)" },
    }
    local caught, broken = 0, 0
    quiet = true
    for _, m in ipairs(MUTANTS) do
        MUTATION = m
        -- 植入不到或植入後編譯不過，不算抓到：整支測試失敗
        local okApply, src = pcall(patched, PATCH_SRC)
        if not okApply or not load(src, "@mutant", "t", {}) then
            broken = broken + 1
            print("  BROKEN  mutant: " .. m.name .. "（突變片段不在補丁裡或編譯失敗）")
        else
            pass, fail = 0, 0
            local ok, err = pcall(suite)
            local hit = not ok or fail > 0
            if hit then caught = caught + 1 end
            print(string.format("  %s  mutant: %s%s", hit and "CAUGHT" or "MISSED", m.name,
                ok and "" or ("（suite 例外：" .. tostring(err) .. "）")))
        end
    end
    MUTATION = nil
    print(string.format("mutants caught %d/%d, broken %d", caught, #MUTANTS, broken))
    if caught < #MUTANTS then os.exit(1) end
end
if baseFail > 0 then os.exit(1) end
