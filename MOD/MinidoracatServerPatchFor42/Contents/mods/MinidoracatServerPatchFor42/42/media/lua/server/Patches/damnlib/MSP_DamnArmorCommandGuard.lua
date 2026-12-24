--[[
MSP_DamnArmorCommandGuard — damnlib 裝甲同步指令的伺服器端驗證

【上游】that DAMN Library（Workshop 3171167894，mod id damnlib，作者 KI5／bikinihorst；42.22.2 載入 `42.20/`），
以及下面 ARMOR 表各 KI5 車輛 MOD 的客戶端裝甲程式。upstream.json 有登記本補丁的各筆都要照它的 recheck 重核
（上游宣告 On Lockdown，repo 不留上游快照）。

【缺陷】裝甲同步的兩個伺服器處理器（42.20/media/lua/server/Commands/DAMN_Armor.lua 的 savePartsCondition、
updatePartConditions）缺少伺服器端驗證；同目錄 DAMN_Data.lua 的 setPartModData 也缺少伺服器端驗證。
細節不寫在公開檔。正常遊玩時裝甲同步的兩個指令只由有裝甲程式的車（客戶端 DAMN.Armor:add 登記的車種）
上的玩家客戶端自動送；正式服的 MOD 沒有送 setPartModData 的。

【修法】在 OnInitGlobalModData 包住這三個處理器（處理器在呼叫當下從表上查，DAMN_Server.lua:36，換表上的欄位就生效）。
裝甲同步的兩個：交給上游前檢查送的人、車種與送上來的耐久，不合格的整筆或該項不交給上游。setPartModData：沒有合法的送出者，
帶資料的請求整筆不交給上游。判斷規則與理由寫在本 repo 不公開的維護文件。
ARMOR 表是上游客戶端會替它送的車種：伺服器不載 client/，只能照抄正式服各 MOD 的登記。FLOOR 表是各車裝甲程式的固定下限。
拒絕時每個玩家第 1、10、100…次各印一行（行數隨次數取對數成長）。
裝甲同步的兩個處理器有一個不在就印 NOT installed、這兩個都不包，setPartModData 照樣包；setPartModData 不在時只包另外兩個。
已經是本補丁的包裝就不再包。裝好後上游 reload 少了一個時，另一個留著本補丁的包裝（照樣檢查），補回時認得出來、不包第二層。只在 isServer()（專用服、合作主機）安裝：
單機的指令經 SinglePlayerServer 在本機觸發 OnClientCommand（同 MSP_DamnItemCommandGuard），玩家沒有對手，不包。
API：BaseVehicle.getClosestPointOnExtents（BaseVehicle.java:5005-5031，回傳到車身矩形邊的距離平方）、GameTime.getServerTimeMills
（GameTime.java:158-172，伺服器是 nanoTime）、VehiclePart.setCondition 夾在 0～100（VehiclePart.java:870-872）、IsoMovingObject.getMovingSquare
（IsoMovingObject.java:537-539）、IsoGridSquare.getZ（IsoGridSquare.java:7214-7216）。

【為什麼不改上游】上游宣告 On Lockdown（不得修改、重新打包或散布其檔案）。本補丁不含上游內容，只換三個表欄位；
ARMOR 與 FLOOR 表是從各車輛 MOD 的客戶端裝甲程式抄下的車種、零件名與數字。

【軟依賴】不 require 上游。不是伺服器、或 getActivatedMods() 沒有 damnlib 就直接 return：不註冊事件、不印 log。

【E2E】MSP_DamnArmorCommandGuard.original／saveOriginal／dataOriginal 是上游三個處理器；負對照把 DAMN.ServerHandlers 的
updatePartConditions、savePartsCondition、setPartModData 設回這三個。

【上游更新時要重核】離線測試 scripts/test_damn_armor_command_guard.lua 的「前提」照 scripts/ki5trim/prodmods.txt 載入正式服
MOD 的裝甲程式：登記的車種要等於 ARMOR；每個固定下限要在 EXPECTED 那幾台車登記的裝甲程式裡，數值與呼叫那行和前 10 行的內容
要等於 EXPECTED；damnlib 的 tireRFSCondition 要等於 RFS_COND；送耐久的寫法、damnlib 伺服器處理器的清單要和現在相同；
不符就 FAIL，照印出的差異改這裡與 EXPECTED。
]]

