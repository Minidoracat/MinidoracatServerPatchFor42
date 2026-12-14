-- 離線測試共用：讀檔、列目錄，以及照遊戲的規則挑上游 MOD 的版本目錄。
-- 用法（在 repo 根目錄執行測試）：local U = dofile("scripts/lib_upstream_version.lua")
--   U.pick(modRoot)               → 版本目錄名稱（例 "42.20"），modRoot 要以 / 結尾
--   U.readFile(path)、U.listDir(dir)、U.listDirs(mode, dirs)、U.modInfoId(path)、U.luaCode(src)
--   U.prodLuaFiles(prodmods, ws)  → 正式服會執行的 Lua 檔（scripts/ki5trim/prodmods.txt 的 MOD，照遊戲的檔案表挑）
-- 規則同 scripts/test_damn_tire_pressure.lua 的 versionKey／pickVersion（ZomboidFileSystem.java:463-479、:569-579）：
-- 用 . 切開只看前兩段，第二段最多 999，不是數字當 0；名稱（檔案也算）照列出的順序看，
-- 落在 42.0～遊戲版本、不小於目前最佳的就換成它。遊戲改版時改這裡的 GAME_VERSION；還沒遷過來、要一起改的：
-- scripts/test_damn_{tire_pressure,repair_tarp,welding_gun_battery}.lua 的 GAME_VERSION、
-- scripts/check_optimize_graph.py 與 scripts/ki5trim/pzscripts.py 的 PZ_VERSION。

local U = {}
U.GAME_VERSION = 42 * 1000 + 23 -- 42.23.0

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

