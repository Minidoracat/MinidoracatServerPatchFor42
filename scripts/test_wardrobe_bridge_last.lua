-- 離線測試：MSP_WardrobeBridgeLast（Mirage Wardrobe 的開橋回呼永遠排在 OnTick 最後）。
--   lua scripts/test_wardrobe_bridge_last.lua             上游原樣 vs 補丁
--   lua scripts/test_wardrobe_bridge_last.lua --mutants   另對補丁植入錯誤，確認抓得到
-- 載入本機 Steam 訂閱裡未修改的 Mirage Wardrobe（shared/MirageWardrobeNetwork.lua → client/MirageWardrobeCore.lua），
-- 開橋、收橋、讀寫穿戴清單都跑上游原樣（beginAppearanceRenderBridge、endAppearanceRenderBridges、restore、
-- replaceWornItems、readWornItemRecords）。只換掉要真引擎物件、又不在這次改動範圍的公開函式：快照預先放好（不跑
-- createDetachedAppearanceSnapshot）、onCleanAppearanceTick 只計數、shouldTrackAppearance 對本機玩家回 true。
-- 假引擎照 Event.java:25-69 分派（依註冊順序、分派途中 Add 的同一輪就跑到），一幀照 GameWindow.logic／IngameState：
-- UI（可在這裡 Add 回呼）→ OnTickEvenPaused（:1346）→ IsoWorld.update → OnTick（:1653）→ ModelManager.update（:1633）→
-- OnPostRender（:1200）→ OnPreUIDraw → OnRenderTick。
-- 比較：排在上游後面的 OnTick 回呼讀到的穿戴清單（真物品／畫圖用的複製品）、模型重建時橋開著沒有、上游每幀呼叫幾次。
local FILE = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/client/Patches/MirageWardrobe42/MSP_WardrobeBridgeLast.lua"
local FILTER = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/client/Patches/MirageWardrobe42/MSP_WardrobeBridgeFilter.lua"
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
local UP_NET_SRC, UP_CORE_SRC = readFile(UP_NET), readFile(UP_CORE)
local PATCH_SRC, FILTER_SRC = readFile(FILE), readFile(FILTER)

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

-- 假 Java 清單：WornItems／AttachedItems 用 { item, location }，BodyVisuals 用元素本身
local function entryList()
    local L = { e = {} }
    function L:size() return #self.e end
    function L:get(i) local en = self.e[i + 1]; return en and { getItem = function() return en.item end,
        getLocation = function() return en.location end } end
    function L:getItemByIndex(i) local en = self.e[i + 1]; return en and en.item end
    function L:getLocation(item) for _, en in ipairs(self.e) do if en.item == item then return en.location end end end
    function L:clear() self.e = {} end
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

local LOC = {}
for _, id in ipairs({ "base:jackethat_bulky", "base:jacket_bulky", "base:sweaterhat", "base:sweater", "base:tshirt" }) do
    LOC[id] = setmetatable({ id = id }, { __tostring = function(t) return t.id end })
end
local nextId = 100
local function item(fullType, physical)
    nextId = nextId + 1
    return { fullType = fullType, id = nextId, physical = physical }
end

-- Event.java:52-64：依目前清單逐一呼叫（每個回呼包 pcall，:55-59），途中 Add 的同一輪就跑到、被拿掉的不重跑
local function dispatchOf(W)
    return function(name, ...)
        local ev = W.env.Events[name]
        local list = ev.handlers
        local n = 1
        while n <= #list do
            local fn = list[n]
            local ok, err = pcall(fn, ...)
            if not ok then W.errors = (W.errors or 0) + 1; W.lastError = err end
            local still = false
            for i = 1, #list do if list[i] == fn then still = true break end end
            if still then n = n + 1 end
        end
    end
end

