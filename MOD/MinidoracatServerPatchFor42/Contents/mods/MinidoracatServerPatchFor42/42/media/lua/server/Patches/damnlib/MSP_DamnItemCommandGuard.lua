--[[
MSP_DamnItemCommandGuard — damnlib 伺服器端的給物品指令沒驗證呼叫來源

【上游】that DAMN Library（Workshop 3171167894，mod id damnlib，作者 KI5／bikinihorst；42.22.2 載入 `42.20/`）。
upstream.json 有登記（上游宣告 On Lockdown，repo 不留上游快照）。

【缺陷】伺服器端的給物品指令沒驗證呼叫來源：處理器 DAMN.ServerHandlers.addItemsToPlayerInventory
（42.20/media/lua/server/Commands/DAMN_Items.lua:63-102）由 server/DAMN_Server.lua:14-36 的 OnClientCommand 分派，
分派前沒有檢查是誰呼叫。這個處理器的正當呼叫者只有伺服器自己的製作回呼：
shared/DAMN_Shared.lua:31-70 的 DAMN:addItemsToPlayerInventory 在 isServer() 時直接呼叫處理器（:64-69），
呼叫它的是 server/ 的 OnCreate（DAMN_damnCraft.lua 的 MakeRubberStrips、MakeTirePieces、Dismantle* 等）與
69mini（Workshop 2937786633）server/69mini_server.lua:138。全 workshop 沒有客戶端程式在 MP 送這個指令（2026-12-03 rg）。

【修法】伺服器端的給物品指令改成只接受伺服器自己的製作回呼：包住 DAMN:addItemsToPlayerInventory，呼叫期間把計數加一、
結束一定減回（pcall，錯誤照丟）；包住處理器，計數大於 0 才呼叫上游處理器，否則不生物品，每個玩家第 1、10、100、1000…次
各印一行 log（行數隨次數取對數成長）。處理器在就一定包：共用方法不在時印一行說明，所有給物品請求都拒絕，網路入口不留空檔；
處理器不在才印 NOT installed、什麼都不包。已經是本補丁的包裝就不再包。
錯誤照丟時帶上 pcall 拿到的堆疊：Kahlua 的 pcall 失敗回 false、訊息、堆疊字串、例外（KahluaThread.java:1456-1463），
error 的第二個參數是堆疊字串而不是層級（BaseLib.java:248-256），傳回去 log 才看得到上游出錯的位置。
處理器與方法都在呼叫當下從表上查（DAMN_Server.lua:36、DAMN_Shared.lua:68，製作回呼用 DAMN: 冒號呼叫），換表上的欄位就生效。
只在 isServer()（專用服、合作主機）安裝：單機兩個都是 false，上游走 sendLibCommand → sendClientCommand，在本機觸發
OnClientCommand（LuaManager.java:8872-8885、SinglePlayerClient.java:101、SinglePlayerServer.java:197），擋了單機製作會拿不到東西。
MP 的指令由 GameServer.java:2335 觸發 OnClientCommand。安裝在 OnInitGlobalModData（GlobalModData.java:51-55）：全部 Lua 載入之後、
玩家能製作之前。執行期 reload 上游檔會換回上游原樣直到重開或再觸發。

【為什麼不改上游】上游宣告 On Lockdown（不得修改、重新打包或散布其檔案）。本補丁不含上游內容，只換兩個表欄位。
車輛管理 MOD 只管與車有關的指令（2026-10-03 裁定），這個與車無關，放本 repo。

【軟依賴】不 require 上游。不是伺服器、或 getActivatedMods() 沒有 damnlib 就直接 return：不註冊事件、不印 log。
OnInitGlobalModData 時處理器不在就印 NOT installed、什麼都不包；共用方法不在就只包處理器、拒絕所有給物品請求並印一行說明。

【E2E】MSP_DamnItemCommandGuard.original 是上游處理器、sharedOriginal 是上游 DAMN.addItemsToPlayerInventory；
負對照（expect=bug）把 DAMN.ServerHandlers.addItemsToPlayerInventory 與 DAMN.addItemsToPlayerInventory 設回這兩個。

【上游更新時要重核】見 upstream.json damnlib 那筆的 recheck；離線測試 scripts/test_damn_item_command_guard.lua 的「前提」FAIL＝上游改了。
]]

local PREFIX = "[MinidoracatServerPatchFor42][damnlib]"

if not isServer() then return end
local mods = getActivatedMods()
if not (mods:contains("damnlib") or mods:contains("\\damnlib")) then return end

local NAME = "addItemsToPlayerInventory"

-- Kahlua 數字都是 double，用乘法找 10 的次方，不靠 tostring 的格式
local function isPowerOfTen(n)
    local p = 1
    while p < n do p = p * 10 end
    return p == n
end

local function install()
    local handlers = DAMN and DAMN.ServerHandlers
    local handler = type(handlers) == "table" and handlers[NAME]
    local shared = DAMN and DAMN[NAME]
    if type(shared) ~= "function" then shared = nil end
    local prev = MSP_DamnItemCommandGuard or {}
    if prev.wrapper ~= nil and handler == prev.wrapper and shared == prev.sharedWrapper then return end
    if type(handler) ~= "function" then
        print(PREFIX .. " item command guard NOT installed: DAMN.ServerHandlers." .. NAME
            .. " missing; re-check upstream.json recheck notes")
        return
    end
    -- 只有一邊被上游 reload 換掉時，另一邊拆回原函式再包，不包到自己的包裝
    local original = handler == prev.wrapper and prev.original or handler
    local sharedOriginal = shared
    if shared ~= nil and shared == prev.sharedWrapper then sharedOriginal = prev.sharedOriginal end
    local rejected = prev.rejected or {}
    local depth = 0

    local sharedWrapper
    if sharedOriginal then
        sharedWrapper = function(self, ...)
            depth = depth + 1
            local ok, err, trace = pcall(sharedOriginal, self, ...)
            depth = depth - 1
            if not ok then
                if trace then error(err, trace) else error(err, 0) end
            end
        end
    end
    local function wrapper(playerObj, args)
        if depth > 0 then return original(playerObj, args) end
        local name = playerObj:getUsername()
        local n = (rejected[name] or 0) + 1
        rejected[name] = n
        if isPowerOfTen(n) then
            print(PREFIX .. " item command guard rejected a client item request from " .. tostring(name) .. " (" .. n .. " total)")
        end
    end

    handlers[NAME] = wrapper
    if sharedWrapper then
        DAMN[NAME] = sharedWrapper
    else
        print(PREFIX .. " item command guard: DAMN." .. NAME .. " missing; all item requests rejected")
    end
    MSP_DamnItemCommandGuard = { original = original, sharedOriginal = sharedOriginal, rejected = rejected,
        wrapper = wrapper, sharedWrapper = sharedWrapper }
    print(PREFIX .. " item command guard installed")
end

Events.OnInitGlobalModData.Add(install)
