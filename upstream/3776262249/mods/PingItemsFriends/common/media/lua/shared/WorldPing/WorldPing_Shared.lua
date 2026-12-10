--[[
    World Ping System
    Shared constants, packet validation helpers, item/container inspection, and
    server-authoritative context classification.

    Build 42.20 context priority:
        Zombie danger -> Player -> Vehicle -> Loot -> Location

    Players have their own non-danger ping type. This prevents co-op partners
    from being labelled as enemies while still keeping zombies unmistakably red.
]]

WorldPing = WorldPing or {}

if WorldPing._sharedLoaded then
    return
end

WorldPing._sharedLoaded = true

WorldPing.MOD_ID = "WorldPingSystem"
WorldPing.NET_MODULE = "WorldPingSystem"
WorldPing.COMMAND_REQUEST = "RequestPing"
WorldPing.COMMAND_RECEIVE = "ReceivePing"
WorldPing.PROTOCOL_VERSION = 7

WorldPing.REQUEST_WORLD = "WORLD"
WorldPing.REQUEST_ITEM = "ITEM"
WorldPing.ITEM_SOURCE_WORLD = "WORLD"
WorldPing.ITEM_SOURCE_PLAYER = "PLAYER"

WorldPing.MIDDLE_MOUSE_BUTTON = 2
WorldPing.MAX_TARGET_DISTANCE = 250
WorldPing.MIN_WORLD_COORDINATE = -10000000
WorldPing.MAX_WORLD_COORDINATE = 10000000
WorldPing.MIN_Z = -32
WorldPing.MAX_Z = 31
WorldPing.MAX_DETAIL_LENGTH = 180
WorldPing.MAX_ITEM_TYPE_LENGTH = 160
WorldPing.MAX_STACK_COUNT = 999
WorldPing.MAX_ITEMS_SCANNED = 512
WorldPing.MAX_CONTAINER_DEPTH = 5

-- Vanilla map/UI sound. It is played locally and does not create an
-- AI-attracting WorldSoundManager event.
WorldPing.SOUND_NAME = "MapAddNote"

WorldPing.TYPE_DANGER = "DANGER"
WorldPing.TYPE_PLAYER = "PLAYER"
WorldPing.TYPE_VEHICLE = "VEHICLE"
WorldPing.TYPE_LOOT = "LOOT"
WorldPing.TYPE_LOCATION = "LOCATION"
WorldPing.TYPE_BAIT = "BAIT"

-- Manual ping-wheel choices. These are deliberately separate from automatic
-- context detection: tapping the bind keeps the original contextual behavior,
-- while holding it lets the sender explicitly communicate intent.
WorldPing.TYPE_RETREAT = "RETREAT"
WorldPing.TYPE_ON_MY_WAY = "ON_MY_WAY"
WorldPing.TYPE_ASSIST_ME = "ASSIST_ME"
WorldPing.TYPE_ENEMY_MISSING = "ENEMY_MISSING"

WorldPing.WHEEL_DIRECTION_TO_TYPE = {
    up = WorldPing.TYPE_RETREAT,
    right = WorldPing.TYPE_ON_MY_WAY,
    down = WorldPing.TYPE_ASSIST_ME,
    left = WorldPing.TYPE_ENEMY_MISSING,
}

WorldPing.MANUAL_PING_TYPES = {
    [WorldPing.TYPE_RETREAT] = true,
    [WorldPing.TYPE_ON_MY_WAY] = true,
    [WorldPing.TYPE_ASSIST_ME] = true,
    [WorldPing.TYPE_ENEMY_MISSING] = true,
}


-- Optional wheel modules register one client/server-visible theme here. The
-- core always understands the four manual ping intents, but it opens a wheel
-- and accepts manual requests only when exactly one theme module is active.
WorldPing.WheelThemes = {}
WorldPing.WheelThemeOrder = {}
WorldPing.ActiveWheelThemeId = nil
WorldPing.WheelThemeConflict = false

local function copyStringMap(source)
    local result = {}

    if type(source) ~= "table" then
        return result
    end

    for key, value in pairs(source) do
        if type(key) == "string" and type(value) == "string" and value ~= "" then
            result[key] = value
        end
    end

    return result
end

local function recomputeWheelThemeState()
    local count = 0
    local onlyThemeId = nil

    for _, themeId in ipairs(WorldPing.WheelThemeOrder) do
        if WorldPing.WheelThemes[themeId] ~= nil then
            count = count + 1
            onlyThemeId = themeId
        end
    end

    if count == 1 then
        WorldPing.ActiveWheelThemeId = onlyThemeId
        WorldPing.WheelThemeConflict = false
    elseif count > 1 then
        WorldPing.ActiveWheelThemeId = nil
        WorldPing.WheelThemeConflict = true
    else
        WorldPing.ActiveWheelThemeId = nil
        WorldPing.WheelThemeConflict = false
    end

    -- Theme files normally register before the UI is first rendered. Clearing
    -- these caches also keeps reload/testing behavior deterministic.
    if WorldPing.UI ~= nil then
        WorldPing.UI.textures = {}
        WorldPing.UI.wheelTextures = {}
    end
