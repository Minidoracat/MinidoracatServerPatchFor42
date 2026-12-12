--[[
MSP_WardrobeAttachHide — Mirage Wardrobe 把背包隱藏或幻化成別款後，背包掛點上的掛件仍畫在原位、浮在角色背後

【上游】幻装衣橱：联机幻化 / Mirage Wardrobe [B42]（Workshop 3770186452，mod id MirageWardrobe42，
核對版本為 upstream.json 的 acked_time_updated）。upstream.json 有登記，Workshop 更新時 Action 會開 issue。

【缺陷】
上游畫幻化外觀時開一座「橋」（`beginAppearanceRenderBridge`，MirageWardrobeCore.lua:5371）：把穿戴清單（本機）或
ItemVisuals（遠端）換成快照，掛件清單換成快照的 `attachedItems`（:5512-5513）。快照的掛件是 `readAttachedItemRecords`
（:1033-1097）把每一件照抄（本機 :5162-5168、遠端 :5078-5082），不看提供掛點的背包有沒有被畫：背包被隱藏（外觀換成
沒有模型的 `Base.Belt2`，:122）或幻化成別款時，床捲、背包掛點的武器仍照原掛點畫。引擎把掛件加在身體模型的
`Bip01_BackPack` 骨頭上（ModelManager.java:597-628），不跟背包模型走，所以浮在背後。背包在時背後的長武器改掛
「with Bag」位置（ISHotbarAttachDefinition.lua:96-113），背包沒畫時也懸在原處。預覽面板（角色資訊）同樣照抄
（`setAppearancePreviewCharacter`，:5795-5813）。
另一個相關缺陷：遠端玩家只掛上或取下物品時，上游判斷快照新不新的來源簽章不含掛件（:4575-4636），引擎收到封包後
（GameCharacterAttachedItemPacket → IsoGameCharacter.setAttachedItem :3575-3601，只對本機玩家觸發 OnClothingUpdated）
排的模型重建是在舊快照的橋裡做的，看到的掛件停在舊的，直到穿脫衣物才更新。

【修法】
- 開橋（包 `MirageWardrobeCore.beginAppearanceRenderBridge`）：每份快照第一次開成橋時，比對「實體穿著的容器類型」與
  「這次實際畫的類型」（本機 `snapshot.wornItems`、遠端 `snapshot.remoteVisuals`）。實體容器沒被畫（隱藏或幻化成別款，
  同款換色不算），它提供的掛點類型（扣掉仍被畫的物品也提供的）在 ISHotbarAttachDefinition 對到的位置，掛件換成
  無模型的替身（上游的隱藏類型，原 location 保留：拿掉的話快捷列 `ISHotbar:update` 會補掛並發封包，ISHotbar.lua:255-257）。
  它帶的 AttachmentReplacement 沒有任何畫出來的物品提供時，「with Bag」位置的掛件搬到 Back 定義的同類位置。
  MinidoracatBags 的高低位掛點（MDB.ATTACH_LOW）照畫出來的清單重算擺法。結果寫回快照，之後每 tick 上游照裝；
  有改就 `resetEquippedHandsModels`（IsoGameCharacter.java:13035），同 tick 的 ModelManager.update 以過濾後清單重建。
- 實體掛件和快照記的不同（筆數、位置、物品引用）：下一次開橋前作廢快照（照上游 :7607-7610 只清表欄位），上游重拍，
  並重建掛件模型。橋開著時不作廢（收橋會把快照寫回，:5367）。比對用上游每次開橋已讀好的 `bridge.originalAttachedItems`，
  不多呼叫 Java。
- 預覽（包 `MirageWardrobeCore.setAppearancePreviewCharacter`）：呼叫期間在面板實例上暫放 `setCharacter`，快照裝上後、
  面板讀角色前照同一套規則過濾當下的掛件清單；上游之後照備份還原實體清單（:5247-5253）。

【已知限制】
- 只處理「穿著的容器」提供的掛點（背包，以及原版肩掛槍套 HolsterShoulder、ALICE 腰帶吊帶這類也是容器的裝備）；
  不是容器的皮帶、腰間槍套、武器背帶被隱藏時掛件照原位畫（使用者裁定的範圍是背包）。
- 空槽幻化憑空畫出背包時，背後武器不改到「with Bag」位置。
- 橋外同步的 `resetModel()`（上游 capture，:5773）裝的是未過濾的快照複製品，那次不會被畫出來（同 tick 開橋後會再重建）。

【為什麼不改上游】
他人的 Workshop MOD，本服不重新發布；作者 08-17 之後沒有更新、沒回 2026-12-10 的留言回報（MSP_WardrobeBridgeLast 檔頭）。
本補丁只在客戶端改畫圖用的快照與預覽，不改實體掛件、網路協定或存檔。

【軟依賴】
不 require MirageWardrobe42。上游 `shared/MirageWardrobeNetwork.lua:1` 先建 `MirageWardrobeCore` 表；沒有這張表＝上游缺席，
什麼都不做。表在但函式或欄位不見（上游改了形狀），OnGameBoot 時印一行 NOT installed、兩個函式都不包。
MinidoracatBags（`MDB` 全域）缺席時高低位那段跳過。

【上游更新時要重核】
`beginAppearanceRenderBridge` 仍在表上、仍以 `snapshot.attachedItems` 裝掛件、bridge 欄位名（snapshot、originalAttachedItems、
originalWornItems、originalRemoteVisuals、realAttachedItems）與快照欄位（wornItems、remoteVisuals、attachedItems）不變；
`HIDDEN_VISUAL_TYPE` 仍沒有模型；`setAppearancePreviewCharacter` 仍以 `avatarPanel:setCharacter(player)` 呼叫面板。
上游自己過濾背包掛件、或簽章納入掛件時，對應那段退場。
]]