local PREFIX = "[MinidoracatServerPatchFor42][damnlib]"

if not isServer() then return end
local mods = getActivatedMods()
if not (mods:contains("damnlib") or mods:contains("\\damnlib")) then return end

local UPDATE, SAVE, DATA = "updatePartConditions", "savePartsCondition", "setPartModData"
local NEAR = 3
local RECENT_MS = 10000
local RFS_COND = 25 -- DAMN_Armor_Client.lua:12、:36-41
local TIRES = { TireFrontLeft = true, TireFrontRight = true, TireRearLeft = true, TireRearRight = true }

-- 有裝甲程式的車種（各 MOD 客戶端 DAMN.Armor:add 登記的，Base. 省略）
local ARMOR = {}
for _, list in ipairs({
    -- 49powerWagon client/49powerwagon_armor.lua
    "49powerWagon 49powerWagonMP 49powerWagonPA 49powerWagonPD",
    -- 63Type2Van client/63type2van_armor.lua
    "63Type2Van 63Type2VanApocalypse 63Type2VanHippie 63Type2VanMilitary",
    -- 63beetle client/63beetle_armor.lua
    "63beetle 63beetleHP 63beetleBuggy",
    -- 67gt500 client/67gt500_armor.lua
    "67gt500 67gt500e",
    -- 69charger client/69charger_armor.lua
    "69chargerRT 69charger500 69chargerDaytona 69charger440 69chargerDemon",
    -- 69fordMustang client/69fordmustang_armor.lua
    "69fordMustangBoss302 69fordMustangBoss429 69fordMustangMach1 69fordMustangEV6 69fordMustangTBC 69fordMustangUBC",
    -- 69mini client/69mini_armor.lua
    "69mini 69miniIJ 69miniMrB 69miniPS 69miniUnionJack",
    -- 70roadRunner client/70roadrunner_armor.lua
    "70roadRunner",
    -- 75grandPrix client/75grandprix_armor.lua
    "75grandPrixSJ 75grandPrixLJ 75grandPrixHurst",
    -- 76chevyKseries client/76chevykseries_armor.lua
    "76chevyK10 76chevyK20 76chevyK20BigRed 76chevyK20utility 76chevyK30CC 76chevyK30CCdually 76chevyK30CCutility",
    "76chevyK30SCdually 76chevyK10spirit 76chevyK10fd 76chevyK20fd 76chevyK30CCfd 76chevyC30SCwrecker 76chevyC30CCwrecker",
    "76chevyK30SCwrecker 76chevyK30CCwrecker 76chevyK30CCduallyS 76chevySuburban 76chevySuburban2 76chevyBlazer",
    -- 82oshkoshM911 client/82oshkoshm911_armor.lua
    "82oshkoshM911 82oshkoshM911B",
    -- 82porsche911 client/82porsche911_armor.lua
    "82porsche911turbo 82porsche911rwb 82porsche911sc 82porsche911targa",
    -- 83amgeneralM923 client/83amgeneralm923_armor.lua
    "83amgeneralM923",
    -- 84buickElectra client/84buickelectra_armor.lua
    "84buickElectraSedan 84buickElectraCoupe",
    -- 84cadillacDeVille client/84cadillacdeville_armor.lua
    "84cadillacDeVilleSedan 84cadillacDeVilleCoupe",
    -- 84merc client/84mercw460_armor.lua
    "84mercLWB2 84mercLWB4 84mercSWB 84mercLWB4M",
    -- 85buickLeSabre client/85buicklesabre_armor.lua
    "85buickLeSabreSedan 85buickLeSabreCoupe 85buickLeSabreWagon 85buickLeSabreWagon2",
    -- 85chevyCaprice client/85chevycaprice_armor.lua
    "85chevyCapriceSedan 85chevyCapriceCoupe 85chevyCapriceWagon 85chevyCapriceWagon2 85chevyImpalaSedanAirport",
    "85chevyImpalaSedanBCS 85chevyImpalaSedanCLPD 85chevyImpalaSedanFD 85chevyImpalaSedanKSP 85chevyImpalaSedanLCPD",
    "85chevyImpalaSedanMCS 85chevyImpalaSedanMPD 85chevyImpalaSedanPD 85chevyImpalaSedanPDu 85chevyImpalaSedanPrison",
    "85chevyImpalaSedanRanger 85chevyImpalaSedanTaxi 85chevyImpalaSedanWPPD",
    -- 85chevyStepVan client/85chevystepvan_armor.lua
    "85chevyStepVan 85chevyStepVanSWAT",
    -- 85oldsmobileDelta88 client/85oldsmobiledelta88_armor.lua
    "85oldsmobileDelta88Sedan 85oldsmobileDelta88Coupe 85oldsmobileDelta88Wagon 85oldsmobileDelta88Wagon2",
    -- 85pontiacParisienne client/85pontiacparisienne_armor.lua
    "85pontiacParisienneSedan 85pontiacParisienneWagon 85pontiacParisienneWagon2",
    -- 86chevyCUCV client/86chevycucv_armor.lua
    "86chevyM1008 86chevyM1009 86chevyM1009mp 86chevyK5blazer 86chevyK5pd 86chevyK5ksp 86chevyM1010 86chevyM1028 86chevyM1031",
    -- 86fordE150 client/86forde150_armor.lua
    "86fordE150 86fordE150dnd 86fordE150long 86fordE150slideSpiffo 86fordE150mm 86fordE150pd 86fordE150slide 86fordE150so",
    "86fordE150ksp 86fordE150med 86fordE150mccoy 86fordE150longW",
    -- 86oshkoshP19A client/86oshkoshp19a_armor.lua
    "86oshkoshUSMC 86oshkoshKYFD 86oshkoshFRTR55",
    -- 87chevySuburban client/87chevysuburban_armor.lua
    "87chevySuburban 87chevySuburbanOP 87chevySuburbanCUCV 87chevySuburbanDually",
    -- 87toyotaMR2 client/87toyotamr2_armor.lua
    "87toyotaMR2 87toyotaMR2c",
    -- 89defender client/89defender_armor.lua
    "89defender90 89defender90utility 89defender110 89defender110utility 89defender130 89defenderWolf",
    -- 89dodgeCaravan client/89dodgecaravan_armor.lua
    "89dodgeCaravan 89dodgeCaravanLE 89dodgeCaravanNomad",
    -- 89trooper client/89trooper_armor.lua
    "89trooper 89trooperRS 89trooperOP",
    -- 89volvo200 client/89volvo200_armor.lua
    "89volvo242turbo 89volvo244sedan 89volvo245wagon",
    -- 90bmwE30 client/90bmwe30_armor.lua
    "90bmwE30cabrio 90bmwE30m3 90bmwE30sedan2 90bmwE30sedan4 90bmwE30touring",
    -- 90fordF350ambulance client/90fordf350ambulance_armor.lua
    "90fordF350ambulance 90fordF350SWAT",
    -- 90pierceArrow client/90piercearrow_armor.lua
    "90pierceArrow 90pierceArrowQuint",
    -- 91geoMetro client/91geometro_armor.lua
    "91geoMetro",
    -- 91range client/91range_armor.lua
    "91range 91range2",
    -- 92amgeneralM998 client/92amgeneralm998_armor.lua
    "92amgeneralM998",
    -- 92fordCVPI client/92fordcvpi_armor.lua
    "92fordCVPI 92fordCVPI2 92fordCVPI2ksp 92fordCVPItaxi 92fordCVPIunmarked 92fordCV 92fordCVPI2so 92fordCVPI2sup",
    "92fordCVPIfd 92fordCVPI2kspst 92fordCVPIpdu",
    -- 92nissanGTR client/92nissangtr_armor.lua
    "92nissanGTR 92nissanGTRlhd",
    -- 93chevySuburban client/93chevysuburban_armor.lua
    "93chevySuburban 93chevySuburbanfbi 93chevySuburbanfd 93chevySuburbanksp 93chevySuburbanpd 93chevySilveradoCCdually",
    "93chevySilveradoCC 93chevySilveradoCClong 93chevySilveradoCClongfd 93chevySilveradoSC 93chevySilveradoSClong",
    "93chevySilveradoSClongFossoil 93chevySilveradoXC 93chevySilveradoXClong 93chevySilveradoXClongMcCoy",
    "93chevySilveradoSCdually 93chevySilveradoXClongRanger 93chevySuburbanpdu 93chevySilveradoXCdually 93chevySuburbanDually",
    "93chevySilveradoK3500flatbed 93chevySilveradoK3500wrecker 93chevySilveradoPW",
    -- 93fordElgin client/93fordelgin_armor.lua
    "93fordElgin 93fordElginSpec",
    -- 93fordF350 client/93fordf350_armor.lua
    "93fordF150 93fordF250 93fordF350 93fordF350dually 93fordF350fd 93fordF350pd 93fordF350so 93fordF350utility",
    "93fordF350utilityDpw 93fordF350utilityFd 93fordF150S 93fordF350CCflatBed 93fordF350SCflatBed 93fordF450ambulance",
    "93fordF450box 93fordF450CCwrecker 93fordF450dump 93fordF450SCwrecker",
    -- 93fordTaurus client/93fordtaurus_armor.lua
    "93fordTaurus 93fordTaurusSHO 93fordTaurusWagon",
    -- 95impreza client/95impreza_armor.lua
    "95impreza 95imprezalhd",
    -- 96lancerEVO client/96lancerevo_armor.lua
    "96lancerEVO 96lancerEVOlhd",
    -- KI5campers client/ki5campers_armor.lua
    "Trailer87Scamp13 Trailer87Scamp16 Trailer61Bambi16 Trailer54FlyingCloud22 Trailer61Airflyte Trailer61Astrodome",
    -- lockMartM577 client/lockmartm577_armor.lua
    "lockMartM577",
}) do
    for name in list:gmatch("%S+") do ARMOR["Base." .. name] = true end
