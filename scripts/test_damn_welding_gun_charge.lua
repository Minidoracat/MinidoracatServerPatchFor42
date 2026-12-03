-- 離線測試：damnlib 焊槍電量不足補丁（MSP_DamnWeldingGunCharge）。載入「未修改的」上游（本機 Steam 訂閱副本）
--   damnlib <不高於 42.22 的最大版本目錄>/media/lua/server/Crafting/DAMN_damnCraft.lua，並讀上游配方、物品腳本當前提。
-- 假引擎：drainable 照 Java 實作，用 float 算——getMaxUses＝floor(1/useDelta)、setCurrentUsesFloat 先夾在 0～1 再
-- Math.round（DrainableComboItem.java:66-69、83-87）；非 drainable 的 InventoryItem uses 預設 1（InventoryItem.java:165）。
-- 上游原樣 vs 補丁逐次數（0～滿電）差分，不抄上游消耗量。
--   lua scripts/test_damn_welding_gun_charge.lua             行為與邊界
--   lua scripts/test_damn_welding_gun_charge.lua --mutants   另對補丁植入錯誤，確認測試抓得到

local U = dofile("scripts/lib_upstream_version.lua")
local ROOT = "D:/SteamLibrary/steamapps/workshop/content/108600/3171167894/mods/damnlib/"
local MEDIA = "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/damnlib/"
local PATCH = MEDIA .. "MSP_DamnWeldingGunCharge.lua"
local OTHER_PATCHES = { MEDIA .. "MSP_DamnRepairTarp.lua", MEDIA .. "MSP_DamnWeldingGunBattery.lua" }
local NAMES = { "RepairPlastic", "GunRubberCrafting" }
local GUN = "damnCraft.PlasticWeldingGun"

local VERSION = U.pick(ROOT)
local SCRIPTS = ROOT .. VERSION .. "/media/scripts/damnCraft/"
local UPSTREAM = ROOT .. VERSION .. "/media/lua/server/Crafting/DAMN_damnCraft.lua"
local UPSTREAM_SRC = U.readFile(UPSTREAM)
local FIXING = U.readFile(SCRIPTS .. "fixing_damnCraft.txt")
local RECIPES = U.readFile(SCRIPTS .. "recipes_damnCraft.txt")
local ITEMS = U.readFile(SCRIPTS .. "items_damnCraft.txt")