end

function WorldPing.registerWheelTheme(themeId, theme)
    themeId = tostring(themeId or "")

    if themeId == "" or type(theme) ~= "table" then
        return false
    end

    local isNew = WorldPing.WheelThemes[themeId] == nil
    WorldPing.WheelThemes[themeId] = {
        id = themeId,
        moduleId = tostring(theme.moduleId or themeId),
        displayName = tostring(theme.displayName or themeId),
        icons = copyStringMap(theme.icons),
        sounds = copyStringMap(theme.sounds),
        wheelTextures = copyStringMap(theme.wheelTextures),
    }

    if isNew then
        table.insert(WorldPing.WheelThemeOrder, themeId)
    end

    recomputeWheelThemeState()

    if WorldPing.WheelThemeConflict then
        print("[WorldPingSystem] WARNING: More than one ping wheel module is enabled. Disable either Default Wheel or LoL Wheel. The hold wheel is disabled until only one remains active.")
    else
        print("[WorldPingSystem] Registered ping wheel theme: " .. WorldPing.WheelThemes[themeId].displayName)
    end

    return true
end

function WorldPing.getActiveWheelThemeId()
    return WorldPing.ActiveWheelThemeId
end

function WorldPing.getActiveWheelTheme()
    local themeId = WorldPing.ActiveWheelThemeId

    if themeId == nil then
        return nil
    end

    return WorldPing.WheelThemes[themeId]
end

function WorldPing.hasWheelThemeConflict()
    return WorldPing.WheelThemeConflict == true
end

function WorldPing.isPingWheelAvailable()
    return WorldPing.getActiveWheelTheme() ~= nil
end

WorldPing.TYPE_DATA = {
    [WorldPing.TYPE_DANGER] = {
        labelKey = "UI_WorldPing_TypeDanger",
        fallbackLabel = "Danger",
        icon = "media/ui/WorldPing/ping_danger.png",
        fallbackGlyph = "!",
        r = 1.00,
        g = 0.22,
        b = 0.18,
    },
    [WorldPing.TYPE_PLAYER] = {
        labelKey = "UI_WorldPing_TypePlayer",
        fallbackLabel = "Player",
        icon = "media/ui/WorldPing/ping_player.png",
        fallbackGlyph = "P",
        r = 0.72,
        g = 0.48,
        b = 1.00,
    },
    [WorldPing.TYPE_VEHICLE] = {
        labelKey = "UI_WorldPing_TypeVehicle",
        fallbackLabel = "Vehicle",
        icon = "media/ui/WorldPing/ping_vehicle.png",
        fallbackGlyph = "V",
        r = 0.25,
        g = 0.78,
        b = 1.00,
    },
    [WorldPing.TYPE_LOOT] = {
        labelKey = "UI_WorldPing_TypeLoot",
        fallbackLabel = "Loot",
        icon = "media/ui/WorldPing/ping_loot.png",
        fallbackGlyph = "$",
        r = 1.00,
        g = 0.76,
        b = 0.16,
    },
    [WorldPing.TYPE_LOCATION] = {
        labelKey = "UI_WorldPing_TypeLocation",
        fallbackLabel = "Move Here",
        icon = "media/ui/WorldPing/ping_location.png",
        fallbackGlyph = "+",
        r = 0.28,
        g = 1.00,
        b = 0.42,
    },
    -- Undocumented F9 ping. It intentionally lives in the core type table,
    -- outside MANUAL_PING_TYPES, so no wheel theme can expose or replace it.
    [WorldPing.TYPE_BAIT] = {
        labelKey = "UI_WorldPing_TypeBait",
        fallbackLabel = "Bait",
        icon = "media/ui/WorldPing/ping_bait.png",
        sound = "WorldPingBait",
        fallbackGlyph = "B",
        r = 1.00,
        g = 0.72,
        b = 0.05,
    },
    [WorldPing.TYPE_RETREAT] = {
        labelKey = "UI_WorldPing_TypeRetreat",
        fallbackLabel = "Retreat",
        fallbackGlyph = "!",
        wheelDirection = "up",
        r = 1.00,
        g = 0.20,
        b = 0.30,
    },
    [WorldPing.TYPE_ON_MY_WAY] = {
        labelKey = "UI_WorldPing_TypeOnMyWay",
        fallbackLabel = "On My Way",
        fallbackGlyph = ">",
        wheelDirection = "right",
        r = 0.18,
        g = 0.58,
        b = 1.00,
    },
    [WorldPing.TYPE_ASSIST_ME] = {
        labelKey = "UI_WorldPing_TypeAssistMe",
        fallbackLabel = "Assist Me",
        fallbackGlyph = "+",
        wheelDirection = "down",
        r = 0.10,
        g = 0.90,
        b = 0.52,
    },
    [WorldPing.TYPE_ENEMY_MISSING] = {
        labelKey = "UI_WorldPing_TypeEnemyMissing",
        fallbackLabel = "Enemy Missing",
        fallbackGlyph = "?",
        wheelDirection = "left",
        r = 1.00,
        g = 0.78,
        b = 0.12,
    },
}

