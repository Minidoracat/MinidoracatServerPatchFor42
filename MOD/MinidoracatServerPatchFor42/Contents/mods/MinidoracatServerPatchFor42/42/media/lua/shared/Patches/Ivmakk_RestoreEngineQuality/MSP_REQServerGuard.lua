--[[
MSP_REQServerGuard — Restore Engine Quality 的伺服器端驗證、固定每輪零件數、Vehicle Manager 車權

【上游】Restore Engine Quality（Workshop 3543612325，mod id Ivmakk_RestoreEngineQuality，核對版本 1.2.3；42/ 目錄）。
upstream.json 有登記，Workshop 更新時 Action 會開 issue。

【缺陷】`42/media/lua/shared/REQ_ISRestoreEngineQuality.lua` 的 complete（:74-112）與 getDuration（:35-43）在伺服器端缺少驗證。
細節不寫在公開檔。

【修法】OnGameBoot（全部 shared 載入之後；專用服在 Vehicle Manager 於 OnServerStarted 包動作之前，GameServer.java:1536、:1573）：
- 兩端：每輪耗用的引擎零件數固定為上游預設 2（換掉 REQ_ModOptions.getEnginePartsPerIteration），選單預覽、排入前檢查與伺服器結果一致；
  MOD 選項的滑桿不再有作用。
- 兩端：有 Vehicle Manager 就用它的公開 API 登記這個動作需要 REPAIR 權限（和原版修引擎相同；客戶端排入時才會送出意圖）。
  Vehicle Manager 在場卻登記失敗（含登記時丟錯）時，執行修復的一端（伺服器或單機）拒絕所有修復（不讓車權檢查靜默消失），開服印一行。
- 只在 isServer()：換掉 complete 與 getDuration，由伺服器自己檢查修復條件、決定修復時間與結果；合格的修復和上游選單預覽相同，
  公式與扣料用上游自己的模組函式，不合格回 false、不改任何東西。判斷規則與理由寫在本 repo 不公開的維護文件。
  拒絕時每個玩家第 1、10、100…次各印一行。

【為什麼不改上游】本服不重新發布他人 MOD；合格的修復結果與上游相同。

【軟依賴】不 require 上游。getActivatedMods() 沒有 Ivmakk_RestoreEngineQuality 就直接 return：不註冊事件、不印 log。
上游模組或動作類別形狀不符時印一行 NOT installed，不換任何東西。Vehicle Manager 缺席時只少登記那一步。

【上游更新時要重核】scripts/test_req_server_guard.lua 載入上游原檔，比對合格修復與上游原樣的結果；照 upstream.json 的 recheck。
]]

local mods = getActivatedMods()
if not (mods:contains("Ivmakk_RestoreEngineQuality") or mods:contains("\\Ivmakk_RestoreEngineQuality")) then return end

local PREFIX = "[MinidoracatServerPatchFor42][Ivmakk_RestoreEngineQuality]"
local PARTS_PER_ITERATION = 2 -- 上游預設（REQ_ModOptions.lua:18、:42）
local MAX_TIME = 400 -- 上游選單排入修復用的時間（client/REQ_ISVehicleMechanics.lua:122、:125）
local NEAR = 3 -- 玩家到車身矩形的格數

local function isPowerOfTen(n)
    local p = 1
    while p < n do p = p * 10 end
    return p == n
end

-- 給 log 用：截 80 字、換掉控制字元（帳號來自客戶端），同 MSP_TsarConvertApplianceGuard
local BAD = pcall(string.char, 0x2028) and ("[%c" .. string.char(0x80) .. "-" .. string.char(0x9F, 0x2028, 0x2029) .. "]") or "%c"
local function clip(s) return (tostring(s):sub(1, 80):gsub(BAD, "?")) end

local function loadModules()
    local ok, m = pcall(function()
        return {
            options = require "REQ_ModOptions",
            requirements = require "REQ_Requirements",
            plan = require "REQ_RestorationPlan",
            inventory = require "REQ_Inventory",
        }
    end)
    if not ok or type(m) ~= "table" then return nil end
    local o, r, p, i, cls = m.options, m.requirements, m.plan, m.inventory, ISRestoreEngineQuality
    if type(o) ~= "table" or type(o.getEnginePartsPerIteration) ~= "function"
        or type(r) ~= "table" or type(r.checkMechanicSkillRequirement) ~= "function" or type(r.checkWrenchRequirement) ~= "function"
        or type(r.checkEnginePartsRequirement) ~= "function" or type(r.checkQualityRestorable) ~= "function"
        or type(p) ~= "table" or type(p.calculateFromGameState) ~= "function" or type(p.calculateNewEnginePower) ~= "function"
        or type(i) ~= "table" or type(i.consumeItemsByTypeRecurse) ~= "function"
        or type(cls) ~= "table" or type(cls.complete) ~= "function" or type(cls.getDuration) ~= "function" then
        return nil
    end
    return m
