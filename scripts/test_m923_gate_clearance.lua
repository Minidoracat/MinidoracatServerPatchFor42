-- 離線測試：MSP_M923GateClearance（shared 載入時把 KI5 M923 駕駛室碰撞箱的頂壓低，讓它開得進上方有二樓的大門）。
-- 讀「未修改的」上游（本機 Steam 訂閱副本）車輛腳本，照引擎把長度乘上 scale（VehicleScript.java:463-466）建假 VehicleScript，
-- 比對補丁前後送進物理引擎的碰撞箱（toBullet，VehicleScript.java:563-642）：只有駕駛室那個的高度能變。
-- 重量與重心：假車沒有那些方法，補丁去碰就是 nil 錯誤；實機讀數由 E2E 情境 m923gate 比。
-- 停穩時離地高度與門的高度是 42.23.0 實機量的；輪子、懸吊改了這裡看不出來，要重新實機量。
--   lua scripts/test_m923_gate_clearance.lua             行為與邊界
--   lua scripts/test_m923_gate_clearance.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local MOD, FULL = "83amgeneralM923", "Base.83amgeneralM923"
local ROOT = "D:/SteamLibrary/steamapps/workshop/content/108600/2811383142/mods/83amgeneralM923/"
local RAW = U.readFile(ROOT .. U.pick(ROOT) .. "/media/scripts/vehicles/83amgeneralM923.txt"):gsub("/%*.-%*/", "")
local SOURCE = U.readFile("MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/shared/Patches/83amgeneralM923/MSP_M923GateClearance.lua")

local GROUND = 2.538 - (1.9713 + 0.8222 / 2) * 0.9 -- 實測停穩時箱頂離地 2.538 格，減掉腳本裡的箱頂
local FLOOR = 2.349                                 -- 二樓地板底面離地（格）

-- ===== 假引擎 =====
local function vec(x, y, z)
    return { v = { x, y, z }, x = function(s) return s.v[1] end, y = function(s) return s.v[2] end, z = function(s) return s.v[3] end,
        set = function(s, a, b, c) s.v = { a, b, c } end }
end
local function nums(block, key, scale)
    local a, b, c = block:match("%f[%w]" .. key .. "%s*=%s*(%S+)%s+(%S+)%s+([^%s,]+)")
    assert(a, "上游腳本找不到 " .. key)
    return tonumber(a) * scale, tonumber(b) * scale, tonumber(c) * scale
end