function WorldPing.clamp(value, minimum, maximum)
    if value < minimum then
        return minimum
    end

    if value > maximum then
        return maximum
    end

    return value
end

function WorldPing.toFiniteNumber(value, fallback)
    local number = tonumber(value)

    if number == nil then
        return fallback
    end

    if number ~= number or number == math.huge or number == -math.huge then
        return fallback
    end

    return number
end

function WorldPing.floorInteger(value, fallback)
    local number = WorldPing.toFiniteNumber(value, nil)

    if number == nil then
        return fallback
    end

    return math.floor(number)
end

function WorldPing.anchorForTile(value, tileCoordinate)
    local tile = WorldPing.floorInteger(tileCoordinate, nil)
    local anchor = WorldPing.toFiniteNumber(value, nil)

    if tile == nil or anchor == nil or math.floor(anchor) ~= tile then
        if tile == nil then
            return nil
        end

        return tile + 0.5
    end

    return WorldPing.clamp(anchor, tile + 0.001, tile + 0.999)
end

function WorldPing.distanceSquared(x1, y1, x2, y2)
    local dx = x1 - x2
    local dy = y1 - y2
    return (dx * dx) + (dy * dy)
end

function WorldPing.nowMs()
    if getTimestampMs then
        local ok, value = pcall(getTimestampMs)
        if ok and tonumber(value) then
            return tonumber(value)
        end
    end

    if getTimeInMillis then
        local ok, value = pcall(getTimeInMillis)
        if ok and tonumber(value) then
            return tonumber(value)
        end
    end

    return os.time() * 1000
end

function WorldPing.listSize(list)
    if list == nil then
        return 0
    end

    if type(list) == "table" then
        return #list
    end

    local method = nil
    local gotMethod = pcall(function()
        method = list.size
    end)

    if not gotMethod or method == nil then
        return 0
    end

    local ok, size = pcall(method, list)
    if ok and tonumber(size) then
        return tonumber(size)
    end

    return 0
end

function WorldPing.listGet(list, zeroBasedIndex)
    if list == nil then
        return nil
    end

    if type(list) == "table" then
        return list[zeroBasedIndex + 1]
    end

    local method = nil
    local gotMethod = pcall(function()
        method = list.get
    end)

    if not gotMethod or method == nil then
        return nil
    end

    local ok, value = pcall(method, list, zeroBasedIndex)
    if ok then
        return value
    end

    return nil
end

function WorldPing.forEachList(list, callback)
    local size = WorldPing.listSize(list)

    for index = 0, size - 1 do
        local value = WorldPing.listGet(list, index)

        if callback(value, index) == false then
            return false
        end
    end

    return true
end

local function findMethod(object, methodName)
    if object == nil or methodName == nil then
        return nil
    end

    local method = nil
    local ok = pcall(function()
        method = object[methodName]
    end)

    if not ok or method == nil then
        return nil
    end

    return method
end

function WorldPing.callNoArg(object, methodName)
    local method = findMethod(object, methodName)
    if method == nil then
        return nil, false
    end

    local ok, value = pcall(method, object)
    if not ok then
        return nil, false
    end

    return value, true
end

function WorldPing.callOneArg(object, methodName, argument)
    local method = findMethod(object, methodName)
    if method == nil then
        return nil, false
    end

    local ok, value = pcall(method, object, argument)
    if not ok then
        return nil, false
    end

    return value, true
end

function WorldPing.isInstanceOf(object, className)
    if object == nil then
        return false
    end

    if instanceof then
        local ok, result = pcall(function()
            return instanceof(object, className)
        end)

        if ok then
            return result == true
        end
    end

    local ok, simpleName = pcall(function()
        return tostring(object:getClass():getSimpleName())
    end)

    return ok and simpleName == className
end

function WorldPing.isValidPingType(pingType)
    return WorldPing.TYPE_DATA[pingType] ~= nil
end

function WorldPing.isManualPingType(pingType)
    return WorldPing.MANUAL_PING_TYPES[pingType] == true
end

function WorldPing.getTypeData(pingType)
    return WorldPing.TYPE_DATA[pingType] or WorldPing.TYPE_DATA[WorldPing.TYPE_LOCATION]
end


function WorldPing.getTypeIconPath(pingType)
    local data = WorldPing.getTypeData(pingType)

    if WorldPing.MANUAL_PING_TYPES[pingType] == true then
        local theme = WorldPing.getActiveWheelTheme()
        return theme ~= nil and theme.icons[pingType] or nil
    end

    return data.icon
end

function WorldPing.getTypeSoundName(pingType)
    if WorldPing.MANUAL_PING_TYPES[pingType] == true then
        local theme = WorldPing.getActiveWheelTheme()
        return theme ~= nil and theme.sounds[pingType] or nil
    end

    local data = WorldPing.TYPE_DATA[pingType]
    return data ~= nil and data.sound or nil
end