end

-- 車種全名 → 零件 → 固定下限（客戶端裝甲程式「低於 N 就設成 N」）；{ N, 物品 } 是只在裝著那個物品時
local FLOOR = {}
local function floor(scripts, parts)
    for _, s in ipairs(scripts) do
        local t = FLOOR["Base." .. s] or {}
        FLOOR["Base." .. s] = t
        for part, c in pairs(parts) do t[part] = c end
    end
end
local function tires(c, item)
    local f = { c, item }
    return { TireFrontLeft = f, TireFrontRight = f, TireRearLeft = f, TireRearRight = f }
end
-- 86oshkoshP19A（2566953935）42.13/media/lua/client/86oshkoshP19A_armor.lua:67、:145-147
floor({ "86oshkoshUSMC", "86oshkoshKYFD", "86oshkoshFRTR55" }, { Engine = 19 })
-- 82oshkoshM911（2618213077）42.20/media/lua/client/82oshkoshM911_armor.lua:65、:70、:75、:153-154
floor({ "82oshkoshM911", "82oshkoshM911B" }, { Engine = 19, M911Trunk = 14, M911Toolbox = 26 })
-- 83amgeneralM923（2811383142）42.20/media/lua/client/83amgeneralM923_armor.lua:14-16
floor({ "83amgeneralM923" }, { M923Trunk = 100 })
-- 92nissanGTR（2846036306）42.20/media/lua/client/92nissanGTR_armor.lua:18-20（輪胎 Base.R32TireA）、:209-210
floor({ "92nissanGTR", "92nissanGTRlhd" }, tires(25, "Base.R32TireA"))
-- 49powerWagon（2900580391）42.20/media/lua/client/49powerWagon_armor.lua:162-168、:177-180
floor({ "49powerWagon", "49powerWagonMP", "49powerWagonPA", "49powerWagonPD" }, { TruckBed = 100, FakeDoor = 100, FakeWindow = 100 })
-- 89trooper（2932549988）42.20/media/lua/client/89trooper_armor.lua:16、:197-199
floor({ "89trooper", "89trooperRS", "89trooperOP" }, { GasTank = 25 })
-- 90pierceArrow（2942793445）42.13/media/lua/client/90pierceArrow_armor.lua:16、:21、:26、:173-174
floor({ "90pierceArrow", "90pierceArrowQuint" }, { GasTank = 25, ARRWTrunk = 49, TrunkDoorRear = 33 })
-- 92fordCVPI（2962175696）42.13/media/lua/client/92fordCVPI_armor.lua:16、:182-192
floor({ "92fordCVPI", "92fordCVPI2", "92fordCVPI2ksp", "92fordCVPItaxi", "92fordCVPIunmarked", "92fordCV", "92fordCVPI2so",
    "92fordCVPI2sup", "92fordCVPIfd", "92fordCVPI2kspst", "92fordCVPIpdu" }, { GasTank = 25 })