local world
local function build(opt)
    opt = opt or {}
    local raw = opt.raw or RAW
    local scale = tonumber(raw:match("model%s*{%s*file = 83amgeneralM923Base,%s*scale = ([%d.]+)"))
    local shapes = {}
    for kind, body in raw:gmatch("physics (%w+)%s*(%b{})") do
        local at, size, turn = vec(nums(body, "offset", scale)), vec(nums(body, "extents", scale)), vec(nums(body, "rotate", 1))
        shapes[#shapes + 1] = { at = at, size = size, turn = turn, getTypeString = function() return kind end,
            getOffset = function() return at end, getExtents = function() return size end, getRotate = function() return turn end }
    end
    -- 只給補丁用得到的方法：呼叫別的（改重量、重心、零件）就是 nil 錯誤
    local truck = { shapes = shapes, sent = {} }
    function truck:getFullName() return opt.fullName or FULL end
    function truck:getPhysicsShapeCount() return #self.shapes end
    function truck:getPhysicsShape(i) return self.shapes[i + 1] end
    -- 送進物理引擎的碰撞箱
    function truck:params()
        local out = {}
        for i, s in ipairs(self.shapes) do
            for _, k in ipairs({ "at", "size", "turn" }) do
                for j, axis in ipairs({ "x", "y", "z" }) do out[#out + 1] = ("box%d %s.%s %.4f"):format(i - 1, k, axis, s[k].v[j]) end
            end
        end
        return out
    end
    function truck:toBullet() self.sent[#self.sent + 1] = self:params() end
    world = { truck = truck, looked = 0 }
    local set = {}
    for _, id in ipairs(opt.mods or { MOD, "damnlib" }) do set[id] = true end
    function getActivatedMods() return { contains = function(_, id) return set[id] == true end } end
    function isServer() return opt.server == true end
    function getScriptManager()
        return { getVehicle = function(_, full)
            world.looked = world.looked + 1
            if opt.apiError then error("getVehicle is gone") end
            return not opt.missing and full == FULL and truck or nil
        end }
    end
    return truck
end

local function top(shape) return shape.at.v[2] + shape.size.v[2] / 2 end
local function bottom(shape) return shape.at.v[2] - shape.size.v[2] / 2 end
local function changed(before, after)
    local out = {}
    for i = 1, math.max(#before, #after) do
        if before[i] ~= after[i] then out[#out + 1] = tostring(after[i]):match("^(.*) %S+$") or "?" end
    end
    return table.concat(out, ", ")
end

-- ===== 測試 =====
local pass, fail, quiet = 0, 0, false
local rawPrint, printed = print, {}
local function check(label, ok)
    if ok then pass = pass + 1 else fail = fail + 1 end
    if quiet then return end
    rawPrint((ok and "  PASS  " or "  FAIL  ") .. label)
    if not ok then rawPrint("        補丁印的：" .. table.concat(printed, " / ")) end
end
local function run(source)
    printed = {}
    print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end
    local ok, err = pcall(assert(load(source, "@patch")))
    print = rawPrint
    if not ok then error(err) end
end
local HEAD = "[MinidoracatServerPatchFor42][M923GateClearance] "
local INSTALLED = HEAD .. "cab collision lowered"
local function line(want) return #printed == 1 and printed[1]:sub(1, #want) == want end
-- 只改到駕駛室那個箱子：body 是第 2 個 physics 區塊的文字
local function editCab(from, to)
    local a = select(2, RAW:find("physics box.-physics box"))
    local s, e = RAW:find(from, a, true)
    assert(s, "上游文字找不到 " .. from)
    return RAW:sub(1, s - 1) .. to .. RAW:sub(e + 1)
end

local CHANGED = "box1 at.y, box1 size.y"
local function suite(source)
    -- 0. 前提：上游還是過不去。這裡 FAIL 代表上游改了，照 upstream.json 的 recheck 重核
    local truck = build()
    local cab = truck.shapes[2]
    check("premise: two boxes, the cab is the top one", #truck.shapes == 2 and top(cab) > top(truck.shapes[1]))
    check("premise: unpatched cab hits the second floor", top(cab) + GROUND > FLOOR)
    local n = 0
    for _ in RAW:gmatch("\n%s*vehicle%s+%w+") do n = n + 1 end
    check("premise: upstream has only this one vehicle", n == 1)

    -- 1. 客戶端、單機
    local before, low, high = truck:params(), bottom(cab), top(cab)
    run(source)
    check("client: fits under the second floor with at least 0.1 to spare", top(cab) + GROUND <= FLOOR - 0.1)
    check("client: still above the body box, lowered by about 0.3", top(cab) > top(truck.shapes[1]) and math.abs(high - top(cab) - 0.304) < 0.001)
    check("client: bottom of the box stays", math.abs(bottom(cab) - low) < 1e-9)
    check("client: only the cab box height changes, the body box does not", changed(before, truck:params()) == CHANGED)
    check("client: sent to the physics engine once, with the new box", #truck.sent == 1 and changed(truck.sent[1], truck:params()) == "")
    check("client: one installed line", line(INSTALLED))

    -- 2. 重跑（debug 單檔重載）：不會再壓一次
    local once = truck:params()
    run(source)
    check("rerun: skipped, nothing changes", line(HEAD .. "skip: the cab is ") and changed(once, truck:params()) == "" and #truck.sent == 1)

    -- 3. 專用伺服器：同樣的數值，不碰物理引擎（那裡沒有載入）
    truck = build({ server = true })
    run(source)
    check("server: same values as the client", changed(once, truck:params()) == "" and line(INSTALLED))
    check("server: physics engine not called", #truck.sent == 0)

    -- 4. 啟用清單寫成 \id（正式服 Mods= 的寫法）
    truck = build({ mods = { "\\" .. MOD } })
    run(source)
    check("mod listed as \\id: applied", #truck.sent == 1 and line(INSTALLED))

    -- 5. 沒裝 M923：什麼都不做、不印
    truck = build({ mods = { "damnlib", "rSemiTruck", "MinidoracatServerPatchFor42" } })
    local globals = {}
    for k in pairs(_G) do globals[k] = true end
    run(source)
    local leaked = false
    for k in pairs(_G) do if not globals[k] then leaked = true end end
    check("M923 not active: nothing read, nothing changed, no log, no global",
        world.looked == 0 and #truck.sent == 0 and #printed == 0 and not leaked and changed(before, truck:params()) == "")

    -- 6. 上游改了駕駛室碰撞箱的任何一個數字、箱子數、型別或比例：不改、印 skip
    for _, e in ipairs({
        { "offset x", "0.0000 1.9713", "0.1000 1.9713" }, { "offset y", "1.9713", "1.9000" }, { "offset z", "1.2444", "1.2000" },
        { "width", "2.0222", "2.1000" }, { "height", "0.8222", "0.7000" }, { "length", "1.5778", "1.6000" },
        { "rotate x", "0.0000 0.0000 0.0000", "5.0000 0.0000 0.0000" }, { "rotate y", "0.0000 0.0000 0.0000", "0.0000 5.0000 0.0000" },
        { "rotate z", "0.0000 0.0000 0.0000", "0.0000 0.0000 5.0000" },
    }) do
        truck = build({ raw = editCab(e[2], e[3]) })
        before = truck:params()
        run(source)
        check("upstream changed the cab " .. e[1] .. ": left alone", line(HEAD .. "skip: the cab is ") and #truck.sent == 0 and changed(before, truck:params()) == "")
    end
    local function skipped(label, opt, why)
        truck = build(opt)
        before = truck:params()
        run(source)
        check(label, line(HEAD .. "skip: " .. why) and #truck.sent == 0 and changed(before, truck:params()) == "")
    end
    local third = RAW:gsub("(physics box%s*%b{})", "%1\n%1", 1)
    skipped("upstream added a box: left alone", { raw = third }, "it has 3 boxes now")
    skipped("upstream dropped a box: left alone", { raw = (RAW:gsub("physics box%s*%b{}", "", 1)) }, "it has 1 boxes now")
    skipped("upstream rescaled the truck: left alone", { raw = (RAW:gsub("scale = 0.9000", "scale = 1.0000", 1)) }, "the cab is ")
    truck = build()
    truck.shapes[2].getTypeString = function() return "sphere" end
    run(source)
    check("cab is not a box any more: left alone", line(HEAD .. "skip: the cab is sphere") and #truck.sent == 0)

    -- 7. 找不到車、找到別台同名的、API 改名：印原因、不丟錯
    skipped("vehicle gone: reported", { missing = true }, "vehicle not found")
    skipped("another module's vehicle is found instead: left alone", { fullName = "Other.83amgeneralM923" }, "vehicle not found")
    skipped("Lua error: caught and reported", { apiError = true }, "failed ")
end

suite(SOURCE)

if arg[1] == "--mutants" then
    local MUTANTS = {
        { "ignore activation", 'if not (mods:contains("83amgeneralM923") or mods:contains("\\\\83amgeneralM923")) then return end', "" },
        { "ignore \\id form", ' or mods:contains("\\\\83amgeneralM923")', "" },
        { "no missing-vehicle check", "not truck or ", "" },
        { "no identity check", " or truck:getFullName() ~= full", "" },
        { "no box count check", 'if truck:getPhysicsShapeCount() ~= 2 then return "it has " .. truck:getPhysicsShapeCount() .. " boxes now" end', "" },
        { "no original-value check", 'if now ~= CAB then return "the cab is " .. now .. " now" end', "" },
        { "lower the body box instead", "truck:getPhysicsShape(1)", "truck:getPhysicsShape(0)" },
        { "not low enough", "local TOP = 1.84", "local TOP = 1.94" },
        { "too low", "local TOP = 1.84", "local TOP = 1.60" },
        { "slide the box down instead of shrinking it", "size:set(size:x(), TOP - bottom, size:z())", "" },
        { "shrink around the centre", "at:set(at:x(), (TOP + bottom) / 2, at:z())", "" },
        { "narrower too", "size:set(size:x(),", "size:set(size:x() * 0.9," },
        { "shorter too", "TOP - bottom, size:z())", "TOP - bottom, size:z() * 0.9)" },
        { "never sent to the physics engine", "if not isServer() then truck:toBullet() end", "" },
        { "sent on the server too", "if not isServer() then truck:toBullet() end", "truck:toBullet()" },
        { "sent before the change", [[
    size:set(size:x(), TOP - bottom, size:z())
    at:set(at:x(), (TOP + bottom) / 2, at:z())
    if not isServer() then truck:toBullet() end]], [[
    if not isServer() then truck:toBullet() end
    size:set(size:x(), TOP - bottom, size:z())
    at:set(at:x(), (TOP + bottom) / 2, at:z())]] },
        { "no pcall", "pcall(lower)", "true, lower()" },
    }
    local caught = 0
    for _, mu in ipairs(MUTANTS) do
        local a, b = SOURCE:find(mu[2], 1, true)
        assert(a and not SOURCE:find(mu[2], b + 1, true), "mutant text not found exactly once: " .. mu[1])
        local src = SOURCE:sub(1, a - 1) .. mu[3] .. SOURCE:sub(b + 1)
        assert(load(src), "mutant does not compile: " .. mu[1])
        local f0, p0 = fail, pass
        quiet = true
        local ok = pcall(suite, src)
        quiet, print = false, rawPrint
        local hit = not ok or fail > f0
        fail, pass = f0, p0
        rawPrint((hit and "  CAUGHT  " or "  MISSED  ") .. mu[1])
        if hit then caught = caught + 1 end
    end
    if caught < #MUTANTS then fail = fail + (#MUTANTS - caught) end
end

rawPrint(("\n%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