function WorldPing.getWheelTexturePath(textureName)
    local theme = WorldPing.getActiveWheelTheme()

    if theme == nil then
        return nil
    end

    return theme.wheelTextures[tostring(textureName or "")]
end

function WorldPing.getTypeLabel(pingType)
    local data = WorldPing.getTypeData(pingType)

    if getText then
        local ok, translated = pcall(function()
            return getText(data.labelKey)
        end)

        if ok and translated and translated ~= "" and translated ~= data.labelKey then
            return translated
        end
    end

    return data.fallbackLabel
end

function WorldPing.sanitizeDisplayText(value, fallback, maximumLength)
    local text = tostring(value or "")
    text = string.gsub(text, "[\r\n\t]", " ")
    text = string.gsub(text, "[%c]", "")
    -- Chat and rich-text panels interpret angle brackets as formatting tags.
    text = string.gsub(text, "[<>]", "")
    text = string.gsub(text, "%s+", " ")
    text = string.gsub(text, "^%s+", "")
    text = string.gsub(text, "%s+$", "")

    local limit = tonumber(maximumLength) or 64
    if #text > limit then
        text = string.sub(text, 1, limit)
    end

    if text == "" then
        return fallback or ""
    end

    return text
end

function WorldPing.truncateDisplayText(value, maximumLength)
    local limit = math.max(4, WorldPing.floorInteger(maximumLength, 64))
    local text = WorldPing.sanitizeDisplayText(value, "", limit + 16)

    if #text <= limit then
        return text
    end

    return string.sub(text, 1, limit - 3) .. "..."
end

function WorldPing.getPlayerUsername(player)
    if player == nil then
        return "Player"
    end

    local username, ok = WorldPing.callNoArg(player, "getUsername")
    if ok and username and tostring(username) ~= "" then
        return WorldPing.sanitizeDisplayText(username, "Player", 64)
    end

    return "Player"
end

function WorldPing.getPlayerDisplayName(player)
    if player == nil then
        return "Player"
    end

    local displayName, ok = WorldPing.callNoArg(player, "getDisplayName")
    if ok and displayName and tostring(displayName) ~= "" then
        return WorldPing.sanitizeDisplayText(displayName, "Player", 64)
    end

    return WorldPing.getPlayerUsername(player)
end

function WorldPing.makeNotificationText(senderName, pingType, detail)
    local safeSender = WorldPing.sanitizeDisplayText(senderName, "Player", 64)
    local typeLabel = WorldPing.getTypeLabel(pingType)
    local safeDetail = WorldPing.sanitizeDisplayText(detail, "", WorldPing.MAX_DETAIL_LENGTH)

    if pingType == WorldPing.TYPE_LOOT and safeDetail ~= "" then
        if getText then
            local ok, translated = pcall(function()
                return getText(
                    "UI_WorldPing_NotificationLoot",
                    safeSender,
                    safeDetail
                )
            end)

            if ok and translated and translated ~= ""
                and translated ~= "UI_WorldPing_NotificationLoot" then
                return translated
            end
        end

        return "[" .. safeSender .. "] pinged: " .. safeDetail .. "."
    end

    if safeDetail ~= "" then
        if getText then
            local ok, translated = pcall(function()
                return getText(
                    "UI_WorldPing_NotificationDetail",
                    safeSender,
                    typeLabel,
                    safeDetail
                )
            end)

            if ok and translated and translated ~= ""
                and translated ~= "UI_WorldPing_NotificationDetail" then
                return translated
            end
        end

        return "[" .. safeSender .. "] pinged " .. typeLabel .. ": " .. safeDetail .. "."
    end

    if getText then
        local ok, translated = pcall(function()
            return getText("UI_WorldPing_Notification", safeSender, typeLabel)
        end)

        if ok and translated and translated ~= "" and translated ~= "UI_WorldPing_Notification" then
            return translated
        end
    end

    return "[" .. safeSender .. "] pinged " .. typeLabel .. "!"
end

function WorldPing.makeMarkerLabel(senderName, pingType, detail)
    local label = WorldPing.sanitizeDisplayText(senderName, "Player", 64)
        .. " - " .. WorldPing.getTypeLabel(pingType)
    local safeDetail = WorldPing.sanitizeDisplayText(detail, "", WorldPing.MAX_DETAIL_LENGTH)

    if safeDetail ~= "" then
        label = label .. ": " .. safeDetail
    end

    return WorldPing.truncateDisplayText(label, 92)
end

function WorldPing.makeChatText(senderName, pingType, detail)
    return WorldPing.makeNotificationText(senderName, pingType, detail)
end

function WorldPing.getItemId(item)
    local itemId, ok = WorldPing.callNoArg(item, "getID")
    itemId = ok and WorldPing.floorInteger(itemId, nil) or nil

    -- Zero/negative IDs can occur on transient or unsynchronized objects. They
    -- are not safe network identities, so packet matching falls back to the
    -- server-verified full type in that case.
    if itemId ~= nil and itemId > 0 then
        return itemId
    end

    return nil
end

