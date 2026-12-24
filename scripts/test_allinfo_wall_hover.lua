-- 離線測試：AllTheInfo 牆／門耐久數字不疊在視窗上（MSP_AllInfoWallHover）。載入「未修改的」上游（本機 Steam 訂閱副本）
--   AllInfo <版本目錄>/media/lua/client/AllInfo/world/Structures.lua
-- 假引擎一幀的順序照 42.23.0：UIManager.update（updateTooltip 算 lastPicked，UIManager.java:1318-1351）→ 畫介面 →
-- OnPostUIDraw。lastPicked：滑鼠在任何可見的最上層介面範圍內是 nil，否則是 ContextPick 挑到的物件（地板也算）。
--   lua scripts/test_allinfo_wall_hover.lua             行為與邊界
--   lua scripts/test_allinfo_wall_hover.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local ROOT = "D:/SteamLibrary/steamapps/workshop/content/108600/3781129962/mods/AllInfo/"
local LUA = ROOT .. U.pick(ROOT) .. "/media/lua/"
local STRUCTURES = LUA .. "client/AllInfo/world/Structures.lua"
local PATCH = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/client/Patches/AllInfo/MSP_AllInfoWallHover.lua"
local STRUCTURES_SRC = U.readFile(STRUCTURES)

local rawPrint, rawRequire = print, require
local pass, fail, quiet = 0, 0, false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, draws, windows, mouse, world, option, clock, scans, pickError

