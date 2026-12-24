--[[
MSP_VehicleFixes — 13 個車輛 MOD 的資料寫錯：零件拆裝沒反應、認不得自己的物品、配方做出別的零件、修理選單是空的

【上游】（Workshop ID；核對版本為 upstream.json 各筆的 acked_time_updated）
lockMartM577 3652371248、86fordE150 2870394916、89defender 3570973322、82oshkoshM911 2618213077、
rSemiTruck 3409472393、90pierceArrow 2942793445、63beetle 3005903549、Lawnmower 3776694741、
damnlib 3171167894、KI5campers 3670064951、ATA_Mustang 3405178154、ATA_Samara 3432014439、76chevyKseries 3161951724

【缺陷】
1. 拆裝位置：零件寫的 area 這台車沒有。選單照樣給按，走過去那一步因位置不存在直接取消、沒有訊息
   （BaseVehicle.java:8404-8411、PathFindBehavior2.java:546-552）。剛走過一段路的第一下會成功（引擎重試一次、
   目標變成腳下，同檔 :791-794），所以玩家遇到的是時好時壞。
2. 零件收的物品名漏了模組或寫錯模組，手上有那個零件也裝不回去（M577 擋風玻璃、Quint 消防車無線電、63 金龜車 HP 備胎）。
3. 割草機小拖車的輪胎要先裝煞車，車上沒有煞車這個零件：拆得下、裝不回。
4. 兩座的 63 Buggy 沿用四座金龜車的車內行李廂，要坐第 3、4 個座位才打得開。
5. 兩條配方的產物寫成別的零件：C/K 後側窗、Shasta 露營車側翼。
6. 10 條修理的 Require 或材料漏了模組、寫錯模組：查不到就沒有「修理」選項，或整排都不能按。
7. 載車拖車的電池格是內部用的，同 MOD 其他會生成的拖車都設 `category = nodisplay` 不列出來，只有這台漏寫。
8. ’76 K30 單排座雙後輪款的車頂備胎架引用的範本名字打錯（template_CH76_spareTires.txt:198 的 `DAMNSpareTireRoof`，
   應為 `CH76SpareTireRoof`），零件只剩 itemType 一行：沒有拆裝表、位置與模型，維修選單沒有安裝選項。沒寫 `specificItem = false`，
   載入時輪胎名又被接上車種編號（VehicleScript.java:509-519），變成不存在的物品。

【修法】
shared Lua 載入時（腳本已全部載入、世界初始化之前，時機同 MSP_KI5PartRecipes.lua）兩端各改一次記憶體裡的腳本，不改存檔（7 補回的電池例外）；
已生成的車共用同一份腳本，馬上生效。目前的值等於已知的錯誤值才改，不符就跳過並印一行原因。
- 1～4 用 `VehicleScript:Load` 併進只寫了要補的欄位的一小段：table、container 是併入，itemType 是整份替換
  （VehicleScript.java:909-1010、:1071-1147）。維修選單先看拆裝表的 area，沒有才用零件自己的
  （ISVehiclePartMenu.lua:174、:209）；不改零件自己的 area，它還決定近戰打車時打到哪個零件（BaseVehicle.java:9584-9591）。
- 5 用 `OutputMapper:setDefaultOutputEntree` 只換產物（OutputMapper.java:53-56），材料與學法不動。
- 6 逐格換掉錯的名字，條數、順序、技能、用量、倍率都不動：多人用「第幾條、第幾個材料」傳
  （ISFixVehiclePartAction.lua:67-75）。`Fixing:Load` 會追加，不能用。
- 7 補上 `category = nodisplay`（維修視窗的清單跳過它，ISVehicleMechanics.lua:53；每台車載入時重讀，VehicleParts.java:304），
  並清掉拆卸表的 `test`：右鍵點視窗裡的車圖還是選得到它（:953-1029），沒有 test 就不能拆（BaseVehicle.java:8458-8467）。
  電池已經不在的拖車，伺服器（或單機）載入它時照新生的車補一顆，每台只補一次；電池和記號跟著車存檔，停用本 MOD 也留著。
- 8 照同系列正常車款的寫法重載這個零件：先從上游自己的 `CH76SpareTireRoof` 範本複製整個零件（VehicleScript.java:1149-1190、:1264-1290），
  再把輪胎改成上游原本那一行（同系列另一台雙後輪款也只收這一種）。腳本載完才複製不會少縮放一次：載完那一步只縮放車體的模型與位置，
  不縮放零件的模型（VehicleScript.java:436-487）。

【為什麼不改上游】
KI5 與 damnlib 宣告 On Lockdown，不得修改或重包；其他 MOD 也不搬運。原作者修好前由本 MOD 補。

【軟依賴】
每一項各自看上游有沒有啟用；沒啟用就什麼都不做、不印 log。

【上游更新時要重核】lua scripts/test_vehicle_fixes.lua --mutants；某一項變 skip 就刪掉那一項，全部 skip 就刪掉本檔。
Buggy 行李廂的 test Lua 讀不到，只能看座位數，上游改了什麼要自己看（template_BTL63_trunk.txt、63beetleBuggy.txt）；
載車拖車電池的 category 也讀不到，上游自己藏了就刪掉第 7 段（trailer_cartrailer.txt）。
第 8 段的模型位移 Lua 也讀不到，同系列 76chevyK20 的備胎架改了位置就跟著上游走，不用改這裡。
]]