function WorldPing.getItemFullType(item)
    local fullType, ok = WorldPing.callNoArg(item, "getFullType")
    if ok and fullType then
        return WorldPing.sanitizeDisplayText(fullType, "", WorldPing.MAX_ITEM_TYPE_LENGTH)
    end

    return ""
end

function WorldPing.getItemDisplayName(item)
    -- getName() preserves custom/renamed item labels when available.
    local displayName, ok = WorldPing.callNoArg(item, "getName")
    if ok and displayName and tostring(displayName) ~= "" then
        return WorldPing.sanitizeDisplayText(displayName, "Item", 96)
    end

    displayName, ok = WorldPing.callNoArg(item, "getDisplayName")
    if ok and displayName and tostring(displayName) ~= "" then
        return WorldPing.sanitizeDisplayText(displayName, "Item", 96)
    end

    local fullType = WorldPing.getItemFullType(item)
    if fullType ~= "" then
        local shortType = string.match(fullType, "[^%.]+$") or fullType
        return WorldPing.sanitizeDisplayText(shortType, "Item", 96)
    end

    return "Item"
end

function WorldPing.getItemContainer(item)
    local container, ok = WorldPing.callNoArg(item, "getContainer")
    if ok then
        return container
    end

    return nil
end

function WorldPing.getObjectSquare(object)
    local square, ok = WorldPing.callNoArg(object, "getSquare")
    if ok then
        return square
    end

    return nil
end

function WorldPing.getContainerSourceSquare(container, visited)
    if container == nil then
        return nil
    end

    visited = visited or {}
    if visited[container] then
        return nil
    end
    visited[container] = true

    local square, gotSquare = WorldPing.callNoArg(container, "getSourceGrid")
    if gotSquare and square ~= nil then
        return square
    end

    local parent, gotParent = WorldPing.callNoArg(container, "getParent")
    if gotParent and parent ~= nil then
        square = WorldPing.getObjectSquare(parent)
        if square ~= nil then
            return square
        end
    end

    local vehiclePart, gotVehiclePart = WorldPing.callNoArg(container, "getVehiclePart")
    if gotVehiclePart and vehiclePart ~= nil then
        local vehicle, gotVehicle = WorldPing.callNoArg(vehiclePart, "getVehicle")
        if gotVehicle and vehicle ~= nil then
            square = WorldPing.getObjectSquare(vehicle)
            if square ~= nil then
                return square
            end
        end
    end

    local containingItem, gotContainingItem = WorldPing.callNoArg(container, "getContainingItem")
    if gotContainingItem and containingItem ~= nil then
        local worldItem, gotWorldItem = WorldPing.callNoArg(containingItem, "getWorldItem")
        if gotWorldItem and worldItem ~= nil then
            square = WorldPing.getObjectSquare(worldItem)
            if square ~= nil then
                return square
            end
        end

        local outerContainer = WorldPing.getItemContainer(containingItem)
        if outerContainer ~= nil then
            square = WorldPing.getContainerSourceSquare(outerContainer, visited)
            if square ~= nil then
                return square
            end
        end
    end

    local character, gotCharacter = WorldPing.callNoArg(container, "getCharacter")
    if gotCharacter and character ~= nil then
        return WorldPing.getObjectSquare(character)
    end

    return nil
end

function WorldPing.getItemWorldSquare(item, container)
    if item ~= nil then
        local worldItem, gotWorldItem = WorldPing.callNoArg(item, "getWorldItem")
        if gotWorldItem and worldItem ~= nil then
            local square = WorldPing.getObjectSquare(worldItem)
            if square ~= nil then
                return square
            end
        end
    end

    return WorldPing.getContainerSourceSquare(container or WorldPing.getItemContainer(item))
end

function WorldPing.containerBelongsToCharacter(container, character, visited)
    if container == nil or character == nil then
        return false
    end

    visited = visited or {}
    if visited[container] then
        return false
    end
    visited[container] = true

    local belongs, gotBelongs = WorldPing.callOneArg(
        container,
        "isInCharacterInventory",
        character
    )
    if gotBelongs and belongs == true then
        return true
    end

    local containerCharacter, gotCharacter = WorldPing.callNoArg(container, "getCharacter")
    if gotCharacter and containerCharacter ~= nil then
        return containerCharacter == character
    end

    local containingItem, gotContainingItem = WorldPing.callNoArg(container, "getContainingItem")
    if gotContainingItem and containingItem ~= nil then
        local outerContainer = WorldPing.getItemContainer(containingItem)
        if outerContainer ~= nil then
            return WorldPing.containerBelongsToCharacter(
                outerContainer,
                character,
                visited
            )
        end
    end

    return false
end

local function addUniqueContainer(containers, seenContainers, container)
    if container == nil or seenContainers[container] then
        return
    end

    seenContainers[container] = true
    table.insert(containers, container)
end

