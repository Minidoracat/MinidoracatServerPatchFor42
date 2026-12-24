--[[
MSP_AllInfoWallHover — 滑鼠停在視窗上時，AllTheInfo 的牆／門耐久數字疊在視窗上（issue #60）

【上游】AllTheInfo（Workshop 3781129962，mod id AllInfo，核對版本 modversion 1.0.1，載入 `42.20/`）。upstream.json 有登記。

【缺陷】（行號為上游 42.20/media/lua/client/AllInfo/world/Structures.lua）
`onPostUIDraw`（:104）每幀在所有介面畫完後呼叫 `drawHover`（:93）：滑鼠座標底下有玩家蓋的牆、門就在游標旁寫「目前 / 最大耐久」。
它只看滑鼠座標，沒看滑鼠是不是停在視窗上，所以開著任何視窗、後面剛好有牆時，「4000 / 4000」就疊在視窗內容上。

【修法】包住 `AllInfo.Structures.drawHover`：滑鼠在介面上時不呼叫上游，其他時候原樣轉給上游。
「在不在介面上」讀引擎這一幀已經算好的 `UIManager.getLastPicked()`，不自己掃視窗：`UIManager.update` 每幀最後的 `updateTooltip`
（42.23.0 UIManager.java:1318-1351）逐一看可見的最上層介面，滑鼠在任何一個的範圍內就設成 nil，否則是滑鼠指到的地圖物件；
`GameWindow.logic` 先跑它，之後才畫介面、觸發 `OnPostUIDraw`（:369）。
已知差異：滑鼠不在介面上、但引擎在那個點也挑不到任何地圖物件時同樣是 nil，這時不顯示。
上游每幀用 `pcall(AllInfo.Structures.drawHover)`（:116）從表上取函式，所以換掉表上的欄位就生效，與 `Mods=` 順序無關。

【為什麼不改上游】他人的 Workshop MOD，本服不重新發布；只在客戶端少畫一行字，不改設定或存檔。

【軟依賴】`getActivatedMods()` 沒有 AllInfo 就直接 return，不註冊任何事件；形狀不符印一行 NOT installed，上游原樣。

【上游更新時要重核】見 upstream.json 的 recheck。上游自己避開視窗後本補丁退場。
]]

local PREFIX = "[MinidoracatServerPatchFor42][AllInfo]"
local MOD_ID = "AllInfo"

local mods = getActivatedMods()
if not (mods:contains(MOD_ID) or mods:contains("\\" .. MOD_ID)) then return end

local function install()
    local structures = type(AllInfo) == "table" and AllInfo.Structures
    local drawHover = type(structures) == "table" and structures.drawHover
    local getLastPicked = UIManager.getLastPicked
    if type(drawHover) ~= "function" or not getLastPicked then
        print(PREFIX .. " NOT installed: AllInfo.Structures.drawHover or UIManager.getLastPicked is gone; re-check upstream.json recheck notes")
        return
    end
    if structures.MSP_drawHover then return end
    structures.MSP_drawHover = drawHover

    function structures.drawHover(...)
        if getLastPicked() then return drawHover(...) end
    end

    print(PREFIX .. " wall health hover fix installed")
end

Events.OnGameBoot.Add(install)