local PREFIX = "[MinidoracatServerPatchFor42][VehicleFixes]"

local sm = getScriptManager()
local mods = getActivatedMods()
local order, count = {}, {}

-- fn 沒補時回傳原因。pcall 只接 Lua 端的錯誤（API 改名之類），一項失敗不影響其他項；Java 方法丟的例外不會中斷 Lua
-- （MethodCaller.java:34-49），所以讀得回來的都讀回來核對
local function apply(mod, what, fn, ...)
    if not (mods:contains(mod) or mods:contains("\\" .. mod)) then return end
    if not count[mod] then
        count[mod] = 0
        order[#order + 1] = mod
    end
    local ok, why = pcall(fn, ...)
    if ok and not why then
        count[mod] = count[mod] + 1
        return
    end
    print(PREFIX .. " skip " .. mod .. " " .. what .. ": " .. (ok and why or "failed " .. tostring(why)))
end

-- 腳本零件的欄位 Lua 讀不到，借一個不屬於任何車的 VehiclePart 來讀（每次都直接讀腳本零件，VehiclePart.java:127-142）
local probe
local function find(vehicle, id)
    local full = "Base." .. vehicle
    local v = sm:getVehicle(full)
    local part = v and v:getFullName() == full and v:getPartById(id)
    if not part then return nil end
    probe = probe or VehiclePart.new(nil)
    probe:setScriptPart(part)
    return v
end

local function merge(v, id, body)
    v:Load(v:getName(), "vehicle " .. v:getName() .. " { part " .. id .. " {" .. body .. " } }")
end

-- getFullName 比對：擋 module imports 的退回查找
local function missing(list)
    for full in list:gmatch("[^;]+") do
        local item = sm:getItem(full)
        if not item or item:getFullName() ~= full then return "no item " .. full end
    end
end

-- Java 清單印出來的樣子
local function shown(list) return "[" .. list:gsub(";", ", ") .. "]" end

local function area(vehicle, id, bad, good)
    local v = find(vehicle, id)
    if not v then return "part not found" end
    if probe:getArea() ~= bad then return "position is " .. tostring(probe:getArea()) .. " now" end
    if v:getAreaById(bad) then return "the vehicle has " .. bad .. " now" end
    if probe:getTable("install").area or probe:getTable("uninstall").area then return "has its own position now" end
    if not v:getAreaById(good) then return "the vehicle has no " .. good end
    merge(v, id, " table install { area = " .. good .. ", } table uninstall { area = " .. good .. ", }")
    if probe:getTable("install").area ~= good or probe:getTable("uninstall").area ~= good then return "load did not take" end
end

local function items(vehicle, id, bad, good)
    local v = find(vehicle, id)
    if not v then return "part not found" end
    local now = tostring(probe:getItemType())
    if now ~= shown(bad) then return "accepts " .. now .. " now" end
    local no = missing(good)
    if no then return no end
    merge(v, id, " itemType = " .. good .. ",")
    if tostring(probe:getItemType()) ~= shown(good) then return "load did not take" end
end

local function requires(vehicle, id, gone, good)
    local v = find(vehicle, id)
    if not v then return "part not found" end
    local now = probe:getTable("install").requireInstalled
    if now ~= gone .. ";" .. good then return "requires " .. tostring(now) .. " now" end
    if v:getPartById(gone) then return "the vehicle has " .. gone .. " now" end
    if not v:getPartById(good) then return "the vehicle has no " .. good end
    merge(v, id, " table install { requireInstalled = " .. good .. ", }")
    if probe:getTable("install").requireInstalled ~= good then return "load did not take" end
end

local function buggyTrunk()
    local v = find("63beetleBuggy", "BTL63InnerTrunk")
    if not v or not probe:isContainer() then return "part not found" end
    if v:getPassengerCount() ~= 2 then return "has " .. v:getPassengerCount() .. " seats now" end
    merge(v, "BTL63InnerTrunk", " container { test = DAMN.ContainerAccess.TrunkInner, }")
end

-- 要在世界字典解析產物（OnPostWorldDictionaryInit）之前換，之後再換不會生效
local function output(name, bad, good)
    local full = "Base." .. name
    local recipe = sm:getCraftRecipe(full)
    if not recipe or recipe:getScriptObjectFullType() ~= full then return "no recipe with this name" end
    local outs = recipe:getOutputs()
    if outs:size() ~= 1 or outs:get(0):getOriginalLine() ~= "item 1 " .. bad then return "output changed upstream" end
    if not outs:get(0):getPossibleResultItems():isEmpty() then return "the world is already loaded" end
    local no = missing(good)
    if no then return no end
    outs:get(0):getOutputMapper():setDefaultOutputEntree(good)
end

-- 漏了模組的材料換成 Base. 的同名物品；已經寫全名的原封不動。上游漏寫的只有這四種，別的短名沒核對過，整條不動
local SHORT = { SheetMetal = true, SmallSheetMetal = true, BlowTorch = true, Screws = true }
local function material(x)
    local name = x:getFixerName()
    if name:find(".", 1, true) then return x end
    if not SHORT[name] then error("unknown material " .. name, 0) end
    local no = missing("Base." .. name)
    if no then error(no, 0) end
    return Fixing.Fixer.new("Base." .. name, x:getFixerSkills(), x:getNumberOfUse())
end

local function repair(full, bad, good)
    local f = sm:getFixing(full)
    if not f or f:getScriptObjectFullType() ~= full then return "no repair with this name" end
    local need, fixers, global = f:getRequiredItem(), f:getFixers(), f:getGlobalItem()
    if tostring(need) ~= shown(bad) then return "repairs " .. tostring(need) .. " now" end
    local no = missing(good)
    if no then return no end
    -- 全部算好才寫：有一個材料查不到就整條不動
    local newGlobal = global and material(global)
    local new, changed = {}, bad ~= good or newGlobal ~= global
    for i = 0, fixers:size() - 1 do
        new[i] = material(fixers:get(i))
        changed = changed or new[i] ~= fixers:get(i)
    end
    if not changed then return "fixed upstream" end
    local i = 0
    for item in good:gmatch("[^;]+") do
        need:set(i, item)
        i = i + 1
    end
    for j = 0, fixers:size() - 1 do fixers:set(j, new[j]) end
    if global then f:setGlobalItem(newGlobal) end
end

-- ===== 1. 拆裝位置 =====
apply("lockMartM577", "Muffler", area, "lockMartM577", "Muffler", "TruckBed", "TireRearRight")
apply("lockMartM577", "HeadlightRearLeft", area, "lockMartM577", "HeadlightRearLeft", "TruckBed", "TireRearLeft")
apply("lockMartM577", "HeadlightRearRight", area, "lockMartM577", "HeadlightRearRight", "TruckBed", "TireRearRight")
for _, v in ipairs({ "", "dnd", "ksp", "long", "mccoy", "med", "slide", "so" }) do
    apply("86fordE150", "E150Divider on 86fordE150" .. v, area, "86fordE150" .. v, "E150Divider", "RearRightDoor", "SeatFrontRight")
end
apply("89defender", "DAMNMudflaps", area, "Trailer89defender", "DAMNMudflaps", "TireRearRight", "TireFrontRight")
apply("82oshkoshM911", "Windshield", area, "TrailerM129van", "Windshield", "Engine", "TireFrontLeft")
apply("rSemiTruck", "HeadlightRearLeft", area, "SemiTrailerCartrailer", "HeadlightRearLeft", "TruckBed", "TireRearLeft")
apply("rSemiTruck", "HeadlightRearRight", area, "SemiTrailerCartrailer", "HeadlightRearRight", "TruckBed", "TireRearRight")

-- ===== 2. 零件收的物品 =====
apply("lockMartM577", "Windshield", items, "lockMartM577", "Windshield", "lockMartM577Windshield2", "Base.lockMartM577Windshield2")
apply("90pierceArrow", "Radio", items, "90pierceArrowQuint", "Radio", "Radio.HamRadio2", "Base.HamRadio2")
apply("63beetle", "DAMNSpareTire", items, "63beetleHP", "DAMNSpareTire",
    "Base.63vwStockTire1;63beetleTireSlick3;damnCraft.SmallTire1", "Base.63vwStockTire1;Base.63beetleTireSlick3;damnCraft.SmallTire1")

-- ===== 3. 輪胎的安裝前置；4. Buggy 車內行李廂 =====
apply("Lawnmower", "TireFrontLeft", requires, "RidingMower_Trailer", "TireFrontLeft", "BrakeFrontLeft", "SuspensionFrontLeft")
apply("Lawnmower", "TireFrontRight", requires, "RidingMower_Trailer", "TireFrontRight", "BrakeFrontRight", "SuspensionFrontRight")
apply("63beetle", "BTL63InnerTrunk", buggyTrunk)

-- ===== 5. 配方產物 =====
apply("damnlib", "3rdGenChevyCKseriesMakeBackSideWindow", output, "3rdGenChevyCKseriesMakeBackSideWindow",
    "Base.3rdGenChevyCKseriesRearSideWindow2", "Base.3rdGenChevyCKseriesBackSideWindow2")
apply("KI5campers", "61shastaCamperMakeWings", output, "61shastaCamperMakeWings",
    "Base.61shastaCamperToolboxLid2", "Base.61shastaCamperWings")

-- ===== 6. 修理 =====
for name, item in pairs({ ArmorBullbar = "SemiTruckBullbar_Item2", ArmorFront = "SemiTruckArmorFront_Item2",
    ArmorRear = "SemiTruckArmorRear_Item2", ArmorDoor = "SemiTruckArmorDoor_Item2" }) do
    apply("rSemiTruck", "Fix " .. name, repair, "Rotators.Fix " .. name .. " Welding", item, "Base." .. item)
end
for _, name in ipairs({ "Fix HoodATAMustang Welding", "Fix HoodATAMustang" }) do
    apply("ATA_Mustang", name, repair, "Base." .. name, "ATAMustangHood2Item3;ATAMustangHood3Item3;ATAMustangHood4Item3",
        "ATA2.ATAMustangHood2Item3;ATA2.ATAMustangHood3Item3;ATA2.ATAMustangHood4Item3")
end
for _, name in ipairs({ "Fix HoodATASamara Welding", "Fix HoodATASamara" }) do -- 這兩條只有材料寫錯
    apply("ATA_Samara", name, repair, "Base." .. name, "ATA2.ATASamaraHood2Item3;ATA2.ATASamaraHood3Item3",
        "ATA2.ATASamaraHood2Item3;ATA2.ATASamaraHood3Item3")
end
for _, name in ipairs({ "Fix USMIL Seat", "Fix USMIL Seat 1" }) do
    apply("damnlib", name, repair, "Base." .. name, "damnCraft.Seat0;damnCraft.Seat1front;damnCraft.Seat1rear;damnCraft.Seat2",
        "USMIL.Seat0;USMIL.Seat1front;USMIL.Seat1rear;USMIL.Seat2")
end

-- ===== 7. 載車拖車的電池格 =====
apply("rSemiTruck", "Battery", function()
    local v = find("SemiTrailerCartrailer", "Battery")
    if not v then return "part not found" end
    local now = tostring(probe:getItemType()) .. " " .. tostring(probe:getLuaFunction("create")) .. " " .. tostring((probe:getTable("uninstall") or {}).test)
    if now ~= "[Base.CarBattery2] Vehicles.Create.Battery Vehicles.UninstallTest.Battery" then return "is " .. now .. " now" end
    merge(v, "Battery", " category = nodisplay, table uninstall { test = , }")
    if probe:getTable("uninstall").test then return "load did not take" end
    if isClient() then return end
    Events.OnSpawnVehicleEnd.Add(function(vehicle)
        if vehicle:getScriptName() ~= "Base.SemiTrailerCartrailer" then return end
        local part = vehicle:getPartById("Battery")
        local data = part:getModData()
        if part:getInventoryItem() or data.MSP_batteryRefilled then return end
        Vehicles.Create.Battery(vehicle, part)
        data.MSP_batteryRefilled = true
        vehicle:transmitPartItem(part)
    end)
end)

-- ===== 8. K30 單排座雙後輪款的車頂備胎架 =====
apply("76chevyKseries", "DAMNSpareTireRoof", function()
    local car, id, rack, tire = "76chevyK30SCdually", "DAMNSpareTireRoof", "CH76Roofrack", "Base.76chevyKseriesTire2"
    local v = find(car, id)
    if not v then return "part not found" end
    local now = tostring(probe:getItemType()) .. " " .. tostring(probe:getArea())
    if now ~= "[" .. tire .. "2] nil" then return "is " .. now .. " now" end
    if probe:getTable("install") or probe:getTable("uninstall") then return "has its own install table now" end
    if not v:getPartById(rack) then return "the vehicle has no " .. rack end
    if not v:getAreaById("Roofrack") then return "the vehicle has no Roofrack" end
    if not sm:getVehicleTemplate("Base.CH76SpareTireRoof") then return "no template CH76SpareTireRoof" end
    local no = missing(tire)
    if no then return no end
    v:Load(car, "vehicle " .. car .. " { template = CH76SpareTireRoof/part/" .. id .. ", part " .. id .. " { itemType = " .. tire .. ", } }")
    find(car, id) -- 複製範本會換成新的零件物件
    if tostring(probe:getItemType()) ~= "[" .. tire .. "]" or probe:getArea() ~= "Roofrack"
        or (probe:getTable("install") or {}).requireInstalled ~= rack or not probe:getTable("uninstall") then return "load did not take" end
end)

for _, mod in ipairs(order) do
    if count[mod] > 0 then print(PREFIX .. " installed " .. mod .. ": " .. count[mod]) end
end