local function collectObjectContainers(object, containers, seenContainers)
    if object == nil then
        return
    end

    local container, gotContainer = WorldPing.callNoArg(object, "getContainer")
    if gotContainer then
        addUniqueContainer(containers, seenContainers, container)
    end

    local itemContainer, gotItemContainer = WorldPing.callNoArg(object, "getItemContainer")
    if gotItemContainer then
        addUniqueContainer(containers, seenContainers, itemContainer)
    end

    local containerCount, gotCount = WorldPing.callNoArg(object, "getContainerCount")
    containerCount = tonumber(containerCount)

    if gotCount and containerCount and containerCount > 0 then
        for index = 0, math.floor(containerCount) - 1 do
            local indexedContainer, gotIndexedContainer =
                WorldPing.callOneArg(object, "getContainerByIndex", index)

            if gotIndexedContainer then
                addUniqueContainer(containers, seenContainers, indexedContainer)
            end
        end
    end

    if WorldPing.isInstanceOf(object, "BaseVehicle") then
        local partCount, gotPartCount = WorldPing.callNoArg(object, "getPartCount")
        partCount = tonumber(partCount)

        if gotPartCount and partCount and partCount > 0 then
            for index = 0, math.floor(partCount) - 1 do
                local part, gotPart = WorldPing.callOneArg(object, "getPartByIndex", index)
                if gotPart and part ~= nil then
                    local partContainer, gotPartContainer =
                        WorldPing.callNoArg(part, "getItemContainer")
                    if gotPartContainer then
                        addUniqueContainer(containers, seenContainers, partContainer)
                    end
                end
            end
        end
    end
end

function WorldPing.getSquareObjectLists(square)
    local lists = {}
    local methodNames = {
        "getMovingObjects",
        "getStaticMovingObjects",
        "getObjects",
        "getSpecialObjects",
        "getWorldObjects",
    }

    for _, methodName in ipairs(methodNames) do
        local list, ok = WorldPing.callNoArg(square, methodName)
        if ok and list ~= nil then
            table.insert(lists, list)
        end
    end

    return lists
end

function WorldPing.findFirstClass(lists, className)
    for _, list in ipairs(lists) do
        local found = nil

        WorldPing.forEachList(list, function(object)
            if WorldPing.isInstanceOf(object, className) then
                found = object
                return false
            end

            return true
        end)

        if found ~= nil then
            return found
        end
    end

    return nil
end

function WorldPing.getSquareContainers(square)
    local containers = {}
    local seenContainers = {}

    if square == nil then
        return containers
    end

    for _, list in ipairs(WorldPing.getSquareObjectLists(square)) do
        WorldPing.forEachList(list, function(object)
            collectObjectContainers(object, containers, seenContainers)
            return true
        end)
    end

    return containers
end

function WorldPing.getContainerDisplayName(container)
    if container == nil then
        return "Container"
    end

    local customName, gotCustomName = WorldPing.callNoArg(container, "getCustomName")
    if gotCustomName and customName ~= nil and tostring(customName) ~= "" then
        return WorldPing.sanitizeDisplayText(customName, "Container", WorldPing.MAX_DETAIL_LENGTH)
    end

    local containerType, gotType = WorldPing.callNoArg(container, "getType")
    containerType = gotType and tostring(containerType or "") or ""

    if containerType ~= "" and getTextOrNull then
        local translated = nil
        pcall(function()
            translated = getTextOrNull("IGUI_ContainerTitle_" .. containerType)
        end)
        if translated ~= nil and tostring(translated) ~= "" then
            return WorldPing.sanitizeDisplayText(translated, "Container", WorldPing.MAX_DETAIL_LENGTH)
        end
    end

    return WorldPing.sanitizeDisplayText(containerType, "Container", WorldPing.MAX_DETAIL_LENGTH)
end

local function itemIdentity(item)
    local itemId = WorldPing.getItemId(item)
    if itemId ~= nil then
        return "id:" .. tostring(itemId)
    end

    return tostring(item)
end

local function addUniqueItemEntry(output, seenItems, item, container, maximum)
    if item == nil or #output >= maximum then
        return false
    end

    local identity = itemIdentity(item)
    if not seenItems[identity] then
        seenItems[identity] = true
        table.insert(output, {
            item = item,
            container = container,
        })
    end

    return #output < maximum
end

local function collectContainerItems(
    container,
    output,
    seenItems,
    seenContainers,
    maximum,
    depth
)
    if container == nil or seenContainers[container] or #output >= maximum then
        return
    end

    seenContainers[container] = true

    local items, gotItems = WorldPing.callNoArg(container, "getItems")
    if not gotItems or items == nil then
        return
    end

    WorldPing.forEachList(items, function(item)
        if not addUniqueItemEntry(output, seenItems, item, container, maximum) then
            return false
        end

        if depth > 0 and WorldPing.isInstanceOf(item, "InventoryContainer") then
            local nestedContainer, gotNested = WorldPing.callNoArg(item, "getInventory")
            if gotNested and nestedContainer ~= nil then
                collectContainerItems(
                    nestedContainer,
                    output,
                    seenItems,
                    seenContainers,
                    maximum,
                    depth - 1
                )
            end
        end

        return #output < maximum
    end)
end

