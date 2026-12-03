--[[
MSP_AliceAttachRepair — Alice's Weapon Sling 在多人模式掛上 hotbar 後的補掛期間，物品已離開主背包就不再於客戶端本機拉回

【上游】Alice's Weapon Sling（Workshop 3775549570，mod id alicesWeaponSling，載入 `42/`，modversion 1.7）。upstream.json 有登記。

【缺陷】掛上後的補掛期間，物品若已不在主背包，上游在客戶端本機放回並重掛，伺服器不認。

【修法】只在 MP 客戶端（isClient()）：OnGameStart 時核對上游 shared/TimedActions/ISAttachItemHotbar_AliceWeaponSling.lua
的行數與雜湊、ISAttachItemHotbar.perform 的來源檔就是 Alice 那支（getFilenameOfClosure 包 pcall，路徑尾段比對）、
AliceWeaponSling.repairHotbarItem、syncItemFields 與 ISTimedActionQueue.queues，全符才包裝 ISAttachItemHotbar.perform
（不符印一行 NOT installed、維持上游原樣）。
- perform 當下物品不在主背包：若該槽還掛著模型則先 removeAttachedItem 清掉（原版 stop 做法，ISAttachItemHotbar.lua:33-37），
  設 self.aliceWeaponSlingCommitted = true 後交給上游只收動作隊列，不進本機拉回與補掛。
- 物品在主背包：呼叫上游 perform 期間在 pcall 內暫換全域 syncItemFields；見到這件物品的同步時記下已到達並把 self.slotDef
  暫設為 nil，讓上游自己的 scheduleRepairWindow 因缺 slotType 提前 return、不掛上游的 OnTick。pcall 結束後以 active 旗標
  與函式身分比對還原全域與 self.slotDef（prev 存閉包變數避開尾呼叫卡死，Kahlua 堆疊以 error(err, trace or 0) 轉傳）。
  上游確實掛上（reached 且 slotDef.type 存在且 item:getAttachedSlot() == self.slotIndex）時，由補丁排同樣 6 個 tick
  （DELAYS，倒序遍歷），僅在物品不在手上、仍在主背包、且玩家的動作隊列裡沒有以這件物品為對象的動作時呼叫
  AliceWeaponSling.repairHotbarItem；否則略過。隊列那條補的是「伺服器已把物品移走、客戶端還沒收到」的空檔：搬移動作要等
  伺服器回報交易完成才離開隊列（ISInventoryTransferAction.lua:161-166、:549），伺服器先送移除再送完成，兩者同一條有序通道。
單機與伺服器照上游原樣、不載入本補丁。

【為什麼不改上游】他人的 Workshop MOD，本服不重新發布；上游在補掛前加上主背包檢查且不再本機放回時可退場。

【軟依賴】不 require 上游。不是 MP 客戶端、未啟用 alicesWeaponSling、或啟用 nattachments 時靜默 return；
核對不符時印一行 NOT installed，不換上游函式。

【E2E】負對照把 MSP_AliceAttachRepair.enabled 設成 false（走回上游原樣）。
]]

if not isClient() or MSP_AliceAttachRepair then return end
local mods = getActivatedMods()
if not (mods:contains("alicesWeaponSling") or mods:contains("\\alicesWeaponSling")) then return end
if mods:contains("\\nattachments") or mods:contains("nattachments") then return end

local PREFIX = "[MinidoracatServerPatchFor42][alicesWeaponSling]"
local MOD_ID = "alicesWeaponSling"
local UPSTREAM_PATH = "media/lua/shared/TimedActions/ISAttachItemHotbar_AliceWeaponSling.lua"
local UPSTREAM_LINES = 290
local UPSTREAM_HASH = 111087440
local SOURCE_SUFFIX = "/alicesweaponsling/42/" .. string.lower(UPSTREAM_PATH)
local DELAYS = { 1, 2, 5, 10, 15, 30 }

local M = { enabled = true, installed = false, repaired = 0, skipped = 0, refused = 0 }
MSP_AliceAttachRepair = M

local pending, ticking = {}, false

