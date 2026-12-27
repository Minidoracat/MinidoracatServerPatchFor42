-- 離線測試：MSP_WardrobeVisionRefresh（Mirage Wardrobe 換回真衣物後補算視力，外觀眼鏡不再讓畫面變糊）。
--   lua scripts/test_wardrobe_vision_refresh.lua             上游原樣 vs 補丁
--   lua scripts/test_wardrobe_vision_refresh.lua --mutants   另對補丁植入錯誤，確認抓得到
-- 載入本機 Steam 訂閱裡未修改的 Mirage Wardrobe（shared/MirageWardrobeNetwork.lua → client/MirageWardrobeCore.lua），
-- 開橋、收橋與每個收橋事件都跑上游原樣。只換掉要真引擎物件、又不在這次改動範圍的公開函式（做法同
-- test_wardrobe_bridge_last.lua）：快照預先放好、onCleanAppearanceTick 不做事、shouldTrackAppearance 照測試指定。
-- 假引擎一幀照 IngameState：OnTickEvenPaused → IsoPlayer.update（模糊值往目標走，IsoGameCharacter.java:15569-15571）→
-- OnTick（開橋）→ ModelManager.update（模型要重畫時呼叫 OnClothingUpdated，ModelManager.java:886）→ OnPostRender（收橋）→
-- OnPreUIDraw → OnRenderTick。視力照 IsoGameCharacter.java:15573-15581：近視與「戴著度數眼鏡」不一致就往 1 走。
local DIR = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/client/Patches/MirageWardrobe42/"
local FILE = DIR .. "MSP_WardrobeVisionRefresh.lua"
local WS = os.getenv("PZ_WORKSHOP_DIR") or "D:/SteamLibrary/steamapps/workshop/content/108600"
local UP_DIR = WS .. "/3770186452/mods/MirageWardrobe/42.0/media/lua/"
local UP_NET, UP_CORE = UP_DIR .. "shared/MirageWardrobeNetwork.lua", UP_DIR .. "client/MirageWardrobeCore.lua"

local function readFile(path)
    local fh = io.open(path, "rb")
    if not fh then error("讀不到 " .. path .. "（需要本機訂閱 Workshop 3770186452）") end
    local text = fh:read("a")
    fh:close()
    return text
end
local SRC = {
    net = readFile(UP_NET), core = readFile(UP_CORE), patch = readFile(FILE),
    filter = readFile(DIR .. "MSP_WardrobeBridgeFilter.lua"), last = readFile(DIR .. "MSP_WardrobeBridgeLast.lua"),
    attach = readFile(DIR .. "MSP_WardrobeAttachHide.lua"),
}

local pass, fail, quiet = 0, 0, false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then print((cond and "  PASS  " or "  FAIL  ") .. name) end
end

local MUTATION
local function patchSource()
    if not MUTATION then return SRC.patch end
    local s, e = SRC.patch:find(MUTATION.from, 1, true)
    if not s then error("突變片段不在補丁原始碼中：" .. MUTATION.name) end
    return SRC.patch:sub(1, s - 1) .. MUTATION.to .. SRC.patch:sub(e + 1)
end

local LIBS = { "pairs", "ipairs", "type", "tostring", "tonumber", "pcall", "error", "select", "next", "table",
    "string", "math", "setmetatable", "getmetatable", "rawget", "rawset", "rawequal", "assert" }
local function mock(name)
    return setmetatable({}, {
        __index = function(t, k) local v = mock(name .. "." .. tostring(k)); rawset(t, k, v); return v end,
        __call = function() return mock(name .. "()") end,
    })
end

