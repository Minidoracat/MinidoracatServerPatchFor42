--[[
MSP_SwimsuitWeight — School's Out 的泳裝在三張清單裡權重是無限大（每抽必出），改回正常機率

【上游】School's Out: Anime-Style Student Uniforms [MAIN]（Workshop 3404301631，mod id `seifuku`）。upstream.json 有登記。

【缺陷】seifuku_defines.lua 的 distributeSwimsuits 先算 標準機率 ÷ 款式除數，沒擋 0。ClothingStoresSummer、VacationStuff、
LaundryLoad6 三處呼叫的款式除數都是 0，「另一款式、另一顏色」那件的權重就變成無限大；同樣用這個商數的「另一款式」有擋 0，
這件漏了。引擎拿 Rand.Next(10000) 和權重算出的機率比（ItemPickerJava.java:1038、2089-2108，42.23.0），無限大每抽必中。壞的是哪一件看沙盒
的泳裝款式與白色泳裝選項，預設顏色時是白色的 SukumizuWhite 或 SukumizuWhiteNewType。

【修法】改成同一張清單裡同顏色、另一款式那件的權重（上游緊接在它前面加的那一對）＝標準機率 ÷ 顏色除數 × 沙盒的機率倍率，
也就是同一條公式少除那個 0。上游款式除數給 1 的清單（UniversityWardrobe、UniversitySideTable、CrateRandomJunk）裡這兩件的權重本來就相同。
（上游款式除數給 0 時不加「另一款式、同顏色」，所以也可以解讀成這件本來就不該在這三張清單；服主 2026-12-26 選的是改回正常機率，不是拿掉。）
只看那三張清單裡權重不是有限數字的泳裝；上游那兩行公式改寫過、或前面那一對對不上，就不改並印一行原因。
沒有這種權重（上游修好、沙盒關掉制服物資）就不改、不重讀、不印。
時機：上游在 OnInitGlobalModData 加完東西並自己 Parse（GlobalModData.java:54，IsoWorld.java:2035）；OnLoadedMapZones 在它之後
（:2091），地圖還沒載入、容器還沒開始抽物資，單機與專用伺服器都會觸發。引擎的表是 Parse 時複製出來的，改完要再 Parse 一次。
上游只在載入世界時加一次，遊戲中改沙盒不會重算（GameServer.receiveSandboxOptions 不觸發 Lua、不 Parse）；重啟時本補丁跟著重做。

【為什麼不改上游】第三方 Workshop MOD，覆寫整檔會跟不上更新。

【軟依賴】不 require 上游。getActivatedMods() 沒有 seifuku 就直接 return：不註冊事件、不印 log。MP 客戶端不處理（物資由伺服器生成）。

【上游更新時要重核】見 upstream.json 3404301631 的 recheck；離線測試 scripts/test_seifuku_swimsuit_weight.lua。
]]

if isClient() then return end

local PREFIX = "[MinidoracatServerPatchFor42][School's Out]"
local MOD_ID = "seifuku"
local LISTS = { "ClothingStoresSummer", "VacationStuff", "LaundryLoad6" }
-- 同顏色的另一款式
local SAME_COLOR = {
    ["Base.FemaleUniform_Sukumizu"] = "Base.FemaleUniform_SukumizuNewType",
    ["Base.FemaleUniform_SukumizuNewType"] = "Base.FemaleUniform_Sukumizu",
    ["Base.FemaleUniform_SukumizuWhite"] = "Base.FemaleUniform_SukumizuWhiteNewType",
    ["Base.FemaleUniform_SukumizuWhiteNewType"] = "Base.FemaleUniform_SukumizuWhite",
}

local mods = getActivatedMods()
if not (mods:contains(MOD_ID) or mods:contains("\\" .. MOD_ID)) then return end

-- 無限大減自己、NaN 減自己都是 NaN
local function isFinite(n) return type(n) == "number" and n - n == 0 end

-- 上游算錯的兩行：除以款式除數、用那個商數加「另一款式、另一顏色」
local FORMULA = {
    ["local int_alt_chance = int_standard_chance / int_alt_type_divisor"] = true,
    ["addToDistroTable(tbl_container_items, str_sukumizu_alt_type_alt_color, int_alt_chance / int_alt_color_divisor)"] = true,
}

-- 兩行都一字不差才算沒改；讀不到檔（回 nil 或拋錯）當成改過
local function formulaUnchanged()
    local ok, found = pcall(function()
        local reader = getModFileReader(MOD_ID, "media/lua/shared/seifuku_defines.lua", false)
        local n, line = 0, reader:readLine()
        while line do
            if FORMULA[line:match("^%s*(.-)%s*$")] then n = n + 1 end
            line = reader:readLine()
        end
        reader:close()
        return n == 2
    end)
    return ok and found
end

local function fixWeights()
    local fixed, unchanged = {}, nil
    for _, name in ipairs(LISTS) do
        local list = ProceduralDistributions.list[name]
        local items = list and list.items or {}
        for i = 1, #items, 2 do
            local other, weight = SAME_COLOR[items[i]], items[i + 1]
            if other and type(weight) == "number" and not isFinite(weight) then
                if unchanged == nil then unchanged = formulaUnchanged() end
                if unchanged and items[i - 2] == other and isFinite(items[i - 1]) then
                    items[i + 1] = items[i - 1]
                    fixed[#fixed + 1] = name .. " " .. items[i] .. "=" .. tostring(items[i + 1])
                else
                    print(PREFIX .. " swimsuit weight NOT fixed in " .. name .. ": "
                        .. (unchanged and ("no finite " .. other .. " right before " .. items[i]) or "upstream changed its swimsuit formula")
                        .. " (re-check upstream.json recheck notes)")
                end
            end
        end
    end
    if #fixed == 0 then return end
    ItemPickerJava.Parse()
    print(PREFIX .. " swimsuit weight fixed: " .. table.concat(fixed, ", "))
end

Events.OnLoadedMapZones.Add(fixWeights)