-- 63beetle（3005903549）42.20/media/lua/client/63beetle_armor.lua:160-166（只有 Buggy）
floor({ "63beetleBuggy" }, { EngineDoor = 30 })
-- 63Type2Van（3041122351）42.20/media/lua/client/63Type2Van_armor.lua:19-22（輪胎 Base.63Type2VanTireOffroad2）、:179-182
floor({ "63Type2Van", "63Type2VanApocalypse", "63Type2VanHippie", "63Type2VanMilitary" }, tires(20, "Base.63Type2VanTireOffroad2"))
-- 87chevySuburban（3196180339）42.20/media/lua/client/87chevySuburban_armor.lua:16、:199-202
floor({ "87chevySuburban", "87chevySuburbanOP", "87chevySuburbanCUCV", "87chevySuburbanDually" }, { TruckBed = 53 })
-- 89defender（3570973322）42.20/media/lua/client/89defender_armor.lua:196-206（只有 Wolf，輪胎 Base.89defenderMilitaryTire2）
floor({ "89defenderWolf" }, tires(15, "Base.89defenderMilitaryTire2"))
-- lockMartM577（3652371248）42.13/media/lua/client/lockMartM577_armor.lua:14-20、:27-33、:40-46、:51-57、:62-64、:69
floor({ "lockMartM577" }, { Windshield = 59, DoorFrontLeft = 18, DoorRearRight = 18, HeadlightLeft = 18, HeadlightRight = 18,
    HeadlightRearLeft = 18, HeadlightRearRight = 18, EngineDoor = 49, GasTank = 95, TruckBed = 95, M577Trunk = 95, Engine = 25 })
