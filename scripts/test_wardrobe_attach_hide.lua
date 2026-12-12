-- 離線測試：MSP_WardrobeAttachHide（Mirage Wardrobe 隱藏或幻化背包後，背包掛點的掛件不畫、with Bag 武器改回原位）。
--   lua scripts/test_wardrobe_attach_hide.lua             上游原樣 vs 補丁
--   lua scripts/test_wardrobe_attach_hide.lua --mutants   另對補丁植入錯誤，確認抓得到
-- 載入本機 Steam 訂閱裡未修改的 Mirage Wardrobe（shared/MirageWardrobeNetwork.lua → client/MirageWardrobeCore.lua），
-- 開橋、收橋、預覽都跑上游原樣（beginAppearanceRenderBridge、endAppearanceRenderBridges、runWithDetachedAppearanceSnapshot、
-- setAppearancePreviewCharacter）。只把上游兩處「做快照」的呼叫換成測試的工廠（要真引擎物件、不在改動範圍）：
-- 工廠照玩家當下的實體穿著與掛件、加上測試指定的外觀（類型 → 畫的類型；false＝隱藏）做快照，掛件是同類型的複製品。
-- 掛點定義讀原版 ISHotbarAttachDefinition.lua 與 MinidoracatBags 真檔（MDB_Attach.lua，MDB_AttachClient.lua 加定義那段），
-- 背包屬性讀原版腳本（container.txt、clothing.txt）與 MDB_Attach.lua 載入時 DoParam 的值。
-- 比較：開著橋時（ModelManager.update 讀的）清單上每個位置畫不畫模型、是哪個類型；收橋後實體清單是否逐筆還原。
local FILE = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/client/Patches/MirageWardrobe42/MSP_WardrobeAttachHide.lua"
local WS = os.getenv("PZ_WORKSHOP_DIR") or "D:/SteamLibrary/steamapps/workshop/content/108600"
local GAME = os.getenv("PZ_GAME_DIR") or "D:/SteamLibrary/steamapps/common/ProjectZomboid"
local MDB_DIR = (os.getenv("MDB_DIR") or "D:/github/MinidoracatBagsFor42") ..
    "/MOD/MinidoracatBagsFor42/Contents/mods/MinidoracatBagsFor42/42/media/lua/"
local UP_DIR = WS .. "/3770186452/mods/MirageWardrobe/42.0/media/lua/"
local UP_NET, UP_CORE = UP_DIR .. "shared/MirageWardrobeNetwork.lua", UP_DIR .. "client/MirageWardrobeCore.lua"
local HOTBAR = GAME .. "/media/lua/client/Hotbar/ISHotbarAttachDefinition.lua"

local function readFile(path)
    local fh = io.open(path, "rb")
    if not fh then error("讀不到 " .. path .. "（需要本機訂閱 Workshop 3770186452、遊戲本體與 MinidoracatBagsFor42 repo）") end
    local text = fh:read("a")
    fh:close()
    return text
end
local UP_NET_SRC, UP_CORE_SRC, PATCH_SRC = readFile(UP_NET), readFile(UP_CORE), readFile(FILE)
local HOTBAR_SRC = readFile(HOTBAR)
local MDB_SRC, MDB_CLIENT_SRC = readFile(MDB_DIR .. "shared/MDB_Attach.lua"), readFile(MDB_DIR .. "client/MDB_AttachClient.lua")
local CONTAINER_TXT = readFile(GAME .. "/media/scripts/generated/items/container.txt")
local CLOTHING_TXT = readFile(GAME .. "/media/scripts/generated/items/clothing.txt")

-- MDB_AttachClient.lua 把每個家族的掛點加進快捷列定義的那段（只取這段執行，其餘要真引擎）
local MDB_DEFS_SRC
do
    local s = MDB_CLIENT_SRC:find("    for _, f in ipairs(MDB.ATTACH_FAMILIES) do\n        for _, slot in ipairs(f.slots) do\n            local attachments = {}", 1, true)
    local tail = 'animset = "back", attachments = attachments })\n        end\n    end\n'
    local e = s and select(2, MDB_CLIENT_SRC:find(tail, s, true))
    assert(s and e, "MDB_AttachClient.lua 加快捷列定義那段變了：照新寫法改本測試")
    MDB_DEFS_SRC = MDB_CLIENT_SRC:sub(s, e)
end

-- 上游兩處做快照的呼叫換成測試工廠（找特徵文字，不寫死行號）
local function swapSnapshots(src)
    local n1, n2
    src, n1 = src:gsub("local snapshot, snapshotError =%s*createDetachedAppearanceSnapshot%(%s*player, desiredClean == true, state%)",
        "local snapshot, snapshotError = MirageWardrobeCore.MSPTEST_snapshot(player)")
    src, n2 = src:gsub("candidate, snapshotError = createDetachedAppearanceSnapshot%(%s*player, desiredClean, nil%)",
        "candidate, snapshotError = MirageWardrobeCore.MSPTEST_snapshot(player)")
    assert(n1 == 1 and n2 == 1, "上游做快照的呼叫變了：照新寫法改本測試")
    return src
end
local UP_CORE_TEST = swapSnapshots(UP_CORE_SRC)

