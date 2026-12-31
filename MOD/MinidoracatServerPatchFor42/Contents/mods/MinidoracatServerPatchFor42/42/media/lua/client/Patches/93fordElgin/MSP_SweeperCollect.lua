--[[
MSP_SweeperCollect — 多人時掃街車收地上的東西改由伺服器收：玩家端只送格子與物品編號

【上游】93 Ford CF8000 Elgin Street Sweeper（Workshop 2969343830，mod id 93fordElgin，作者 KI5／bikinihorst；
42.23.0 載入 `42.20/`）。upstream.json 有登記。

【缺陷】42.20/media/lua/client/93fordElginSweeper_client.lua 收地上的東西這條路缺少伺服器端驗證。細節不寫在公開檔。

【修法】OnGameStart 時換掉 `CF8K.Sweeper` 的六個函式（上游都在呼叫當下從表上查，換欄位就生效），上游的掃描、間隔與每批 5 件的
緩衝照用：
- removeWorldItem：不動自己的畫面，只把車、格子、物品編號與這件前面有幾個地形物件放進上游的緩衝；伺服器端補丁
  （server/Patches/93fordElgin/MSP_SweeperCommandGuard.lua）收好後，地上消失與後車廂多一件都由伺服器通知。
  伺服器沒收（放不下、別人先拿走、不能拿）時東西留在地上，WAIT_MS 後可以再要一次。
- worldItemIsValid：等回覆中的、後車廂不收的、在別人安全屋裡不能拿的都跳過，不擋其他東西。
- getSpaceRemaining：先扣掉等回覆中的重量。
- typeIsAllowed：「收雜物」「收屍體」一律當成沒開（伺服器端不收）。
- allowAutoRemoveBtn：不顯示「自動刪除」（伺服器端不刪地上的東西，要清掉就收進後車廂再清空）。
- removeAshes（灰燼與整塊汙漬）：上游在自己的畫面上把物件拿掉，改成只把圖清掉、物件留著，看起來一樣。引擎的移除通知只帶
  「這格第幾個」（RemoveItemFromSquarePacket.java，42.23.0），自己少一個物件的話，之後這格有東西被拿走時會拿錯。
只在 isClient() 安裝：單機沒有伺服器，照上游原樣。

【為什麼不改上游】上游宣告 On Lockdown（不得修改、重新打包或散布其檔案）。本補丁不含上游內容，只換表上的函式。

【軟依賴】不 require 上游。getActivatedMods() 沒有 93fordElgin（含 `\` 前綴寫法）就直接 return：不註冊事件、不印 log。
要換的函式缺一個就印 NOT installed、全部不換（伺服器端仍然不收舊寫法）。

【E2E】`MSP_SweeperCollect.original` 是上游的六個函式；負對照把它們放回 `CF8K.Sweeper`。

【上游更新時要重核】見 upstream.json 這一筆的 recheck；離線測試 scripts/test_sweeper.lua 的「前提」FAIL＝上游改了。
]]

local PREFIX = "[MinidoracatServerPatchFor42][93fordElgin]"
local WAIT_MS = 5000
local BLANK = "MSP_blank" -- 沒有這張圖，畫不出東西

local mods = getActivatedMods()
if not (mods:contains("93fordElgin") or mods:contains("\\93fordElgin")) then return end

local function install()
    if not isClient() then return end
    local S = CF8K and CF8K.Sweeper or {}
    if MSP_SweeperCollect and S.removeWorldItem == MSP_SweeperCollect.wrapper.removeWorldItem then return end

    local asked = {} -- 等回覆中：[物品編號] = { item, weight, till }
    local function waiting(item)
        local a = asked[item:getID()]
        return a ~= nil and getTimestampMs() < a.till and a.item:getWorldItem() ~= nil
    end

    local original, wrapper = {}, {}

    function wrapper.getSpaceRemaining(self)
        local left, weight = {}, 0
        for id, a in pairs(asked) do
            if waiting(a.item) then left[id], weight = a, weight + a.weight end
        end
        asked = left
        return original.getSpaceRemaining(self) - weight
    end

    function wrapper.removeWorldItem(self, worldItem, square)
        local item = worldItem:getItem()
        local weight = item:getUnequippedWeight()
        if self:getSpaceRemaining() < weight or not self.trunkPart:getItemContainer():hasRoomFor(nil, item) then
            self:trunkFull()
            return false
        end
        -- 收音機的 IsoRadio 會跟著地上那件一起消失，不算（伺服器端同樣算法）
        local objects, before = square:getObjects(), 0
        for i = 0, objects:size() - 1 do
            local o = objects:get(i)
            if o == worldItem then break end
            if not instanceof(o, "IsoWorldInventoryObject") and not instanceof(o, "IsoRadio") then before = before + 1 end
        end
        CF8K:addItemToItemMoveBuffer({ vehicleId = self.currentVehicle:getId(), x = square:getX(), y = square:getY(),
            id = item:getID(), before = before })
        asked[item:getID()] = { item = item, weight = weight, till = getTimestampMs() + WAIT_MS }
        self:notifyAboutTrunkCapacity()
        self:playItemRemovalSound()
        return true
    end

    function wrapper.worldItemIsValid(self, worldItem, x, y)
        local item = worldItem:getItem()
        return not waiting(item) and self.trunkPart:getItemContainer():isItemAllowed(item)
            and SafeHouse.isSafehouseAllowLoot(worldItem:getSquare(), CF8K:getPlayer())
            and original.worldItemIsValid(self, worldItem, x, y)
    end

    function wrapper.typeIsAllowed(self, kind)
        return kind ~= "Tiles" and kind ~= "Corpses" and original.typeIsAllowed(self, kind)
    end

    function wrapper.allowAutoRemoveBtn() return false end

    function wrapper.removeAshes(self, ashes)
        self:playAshesRemovalSound()
        ashes:setSpriteFromName(BLANK)
        return true
    end

    for name in pairs(wrapper) do
        original[name] = S[name]
        if type(S[name]) ~= "function" then
            print(PREFIX .. " collect via server NOT installed: " .. name .. " missing; re-check upstream.json recheck notes")
            return
        end
    end
    for name, fn in pairs(wrapper) do S[name] = fn end
    MSP_SweeperCollect = { original = original, wrapper = wrapper }
    print(PREFIX .. " collect via server installed")
end

Events.OnGameStart.Add(install)
