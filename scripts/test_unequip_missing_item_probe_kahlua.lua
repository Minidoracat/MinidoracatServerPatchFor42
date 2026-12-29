-- 由 test_unequip_missing_item_probe.lua 用遊戲的 Kahlua 執行（scripts/KahluaRun.java），不單獨跑。arg[1] 是探針檔路徑。
-- 驗標準 Lua 代表不了的部分：探針包住 complete 後，不定數量的參數與回傳值、錯誤物件、出錯後的下一個動作和沒包時一樣。
-- 標籤用英文：Kahlua 編譯器會把字串字面值的非 ASCII 字元截成低位 byte。
local failed = 0
local function check(name, cond)
    if not cond then failed = failed + 1 end
    stdout((cond and "  PASS  KAHLUA " or "  FAIL  KAHLUA ") .. name)
end

local printed, now = {}, 0
print = function(text) printed[#printed + 1] = tostring(text) end
isServer = function() return true end
getActivatedMods = function() return { contains = function(_, id) return id == "MirageWardrobe42" end } end
instanceof = function(o, class) return type(o) == "table" and o.class == class end
getTimestampMs = function() return now end
getPlayerByOnlineID = function() return nil end
Events = { EveryTenMinutes = { Add = function() end } }
ModData = { get = function() return nil end }
ISBaseTimedAction = {}
ISUnequipAction = {}
setmetatable(ISUnequipAction, { __index = ISBaseTimedAction })
ISUnequipAction.__index = ISUnequipAction

local marker, mode, got, calls = {}, nil, nil, 0
function ISUnequipAction.complete(...)
    calls = calls + 1
    got = { n = select("#", ...), ... }
    return mode()
end
local vanilla = ISUnequipAction.complete
assert(loadstring(readFile(arg[1]), "@probe"))()
check("installed", ISUnequipAction.complete ~= vanilla and MSP_UnequipMissingItemProbe.previousComplete == vanilla)

local worn = { size = function() return 0 end, getLocation = function() return nil end }
local player = { class = "IsoPlayer", getUsername = function() return "kay" end, getID = function() return 7 end,
    getOnlineID = function() return 0 end, getPrimaryHandItem = function() return nil end,
    getSecondaryHandItem = function() return nil end, isAsleep = function() return false end,
    getWornItems = function() return worn end, getInventory = function() return worn end }
local item = { getID = function() return 11 end, getFullType = function() return "Base.CorpseAnimal" end,
    isForceDropHeavyItem = function() return true end }
local function start(it)
    local o = { character = player, item = it, maxTimeInit = 50 }
    setmetatable(o, ISUnequipAction)
    o:serverStart()
    return o
end
local function pack(...) return { n = select("#", ...), ... } end

for _, kind in ipairs({ "item", "missing" }) do
    local it = kind == "item" and item or nil
    mode = function() return true, nil, marker, nil end
    calls = 0
    local o = start(it)
    local r = pack(o:complete(nil, marker, nil))
    check(kind .. ": argument count and values", calls == 1 and got.n == 4 and got[1] == o and got[2] == nil and got[3] == marker)
    check(kind .. ": return count and values", r.n == 4 and r[1] == true and r[2] == nil and r[3] == marker and r[4] == nil)
    mode = function() end
    o = start(it)
    check(kind .. ": no return value same as unwrapped", pack(o:complete()).n == pack(vanilla(o)).n)
    mode = function() error(marker) end
    o = start(it)
    local ok, err = pcall(o.complete, o)
    local okV, errV = pcall(vanilla, o)
    check(kind .. ": error object same as unwrapped", ok == false and okV == false and err == errV and err == marker)
    mode = function() return true end
    check(kind .. ": next action still completes", start(it):complete() == true)
end

now = 1000
local o = start(item)
now = 1797
o:complete()
now = 1802
start(nil)
local line = printed[#printed]
check("missing line has previous unequip: " .. line, line:find("unequip item missing: player=kay", 1, true) ~= nil and
    line:find("] last=Base.CorpseAnimal#11 lastHeavy=true lastStartAgoMs=802 lastDoneAgoMs=5", 1, true) ~= nil)

item.isForceDropHeavyItem = function() error("heavy broken") end
check("logging error keeps result", start(item):complete() == true and MSP_UnequipMissingItemProbe.stats.disabled == true)
check("after logging is disabled", start(item):complete() == true and start(nil):complete() == true)
return failed
