--[[
MSP_KI5PartRecipes — KI5 車輛有些可拆裝零件沒有任何配方能做

【上游】KI5 系列車輛 MOD 與 damnlib（Workshop 3171167894），逐筆登記在 upstream.json（`patches` 含本檔者）；
核對版本為各筆的 acked_time_updated。資料表 MSP_KI5PartRecipesData.lua 每列記了上游 mod id。

【缺陷】
這些零件只能從車上拆下來取得，車沒生成那件就永遠拿不到（例：87 MR2 尾翼、90 E30 敞篷軟頂）。
塑膠件原 MOD 可用 damnlib 石膏翻模複製，但要先有一件母件（recipes_damnCraft.txt damnCraftMakePlasterMold）。

【修法】
media/scripts/recipes/MSP_KI5PartRecipes.txt 為每件零件放一條 `module Base` 的空殼配方，只有 `Tags = RightClickOnly`。
本檔在 shared Lua 載入時（腳本已全部載入、世界初始化之前：GameServer.java:1506-1536、Core.java:3522-3540、
IngameState.java:1047-1069）對「上游啟用、產物與材料都存在」的空殼：
- 清掉 RightClickOnly，用 `CraftRecipe:Load(name, body)` 填入資料表的配方本體與 outputs（Load 只設 body 寫到的欄位，
  Tags 是追加，CraftRecipe.java:354-491），再 `OnScriptsLoaded(nil)` 解析 timedAction（:694-769）。
- 至少填了一條就重建一次配方 tag 索引 `CraftRecipeManager.Init()`（索引在腳本載入時就建好，CraftRecipeManager.java:70-75）。
產物圖示與物品解析由之後的 PostWorldDictionaryInit 照一般配方處理（CraftRecipe.java:772-792）。
要先讀雜誌的設 `NeedToBeLearn = True` 與 `MetaRecipe = <該車雜誌教的既有配方>`：isRecipeKnown 認 meta（IsoGameCharacter.java:11717-11724）。
兩端各跑同一支 shared Lua、結果相同；配方定義不經網路同步，封包只帶配方名。

沒填的空殼留在配方清單裡，但製作視窗看不到：
- 原版：HandcraftLogic.filterRecipeList 濾掉 RightClickOnly（HandcraftLogic.java:189-192），「顯示全部」也走這裡。
- Neat Crafting：主清單讀同一份過濾結果。例外是選了分類、沒有搜尋字，而 Java 過濾或它自己的勾選（只顯示可製作等）
  讓這個分類變空時，它改掃原始清單（NC_FilterBar.lua:339-351、:550-590）；那裡的 RightClickOnly 判斷在 CraftRecipeTag
  沒暴露給 Lua 時恆為 false（:454-464），原版的 RightClickOnly 配方也一樣會漏。
- 物品右鍵選單只查 InHandCraft／AnySurfaceCraft（CraftRecipeManager.java:1279-1281），空殼不在裡面。
不能從清單移除：getAllCraftRecipes 每次呼叫都從 bucket 重建（ScriptType.java:107-114 的 Clear、ScriptBucketCollection.java:92-111）。

【為什麼不改上游】
KI5 宣告 On Lockdown，不得修改或重包。也不能寫成一般靜態配方：outputs 引用的物品不存在時
OutputMapper 丟例外（OutputMapper.java:76-83）→ hasLoadErrors（ScriptManager.java:1770-1778）→
WorldDictionaryException（IsoWorld.java:2455-2459），上游一拔伺服器就開不起來。

【軟依賴】
不 require 任何上游。資料表的上游一個都沒啟用時，什麼都不做：不 Load、不重建索引、不註冊事件、不印 log。

【上游更新時要重核】
`python scripts/ki5recipes/build.py --check`（上游 MOD 或 MinidoracatModLangFor42 更新後都跑）；各種失敗訊息的處置寫在
upstream.json 這些上游的 recheck。資料表與空殼由 build.py 產生，不手改。執行期物品或材料不在時，那一條不填並印一行 skip。
]]

local PREFIX = "[MinidoracatServerPatchFor42][KI5PartRecipes]"
local HIDE = "RightClickOnly" -- 空殼唯一的 tag；製作清單濾掉它（HandcraftLogic.java:189-192）

local DATA = require "Patches/MSP_KI5PartRecipesData"

local mods = getActivatedMods()
local sm = getScriptManager()

local function active(id) return mods:contains(id) or mods:contains("\\" .. id) end

-- getFullName 比對：擋 module imports 的退回查找（module Base 可能 imports 別的 module）
local function hasItem(full)
    local item = sm:getItem(full)
    return item ~= nil and item:getFullName() == full
end

local function missing(part, template)
    if not hasItem(part.item) then return "item " .. part.item end
    for _, full in ipairs(template.need) do
        if not hasItem(full) then return "material " .. full end
    end
    if part.meta and not sm:getCraftRecipe("Base." .. part.meta) then return "meta recipe " .. part.meta end
    return nil
end

local function body(name, part, template)
    local learn = part.meta and ("NeedToBeLearn = True, MetaRecipe = " .. part.meta .. ",") or ""
    return "craftRecipe " .. name .. " {\n" .. template.body .. "\n" .. learn
        .. "\noutputs { item 1 " .. part.item .. ", }\n}"
end

-- Java 方法丟的例外不會中斷 Lua（MethodCaller.java:34-49）：用結果判定；pcall 只接 Lua 端的錯誤（API 改名之類）
local function fill(recipe, name, part, template)
    recipe:getModTags():clear()
    recipe:Load(name, body(name, part, template))
    recipe:OnScriptsLoaded(nil)
    return recipe:getOutputCount() == 1 and recipe:getInputs():size() == template.inputs
end

-- 沒填成：回到空殼的樣子（只有 RightClickOnly、沒有 inputs／outputs）。殘留的 output 進世界時仍會被解析，
-- 產物會被標成配方產物，可研究時還會被登記成能研究這條（OutputMapper.java:84-95）；inputs 清掉只是保險
-- （getInputs／getOutputs 回傳的就是 Load 寫入的清單，CraftRecipe.java:246-252）
local function hide(recipe)
    local tags = recipe:getModTags()
    tags:clear()
    tags:add(HIDE)
    recipe:getInputs():clear()
    recipe:getOutputs():clear()
end

local loaded = 0
for _, part in ipairs(DATA.parts) do
    if active(part.mod) then
        local name = "MSPMake" .. part.item:match("^[^.]+%.(.+)$")
        local recipe = sm:getCraftRecipe("Base." .. name)
        local template = DATA.templates[part.template]
        local why
        if not recipe then
            why = "shell missing"
        elseif recipe:getOutputCount() == 0 then -- 已填過（debug 單檔重載）就不動
            why = missing(part, template)
            if not why then
                local ok, filled = pcall(fill, recipe, name, part, template)
                if ok and filled then loaded = loaded + 1
                else
                    pcall(hide, recipe)
                    why = ok and "load did not take" or ("load failed " .. tostring(filled))
                end
            end
        end
        if why then print(PREFIX .. " skip " .. name .. ": " .. why) end
    end
end

if loaded > 0 then
    CraftRecipeManager.Init()
    print(PREFIX .. " installed " .. loaded .. " part recipes")
end
