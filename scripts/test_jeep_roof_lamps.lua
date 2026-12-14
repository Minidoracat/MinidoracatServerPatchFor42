-- lua scripts/test_jeep_roof_lamps.lua [--mutants]。原版命令、初始化、每分鐘更新和 tsarslib 建燈都用未修改的訂閱檔。
local U = dofile('scripts/lib_upstream_version.lua')
local ws = os.getenv('PZ_WORKSHOP_DIR') or 'D:/SteamLibrary/steamapps/workshop/content/108600'
local tsar = ws .. '/3402491515/mods/tsarslib/'
local media = tsar .. U.pick(tsar) .. '/media/'
local jeep = ws .. '/3407042038/mods/ATA_Jeep/common/media/scripts/vehicles/'
local vanilla = 'D:/SteamLibrary/steamapps/common/ProjectZomboid/media/lua/server/Vehicles/'
local patch = U.readFile('MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42/42/media/lua/server/Patches/tsarslib/MSP_JeepRoofLamps.lua')
local cars = { 'Base.ATAJeepArcher', 'Base.ATAJeepRubicon', 'Base.ATAJeepClassic' }
local names = { 'ATARoofLampFront', 'ATARoofLampLeft', 'ATARoofLampRight', 'ATARoofLampRear' }
local template = U.readFile(media .. 'scripts/ata/templates/template_ata_roof_lights.txt')
for _, id in ipairs(names) do assert(template:find('part%s+' .. id .. '%s*{'), id) end
for _, callback in ipairs({'ATATuning.Create.ATALight', 'Vehicles.Init.Headlight', 'Vehicles.Update.Headlight'}) do
    assert(template:find(callback, 1, true), callback)
end
local vehicles = U.readFile(jeep .. 'vehicle_ata_jeep.txt')
for _, car in ipairs(cars) do
    assert(vehicles:find('vehicle%s+' .. car:sub(6) .. '%s*{%s*template!%s*=%s*ATAJeep,'), car)
end
assert(U.readFile(jeep .. 'template/template_atajeep2.txt'):find('template!%s*=%s*ATA_Jeep_Template_Other,'))
assert(U.readFile(jeep .. 'template/template_atajeep2_other.txt'):find('template%s*=%s*ATARoofLights,'))