-- KI5campers（3670064951）42.20/media/lua/client/KI5campers_armor.lua:41-46、:85-90
floor({ "Trailer87Scamp13", "Trailer87Scamp16", "Trailer61Bambi16", "Trailer54FlyingCloud22", "Trailer61Airflyte",
    "Trailer61Astrodome" }, { TireRearLeft = 100, TireRearRight = 100 })

-- Kahlua 數字都是 double，用乘法找 10 的次方，不靠 tostring 的格式
local function isPowerOfTen(n)
    local p = 1
    while p < n do p = p * 10 end
    return p == n
end

local closest = nil -- getClosestPointOnExtents 的輸出參數，值不用
local function related(player, v)
    local pv = player:getVehicle()
    if pv ~= nil then return pv == v end
    -- 車的樓層看 postupdate 寫的格子（BaseVehicle.java:3803-3806），不看 getZ()：收到物理封包到下一次 update 之間
    -- getZ() 是公尺。剛載入還沒 postupdate、或移出世界時沒有這格，這時 getZ() 是載入的樓層（getCurrentSquare 剛載入是 0 樓）
    local sq = v:getMovingSquare()
    local z = sq ~= nil and sq:getZ() or math.floor(v:getZ())
    if math.floor(player:getZ()) ~= z then return false end
    closest = closest or Vector2f.new()
    return v:getClosestPointOnExtents(player:getX(), player:getY(), closest) <= NEAR * NEAR
