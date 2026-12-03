-- 離線測試：Alice's Weapon Sling 切換沒穿著的背帶外觀（MSP_AliceSlingToggle 客戶端＋MSP_AliceSlingToggleServer 伺服器）。
-- 載入「未修改的」上游（本機 Steam 訂閱副本）alicesWeaponSling <不高於 42.22 的最大版本目錄>/media/lua/client/AliceWeaponSling_TextureToggle.lua，
-- 用上游自己的選單與換物品流程算出 16 種來源型別的目標型別，和伺服器補丁的 target 逐一比對（差分）。
-- 假引擎：右鍵選單（ISContextMenu addOption／getOptionFromName 的欄位，client/ISUI/ISContextMenu.lua:851-895；點選照 :66-70，
-- notAvailable 不能點、onSelect 收 target、param1…）、背包與袋子（AddItem 遇到相同 ID 回傳既有的，ItemContainer.java:515-524；
-- getCharacter 沿袋子往上找主人，:3327-3345）、instanceItem、send*、sendClientCommand、ISTimedActionQueue／ISClothingExtraAction、
-- copyClothingItem 換成假的。
--   lua scripts/test_alice_sling_toggle.lua             行為與邊界
--   lua scripts/test_alice_sling_toggle.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local ROOT = "D:/SteamLibrary/steamapps/workshop/content/108600/3775549570/mods/alicesWeaponSling/"
local MEDIA = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/"
local CLIENT = MEDIA .. "client/Patches/alicesWeaponSling/MSP_AliceSlingToggle.lua"
local SERVER = MEDIA .. "server/Patches/alicesWeaponSling/MSP_AliceSlingToggleServer.lua"
local VERSION = U.pick(ROOT)
local UPFILE = ROOT .. VERSION .. "/media/lua/client/AliceWeaponSling_TextureToggle.lua"
local UPSRC = U.readFile(UPFILE):gsub("\r\n", "\n")
local HIDE, SHOW = "Hide Sling Texture", "Show Sling Texture"
local NAMES = { "AliceWeaponSling", "AliceWeaponSlingAlt", "AliceWeaponSlingAlt2", "AliceWeaponSlingBack" }

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, active, side, sent, created, queued, nextId, translations, items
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
local function fire(name, ...) for _, fn in ipairs(handlers[name] or {}) do fn(...) end end
local function count(name) return #(handlers[name] or {}) end
function isClient() return side == "client" end
function isServer() return side == "server" end
function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
function getTextOrNull(key) return translations[key] end
function require() end
function instanceof(o, cls) return type(o) == "table" and o.class == cls end

-- owner：直接屬於哪個玩家（背包）；袋子的容器設 containingItem＝袋子
local function newContainer(owner)
    local c = { list = {}, owner = owner }
    function c:AddItem(it)
        for _, x in ipairs(self.list) do if x.id == it.id then return x end end
        if it.container then it.container:Remove(it) end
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
    -- 參數是 Java int：數字截成整數；不是數字當成找不到（補丁先擋掉，走不到這裡）
    function c:getItemWithIDRecursiv(id)
        if type(id) ~= "number" then return nil end
        id = id >= 0 and math.floor(id) or math.ceil(id)
        for _, x in ipairs(self.list) do
            if x.id == id then return x end
            if x.inner then
                local hit = x.inner:getItemWithIDRecursiv(id)
                if hit then return hit end
            end
        end
    end
    return c
end
local creatable, clashId
local function newItem(fullType)
    nextId = nextId + 1
    local it = { class = "InventoryItem", fullType = fullType, id = nextId, cond = 10, fav = false, color = "c", modData = {} }
    if clashId then it.id = clashId end
    function it:getFullType() return self.fullType end
    function it:getID() return self.id end
    function it:getContainer() return self.container end
    function it:getCondition() return self.cond end
    function it:setCondition(c) self.cond = c end
    function it:isFavorite() return self.fav end
    function it:setFavorite(f) self.fav = f end
    function it:getColor() return self.color end
    function it:setColor(c) self.color = c end
    function it:hasModData() return next(self.modData) ~= nil end
    function it:getModData() return self.modData end
    function it:copyModData(m) for k, v in pairs(m) do self.modData[k] = v end end
    items[it.id] = it
    return it
