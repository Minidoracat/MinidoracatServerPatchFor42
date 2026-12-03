-- 離線測試共用：讀檔、列目錄，以及照遊戲的規則挑上游 MOD 的版本目錄。
-- 用法（在 repo 根目錄執行測試）：local U = dofile("scripts/lib_upstream_version.lua")
--   U.pick(modRoot)               → 版本目錄名稱（例 "42.20"），modRoot 要以 / 結尾
--   U.readFile(path)、U.listDir(dir)
-- 規則同 scripts/test_damn_tire_pressure.lua 的 versionKey／pickVersion（ZomboidFileSystem.java:463-479、:569-579）：
-- 用 . 切開只看前兩段，第二段最多 999，不是數字當 0；名稱（檔案也算）照列出的順序看，
-- 落在 42.0～遊戲版本、不小於目前最佳的就換成它。遊戲改版時改這裡的 GAME_VERSION；還沒遷過來、要一起改的：
-- scripts/test_damn_{tire_pressure,repair_tarp,welding_gun_battery}.lua 的 GAME_VERSION、
-- scripts/check_optimize_graph.py 與 scripts/ki5trim/pzscripts.py 的 PZ_VERSION。

local U = {}
U.GAME_VERSION = 42 * 1000 + 22 -- 42.22.2

function U.readFile(path)
    local fh = assert(io.open(path, "rb"))
    local s = fh:read("a")
    fh:close()
    return s
end

function U.listDir(dir)
    local p = assert(io.popen('dir /b "' .. dir:gsub("/", "\\") .. '"'))
    local names = {}
    for name in p:lines() do names[#names + 1] = name end
    assert(p:close(), "列不出目錄：" .. dir)
    return names
end

function U.versionKey(name)
    local function int(s)
        local v = tonumber(s:match("^%s*([+-]?%d+)%s*$") or "")
        return (v and v >= -2147483648 and v <= 2147483647) and v or 0
    end
    if not name:find(".", 1, true) then return int(name) * 1000 end
    local a, b = name:match("^([^.]*)%.([^.]*)")
    return int(a) * 1000 + math.min(int(b), 999)
end

function U.pickVersion(names)
    local best, bestKey = "42.0", 42000
    for _, name in ipairs(names) do
        local key = U.versionKey(name)
        if key >= bestKey and key <= U.GAME_VERSION then best, bestKey = name, key end
    end
    return best
end

function U.pick(modRoot) return U.pickVersion(U.listDir(modRoot)) end

assert(U.versionKey("42.13") == 42013 and U.versionKey("42") == 42000 and U.versionKey("x.y") == 0)
assert(U.pickVersion({ "42.0", "42.13", "42.20", "42.23", "common", "media" }) == "42.20")

return U
