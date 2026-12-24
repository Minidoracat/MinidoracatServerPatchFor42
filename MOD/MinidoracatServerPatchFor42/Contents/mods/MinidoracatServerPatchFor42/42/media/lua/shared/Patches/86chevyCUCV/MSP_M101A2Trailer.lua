--[[
MSP_M101A2Trailer — KI5 M101A2 軍用小拖車：2 條配方讀完雜誌還是不會做、篷布裝不上也拆不下

【上游】'86 Chevrolet CUCVs + M101A2 Trailer（Workshop 3428008364，mod id 86chevyCUCV）；
核對版本為 upstream.json 該筆的 acked_time_updated。

【缺陷】
1. 配方定義名是 `M101A2.MakeTarp`、`M101A2.MakeTrunkLid`（TrailerM101A2cargo_recipes.txt），雜誌教的卻是沒有點的
   `M101A2MakeTarp`、`M101A2MakeTrunkLid`（86chevyCUCV_vehiclesitems.txt 的 LearnedRecipes）。isRecipeKnown 只比配方名、
   MetaRecipe 與譯名（IsoGameCharacter.java:11733-11741），三個都對不上，永遠學不會。
2. 篷布零件 M101A2Tarp 的 area 是 TireRearLeft（template_M101A2_bed_extras.txt），這台拖車沒有這個位置。維修選單照樣給按，
   但走過去那一步因位置不存在直接取消（BaseVehicle.java:8404-8411、PathFindBehavior2.java:546-552），裝、拆都沒反應也沒訊息。
   只有剛用尋路走過一段的第一下會成功：引擎把失敗重試一次，目標變成腳下（同檔 :791-794）。

【修法】
shared Lua 載入時（腳本已全部載入、世界初始化之前，時機同 MSP_KI5PartRecipes.lua）兩端各改一次，不改存檔：
1. `CraftRecipe:Load` 補 `MetaRecipe = <雜誌教的名字>`；Load 只設 body 寫到的欄位（CraftRecipe.java:354-491）。
   角色存的是雜誌教的那個名字，讀過雜誌的舊角色不用重讀。
2. `VehicleScript:Load` 替篷布的 install／uninstall 表補 `area = TireFrontLeft`；LoadPart／LoadTable 併進既有的零件與表
   （VehicleScript.java:909-1010、:1128-1147）。維修選單先看表裡的 area，沒有才用零件的（ISVehiclePartMenu.lua:174、:209）。
   TireFrontLeft 是同系列 M101A3 與 KI5 小拖車篷布用的位置。已生成的拖車共用同一份腳本，馬上生效。
不改零件自己的 area：它還決定近戰打車時打到哪個零件（BaseVehicle.java:9584-9591）。

【為什麼不改上游】
KI5 宣告 On Lockdown，不得修改或重包。原作者修好前由本 MOD 補。

【軟依賴】
沒啟用 86chevyCUCV：什麼都不做、不印 log。啟用時三項各自檢查，上游還是錯的才補，每項印一行 installed 或 skip。
上游若是改零件自己的 area 或在 install／uninstall 表裡加 area、沒加 TireRearLeft 位置，這裡看不出來（Lua 讀不到腳本零件），
仍會補成 TireFrontLeft，照樣裝得上。

【上游更新時要重核】lua scripts/test_m101a2_trailer.lua --mutants；三項都變 skip 就刪掉本檔。
]]

local PREFIX = "[MinidoracatServerPatchFor42][M101A2Trailer]"

local mods = getActivatedMods()
if not (mods:contains("86chevyCUCV") or mods:contains("\\86chevyCUCV")) then return end

local sm = getScriptManager()

-- 沒補時回傳原因。Java 方法丟的例外不會中斷 Lua（MethodCaller.java:34-49），所以用結果判定
local function teach(name, learnt)
    local full = "Base." .. name
    local recipe = sm:getCraftRecipe(full)
    -- 帶點的名字查不到時，引擎會改找 Base.MakeTarp（ScriptBucket.java:252-254、ScriptManager.java:1345-1381）；別人的配方不能動
    if not recipe or recipe:getScriptObjectFullType() ~= full then return "no recipe with this name (renamed upstream)" end
    if recipe:getMetaRecipe() then return "already learnt as " .. recipe:getMetaRecipe() end
    recipe:Load(name, "craftRecipe " .. name .. " { MetaRecipe = " .. learnt .. ", }")
    if recipe:getMetaRecipe() ~= learnt then return "load did not take" end
end

local function moveTarpWork()
    local trailer = sm:getVehicle("Base.TrailerM101A2cargo")
    if not trailer or not trailer:getPartById("M101A2Tarp") then return "trailer or tarp part not found" end
    if trailer:getAreaById("TireRearLeft") then return "the trailer has TireRearLeft now" end
    if not trailer:getAreaById("TireFrontLeft") then return "the trailer has no TireFrontLeft" end
    -- 腳本零件的表 Lua 讀不到，這裡無法核對結果；離線測試與 E2E 驗過
    trailer:Load("TrailerM101A2cargo", "vehicle TrailerM101A2cargo { part M101A2Tarp {"
        .. " table install { area = TireFrontLeft, } table uninstall { area = TireFrontLeft, } } }")
end

-- pcall 只接 Lua 端的錯誤（API 改名之類）：一項失敗不影響另外兩項
local function apply(what, fn, ...)
    local ok, why = pcall(fn, ...)
    if not ok then why = "failed " .. tostring(why) end
    print(PREFIX .. (why and " skip " .. what .. ": " .. why or " installed " .. what))
end

apply("recipe M101A2.MakeTarp", teach, "M101A2.MakeTarp", "M101A2MakeTarp")
apply("recipe M101A2.MakeTrunkLid", teach, "M101A2.MakeTrunkLid", "M101A2MakeTrunkLid")
apply("tarp work position", moveTarpWork)
