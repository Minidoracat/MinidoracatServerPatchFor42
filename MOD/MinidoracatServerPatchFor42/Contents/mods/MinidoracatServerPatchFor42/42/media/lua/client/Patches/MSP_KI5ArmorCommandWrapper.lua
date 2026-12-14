--[[
MSP_KI5ArmorCommandWrapper — '67 GT500、'69 Mustang、'82 911 拆掉引擎蓋、裝著強化前保險桿時，保險桿不替引擎吸收損傷，客戶端每拍都報錯

【上游】'67 Shelby GT500（Workshop 3026723485，67gt500）與 '69 Ford Mustang（Workshop 3756938756，69fordMustang）
在 42.22.2 載入 `42.13/`，另有 '82 Porsche 911（Workshop 3379334330，
mod id 82porsche911；42.22.2 載入 `42.20/`），作者 KI5／bikinihorst。全域 KI5 由 that DAMN Library（Workshop 3171167894，
mod id damnlib；42.22.2 載入 `42.20/`）的 shared/DAMN_Parts.lua:14 建立。

【缺陷】各車包 media/lua/client/ 的 67gt500_armor.lua:74、:78、69fordMustang_armor.lua:85、:89 與 82porsche911_armor.lua:54、:58
在「引擎蓋沒裝、前保險桿裝著且不是原廠款、保險桿還有耐久、引擎耐久低於存下的值」時呼叫 `KI5:sendVehicleCommandWrapper`，
但正式服的 MOD 都沒有定義這個函式：每拍丟「attempt to call nil」，引擎不補回、保險桿不扣耐久（2026-12-03 E2E damncmd-mp
觀察輪：8 秒內客戶端的錯誤計數 +6054）。同一個檔其他分支用的是 `DAMN.Armor:setPartCondition`（damnlib client/DAMN_Armor_Client.lua:62-71，
改本機耐久並放進下一次送給伺服器的 updatePartConditions）。

【修法】OnGameBoot 時（全部 client/ Lua 載入後）補上 `KI5:sendVehicleCommandWrapper`：command 是 "setPartCondition" 時照同檔其他分支
呼叫 `DAMN.Armor:setPartCondition`，其他指令不做事。送給伺服器的耐久照樣經過伺服器端的裝甲同步驗證
（server/Patches/damnlib/MSP_DamnArmorCommandGuard.lua）。

【為什麼不改上游】上游宣告 On Lockdown（不得修改、重新打包或散布其檔案）。本補丁不含上游內容，只補一個上游呼叫但沒有定義的函式。

【軟依賴】不 require 上游。是伺服器、沒有 damnlib、或上述車包都沒有（含 `\` 前綴寫法）就直接 return：
不註冊事件、不印 log。OnGameBoot 時全域 KI5 不是表、或已經有人定義這個函式（不管載入順序）也不做事；
DAMN.Armor.setPartCondition 不在時印 NOT installed，上游原樣。

【上游更新時要重核】離線測試 scripts/test_ki5_armor_command_wrapper.lua 的「前提」：正式服 MOD 呼叫這個函式的地方與參數、
DAMN.Armor:setPartCondition 的寫法不變；上游定義了這個函式就退場。
]]

if isServer() then return end
local mods = getActivatedMods()
local function active(id) return mods:contains(id) or mods:contains("\\" .. id) end
if not (active("damnlib") and (active("67gt500") or active("69fordMustang") or active("82porsche911"))) then return end
local PREFIX = "[MinidoracatServerPatchFor42][KI5]"

Events.OnGameBoot.Add(function()
    if type(KI5) ~= "table" or KI5.sendVehicleCommandWrapper ~= nil then return end
    if not (type(DAMN) == "table" and type(DAMN.Armor) == "table" and type(DAMN.Armor.setPartCondition) == "function") then
        print(PREFIX .. " armor command wrapper NOT installed: DAMN.Armor.setPartCondition missing; re-check upstream.json recheck notes")
        return
    end
    function KI5:sendVehicleCommandWrapper(player, part, command, args)
        if command == "setPartCondition" and type(args) == "table" then DAMN.Armor:setPartCondition(part, args.condition) end
    end
end)