function print(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    printed[#printed + 1] = table.concat(parts, " ")
end
function require(name)
    if name:find("^AllInfo/") or name:find("^Entity/") then return true end
    return rawRequire(name)
end
Events = setmetatable({}, { __index = function(_, name)
    return { Add = function(fn)
        handlers[name] = handlers[name] or {}
        table.insert(handlers[name], fn)
    end }
end })
local function fire(name) for _, fn in ipairs(handlers[name] or {}) do fn() end end

UIFont = { Small = "Small", NewSmall = "NewSmall" }
function instanceof(obj, class) return obj.class == class end
function getSpecificPlayer() return {} end
function getMouseX() return mouse.x end
function getMouseY() return mouse.y end
function getTimestampMs() return clock end
local textManager = {
    getFontHeight = function() return 19 end,
    DrawString = function(_, _, x, y, text) draws[#draws + 1] = text .. "@" .. x .. "," .. y end,
}
function getTextManager() return textManager end

local function inside(r, x, y) return x >= r.x and y >= r.y and x < r.x + r.w and y < r.y + r.h end
local function updateUI()
    scans = scans + 1
    UIManager.picked = nil
    for _, w in ipairs(windows) do
        if w.visible and inside(w, mouse.x, mouse.y) then return end
    end
    UIManager.picked = world.wall or world.door or world.floor
end

-- 一局：mods＝啟用清單；patchFirst＝補丁檔比上游先載入
local function boot(patchSrc, mods, opts)
    opts = opts or {}
    handlers, printed, draws, windows, option, clock, scans, pickError = {}, {}, {}, {}, true, 5000000, 0, nil
    mouse, world = { x = 300, y = 200 }, { floor = { class = "IsoObject" } }
    local active = {}
    for _, id in ipairs(mods) do active[id] = true end
    function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
    IsoObjectPicker = { Instance = {
        PickThumpable = function()
            if pickError then error(pickError) end
            return world.wall
        end,
        PickDoor = function() return world.door end,
    } }
    UIManager = {}
    if not opts.noLastPicked then UIManager.getLastPicked = function() return UIManager.picked end end
    ISBuildRecipePanel = { createDynamicChildren = function() end }
    NB_BuildingInfoDetailPanel = nil
    AllInfo = nil
    local function upstream()
        if opts.noUpstream then return end
        AllInfo = { enabled = function() return option end }
        assert(load(STRUCTURES_SRC, "@" .. STRUCTURES))()
    end
    local function patch() if patchSrc then assert(load(patchSrc, "@" .. PATCH))() end end
    if opts.patchFirst then patch() upstream() else upstream() patch() end
    if opts.reshape then opts.reshape() end
    fire("OnGameBoot")
end
local function frame()
    draws, clock = {}, clock + 1000
    updateUI()
    fire("OnPostUIDraw")
    return table.concat(draws, "|")
end
local function wall(class, hp) return { class = class, getHealth = function() return hp end, getMaxHealth = function() return 4000 end } end

local function run(src)
    -- 原樣 vs 補丁：同一組畫面兩邊各跑一次
    local WINDOW, ELSEWHERE = { x = 100, y = 100, w = 400, h = 300 }, { x = 600, y = 100, w = 200, h = 300 }
    local cases = {
        -- 名稱、視窗、地圖、選項、上游畫幾個字、補丁後畫幾個字
        { "視窗上、後面有牆", { WINDOW }, "wall", true, 1, 0 },
        { "視窗上、後面有門", { WINDOW }, "door", true, 1, 0 },
        { "視窗上、後面沒有牆", { WINDOW }, nil, true, 0, 0 },
        { "視窗上、後面有牆、選項關掉", { WINDOW }, "wall", false, 0, 0 },
        { "兩個視窗、滑鼠在後面那個上", { WINDOW, ELSEWHERE }, "wall", true, 1, 0 },
        { "直接指著牆、沒有視窗", {}, "wall", true, 1, 1 },
        { "直接指著門、沒有視窗", {}, "door", true, 1, 1 },
        { "直接指著牆、別處開著視窗", { ELSEWHERE }, "wall", true, 1, 1 },
        { "直接指著牆、選項關掉", {}, "wall", false, 0, 0 },
        { "指著空地", {}, nil, true, 0, 0 },
    }
    for _, c in ipairs(cases) do
        local got = {}
        for i, source in ipairs({ false, src }) do
            boot(source or nil, { "AllInfo" })
            for _, w in ipairs(c[2]) do windows[#windows + 1] = { x = w.x, y = w.y, w = w.w, h = w.h, visible = true } end
            if c[3] == "wall" then world.wall = wall("IsoThumpable", 3200) elseif c[3] == "door" then world.door = wall("IsoDoor", 3200) end
            option = c[4]
            got[i] = frame()
            got[i + 2] = #draws
        end
        check(c[1] .. "：上游 " .. c[5] .. " 次、補丁後 " .. c[6] .. " 次", got[3] == c[5] and got[4] == c[6])
        if c[6] > 0 then check(c[1] .. "：文字與位置和上游相同", got[1] == got[2] and got[2]:find("3200 / 4000", 1, true) ~= nil) end
    end

    -- 同一局裡視窗開、藏、移開，滑鼠不動
    boot(src, { "AllInfo" })
    world.wall = wall("IsoThumpable", 4000)
    local w = { x = 100, y = 100, w = 400, h = 300, visible = true }
    windows[1] = w
    local seen = { frame() }
    w.visible = false
    seen[2] = frame()
    w.visible = true
    seen[3] = frame()
    w.x = 700
    seen[4] = frame()
    check("滑鼠不動：開著視窗不寫、視窗藏起來才寫、再開不寫、移開又寫",
        seen[1] == "" and seen[2] ~= "" and seen[3] == "" and seen[4] ~= "")
    check("每幀只用引擎算好的結果（沒有多掃視窗）", scans == 4)

    -- 安裝條件
    boot(src, { "AllInfo" })
    check("在場：印一行 installed", #printed == 1 and printed[1]:find("[AllInfo] wall health hover fix installed", 1, true) ~= nil)
    fire("OnGameBoot")
    world.wall = wall("IsoThumpable", 4000)
    check("OnGameBoot 再觸發一次：不重包、不再印", #printed == 1 and frame() ~= "" and #draws == 1)
    for _, first in ipairs({ true, false }) do
        boot(src, { "\\AllInfo" }, { patchFirst = first })
        world.wall = wall("IsoThumpable", 4000)
        windows[1] = { x = 0, y = 0, w = 999, h = 999, visible = true }
        check((first and "補丁先載入" or "上游先載入") .. "、\\ 前綴寫法：照樣生效", #printed == 1 and frame() == "")
    end
    boot(src, { "MinidoracatServerPatchFor42" }, { noUpstream = true })
    check("上游缺席：不註冊事件、不印 log", next(handlers) == nil and #printed == 0)

    -- 形狀不符：印一行 NOT installed，不丟錯、上游原樣
    for name, opts in pairs({
        ["沒有 AllInfo 表"] = { noUpstream = true },
        ["沒有 Structures"] = { reshape = function() AllInfo.Structures = nil end },
        ["drawHover 改名"] = { reshape = function() AllInfo.Structures.drawHover = nil end },
        ["引擎沒有 getLastPicked"] = { noLastPicked = true },
    }) do
        local ok = pcall(boot, src, { "AllInfo" }, opts)
        check(name .. "：NOT installed、不丟錯", ok and #printed == 1 and printed[1]:find("NOT installed", 1, true) ~= nil
            and not (AllInfo and AllInfo.Structures and AllInfo.Structures.MSP_drawHover))
    end

    -- 上游自己出錯：照樣傳回上游的 pcall，上游印一行並停用，和沒裝補丁相同
    local after = {}
    for i, source in ipairs({ false, src }) do
        boot(source or nil, { "AllInfo" })
        printed, pickError = {}, "boom"
        frame()
        local line = printed[1]
        pickError = nil
        world.wall = wall("IsoThumpable", 4000)
        after[i] = #printed .. "|" .. tostring(line and line:find("structure hover disabled", 1, true) ~= nil) .. "|" .. frame()
    end
    check("上游出錯：和原樣一樣印一行並停用", after[1] == after[2] and after[1] == "1|true|")
end

-- ===== 上游前提 =====
rawPrint("上游前提")
check("每幀從表上取 drawHover（換掉欄位才會生效）", STRUCTURES_SRC:find("pcall(AllInfo.Structures.drawHover)", 1, true) ~= nil)
check("上游還沒自己避開視窗", not STRUCTURES_SRC:find("UIManager", 1, true) and not STRUCTURES_SRC:find("isMouseOver", 1, true))
do
    local hooks = {}
    for _, rel in ipairs(U.listDirs("lua", { LUA })[LUA] or {}) do
        for _ in U.luaCode(U.readFile(LUA .. rel)):gmatch("Events%s*%.%s*OnPostUIDraw%s*%.%s*Add") do hooks[#hooks + 1] = rel end
    end
    check("AllInfo 只有這一處在介面之後畫東西", #hooks == 1 and hooks[1]:lower():find("world/structures.lua", 1, true) ~= nil)
end

rawPrint("補丁")
local patchSrc = U.readFile(PATCH)
run(patchSrc)

if arg[1] == "--mutants" then
    rawPrint("植入錯誤")
    local basePass, baseFail = pass, fail
    local function replace(from, to)
        local s, e = patchSrc:find(from, 1, true)
        assert(s, "找不到要改的字串：" .. from)
        return patchSrc:sub(1, s - 1) .. to .. patchSrc:sub(e + 1)
    end
    local mutants = {
        { "一律照畫", "if getLastPicked() then return drawHover(...) end", "return drawHover(...)" },
        { "條件反過來", "if getLastPicked() then", "if not getLastPicked() then" },
        { "一律不畫", "if getLastPicked() then return drawHover(...) end", "" },
        { "載入時就包（補丁先載入會失效）", "Events.OnGameBoot.Add(install)", "install()" },
        { "重複 OnGameBoot 不擋", "if structures.MSP_drawHover then return end", "" },
        { "不認 \\ 前綴", ' or mods:contains("\\\\" .. MOD_ID)', "" },
        { "不看上游在不在", 'if not (mods:contains(MOD_ID) or mods:contains("\\\\" .. MOD_ID)) then return end', "" },
        { "不看 drawHover 形狀", 'type(drawHover) ~= "function" or ', "" },
        { "不看引擎有沒有 getLastPicked", " or not getLastPicked", "" },
        { "把上游的錯誤吞掉", "return drawHover(...) end", "pcall(drawHover, ...) end" },
    }
    local caught = 0
    quiet = true
    for _, m in ipairs(mutants) do
        pass, fail = 0, 0
        local ok = pcall(run, replace(m[2], m[3]))
        local hit = not ok or fail > 0
        if hit then caught = caught + 1 end
        rawPrint((hit and "  抓到  " or "  漏掉  ") .. m[1])
    end
    quiet = false
    pass, fail = basePass, baseFail
    check("植入的 " .. #mutants .. " 個錯誤全部抓到（" .. caught .. "）", caught == #mutants)
end

rawPrint(("\n%d 通過，%d 失敗"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
