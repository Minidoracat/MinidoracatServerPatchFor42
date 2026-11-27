--[[
MSP_GunRackSpriteLoad — Working Gun Rack 每載入一格就跑一次舊槍架修復

【上游】Working Gun Rack（Workshop 3779642984，mod id WorkingGunRack，核對版本 modversion 0.2.0（2026-10-31 更新）；
42.22 載入 `42/`）。upstream.json 有登記，Workshop 更新時 Action 會開 issue。

【缺陷】（行號為上游 42/media/lua/ 下的檔案）server/GunRack/RackRepair.lua:28-34 把 `RackRepair.onLoadGridsquare` 掛在
LoadGridsquare：0.2.0 以前掛上的槍沒有釘住（extended placement），:5-9 的註解說要在格子載入時把它們抬回槍位並釘住。
引擎對每個「有物件」的格子、每次載入都觸發（`IsoChunk.java:3800-3839`），每格進一次 Lua、呼叫
`getWorldObjects():isEmpty()`；地上有物品的格子再進 `repair` → shared/GunRack/RackState.lua:13-25 `rackOn` 逐物件
`getSprite():getName()` 查 RackTiles.SPRITES（shared/GunRack/RackTiles.lua:5-8，兩個固定圖塊）。沒有槍架的格子什麼都不做。

【修法】伺服器 `OnGameBoot`（全部 Lua 已載入、沙盒值已讀入，世界還沒載入：`GameServer.java:1509-1536` 在 `:798`
`IsoWorld.instance.init()` 之前）時：
- 改用引擎的圖塊分派 `MapObjects.OnLoadWithSprite(RackTiles.SPRITES 的圖塊名, fn, 1)`。`IsoChunk.doLoadGridsquare`
  在觸發 LoadGridsquare 的同一個條件下、在它之前呼叫 `MapObjects.loadGridSquare(square)`（`IsoChunk.java:3803-3834`），
  由 Java 以 HashMap 查每個物件的圖塊名，只對已登記圖塊呼叫 Lua（`MapObjects.java:184-218`）。fn 呼叫的仍是上游的
  `RackRepair.onLoadGridsquare(槍架所在格子)`，判定與動作都是上游本身。
- 移除上游的 LoadGridsquare 註冊（`Events.LoadGridsquare.Remove`，以函式身分移除，`Event.java:106-125`）。
- 等價：上游只在 `rackOn` 找到槍架時才動槍；`rackOn` 認槍架只看 `getSprite():getName()` 在不在 SPRITES，而 Java 分派用的
  也是 `sprite.name`（為 nil 時改看 spriteName，這種物件 `rackOn` 本來就認不出、上游照樣不動）；Java 跳過地上物品，
  專用伺服器上地上物品的圖塊沒有名稱（`IsoWorldInventoryObject.java:95,381,418`），`rackOn` 也不會把它當槍架。
  同一格有兩個槍架時上游會被呼叫兩次，第二次槍都已釘住、什麼都不做。
- 時點差異：(1) 同一格裡，修復改在所有 LoadGridsquare 回呼之前跑（原本排在註冊順序裡）。修復只改那格槍的位置、
  旋轉與釘住旗標，正式服其他 LoadGridsquare 回呼（Builder 的特殊物件遷移、VFE 的食物分派）不讀這些。
  (2) `addTileObject` 這類 API（`IsoGridSquare.java:10615-10621`、`IsoCell.java:4228-4237`、RandomizedWorldBase）放上
  任何圖塊物件時，都會對整格呼叫 `MapObjects.loadGridSquare`，所以有槍架的格子也會在當下修復（上游要等下次載入）。
  這時修復不同步給已持有該格的客戶端（上游 RackRepair.lua:5-9 假設格子還沒給客戶端，:28-32 也不同步）。原版執行期用它的只有
  世界生成、隨機事件與除錯，玩家搬放家具走 AddTileObject／AddSpecialObject（不觸發）；需要修的槍在載入時已經修過。
- 優先度 1：同圖塊、同優先度的登記會互相取代（`MapObjects.java:134-156`），原版全部用 5；用 1 避開它，也讓修復排在
  優先度 5 的回呼之後（接近上游排在 LoadGridsquare 的位置）。別的 MOD 也用 1 登記這兩個圖塊時仍會互相蓋掉；先跑的回呼
  移走、換掉槍架物件或改圖塊時，Java 會停下、這次不修（上游會修換上的新物件）。兩者都是重核項目，目前正式服沒有。
- 失敗回退：上游三個檔（RackRepair、RackState、RackTiles）任一和本檔核對時的不同（行數＋雜湊，讀不到也算）、或形狀不符，
  就什麼都不改、印一行 NOT installed，上游原樣。上游只改其他檔時照樣安裝（等 upstream.json 的 Action 開 issue 重核）。

【為什麼不改上游】他人的 Workshop MOD，本服不重新發布；只改「哪些格子需要檢查」，修復的條件與做法仍由上游決定。
上游這段是一次性的舊存檔遷移，但本服 8 月底就裝了 0.2.0 以前的版本，10 月 31 日之後沒人去過的區域可能還有沒釘住的槍，
所以不直接拿掉。

【軟依賴】上游缺席時不 require 它。`getActivatedMods()` 沒有該 MOD 就直接 return，不註冊任何事件。

【開關】沙盒 `MinidoracatServerPatchFor42.SlimGunRackLoad`（預設開；關掉＝上游原樣，重啟生效）。

【上游更新時要重核】見 upstream.json 的 recheck。
]]

