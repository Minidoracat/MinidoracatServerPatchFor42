--[[
MSP_MachineryWorldGrinder — 地圖上的原版桌上型砂輪機在 Machinery 認不得：右鍵沒有 Use，伺服器也拒絕操作

【上游】[B42] Machinery（Workshop 3780027195，mod id Machinery；42.22.2 載入 `42/`）。upstream.json 有登記。

【缺陷】原版 tile industry_04_20～23（桌上型砂輪機）有 IsMoveAble 與 CustomItem=Base.Mov_BenchGrinder。地圖區塊第一次從地圖檔
載入時（CellLoader.java:528-547），以及原版放下沒有元件的 moveable 時（ISMoveableSpriteProps.lua:2526-2536），引擎走
GameEntityFactory.CreateIsoEntityFromCellLoading 的 CustomItem 分支（GameEntityFactory.java:83-103，42.22.2），用原版物品腳本
Mov_BenchGrinder 替物件掛上 Script 元件，記成來自物品（EntityScriptInfo.java:28-34 isOriginalIsItem）。元件會存進存檔。
Machinery 的 Registry.getSpriteMatch（shared/Machinery/Registry.lua:296-304）只要 getEntityScriptName（:407-411）回非 nil 就不收，
本意是跳過 Machinery 自己的 entity（:296 註解），實際連原版物品腳本也跳過。於是 getForEntity（:418-426）回 nil：
客戶端 WorldMachines.lua:20-27 不給 Use，伺服器 Service.execute（Service.lua:1453-1455）回 IGUI_Machinery_Error_InvalidMachine。
新探索區域的地圖砂輪機原地就這樣，搬過的一定這樣。Machinery 收的其他地圖機器 tile 沒有 CustomItem，不受影響。

【修法】OnGameBoot 時包住 Machinery.Registry.getEntityScriptName：先呼叫上游函式；有名字、名字不在 Machinery 登記的
entity 腳本表（Registry.entityToMachine，Registry.lua:245-253）、而且物件的 Script 元件（ComponentType.Script，
GameEntity.java:359 getComponent）是來自物品的（isOriginalIsItem），就回 nil，其他照上游。登記過的名字照上游用名字認
（getForEntity，:418-426），getSpriteMatch 本來也只想跳過這些。Machinery 內部都用 `Registry.getEntityScriptName(...)`
查表呼叫，getSpriteMatch、isAdoptedWorldObject、getForEntity、getVariantName、getPowerConfig、伺服器的 Service.execute
都一起改回用 sprite 認機器。sprite 表只收 Machinery 列的機器 sprite，其他 CustomItem 家具與照配方做的 Machinery 機器
（entity 腳本不是物品）結果不變。不加網路指令、不改物品與存檔；
機器狀態沿用上游原地使用的 modData movableData.Machinery（Service.lua:344-389），搬運時原版照樣複製。
客戶端與伺服器都要載到（shared）：只有客戶端有 Use、伺服器沒裝時操作仍被拒。

【為什麼不改上游】上游宣告 On Lockdown（不得修改、重新打包或散布其檔案）。本補丁不含上游內容，只在執行期包一個函式。

【軟依賴】不 require 上游。`getActivatedMods()` 沒有 Machinery（含 `\` 前綴寫法）就直接 return：不註冊事件、不印 log。
OnGameBoot 時找不到 Machinery.Registry.getEntityScriptName、Machinery.Registry.entityToMachine 或 ComponentType.Script
就印 NOT installed，上游原樣。
裝在 OnGameBoot：上游 Registry.lua 載入時用 `function Registry.getEntityScriptName` 定義，比它早裝會被蓋掉。
再觸發時已經是本補丁的包裝就不再包。

【E2E】`MSP_MachineryWorldGrinder.original` 是上游函式；負對照把它放回 Machinery.Registry.getEntityScriptName（客戶端與伺服器各放一次）。

【上游更新時要重核】見 upstream.json Machinery 一筆的 recheck；離線測試 scripts/test_machinery_world_grinder.lua 的「前提」FAIL＝上游改了。
]]

local PREFIX = "[MinidoracatServerPatchFor42][Machinery]"

local mods = getActivatedMods()
if not (mods:contains("Machinery") or mods:contains("\\Machinery")) then return end

local function install()
    local registry = Machinery and Machinery.Registry
    local original = type(registry) == "table" and registry.getEntityScriptName
    local SCRIPT = ComponentType and ComponentType.Script
    if type(original) ~= "function" or type(registry.entityToMachine) ~= "table" or not SCRIPT then
        print(PREFIX .. " world grinder fix NOT installed: Machinery.Registry.getEntityScriptName, Machinery.Registry.entityToMachine or ComponentType.Script missing; re-check upstream.json recheck notes")
        return
    end
    if MSP_MachineryWorldGrinder and original == MSP_MachineryWorldGrinder.wrapper then return end
    local function wrapper(entity)
        local name = original(entity)
        -- 有名字就一定有 Script 元件：GameEntity.getEntityScript 就是讀它（GameEntity.java:137-145，沒有子類別覆寫）
        if name and not registry.entityToMachine[name] and entity:getComponent(SCRIPT):isOriginalIsItem() then return nil end
        return name
    end
    registry.getEntityScriptName = wrapper
    MSP_MachineryWorldGrinder = { original = original, wrapper = wrapper }
    print(PREFIX .. " world grinder fix installed")
end

Events.OnGameBoot.Add(install)