-- 假 Java 清單：WornItems／AttachedItems 用 { item, location }，ItemVisuals 用元素本身
local function entryList(entries)
    local L = { e = entries or {} }
    function L:size() return #self.e end
    function L:get(i) local en = self.e[i + 1]; return en and { getItem = function() return en.item end,
        getLocation = function() return en.location end } end
    function L:getItemByIndex(i) local en = self.e[i + 1]; return en and en.item end
    function L:getLocation(item) for _, en in ipairs(self.e) do if en.item == item then return en.location end end end
    function L:clear() self.e = {} end
    function L:setItem(location, item) self.e[#self.e + 1] = { location = location, item = item } end
    return L
end
local function visualList(entries)
    local L = { e = entries or {} }
    function L:size() return #self.e end
    function L:get(i) return self.e[i + 1] end
    function L:clear() self.e = {} end
    function L:add(v) self.e[#self.e + 1] = v end
    return L
end

local EYES, SHIRT = { id = "base:eyes" }, { id = "base:tshirt" }
local function clothes(glasses)
    local out = { { location = SHIRT, item = { fullType = "Base.Tshirt_DefaultTEXTURE" } } }
    if glasses then out[2] = { location = EYES, item = { fullType = "Base.Glasses_Normal", aid = true } } end
    return out
end

-- opts：near＝近視、real＝真的戴度數眼鏡、look＝外觀上有度數眼鏡、remote＝遠端玩家（換的是 ItemVisuals）
local function newPlayer(opts)
    local worn, body, attached = entryList(clothes(opts.real)), visualList(), entryList()
    local p = { opts = opts, blur = 0, target = 0, refreshed = 0, worn = worn }
    p.visuals = visualList({ "real" })
    p.getWornItems = function() return worn end
    p.getAttachedItems = function() return attached end
    p.getHumanVisual = function() return { getBodyVisuals = function() return body end } end
    p.resetEquippedHandsModels = function() end
    p.OnClothingUpdated = function(self)
        self.refreshed = self.refreshed + 1
        local aid = false
        for _, en in ipairs(worn.e) do aid = aid or en.item.aid == true end
        self.target = aid == (opts.near == true) and 0 or 1
    end
    p.snapshot = {
        revision = 1, clean = false, sourceSignature = "sig", bodyVisuals = {}, attachedItems = {},
        wornItems = clothes(opts.look), remoteVisuals = opts.remote and { "look" } or nil,
    }
    return p
end

-- order：net core（上游）、patch filter last attach（本 MOD 四個客戶端補丁）、boot（OnGameBoot）
-- opts：players＝本機玩家（可多位，分割畫面）、remote＝遠端玩家、coreTransform
local function newWorld(order, opts)
    opts = opts or {}
    local W = { printed = {}, frame = 0, players = opts.players or { newPlayer({ look = true }) }, bridged = true }
    local env = {}
    for _, k in ipairs(LIBS) do env[k] = _G[k] end
    env.unpack = table.unpack
    W.handlers = {}
    env.Events = setmetatable({}, { __index = function(t, name)
        local list = {}
        local ev = {
            Add = function(fn) if type(fn) == "function" then list[#list + 1] = fn end end,
            Remove = function(fn) for i = 1, #list do if list[i] == fn then table.remove(list, i) return end end end,
        }
        W.handlers[name] = list
        rawset(t, name, ev)
        return ev
    end })
    env.require = function() end
    env.isClient = function() return true end
    env.isServer = function() return false end
    env.print = function(...) W.printed[#W.printed + 1] = table.concat({ ... }, " ") end
    env.getTimestampMs = function() return W.frame * 16 end
    env.getPlayer = function() return W.current end
    env.getNumActivePlayers = function() return #W.players end
    env.getSpecificPlayer = function(i) return W.players[i + 1] end
    setmetatable(env, { __index = function(t, k)
        if k:find("^Mirage") or k:find("^MSP_") or k == "IsoCamera" or k == "IsoUtils" then return nil end
        local v = mock(k)
        rawset(t, k, v)
        return v
    end })
    W.env = env
    W.current = W.players[1]

    local function setupCore()
        local core = env.MirageWardrobeCore
        W.core = core
        core.onCleanAppearanceTick = function() end
        core.shouldTrackAppearance = function() return W.bridged end
        core.getAppearanceSourceSignature = function() return "sig" end
        core.getAppearanceRevision = function() return 1 end
        core.isCleanAppearanceEnabled = function() return false end
        core.getRemotePlayerItemVisuals = function(p) return p.opts.remote and p.visuals or nil end
        for _, p in ipairs(W.players) do core.activeAppearanceSnapshots[p] = p.snapshot end
        if opts.remote then core.activeAppearanceSnapshots[opts.remote] = opts.remote.snapshot end
    end
    -- Event.java:52-64：依目前清單逐一呼叫，途中 Add 的同一輪就跑到、拿掉自己不跳過下一個
    W.dispatch = function(name, ...)
        local list = W.handlers[name] or {}
        local n = 1
        while n <= #list do
            local fn = list[n]
            fn(...)
            if list[n] == fn then n = n + 1 end
        end
    end
    for _, step in ipairs(order) do
        if step == "boot" then
            W.dispatch("OnGameBoot")
        else
            local text = step == "patch" and patchSource() or SRC[step]
            if step == "core" and opts.coreTransform then text = opts.coreTransform(text) end
            assert(load(text, "@" .. step .. ".lua", "t", env))()
            if step == "core" then setupCore() end
        end
    end
    return W
end

local CLOSERS = { "OnPostRender", "OnPreUIDraw", "OnRenderTick" }
-- rebuild＝這一幀模型要重畫；closers＝這一幀有觸發的收橋事件（睡著全黑時引擎可能都不觸發）
local function frame(W, rebuild, closers)
    W.frame = W.frame + 1
    W.dispatch("OnTickEvenPaused", W.frame)
    for _, p in ipairs(W.players) do
        p.blur = p.blur + (p.target - p.blur) * (p.blur < p.target and 0.1 or 0.01)
        p.maxBlur = math.max(p.maxBlur or 0, p.blur)
    end
    W.current = W.players[#W.players] -- OnTick 時是最後一位本機玩家（IngameState.java:1509-1525）
    W.dispatch("OnTick", W.frame)
    if W.remote then W.core.beginAppearanceRenderBridge(W.remote) end
    W.wornDuringModel = W.current.worn.e
    if rebuild then
        for _, p in ipairs(W.players) do p.engine = (p.engine or 0) + 1; p:OnClothingUpdated() end
    end
    W.current = W.players[1] -- 繪製時從第一位開始（IngameState.java:1284-1297）
    for _, name in ipairs(closers or CLOSERS) do W.dispatch(name) end
end
local function run(W, frames, rebuildAt, closers)
    for i = 1, frames do frame(W, i == rebuildAt, closers) end
    return W.players[1]
end

local function printedCount(W, text)
    local n = 0
    for _, line in ipairs(W.printed) do if line:find(text, 1, true) then n = n + 1 end end
    return n
end
local STOCK, FIXED = { "net", "core" }, { "net", "core", "patch" }

local function suite()
    -- 四種「真實視力 × 外觀」：want＝照真衣物該不該糊
    for _, c in ipairs({
        { "沒近視、沒戴眼鏡，外觀是度數眼鏡", { look = true }, 1, 0 },
        { "近視、真的戴著眼鏡，外觀把眼鏡藏起來", { near = true, real = true }, 1, 0 },
        { "近視、沒戴眼鏡，外觀是度數眼鏡", { near = true, look = true }, 0, 1 },
        { "沒近視、真的戴著度數眼鏡，外觀沒有眼鏡", { real = true }, 0, 1 },
    }) do
        local stock = run(newWorld(STOCK, { players = { newPlayer(c[2]) } }), 200, 2)
        local fixed = run(newWorld(FIXED, { players = { newPlayer(c[2]) } }), 200, 2)
        check("U 上游原樣（" .. c[1] .. "）：重畫後目標是 " .. c[3] .. "（照外觀算，和真衣物不符）", stock.target == c[3])
        check("P 補丁（" .. c[1] .. "）：目標是 " .. c[4] .. "，最高模糊值 " .. (c[4] == 0 and "0" or "大於 0.99"),
            fixed.target == c[4] and (c[4] == 0 and fixed.maxBlur == 0 or c[4] == 1 and fixed.maxBlur > 0.99))
    end

    do
        local W = newWorld(FIXED)
        local p = run(W, 10)
        check("P 模型沒重畫也每次收橋都算：10 幀 10 次（一幀三個收橋事件只算一次）",
            p.refreshed == 10 and W.env.MSP_WardrobeVisionRefresh.stats.refreshes == 10)
        frame(W)
        check("P 模型重畫時照樣讀到外觀衣物、收橋後是真衣物", #W.wornDuringModel == 2 and #p.worn.e == 1)
        W.bridged = false
        run(W, 10)
        check("P 沒開橋（沒設外觀）不多算", p.refreshed == 11)
    end

    -- 每個收橋事件單獨來一次：開橋＋重畫的那一幀只觸發它
    for _, ev in ipairs({ "OnPostRender", "OnPreUIDraw", "OnRenderTick", "OnSave", "OnPostSave", "OnDisconnect", "OnMainMenuEnter" }) do
        local p = run(newWorld(FIXED), 1, 1, { ev })
        check("P 只有 " .. ev .. " 收橋時也補算", p.engine == 1 and p.refreshed == 2 and p.target == 0)
    end
    do
        local W = newWorld(FIXED)
        local p = run(W, 1, 1, {})
        local stuck = p.target
        W.bridged = false
        frame(W, false, {})
        check("P 收橋事件都沒觸發時，下一個 OnTick 開頭收橋就補算", stuck == 1 and p.target == 0)
    end

    do
        local remote = newPlayer({ look = true, remote = true })
        local W = newWorld(FIXED, { remote = remote })
        W.remote = remote
        W.bridged = true
        run(W, 3)
        W.dispatch("OnTick", 4)
        W.core.beginAppearanceRenderBridge(remote)
        local during = remote.visuals.e[1]
        W.dispatch("OnPostRender")
        check("P 遠端玩家照樣開橋收橋，但不替他補算",
            during == "look" and remote.visuals.e[1] == "real" and remote.refreshed == 0 and W.players[1].refreshed == 4)
    end

    do
        -- 第一位本機玩家也被上游當成已同步的玩家開橋（換 ItemVisuals），第二位才是換 WornItems 的那位
        local first, second = newPlayer({ remote = true }), newPlayer({ look = true })
        local W = newWorld(FIXED, { players = { first, second } })
        W.remote = first
        run(W, 50, 2)
        check("P 分割畫面：替換過穿戴的那一位補算，不看收橋當下輪到誰", second.target == 0 and second.maxBlur == 0)
    end

    do
        local W = newWorld(FIXED)
        W.dispatch("OnTick", 1)
        local a, b = W.core.endAppearanceRenderBridges()
        local c, d = W.core.endAppearanceRenderBridges()
        check("P 回傳值和上游一樣（換回 1 座橋、沒有橋）", a == true and b == 1 and c == true and d == 0)
    end

    -- 四個客戶端補丁一起裝，各種先後（本 MOD 早於 Mirage 時在 OnGameBoot 才裝）
    for _, c in ipairs({
        { "正式服順序", { "net", "core", "attach", "filter", "last", "patch", "boot" } },
        { "本補丁最先", { "net", "core", "patch", "last", "filter", "attach", "boot" } },
        { "本 MOD 早於 Mirage", { "net", "attach", "filter", "last", "patch", "core", "boot" } },
        { "本 MOD 早於 Mirage、本補丁最先", { "net", "patch", "filter", "attach", "last", "core", "boot" } },
    }) do
        local W = newWorld(c[2])
        local p = run(W, 100, 3)
        check("L " .. c[1] .. "：四個都裝上、不糊、每幀補算一次",
            printedCount(W, "vision refresh installed") == 1 and printedCount(W, "bridge filter installed") == 1 and
            printedCount(W, "bridge last installed") == 1 and printedCount(W, "attach hide installed") == 1 and
            printedCount(W, "NOT installed") == 0 and p.maxBlur == 0 and p.refreshed == 101)
    end

    do
        local W = newWorld({ "patch", "boot" })
        local any = 0
        for _, list in pairs(W.handlers) do any = any + #list end
        check("A 上游缺席：零註冊、零 log", any == 0 and #W.printed == 0 and not W.env.MSP_WardrobeVisionRefresh.installed())
    end
    for _, field in ipairs({ "endAppearanceRenderBridges", "beginAppearanceRenderBridge", "appearanceRenderBridges" }) do
        local W = newWorld({ "net", "core", "patch", "boot" }, { coreTransform = function(src)
            return src .. "\nMirageWardrobeCore." .. field .. " = nil\n"
        end })
        check("S 上游少了 " .. field .. "：不動作、印一行 NOT installed",
            printedCount(W, "vision refresh NOT installed") == 1 and printedCount(W, "[MinidoracatServerPatchFor42]") == 1 and
            W.core[field] == nil and
            not W.env.MSP_WardrobeVisionRefresh.installed())
    end
    do
        local W = newWorld({ "net", "core", "patch", "patch" })
        check("R 重複載入不疊：每幀只補算一次", run(W, 5).refreshed == 5 and printedCount(W, "vision refresh installed") == 1)
    end
end

suite()
local baseFail = fail
print(string.format("\n%d passed, %d failed", pass, fail))

if arg and arg[1] == "--mutants" then
    local ASK = "        local player = bridgedLocalPlayer(core.appearanceRenderBridges) -- 上游換回時會清掉紀錄，要先問\n"
    local CALL = "        local restored, count = original(...)\n"
    local MUTANTS = {
        { name = "不補算", from = "            player:OnClothingUpdated()\n", to = "" },
        { name = "換回之後才問是誰", from = ASK .. CALL, to = CALL .. ASK },
        { name = "換回之前就算", from = CALL, to = "        if player then player:OnClothingUpdated() end\n" .. CALL .. "        player = nil\n" },
        { name = "只在模糊時才算", from = "        if player then\n", to = "        if player and player.target == 1 then\n" },
        { name = "用 getPlayer() 當作本機玩家", from = "bridgedLocalPlayer(core.appearanceRenderBridges)",
          to = "getPlayer(); player = core.appearanceRenderBridges[player] and player" },
        { name = "掃全部有橋的玩家", from = "    for i = 0, getNumActivePlayers() - 1 do\n        local player = getSpecificPlayer(i)\n",
          to = "    for player in pairs(bridges) do\n        player:OnClothingUpdated()\n" },
        { name = "不看是不是換了 WornItems", from = "bridge and bridge.wornTouched", to = "bridge" },
        { name = "沒開橋也算", from = "    return nil\nend", to = "    return getPlayer()\nend" },
        { name = "吃掉回傳值", from = "        return restored, count\n", to = "" },
        { name = "沒有重複載入守衛", from = "core.MSP_visionRefreshEnd ~= nil and", to = "false and" },
        { name = "不等 OnGameBoot 再裝", from = "    Events.OnGameBoot.Add(function() install(true) end)\n", to = "" },
        { name = "上游缺席也註冊", from = "type(MirageWardrobeCore) == \"table\" and ", to = "" },
        { name = "不檢查上游的函式", from = "type(core.beginAppearanceRenderBridge) ~= \"function\" or ", to = "" },
        { name = "檔案載入時就印 NOT installed", from = "if final and not warned then", to = "if not warned then" },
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