local function noop() end
local function world(source, role, first, missing)
    local mods = {}
    for _, id in ipairs({'tsarslib','ATA_Jeep'}) do
        if id ~= missing then mods[(first and '\\' or '') .. id] = true end
    end
    local env = setmetatable({
        Events = {}, VehicleUtils = {}, LuaEventManager = { AddEvent = noop },
        isServer = function() return role == 'server' end, isClient = function() return role == 'client' end,
        ZombRand = function() return 0 end, isBaseVehicle = function() return false end,
        DebugType = { VehicleClientCommand = { debugln = noop } }, unpack = table.unpack,
        getActivatedMods = function() return { contains = function(_, key) return mods[key] end } end,
        getScriptManager = function() return { getVehicle = function() return missing ~= 'cars' end } end,
        logged = 0, installed = 0, charges = {},
    }, {__index = _G})
    env.print = function() env.logged = env.logged + 1 end
    for _, name in ipairs({'OnInitGlobalModData', 'OnSpawnVehicleEnd', 'OnTick', 'OnClientCommand', 'OnUseVehicle', 'OnVehicleHorn'}) do
        local handlers = {}
        env.Events[name] = { Add = function(fn)
            handlers[#handlers+1] = fn
            env.installed = env.installed + 1
        end }
        env[name] = function(...) for _, fn in ipairs(handlers) do fn(...) end end
    end
    local function install()
        if source then assert(load(source, 'Jeep', 't', env))() end
    end
    if first then install() end
    for _, path in ipairs({media .. 'lua/server/ATA/ATATuning.lua', vanilla .. 'Vehicles.lua', vanilla .. 'VehicleCommands.lua'}) do
        assert(loadfile(path, 't', env))()
    end
    env.ATATuning.ModelByItemName = noop
    env.VehicleUtils.chargeBattery = function(_, d) env.charges[#env.charges+1] = d end
    if not first then install() end
    env.OnInitGlobalModData()
    return env
end

local function spawn(e, script)
    local v = { on = false, battery = 1, awake = true, signals = 0, parts = {}, transmitPartItem = noop }
    function v:getScriptName() return script end
    function v:getPartById(id) return self.parts[id] end
    function v:getHeadlightsOn() return self.on end
    function v:setHeadlightsOn(on) self.on = on end
    function v:getBatteryCharge() return self.battery end
    function v:isEngineRunning() return false end
    function v:needPartsUpdate() return self.awake end
    function v:isAlarmActive() return self.alarm end
    function v:getDriver() return self.driver end
    function v:isRemovedFromWorld() return self.removed end
    v.driver = {getVehicle = function() return v end}
    for _, id in ipairs(names) do
        local p = { getTable = noop }
        function p:getId() return id end
        function p:getLight() return self.light end
        function p:getInventoryItem() return self.item end
        function p:setInventoryItem(item) self.item = item end
        function p:createSpotLight(x,y,d,i,dot,focusing)
            assert(type(x)=='number' and type(y)=='number' and type(d)=='number' and type(i)=='number'
                and type(dot)=='number' and math.tointeger(focusing), '光源參數不符 Java 簽章')
            self.light = self.light or { active = false }
            local l = self.light
            l.x, l.y, l.d, l.i, l.dot = x,y,d,i,dot
        end
        function p:setLightActive(active)
            if self.light and self.light.active ~= active then
                self.light.active = active; v.signals = v.signals + 1
            end
        end
        v.parts[id] = p
        e.ATATuning.Create.ATALight(v,p)
        p.item = {}
        e.Vehicles.Init.Headlight(v,p)
    end
    v.parts.HeadlightLeft = { light = {d=36}, getLight=function(p) return p.light end }
    v.parts.ATA2RoofLampRight = v.parts.HeadlightLeft
    e.OnSpawnVehicleEnd(v)
    return v
end
local function tick(e) for _ = 1, 3 do e.OnTick() end end
local function active(v)
    local result = ''
    for _, id in ipairs(names) do
        local l = v.parts[id].light
        result = result .. (l and l.active and '1' or '0')
    end
    return result
end
local function switch(e, v, on, player)
    e.OnClientCommand('vehicle','setHeadlightsOn',player or v.driver,{on=on})
end
local function minute(e,v)
    for _, id in ipairs(names) do e.Vehicles.Update.Headlight(v,v.parts[id],1.25) end
end
local function suite(source)
    for _, role in ipairs({'client','server','solo'}) do
        local base = world(nil,role)
        for _, missing in ipairs({'tsarslib','ATA_Jeep','cars',false}) do
            if missing or role=='solo' then
                local e = world(source,role,true,missing)
                assert(e.installed==base.installed and e.logged==base.logged,'缺席或單機非零行為')
            end
        end
    end
    for _, first in ipairs({true,false}) do
        local old, new, client = world(nil,'server'), world(source,'server',first), world(source,'client',first)
        for _, script in ipairs(cars) do
            local a, b, c = spawn(old,script), spawn(new,script), spawn(client,script)
            for i,id in ipairs(names) do
                local orig, server, light = a.parts[id].light, b.parts[id].light, c.parts[id].light
                assert(orig.d==(i==1 and 8 or 0.1) and server.d==orig.d and server.dot==orig.dot,'伺服器不可改寫幾何')
                assert(light.d>1 and light.i>0.1 and light.dot<0.96 and c.parts[id].item,'缺光或重跑建燈')
            end
            local left, right = c.parts[names[2]].light, c.parts[names[3]].light
            assert(left.x>0 and right.x==-left.x and left.d==right.d and c.parts[names[4]].light.y<0,'左右後方向')
            right.active=true; c.parts[names[1]].light=nil; c.parts[names[2]]=nil
            client.OnSpawnVehicleEnd(c); tick(client)
            assert(not c.parts[names[1]].light and c.parts[names[3]].light==right and right.active,'不補燈、不改開關')
            assert(c.parts.HeadlightLeft.light.d==36,'原廠和二代不改')
            switch(old,a,true); switch(new,b,true)
            assert(active(a)=='0000' and active(b)=='1111' and b.signals==4,'同一命令即亮')
            tick(new); assert(b.signals==4 and #new.charges==#old.charges,'無額外耗電或同步')
            for mask=0,15 do
                local expected=''
                for i,id in ipairs(names) do
                    local item = (mask & (1 << (i-1))) ~= 0 and {} or nil
                    a.parts[id].item,b.parts[id].item=item,item
                    expected=expected..(item and '1' or '0')
                end
                tick(new); assert(active(b)==expected,'裝拆')
                minute(old,a); minute(new,b)
                assert(active(a)==expected and active(b)==expected and #old.charges==#new.charges,'每分鐘耗電次數')
            end
            assert(#old.charges>0)
            for i,d in ipairs(old.charges) do assert(new.charges[i]==d,'耗電量') end
            b.battery=0; tick(new); assert(active(b)=='0000','沒電')
            b.battery=1; switch(new,b,true,{getVehicle=function() return b end})
            assert(active(b)=='0000','乘客不觸發即時同步')
            b.awake=false; switch(new,b,true); tick(new)
            assert(active(b)=='0000','休眠不催扣電')
            b.alarm=true; tick(new); assert(active(b)=='1111','警報亮')
            b.on=false; tick(new); assert(active(b)=='0000','警報滅')
            b.alarm=false; b.on=true; b.awake=true; tick(new); assert(active(b)=='1111','冷車喚醒')
            local other = spawn(new, cars[2])
            b.removed=true; other.on=true; tick(new)
            assert(active(other)=='1111','卸載第一台時仍同步第二台')
            b.removed=false; b.on=false; tick(new)
            assert(active(b)=='1111','離區後不再碰舊車')
            new.OnSpawnVehicleEnd(b); tick(new); assert(active(b)=='0000','再入')
            function b:getScriptName() return 'Base.Other' end
            new.OnSpawnVehicleEnd(b); b.on=true; tick(new)
            assert(active(b)=='0000','換成非目標車種不再同步')
        end
        local v = spawn(new,'Base.ATAJeepArcherOther')
        switch(new,v,true); tick(new)
        assert(active(v)=='0000' and spawn(client,'Base.ATAJeepArcherOther').parts[names[2]].light.d==0.1,'非目標車')
    end
end
suite(patch)
print('PASS 原版／補丁、兩種載入順序、三車四燈全部組合、耗電與卸載')
if arg[1]=='--mutants' then
    local edits={
        {'not enabled("tsarslib")','false'}, {'not enabled("ATA_Jeep")','false'},
        {'if isClient() then','if isServer() then'}, {'part and part:getLight()', 'part'},
        {'if not jeeps[vehicle:getScriptName()] then return end',''}, {'-1.45','1.45'},
        {'and vehicle:getBatteryCharge() > 0',''}, {'on and part:getInventoryItem() ~= nil','on'},
        {'or vehicle:isAlarmActive()',''}, {'if not active or awake then','if true then'},
        {'if lamps and vehicle:getDriver() == player then','if false then'}, {'tracked[removed[i]] = nil',''},
        {'and vehicle:getDriver() == player',''}, {'b[5], 0','b[5]'},
        {'if tracked[vehicle] then tracked[vehicle] = nil end',''},
    }
    for _,edit in ipairs(edits) do
        local a,b = patch:find(edit[1],1,true)
        assert(a,edit[1])
        local mutant = patch:sub(1,a-1)..edit[2]..patch:sub(b+1)
        assert(load(mutant)); assert(not pcall(suite,mutant),'SURVIVED '..edit[1])
    end
    print('PASS mutants '..#edits..'/'..#edits)
end