end

-- 照抄原版 VehicleUtils.RequiredKeyNotFound（server/Vehicles/Vehicles.lua:1380-1389）；伺服器不執行 client/，
-- 原函式讀 ISVehicleMechanics.cheat（客戶端除錯開關）會丟錯，改看角色的機械作弊
local function keyMissing(chr, part, vehicle)
    if not part:getScriptPart():isMechanicRequireKey() then return false end
    if SandboxVars.VehicleEasyUse then return false end
    if chr:isMechanicsCheat() then return false end
    if VehicleUtils.CheckForUnlockedDoorsWindows(vehicle) then return false end
    if chr:getInventory():haveThisKeyId(vehicle:getKeyId()) then return false end
    return true
end

local closest = nil -- getClosestPointOnExtents 的輸出參數，值不用
-- 同樓層、離車身矩形 NEAR 格內；車的樓層看 getMovingSquare（同 MSP_DamnArmorCommandGuard 的 related）
local function near(chr, vehicle)
    local sq = vehicle:getMovingSquare()
    local z = sq ~= nil and sq:getZ() or math.floor(vehicle:getZ())
    if math.floor(chr:getZ()) ~= z then return false end
    closest = closest or Vector2f.new()
    return vehicle:getClosestPointOnExtents(chr:getX(), chr:getY(), closest) <= NEAR * NEAR
end

-- 回傳 nil＝合格；否則固定的拒絕原因
local function refusal(m, state, chr, part)
    if not instanceof(chr, "IsoPlayer") then return "not a player" end
    if state.vmBroken then return "vehicle manager adapter missing" end
    if not instanceof(part, "VehiclePart") or part:getId() ~= "Engine" then return "not an engine" end
    local vehicle = part:getVehicle()
    if vehicle == nil or vehicle:isRemovedFromWorld() then return "no vehicle" end
    if chr:getVehicle() ~= nil then return "in a vehicle" end
    local r = m.requirements
    if not r.checkMechanicSkillRequirement(chr, part) then return "skill" end
    if not r.checkWrenchRequirement(chr) then return "no wrench" end
    if not r.checkEnginePartsRequirement(chr, PARTS_PER_ITERATION) then return "not enough parts" end
    if not r.checkQualityRestorable(chr, part) then return "already restored" end
    if keyMissing(chr, part, vehicle) then return "no key" end
    if not near(chr, vehicle) then return "too far" end
    return nil
end

-- 扣料前確認計畫的形狀：上游改名時寧可不修，也不要扣了零件才出錯（功率公式在算計畫時已跑過一次）
local function planOk(plan)
    return type(plan) == "table" and type(plan.usedParts) == "number" and type(plan.newQuality) == "number"
        and type(plan.currentQuality) == "number" and type(plan.qualityPerIteration) == "number"
        and type(plan.newEnginePower) == "number" and type(plan.engineLoudnessFeature) == "number"
end