-- 腳本區塊：從「<kind> <name>」那一行到下一個同類宣告（沒有就到檔尾）
local function block(src, kind, name)
    local s = src:find("%f[%w]" .. kind .. "%s+" .. name .. "%s*\r?\n")
    if not s then return nil end
    local e = src:find("\n%s*" .. kind .. "%s+[%w_]+%s*\r?\n", s + 1)
    return src:sub(s, (e or #src + 1) - 1)
end
local function has(text, pattern) return text ~= nil and text:find(pattern) ~= nil end

local pass, fail = 0, 0
local rawPrint = print
local quiet = false
local function check(name, cond)
    if cond then pass = pass + 1 else fail = fail + 1 end
    if not quiet then rawPrint((cond and "  PASS  " or "  FAIL  ") .. name) end
end

-- ===== 假引擎 =====
local handlers, printed, active, side
function print(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    printed[#printed + 1] = table.concat(parts, " ")
end
local function printedMatching(text)
    local n = 0
    for _, line in ipairs(printed) do if line:find(text, 1, true) then n = n + 1 end end
    return n
end
Events = setmetatable({}, { __index = function(_, name)
    return { Add = function(fn)
        handlers[name] = handlers[name] or {}
        table.insert(handlers[name], fn)
    end }
end })
local function fire(name, ...) for _, fn in ipairs(handlers[name] or {}) do fn(...) end end
local function count(name) return #(handlers[name] or {}) end

-- side：sp＝單機（兩個都 false）、server＝專用服、client＝MP 客戶端
function isClient() return side == "client" end
function isServer() return side == "server" end
function getActivatedMods() return { contains = function(_, id) return active[id] == true end } end
Perks = { Mechanics = "Mechanics" }
function ZombRand(a) return a end

local function f32(x) return (string.unpack("f", string.pack("f", x))) end
local GUN_DELTA = f32(0.0009)
local function newItem(fullType, delta, uses)
    local it = { fullType = fullType, delta = delta or 1, writes = 0, cond = 50, condMax = 100 }
    it.uses = uses or (delta and math.floor(f32(1 / delta)) or 1)
    function it:getFullType() return self.fullType end
    function it:getType() return self.fullType:match("[^.]+$") end
    function it:getCurrentUses() return self.uses end
    function it:getMaxUses() return math.floor(f32(1 / self.delta)) end
    function it:getCurrentUsesFloat()
        if self.failFloat then error("fake engine failure") end
        return f32(self.uses * self.delta)
    end
    function it:setCurrentUsesFloat(f)
        self.writes = self.writes + 1
        f = f32(math.max(0, math.min(1, f)))
        self.uses = math.floor(f32(f / self.delta) + 0.5)
    end
    function it:syncItemFields() end
    function it:getCondition() return self.cond end
    function it:getConditionMax() return self.condMax end
    function it:setCondition(c) self.cond = c end
    return it
end
local function list(items)
    return { size = function() return #items end, get = function(_, i) return items[i + 1] end }
end
local CHARACTER = { getPerkLevel = function() return 3 end }

-- 引擎做配方：keep 輸入是焊槍、損壞的塑膠零件與一個非焊槍的 drainable；呼叫時傳 data 與 character
-- opts.noDamaged：沒有 IsDamaged 輸入（上游 RepairPlastic 丟錯）；opts.failFloat：焊槍讀浮點電量時丟錯
local function craft(fn, uses, opts)
    opts = opts or {}
    local gun = newItem(GUN, GUN_DELTA, uses)
    gun.failFloat = opts.failFloat
    local part = newItem("damnlib.FakeBumper")
    local other = newItem("Base.FakeTorch", GUN_DELTA, 30)
    local data = {
        getAllKeepInputItems = function() return list({ gun, part, other }) end,
        getFirstInputItemWithFlag = function(_, flag) if flag == "IsDamaged" and not opts.noDamaged then return part end end,
        getPlayer = function() return CHARACTER end,
    }
    local ok, err = pcall(fn, data, CHARACTER)
    return gun, ok, err, part, other
end

local MUTATION
local function loadPatch()
    local source = U.readFile(PATCH)
    if MUTATION then
        local from, to = MUTATION[1], MUTATION[2]
        local s, e = source:find(from, 1, true)
        assert(s, "突變找不到原文：" .. from)
        source = source:sub(1, s - 1) .. to .. source:sub(e + 1)
    end
    assert(load(source, "@" .. PATCH))()
end

-- opts.patch：nil＝不載入補丁；"after"＝上游先載入（正式服：damnlib 在 Mods= 前面）；"before"＝補丁先載入（E2E 工具的順序）
-- opts.upstream＝"none"：連 DAMN 表都沒有；opts.remove＝<函式名>：上游沒有這個函式；opts.others：一起載入既有兩個 damnlib 補丁
local upstreamFns
local function reset(opts)
    opts = opts or {}
    handlers, printed, upstreamFns = {}, {}, {}
    active = opts.mods or { damnlib = true, MinidoracatServerPatchFor42 = true }
    side = opts.side or "server"
    DAMN, MSP_DamnWeldingGunCharge, MSP_DamnRepairTarp, MSP_DamnWeldingGunBattery = nil, nil, nil, nil
    local function upstream()
        if opts.upstream == "none" then return end
        assert(load(UPSTREAM_SRC, "@" .. UPSTREAM))()
        if opts.remove then DAMN.OnCreate[opts.remove] = nil end
        for _, name in ipairs(NAMES) do upstreamFns[name] = DAMN.OnCreate[name] end
        if opts.others then for _, p in ipairs(OTHER_PATCHES) do assert(load(U.readFile(p), "@" .. p))() end end
    end
    if opts.patch == "before" then loadPatch(); upstream()
    elseif opts.patch == "after" then upstream(); loadPatch()
    else upstream() end
    fire("OnInitGlobalModData", true)
end
local function wrapped(name)
    return MSP_DamnWeldingGunCharge ~= nil and DAMN.OnCreate[name] == MSP_DamnWeldingGunCharge.wrappers[name]
        and MSP_DamnWeldingGunCharge.originals[name] == upstreamFns[name] and upstreamFns[name] ~= nil
end
-- 回傳 製作後次數、pcall 是否成功、錯誤
local function usesAfter(fn, uses, opts)
    local gun, ok, err = craft(fn, uses, opts)
    return gun.uses, ok, err
end
local function patchedUses(name, uses, opts) return usesAfter(DAMN.OnCreate[name], uses, opts) end
local function originalUses(name, uses, opts) return usesAfter(upstreamFns[name], uses, opts) end

local function suite()
    -- 1. 前提（失敗＝上游改了，照 upstream.json damnlib 的 recheck 重核）
    local plastic = block(FIXING, "craftRecipe", "damnCraftRepairPlatic")
    check("前提：修塑膠配方用 DAMN.OnCreate.RepairPlastic、焊槍 mode:keep",
        has(plastic, "OnCreate%s*=%s*DAMN%.OnCreate%.RepairPlastic%s*,")
        and has(plastic, "%[damnCraft%.PlasticWeldingGun%]%s+mode:keep%s*,"))
    for _, r in ipairs({ "damnCraftMakeTireRubberNewSmall", "damnCraftMakeTireRubberNewLarge" }) do
        local b = block(RECIPES, "craftRecipe", r)
        check("前提：" .. r .. " 用 DAMN.OnCreate.GunRubberCrafting、焊槍 mode:keep",
            has(b, "OnCreate%s*=%s*DAMN%.OnCreate%.GunRubberCrafting%s*,")
            and has(b, "%[damnCraft%.PlasticWeldingGun%]%s+mode:keep%s*,"))
    end
    check("前提：焊槍 UseDelta 0.0009（1111 次）、DisappearOnUse = FALSE（歸 0 後焊槍留著）",
        has(block(ITEMS, "item", "PlasticWeldingGun"), "UseDelta%s*=%s*0%.0009%s*,")
        and has(block(ITEMS, "item", "PlasticWeldingGun"), "DisappearOnUse%s*=%s*FALSE%s*,"))
    reset()
    check("前提：上游原檔定義兩個 OnCreate",
        type(upstreamFns.RepairPlastic) == "function" and type(upstreamFns.GunRubberCrafting) == "function")
    check("前提：上游修塑膠 55 次不扣、56 次會扣、556 → 500",
        originalUses("RepairPlastic", 55) == 55 and originalUses("RepairPlastic", 56) < 56
        and originalUses("RepairPlastic", 556) == 500)
    check("前提：上游做橡膠 499 次不扣、556 → 56", originalUses("GunRubberCrafting", 499) == 499
        and originalUses("GunRubberCrafting", 556) == 56)
    local function upstreamShape(name)
        local skips, deducts = 0, 0
        for u = 1, 1111 do
            local after = originalUses(name, u)
            if after == u then skips = skips + 1 elseif after < u then deducts = deducts + 1 end
            if after == u and deducts > 0 then return false end -- 扣過之後不能又有不扣的（不是「電量夠才扣」）
        end
        return skips > 0 and deducts > 0
    end
    for _, name in ipairs(NAMES) do
        check("前提：上游 " .. name .. " 是「電量夠才扣、不夠不扣」（1～滿電逐次）", upstreamShape(name))
    end

    -- 2. 兩種載入順序：逐次數和上游原樣比
    for _, order in ipairs({ "after", "before" }) do
        reset({ patch = order })
        check(order .. "：OnInitGlobalModData 時包上兩個、印一行 installed",
            wrapped("RepairPlastic") and wrapped("GunRubberCrafting") and #printed == 1
            and printedMatching("welding gun charge fix installed (RepairPlastic, GunRubberCrafting)") == 1)
        for _, name in ipairs(NAMES) do
            local bad
            for u = 0, 1111 do
                local orig, okO, errO = originalUses(name, u)
                local got, okP, errP = patchedUses(name, u)
                local want = (u > 0 and orig == u) and 0 or orig
                if not (okO and okP) then
                    bad = string.format("%s 初始 %d 次：%s丟錯 %s", name, u, okO and "補丁" or "上游", tostring(okO and errP or errO))
                    break
                end
                if got ~= want then bad = string.format("%d 次：上游 %d、補丁 %d", u, orig, got) break end
            end
            check(order .. "：" .. name .. " 0～1111 次：上游沒扣的歸 0、有扣的和上游相同" .. (bad and "（" .. bad .. "）" or ""),
                bad == nil)
        end
        check(order .. "：修塑膠 1、55 次 → 0；56、556 次與上游相同",
            patchedUses("RepairPlastic", 1) == 0 and patchedUses("RepairPlastic", 55) == 0
            and patchedUses("RepairPlastic", 56) == originalUses("RepairPlastic", 56)
            and patchedUses("RepairPlastic", 556) == 500)
        check(order .. "：做橡膠 1、333、499 次 → 0；556 次 → 56",
            patchedUses("GunRubberCrafting", 1) == 0 and patchedUses("GunRubberCrafting", 333) == 0
            and patchedUses("GunRubberCrafting", 499) == 0 and patchedUses("GunRubberCrafting", 556) == 56)
    end

    -- 3. 邊界
    for _, name in ipairs(NAMES) do
        local gun, ok = craft(DAMN.OnCreate[name], 0)
        check(name .. "：焊槍 0 次不動、不寫入", ok and gun.uses == 0 and gun.writes == 0)
        local _, ok2, _, part, other = craft(DAMN.OnCreate[name], 30)
        check(name .. "：非焊槍的 keep 物品不動、不寫入", ok2 and other.uses == 30 and other.writes == 0
            and part.uses == 1 and part.writes == 0)
    end
    local _, _, _, part = craft(DAMN.OnCreate.RepairPlastic, 30)
    check("修塑膠：零件耐久照上游修（50 + ZombRand(17, 35) 假 17 → 67）", part.cond == 67)
    local gun, ok, err = craft(DAMN.OnCreate.RepairPlastic, 30, { noDamaged = true })
    local gunO, okO, errO = craft(upstreamFns.RepairPlastic, 30, { noDamaged = true })
    check("修塑膠：上游丟錯（沒有損壞零件）時照丟、焊槍不歸零", not ok and not okO and gun.uses == 30 and gun.writes == 0
        and tostring(err) == tostring(errO))
    gun, ok, err = craft(DAMN.OnCreate.GunRubberCrafting, 30, { failFloat = true })
    check("做橡膠：上游丟錯時照丟、焊槍不歸零", not ok and tostring(err):find("fake engine failure", 1, true) ~= nil
        and gun.uses == 30 and gun.writes == 0)
    local beforeKeys = {}
    for k in pairs(_G) do beforeKeys[k] = true end
    craft(DAMN.OnCreate.RepairPlastic, 30)
    craft(DAMN.OnCreate.GunRubberCrafting, 30)
    local extra
    for k in pairs(_G) do if not beforeKeys[k] then extra = k end end
    check("製作時不寫全域", extra == nil)

    -- 4. 安裝條件
    reset({ patch = "after", side = "sp", mods = { ["\\damnlib"] = true } })
    check("單機、mod id 寫成 \\damnlib：照樣包上", wrapped("RepairPlastic") and wrapped("GunRubberCrafting")
        and patchedUses("RepairPlastic", 55) == 0)
    reset({ patch = "after", mods = { MinidoracatServerPatchFor42 = true } })
    check("damnlib 沒啟用：不註冊事件、不設全域表、不印 log", count("OnInitGlobalModData") == 0
        and MSP_DamnWeldingGunCharge == nil and #printed == 0 and DAMN.OnCreate.RepairPlastic == upstreamFns.RepairPlastic)
    reset({ patch = "after", side = "client" })
    check("MP 客戶端：不註冊事件、不包、不印 log", count("OnInitGlobalModData") == 0 and MSP_DamnWeldingGunCharge == nil
        and #printed == 0 and DAMN.OnCreate.GunRubberCrafting == upstreamFns.GunRubberCrafting)
    reset({ patch = "after", upstream = "none" })
    check("damnlib 啟用但沒有 DAMN 表：兩個函式各印一行 NOT installed、不設全域表、不報錯",
        MSP_DamnWeldingGunCharge == nil and #printed == 2
        and printedMatching("welding gun charge fix NOT installed: RepairPlastic missing; re-check upstream.json recheck notes") == 1
        and printedMatching("welding gun charge fix NOT installed: GunRubberCrafting missing") == 1)
    for _, missing in ipairs(NAMES) do
        local present = missing == "RepairPlastic" and "GunRubberCrafting" or "RepairPlastic"
        reset({ patch = "after", remove = missing })
        check("上游缺 " .. missing .. "：它印 NOT installed，" .. present .. " 照裝、全域表只有它",
            wrapped(present) and MSP_DamnWeldingGunCharge.wrappers[missing] == nil
            and MSP_DamnWeldingGunCharge.originals[missing] == nil and DAMN.OnCreate[missing] == nil and #printed == 2
            and printedMatching("NOT installed: " .. missing .. " missing") == 1
            and printedMatching("welding gun charge fix installed (" .. present .. ")") == 1
            and patchedUses(present, 1) == 0)
    end
    for _, order in ipairs({ "after", "before" }) do
        reset({ patch = order, others = true })
        check(order .. "：和防水布、拆電池補丁並存，三個都裝上、焊槍照修", wrapped("RepairPlastic") and wrapped("GunRubberCrafting")
            and MSP_DamnRepairTarp ~= nil and DAMN.OnCreate.RepairTarp == MSP_DamnRepairTarp.wrapper
            and MSP_DamnWeldingGunBattery ~= nil
            and DAMN.OnCreate.PlasticWeldingGunBatteryRemoval == MSP_DamnWeldingGunBattery.handler
            and #printed == 3 and printedMatching("NOT installed") == 0 and patchedUses("RepairPlastic", 55) == 0)
    end

    -- 5. 補丁再載入、OnInitGlobalModData 再觸發：不重包、不再印
    reset({ patch = "after" })
    loadPatch()
    fire("OnInitGlobalModData", true)
    check("再觸發：不重包（originals 仍是上游原函式）、只印一行 installed、修補照常", #printed == 1
        and wrapped("RepairPlastic") and wrapped("GunRubberCrafting")
        and patchedUses("RepairPlastic", 55) == 0 and patchedUses("GunRubberCrafting", 556) == 56)
end

rawPrint("== damnlib 焊槍電量不足補丁（上游 " .. VERSION .. "）")
suite()

if arg and arg[1] == "--mutants" then
    local mutants = {
        { "拿掉「次數沒變」", "before[i] > 0 and kept:get(i):getCurrentUses() == before[i] then", "before[i] > 0 then" },
        { "拿掉 > 0", "if before[i] > 0 and kept:get(i)", "if kept:get(i)" },
        { "比錯物品型別（getType）", "it:getFullType() == GUN", "it:getType() == GUN" },
        { "比錯物品型別（反了）", "it:getFullType() == GUN", "it:getFullType() ~= GUN" },
        { "只包一個函式", '{ "RepairPlastic", "GunRubberCrafting" }', '{ "RepairPlastic" }' },
        { "沒呼叫上游", "        original(data, character)\n", "" },
        { "足電扣完才丟錯", "kept:get(i):setCurrentUsesFloat(0) end",
            'kept:get(i):setCurrentUsesFloat(0) elseif before[i] > 0 then error("after deduct") end' },
        { "吞掉上游錯誤", "        original(data, character)\n", "        pcall(original, data, character)\n" },
        { "不擋重包", "elseif fn ~= state.wrappers[name] then", "else" },
        { "缺函式就整個不裝", "recheck notes\")\n", "recheck notes\")\n            return\n" },
        { "載入時就裝", "Events.OnInitGlobalModData.Add(install)", "install()" },
        { "客戶端也裝", "if isClient() then return end", "" },
        { "不檢查上游啟用", 'if not (mods:contains("damnlib") or mods:contains("\\\\damnlib")) then return end', "" },
        { "不認 \\damnlib", ' or mods:contains("\\\\damnlib")', "" },
    }
    rawPrint("== 突變")
    local survived = 0
    for _, m in ipairs(mutants) do
        MUTATION = { m[2], m[3] }
        local before, beforePass = fail, pass
        quiet = true
        local ok, err = pcall(suite)
        quiet = false
        local missing = not ok and tostring(err):find("突變找不到原文", 1, true) ~= nil
        local killed = not missing and (not ok or fail > before)
        fail, pass = before, beforePass
        if not killed then survived = survived + 1 end
        rawPrint((killed and "  KILLED    " or "  SURVIVED  ") .. m[1] .. (ok and "" or "（" .. tostring(err):sub(1, 80) .. "）"))
    end
    MUTATION = nil
    check("所有突變都被抓到", survived == 0)
end

rawPrint(string.format("結果：%d PASS，%d FAIL", pass, fail))
os.exit(fail == 0 and 0 or 1)