function WorldPing.collectSquareItems(square, recurseDepth, maximum)
    local output = {}
    local seenItems = {}
    local seenContainers = {}
    local maxItems = WorldPing.clamp(
        WorldPing.floorInteger(maximum, WorldPing.MAX_ITEMS_SCANNED),
        1,
        WorldPing.MAX_ITEMS_SCANNED
    )
    local depth = WorldPing.clamp(
        WorldPing.floorInteger(recurseDepth, 0),
        0,
        WorldPing.MAX_CONTAINER_DEPTH
    )

    if square == nil then
        return output
    end

    local worldObjects, gotWorldObjects = WorldPing.callNoArg(square, "getWorldObjects")
    if gotWorldObjects and worldObjects ~= nil then
        WorldPing.forEachList(worldObjects, function(worldObject)
            if WorldPing.isInstanceOf(worldObject, "IsoWorldInventoryObject") then
                local item, gotItem = WorldPing.callNoArg(worldObject, "getItem")
                if gotItem then
                    local container = WorldPing.getItemContainer(item)
                    return addUniqueItemEntry(output, seenItems, item, container, maxItems)
                end
            end

            return true
        end)
    end

    for _, container in ipairs(WorldPing.getSquareContainers(square)) do
        collectContainerItems(
            container,
            output,
            seenItems,
            seenContainers,
            maxItems,
            depth
        )

        if #output >= maxItems then
            break
        end
    end

    return output
end

function WorldPing.containerHasItems(container)
    if container == nil then
        return false
    end

    local items, gotItems = WorldPing.callNoArg(container, "getItems")
    return gotItems and WorldPing.listSize(items) > 0
end

function WorldPing.objectHasLoot(object)
    if object == nil then
        return false
    end

    if WorldPing.isInstanceOf(object, "IsoWorldInventoryObject") then
        local item, gotItem = WorldPing.callNoArg(object, "getItem")
        if gotItem and item ~= nil then
            return true
        end
    end

    local containers = {}
    local seenContainers = {}
    collectObjectContainers(object, containers, seenContainers)

    for _, container in ipairs(containers) do
        if WorldPing.containerHasItems(container) then
            return true
        end
    end

    return false
end