-- 原版腳本的物品區塊 → 屬性
local function scriptItem(text, name)
    local s = text:find("\n%s*item " .. name .. "%s*\n%s*{")
    assert(s, "原版腳本找不到 item " .. name)
    local e = text:find("\n%s*}", s + 1)
    local out = {}
    for line in text:sub(s, e):gmatch("[^\n]+") do
        local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-),?%s*\r?$")
        if k then out[k] = v end
    end
    return out
end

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

local LIBS = { "pairs", "ipairs", "type", "tostring", "tonumber", "pcall", "error", "select", "next", "table",
    "string", "math", "setmetatable", "getmetatable", "rawget", "rawset", "rawequal", "assert" }
local function mock(name)
    return setmetatable({}, {
        __index = function(t, k) local v = mock(name .. "." .. tostring(k)); rawset(t, k, v); return v end,
        __call = function() return mock(name .. "()") end,
    })
end

local function arrayList(t)
    if not t then return nil end
    return { size = function() return #t end, get = function(_, i) return t[i + 1] end }
end

-- 物品目錄：fullType → { container, provided, replacement, loc, model }
local CATALOG = {}
local function fromScript(fullType, text)
    local p = scriptItem(text, fullType:match("%.(.+)$"))
    local provided
    if p.AttachmentsProvided then
        provided = {}
        for s in p.AttachmentsProvided:gmatch("[^;]+") do provided[#provided + 1] = s end
    end
    local model = p.StaticModel
    if p.Tags and p.Tags:find("useworldstaticmodel", 1, true) then model = p.WorldStaticModel end
    CATALOG[fullType] = { container = p.ItemType == "base:container", provided = provided,
        replacement = p.AttachmentReplacement, loc = p.BodyLocation, model = model }
end
fromScript("Base.Bag_ALICEpack", CONTAINER_TXT)
fromScript("Base.Bag_ALICEpack_Army", CONTAINER_TXT)
fromScript("Base.Bag_Schoolbag", CONTAINER_TXT)
fromScript("Base.Bag_DuffelBag", CONTAINER_TXT)
fromScript("Base.Belt2", CLOTHING_TXT)
fromScript("Base.RopeBelt", CLOTHING_TXT)
fromScript("Base.Bag_ALICE_BeltSus", CONTAINER_TXT)
assert(CATALOG["Base.Bag_ALICE_BeltSus"].container and not CATALOG["Base.RopeBelt"].container and
    CATALOG["Base.RopeBelt"].provided[1] == "SmallBeltLeft", "原版 ALICE 腰帶吊帶／麻繩腰帶的腳本屬性變了")
assert(CATALOG["Base.Bag_ALICEpack"].container and CATALOG["Base.Bag_ALICEpack"].replacement == "Bag" and
    CATALOG["Base.Bag_ALICEpack"].provided[1] == "BedrollBottomALICE", "原版 ALICE 背包的腳本屬性變了")
assert(CATALOG["Base.Bag_Schoolbag"].replacement == "Bag" and not CATALOG["Base.Bag_DuffelBag"].replacement,
    "原版書包／行李袋的 AttachmentReplacement 變了")
assert(not CATALOG["Base.Belt2"].container and CATALOG["Base.Belt2"].provided and not CATALOG["Base.Belt2"].model,
    "原版 Belt2 變了（要是沒有模型、非容器、有掛點）")
CATALOG["Base.Tshirt_DefaultTEXTURE"] = { loc = "base:tshirt" }

local nextId = 100
local function newItem(fullType)
    local c = CATALOG[fullType] or { model = fullType }
    nextId = nextId + 1
    local it = { fullType = fullType, id = nextId, container = c.container }
    function it:getFullType() return self.fullType end
    function it:getStaticModelException() return c.model end
    function it:getBodyLocation() return c.loc end
    function it:getAttachmentsProvided() return arrayList(c.provided) end
    function it:getAttachmentReplacement() return c.replacement end
    return it
end

-- AttachedItems.java:39-60：setItem 先拿掉同位置、再拿掉同一件，再加到尾端
local function attachedList()
    local L = { e = {} }
    function L:size() return #self.e end
    function L:get(i) local en = self.e[i + 1]; return en and { getItem = function() return en.item end,
        getLocation = function() return en.location end } end
    function L:getItemByIndex(i) local en = self.e[i + 1]; return en and en.item end
    function L:getLocation(item) for _, en in ipairs(self.e) do if en.item == item then return en.location end end end
    function L:clear() self.e = {} end
    function L:setItem(location, item)
        for i = #self.e, 1, -1 do
            if self.e[i].location == location or self.e[i].item == item then table.remove(self.e, i) end
        end
        if item then self.e[#self.e + 1] = { location = location, item = item } end
    end
    return L
end
local function wornList()
    local L = attachedList()
    function L:setItem(location, item) self.e[#self.e + 1] = { location = location, item = item } end
    return L
end
local function visualList()
    local L = { e = {} }
    function L:size() return #self.e end
    function L:get(i) return self.e[i + 1] end
    function L:clear() self.e = {} end
    function L:add(v) self.e[#self.e + 1] = v end
    return L
end
local function visual(fullType) return { t = fullType, getItemType = function(self) return self.t end } end

-- 一個世界。order：「net」「core」上游；「mdb」MinidoracatBags；「patch」「patch-again」本補丁；「boot」OnGameBoot
local function newWorld(order, opts)
    opts = opts or {}
    local W = { printed = {}, sigCalls = 0, snapshotsMade = 0, players = {} }
    local env = {}
    for _, k in ipairs(LIBS) do env[k] = _G[k] end
    env.unpack = table.unpack
    -- KahluaTableImpl.java:100：自己沒有這個鍵就轉查 metatable 的 rawget（標準 Lua 只看自己）
    local function kahluaRawget(t, k)
        local v = rawget(t, k)
        if v == nil and getmetatable(t) then return kahluaRawget(getmetatable(t), k) end
        return v
    end
    env.rawget = kahluaRawget
    env.Events = setmetatable({}, { __index = function(t, name)
        local ev = { handlers = {} }
        ev.Add = function(fn) ev.handlers[#ev.handlers + 1] = fn end
        ev.Remove = function(fn) for i = 1, #ev.handlers do if ev.handlers[i] == fn then table.remove(ev.handlers, i) return end end end
        rawset(t, name, ev)
        return ev
    end })
    env.require = function() end
    env.isClient = function() return true end
    env.isServer = function() return false end
    env.print = function(...) W.printed[#W.printed + 1] = table.concat({ ... }, " ") end
    env.getPlayer = function() return W.L end
    env.instanceItem = function(t) return newItem(t) end
    env.instanceof = function(o, cls) return cls == "InventoryContainer" and type(o) == "table" and o.container == true end
    -- 同穿換擺法：PackMule 把行李袋移到別的位置，MDB 登記 base:back 觸發它畫替代模型（MDB_FollowVanilla.lua）
    env.BodyLocations = { getGroup = function()
        return { getLocation = function(_, loc) return loc end,
            isAltModel = function(_, a, b) return a == "base:back" and b == "mule:duffel" end }
    end }
    -- MDB_Attach.lua 載入時對強化背包 DoParam 的值記下來，當作腳本屬性
    env.getScriptManager = function()
        return { getItem = function(_, ft)
            local rec = { getStaticModel = function() return nil end }
            function rec:DoParam(s)
                local k, v = s:match("^(%w+) = (.+)$")
                if ft:find("^MinidoracatBags%.") then
                    local c = CATALOG[ft] or { container = true }
                    CATALOG[ft] = c
                    if k == "AttachmentsProvided" then
                        c.provided = {}
                        for x in v:gmatch("[^;]+") do c.provided[#c.provided + 1] = x end
                    elseif k == "AttachmentReplacement" then c.replacement = v end
                end
            end
            return rec
        end }
    end
    setmetatable(env, { __index = function(t, k)
        if k:find("^Mirage") or k:find("^MSP_") or k == "MDB" or k == "ISHotbarAttachDefinition" then return nil end
        local v = mock(k)
        rawset(t, k, v)
        return v
    end })
    W.env = env

    -- 玩家：remote＝遠端（ItemVisuals）；look[實體類型] = 畫的類型（false＝隱藏）
    function W.player(name, remote, wornTypes)
        local p = { name = name, remote = remote, resets = 0, look = {}, sig = 1 }
        p.attached = attachedList()
        p.worn = wornList()
        p.visuals = visualList()
        p.items = {}
        for _, t in ipairs(wornTypes) do
            local it = newItem(t)
            p.items[#p.items + 1] = it
            p.worn:setItem((CATALOG[t] or {}).loc or t, it)
            p.visuals:add(visual(t))
        end
        local body = visualList()
        p.getWornItems = function() return p.worn end
        p.getAttachedItems = function() return p.attached end
        p.getHumanVisual = function() return { getBodyVisuals = function() return body end } end
        p.resetEquippedHandsModels = function() p.resets = p.resets + 1 end
        W.players[#W.players + 1] = p
        return p
    end
    function W.attach(p, location, fullType)
        local it = newItem(fullType)
        p.attached:setItem(location, it)
        return it
    end

    -- 測試的快照工廠：上游 createDetachedAppearanceSnapshot 的形狀（本機 wornItems、遠端 remoteVisuals；掛件複製品）
    local function makeSnapshot(p)
        W.snapshotsMade = W.snapshotsMade + 1
        local snap = { revision = 1, clean = false, sourceSignature = "sig" .. p.sig, bodyVisuals = {}, attachedItems = {} }
        for i = 0, p.attached:size() - 1 do
            local en = p.attached:get(i)
            local t = en:getItem().fullType
            snap.attachedItems[#snap.attachedItems + 1] = { location = en:getLocation(), item = newItem(opts.cloneType and opts.cloneType(t) or t) }
        end
        if p.remote then
            snap.wornItems, snap.remoteVisuals = {}, {}
            for _, it in ipairs(p.items) do
                local d = p.look[it.fullType]
                if d == nil then d = it.fullType end
                snap.remoteVisuals[#snap.remoteVisuals + 1] = visual(d or "Base.Belt2")
            end
        else
            snap.wornItems = {}
            for _, it in ipairs(p.items) do
                local d = p.look[it.fullType]
                if d == nil then d = it.fullType end
                -- 上游本機隱藏照樣放一筆 HIDDEN_VISUAL_TYPE 在原部位（MirageWardrobeCore.lua:1291）
                local loc = (CATALOG[d or it.fullType] or {}).loc or d or it.fullType
                snap.wornItems[#snap.wornItems + 1] = { location = loc, item = newItem(d or "Base.Belt2") }
            end
        end
        return snap
    end
    W.makeSnapshot = makeSnapshot

    local function setupCore()
        local core = env.MirageWardrobeCore
        W.core = core
        core.MSPTEST_snapshot = makeSnapshot
        core.shouldTrackAppearance = function() return true end
        core.getAppearanceSourceSignature = function(p) W.sigCalls = W.sigCalls + 1; return "sig" .. p.sig end
        core.getAppearanceRevision = function() return 1 end
        core.isCleanAppearanceEnabled = function() return false end
        core.getRemotePlayerItemVisuals = function(p) return p.remote and p.visuals or nil end
    end

    for _, step in ipairs(order) do
        if step == "net" then
            assert(load(UP_NET_SRC, "@" .. UP_NET, "t", env))()
        elseif step == "core" then
            local src = opts.coreTransform and opts.coreTransform(UP_CORE_TEST) or UP_CORE_TEST
            assert(load(src, "@" .. UP_CORE, "t", env))()
            setupCore()
        elseif step == "hotbar" then
            assert(load(HOTBAR_SRC, "@" .. HOTBAR, "t", env))()
        elseif step == "mdb" then
            assert(load(MDB_SRC, "@MDB_Attach.lua", "t", env))()
            assert(load(MDB_DEFS_SRC, "@MDB_AttachClient.lua(defs)", "t", env))()
            -- PackMule 把行李袋移到別的位置（BodyLocation），MDB 把觸發位置的背包補成 base:back
            for _, c in ipairs({ "Navy", "Olive" }) do
                CATALOG["MinidoracatBags.Bag_DuffelBag_" .. c .. "_Reinforced"].loc = "mule:duffel"
                CATALOG["MinidoracatBags.Bag_ALICEpack_" .. c .. "_Reinforced"].loc = "base:back"
            end
        elseif step == "patch" or step == "patch-again" then
            assert(load(patched(PATCH_SRC), "@" .. FILE, "t", env))()
        elseif step == "boot" then
            for _, fn in ipairs(env.Events.OnGameBoot.handlers) do fn() end
        end
    end
    return W
end

-- 一個 tick：每位玩家開橋 → ModelManager.update 讀清單（位置 → 畫的類型；沒有模型的不列）→ 收橋
local function tick(W)
    W.model = {}
    for _, p in ipairs(W.players) do
        W.core.beginAppearanceRenderBridge(p)
        local seen, all = {}, {}
        for i = 0, p.attached:size() - 1 do
            local en = p.attached:get(i)
            all[#all + 1] = en
            local m = en:getItem():getStaticModelException()
            if m then seen[en:getLocation()] = en:getItem().fullType end
        end
        W.model[p] = { drawn = seen, entries = all }
    end
    W.core.endAppearanceRenderBridges()
end

local function build(extra, opts)
    local order = { "net", "hotbar", "core" }
    for _, s in ipairs(extra or {}) do order[#order + 1] = s end
    return newWorld(order, opts)
end
local PATCHED = { "patch" }
local RIFLE, BEDROLL, KNIFE = "Base.AssaultRifle", "Base.BedrollTest", "Base.HuntingKnife"

-- 標準玩家：ALICE 背包＋T 恤，床捲掛 ALICE 掛點、長槍掛背後 with Bag 位置
local function soldier(W, name, remote, extraWorn)
    local worn = { "Base.Bag_ALICEpack", "Base.Tshirt_DefaultTEXTURE" }
    for _, t in ipairs(extraWorn or {}) do worn[#worn + 1] = t end
    local p = W.player(name, remote, worn)
    p.bedroll = W.attach(p, "Bedroll Bottom ALICE", BEDROLL)
    p.rifle = W.attach(p, "Rifle On Back with Bag", RIFLE)
    return p
end

local function restored(p, before)
    if p.attached:size() ~= #before then return false end
    for i, en in ipairs(before) do
        local now = p.attached:get(i - 1)
        if now:getItem() ~= en.item or now:getLocation() ~= en.location then return false end
    end
    return true
end
local function realList(p)
    local out = {}
    for i = 0, p.attached:size() - 1 do
        local en = p.attached:get(i)
        out[#out + 1] = { item = en:getItem(), location = en:getLocation() }
    end
    return out
end
local function printedCount(W, text)
    local n = 0
    for _, line in ipairs(W.printed) do if line:find(text, 1, true) then n = n + 1 end end
    return n
end

local function suite()
    -- U：上游原樣
    for _, remote in ipairs({ false, true }) do
        local tag = remote and "遠端" or "本機"
        local W = build()
        local p = soldier(W, "p", remote)
        p.look["Base.Bag_ALICEpack"] = false
        tick(W)
        local d = W.model[p].drawn
        check("U 上游原樣（" .. tag .. "隱藏背包）：床捲照樣畫在 ALICE 掛點、長槍在 with Bag 位置（重現回報）",
            d["Bedroll Bottom ALICE"] == BEDROLL and d["Rifle On Back with Bag"] == RIFLE)
    end
    do
        local W = build()
        local p = soldier(W, "p", true)
        tick(W)
        p.attached:setItem("Rifle On Back with Bag", nil)
        local shotgun = W.attach(p, "Rifle On Back with Bag", "Base.Shotgun")
        tick(W); tick(W)
        check("U 上游原樣（遠端只換掛件）：橋裡仍畫舊的長槍",
            W.model[p].drawn["Rifle On Back with Bag"] == RIFLE and shotgun ~= nil)
    end

    -- P1／P2：隱藏背包（本機、遠端）
    for _, remote in ipairs({ false, true }) do
        local tag = remote and "遠端" or "本機"
        local W = build(PATCHED)
        local p = soldier(W, "p", remote)
        p.look["Base.Bag_ALICEpack"] = false
        local before = realList(p)
        tick(W)
        local m = W.model[p]
        local locs, distinct, ok = {}, {}, true
        for _, en in ipairs(m.entries) do
            locs[en:getLocation()] = true
            if not en:getItem():getStaticModelException() then
                if distinct[en:getItem()] then ok = false end
                distinct[en:getItem()] = true
            end
        end
        check("P " .. tag .. "隱藏背包：ALICE 掛點不畫、長槍改畫在 Rifle On Back",
            m.drawn["Bedroll Bottom ALICE"] == nil and m.drawn["Rifle On Back"] == RIFLE and m.drawn["Rifle On Back with Bag"] == nil)
        check("P " .. tag .. "隱藏背包：原位置都還在（無模型替身各自不同），快捷列不會補掛",
            locs["Bedroll Bottom ALICE"] and locs["Rifle On Back with Bag"] and ok)
        check("P " .. tag .. "隱藏背包：掛件模型重建一次", p.resets == 1)
        check("P " .. tag .. "隱藏背包：收橋後實體清單逐筆還原", restored(p, before))
        for _ = 1, 4 do tick(W) end
        check("P " .. tag .. "重用快照：之後每 tick 照樣過濾、不再重建", m ~= W.model[p] and
            W.model[p].drawn["Bedroll Bottom ALICE"] == nil and W.model[p].drawn["Rifle On Back"] == RIFLE and p.resets == 1 and
            W.env.MSP_WardrobeAttachHide.stats.filtered == 1)
    end

    -- 幻化別款／同款／不設
    local function looks(name, look, expect)
        for _, remote in ipairs({ false, true }) do
            local W = build(PATCHED)
            local p = soldier(W, "p", remote)
            for k, v in pairs(look) do p.look[k] = v end
            tick(W)
            check(name .. (remote and "（遠端）" or "（本機）"), expect(W.model[p].drawn, p, W))
        end
    end
    looks("幻化成書包（帶 Bag replacement）：床捲不畫、長槍留在 with Bag", { ["Base.Bag_ALICEpack"] = "Base.Bag_Schoolbag" },
        function(d) return d["Bedroll Bottom ALICE"] == nil and d["Rifle On Back with Bag"] == RIFLE and d["Rifle On Back"] == nil end)
    looks("幻化成行李袋（不帶 replacement）：長槍改畫 Rifle On Back", { ["Base.Bag_ALICEpack"] = "Base.Bag_DuffelBag" },
        function(d) return d["Bedroll Bottom ALICE"] == nil and d["Rifle On Back"] == RIFLE end)
    looks("同款幻化：和上游相同、快照清單不換、不重建", { ["Base.Bag_ALICEpack"] = "Base.Bag_ALICEpack" },
        function(d, p, W)
            local snap = W.core.activeAppearanceSnapshots[p]
            return d["Bedroll Bottom ALICE"] == BEDROLL and d["Rifle On Back with Bag"] == RIFLE and p.resets == 0 and
                snap.attachedItems[1].item.fullType == BEDROLL and #snap.attachedItems == 2
        end)
    looks("沒有幻化：和上游相同、不重建", {},
        function(d, p) return d["Bedroll Bottom ALICE"] == BEDROLL and d["Rifle On Back with Bag"] == RIFLE and p.resets == 0 end)

    -- 皮帶（非容器）被隱藏：腰間掛件不動
    for _, remote in ipairs({ false, true }) do
        local W = build(PATCHED)
        local p = W.player("p", remote, { "Base.Belt2", "Base.Tshirt_DefaultTEXTURE" })
        W.attach(p, "Belt Left Upside", KNIFE)
        p.look["Base.Belt2"] = false
        tick(W)
        check("隱藏皮帶（非容器）：刀照原位畫" .. (remote and "（遠端）" or "（本機）"),
            W.model[p].drawn["Belt Left Upside"] == KNIFE and p.resets == 0)
    end

    -- 腰帶吊帶（容器）隱藏、另一條非容器腰帶也隱藏或幻化：腰間掛點仍由那條腰帶提供
    for _, remote in ipairs({ false, true }) do
        for _, rope in ipairs({ false, "Base.Tshirt_DefaultTEXTURE" }) do
            local W = build(PATCHED)
            local p = W.player("p", remote, { "Base.RopeBelt", "Base.Bag_ALICE_BeltSus" })
            W.attach(p, "Belt Left Upside", KNIFE)
            p.look["Base.Bag_ALICE_BeltSus"] = false
            p.look["Base.RopeBelt"] = rope
            tick(W)
            check("隱藏腰帶吊帶、麻繩腰帶" .. (rope and "幻化" or "隱藏") .. "：刀照原位畫" .. (remote and "（遠端）" or "（本機）"),
                W.model[p].drawn["Belt Left Upside"] == KNIFE)
        end
    end

    -- 遠端沒有任何隱藏、只換掛件：重拍後重建模型、畫新的
    do
        local W = build(PATCHED)
        local p = soldier(W, "p", true)
        tick(W); tick(W)
        local made, resets = W.snapshotsMade, p.resets
        p.attached:setItem("Rifle On Back with Bag", nil)
        W.attach(p, "Rifle On Back with Bag", "Base.Shotgun")
        tick(W); tick(W)
        check("遠端沒隱藏、只換掛件：重拍一次、重建一次、畫新的", W.snapshotsMade == made + 1 and p.resets == resets + 1 and
            W.model[p].drawn["Rifle On Back with Bag"] == "Base.Shotgun")
    end

    -- 兩個容器提供同一種掛點、一隱一顯：保留
    do
        local W = build(PATCHED)
        local p = soldier(W, "p", false, { "Base.Bag_ALICEpack_Army" })
        p.look["Base.Bag_ALICEpack"] = false
        tick(W)
        local d = W.model[p].drawn
        check("兩個背包共用掛點、只隱藏一個：床捲保留、with Bag 不搬（另一個也帶 Bag）",
            d["Bedroll Bottom ALICE"] == BEDROLL and d["Rifle On Back with Bag"] == RIFLE)
    end

    -- 搬移目標已有東西：不搬
    do
        local W = build(PATCHED)
        local p = soldier(W, "p", false)
        W.attach(p, "Rifle On Back", "Base.Shotgun")
        p.look["Base.Bag_ALICEpack"] = false
        tick(W)
        local d = W.model[p].drawn
        check("搬移目標已被佔：不搬、目標上的照畫", d["Rifle On Back"] == "Base.Shotgun" and d["Rifle On Back with Bag"] == RIFLE)
    end

    -- 遠端只換掛件：下一 tick 作廢、再下一 tick 重拍並重建；不在橋開著時作廢、不多算簽章
    do
        local W = build(PATCHED)
        local p = soldier(W, "p", true)
        p.look["Base.Bag_ALICEpack"] = false
        tick(W); tick(W)
        local made, resets = W.snapshotsMade, p.resets
        p.attached:setItem("Bedroll Bottom ALICE", nil)
        W.attach(p, "Rifle On Back with Bag", "Base.Shotgun")
        tick(W)
        local sameTick = W.snapshotsMade == made
        local sig0 = W.sigCalls
        tick(W)
        local d = W.model[p].drawn
        check("遠端換掛件：發現的那 tick 不作廢（橋開著）", sameTick)
        check("遠端換掛件：下一 tick 重拍、新掛件改畫在 Rifle On Back、重建一次",
            W.snapshotsMade == made + 1 and d["Rifle On Back"] == "Base.Shotgun" and p.resets == resets + 1 and
            W.env.MSP_WardrobeAttachHide.stats.stale == 1)
        check("遠端換掛件：重拍那次簽章只照上游算兩次（判斷＋驗證），補丁不另外呼叫", W.sigCalls - sig0 == 2)
        tick(W); tick(W)
        check("遠端換掛件：之後穩定、不再重拍", W.snapshotsMade == made + 1)
    end

    -- 快照拍下後、第一次開橋前就換了掛件（畫面外整理裝備）
    do
        local W = build(PATCHED)
        local p = soldier(W, "p", true)
        W.core.activeAppearanceSnapshots[p] = W.makeSnapshot(p)
        p.attached:setItem("Rifle On Back with Bag", nil)
        W.attach(p, "Rifle On Back with Bag", "Base.Shotgun")
        tick(W)
        local made = W.snapshotsMade
        tick(W); tick(W)
        check("第一次開橋前就不一致：作廢一次、重拍後畫新的", W.snapshotsMade == made + 1 and
            W.model[p].drawn["Rifle On Back with Bag"] == "Base.Shotgun")
    end

    -- 複製品類型和實體永遠對不上（例：上游換了複製方式）：只重拍一次，不會每兩 tick 重拍
    do
        local W = build(PATCHED, { cloneType = function(t) return t == RIFLE and "Base.RifleClone" or t end })
        soldier(W, "p", true)
        for _ = 1, 8 do tick(W) end
        check("複製品類型永遠不同：只重拍一次", W.snapshotsMade == 2)
    end

    -- MinidoracatBags 高低位
    do
        local function duffelWorld(look, low, mdb)
            local extra = mdb == false and { "patch" } or { "mdb", "patch" }
            local W = build(extra)
            local alice = "MinidoracatBags.Bag_ALICEpack_Navy_Reinforced"
            local duffel = "MinidoracatBags.Bag_DuffelBag_Navy_Reinforced"
            if mdb == false then
                CATALOG[alice] = CATALOG[alice] or { container = true, loc = "base:back" }
                CATALOG[duffel] = CATALOG[duffel] or { container = true, loc = "mule:duffel" }
            end
            local p = W.player("p", false, { alice, duffel })
            local name = "MDB Duffel" .. (low and "Low" or "") .. " Slot1 Hammer"
            W.attach(p, name, "Base.Hammer")
            for k, v in pairs(look) do p.look[k] = v end
            tick(W)
            return W.model[p].drawn, p, W
        end
        local d = duffelWorld({ ["MinidoracatBags.Bag_ALICEpack_Navy_Reinforced"] = false }, true)
        check("MDB：主背包隱藏、行李袋畫高位模型：低位掛件改到高位", d["MDB Duffel Slot1 Hammer"] == "Base.Hammer" and
            d["MDB DuffelLow Slot1 Hammer"] == nil)
        d = duffelWorld({}, true)
        check("MDB：主背包沒隱藏：低位不動", d["MDB DuffelLow Slot1 Hammer"] == "Base.Hammer")
        d = duffelWorld({}, false)
        check("MDB：同穿卻掛在高位（畫的是替代模型）：改到低位", d["MDB DuffelLow Slot1 Hammer"] == "Base.Hammer")
        d = duffelWorld({ ["MinidoracatBags.Bag_DuffelBag_Navy_Reinforced"] = false }, true)
        check("MDB：行李袋自己被隱藏：掛件不畫", d["MDB DuffelLow Slot1 Hammer"] == nil and d["MDB Duffel Slot1 Hammer"] == nil)
        local _, p, W = duffelWorld({ ["MinidoracatBags.Bag_ALICEpack_Navy_Reinforced"] = false }, true, false)
        check("MDB 缺席：不出錯、不改", W.env.MSP_WardrobeAttachHide.stats.errors == 0 and p.resets == 0)
    end

    -- 預覽面板
    do
        local function panelWorld(withPatch, failConsumer)
            local W = build(withPatch and PATCHED or nil)
            local p = soldier(W, "p", false)
            p.look["Base.Bag_ALICEpack"] = false
            local seen
            local Panel = {}
            Panel.__index = Panel
            function Panel:setCharacter(chr)
                seen = {}
                for i = 0, chr:getAttachedItems():size() - 1 do
                    local en = chr:getAttachedItems():get(i)
                    if en:getItem():getStaticModelException() then seen[en:getLocation()] = en:getItem().fullType end
                end
                if failConsumer then error("panel boom") end
            end
            local panel = setmetatable({}, Panel)
            local before = realList(p)
            local ok = W.core.setAppearancePreviewCharacter(panel, p, false, nil)
            return seen, ok, rawget(panel, "setCharacter"), restored(p, before), W
        end
        local seen = panelWorld(false)
        check("預覽（上游原樣）：面板讀到床捲畫在 ALICE 掛點", seen["Bedroll Bottom ALICE"] == BEDROLL)
        local seen2, ok, left, back, W = panelWorld(true)
        check("預覽：面板讀角色時床捲不畫、長槍在 Rifle On Back", ok == true and seen2["Bedroll Bottom ALICE"] == nil and
            seen2["Rifle On Back"] == RIFLE)
        check("預覽：返回後實體清單還原、面板實例上沒有殘留的 setCharacter",
            back and left == nil and W.env.MSP_WardrobeAttachHide.stats.previews == 1)
        local _, ok3, left3, back3 = panelWorld(true, true)
        check("預覽：面板丟錯時照上游回 false、實例欄位照樣拿掉、實體還原", ok3 == false and left3 == nil and back3)
        -- 上游在叫面板之前就返回（capture-busy，runWithDetachedAppearanceSnapshot 開頭）：暫放的欄位也要拿掉
        local W4 = build(PATCHED)
        local p4 = soldier(W4, "p", false)
        W4.core.appearanceCapturePlayers[p4] = true
        local Panel4 = { setCharacter = function() end }
        Panel4.__index = Panel4
        local panel4 = setmetatable({}, Panel4)
        local ok4 = W4.core.setAppearancePreviewCharacter(panel4, p4, false, nil)
        check("預覽：上游沒叫面板就返回時，實例欄位照樣拿掉", ok4 == false and rawget(panel4, "setCharacter") == nil)
        local own = function() end
        local panel5 = setmetatable({ setCharacter = own }, Panel4)
        W4.core.appearanceCapturePlayers[p4] = nil
        W4.core.setAppearancePreviewCharacter(panel5, p4, false, nil)
        check("預覽：實例本來就有自己的 setCharacter 時照原樣留著", rawget(panel5, "setCharacter") == own)
    end

    -- 上游缺席、形狀不符、重複載入
    do
        local W = newWorld({ "hotbar", "patch", "boot" })
        check("上游缺席：零行為、不印 log", #W.printed == 0)
    end
    do
        local W = build({ "patch", "boot" }, { coreTransform = function(src)
            return src .. "\nMirageWardrobeCore.setAppearancePreviewCharacter = nil\n"
        end })
        local p = soldier(W, "p", false)
        p.look["Base.Bag_ALICEpack"] = false
        tick(W)
        check("形狀不符：NOT installed 一次、開橋不包（照上游原樣畫）",
            printedCount(W, "attach hide NOT installed") == 1 and W.model[p].drawn["Bedroll Bottom ALICE"] == BEDROLL and
            W.core.MSP_attachHideBridge == nil)
    end
    do
        local W = build({ "patch", "patch-again" })
        local p = soldier(W, "p", false)
        p.look["Base.Bag_ALICEpack"] = false
        local inner = W.core.beginAppearanceRenderBridge
        tick(W)
        check("重複載入：installed 只印一次、開橋只包一層", printedCount(W, "attach hide installed") == 1 and
            W.model[p].drawn["Rifle On Back"] == RIFLE and p.resets == 1 and inner == W.core.MSP_attachHideBridge)
    end

    -- plan 丟錯：這份快照照上游原樣、不重試、印一次
    do
        local W = build(PATCHED)
        local p = soldier(W, "p", false)
        p.look["Base.Bag_ALICEpack"] = false
        W.env.instanceItem = function() error("instanceItem boom") end
        tick(W); tick(W)
        check("規劃丟錯：照上游原樣畫、只印一次", W.model[p].drawn["Bedroll Bottom ALICE"] == BEDROLL and
            printedCount(W, "attach hide skipped a snapshot") == 1 and W.env.MSP_WardrobeAttachHide.stats.errors == 1)
    end
end

suite()
local baseFail = fail
print(string.format("\n%d passed, %d failed", pass, fail))

if arg and arg[1] == "--mutants" then
    local MUTANTS = {
        { name = "隱藏改成真的刪掉（快捷列會補掛）", from = "            out[#out + 1] = { location = loc, item = placeholder(n) }\n        else",
          to = "        else" },
        { name = "替身共用同一個", from = "local function placeholder(n)\n    local it = pool[n]",
          to = "local function placeholder(n)\n    n = 1\n    local it = pool[n]" },
        { name = "不寫回快照", from = "snap.attachedItems = out --", to = "local _ = out --" },
        { name = "不記已處理（每 tick 重算）", from = "local base = snap.MSP_attachBase", to = "local base = nil" },
        { name = "不重建掛件模型", from = "        player:resetEquippedHandsModels()", to = "        local _ = player" },
        { name = "不扣掉仍被畫的物品提供的掛點", from = "if hideL[loc] and not keepL[loc] then", to = "if hideL[loc] then" },
        { name = "沒畫的非容器提供者不保留掛點", from = "if i and (drawnSet[t] or not i.container) then", to = "if i and drawnSet[t] then" },
        { name = "重拍後不重建掛件模型", from = "    if out or redo[player] then", to = "    if out then" },
        { name = "搬移不看畫出來的 replacement", from = "if i and i.replacement then gone[i.replacement] = nil end",
          to = "if false then end" },
        { name = "搬移不看佔用", from = "if to and not occupied[to] then", to = "if to then" },
        { name = "橋開著就作廢", from = "            elseif base and not sameRefs(base, bridge.originalAttachedItems) then\n                snap.MSP_stale = true",
          to = "            elseif base and not sameRefs(base, bridge.originalAttachedItems) then\n                core.activeAppearanceSnapshots[who] = nil" },
        { name = "作廢時呼叫簽章函式", from = "            redo[who] = true\n",
          to = "            redo[who] = true\n            core.getAppearanceSourceSignature(who)\n" },
        { name = "預覽不還原面板欄位", from = "        local function finish(ok, ...)\n            rawset(avatarPanel, \"setCharacter\", prev)",
          to = "        local function finish(ok, ...)" },
        { name = "預覽用 rawget 記原值（Kahlua 會拿到類別的方法、還原成實例欄位）",
          from = "        local prev, method = nil, avatarPanel.setCharacter",
          to = "        local prev, method = rawget(avatarPanel, \"setCharacter\"), avatarPanel.setCharacter" },
        { name = "MDB 用實體清單重算擺法", from = "pose[p.f] = lowPose(p.f, drawn)", to = "pose[p.f] = lowPose(p.f, phys)" },
        { name = "重拍後仍判一致性（會一直重拍）", from = "    if not redo[player] then\n", to = "    if true then\n" },
        { name = "沒有重複載入守衛", from = "    if core.MSP_attachHideBridge ~= nil and core.MSP_attachHideBridge == core.beginAppearanceRenderBridge then",
          to = "    if false then" },
    }
    local caught = 0
    quiet = true
    for _, m in ipairs(MUTANTS) do
        MUTATION = m
        pass, fail = 0, 0
        local ok = pcall(suite)
        local hit = not ok or fail > 0
        if hit then caught = caught + 1 end
        print(string.format("  %s  mutant: %s", hit and "CAUGHT" or "MISSED", m.name))
    end
    MUTATION = nil
    print(string.format("mutants caught %d/%d", caught, #MUTANTS))
    if caught < #MUTANTS then os.exit(1) end
end
if baseFail > 0 then os.exit(1) end