-- 一個世界：上游原樣＋（可選）本補丁／MSP_WardrobeBridgeFilter，依 order 載入
-- order 的元素：
--   "net" "core"（上游 shared、client）、"patch" "filter"（本 MOD 的兩個 client 檔）、
--   "before"／"after"（別的 MOD 在檔案載入時註冊的 OnTick 讀者）、"boot"（OnGameBoot）
local function newWorld(order, opts)
    opts = opts or {}
    local W = { printed = {}, reads = {}, cleanCalls = 0, frame = 0 }
    local events = {}
    local env = {}
    for _, k in ipairs(LIBS) do env[k] = _G[k] end
    env.unpack = table.unpack
    env.Events = setmetatable({}, { __index = function(t, name)
        local ev = { handlers = {} }
        ev.Add = function(fn) if type(fn) == "function" then ev.handlers[#ev.handlers + 1] = fn end end
        ev.Remove = function(fn) -- ArrayList.remove(Object)：只拿掉第一個
            for i = 1, #ev.handlers do if ev.handlers[i] == fn then table.remove(ev.handlers, i) return end end
        end
        events[name] = ev
        rawset(t, name, ev)
        return ev
    end })
    W.events = events
    env.require = function() end
    env.isClient = function() return true end
    env.isServer = function() return false end
    env.print = function(...) W.printed[#W.printed + 1] = table.concat({ ... }, " ") end
    env.getTimestampMs = function() return W.frame * 16 end
    env.getPlayer = function() return W.localPlayer end
    setmetatable(env, { __index = function(t, k)
        if k:find("^Mirage") or k:find("^MSP_") or k == "IsoCamera" or k == "IsoUtils" or k == "getNumActivePlayers" then
            return nil
        end
        local v = mock(k)
        rawset(t, k, v)
        return v
    end })
    W.env = env
    W.dispatch = dispatchOf(W)

    -- 本機玩家穿著戴帽外套與 T 恤（真物品在物品欄裡）；快照是上游開橋用的複製品，外套放在畫圖用的部位
    local worn = entryList()
    local jacket, tshirt = item("Base.Jacket_Padded", true), item("Base.Tshirt_DefaultTEXTURE", true)
    worn:setItem(LOC["base:jackethat_bulky"], jacket)
    worn:setItem(LOC["base:tshirt"], tshirt)
    local body = visualList()
    W.localPlayer = {
        getWornItems = function() return worn end,
        getAttachedItems = function() return W.attached end,
        getHumanVisual = function() return { getBodyVisuals = function() return body end } end,
    }
    W.attached = entryList()
    W.worn = worn
    W.physical = "base:jackethat_bulky=Base.Jacket_Padded base:tshirt=Base.Tshirt_DefaultTEXTURE"
    W.render = "base:jacket_bulky=Base.Jacket_Padded base:tshirt=Base.Tshirt_DefaultTEXTURE"

    -- 別的 MOD 的 OnTick 讀者：照 ServerAnalyze frk 情境的 worn() 讀穿戴清單，並記下拿到的是不是真物品
    -- （複製品不在任何容器，排成脫衣動作送出去，伺服器解析成 nil）
    local function reader(tag)
        return function()
            local out, fake = {}, 0
            for i = 0, worn:size() - 1 do
                local en = worn:get(i)
                out[#out + 1] = tostring(en:getLocation()) .. "=" .. en:getItem().fullType
                if not en:getItem().physical then fake = fake + 1 end
            end
            W.reads[tag] = W.reads[tag] or {}
            W.reads[tag][W.frame] = { text = table.concat(out, " "), fake = fake }
        end
    end
    W.reader = reader

    local function setupCore()
        local core = env.MirageWardrobeCore
        W.core = core
        core.onCleanAppearanceTick = function() W.cleanCalls = W.cleanCalls + 1 end
        core.shouldTrackAppearance = function(p) return p == W.localPlayer end
        core.getAppearanceSourceSignature = function() return "sig" end
        core.getAppearanceRevision = function() return 1 end
        core.isCleanAppearanceEnabled = function() return false end
        core.activeAppearanceSnapshots[W.localPlayer] = {
            revision = 1, clean = false, sourceSignature = "sig",
            wornItems = {
                { location = LOC["base:jacket_bulky"], item = item("Base.Jacket_Padded", false), slot = "base:jacket_bulky" },
                { location = LOC["base:tshirt"], item = item("Base.Tshirt_DefaultTEXTURE", false), slot = "base:tshirt" },
            },
            bodyVisuals = {}, attachedItems = {},
        }
    end

    for _, step in ipairs(order) do
        if step == "net" then
            assert(load(UP_NET_SRC, "@" .. UP_NET, "t", env))()
        elseif step == "core" then
            local src = opts.coreTransform and opts.coreTransform(UP_CORE_SRC) or UP_CORE_SRC
            assert(load(src, "@" .. UP_CORE, "t", env))()
            setupCore()
        elseif step == "patch" then
            assert(load(patched(PATCH_SRC), "@" .. FILE, "t", env))()
        elseif step == "patch-again" then
            assert(load(patched(PATCH_SRC), "@" .. FILE, "t", env))()
        elseif step == "filter" then
            assert(load(FILTER_SRC, "@" .. FILTER, "t", env))()
        elseif step == "before" or step == "after" then
            env.Events.OnTick.Add(reader(step))
        elseif step == "boot" then
            W.dispatch("OnGameBoot")
        end
    end
    return W
end

local function frame(W, hooks)
    hooks = hooks or {}
    W.frame = W.frame + 1
    if hooks.ui then hooks.ui(W) end
    W.dispatch("OnTickEvenPaused", W.frame)
    if hooks.paused then return end -- 暫停：GameWindow.java:366-367 只觸發 OnTickEvenPaused
    if hooks.world then hooks.world(W) end
    W.cleanBefore = W.cleanCalls
    W.dispatch("OnTick", W.frame)
    W.calls = W.cleanCalls - W.cleanBefore
    W.reader("model")() -- ModelManager.update：要讀到開著的橋
    W.dispatch("OnPostRender")
    W.dispatch("OnPreUIDraw")
    W.dispatch("OnRenderTick")
    W.reader("ui")() -- UIManager.render 之後：真清單
end

local build = newWorld


local function count(list, fn) local n = 0 for _, v in ipairs(list) do if v == fn then n = n + 1 end end return n end
local function printedCount(W, text)
    local n = 0
    for _, line in ipairs(W.printed) do if line:find(text, 1, true) then n = n + 1 end end
    return n
end

local function suite()
    -- U：上游原樣（沒有本補丁）：載入時註冊在 Mirage 之前的讀者看到真清單，之後的讀到複製品與畫圖部位
    do
        local W = build({ "net", "before", "core", "after" })
        frame(W); frame(W)
        local a, b = W.reads.after[2], W.reads.before[2]
        check("U1 上游原樣：Mirage 之後的 OnTick 讀者讀到畫圖用的部位（重現 E2E 的 client=jacket_bulky）",
            a.text == W.render and a.fake == 2)
        check("U2 上游原樣：Mirage 之前的讀者讀到真清單", b.text == W.physical and b.fake == 0)
        check("U3 上游原樣：模型重建時橋開著", W.reads.model[2].text == W.render)
        check("U4 上游原樣：UI 繪製時已收橋", W.reads.ui[2].text == W.physical)
    end

    -- P1：補丁在 Mirage 之後載入（正式服順序），沒有 MSP_WardrobeBridgeFilter
    do
        local W = build({ "net", "before", "core", "after", "patch" })
        local okAll, calls = true, true
        for _ = 1, 5 do
            frame(W)
            local a = W.reads.after[W.frame]
            okAll = okAll and a.text == W.physical and a.fake == 0 and W.reads.before[W.frame].fake == 0
            calls = calls and W.calls == 1
        end
        check("P1a 補丁：Mirage 之後註冊的讀者每幀都讀到真清單", okAll)
        check("P1b 補丁：模型重建時橋照樣開著（幻化外觀不變）", W.reads.model[W.frame].text == W.render)
        check("P1c 補丁：UI 繪製時已收橋", W.reads.ui[W.frame].text == W.physical)
        check("P1d 補丁：上游每幀只呼叫一次", calls)
        local onTick = W.events.OnTick.handlers
        check("P1e 補丁：上游原註冊已拿掉，轉呼叫只掛一次且在最後",
            count(onTick, W.core.onAppearanceBeforeModelUpdate) == 0 and #onTick == 3 and
            W.env.MSP_WardrobeBridgeLast.installed())
        check("P1f 補丁：installed 只印一次", printedCount(W, "bridge last installed") == 1)
        check("P1g 補丁：之後每幀都移到最後", W.env.MSP_WardrobeBridgeLast.stats.frames == 4)
    end

    -- P2：UI 事件期間才 Add 的 OnTick 回呼（例：CleanUI 把背包動作延到下一個 OnTick）
    do
        local W0 = build({ "net", "core" })
        local W = build({ "net", "core", "patch" })
        local function ui(World) if World.frame == 3 then World.env.Events.OnTick.Add(World.reader("late-ui")) end end
        for _ = 1, 4 do frame(W0, { ui = ui }); frame(W, { ui = ui }) end
        check("P2a 上游原樣：UI 期間 Add 的回呼讀到複製品", W0.reads["late-ui"][3].fake == 2)
        check("P2b 補丁：UI 期間 Add 的回呼當幀就讀到真清單", W.reads["late-ui"][3].fake == 0 and W.reads["late-ui"][4].fake == 0)
    end

    -- P3：IsoWorld.update 期間（OnTickEvenPaused 之後：計時動作、OnPlayerUpdate）Add 的，當幀就讀到真清單
    do
        local W = build({ "net", "core", "patch" })
        local function world(World) if World.frame == 2 then World.env.Events.OnTick.Add(World.reader("late-world")) end end
        for _ = 1, 3 do frame(W, { world = world }) end
        check("P3 補丁：IsoWorld.update 期間 Add 的回呼當幀讀到真清單",
            W.reads["late-world"][2].fake == 0 and W.reads["late-world"][3].fake == 0)
    end

    -- P4：OnTick 分派途中由排在前面的回呼 Add 的，當幀就讀到真清單
    do
        local W = build({ "net", "core", "patch" })
        local added = false
        W.env.Events.OnTick.Add(function()
            if not added then added = true; W.env.Events.OnTick.Add(W.reader("late-tick")) end
        end)
        frame(W); frame(W)
        check("P4 補丁：分派途中 Add 的回呼當幀讀到真清單",
            W.reads["late-tick"][1].fake == 0 and W.reads["late-tick"][2].fake == 0)
    end

    -- P5：已知限制：當幀才 Add 的回呼在 OnTick 裡又 Add 的（第二層），那一幀排在開橋之後，下一幀起排到前面
    do
        local W = build({ "net", "core", "patch" })
        local function world(World)
            if World.frame ~= 2 then return end
            local x
            x = function()
                World.env.Events.OnTick.Remove(x)
                World.env.Events.OnTick.Add(World.reader("second"))
            end
            World.env.Events.OnTick.Add(x)
        end
        for _ = 1, 3 do frame(W, { world = world }) end
        check("P5 已知限制：第二層 Add 的回呼當幀讀到複製品、下一幀讀到真清單",
            W.reads.second[2].fake == 2 and W.reads.second[3].fake == 0)
    end

    -- P6：執行中才掛上的常駐回呼，每個 tick 排一個只跑一次的延後工作（例：CleanUI 把背包動作延到 OnTick）
    do
        local W = build({ "net", "core", "patch" })
        local function ui(World)
            if World.frame ~= 2 then return end
            World.env.Events.OnTick.Add(function()
                local y
                y = function()
                    World.env.Events.OnTick.Remove(y)
                    World.reader("deferred")()
                end
                World.env.Events.OnTick.Add(y)
            end)
        end
        for _ = 1, 4 do frame(W, { ui = ui }) end
        check("P6 補丁：常駐回呼每 tick 排的延後工作讀到真清單（每幀把 late 移到最後）",
            W.reads.deferred[2].fake == 0 and W.reads.deferred[3].fake == 0 and W.reads.deferred[4].fake == 0)
    end

    -- E：上游丟錯：opener 不殘留，下一幀照常（上游每幀一次、讀者讀到真清單）
    do
        local W = build({ "net", "core", "after", "patch" })
        frame(W)
        local n = #W.events.OnTick.handlers
        local clean = W.core.onCleanAppearanceTick
        W.core.onCleanAppearanceTick = function() clean(); error("boom") end
        frame(W)
        W.core.onCleanAppearanceTick = clean
        frame(W)
        check("E 上游丟錯：錯誤照原樣交給引擎、opener 不殘留、下一幀上游一次",
            W.errors == 1 and #W.events.OnTick.handlers == n and W.calls == 1 and W.reads.after[3].fake == 0)
    end

    -- Z：暫停（只有 OnTickEvenPaused）：清單不增長、上游不跑；恢復後照常
    do
        local W = build({ "net", "core", "after", "patch" })
        frame(W)
        local n = #W.events.OnTick.handlers
        for _ = 1, 5 do frame(W, { paused = true }) end
        local grew = #W.events.OnTick.handlers ~= n
        frame(W)
        check("Z 暫停幀：清單不增長，恢復後上游一次、讀者讀到真清單",
            not grew and W.calls == 1 and W.reads.after[W.frame].fake == 0)
    end

    -- F：和 MSP_WardrobeBridgeFilter 一起（兩種 client 載入順序）
    local function withFilter(name, order)
        local W = build(order)
        local calls = true
        for _ = 1, 4 do frame(W); calls = calls and W.calls == 1 end
        local onTick = W.events.OnTick.handlers
        local wrapper = W.core.MSP_bridgeFilterWrapper
        check(name .. "：濾網包裝已換上、OnTick 上只剩轉呼叫",
            type(wrapper) == "function" and W.core.onAppearanceBeforeModelUpdate == wrapper and count(onTick, wrapper) == 0)
        check(name .. "：上游每幀只呼叫一次", calls)
        check(name .. "：之後的讀者讀到真清單、模型照樣開橋",
            W.reads.after[W.frame].fake == 0 and W.reads.model[W.frame].text == W.render)
    end
    withFilter("F1 Mirage 先載入（正式服順序），濾網在檔案載入時裝", { "net", "core", "filter", "patch", "after" })
    withFilter("F2 本 MOD 的 client 檔早於 Mirage，濾網在 OnGameBoot 裝", { "net", "filter", "patch", "core", "after", "boot" })

    -- A：上游缺席：不註冊任何事件、不印 log
    do
        local W = build({ "patch" })
        local any = 0
        for _, ev in pairs(W.events) do any = any + #ev.handlers end
        check("A 上游缺席：零註冊、零 log", any == 0 and #W.printed == 0 and W.env.MSP_WardrobeBridgeLast == nil)
    end

    -- S：上游改了形狀（表在、OnTick 回呼不在）：印一次 NOT installed、拿掉自己、不動 OnTick
    do
        local W = build({ "net", "core", "after", "patch" }, { coreTransform = function(src)
            local out, n = src:gsub("Events%.OnTick%.Add%(MirageWardrobeCore%.onAppearanceBeforeModelUpdate%)", "")
            assert(n == 1, "找不到上游的 OnTick 註冊")
            return out .. "\nMirageWardrobeCore.onAppearanceBeforeModelUpdate = nil\n"
        end })
        local before = #W.events.OnTick.handlers
        frame(W); frame(W)
        check("S 形狀不符：NOT installed 一次、OnTickEvenPaused 拿掉自己、OnTick 不動",
            printedCount(W, "bridge last NOT installed") == 1 and #W.events.OnTickEvenPaused.handlers == 0 and
            #W.events.OnTick.handlers == before)
    end

    -- R：同一個 Lua 環境重複載入（debug 重載本檔）不疊
    do
        local W = build({ "net", "core", "patch", "patch-again", "after" })
        local calls = true
        for _ = 1, 3 do frame(W); calls = calls and W.calls == 1 end
        check("R 重複載入：OnTickEvenPaused 只一個、上游每幀一次", #W.events.OnTickEvenPaused.handlers == 1 and calls)
    end
end

suite()
local baseFail = fail
print(string.format("\n%d passed, %d failed", pass, fail))

if arg and arg[1] == "--mutants" then
    local MUTANTS = {
        { name = "不每幀移到最後", from = "        onTick.Remove(late)\n        onTick.Add(late)\n", to = "" },
        { name = "只 Add 不 Remove（每幀疊一個）", from = "        onTick.Remove(late)\n", to = "" },
        { name = "接手時不拿掉上游原註冊", from = "    onTick.Remove(upstream)\n", to = "" },
        { name = "接手時不掛轉呼叫", from = "    onTick.Add(late)\n    core.MSP", to = "    core.MSP" },
        { name = "沒有重複載入守衛", from = " or core.MSP_bridgeLastInstalled ~= nil", to = "" },
        { name = "opener 不拿掉自己", from = "        onTick.Remove(opener) -- 先拿掉自己：上游丟錯也不殘留\n", to = "" },
        { name = "late 直接開橋（不接力）", from = "late = function() onTick.Add(opener) end", to = "late = function(...) upstream(...) end" },
        { name = "opener 先呼叫上游才拿掉自己",
          from = "        onTick.Remove(opener) -- 先拿掉自己：上游丟錯也不殘留\n        upstream(...)\n",
          to = "        upstream(...)\n        onTick.Remove(opener)\n" },
        { name = "keepLast 掛在 OnTick", from = "evenPaused.Add(keepLast)", to = "onTick.Add(keepLast)" },
        { name = "NOT installed 時不拿掉自己", from = "        evenPaused.Remove(keepLast)\n", to = "" },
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