function WorldPing.summarizeItemEntries(entries, maximumNames)
    local maxNames = WorldPing.clamp(WorldPing.floorInteger(maximumNames, 3), 1, 6)
    local groups = {}
    local order = {}

    for _, entry in ipairs(entries or {}) do
        local item = entry.item
        if item ~= nil then
            local name = WorldPing.getItemDisplayName(item)
            local fullType = WorldPing.getItemFullType(item)
            local key = fullType .. "\031" .. name

            if groups[key] == nil then
                groups[key] = {
                    name = name,
                    count = 0,
                }
                table.insert(order, key)
            end

            groups[key].count = groups[key].count + 1
        end
    end

    if #order == 0 then
        return ""
    end

    local parts = {}
    local shown = math.min(#order, maxNames)

    for index = 1, shown do
        local group = groups[order[index]]
        local text = group.name

        if group.count > 1 then
            text = text .. " x" .. tostring(group.count)
        end

        table.insert(parts, text)
    end

    local hiddenGroups = #order - shown
    if hiddenGroups > 0 then
        local moreItemsText = nil

        if getText then
            pcall(function()
                moreItemsText = getText(
                    "UI_WorldPing_MoreItems",
                    tostring(hiddenGroups)
                )
            end)
        end

        if moreItemsText == nil or moreItemsText == ""
            or moreItemsText == "UI_WorldPing_MoreItems" then
            moreItemsText = "+" .. tostring(hiddenGroups) .. " more"
        end

        table.insert(parts, moreItemsText)
    end

    return WorldPing.sanitizeDisplayText(
        table.concat(parts, ", "),
        "Loot",
        WorldPing.MAX_DETAIL_LENGTH
    )
end

function WorldPing.formatItemDetail(item, count)
    local name = WorldPing.getItemDisplayName(item)
    local safeCount = WorldPing.clamp(
        WorldPing.floorInteger(count, 1),
        1,
        WorldPing.MAX_STACK_COUNT
    )

    if safeCount > 1 then
        return WorldPing.sanitizeDisplayText(
            name .. " x" .. tostring(safeCount),
            "Item",
            WorldPing.MAX_DETAIL_LENGTH
        )
    end

    return name
end

local function itemMatches(item, wantedId, wantedFullType)
    if item == nil then
        return false, false
    end

    local idMatched = false
    if wantedId ~= nil and wantedId > 0 then
        idMatched = WorldPing.getItemId(item) == wantedId
    end

    local typeMatched = false
    if wantedFullType ~= nil and wantedFullType ~= "" then
        typeMatched = WorldPing.getItemFullType(item) == wantedFullType
    end

    return idMatched, typeMatched
end

function WorldPing.findItemInContainer(container, wantedId, wantedFullType, maximumDepth)
    if container == nil then
        return nil, nil
    end

    local wantedType = WorldPing.sanitizeDisplayText(
        wantedFullType,
        "",
        WorldPing.MAX_ITEM_TYPE_LENGTH
    )
    local wantedItemId = WorldPing.floorInteger(wantedId, nil)
    local maxDepth = WorldPing.clamp(
        WorldPing.floorInteger(maximumDepth, WorldPing.MAX_CONTAINER_DEPTH),
        0,
        WorldPing.MAX_CONTAINER_DEPTH
    )
    local seenContainers = {}
    local exactItem = nil
    local exactContainer = nil
    local typeItem = nil
    local typeContainer = nil
    local scanned = 0

    local function scan(currentContainer, depth)
        if currentContainer == nil or seenContainers[currentContainer]
            or exactItem ~= nil or scanned >= WorldPing.MAX_ITEMS_SCANNED then
            return
        end

        seenContainers[currentContainer] = true
        local items, gotItems = WorldPing.callNoArg(currentContainer, "getItems")

        if not gotItems or items == nil then
            return
        end

        WorldPing.forEachList(items, function(item)
            scanned = scanned + 1
            local idMatched, typeMatched = itemMatches(item, wantedItemId, wantedType)

            if idMatched then
                exactItem = item
                exactContainer = currentContainer
                return false
            end

            if typeMatched and typeItem == nil then
                typeItem = item
                typeContainer = currentContainer
            end

            if depth > 0 and WorldPing.isInstanceOf(item, "InventoryContainer") then
                local nested, gotNested = WorldPing.callNoArg(item, "getInventory")
                if gotNested and nested ~= nil then
                    scan(nested, depth - 1)
                    if exactItem ~= nil then
                        return false
                    end
                end
            end

            return scanned < WorldPing.MAX_ITEMS_SCANNED
        end)
    end

    scan(container, maxDepth)
    return exactItem or typeItem, exactContainer or typeContainer
end

function WorldPing.findItemOnSquare(square, wantedId, wantedFullType)
    local wantedType = WorldPing.sanitizeDisplayText(
        wantedFullType,
        "",
        WorldPing.MAX_ITEM_TYPE_LENGTH
    )
    local wantedItemId = WorldPing.floorInteger(wantedId, nil)
    local typeEntry = nil
    local entries = WorldPing.collectSquareItems(
        square,
        WorldPing.MAX_CONTAINER_DEPTH,
        WorldPing.MAX_ITEMS_SCANNED
    )

    for _, entry in ipairs(entries) do
        local idMatched, typeMatched = itemMatches(entry.item, wantedItemId, wantedType)

        if idMatched then
            return entry.item, entry.container
        end

        if typeMatched and typeEntry == nil then
            typeEntry = entry
        end
    end

    if typeEntry ~= nil then
        return typeEntry.item, typeEntry.container
    end

    return nil, nil
end

function WorldPing.countMatchingItems(container, referenceItem)
    if container == nil or referenceItem == nil then
        return 1
    end

    local referenceType = WorldPing.getItemFullType(referenceItem)
    local referenceName = WorldPing.getItemDisplayName(referenceItem)
    local items, gotItems = WorldPing.callNoArg(container, "getItems")

    if not gotItems or items == nil then
        return 1
    end

    local count = 0

    WorldPing.forEachList(items, function(item)
        if WorldPing.getItemFullType(item) == referenceType
            and WorldPing.getItemDisplayName(item) == referenceName then
            count = count + 1
        end

        return count < WorldPing.MAX_STACK_COUNT
    end)

    return math.max(1, count)
end

function WorldPing.classifySquareDetailed(square)
    if square == nil then
        return WorldPing.TYPE_LOCATION, ""
    end

    local objectLists = WorldPing.getSquareObjectLists(square)

    -- Zombies are the only automatic danger target. Co-op players use the
    -- separate Player marker and are never falsely announced as enemies.
    local zombie, gotZombie = WorldPing.callNoArg(square, "getZombie")
    if gotZombie and zombie ~= nil then
        return WorldPing.TYPE_DANGER, ""
    end

    zombie = WorldPing.findFirstClass(objectLists, "IsoZombie")
    if zombie ~= nil then
        return WorldPing.TYPE_DANGER, ""
    end

    local player, gotPlayer = WorldPing.callNoArg(square, "getPlayer")
    if not gotPlayer or player == nil then
        player = WorldPing.findFirstClass(objectLists, "IsoPlayer")
    end

    if player ~= nil then
        return WorldPing.TYPE_PLAYER, WorldPing.getPlayerDisplayName(player)
    end

    local vehicle = WorldPing.findFirstClass(objectLists, "BaseVehicle")
    if vehicle ~= nil then
        return WorldPing.TYPE_VEHICLE, ""
    end

    local containers = WorldPing.getSquareContainers(square)
    if #containers > 0 then
        return WorldPing.TYPE_LOOT, WorldPing.getContainerDisplayName(containers[1])
    end

    local entries = WorldPing.collectSquareItems(square, 0, WorldPing.MAX_ITEMS_SCANNED)
    if #entries > 0 then
        return WorldPing.TYPE_LOOT, WorldPing.summarizeItemEntries(entries, 3)
    end

    return WorldPing.TYPE_LOCATION, ""
end

function WorldPing.classifySquare(square)
    local pingType = WorldPing.classifySquareDetailed(square)
    return pingType
end
