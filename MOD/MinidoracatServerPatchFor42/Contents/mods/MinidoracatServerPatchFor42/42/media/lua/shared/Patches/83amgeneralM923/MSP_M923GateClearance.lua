--[[
MSP_M923GateClearance — KI5 M923 軍卡開不進上方有二樓的大門（例如監獄外門），駕駛室頂在門口

【上游】'83 AM General M923（Workshop 2811383142，mod id 83amgeneralM923）；核對版本為 upstream.json 該筆的 acked_time_updated。

【缺陷】
車輛腳本有兩個碰撞箱：車身與駕駛室。停穩時駕駛室那個的頂離地 2.538 格，二樓地板底面離地只有 2.349 格
（層高 2.44949，Core.java:148，再扣地板厚 0.10），高 0.189 格就頂住。不是寬度：車寬 2.310 格，門洞 4 格。

【修法】
shared Lua 載入時（腳本已全部載入、世界初始化之前，時機同 MSP_KI5PartRecipes.lua）把駕駛室碰撞箱的頂壓到 2.234 格，
底、長、寬都不動。只改記憶體裡的腳本，不寫存檔；存檔裡已有的車進世界時才用腳本建物理，一樣生效。
物理由客戶端（單機、開車與旁觀的人）的原生函式庫計算，所以改完要 toBullet() 重送一次車體定義（VehicleScript.java:563-642）。
專用伺服器不算車輛物理、沒有載入那個函式庫（Bullet.init 只在 MainScreenState.java:199；伺服器載腳本也不送，VehicleScript.java:537-539），
呼叫 toBullet() 會出錯，所以伺服器只改數值，讓兩端讀到的腳本一致。
重量、重心、車身那個箱子、座位、貨物、裝甲與模型都不動。車頂外觀比碰撞箱高，過門時會穿過二樓地板一點。

【為什麼不改上游】
KI5 宣告 On Lockdown，不得修改或重包。由本 MOD 補。

【軟依賴】
沒啟用 83amgeneralM923：什麼都不做、不印 log。啟用時碰撞箱數量與駕駛室碰撞箱（比到小數三位）和核對過的一樣才改，不一樣就印一行 skip、照上游原樣。

【上游更新時要重核】lua scripts/test_m923_gate_clearance.lua --mutants；上游自己壓低到過得去就刪掉本檔。
輪子、懸吊改了，離地高度也會變，碰撞箱沒變也要重量一次停穩的高度。
]]

local PREFIX = "[MinidoracatServerPatchFor42][M923GateClearance]"

local mods = getActivatedMods()
if not (mods:contains("83amgeneralM923") or mods:contains("\\83amgeneralM923")) then return end

-- 長度都已乘上車輛腳本的 scale 0.9（VehicleScript.java:463-466）；停穩時離地再加 0.394
local CAB = "box at 0.000 1.774 1.120 size 1.820 0.740 1.420 turn 0.000 0.000 0.000"
local TOP = 1.84

-- 沒改時回傳原因
local function lower()
    local full = "Base.83amgeneralM923"
    local truck = getScriptManager():getVehicle(full)
    if not truck or truck:getFullName() ~= full then return "vehicle not found" end
    if truck:getPhysicsShapeCount() ~= 2 then return "it has " .. truck:getPhysicsShapeCount() .. " boxes now" end
    local cab = truck:getPhysicsShape(1)
    local at, size, turn = cab:getOffset(), cab:getExtents(), cab:getRotate()
    local now = string.format("%s at %.3f %.3f %.3f size %.3f %.3f %.3f turn %.3f %.3f %.3f", cab:getTypeString(),
        at:x(), at:y(), at:z(), size:x(), size:y(), size:z(), turn:x(), turn:y(), turn:z())
    if now ~= CAB then return "the cab is " .. now .. " now" end

    local bottom = at:y() - size:y() / 2
    size:set(size:x(), TOP - bottom, size:z())
    at:set(at:x(), (TOP + bottom) / 2, at:z())
    if not isServer() then truck:toBullet() end
end

-- pcall 只接 Lua 端的錯誤（API 改名之類）
local ok, why = pcall(lower)
if not ok then why = "failed " .. tostring(why) end
print(PREFIX .. (why and " skip: " .. why or " cab collision lowered, fits under a second floor"))
