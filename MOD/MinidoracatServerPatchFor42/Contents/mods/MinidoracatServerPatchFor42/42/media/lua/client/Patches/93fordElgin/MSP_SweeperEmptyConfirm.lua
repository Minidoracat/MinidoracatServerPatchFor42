--[[
MSP_SweeperEmptyConfirm — 掃街車輪盤的「清空後車廂」，確認視窗按「否」就不清空

【上游】93 Ford CF8000 Elgin Street Sweeper（Workshop 2969343830，mod id 93fordElgin，作者 KI5／bikinihorst；42.23.0 載入
`42.20/`），輪盤選單的掛點在 that DAMN Library（Workshop 3171167894，mod id damnlib）。upstream.json 兩筆都有登記。

【缺陷】42.20/media/lua/client/93fordElgin_client.lua 最後一個 slice 開 ISModalDialog 問要不要清空，但視窗的 onclick 不看按了
哪一個鈕，按「否」、用手把取消也會清空後車廂。單機與多人都一樣。

【修法】OnGameBoot 時包住 `DAMN.VehicleMenu.conditionalSlices["toggle_SweeperFunctions"]`：呼叫上游時傳一個只有 `addSlice` 的
代理（同 MSP_M577Turret），文字是「清空後車廂」的那一片改開同樣內容的視窗，只有按「是」（`button.internal == "YES"`，原版
client/ISUI/ISModalDialog.lua）才呼叫上游的 `CF8K.Sweeper:clearTrunk()`；其他 slice 原樣交給輪盤。
只清開視窗時坐的那台車：視窗開著時下了車或換了車，按「是」也不動作。用手把時照原版把焦點交給視窗。

【為什麼不改上游】兩個上游都宣告 On Lockdown（不得修改、重新打包或散布其檔案）。本補丁不含上游內容，只換 slice 的動作。

【軟依賴】不 require 上游。`getActivatedMods()` 沒有 damnlib 或沒有 93fordElgin（含 `\` 前綴寫法）就直接 return：不註冊事件、
不印 log。OnGameBoot 時找不到這個 slice 就印 NOT installed，上游原樣。已經是本補丁的包裝就不再包。

【E2E】`MSP_SweeperEmptyConfirm.original` 是上游的 handler；負對照把它放回 `conditionalSlices["toggle_SweeperFunctions"]`。

【上游更新時要重核】見 upstream.json 93fordElgin、damnlib 兩筆的 recheck；離線測試 scripts/test_sweeper.lua 的「前提」FAIL＝上游改了。
]]

local PREFIX = "[MinidoracatServerPatchFor42][93fordElgin]"
local SLICE = "toggle_SweeperFunctions"

local mods = getActivatedMods()
local function active(id) return mods:contains(id) or mods:contains("\\" .. id) end
if not (active("damnlib") and active("93fordElgin")) then return end

local function confirm(playerObj, vehicle)
    local playerNum = playerObj:getPlayerNum()
    local modal = ISModalDialog:new(0, 0, 250, 150, getText("IGUI_StreetSweeper_EmptyTrunk_Confirm"), true, nil, function(_, button)
        if button.internal == "YES" and CF8K.Sweeper.currentVehicle == vehicle and playerObj:getVehicle() == vehicle then
            CF8K.Sweeper:clearTrunk()
        end
    end, playerNum)
    modal:initialise()
    modal:addToUIManager()
    if JoypadState.players[playerNum + 1] then setJoypadFocus(playerNum, modal) end -- 同 ISVehicleMenu.onSleep
end

local function install()
    local slices = DAMN and DAMN.VehicleMenu and DAMN.VehicleMenu.conditionalSlices
    local original = type(slices) == "table" and slices[SLICE]
    if type(original) ~= "function" then
        print(PREFIX .. " empty trunk confirm fix NOT installed: " .. SLICE .. " missing; re-check upstream.json recheck notes")
        return
    end
    if MSP_SweeperEmptyConfirm and original == MSP_SweeperEmptyConfirm.wrapper then return end
    local function wrapper(radialMenu, playerObj, vehicle, scriptName)
        original({ addSlice = function(_, text, texture, action, ...)
            if text == getText("IGUI_StreetSweeper_EmptyTrunk") then action = function() confirm(playerObj, vehicle) end end
            radialMenu:addSlice(text, texture, action, ...)
        end }, playerObj, vehicle, scriptName)
    end
    slices[SLICE] = wrapper
    MSP_SweeperEmptyConfirm = { original = original, wrapper = wrapper }
    print(PREFIX .. " empty trunk confirm fix installed")
end

Events.OnGameBoot.Add(install)