local function upstreamMatches()
    local ok, matches = pcall(function()
        local reader = getModFileReader(MOD_ID, UPSTREAM_PATH, false)
        if not reader then return false end
        local h, n = 0, 0
        local line = reader:readLine()
        while line do
            for i = 1, #line do h = (h * 31 + string.byte(line, i)) % 2147483647 end
            h = (h * 31 + 10) % 2147483647
            n = n + 1
            line = reader:readLine()
        end
        reader:close()
        return n == UPSTREAM_LINES and h == UPSTREAM_HASH
    end)
    return ok and matches
end

local function queuedFor(chr, item)
    local q = ISTimedActionQueue.queues[chr]
    for _, action in ipairs(q and q.queue or {}) do
        if action.item == item then return true end
    end
    return false
end

local function onTick()
    for i = #pending, 1, -1 do
        local d = pending[i]
        d.ticks = d.ticks - 1
        if d.ticks <= 0 then
            table.remove(pending, i)
            local chr, item = d.character, d.item
            if chr:getPrimaryHandItem() ~= item and chr:getSecondaryHandItem() ~= item then
                local inv = chr:getInventory()
                if inv and item:getContainer() == inv and not queuedFor(chr, item) then
                    M.repaired = M.repaired + 1
                    AliceWeaponSling.repairHotbarItem(d.hotbar, item, d.slotIndex, d.slotType, d.model)
                else
                    M.skipped = M.skipped + 1
                end
            end
        end
    end
    if #pending == 0 then
        Events.OnTick.Remove(onTick)
        ticking = false
    end
end

local function wrap(upstreamPerform)
    return function(self)
        local chr, item = self.character, self.item
        if not M.enabled or self.aliceWeaponSlingCommitted or not (chr and item and self.hotbar) then
            return upstreamPerform(self)
        end
        local inv = chr:getInventory()
        if not inv or item:getContainer() ~= inv then
            M.refused = M.refused + 1
            if self.slot and chr:getAttachedItem(self.slot) == item then
                chr:removeAttachedItem(item)
            end
            self.aliceWeaponSlingCommitted = true
            return upstreamPerform(self)
        end
        local slotDef, prev, reached, active = self.slotDef, syncItemFields, false, true
        local function hook(c, it)
            if active and it == item then
                reached = true
                self.slotDef = nil
            end
            return prev(c, it)
        end
        syncItemFields = hook
        local ok, err, trace = pcall(upstreamPerform, self)
        active = false
        if syncItemFields == hook then syncItemFields = prev end
        self.slotDef = slotDef
        if not ok then error(err, trace or 0) end
        if reached and slotDef and slotDef.type and self.slot and item:getAttachedSlot() == self.slotIndex then
            for _, delay in ipairs(DELAYS) do
                pending[#pending + 1] = {
                    ticks = delay,
                    character = chr,
                    hotbar = self.hotbar,
                    item = item,
                    slotIndex = self.slotIndex,
                    slotType = slotDef.type,
                    model = self.slot,
                }
            end
            if not ticking then
                ticking = true
                Events.OnTick.Add(onTick)
            end
        end
    end
end

local function install()
    if M.installed then return end
    local fn = type(ISAttachItemHotbar) == "table" and ISAttachItemHotbar.perform or nil
    local ok, src = pcall(getFilenameOfClosure, fn)
    src = ok and type(src) == "string" and string.lower((string.gsub(src, "\\", "/"))) or ""
    if type(fn) ~= "function"
        or string.sub(src, -#SOURCE_SUFFIX) ~= SOURCE_SUFFIX
        or type(AliceWeaponSling) ~= "table"
        or type(AliceWeaponSling.repairHotbarItem) ~= "function"
        or type(syncItemFields) ~= "function"
        or type(ISTimedActionQueue) ~= "table" or type(ISTimedActionQueue.queues) ~= "table"
        or not upstreamMatches() then
        print(PREFIX .. " attach repair fix NOT installed: upstream changed shape")
        return
    end
    ISAttachItemHotbar.perform = wrap(fn)
    M.installed = true
end

Events.OnGameStart.Add(install)