end

local function install()
    local handlers = DAMN and DAMN.ServerHandlers
    local update = type(handlers) == "table" and handlers[UPDATE]
    local save = type(handlers) == "table" and handlers[SAVE]
    local data = type(handlers) == "table" and handlers[DATA]
    local prev = MSP_DamnArmorCommandGuard or {}
    local armorOk = type(update) == "function" and type(save) == "function"
    local dataDone = type(data) ~= "function" or data == prev.dataWrapper
    if MSP_DamnArmorCommandGuard ~= nil and dataDone and (armorOk and update == prev.wrapper and save == prev.saveWrapper
        or not armorOk and not prev.armorOn) then return end
    -- 只有一邊被上游 reload 換掉時，另一邊拆回原函式再包，不包到自己的包裝
    local original = update == prev.wrapper and prev.original or update
    local saveOriginal = save == prev.saveWrapper and prev.saveOriginal or save
    local dataOriginal = type(data) == "function" and (data == prev.dataWrapper and prev.dataOriginal or data) or nil
    local rejected = prev.rejected or {}
    local recent = prev.recent or {} -- [車] = { t = 最後一次記錄, parts = { [零件] = { { c = 舊 saveCond, t = 記下的時間 }, … } } }

    local function reject(player, command, why)
        local name = player:getUsername()
        local n = (rejected[name] or 0) + 1
        rejected[name] = n
        if isPowerOfTen(n) then
            print(PREFIX .. " armor command guard rejected " .. command .. " from " .. tostring(name) .. ": " .. why
                .. " (" .. n .. " total)")
        end
    end

    -- 兩個指令共同的檢查：回傳車與車種；nil＝車不存在、交給上游；false＝已拒絕
    local function vehicleOf(player, command, args)
        if type(args) ~= "table" or args._vehicle == nil then return nil end
        local v = args._vehicle
        if not instanceof(v, "BaseVehicle") then
            reject(player, command, "not a vehicle")
            return false
        end
        local script = v:getScript():getFullName()
        if not ARMOR[script] then
            reject(player, command, "no armor code for " .. script)
            return false
        end
        if not related(player, v) then
            reject(player, command, "not in or next to " .. script)
            return false
        end
        return v, script
    end

    local function cap(v, script, part)
        local id = part:getId()
        local c = tonumber(part:getModData().saveCond) or 0
        local now = GameTime.getServerTimeMills() -- 單調時鐘：系統時鐘校時不會讓過期的舊基準重新有效
        for _, e in ipairs(recent[v] and recent[v].parts[id] or {}) do
            if now - e.t <= RECENT_MS then c = math.max(c, e.c) end
        end
        local f = FLOOR[script] and FLOOR[script][id]
        if type(f) == "table" then
            local item = part:getInventoryItem()
            f = item ~= nil and item:getFullType() == f[2] and f[1] or nil
        end
        if f then c = math.max(c, f) end
        if TIRES[id] and v:getPartById("RFsystem") ~= nil then c = math.max(c, RFS_COND) end
        return c
    end

    local function wrapper(player, args)
        local v, script = vehicleOf(player, UPDATE, args)
        if v == nil then return original(player, args) end
        if v == false or type(args.conditions) ~= "table" then return end
        local keep = {}
        for id, value in pairs(args.conditions) do
            local n = tonumber(value)
            local part = n ~= nil and type(id) == "string" and v:getPartById(id) or nil
            if part ~= nil then
                if n <= part:getCondition() then
                    keep[id] = value
                else
                    local c = cap(v, script, part)
                    if n <= c then
                        keep[id] = value
                    else
                        reject(player, UPDATE, "raise " .. script .. " " .. id .. " " .. part:getCondition()
                            .. " -> " .. tostring(n) .. " above " .. c)
                    end
                end
            end
        end
        args.conditions = keep
        return original(player, args)
    end

    local function saveWrapper(player, args)
        local v, script = vehicleOf(player, SAVE, args)
        if v == nil then return saveOriginal(player, args) end
        if v == false then return end
        if args.erase then
            reject(player, SAVE, "erase " .. script)
            return
        end
        local now = GameTime.getServerTimeMills()
        local stale = {}
        for k, r in pairs(recent) do if now - r.t > RECENT_MS then stale[#stale + 1] = k end end
        for _, k in ipairs(stale) do recent[k] = nil end
        local r = recent[v] or { parts = {} }
        recent[v] = r
        r.t = now
        for i = 0, v:getPartCount() - 1 do
            local part = v:getPartByIndex(i)
            local old = part and tonumber(part:getModData().saveCond)
            if old and old > part:getCondition() then
                -- 每筆各自到期：新的值蓋掉不比它高的舊筆，比它高、還沒到期的照原本的期限留著
                local keep = {}
                for _, e in ipairs(r.parts[part:getId()] or {}) do
                    if now - e.t <= RECENT_MS and e.c > old then keep[#keep + 1] = e end
                end
                keep[#keep + 1] = { c = old, t = now }
                r.parts[part:getId()] = keep
            end
        end
        return saveOriginal(player, args)
    end

    -- 正式服沒有 MOD 送這個指令：整筆不交給上游。沒帶 data 的上游本來就不動作，不算拒絕
    local function dataWrapper(player, args)
        if type(args) == "table" and args.data ~= nil then reject(player, DATA, "refused") end
    end

    if dataOriginal then handlers[DATA] = dataWrapper end
    if not armorOk then
        -- setPartModData 的拒絕不靠裝甲同步的兩個處理器，照樣包
        print(PREFIX .. " armor command guard NOT installed: DAMN.ServerHandlers." .. UPDATE .. "/" .. SAVE
            .. " missing; re-check upstream.json recheck notes" .. (dataOriginal and "; " .. DATA .. " still refused" or ""))
    else
        handlers[UPDATE] = wrapper
        handlers[SAVE] = saveWrapper
    end
    -- 少一邊時留著上次的包裝與原函式：另一邊還掛著舊包裝，補回時才認得出來、不包第二層
    MSP_DamnArmorCommandGuard = { armorOn = armorOk,
        original = armorOk and original or prev.original, saveOriginal = armorOk and saveOriginal or prev.saveOriginal,
        wrapper = armorOk and wrapper or prev.wrapper, saveWrapper = armorOk and saveWrapper or prev.saveWrapper,
        dataOriginal = dataOriginal, dataWrapper = dataOriginal and dataWrapper or nil,
        rejected = rejected, recent = recent, ARMOR = ARMOR, FLOOR = FLOOR, NEAR = NEAR, RECENT_MS = RECENT_MS, RFS_COND = RFS_COND }
    if armorOk then print(PREFIX .. " armor command guard installed") end
end

Events.OnInitGlobalModData.Add(install)