local PREFIX = "[MinidoracatServerPatchFor42][MirageWardrobe42]"
local EMPTY = {}
local stats = { filtered = 0, hidden = 0, moved = 0, stale = 0, previews = 0, errors = 0 }
local redo = {} -- 玩家 → true：快照剛作廢重拍，開橋後重建掛件模型（要作廢的快照自己帶 MSP_stale）

-- 每個類型讀一次腳本屬性（腳本 Item 沒有 Lua 讀得到的 getter，InventoryItem.java:4047-4065、:4118 有）
local infoCache = {}
local function info(fullType)
    if type(fullType) ~= "string" then return nil end
    local v = infoCache[fullType]
    if v == nil then
        v = false
        local it = instanceItem(fullType)
        if it then
            v = { loc = it:getBodyLocation(), container = instanceof(it, "InventoryContainer") == true }
            local list = it:getAttachmentsProvided()
            if list and list:size() > 0 then
                v.provided = {}
                for i = 0, list:size() - 1 do v.provided[#v.provided + 1] = list:get(i) end
            end
            local r = it:getAttachmentReplacement()
            if r and r ~= "" and r ~= "null" then v.replacement = r end
        end
        infoCache[fullType] = v
    end
    return v or nil
end

-- 掛點類型 → 位置集合（MDB 的定義只登記高位名，低位一起併入）；backOf[replacement][with Bag 位置] = Back 定義的位置
local slotLocs, backOf
local function tables()
    if slotLocs then return slotLocs, backOf end
    local defs = ISHotbarAttachDefinition
    local low = type(MDB) == "table" and type(MDB.ATTACH_LOW) == "table" and MDB.ATTACH_LOW or EMPTY
    local locs, back, map = {}, nil, {}
    for _, def in ipairs(type(defs) == "table" and defs or EMPTY) do
        if type(def) == "table" and def.type and type(def.attachments) == "table" then
            local set = locs[def.type] or {}
            locs[def.type] = set
            for _, loc in pairs(def.attachments) do
                set[loc] = true
                local p = low[loc]
                if p then set[p.high], set[p.low] = true, true end
            end
            if def.type == "Back" and def.name == "Back" then back = def end
        end
    end
    for _, r in ipairs(type(defs) == "table" and type(defs.replacements) == "table" and defs.replacements or EMPTY) do
        if back and type(r) == "table" and r.type and r.name == "Back" and type(r.replacement) == "table" then
            local m = map[r.type] or {}
            map[r.type] = m
            for key, withBag in pairs(r.replacement) do
                if withBag ~= "null" and back.attachments[key] then m[withBag] = back.attachments[key] end
            end
        end
    end
    slotLocs, backOf = locs, map
    return locs, map
end

-- MDB.isLowPose（MinidoracatBags MDB_AttachClient.lua）改吃「畫出來的類型」：遠端的橋只換 ItemVisuals、不換 WornItems
local function lowPose(f, drawn)
    local group = BodyLocations and BodyLocations.getGroup("Human")
    if not group then return false end
    local bagAt, loc
    for i, t in ipairs(drawn) do
        for _, b in ipairs(f.bags or EMPTY) do
            if t == "MinidoracatBags." .. b .. "_Reinforced" then bagAt = i end
        end
    end
    loc = bagAt and info(drawn[bagAt]) and info(drawn[bagAt]).loc
    if not loc or not group:getLocation(loc) then return false end
    for i, t in ipairs(drawn) do
        local other = i ~= bagAt and info(t) and info(t).loc
        if other and group:getLocation(other) and group:isAltModel(other, loc) then return true end
    end
    return false
end

-- 無模型替身：同一張清單每筆要不同實例（AttachedItems.setItem 先移走同一件，AttachedItems.java:39-60）
local pool = {}
local function placeholder(n)
    local it = pool[n]
    if not it then
        it = instanceItem(MirageWardrobeCore.HIDDEN_VISUAL_TYPE)
        local model = it and it:getStaticModelException()
        -- 有模型就會被畫出來（ModelManager.java:603-604）：丟錯，這份快照照上游原樣
        if not it or (type(model) == "string" and model:find("%S")) then error("hidden placeholder has a model") end
        pool[n] = it
    end
    return it
end

-- phys／drawn：實體穿著／這次畫的 fullType 陣列；records：{ item, location }。有改才回新清單
local function plan(phys, drawn, records)
    if #records == 0 then return nil end
    local drawnSet = {}
    for _, t in ipairs(drawn) do drawnSet[t] = true end
    local hideT, keepT, gone = {}, {}, {}
    for _, t in ipairs(phys) do
        local i = info(t)
        if i and (drawnSet[t] or not i.container) then
            for _, s in ipairs(i.provided or EMPTY) do keepT[s] = true end
        elseif i and i.container then
            for _, s in ipairs(i.provided or EMPTY) do hideT[s] = true end
            if i.replacement then gone[i.replacement] = true end
        end
    end
    for _, t in ipairs(drawn) do
        local i = info(t)
        if i and i.replacement then gone[i.replacement] = nil end
    end
    local locs, map = tables()
    local hideL, keepL = {}, {}
    for s in pairs(hideT) do for l in pairs(locs[s] or EMPTY) do hideL[l] = true end end
    for s in pairs(keepT) do for l in pairs(locs[s] or EMPTY) do keepL[l] = true end end
    local low = type(MDB) == "table" and type(MDB.ATTACH_LOW) == "table" and MDB.ATTACH_LOW or EMPTY
    local occupied, pose = {}, {}
    for _, r in ipairs(records) do occupied[r.location] = true end
    local out, n, hidden, moved = {}, 0, 0, 0
    for _, r in ipairs(records) do
        local loc, to = r.location, nil
        if hideL[loc] and not keepL[loc] then
            n, hidden = n + 1, hidden + 1
            out[#out + 1] = { location = loc, item = placeholder(n) }
        else
            for repl, m in pairs(map) do
                if gone[repl] and m[loc] then to = m[loc] break end
            end
            local p = not to and low[loc]
            if p then
                if pose[p.f] == nil then pose[p.f] = lowPose(p.f, drawn) end
                local want = pose[p.f] and p.low or p.high
                if want ~= loc then to = want end
            end
            if to and not occupied[to] then
                occupied[to] = true
                n, moved = n + 1, moved + 1
                out[#out + 1] = { location = loc, item = placeholder(n) }
                out[#out + 1] = { location = to, item = r.item }
            else
                out[#out + 1] = r
            end
        end
    end
    if hidden + moved == 0 then return nil end
    stats.hidden, stats.moved = stats.hidden + hidden, stats.moved + moved
    return out
end

local function sameRefs(a, b)
    if type(a) ~= "table" or type(b) ~= "table" or #a ~= #b then return false end
    for i, r in ipairs(a) do
        if b[i].item ~= r.item or b[i].location ~= r.location then return false end
    end
    return true
end

local function report(err)
    stats.errors = stats.errors + 1
    if stats.errors == 1 then print(PREFIX .. " attach hide skipped a snapshot: " .. tostring(err)) end
end

local function firstOpen(player, bridge, snap)
    local real, shot = bridge.originalAttachedItems, snap.attachedItems
    if type(real) ~= "table" or type(shot) ~= "table" then return end
    -- 快照拍下後、第一次開橋前實體掛件就變了（畫面外整理裝備再走進來）；剛因作廢重拍的不再判，免得兩邊永遠對不上時一直重拍
    if not redo[player] then
        local same = #real == #shot
        for i = 1, same and #real or 0 do
            if real[i].location ~= shot[i].location or real[i].item:getFullType() ~= shot[i].item:getFullType() then
                same = false
                break
            end
        end
        if not same then snap.MSP_stale = true end
    end
    local phys, drawn = {}, {}
    if snap.remoteVisuals then
        for _, v in ipairs(bridge.originalRemoteVisuals or EMPTY) do phys[#phys + 1] = v:getItemType() end
        for _, v in ipairs(snap.remoteVisuals) do drawn[#drawn + 1] = v:getItemType() end
    else
        for _, r in ipairs(bridge.originalWornItems or EMPTY) do phys[#phys + 1] = r.item:getFullType() end
        for _, r in ipairs(snap.wornItems or EMPTY) do drawn[#drawn + 1] = r.item:getFullType() end
    end
    local out = plan(phys, drawn, shot)
    if out then
        local live = bridge.realAttachedItems
        live:clear()
        for _, r in ipairs(out) do live:setItem(r.location, r.item) end
        snap.attachedItems = out -- 換完才寫回：setItem 對不存在的位置會丟錯，丟了就照上游原樣
        stats.filtered = stats.filtered + 1
    end
    if out or redo[player] then
        redo[player] = nil
        player:resetEquippedHandsModels()
    end
end

local function wrapBridge(core, orig)
    return function(player, ...)
        local who = player or (getPlayer and getPlayer() or nil)
        local old = who and core.activeAppearanceSnapshots[who]
        if type(old) == "table" and old.MSP_stale and not core.appearanceRenderBridges[who] then
            core.activeAppearanceSnapshots[who] = nil
            if type(core.appearanceSnapshotFailures) == "table" then core.appearanceSnapshotFailures[who] = nil end
            redo[who] = true
            stats.stale = stats.stale + 1
        end
        local ok, why = orig(player, ...)
        local bridge = ok == true and who and core.appearanceRenderBridges[who]
        local snap = type(bridge) == "table" and bridge.snapshot
        if type(snap) == "table" then
            local base = snap.MSP_attachBase -- Kahlua 沒有弱鍵表：記號直接放在快照上（上游不 pairs 快照）
            if base == nil then
                snap.MSP_attachBase = bridge.originalAttachedItems or false
                local done, err = pcall(firstOpen, who, bridge, snap)
                if not done then report(err) end
            elseif base and not sameRefs(base, bridge.originalAttachedItems) then
                snap.MSP_stale = true
            end
        end
        return ok, why
    end
end

local function wornTypes(player)
    local worn = player:getWornItems()
    local out = {}
    for i = 0, worn:size() - 1 do out[#out + 1] = worn:getItemByIndex(i):getFullType() end
    return out
end

local function filterLive(player, phys)
    local live = player:getAttachedItems()
    local records = {}
    for i = 0, live:size() - 1 do
        local en = live:get(i)
        records[#records + 1] = { item = en:getItem(), location = en:getLocation() }
    end
    local out = plan(phys, wornTypes(player), records)
    if not out then return end
    live:clear()
    for _, r in ipairs(out) do live:setItem(r.location, r.item) end
    stats.previews = stats.previews + 1
end

-- 預覽只有本機玩家會開（MirageWardrobeCharacterScreenHook.lua:60）：實體與畫的都從 WornItems 讀；遠端玩家 phys 讀不到就不改
local function wrapPreview(orig)
    return function(avatarPanel, player, ...)
        local who = player or (getPlayer and getPlayer() or nil)
        if type(avatarPanel) ~= "table" or not who or type(avatarPanel.setCharacter) ~= "function" then
            return orig(avatarPanel, player, ...)
        end
        local got, phys = pcall(wornTypes, who)
        -- 實例自己有沒有這個欄位只能用 pairs 看：Kahlua 的 rawget 找不到會轉查 metatable（KahluaTableImpl.java:100）
        local prev, method = nil, avatarPanel.setCharacter
        for k, v in pairs(avatarPanel) do
            if k == "setCharacter" then prev = v end
        end
        rawset(avatarPanel, "setCharacter", function(self, chr, ...)
            rawset(avatarPanel, "setCharacter", prev)
            if got and chr == who then
                local done, err = pcall(filterLive, who, phys)
                if not done then report(err) end
            end
            return method(self, chr, ...)
        end)
        local function finish(ok, ...)
            rawset(avatarPanel, "setCharacter", prev)
            if not ok then error((...), 0) end
            return ...
        end
        return finish(pcall(orig, avatarPanel, player, ...))
    end
end

local installed, warned = false, false
-- final＝OnGameBoot 那次（全部 Lua 已載入）；檔案載入時形狀不符只可能是上游 client 檔還沒跑，不印
local function install(final)
    if installed then return end
    local core = MirageWardrobeCore
    if type(core) ~= "table" then return end -- 上游缺席：零行為
    if core.MSP_attachHideBridge ~= nil and core.MSP_attachHideBridge == core.beginAppearanceRenderBridge then
        installed = true -- 重複載入不疊
        return
    end
    if type(core.beginAppearanceRenderBridge) ~= "function" or type(core.setAppearancePreviewCharacter) ~= "function" or
            type(core.appearanceRenderBridges) ~= "table" or type(core.activeAppearanceSnapshots) ~= "table" or
            type(core.HIDDEN_VISUAL_TYPE) ~= "string" then
        if final and not warned then
            warned = true
            print(PREFIX .. " attach hide NOT installed: MirageWardrobeCore shape changed; re-check upstream.json recheck notes")
        end
        return
    end
    core.MSP_attachHideBridge = wrapBridge(core, core.beginAppearanceRenderBridge)
    core.beginAppearanceRenderBridge = core.MSP_attachHideBridge
    core.setAppearancePreviewCharacter = wrapPreview(core.setAppearancePreviewCharacter)
    installed = true
    print(PREFIX .. " attach hide installed (attachments of hidden or restyled bags are not drawn)")
end

install(false)
if not installed and Events and Events.OnGameBoot then
    Events.OnGameBoot.Add(function() install(true) end)
end

-- 離線測試（scripts/test_wardrobe_attach_hide.lua）與 E2E 讀；遊戲內不會有人引用
MSP_WardrobeAttachHide = { stats = stats, install = install, installed = function() return installed end }