local function makeComplete(m, state)
    local rejected = state.rejected
    return function(self)
        local chr, part = self.character, self.part
        local why = refusal(m, state, chr, part)
        if why ~= nil then
            local who = instanceof(chr, "IsoPlayer") and chr:getUsername() or tostring(chr)
            local n = (rejected[who] or 0) + 1
            rejected[who] = n
            if isPowerOfTen(n) then
                print(PREFIX .. " restore rejected from " .. clip(who) .. ": " .. why .. " (" .. n .. " total)")
            end
            return false
        end
        local vehicle = part:getVehicle()
        -- 每輪零件數用本補丁固定的值
        local plan = m.plan.calculateFromGameState(chr, part, PARTS_PER_ITERATION)
        if not planOk(plan) then
            if not state.planWarned then
                state.planWarned = true
                print(PREFIX .. " restore plan shape changed: restores refused; re-check upstream.json recheck notes")
            end
            return false
        end
        if plan.usedParts <= 0 or plan.newQuality <= plan.currentQuality then return false end
        local removed = m.inventory.consumeItemsByTypeRecurse(chr, "EngineParts", plan.usedParts)
        local quality, power = plan.newQuality, plan.newEnginePower
        if removed ~= plan.usedParts then
            -- 重驗與扣料在同一次呼叫裡，數得到的都扣得到；萬一沒扣足，只照扣到的整輪數算
            print(PREFIX .. " restore consumed " .. removed .. " of " .. plan.usedParts .. " engine parts")
            local steps = math.floor(removed / PARTS_PER_ITERATION)
            quality = math.floor(math.min(100, vehicle:getEngineQuality() + steps * plan.qualityPerIteration))
            power = math.floor(m.plan.calculateNewEnginePower(vehicle, quality))
        end
        if quality <= plan.currentQuality then return false end
        vehicle:setEngineFeature(quality, plan.engineLoudnessFeature, power)
        addXp(chr, Perks.Mechanics, removed * 3)
        vehicle:transmitEngine()
        chr:sendObjectChange(IsoObjectChange.MECHANIC_ACTION_DONE, { success = true })
        return true
    end
end

local function getDuration(self)
    if self.part == nil then return 0 end
    if self.character:isTimedActionInstant() then return 1 end
    return MAX_TIME
end

local function partOf(a)
    local p = a.part
    return p ~= nil and instanceof(p, "VehiclePart") and p or nil
end
local function vehicleOf(a)
    local p = partOf(a)
    return p ~= nil and p:getVehicle() or nil
end

local function install()
    local m = loadModules()
    if m == nil then
        print(PREFIX .. " restore guard NOT installed: upstream modules or ISRestoreEngineQuality shape changed; re-check upstream.json recheck notes")
        return
    end
    -- OnGameBoot 在客戶端可能觸發不只一次：狀態放全域，只換一次、只登記一次、只印一次
    -- （專用服只觸發一次；只換一次也免得蓋掉 Vehicle Manager 在 OnServerStarted 包上的外層）
    local state = MSP_REQServerGuard
    if state == nil then
        state = { rejected = {} }
        MSP_REQServerGuard = state
    end
    m.options.getEnginePartsPerIteration = function() return PARTS_PER_ITERATION end
    if state.vm == nil then
        local api = MinidoracatVehicleManagerAPI
        -- 登記丟錯也要走到下面換 complete：pcall 包住，只有回傳 true 才算登記成功
        local ok, registered = pcall(function()
            return type(api) == "table" and type(api.registerActionAdapter) == "function"
                and api.registerActionAdapter({ class = "ISRestoreEngineQuality", action = "REPAIR",
                    vehicleOf = vehicleOf, partOf = partOf, stages = { "complete" } })
        end)
        state.vm = ok and registered == true
        state.vmBroken = not state.vm and (mods:contains("MinidoracatVehicleManagerFor42") or mods:contains("\\MinidoracatVehicleManagerFor42"))
        -- 原因只給 log 看：字串截取、布林與數字照印，其他只記型別（不對錯誤物件呼叫 tostring，免得這裡丟錯又跳過下面的拒修）
        local t = type(registered)
        local why = t == "string" and clip(registered) or (t == "boolean" or t == "number") and tostring(registered) or t
        state.vmWhy = ok and ("returned " .. why) or why
    end
    local cls = ISRestoreEngineQuality
    local server = isServer()
    -- 執行 complete 的一端：專用服與合作主機（isServer），或單機（兩者都 false）；多人的客戶端不跑 complete
    local authority = server or not isClient()
    if server and state.complete == nil then
        state.complete = makeComplete(m, state)
        cls.complete = state.complete
        cls.getDuration = getDuration
    elseif authority and state.vmBroken and state.complete == nil then
        -- 單機：VM 也看車權（它在 OnGameStart 包已登記的動作），登記失敗時同樣不讓車權檢查靜默消失
        state.complete = function() return false end
        cls.complete = state.complete
    end
    if not state.logged then
        state.logged = true
        print(PREFIX .. " restore guard installed (parts per step " .. PARTS_PER_ITERATION .. ", server check " .. tostring(server)
            .. ", vehicle manager " .. tostring(state.vm) .. ")")
        if state.vmBroken and authority then
            print(PREFIX .. " Vehicle Manager is active but the REPAIR adapter was NOT registered (" .. state.vmWhy .. "): restores are refused")
        end
    end
end

Events.OnGameBoot.Add(install)