local PREFIX = "[MinidoracatServerPatchFor42][WorkingGunRack]"
local MOD_ID = "WorkingGunRack"
local PRIORITY = 1
-- 核對過的上游檔：行數與雜湊（逐行、每字元 h = (h * 31 + byte) % 2147483647，行尾再加 10；同 MSP_VfeLoadSlim）
local REVIEWED = {
    { path = "media/lua/server/GunRack/RackRepair.lua", lines = 36, hash = 1189788537 },
    { path = "media/lua/shared/GunRack/RackState.lua", lines = 146, hash = 1105438604 },
    { path = "media/lua/shared/GunRack/RackTiles.lua", lines = 98, hash = 604991014 },
}

local mods = getActivatedMods()
if not isServer() or not (mods:contains(MOD_ID) or mods:contains("\\" .. MOD_ID)) then return end

-- 讀不到檔（getModFileReader 回 nil 或拋錯）也當成不符：確認不了前提就不安裝
local function upstreamMatches(file)
    local ok, matches = pcall(function()
        local reader = getModFileReader(MOD_ID, file.path, false)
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
        return n == file.lines and h == file.hash
    end)
    return ok and matches
end

local function install()
    local options = SandboxVars and SandboxVars.MinidoracatServerPatchFor42
    if options and options.SlimGunRackLoad == false then
        print(PREFIX .. " sprite load disabled by sandbox option; upstream unchanged")
        return
    end
    for _, file in ipairs(REVIEWED) do
        if not upstreamMatches(file) then
            print(PREFIX .. " sprite load NOT installed: " .. file.path .. " differs from the reviewed version;"
                .. " upstream unchanged; re-check upstream.json recheck notes")
            return
        end
    end
    -- 上游檔載入時已跑過，require 拿到的是快取的模組表（LuaManager.java:1348-1351）
    local okRepair, RackRepair = pcall(require, "GunRack/RackRepair")
    local okTiles, RackTiles = pcall(require, "GunRack/RackTiles")
    if not okRepair or not okTiles or type(RackRepair) ~= "table" or type(RackRepair.onLoadGridsquare) ~= "function"
        or type(RackTiles) ~= "table" or type(RackTiles.SPRITES) ~= "table" then
        print(PREFIX .. " sprite load NOT installed: upstream shape changed; re-check upstream.json recheck notes")
        return
    end
    local names = {}
    for name, facing in pairs(RackTiles.SPRITES) do
        if facing and type(name) == "string" and name ~= "" then names[#names + 1] = name end
    end
    if #names == 0 then
        print(PREFIX .. " sprite load NOT installed: no rack sprites")
        return
    end
    local onLoad = RackRepair.onLoadGridsquare
    MapObjects.OnLoadWithSprite(names, function(object) onLoad(object:getSquare()) end, PRIORITY)
    Events.LoadGridsquare.Remove(onLoad)
    print(PREFIX .. " sprite load installed (" .. #names .. " rack sprites; per-tile LoadGridsquare removed)")
end

Events.OnGameBoot.Add(install)
