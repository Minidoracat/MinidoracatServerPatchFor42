--[[
MSP_MachineryCommandGuard — Machinery 機器指令的伺服器端驗證（機器狀態與樓層）

【上游】[B42] Machinery（Workshop 3780027195，mod id Machinery；42.22.2 載入 `42/`）。upstream.json 有登記；
上游宣告 On Lockdown，repo 不留上游快照。

【缺陷】伺服器入口 shared/Machinery/Service.lua 的 Service.execute（:1449-1470，server/Machinery/ServerCommands.lua:12 呼叫）
缺少伺服器端驗證：機器狀態（getState，:349-389）與距離檢查（isPlayerNear，:489-491）。細節不寫在公開檔。
每一種 Machinery 機器都受影響，與本 repo 的 MSP_MachineryWorldGrinder 無關。
另有部分地圖金屬帶鋸搬動後變成原版工作站，Machinery 不再辨識，已裝零件會遺失。

【修法】伺服器在 GlobalModData（tag MSP_MachineryCommandGuard）記每台機器的狀態。執行 Machinery 指令、搬動與旋轉機器時
以這份紀錄為準，物件與機器物品 modData 裡的狀態只當鏡像；另外擋掉和機器不在同一層的指令（回上游的距離錯誤
IGUI_Machinery_Error_TooFar）。換掉的函式：Machinery.Service.execute、ISMoveableSpriteProps 的 pickUpMoveableInternal、
pickUpMoveable、placeMoveableInternal、placeMoveable、rotateMoveable，以及 ISBuildIsoEntity.setInfo；另註冊
MapObjects.OnLoadWithSprite（Machinery 登記的圖塊，優先度 3）、LoadChunk、OnObjectAboutToBeRemoved、OnReceiveGlobalModData、
EveryOneMinute。判斷規則與理由寫在本 repo 不公開的維護文件。
有零件的地圖金屬帶鋸若搬動後會變成原版工作站，移除前先提示拆件。
每個玩家每種事件第 1、10、100…次各印一行；搬動殘留另記類別和筆數，不印客戶端送的字串。

【為什麼不改上游】上游宣告 On Lockdown（不得修改、重新打包或散布其檔案）。本補丁不含上游內容，只在執行期換表上的函式。

【軟依賴】不 require 上游。不是伺服器、或 getActivatedMods() 沒有 Machinery（含 `\` 前綴寫法）就直接 return：
不註冊事件、不印 log、不設全域。只在 isServer() 安裝：單機沒有其他玩家，不包。
裝在 OnInitGlobalModData（GlobalModData 載入之後、伺服器載入區塊之前，IsoWorld.java:2022、:2080）。
要包的函式或 MapObjects.OnLoadWithSprite 有一個不對就印 NOT installed，什麼都不換（上游原樣）。

【E2E】MSP_MachineryCommandGuard.original 是被包的七個函式（欄位名＝表上的函式名；execute 在 Machinery.Service，
setInfo 在 ISBuildIsoEntity，其他在 ISMoveableSpriteProps）；負對照把它們放回。store 是紀錄表（obj 以「x,y,z,機器 id」、
item 以物品 ID 為鍵，item 的值是紀錄的串列；chunk 記載入過的區塊），counts 以「事件|帳號」為鍵記次數（沒有玩家時帳號是空字串），
loadSprites／unresolved 是登記的圖塊數與找不到的 Machinery entity 腳本數。

【上游更新時要重核】見 upstream.json Machinery 一筆的 recheck；離線測試 scripts/test_machinery_command_guard.lua 的「前提」FAIL＝上游或原版改了。
]]

local PREFIX = "[MinidoracatServerPatchFor42][Machinery]"
local TAG = "MSP_MachineryCommandGuard"
-- 同圖塊、同優先度的註冊會互相蓋掉（MapObjects.java:148-151）：5 是 Arcadia 補丁、1 是槍架補丁
local LOAD_PRIORITY = 3
-- 心跳每遊戲分鐘一次；裝補丁時和存檔的世界時間差超過這麼多，表示中間有一段沒有補丁，紀錄作廢
local STALE_HOURS = 1
-- 區塊 8×8 格（IsoChunk.java:3800-3801）；載入過的區塊每 32×32 個記成一串 1024 字元的 0／1
local CHUNK, REGION = 8, 32

if not isServer() then return end
local mods = getActivatedMods()
if not (mods:contains("Machinery") or mods:contains("\\Machinery")) then return end

-- Kahlua 數字都是 double，用乘法找 10 的次方，不靠 tostring 的格式
local function isPowerOfTen(n)
    local p = 1
    while p < n do p = p * 10 end
    return p == n
end

local function same(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, v in pairs(a) do
        if not same(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

-- 沒有狀態，或只有 machineId 和空的 parts（上游 getState(create) 建的空狀態）
local function blank(s)
    if not s then return true end
    for k, v in pairs(s) do
        if k == "parts" then
            if type(v) ~= "table" then return false end
            for _ in pairs(v) do return false end -- Kahlua 沒有 next
        elseif k ~= "machineId" then
            return false
        end
    end
    return true
end

-- 這四張圖塊放下時若沒有元件，原版會建 MetalBandsaw，Machinery 只認 MachineryMetalBandsaw。
local worldSaw = { industry_02_264 = true, industry_02_265 = true, industry_02_266 = true, industry_02_267 = true }

local function needsRemoval(o, machine, rec)
    if machine.id ~= "metalBandsaw" or not rec or type(rec.parts) ~= "table" then return false end
    if type(rec.parts.bandsawBlade) ~= "table" and type(rec.parts.lubricant) ~= "table" then return false end
    local sprite = o:getSprite()
    return sprite and worldSaw[sprite:getName()] and not o:hasComponents()
end

local function residualCounts(queue, head)
    local empty, parts, stock, other = 0, 0, 0, 0
    for i = head, #queue do
        local r = queue[i]
        if blank(r) then
            empty = empty + 1
        else
            local hasParts = false
            if type(r.parts) == "table" then
                for _, part in pairs(r.parts) do
                    if type(part) == "table" then hasParts = true; break end
                end
            end
            local hasStock = (type(r.drumUnits) == "number" and r.drumUnits > 0)
                or (type(r.propaneUnits) == "number" and r.propaneUnits > 0)
            if hasParts then parts = parts + 1 end
            if hasStock then stock = stock + 1 end
            if not hasParts and not hasStock then other = other + 1 end
        end
    end
    return " empty=" .. empty .. " parts=" .. parts .. " stock=" .. stock .. " other=" .. other
end

local function install()
    local S = Machinery and Machinery.Service
    local R = Machinery and Machinery.Registry
    local P = ISMoveableSpriteProps
    local B = ISBuildIsoEntity
    if MSP_MachineryCommandGuard then return end
    if type(S) ~= "table" or type(R) ~= "table" or type(P) ~= "table" or type(B) ~= "table"
        or type(S.execute) ~= "function" or type(S.getState) ~= "function" or type(S.getObjectFromArgs) ~= "function"
        or type(S.isPlayerNear) ~= "function" or type(S.MOD_DATA_KEY) ~= "string" or type(R.getForEntity) ~= "function"
        or type(R.spriteToMachine) ~= "table" or type(R.entityToMachine) ~= "table"
        or type(P.pickUpMoveableInternal) ~= "function" or type(P.pickUpMoveable) ~= "function"
        or type(P.placeMoveableInternal) ~= "function" or type(P.placeMoveable) ~= "function"
        or type(P.rotateMoveable) ~= "function" or type(P.getSpriteGridInfo) ~= "function" or type(B.setInfo) ~= "function"
        or not (MapObjects and MapObjects.OnLoadWithSprite) or not (ComponentType and ComponentType.SpriteConfig) then
        print(PREFIX .. " command guard NOT installed: Machinery.Service, Machinery.Registry, ISMoveableSpriteProps,"
            .. " ISBuildIsoEntity or MapObjects is not what this patch expects; re-check upstream.json recheck notes")
        return
    end
    local KEY = S.MOD_DATA_KEY

    local store = ModData.getOrCreate(TAG)
    if type(store.obj) ~= "table" then store.obj = {} end
    if type(store.item) ~= "table" then store.item = {} end
    if type(store.chunk) ~= "table" then store.chunk = {} end
    local now = getGameTime():getWorldAgeHours()
    -- seen 不是數字＝表被別人動過，和中間沒有補丁一樣作廢
    if store.seen ~= nil and (type(store.seen) ~= "number" or math.abs(now - store.seen) > STALE_HOURS) then
        store.obj, store.item, store.chunk = {}, {}, {}
        print(PREFIX .. " command guard records were not kept while the world ran on, starting over")
    end
    store.seen = now

    local G = { original = {}, wrapper = {}, counts = {}, store = store }
    local O = G.original

    local function note(player, kind, text)
        local name = player and tostring(player:getUsername())
        local k = kind .. "|" .. (name or "")
        local n = (G.counts[k] or 0) + 1
        G.counts[k] = n
        if isPowerOfTen(n) then
            print(PREFIX .. " command guard " .. text .. (name and (" for " .. name) or "") .. " (" .. n .. " total)")
        end
    end

    local function keyOf(o, m)
        local sq = o:getSquare()
        return sq and (sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ() .. "," .. m.id) or nil
    end

    -- movableData 不是表時當沒有狀態：上游 getState 不建表時會在這裡丟錯（Service.lua:355-356）
    local function stateOf(o, m)
        if type(o:getModData().movableData) ~= "table" then return nil end
        return S.getState(o, m, false)
    end

    -- 紀錄是 copyTable 的複本或 false（沒有狀態，含上游 getState(create) 建的空狀態）；nil 是還沒記過
    local function snapshot(o, m)
        local s = stateOf(o, m)
        return s and not blank(s) and copyTable(s) or false
    end

    -- movableData 不是表時整個換掉（rec 是 false 就拿掉）：上游 getState 不建表時會在那裡丟錯（Service.lua:355-356）
    local function write(o, rec)
        local md = o:getModData()
        if type(md.movableData) ~= "table" then md.movableData = rec and {} or nil end
        if md.movableData then md.movableData[KEY] = rec and copyTable(rec) or nil end
    end

    -- 紀錄照上游同一套修整（getState）再比：上游改了零件定義後，物件上修整過的狀態不會被當成改過
    local function normalize(rec, m)
        local md = { movableData = { [KEY] = copyTable(rec) } }
        return S.getState({ getModData = function() return md end }, m, false)
    end

    local function matches(o, m, rec)
        local mv = o:getModData().movableData
        if mv ~= nil and type(mv) ~= "table" then return false end
        local cur = stateOf(o, m)
        if blank(rec) then return blank(cur) end
        return cur ~= nil and same(cur, normalize(rec, m))
    end

    -- 機器該有的紀錄；還沒記過的記成沒有狀態，不照物件收下。物件和紀錄不同就寫回紀錄（send 時同步給客戶端）
    local function resolve(o, m, key, player, send)
        local rec = store.obj[key]
        local kind, text = "state", "restored recorded state at "
        if rec == nil then
            rec, kind, text = false, "unrecorded", "ignored unrecorded state at "
            store.obj[key] = false
        end
        if not matches(o, m, rec) then
            write(o, rec)
            if send then o:transmitModData() end
            note(player, kind, text .. key)
        end
        return rec
    end

    O.execute = S.execute
    G.wrapper.execute = function(player, command, args)
        local object = S.getObjectFromArgs(args)
        local machine = object and R.getForEntity(object)
        local key = machine and player and keyOf(object, machine)
        if not key then return O.execute(player, command, args) end
        if math.floor(player:getZ()) ~= object:getSquare():getZ() then
            note(player, "floor", "rejected a command from another floor at " .. key)
            return false, "IGUI_Machinery_Error_TooFar"
        end
        -- 上游的距離與車內檢查不過時交給上游回錯誤，紀錄與物件都不動
        if not S.isPlayerNear(player, object) then return O.execute(player, command, args) end
        resolve(object, machine, key, player, true)
        -- Kahlua 的 pcall 失敗回 false、訊息、堆疊（patches.md）
        local ok, a, b, c, d = pcall(O.execute, player, command, args)
        store.obj[key] = snapshot(object, machine)
        if not ok then error(a, b or 0) end
        return a, b, c, d
    end

    -- 載入時記一份：Machinery 的圖塊表（地圖上的機器）加上各 entity 腳本 SpriteConfig 的全部圖塊（做出來、放下的機器）
    local names, listed, unresolved = {}, {}, 0
    local function list(name)
        if type(name) == "string" and name ~= "" and not listed[name] then
            listed[name] = true
            names[#names + 1] = name
        end
    end
    for name in pairs(R.spriteToMachine) do list(name) end
    local found = {}
    local scripts = getScriptManager():getAllGameEntities()
    for i = 0, scripts:size() - 1 do
        local script = scripts:get(i)
        local name = script:getName()
        if R.entityToMachine[name] then
            found[name] = true
            local config = script:getComponentScriptFor(ComponentType.SpriteConfig)
            local tiles = config and config:getAllTileNames()
            if tiles then
                for t = 0, tiles:size() - 1 do list(tiles:get(t)) end
            end
        end
    end
    for name in pairs(R.entityToMachine) do
        if not found[name] then unresolved = unresolved + 1 end
    end

    -- 不是機器、圖塊卻在上面的表（例：地圖上只有圖塊的車床錨點）：物品沒有元件時原版放下會照圖塊建 entity（ISMoveableSpriteProps.lua:2529-2533），
    -- 放下後就是機器
    local function machineTile(o)
        local spr = o:getSprite()
        local name = spr and spr:getName()
        return name ~= nil and listed[name] == true
    end

    -- 物品上帶的機器狀態（沒有紀錄時才用）
    local function legacy(item)
        local md = item:getModData()
        if type(md[TAG]) == "table" then
            local out = {}
            for i, r in ipairs(md[TAG]) do out[i] = type(r) == "table" and copyTable(r) or false end
            return out
        end
        local st = type(md.movableData) == "table" and md.movableData[KEY]
        if type(st) ~= "table" and type(md.modData) == "table" and type(md.modData.movableData) == "table" then
            st = md.modData.movableData[KEY]
        end
        return type(st) == "table" and { copyTable(st) } or nil
    end

    -- 換成不含機器狀態的複本、不改原本的表：放下時原版把物品上的表直接放進物件（ISMoveableSpriteProps.lua:1346-1348、:2427-2436）
    local function clearMirror(item)
        local md = item:getModData()
        md[TAG] = nil
        local function drop(t)
            local mv = t.movableData
            if type(mv) == "table" and mv[KEY] ~= nil then
                mv = copyTable(mv)
                mv[KEY] = nil
                t.movableData = mv
            end
        end
        drop(md)
        if type(md.modData) == "table" then drop(md.modData) end
    end

    -- 搬動暫存：pre 是多格拿起前的紀錄，queue／head 是待放紀錄，used 是已放成的真物品。
    -- turn／blocked 配對單格旋轉的拿起與放下；action、unmatched、last 只供殘留診斷。呼叫結束（含出錯）就丟掉。
    local scope = nil
    local function finish(s)
        -- 放下後物品還在（多格單一物品從地上拿來放時原版只從背包移除，ISMoveableSpriteProps.lua:1599、:2041）：
        -- 留空紀錄、拿掉物品上的鏡像，不能變成沒記過
        if not s.used then return end
        for id, item in pairs(s.used) do
            if item:getContainer() or item:getWorldItem() then
                store.item[id] = {}
                clearMirror(item)
            else
                store.item[id] = nil
            end
        end
    end
    local function run(s, fn, ...)
        local prev = scope
        scope = s
        local ok, a, b = pcall(fn, ...)
        scope = prev
        finish(s)
        if s.queue and s.queue[s.head] ~= nil then
            local left = #s.queue - s.head + 1
            local obj = s.unmatched or s.last
            local sprite = obj and obj:getSprite()
            local tile = sprite and sprite:getName()
            local script = obj and obj:getEntityScript()
            local name = script and script:getName()
            print(PREFIX .. " command guard dropped " .. left .. " machine records left over from one move"
                .. " action=" .. (s.rotate and "rotate" or s.action or "place")
                .. " sprite=" .. (listed[tile] and tile or (tile and "other" or "none"))
                .. " entity=" .. ((name == "MetalBandsaw" or found[name]) and name or (name and "other" or "none"))
                .. " queued=" .. #s.queue .. " used=" .. (s.head - 1) .. " remaining=" .. left
                .. residualCounts(s.queue, s.head))
        end
        if not ok then error(a, b or 0) end
        return a
    end

    O.pickUpMoveableInternal = P.pickUpMoveableInternal
    G.wrapper.pickUpMoveableInternal = function(self, character, square, object, sprInstance, spriteName, createItem, ...)
        local s = scope
        local pre = s and s.pre and object and s.pre[object]
        local key, rec, tracked
        if pre then
            key, rec, tracked = pre.key, pre.rec, true
        elseif object and not sprInstance then
            local machine = R.getForEntity(object)
            key = machine and keyOf(object, machine)
            if key then
                rec, tracked = resolve(object, machine, key, character, true), true
                if needsRemoval(object, machine, rec) then
                    if s and s.turn then s.blocked = true end
                    -- 上游用 outcomeKey 顯示本機語言的紅字，不送聊天訊息。
                    if instanceof(character, "IsoPlayer") then
                        sendServerCommand(character, "Machinery", "result", {
                            ok = true, outcomeKey = "IGUI_MSP_RemoveBandsawParts"
                        })
                    end
                    return
                end
            else
                rec, tracked = false, machineTile(object)
            end
        end
        -- 原版移除物件時會觸發別的程式（移除事件）：它們再搬東西時不能用到這一次的暫存
        scope = nil
        local item = O.pickUpMoveableInternal(self, character, square, object, sprInstance, spriteName, createItem, ...)
        scope = s
        if tracked and object:getObjectIndex() == -1 then
            -- 用拿起前的鍵刪：原版先把元件移到物品才移除物件（:1383），移除事件裡不一定認得出機器
            if key then store.obj[key] = nil end
            if not createItem then
                if s and s.collect then s.collect[#s.collect + 1] = rec end
            -- 拿起時摔壞的物品不在任何容器、也不在地上：紀錄跟著作廢（:1388-1431）
            elseif item and (item:getContainer() or item:getWorldItem()) then
                store.item[item:getID()] = { rec }
                if not key then clearMirror(item) end
            end
        elseif key and store.obj[key] == nil then
            -- 移除事件已經刪了紀錄、物件卻還在（原版沒移除）：放回
            store.obj[key] = rec
        end
        return item
    end

    -- 多格拿起：專用服移除第一格時整組一起移除、各格先觸發移除事件（IsoGridSquare.java:5937-5952），
    -- 輪到後面幾格時紀錄已經刪了，所以拿起前先記下每一格。拿成單一物品（isForceSingleItem）時原版用錨點圖塊建一件放進背包
    -- （:1284-1295），各格的紀錄照格序掛在那一件
    O.pickUpMoveable = P.pickUpMoveable
    G.wrapper.pickUpMoveable = function(self, character, square, createItem, ...)
        if not (self.isMultiSprite and instanceof(square, "IsoGridSquare")) then
            return O.pickUpMoveable(self, character, square, createItem, ...)
        end
        -- getSpriteGridInfo 回原版共用的快取表，只在呼叫原版前讀
        local grid = self:getSpriteGridInfo(square, true)
        local pre, any = {}, false
        for _, member in ipairs(grid or {}) do
            local o = member.object
            if o and not member.sprInstance then
                local machine = R.getForEntity(o)
                local key = machine and keyOf(o, machine)
                if key then
                    pre[o] = { key = key, rec = resolve(o, machine, key, character, true) }
                    any = true
                elseif machineTile(o) then
                    -- 放下後會變成機器的格也照格序記一筆（沒有狀態），不然後面各格的紀錄會錯開一格
                    pre[o] = { rec = false }
                    any = true
                end
            end
        end
        if not any then return O.pickUpMoveable(self, character, square, createItem, ...) end
        if scope and scope.collect then
            scope.pre = pre
            return O.pickUpMoveable(self, character, square, createItem, ...)
        end
        local spriteGrid = self.isForceSingleItem and self.sprite and self.sprite:getSpriteGrid()
        local anchor = spriteGrid and spriteGrid:getAnchorSprite()
        anchor = anchor and anchor:getName()
        local inv = createItem and anchor and instanceof(character, "IsoGameCharacter") and character:getInventory()
        local known = {}
        if inv then
            local list = inv:getItems()
            for i = 0, list:size() - 1 do known[list:get(i):getID()] = true end
        end
        local s = { pre = pre, collect = {} }
        local items = run(s, O.pickUpMoveable, self, character, square, createItem, ...)
        if inv then
            local list, found, extra = inv:getItems(), nil, false
            for i = 0, list:size() - 1 do
                local it = list:get(i)
                if not known[it:getID()] and instanceof(it, "Moveable") and it:getWorldSprite() == anchor then
                    extra = found ~= nil
                    found = it
                end
            end
            if found and not extra then
                store.item[found:getID()] = s.collect
                -- 原版拿起時把錨點的 modData 存到物品（:1290-1293）：先拿掉，再寫鏡像（movableData 是第一筆有狀態的紀錄，
                -- 同客戶端 MoveableState 寫的；TAG 是整串），紀錄作廢時照它收下。
                -- 都沒有狀態時不寫：物品沒有 movableData 時原版放下會把物品 modData 的每個鍵抄到物件（:2427-2436）
                clearMirror(found)
                for _, r in ipairs(s.collect) do
                    if not blank(r) then
                        write(found, r)
                        found:getModData()[TAG] = copyTable(s.collect)
                        break
                    end
                end
            elseif found then
                print(PREFIX .. " command guard could not tell which new item holds a picked-up machine; its records were dropped")
            end
        end
        return items
    end

    -- 放下：真物品的紀錄（沒有紀錄時用物品上的鏡像）排進 queue，機器格照格序一格拿一筆；多格單一物品只有錨點拿到真物品，
    -- 其他格是新建的空物品（:2033-2038），錨點不一定是機器圖塊（地圖上只有圖塊的車床 W／E 向，MoveableProps.lua:134-139）
    O.placeMoveableInternal = P.placeMoveableInternal
    G.wrapper.placeMoveableInternal = function(self, character, square, item, ...)
        local s = scope
        local own = not (s and s.queue)
        if own then s = { queue = {}, head = 1, used = {} } end
        local id, from
        if item and not s.rotate then
            id = item:getID()
            local bundle, adopt = store.item[id], false
            if bundle == nil then bundle, adopt = legacy(item), true end
            if bundle then
                s.queue, s.head, s.adopt, from = bundle, 1, adopt, item
                s.unmatched = nil
            end
        end
        -- 原版放下時會觸發別的程式（加入物件的事件）：它們再搬東西時不能用到這一次的暫存
        local saved = scope
        scope = nil
        local obj = O.placeMoveableInternal(self, character, square, item, ...)
        scope = saved
        if from then
            -- 原版沒放成：紀錄留在物品，這一次後面的格也不拿它的紀錄
            if obj then s.used[id] = from else s.queue, s.head = {}, 1 end
        end
        if obj then
            s.last = obj
            local machine = R.getForEntity(obj)
            local key = machine and keyOf(obj, machine)
            if key then
                local rec = s.queue[s.head]
                if rec == nil then
                    rec = false
                else
                    s.head = s.head + 1
                    if s.adopt then
                        rec = rec and normalize(rec, machine) or false
                        if blank(rec) then rec = false else note(character, "adopt", "adopted unrecorded state at " .. key) end
                    end
                end
                store.obj[key] = rec
                if not matches(obj, machine, rec) then
                    write(obj, rec)
                    obj:transmitModData()
                end
            else
                if not s.unmatched and s.queue[s.head] ~= nil then s.unmatched = obj end
                local mv = obj:getModData().movableData
                if type(mv) == "table" and mv[KEY] ~= nil then
                    mv[KEY] = nil
                    obj:transmitModData()
                end
            end
        end
        -- 原版丟錯時不到這裡：物品的紀錄留著
        if own then finish(s) end
        return obj
    end

    -- 每次都開自己的暫存：原版放下時觸發的別的程式再放東西，不會用到外層的 queue
    O.placeMoveable = P.placeMoveable
    G.wrapper.placeMoveable = function(self, ...)
        local turning = scope and scope.turn == self
        -- 單格旋轉即使沒拿起也會接著放下（:2899-2900），不能讓原版拿走背包裡的另一台。
        if turning and scope.blocked then return end
        return run({ queue = {}, head = 1, used = {}, action = turning and "rotate" or "place" }, O.placeMoveable, self, ...)
    end

    -- 單格旋轉：原版經背包放回，用目標方向的 self 辨認同次旋轉。
    -- 多格旋轉：原版拿起不建物品、照格序把暫時物品逐格放回（:2889-2896）；紀錄跟著走，不看暫時物品上的內容
    O.rotateMoveable = P.rotateMoveable
    G.wrapper.rotateMoveable = function(self, ...)
        if not self.isMultiSprite then return run({ turn = self }, O.rotateMoveable, self, ...) end
        local list = {}
        return run({ rotate = true, collect = list, queue = list, head = 1 }, O.rotateMoveable, self, ...)
    end

    -- 做出來的機器（不觸發 OnObjectAdded，Machinery 也沒有 OnCreate）：記成當下狀態，蓋掉同一格以前留下的紀錄
    O.setInfo = B.setInfo
    G.wrapper.setInfo = function(self, square, north, sprite, ...)
        local r = O.setInfo(self, square, north, sprite, ...)
        local objects = square and square:getObjects()
        for i = (objects and objects:size() or 0) - 1, 0, -1 do
            local o = objects:get(i)
            local spr = o:getSprite()
            if spr and spr:getName() == sprite then
                local machine = R.getForEntity(o)
                local key = machine and keyOf(o, machine)
                if key then store.obj[key] = snapshot(o, machine) end
                break
            end
        end
        return r
    end

    -- 載入過的區塊：LoadChunk 在 MapObjects 的載入函式之後觸發（IsoChunk.java:3828、:3968）。
    -- IsoChunk 沒有 Lua 讀得到的 wx/wy，取區塊裡任一格的座標（同 Patches/MSP_ChunkSquareDispatch.lua 的 anySquare）
    local ZEROS = string.rep("0", REGION * REGION)
    local function slot(x, y)
        local wx, wy = math.floor(x / CHUNK), math.floor(y / CHUNK)
        return math.floor(wx / REGION) .. "," .. math.floor(wy / REGION), (wy % REGION) * REGION + wx % REGION + 1
    end
    local function seenChunk(x, y)
        local k, i = slot(x, y)
        local marks = store.chunk[k]
        return type(marks) == "string" and marks:sub(i, i) == "1"
    end
    local function chunkSquare(chunk)
        local sq = chunk:getGridSquare(0, 0, 0)
        if sq then return sq end
        for z = chunk:getMinLevel(), chunk:getMaxLevel() do
            for x = 0, CHUNK - 1 do
                for y = 0, CHUNK - 1 do
                    sq = chunk:getGridSquare(x, y, z)
                    if sq then return sq end
                end
            end
        end
    end
    local function onChunk(chunk)
        local sq = chunkSquare(chunk)
        if not sq then return end
        local k, i = slot(sq:getX(), sq:getY())
        local marks = store.chunk[k]
        if type(marks) ~= "string" or #marks ~= #ZEROS then marks = ZEROS end
        if marks:sub(i, i) ~= "1" then store.chunk[k] = marks:sub(1, i - 1) .. "1" .. marks:sub(i + 1) end
    end

    -- 區塊裝補丁後第一次載入時，還沒有紀錄的機器照存檔記一份；載入過的區塊不收，記成沒有狀態
    local function onLoad(object)
        local machine = R.getForEntity(object)
        local key = machine and keyOf(object, machine)
        if not key or store.obj[key] ~= nil then return end
        local sq = object:getSquare()
        if seenChunk(sq:getX(), sq:getY()) then
            resolve(object, machine, key, nil, false)
        else
            store.obj[key] = snapshot(object, machine)
        end
    end

    local function onRemoved(object)
        local machine = R.getForEntity(object)
        local key = machine and keyOf(object, machine)
        if key then store.obj[key] = nil end
    end

    local function putBack()
        if ModData.get(TAG) ~= store then
            ModData.add(TAG, store)
            print(PREFIX .. " command guard records were replaced in GlobalModData, put back")
        end
    end

    local function onReceive(tag)
        if tag == TAG then putBack() end
    end

    -- 每遊戲分鐘：寫心跳；紀錄表被換掉就放回（別的程式收到同一個 tag 時可能排在 onReceive 之後才換）
    local function heartbeat()
        store.seen = getGameTime():getWorldAgeHours()
        putBack()
    end

    S.execute = G.wrapper.execute
    P.pickUpMoveableInternal = G.wrapper.pickUpMoveableInternal
    P.pickUpMoveable = G.wrapper.pickUpMoveable
    P.placeMoveableInternal = G.wrapper.placeMoveableInternal
    P.placeMoveable = G.wrapper.placeMoveable
    P.rotateMoveable = G.wrapper.rotateMoveable
    B.setInfo = G.wrapper.setInfo
    if #names > 0 then MapObjects.OnLoadWithSprite(names, onLoad, LOAD_PRIORITY) end
    Events.LoadChunk.Add(onChunk)
    Events.OnObjectAboutToBeRemoved.Add(onRemoved)
    Events.OnReceiveGlobalModData.Add(onReceive)
    Events.EveryOneMinute.Add(heartbeat)
    G.loadSprites, G.unresolved = #names, unresolved
    MSP_MachineryCommandGuard = G
    print(PREFIX .. " command guard installed (" .. #names .. " load sprites, " .. unresolved .. " entity scripts unresolved)")
end

Events.OnInitGlobalModData.Add(install)