-- 列目錄交給 Python，讀不到的目錄就報錯：dir /s 碰到沒權限的子目錄會安靜跳過、結束碼還是 0（2026-11-27 實測），
-- 沒讀到不能當成沒有那段程式。mode：dirs＝子目錄名稱、names＝所有名稱、lua＝底下（含子目錄）所有 .lua 的相對路徑（/ 分隔）。
-- 名稱照作業系統列出的順序（遊戲的 File.list 也是）。回傳 { [目錄] = { 名稱… } }；目錄不存在就沒有那一鍵。
local LISTER = [[
import os, sys
sys.stdout.reconfigure(encoding="utf-8")
def fail(e):
    raise e
mode = sys.argv[1]
with open(sys.argv[2], encoding="utf-8") as f:
    dirs = f.read().splitlines()
for i, d in enumerate(dirs):
    try:
        os.stat(d)
    except (FileNotFoundError, NotADirectoryError):
        continue
    print(f"{i}\t")
    if mode == "lua":
        for top, _, files in os.walk(d, onerror=fail, followlinks=True):
            for name in files:
                if name.lower().endswith(".lua"):
                    print(f"{i}\t" + os.path.relpath(os.path.join(top, name), d).replace(os.sep, "/"))
    else:
        for e in os.scandir(d):
            if mode == "names" or e.is_dir():
                print(f"{i}\t{e.name}")
]]
local TMP = os.getenv("TEMP") .. "\\msp_scan_" .. (tostring({}):gsub("%W", "")) -- 每個行程各用一組暫存檔，幾支測試可同時跑
function U.listDirs(mode, dirs)
    local fh = assert(io.open(TMP .. ".py", "wb"))
    fh:write(LISTER)
    fh:close()
    fh = assert(io.open(TMP .. ".txt", "wb"))
    fh:write(table.concat(dirs, "\n"))
    fh:close()
    local listing = io.popen('python "' .. TMP .. '.py" ' .. mode .. ' "' .. TMP .. '.txt" 2>&1')
    local out, errors = {}, {}
    for line in listing:lines() do
        local i, name = line:match("^(%d+)\t(.*)$")
        if i then
            local dir = dirs[tonumber(i) + 1]
            out[dir] = out[dir] or {}
            if name ~= "" then out[dir][#out[dir] + 1] = name end
        else
            errors[#errors + 1] = line
        end
    end
    local ok = listing:close()
    os.remove(TMP .. ".py")
    os.remove(TMP .. ".txt")
    if not ok or #errors > 0 then error("列目錄失敗：\n" .. table.concat(errors, "\n"), 0) end
    return out
end

-- mod.info 的 id，照 ChooseGameInfo.readModInfo（:208-240）逐行：含 name=、poster=、description=、require=、incompatible=、
-- loadModAfter=、loadModBefore= 的行先被那些分支吃掉；以 id= 開頭的行拿掉所有 id=、去掉前後空白，非空就採用（後面的蓋前面）。
-- 檔案不存在回 nil，沒有 id 回 false，存在但打不開就 error
local OTHER_KEYS = { "name=", "poster=", "description=", "require=", "incompatible=", "loadModAfter=", "loadModBefore=" }
function U.modInfoId(path)
    local fh, err, code = io.open(path, "r")
    if not fh then
        if code == 2 then return nil end
        error("打不開 " .. path .. "：" .. tostring(err))
    end
    local id = false
    for line in fh:lines() do
        local other = false
        for _, key in ipairs(OTHER_KEYS) do other = other or line:find(key, 1, true) ~= nil end
        if not other and line:sub(1, 3) == "id=" then
            local value = line:gsub("id=", ""):match("^%s*(.-)%s*$")
            if value ~= "" then id = value end
        end
    end
    fh:close()
    return id
end

-- 只留 Lua 程式碼：註解換成空白、字串換成 ""（註解或字串裡像呼叫的文字不算，字串裡的 -- 也不會吃掉後面的程式）
function U.luaCode(src)
    local out, i, n = {}, 1, #src
    while i <= n do
        local c = src:sub(i, i)
        local eq = src:match("^%[(=*)%[", c == "-" and i + 2 or i)
        if c == "-" and src:sub(i + 1, i + 1) == "-" then
            if eq then
                local _, e = src:find("]" .. eq .. "]", i + 4 + #eq, true)
                i = (e or n) + 1
            else
                i = src:find("\n", i + 2, true) or n + 1
            end
            out[#out + 1] = " "
        elseif c == "[" and eq then
            local _, e = src:find("]" .. eq .. "]", i + 2 + #eq, true)
            i = (e or n) + 1
            out[#out + 1] = '""'
        elseif c == '"' or c == "'" then
            local j = i + 1
            while j <= n do
                local d = src:sub(j, j)
                if d == "\\" then j = j + 2
                elseif d == c or d == "\n" then break
                else j = j + 1 end
            end
            i = j + 1
            out[#out + 1] = '""'
        else
            local e = src:find("[-[\"']", i + 1) or n + 1
            out[#out + 1] = src:sub(i, e - 1)
            i = e
        end
    end
    return table.concat(out)
end

-- 正式服（prodmods 的 M 行，順序＝Mods= 的載入順序；W 行＝要找的 Workshop 項目）在這個遊戲版本會執行的 Lua 檔：
-- { ["<media/lua 之後的小寫路徑>"] = { id = mod id, path = 檔案路徑 } }。
-- 照遊戲的檔案表（ZomboidFileSystem.loadMod :658-687、LuaManager.LoadDirBase :1136-1208）：只收 shared／client／server，
-- 路徑不分大小寫，每個 MOD 先 common 再版本目錄、MOD 之間照載入順序，後面的蓋掉前面的，只看最後勝出的那份。
-- 版本目錄或 common 有 mod.info 的資料夾才算 MOD（getAllModFoldersAux :483-492，不列 examplemod）；同一個 id 出現在
-- 幾個項目時取清單先出現的（同 scripts/ki5trim/pzscripts.index_workshop）。
-- Workshop 項目沒有 MOD 資料夾、啟用的 MOD 找不到、列不到目錄就 error：沒讀到不能當成沒有那段程式。
local AUTOLOAD = { "shared", "client", "server" }
function U.prodLuaFiles(prodmods, ws)
    local order, items = {}, {}
    for line in io.lines(prodmods) do -- 讀法同 scripts/ki5trim/build.py 的 load_prod
        local kind, value = line:sub(1, 2), line:sub(3):match("^%s*(.-)%s*$")
        if kind == "M " then
            order[#order + 1] = value
        elseif kind == "W " then
            if not value:match("^%d+$") then error("prodmods 的 W 行不是 Workshop ID：" .. line) end
            items[#items + 1] = ws .. value .. "/mods"
        end
    end
    local itemList, roots = U.listDirs("dirs", items), {}
    for _, item in ipairs(items) do
        local folders = itemList[item] or {}
        if #folders == 0 then error("Workshop 項目沒有 MOD 資料夾（沒下載？）：" .. item) end
        for _, name in ipairs(folders) do
            if name:lower() ~= "examplemod" then roots[#roots + 1] = item .. "/" .. name .. "/" end
        end
    end
    local rootList, byId = U.listDirs("names", roots), {}
    for _, root in ipairs(roots) do
        local version = U.pickVersion(rootList[root] or {})
        local id = U.modInfoId(root .. version .. "/mod.info")
        if id == nil then id = U.modInfoId(root .. "common/mod.info") end
        if id and not byId[id] then byId[id] = { root = root, version = version } end
    end
    local dirs, owner, missing = {}, {}, {}
    for _, id in ipairs(order) do
        local mod = byId[id]
        if not mod then missing[#missing + 1] = id end
        for _, base in ipairs(mod and { "common", mod.version } or {}) do
            for _, sub in ipairs(AUTOLOAD) do
                local dir = mod.root .. base .. "/media/lua/" .. sub .. "/"
                dirs[#dirs + 1] = dir
                owner[dir] = { id = id, sub = sub }
            end
        end
    end
    if #missing > 0 then error("prodmods 啟用、但 Workshop 副本裡找不到的 MOD：" .. table.concat(missing, ", ")) end
    local listed, active = U.listDirs("lua", dirs), {}
    for _, dir in ipairs(dirs) do
        for _, rel in ipairs(listed[dir] or {}) do
            active[(owner[dir].sub .. "/" .. rel):lower()] = { id = owner[dir].id, path = dir .. rel }
        end
    end
    return active
end

assert(U.versionKey("42.13") == 42013 and U.versionKey("42") == 42000 and U.versionKey("x.y") == 0)
assert(U.pickVersion({ "42.0", "42.13", "42.20", "42.23", "42.24", "common", "media" }) == "42.23")

return U