end
function instanceItem(fullType)
    if creatable and not creatable[fullType] then return nil end
    local it = newItem(fullType)
    created[#created + 1] = fullType
    return it
end
local function newPlayer(name)
    local p = { class = "IsoPlayer", worn = {}, modData = {} }
    p.inv = newContainer(p)
    function p:getUsername() return name end
    function p:getInventory() return self.inv end
    function p:getModData() return self.modData end
    function p:isEquippedClothing(it) return self.worn[it] == true end
    function p:getPrimaryHandItem() return self.primary end
    function p:getSecondaryHandItem() return self.secondary end
    return p
end
local player
function getSpecificPlayer() return player end
function sendRemoveItemFromContainer(c, it) sent[#sent + 1] = { "remove", c, it } end
function sendAddItemToContainer(c, it) sent[#sent + 1] = { "add", c, it } end
function sendClientCommand(p, module, command, args) sent[#sent + 1] = { "command", module, command, args } end
function copyClothingItem(old, new)
    new.cond, new.fav, new.color = old.cond, old.fav, old.color
    new:copyModData(old.modData)
    new.copiedFrom = old
end
ISTimedActionQueue = { add = function(a) queued[#queued + 1] = a end }
ISClothingExtraAction = { new = function(_, p, it, t) return { item = it, extra = t } end }

local function newContext()
    local ctx = { options = {} }
    function ctx:addOption(name, target, onSelect, param1, param2)
        local o = { name = name, target = target, onSelect = onSelect, param1 = param1, param2 = param2 }
        self.options[#self.options + 1] = o
        return o
    end
    function ctx:getOptionFromName(name)
        for _, o in ipairs(self.options) do if o.name == name then return o end end
    end
    return ctx
end
local function menu(item)
    local ctx = newContext()
    -- 背包畫面送的是堆疊表 { items = {…} }（上游 normalizeContextItems 也認這種）；假物品是 Lua 表，直接傳會被當成堆疊表
    fire("OnFillInventoryObjectContextMenu", 0, ctx, { { items = { item } } })
    return ctx
end
-- 照 ISContextMenu 點選：notAvailable 不能點
local function click(opt)
    if opt.notAvailable then return false end
    opt.onSelect(opt.target, opt.param1, opt.param2, opt.param3)
    return true
end
local function bagIn(p, container)
    local bag = newItem("Base.Bag_School")
    ;(container or p.inv):AddItem(bag)
    bag.inner = newContainer()
    bag.inner.containingItem = bag
    return bag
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

-- opts.side：client（MP 客戶端）、sp（單機）、server；opts.order＝"patchFirst"：補丁比上游先載入；opts.mods：啟用的 MOD
local function reset(opts)
    opts = opts or {}
    handlers, printed, sent, created, queued, nextId, translations, items = {}, {}, {}, {}, {}, 1000, opts.translations or {}, {}
    creatable, clashId = nil, nil
    active = opts.mods or { alicesWeaponSling = true, MinidoracatServerPatchFor42 = true }
    side = opts.side or "client"
    AliceWeaponSling, MSP_AliceSlingToggle, MSP_AliceSlingToggleServer = nil, nil, nil
    player = newPlayer("alice")
    if side == "server" then
        loadFile(SERVER)
    else
        if opts.order == "patchFirst" then loadFile(CLIENT) end
        if opts.upstream ~= false then assert(load(UPSRC, "@" .. UPFILE))() end
        if opts.order ~= "patchFirst" then loadFile(CLIENT) end
        fire("OnGameStart")
    end
end
local function give(p, fullType, container)
    local it = newItem(fullType)
    ;(container or p.inv):AddItem(it)
    return it
end
local function command(p, args) fire("OnClientCommand", "MinidoracatServerPatchFor42", "aliceSlingToggle", p, args) end

local function suite()
    -- 1. 前提（失敗＝上游改了，照 upstream.json 3775549570 的 recheck 重核）
    check("前提：上游選單文字鍵與英文備用字沒變",
        UPSRC:find('getTranslatedText("ContextMenu_AliceWeaponSling_HideTexture", "Hide Sling Texture"), playerObj, swapSlingTexture, item, false)', 1, true)
        and UPSRC:find('getTranslatedText("ContextMenu_AliceWeaponSling_ShowTexture", "Show Sling Texture"), playerObj, swapSlingTexture, item, true)', 1, true)
        and UPSRC:find('local PREF_KEY = "AliceWeaponSling_ShowTexture"', 1, true) ~= nil)
    check("前提：上游只在沒穿著時在客戶端換物品", UPSRC:find(
        "if playerObj:isEquippedClothing(item) then\n        ISTimedActionQueue.add(ISClothingExtraAction:new(playerObj, item, newFullType))\n    else\n        replaceUnwornItem(playerObj, item, newFullType)\n    end", 1, true) ~= nil)
    reset({ side = "sp" })
    local it = give(player, "AliceSlings.AliceWeaponSling")
    local opt = menu(it):getOptionFromName(HIDE)
    click(opt)
    check("前提：上游沒穿著的背帶在本機換物品、送刪除與新增", created[1] == "AliceSlings.AliceWeaponSling_Hidden" and #sent == 2
        and sent[1][1] == "remove" and sent[2][1] == "add" and #player.inv.list == 1 and player.modData.AliceWeaponSling_ShowTexture == false)

    -- 2. 差分：16 種來源型別，上游換成的型別＝伺服器補丁算的型別；反方向（上游不給選項）補丁不做
    local upstreamMap, ok16 = {}, true
    for _, module in ipairs({ "Base", "AliceSlings" }) do
        for _, name in ipairs(NAMES) do
            for _, suffix in ipairs({ "", "_Hidden" }) do
                reset({ side = "sp" })
                local src = module .. "." .. name .. suffix
                local item = give(player, src)
                local ctx = menu(item)
                local o = ctx:getOptionFromName(suffix == "" and HIDE or SHOW)
                if o then click(o) end
                upstreamMap[src] = { to = created[1], show = o and o.param2 }
                if not o or #ctx.options ~= 1 then ok16 = false end
            end
        end
    end
    reset({ side = "server" })
    local target = MSP_AliceSlingToggleServer.target
    local same, n = ok16, 0
    for src, u in pairs(upstreamMap) do
        n = n + 1
        if target(src, u.show) ~= u.to or u.to == nil or target(src, not u.show) ~= nil then same = false end
    end
    check("差分：16 種來源型別的目標型別和上游相同、反方向不做", same and n == 16)
    check("差分：不是背帶的型別回 nil", target("Base.Axe", true) == nil and target("Base.Axe", false) == nil
        and target("Other.AliceWeaponSling", false) == nil and target("AliceSlings.AliceWeaponSlingX", false) == nil)

    -- 3. MP 客戶端：選項換成補丁的，點選當下沒穿著就送指令，穿著就照上游
    for _, order in ipairs({ "after", "patchFirst" }) do
        reset({ order = order })
        it = give(player, "AliceSlings.AliceWeaponSling")
        opt = menu(it):getOptionFromName(HIDE)
        check(order .. "：選項動作換成補丁的、上游的放在 param3", opt and opt.onSelect == MSP_AliceSlingToggle.onSelect
            and type(opt.param3) == "function" and not opt.notAvailable)
        click(opt)
        check(order .. "：送一筆指令（物品 ID、隱藏），客戶端不動物品、寫偏好",
            #sent == 1 and sent[1][1] == "command" and sent[1][2] == "MinidoracatServerPatchFor42" and sent[1][3] == "aliceSlingToggle"
            and sent[1][4].id == it.id and sent[1][4].show == false and #created == 0 and #player.inv.list == 1
            and player.modData.AliceWeaponSling_ShowTexture == false)
    end
    reset()
    it = give(player, "AliceSlings.AliceWeaponSling_Hidden")
    opt = menu(it):getOptionFromName(SHOW)
    click(opt)
    check("顯示方向：送 show＝true、偏好 true", sent[1][4].show == true and player.modData.AliceWeaponSling_ShowTexture == true)
    reset()
    it = give(player, "AliceSlings.AliceWeaponSling")
    player.worn[it] = true
    opt = menu(it):getOptionFromName(HIDE)
    click(opt)
    check("穿著的：點選時照上游排原版 ISClothingExtraAction", opt.onSelect == MSP_AliceSlingToggle.onSelect and not opt.notAvailable
        and #queued == 1 and queued[1].extra == "AliceSlings.AliceWeaponSling_Hidden" and #sent == 0)
    reset()
    it = give(player, "AliceSlings.AliceWeaponSling")
    opt = menu(it):getOptionFromName(HIDE)
    player.worn[it] = true
    click(opt)
    check("選單開著時穿上：點選時照上游走穿著的路", #queued == 1 and #sent == 0 and #created == 0)
    reset()
    it = give(player, "AliceSlings.AliceWeaponSling")
    player.worn[it] = true
    opt = menu(it):getOptionFromName(HIDE)
    player.worn[it] = nil
    click(opt)
    check("選單開著時脫下：點選時送指令、客戶端不換物品", #queued == 0 and #sent == 1 and sent[1][1] == "command" and #created == 0)
    local where = {
        { "地上或箱子裡（不是自己的）", function() return give(player, "AliceSlings.AliceWeaponSling", newContainer()) end },
        { "在主手", function() local x = give(player, "AliceSlings.AliceWeaponSling") player.primary = x return x end },
        { "在副手", function() local x = give(player, "AliceSlings.AliceWeaponSling") player.secondary = x return x end },
        { "在找不到主人的袋子裡", function()
            local odd = bagIn(player)
            odd.inner.containingItem = nil
            return give(player, "AliceSlings.AliceWeaponSling", odd.inner)
        end },
    }
    for _, w in ipairs(where) do
        reset()
        it = w[2]()
        opt = menu(it):getOptionFromName(HIDE)
        local clicked = click(opt)
        opt.onSelect(opt.target, opt.param1, opt.param2, opt.param3)
        check("不能換：" .. w[1] .. "時選項不能點，直接呼叫也不送、不換、不寫偏好", opt.notAvailable == true and not clicked
            and #sent == 0 and #created == 0 and #queued == 0 and player.modData.AliceWeaponSling_ShowTexture == nil)
    end
    reset()
    local bag = bagIn(player)
    it = give(player, "AliceSlings.AliceWeaponSling", bag.inner)
    opt = menu(it):getOptionFromName(HIDE)
    click(opt)
    check("身上袋子裡的可以換：送指令", not opt.notAvailable and #sent == 1 and sent[1][4].id == it.id)
    reset({ translations = { ContextMenu_AliceWeaponSling_HideTexture = "隱藏背帶外觀" } })
    it = give(player, "AliceSlings.AliceWeaponSling")
    opt = menu(it):getOptionFromName("隱藏背帶外觀")
    check("有翻譯時用翻譯文字找選項", opt and opt.onSelect == MSP_AliceSlingToggle.onSelect)
    reset()
    MSP_AliceSlingToggle.enabled = false
    it = give(player, "AliceSlings.AliceWeaponSling")
    opt = menu(it):getOptionFromName(HIDE)
    check("enabled＝false（E2E 負對照）時照上游", opt.onSelect ~= MSP_AliceSlingToggle.onSelect and opt.param3 == nil)
    reset({ side = "sp" })
    check("單機不載入補丁", MSP_AliceSlingToggle == nil and count("OnFillInventoryObjectContextMenu") == 1)
    reset({ mods = { MinidoracatServerPatchFor42 = true }, upstream = false })
    check("上游沒啟用：不註冊事件", MSP_AliceSlingToggle == nil and count("OnGameStart") == 0)
    reset({ mods = { ["\\alicesWeaponSling"] = true } })
    check("認得 \\alicesWeaponSling 寫法", MSP_AliceSlingToggle ~= nil)
    reset({ upstream = false })
    it = give(player, "AliceSlings.AliceWeaponSling")
    local ctx = menu(it)
    check("上游沒加選項（例如 nattachments）：補丁不加選項", #ctx.options == 0)

    -- 4. 伺服器
    reset({ side = "server" })
    check("伺服器：註冊一個處理器、印一行 installed", count("OnClientCommand") == 1 and #printed == 1
        and printedMatching("[MinidoracatServerPatchFor42][alicesWeaponSling] sling toggle fix installed") == 1)
    it = give(player, "AliceSlings.AliceWeaponSling")
    it.cond, it.fav, it.modData.k = 7, true, "v"
    command(player, { id = it.id, show = false })
    local new = player.inv.list[1]
    check("伺服器：換成隱藏版、狀態照原版複製", #player.inv.list == 1 and new.fullType == "AliceSlings.AliceWeaponSling_Hidden"
        and new.cond == 7 and new.fav == true and new.modData.k == "v" and new.copiedFrom == it)
    check("伺服器：先新增新的、再刪除舊的（同一個背包）", #sent == 2 and sent[1][1] == "add" and sent[1][2] == player.inv
        and sent[1][3] == new and sent[2][1] == "remove" and sent[2][2] == player.inv and sent[2][3] == it)
    command(player, { id = new.id, show = true })
    check("伺服器：再切回可見版", player.inv.list[1].fullType == "AliceSlings.AliceWeaponSling" and #printed == 1)

    reset({ side = "server" })
    bag = bagIn(player)
    it = give(player, "Base.AliceWeaponSlingBack_Hidden", bag.inner)
    command(player, { id = it.id, show = true })
    check("伺服器：袋子裡的舊版背帶換成新版、送到袋子的容器", #bag.inner.list == 1
        and bag.inner.list[1].fullType == "AliceSlings.AliceWeaponSlingBack" and sent[1][2] == bag.inner and sent[2][2] == bag.inner
        and #player.inv.list == 1)

    reset({ side = "server" })
    it = give(player, "AliceSlings.AliceWeaponSling")
    clashId = it.id
    command(player, { id = it.id, show = false })
    check("伺服器：新物品加不進去（容器已有相同 ID）時不動舊的、不送", #sent == 0 and #player.inv.list == 1
        and player.inv.list[1] == it and it.container == player.inv and MSP_AliceSlingToggleServer.rejected.alice == 1)
    reset({ side = "server" })
    local odd = bagIn(player)
    odd.inner.containingItem = nil
    it = give(player, "AliceSlings.AliceWeaponSling", odd.inner)
    command(player, { id = it.id, show = false })
    check("伺服器拒絕：所在容器找不到主人是送的人", #sent == 0 and #created == 0 and odd.inner.list[1] == it
        and printedMatching("from alice: not carried by sender (1 total)") == 1)

    reset({ side = "server" })
    it = give(player, "AliceSlings.AliceWeaponSling")
    local bob = newPlayer("bob")
    local bobs = give(bob, "AliceSlings.AliceWeaponSling")
    local cases = {
        { "別人背包裡的物品", { id = bobs.id, show = false }, "item not in inventory" },
        { "id 不是數字", { id = tostring(it.id), show = false }, "bad arguments" },
        { "id 有小數", { id = it.id + 0.5, show = false }, "bad arguments" },
        { "show 不是 boolean", { id = it.id }, "bad arguments" },
    }
    for i, c in ipairs(cases) do
        command(player, c[2])
        check("伺服器拒絕：" .. c[1], #sent == 0 and #created == 0 and player.inv.list[1] == it and #bob.inv.list == 1
            and MSP_AliceSlingToggleServer.rejected.alice == i)
    end
    check("伺服器拒絕：第 1 次印出玩家與原因", printedMatching("from alice: item not in inventory (1 total)") == 1)
    command(player, nil)
    check("伺服器拒絕：args 不是表", #sent == 0 and MSP_AliceSlingToggleServer.rejected.alice == 5)
    local axe = give(player, "Base.Axe")
    command(player, { id = axe.id, show = false })
    check("伺服器拒絕：不是背帶", #sent == 0 and MSP_AliceSlingToggleServer.rejected.alice == 6)
    command(player, { id = it.id, show = true })
    check("伺服器：已經是要的外觀就不做、不算拒絕", #sent == 0 and MSP_AliceSlingToggleServer.rejected.alice == 6)
    player.worn[it] = true
    command(player, { id = it.id, show = false })
    check("伺服器拒絕：穿著的", #sent == 0 and MSP_AliceSlingToggleServer.rejected.alice == 7)
    player.worn[it], player.primary = nil, it
    command(player, { id = it.id, show = false })
    check("伺服器拒絕：在主手", #sent == 0 and MSP_AliceSlingToggleServer.rejected.alice == 8)
    player.primary, player.secondary = nil, it
    command(player, { id = it.id, show = false })
    check("伺服器拒絕：在副手", #sent == 0 and MSP_AliceSlingToggleServer.rejected.alice == 9)
    player.secondary = nil
    creatable = {}
    command(player, { id = it.id, show = false })
    check("伺服器拒絕：目標物品生不出來", #sent == 0 and player.inv.list[1] == it and MSP_AliceSlingToggleServer.rejected.alice == 10)
    check("節流：10 次拒絕只印第 1、10 次", #printed == 3 and printedMatching("(10 total)") == 1)
    fire("OnClientCommand", "other", "aliceSlingToggle", player, { id = it.id, show = false })
    check("伺服器：別的模組不理", #sent == 0 and MSP_AliceSlingToggleServer.rejected.alice == 10)

    reset({ side = "server", mods = { MinidoracatServerPatchFor42 = true } })
    check("伺服器：上游沒啟用時不註冊、不印 log", count("OnClientCommand") == 0 and #printed == 0)
    reset({ side = "client" })
    loadFile(SERVER)
    check("伺服器檔在客戶端不載入", MSP_AliceSlingToggleServer == nil and count("OnClientCommand") == 0)
end

rawPrint("== Alice's Weapon Sling 切換沒穿著的背帶外觀（上游 " .. VERSION .. "）")
suite()

if arg and arg[1] == "--mutants" then
    local mutants = {
        { CLIENT, "穿著的也送指令", "    if playerObj:isEquippedClothing(item) then return upstream(playerObj, item, showTexture) end\n", "" },
        { CLIENT, "開選單時就決定", "and type(opt.onSelect) == \"function\" and opt.onSelect ~= onSelect then",
            "and type(opt.onSelect) == \"function\" and opt.onSelect ~= onSelect and not playerObj:isEquippedClothing(item) then" },
        { CLIENT, "不能換時選單照樣能點", "then opt.notAvailable = true end", "then end" },
        { CLIENT, "點選時不再檢查", "    if not canSend(playerObj, item) then return end\n", "" },
        { CLIENT, "客戶端不看容器主人", "container ~= nil and container:getCharacter() == playerObj\n", "container ~= nil\n" },
        { CLIENT, "客戶端不檢查手上", "\n        and playerObj:getPrimaryHandItem() ~= item and playerObj:getSecondaryHandItem() ~= item", "" },
        { CLIENT, "單機也換", "if not isClient() or MSP_AliceSlingToggle then return end", "if isServer() or MSP_AliceSlingToggle then return end" },
        { CLIENT, "載入時就註冊（排在上游前面）", "Events.OnGameStart.Add(function() Events.OnFillInventoryObjectContextMenu.Add(onFill) end)",
            "Events.OnFillInventoryObjectContextMenu.Add(onFill)" },
        { CLIENT, "不寫偏好", "    playerObj:getModData()[PREF_KEY] = showTexture == true\n", "" },
        { CLIENT, "不看 enabled", "    if not MSP_AliceSlingToggle.enabled then return end\n", "" },
        { CLIENT, "不用翻譯文字", "getTextOrNull(label[1]) or label[2]", "label[2]" },
        { CLIENT, "客戶端不檢查上游啟用", 'if not (mods:contains("alicesWeaponSling") or mods:contains("\\\\alicesWeaponSling")) then return end', "" },
        { SERVER, "不檢查穿著", '    if player:isEquippedClothing(item) then return reject(player, "worn") end\n', "" },
        { SERVER, "不檢查手上", '    if player:getPrimaryHandItem() == item or player:getSecondaryHandItem() == item then return reject(player, "in hands") end\n', "" },
        { SERVER, "不送新增", "    sendAddItemToContainer(container, newItem)\n", "" },
        { SERVER, "不送刪除", "    sendRemoveItemFromContainer(container, item)\n", "" },
        { SERVER, "不看 AddItem 的回傳", '    if container:AddItem(newItem) ~= newItem then return reject(player, "could not add " .. to) end\n',
            "    container:AddItem(newItem)\n" },
        { SERVER, "不檢查容器主人", '    if container == nil or container:getCharacter() ~= player then return reject(player, "not carried by sender") end\n',
            "" },
        { SERVER, "不複製狀態", "    copyClothingItem(item, newItem)\n", "" },
        { SERVER, "不限送出者背包", "player:getInventory():getItemWithIDRecursiv(args.id)", "ALL_ITEMS[args.id]" },
        { SERVER, "方向反了", "show ~= hidden", "show == hidden" },
        { SERVER, "不檢查參數型別", ' or type(args.show) ~= "boolean"', "" },
        { SERVER, "不檢查整數", " or args.id ~= math.floor(args.id)", "" },
        { SERVER, "已經是要的外觀也算拒絕", "    if to == nil then return end", '    if to == nil then return reject(player, "same") end' },
        { SERVER, "log 不節流", "if isPowerOfTen(n) then", "if true then" },
        { SERVER, "伺服器不檢查上游啟用", 'if not (mods:contains("alicesWeaponSling") or mods:contains("\\\\alicesWeaponSling")) then return end', "" },
        { SERVER, "伺服器檔在客戶端也載入", "if not isServer() or MSP_AliceSlingToggleServer then return end", "if MSP_AliceSlingToggleServer then return end" },
    }
    rawPrint("== 突變")
    local survived = 0
    for _, m in ipairs(mutants) do
        MUTATION = { m[1], m[3], m[4] }
        ALL_ITEMS = setmetatable({}, { __index = function(_, id) return items[id] end })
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
