--[[
MSP_M577Turret — Lock-Mart M577 的砲塔升降（輪盤選單）常常升不起來，升起的狀態也只有自己的客戶端知道

【上游】Lock-Mart M577（Workshop 3652371248，mod id lockMartM577，作者 KI5／bikinihorst；42.22.2 載入 `42.13/`），
輪盤選單的掛點在 that DAMN Library（Workshop 3171167894，mod id damnlib；42.22.2 載入 `42.20/`）。upstream.json 兩筆都有登記。

【缺陷】lockMartM577 42.13/media/lua/client/lockMartM577_client.lua:57-82 用 damnlib 的 `DAMN.VehicleMenu:registerConditionalSlice`
（damnlib 42.20/media/lua/client/Hooks/DAMN_VehicleMenu.lua:53-62，每次開車內輪盤由 :64-69 逐一呼叫）註冊 slice
`toggle_M577RemoteTurret`。slice 的動作是一個 closure：`vehicle:playPartAnim`、`vehicle:playPartSound(part, player, ...)`、
`door:setOpen`（:68-78）。三個問題：
- 讀的是全域 `player`，不是傳進來的 `playerObj`。原版 client/ISUI/ISInventoryPaneContextMenu.lua:4637、:4642 會把全域 `player`
  設成數字（`playerObj:getPlayerNum()`，對可改名的包或食物開右鍵選單就會設），單機也會。這時呼叫 Java 方法前的型別檢查失敗，
  丟 Lua 錯誤「expected argument of type IsoPlayer, got Double」（LuaJavaInvoker.java:78-86 → MethodArguments.java:86-103，42.22.2），
  `door:setOpen` 不跑：動畫播完彈回、砲塔升不起來。
- 全域 `player` 是 nil 時，MP 客戶端在 Java 方法裡 NPE（FMODSoundEmitter.java:404-416 讀 `character.isInvisible()`），
  被 MethodCaller 吞掉只記 log（MethodCaller.java:34-44），Lua 繼續跑：砲塔在本機升起，沒有聲音、多一筆錯誤。
- 就算整段跑完，`door:setOpen` 也只改客戶端：門的狀態只由伺服器送出（BaseVehicle.java:8296-8304 只在 GameServer.server 標記），
  伺服器與其他玩家不知道砲塔升起，車子重新載入後收回。

【修法】OnGameBoot 時包住 `DAMN.VehicleMenu.conditionalSlices["toggle_M577RemoteTurret"]`：呼叫上游時傳一個只有 `addSlice` 的代理，
上游要不要加 slice、文字、圖示都照上游；上游加 slice 時改成 `radialMenu:addSlice(text, texture, 原版開或關門, playerObj, part)`：
門關著用 `ISVehicleMenu.onOpenDoor`、開著用 `onCloseDoor`（原版 client/Vehicles/ISUI/ISVehicleMenu.lua:1225-1242）。
這是原版開關車門的動作（shared/Vehicles/TimedActions/ISOpenVehicleDoor.lua、ISCloseVehicleDoor.lua）：伺服器在 complete 改門的狀態並
`transmitPartDoor`，所有客戶端都收到同一個門狀態、進存檔，不新增網路指令，也不讀全域 `player`。動畫與聲音由零件腳本的
Open／Close anim（M577GunTrack）照原版開關門播放。上游的 closure 不再被用到。
行為差異：
- 有 Minidoracat Vehicle Manager 時，砲塔升降和其他車門一樣經它的開關門權限檢查，砲塔算 PASSENGER 權限
  （MinidoracatVehicleManager_Actions.lua:24-30、:71-72）；上游的 closure 原本不經任何權限檢查。
- 門被鎖時 `onOpenDoor` 先排解鎖（ISVehicleMenu.lua:1227-1233）；這個零件預設不鎖（VehicleDoor.java:19-23）。

【已知、不處理】砲塔模型在畫面上不會跟著升降，上游原樣在單機也一樣。42.22.2 單機實測（E2E m577turret-mp `--define look=1`，
2026-12-03）：上游原樣升起／收回、本補丁升起／收回、直接 `vehicle:playPartAnim(part, "Open")`、拿掉砲塔零件，
各時間點截圖和收著時逐像素相同（車身範圍 0 個像素差 >30）。引擎照門狀態套 Opened／Closed 姿勢
（BaseVehicle.java:3958-3960；Opened 是 reverse，取最後一格，AnimationTrack.java:377-379），
模型 m577_turret 綁在 gun_bone／gun_bone_hor，`gun_raising` 也確實有動到這兩根骨頭（Vehicles_lockMartM577_Body.fbx），
但畫面上根本沒畫出這個零件的模型（綁定姿勢應高出車頂約 5 單位，截圖裡沒有）。原因在上游模型或引擎（推測，未查到哪一層），
本補丁只修狀態：升起能成功、所有人一致、會存檔、不再報錯。

【為什麼不改上游】兩個上游都宣告 On Lockdown（不得修改、重新打包或散布其檔案）。本補丁不含上游內容，只換 slice 的動作。

【軟依賴】不 require 上游。`getActivatedMods()` 沒有 damnlib 或沒有 lockMartM577（含 `\` 前綴寫法）就直接 return：不註冊事件、
不印 log。OnGameBoot 時找不到這個 slice 就印 NOT installed，上游原樣。再觸發時已經是本補丁的包裝就不再包。

【E2E】`MSP_M577Turret.original` 是上游的 handler；負對照把它放回 `DAMN.VehicleMenu.conditionalSlices["toggle_M577RemoteTurret"]`。

【上游更新時要重核】見 upstream.json lockMartM577、damnlib 兩筆的 recheck；離線測試 scripts/test_m577_turret.lua 的「前提」FAIL＝上游改了。
]]

local PREFIX = "[MinidoracatServerPatchFor42][lockMartM577]"
local SLICE, PART = "toggle_M577RemoteTurret", "M577RemoteTurret"

local mods = getActivatedMods()
local function active(id) return mods:contains(id) or mods:contains("\\" .. id) end
if not (active("damnlib") and active("lockMartM577")) then return end

local function install()
    local slices = DAMN and DAMN.VehicleMenu and DAMN.VehicleMenu.conditionalSlices
    local original = type(slices) == "table" and slices[SLICE]
    if type(original) ~= "function" then
        print(PREFIX .. " turret slice fix NOT installed: " .. SLICE .. " missing; re-check upstream.json recheck notes")
        return
    end
    if MSP_M577Turret and original == MSP_M577Turret.wrapper then return end
    local function wrapper(radialMenu, playerObj, vehicle, scriptName)
        original({ addSlice = function(_, text, texture)
            local part = vehicle:getPartById(PART)
            local toggle = part:getDoor():isOpen() and ISVehicleMenu.onCloseDoor or ISVehicleMenu.onOpenDoor
            radialMenu:addSlice(text, texture, toggle, playerObj, part)
        end }, playerObj, vehicle, scriptName)
    end
    slices[SLICE] = wrapper
    MSP_M577Turret = { original = original, wrapper = wrapper }
    print(PREFIX .. " turret slice fix installed")
end

Events.OnGameBoot.Add(install)
