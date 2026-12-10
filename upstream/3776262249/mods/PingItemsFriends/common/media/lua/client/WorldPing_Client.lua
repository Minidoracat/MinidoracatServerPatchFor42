--[[
    Client responsibilities:
      * Read the configurable one- or two-input ping hotkey.
      * Prefer an inventory row under the mouse; otherwise target the world.
      * Preserve the exact raw-mouse world anchor at the player's current Z.
      * Send primitive-only requests to the authoritative server.
      * Receive accepted packets, display UI/chat, and play local spatial audio.

    Mouse bindings and keyboard-plus-mouse combinations are edge-detected without
    consuming vanilla input. This lets combinations such as Alt + Left Click coexist
    with normal mouse handling and keeps inventory targeting available.
]]

require "WorldPing/WorldPing_Shared"
require "WorldPing/SandboxOptions"
require "WorldPing_Keybind"
require "WorldPing_UI"
require "WorldPing_Chat"

WorldPing.Client = WorldPing.Client or {}

if WorldPing.Client._loaded then
    return
end

WorldPing.Client._loaded = true
WorldPing.Client.lastSentByPlayer = {}
WorldPing.Client.manualBurstByPlayer = {}
WorldPing.Client.nonce = 0
WorldPing.Client.seenPackets = {}
WorldPing.Client.lastSeenCleanup = 0
WorldPing.Client.bindingSignature = nil
WorldPing.Client.bindingWasSatisfied = false
WorldPing.Client.holdState = nil

-- Taps remain immediate context-sensitive pings. Holding for this long opens
-- the wheel without changing the already captured target square/item.
local PING_WHEEL_HOLD_MS = 250
local MANUAL_PING_STREAK_LIMIT = 5
local MANUAL_PING_STREAK_RESET_MS = 3000
local MANUAL_PING_LOCKOUT_MS = 5000
-- Build 42.20.2 exposes mouse buttons 0 through 7 to Lua polling.
local MAX_MOUSE_BUTTON = 7
-- Deliberately fixed to Ctrl+F9 and absent from the options/ping-wheel UI.
local BAIT_PING_KEY = Keyboard and Keyboard.KEY_F9 or 67

local function maximumLocalPlayers()
    local maximum = 4

    if getMaxActivePlayers then
        local ok, value = pcall(getMaxActivePlayers)

        if ok and tonumber(value) then
            maximum = WorldPing.clamp(math.floor(tonumber(value)), 1, 8)
        end
    end

    return maximum
end

local function safeSpecificPlayer(playerIndex)
    local ok, player = pcall(function()
        return getSpecificPlayer(playerIndex)
    end)

    if ok then
        return player
    end

    return nil
end

local function playerViewportContainsMouse(playerIndex, mouseX, mouseY)
    local left = 0
    local top = 0
    local width = 0
    local height = 0

    local ok = pcall(function()
        left = getPlayerScreenLeft(playerIndex)
        top = getPlayerScreenTop(playerIndex)
        width = getPlayerScreenWidth(playerIndex)
        height = getPlayerScreenHeight(playerIndex)
    end)

    if not ok then
        return playerIndex == 0
    end

    return mouseX >= left
        and mouseX < left + width
        and mouseY >= top
        and mouseY < top + height
end

local function getMousePosition()
    local mouse = {
        scaledX = 0,
        scaledY = 0,
        rawX = 0,
        rawY = 0,
    }

    if getMouseXScaled and getMouseYScaled then
        pcall(function()
            mouse.scaledX = getMouseXScaled()
            mouse.scaledY = getMouseYScaled()
        end)
    end

    if getMouseX and getMouseY then
        pcall(function()
            mouse.rawX = getMouseX()
            mouse.rawY = getMouseY()
        end)
    else
        mouse.rawX = mouse.scaledX
        mouse.rawY = mouse.scaledY
    end

    mouse.scaledX = tonumber(mouse.scaledX) or 0
    mouse.scaledY = tonumber(mouse.scaledY) or 0
    mouse.rawX = tonumber(mouse.rawX) or mouse.scaledX
    mouse.rawY = tonumber(mouse.rawY) or mouse.scaledY

    return mouse
end

local function chooseMousePlayer()
    local mouse = getMousePosition()

    for playerIndex = 0, maximumLocalPlayers() - 1 do
        local player = safeSpecificPlayer(playerIndex)

        if player ~= nil
            and (
                playerViewportContainsMouse(playerIndex, mouse.rawX, mouse.rawY)
                or playerViewportContainsMouse(playerIndex, mouse.scaledX, mouse.scaledY)
            ) then
            return player, playerIndex, mouse
        end
    end

    local player = safeSpecificPlayer(0)

    if player == nil and getPlayer then
        pcall(function()
            player = getPlayer()
        end)
    end

    local playerIndex = 0

    if player ~= nil then
        pcall(function()
            playerIndex = player:getPlayerNum()
        end)
    end

    return player, tonumber(playerIndex) or 0, mouse
end

local function inputIsAllowed(player)
    if player == nil then
        return false
    end

    -- Never let the hotkey picker itself produce a world ping. The picker reads
    -- raw keyboard and mouse state so GameKeyboard suppression alone is not enough.
    if WorldPing.ClientOptions and WorldPing.ClientOptions.captureDialog ~= nil then
        return false
    end

    -- MainOptions is not always reported through UIManager.getModal(). Block
    -- pings while that full-screen menu is open, including mouse-only bindings.
    if MainOptions and MainOptions.instance and MainOptions.instance.getIsVisible then
        local visible = false
        pcall(function()
            visible = MainOptions.instance:getIsVisible() == true
        end)

        if visible then
            return false
        end
    end

    local isDead = false
    pcall(function()
        isDead = player:isDead()
    end)

    if isDead then
        return false
    end

    if UIManager and UIManager.getModal then
        local modal = nil
        pcall(function()
            modal = UIManager.getModal()
        end)

        if modal ~= nil then
            return false
        end
    end

    if ISChat and ISChat.focused then
        return false
    end

    if ISContextMenu and ISContextMenu.instance and ISContextMenu.instance.visible then
        return false
    end

    return true
end

local function vectorCoordinate(vector, fieldName, getterName)
    if vector == nil then
        return nil
    end

    local value = nil

    pcall(function()
        value = vector[fieldName]
    end)

    if tonumber(value) then
        return tonumber(value)
    end

    local getter = nil
    pcall(function()
        getter = vector[getterName]
    end)

    if getter ~= nil then
        pcall(function()
            value = getter(vector)
        end)
    end

    return WorldPing.toFiniteNumber(value, nil)
end

local function targetFromScreenPosition(playerIndex, mouseX, mouseY, playerZ, source)
    if not screenToIsoX or not screenToIsoY then
        return nil
    end

    mouseX = WorldPing.toFiniteNumber(mouseX, nil)
    mouseY = WorldPing.toFiniteNumber(mouseY, nil)

    if mouseX == nil or mouseY == nil then
        return nil
    end

    local anchorX = nil
    local anchorY = nil
    local converted = pcall(function()
        anchorX = screenToIsoX(playerIndex, mouseX, mouseY, playerZ)
        anchorY = screenToIsoY(playerIndex, mouseX, mouseY, playerZ)
    end)

    anchorX = WorldPing.toFiniteNumber(anchorX, nil)
    anchorY = WorldPing.toFiniteNumber(anchorY, nil)

    if not converted or anchorX == nil or anchorY == nil then
        return nil
    end

    local worldX = math.floor(anchorX)
    local worldY = math.floor(anchorY)
    local square = nil

    pcall(function()
        square = getCell():getGridSquare(worldX, worldY, playerZ)
    end)

    return {
        x = worldX,
        y = worldY,
        z = playerZ,
        anchorX = WorldPing.anchorForTile(anchorX, worldX),
        anchorY = WorldPing.anchorForTile(anchorY, worldY),
        square = square,
        source = source,
    }
end

local function targetFromUIManager(mouseX, mouseY, playerZ)
    if not UIManager or not UIManager.getTileFromMouse then
        return nil
    end

    local vector = nil
    local ok = pcall(function()
        vector = UIManager.getTileFromMouse(mouseX, mouseY, playerZ)
    end)

    if not ok or vector == nil then
        return nil
    end

    local anchorX = vectorCoordinate(vector, "x", "getX")
    local anchorY = vectorCoordinate(vector, "y", "getY")

    if anchorX == nil or anchorY == nil then
        return nil
    end

    local worldX = math.floor(anchorX)
    local worldY = math.floor(anchorY)
    local square = nil

    pcall(function()
        square = getCell():getGridSquare(worldX, worldY, playerZ)
    end)

    return {
        x = worldX,
        y = worldY,
        z = playerZ,
        anchorX = WorldPing.anchorForTile(anchorX, worldX),
        anchorY = WorldPing.anchorForTile(anchorY, worldY),
        square = square,
        source = "UIManager-fallback",
    }
end

local function squareUnderCursor(player, playerIndex, mouse)
    local playerZ = 0

    pcall(function()
        playerZ = player:getZ()
    end)

    playerZ = WorldPing.floorInteger(playerZ, 0)

    -- Keep the Build 42 raw-pixel conversion that was verified against the
    -- user's 2560x1600 footage. Scaled/UIManager paths are fallback-only.
    local target = targetFromScreenPosition(
        playerIndex,
        mouse.rawX,
        mouse.rawY,
        playerZ,
        "screenToIso-raw"
    )

    if target ~= nil then
        return target
    end

    if mouse.scaledX ~= mouse.rawX or mouse.scaledY ~= mouse.rawY then
        target = targetFromScreenPosition(
            playerIndex,
            mouse.scaledX,
            mouse.scaledY,
            playerZ,
            "screenToIso-scaled-fallback"
        )

        if target ~= nil then
            return target
        end
    end

    target = targetFromUIManager(mouse.rawX, mouse.rawY, playerZ)

    if target ~= nil then
        return target
    end

    if mouse.scaledX ~= mouse.rawX or mouse.scaledY ~= mouse.rawY then
        return targetFromUIManager(mouse.scaledX, mouse.scaledY, playerZ)
    end

    return nil
end

local function inventoryPages(playerIndex)
    local pages = {}

    if getPlayerLoot then
        local ok, page = pcall(function()
            return getPlayerLoot(playerIndex)
        end)
        if ok and page ~= nil then
            table.insert(pages, page)
        end
    end

    if getPlayerInventory then
        local ok, page = pcall(function()
            return getPlayerInventory(playerIndex)
        end)
        if ok and page ~= nil then
            table.insert(pages, page)
        end
    end

    return pages
end

local function paneIsUnderMouse(pane)
    if pane == nil then
        return false
    end

    local visible = true
    local gotVisibility = pcall(function()
        visible = pane:isReallyVisible()
    end)

    if gotVisibility and not visible then
        return false
    end

    local over = false
    local ok = pcall(function()
        over = pane:isMouseOver()
    end)

    return ok and over == true
end

local function hoveredRowFromPane(pane)
    if not paneIsUnderMouse(pane) or pane.items == nil then
        return nil
    end

    local mouseX = nil
    local mouseY = nil

    pcall(function()
        mouseX = pane:getMouseX()
        mouseY = pane:getMouseY()
    end)

    mouseX = WorldPing.toFiniteNumber(mouseX, nil)
    mouseY = WorldPing.toFiniteNumber(mouseY, nil)

    if mouseX == nil or mouseY == nil then
        return nil
    end

    local column3 = WorldPing.toFiniteNumber(pane.column3, math.huge)
    if mouseX < 0 or mouseX >= column3 then
        return nil
    end

    local headerHeight = WorldPing.toFiniteNumber(pane.headerHgt, 0)
    local itemHeight = WorldPing.toFiniteNumber(pane.itemHgt, 1)
    local yScroll = 0

    pcall(function()
        yScroll = pane:getYScroll()
    end)
    yScroll = WorldPing.toFiniteNumber(yScroll, 0)

    if itemHeight <= 0 or mouseY + yScroll < headerHeight then
        return nil
    end

    local rowIndex = WorldPing.floorInteger(pane.mouseOverOption, 0)
    local row = rowIndex > 0 and pane.items[rowIndex] or nil

    -- Recompute exactly like vanilla's ISInventoryPane:updateTooltip when a
    -- key press arrives before the pane's latest mouse-move update.
    if row == nil then
        rowIndex = math.floor(((mouseY - headerHeight) / itemHeight) + 1)
        row = pane.items[rowIndex]
    end

    return row
end

local function actualItemFromRow(row)
    if row == nil then
        return nil, 0
    end

    if WorldPing.isInstanceOf(row, "InventoryItem") then
        return row, 1
    end

    if type(row) ~= "table" or type(row.items) ~= "table" then
        return nil, 0
    end

    -- Vanilla stack groups keep a dummy representative at index 1; actual
    -- items begin at index 2 (ISInventoryPane.getActualItems).
    local item = row.items[2] or row.items[1]
    if item == nil or not WorldPing.isInstanceOf(item, "InventoryItem") then
        return nil, 0
    end

    return item, math.max(1, #row.items - 1)
end

local function hoveredInventoryItem(playerIndex)
    for _, page in ipairs(inventoryPages(playerIndex)) do
        local pane = page.inventoryPane
        local row = hoveredRowFromPane(pane)
        local item, count = actualItemFromRow(row)

        if item ~= nil then
            return {
                item = item,
                count = WorldPing.clamp(count, 1, WorldPing.MAX_STACK_COUNT),
                container = WorldPing.getItemContainer(item) or pane.inventory,
                pane = pane,
            }
        end
    end

    return nil
end

local function mouseIsOverInventory(playerIndex)
    for _, page in ipairs(inventoryPages(playerIndex)) do
        if paneIsUnderMouse(page.inventoryPane) then
            return true
        end
    end

    if UIManager and UIManager.isMouseOverInventory then
        local overInventory = false
        pcall(function()
            overInventory = UIManager.isMouseOverInventory()
        end)
        return overInventory == true
    end

    return false
end

local function coordinatesFromSquare(square)
    if square == nil then
        return nil
    end

    local x, gotX = WorldPing.callNoArg(square, "getX")
    local y, gotY = WorldPing.callNoArg(square, "getY")
    local z, gotZ = WorldPing.callNoArg(square, "getZ")

    x = gotX and WorldPing.floorInteger(x, nil) or nil
    y = gotY and WorldPing.floorInteger(y, nil) or nil
    z = gotZ and WorldPing.floorInteger(z, nil) or nil

    if x == nil or y == nil or z == nil then
        return nil
    end

    return {
        x = x,
        y = y,
        z = z,
        anchorX = x + 0.5,
        anchorY = y + 0.5,
        square = square,
    }
end

local function targetAtPlayer(player)
    local x = nil
    local y = nil
    local z = nil

    pcall(function()
        x = player:getX()
        y = player:getY()
        z = player:getZ()
    end)

    x = WorldPing.toFiniteNumber(x, nil)
    y = WorldPing.toFiniteNumber(y, nil)
    z = WorldPing.floorInteger(z, nil)

    if x == nil or y == nil or z == nil then
        return nil
    end

    local tileX = math.floor(x)
    local tileY = math.floor(y)
    local square = nil

    pcall(function()
        square = getCell():getGridSquare(tileX, tileY, z)
    end)

    return {
        x = tileX,
        y = tileY,
        z = z,
        anchorX = WorldPing.anchorForTile(x, tileX),
        anchorY = WorldPing.anchorForTile(y, tileY),
        square = square,
    }
end

local function inventoryItemRequest(player, hovered)
    local item = hovered and hovered.item or nil
    local container = hovered and hovered.container or nil

    if item == nil then
        return nil, nil
    end

    local sourceKind = nil
    local target = nil

    if WorldPing.containerBelongsToCharacter(container, player) then
        sourceKind = WorldPing.ITEM_SOURCE_PLAYER
        target = targetAtPlayer(player)
    else
        sourceKind = WorldPing.ITEM_SOURCE_WORLD
        target = coordinatesFromSquare(WorldPing.getItemWorldSquare(item, container))
    end

    if target == nil then
        return nil, nil
    end

    local itemId = WorldPing.getItemId(item)
    local fullType = WorldPing.getItemFullType(item)

    if itemId == nil and fullType == "" then
        return nil, nil
    end

    return target, {
        requestKind = WorldPing.REQUEST_ITEM,
        sourceKind = sourceKind,
        itemId = itemId,
        itemFullType = fullType,
        itemNameHint = WorldPing.getItemDisplayName(item),
        requestedCount = WorldPing.clamp(
            WorldPing.floorInteger(hovered.count, 1),
            1,
            WorldPing.MAX_STACK_COUNT
        ),
        localItem = item,
    }
end

local function clientPlayerKey(player, playerIndex)
    local onlineId = nil

    pcall(function()
        onlineId = player:getOnlineID()
    end)

    if tonumber(onlineId) and tonumber(onlineId) >= 0 then
        return "id:" .. tostring(math.floor(tonumber(onlineId)))
    end

    return "local:" .. tostring(WorldPing.floorInteger(playerIndex, 0))
end

local function nextNonce()
    WorldPing.Client.nonce = WorldPing.Client.nonce + 1

    if WorldPing.Client.nonce > 1000000000 then
        WorldPing.Client.nonce = 1
    end

    return WorldPing.Client.nonce
end

local function cleanupSeenPackets(now)
    if now - WorldPing.Client.lastSeenCleanup < 10000 then
        return
    end

    WorldPing.Client.lastSeenCleanup = now

    for packetId, receivedAt in pairs(WorldPing.Client.seenPackets) do
        if now - receivedAt > 60000 then
            WorldPing.Client.seenPackets[packetId] = nil
        end
    end
end

local function playCustomPingSound(soundName, volume)
    volume = WorldPing.clamp(WorldPing.toFiniteNumber(volume, 1), 0, 1)

    -- A local value of zero is an intentional mute, not a request to use the
    -- unscaled vanilla fallback sound.
    if volume <= 0 then
        return true
    end

    -- SoundManager:PlaySound accepts a max-gain argument, but scripted UI
    -- sounds can still start at their full clip gain. Play the sound through a
    -- local character emitter instead, then apply the slider value directly to
    -- that individual sound handle.
    local player = safeSpecificPlayer(0)

    if player == nil and getPlayer then
        pcall(function()
            player = getPlayer()
        end)
    end

    if player ~= nil then
        local emitter = nil
        local handle = nil

        pcall(function()
            emitter = player:getEmitter()
        end)

        if emitter ~= nil then
            local played = pcall(function()
                handle = player:playSoundLocal(soundName)
            end)

            if played and handle ~= nil then
                local volumeApplied = pcall(function()
                    emitter:setVolume(handle, volume)
                end)

                if volumeApplied then
                    return true
                end

                -- Do not leave an unscaled instance playing if this build or a
                -- conflicting mod blocks per-handle volume control.
                pcall(function()
                    emitter:stopSoundLocal(handle)
                end)
            end
        end
    end

    -- Compatibility fallback. This is used only if local per-instance playback
    -- is unavailable; normal Build 42.20 clients take the emitter path above.
    local manager = nil

    if getSoundManager then
        pcall(function()
            manager = getSoundManager()
        end)
    end

    if manager ~= nil and GameSounds and GameSounds.getSound then
        local sound = nil
        local oldVolume = nil

        pcall(function()
            sound = GameSounds.getSound(soundName)
        end)

        if sound ~= nil then
            pcall(function()
                oldVolume = sound:getUserVolume()
            end)
            pcall(function()
                sound:setUserVolume(volume)
            end)
        end

        local ok = pcall(function()
            manager:playUISound(soundName)
        end)

        if sound ~= nil and oldVolume ~= nil then
            pcall(function()
                sound:setUserVolume(oldVolume)
            end)
        end

        if ok then
            return true
        end
    end

    return false
end

local function playPingSound(packet)
    local customSound = WorldPing.getTypeSoundName(packet.pingType)

    if customSound ~= nil then
        local volume = 1

        -- Only the four wheel intents use the player-configured wheel volume.
        -- The hidden bait ping is a core tap-style ping with its own full-gain SFX.
        if WorldPing.isManualPingType(packet.pingType) then
            volume = 0.25

            if WorldPing.ClientOptions and WorldPing.ClientOptions.getPingWheelVolume then
                volume = WorldPing.ClientOptions.getPingWheelVolume()
            end
        end

        if playCustomPingSound(customSound, volume) then
            return
        end
    end

    local square = nil

    pcall(function()
        square = getCell():getGridSquare(packet.x, packet.y, packet.z)
    end)

    local played = false

    if square ~= nil and getSoundManager then
        local ok, audio = pcall(function()
            return getSoundManager():PlayWorldSound(
                WorldPing.SOUND_NAME,
                square,
                0.0,
                8.0,
                0.22,
                true
            )
        end)

        played = ok and audio ~= nil
    end

    if not played and getSoundManager then
        pcall(function()
            getSoundManager():playUISound(WorldPing.SOUND_NAME)
        end)
    end
end

function WorldPing.Client.receivePing(args)
    if args == nil then
        return
    end

    local protocolVersion = WorldPing.floorInteger(args.v, nil)
    if protocolVersion ~= WorldPing.PROTOCOL_VERSION then
        return
    end

    local worldX = WorldPing.floorInteger(args.x, nil)
    local worldY = WorldPing.floorInteger(args.y, nil)
    local worldZ = WorldPing.floorInteger(args.z, nil)

    if worldX == nil or worldY == nil or worldZ == nil then
        return
    end

    local pingType = args.pingType
    if not WorldPing.isValidPingType(pingType) then
        pingType = WorldPing.TYPE_LOCATION
    end

    local now = WorldPing.nowMs()
    local packetId = tostring(args.id or (
        tostring(worldX) .. ":" .. tostring(worldY) .. ":" .. tostring(worldZ)
        .. ":" .. tostring(args.senderName or "") .. ":" .. tostring(now)
    ))

    cleanupSeenPackets(now)

    if WorldPing.Client.seenPackets[packetId] ~= nil then
        return
    end

    WorldPing.Client.seenPackets[packetId] = now

    local packet = {
        id = packetId,
        x = worldX,
        y = worldY,
        z = worldZ,
        anchorX = WorldPing.anchorForTile(args.anchorX, worldX),
        anchorY = WorldPing.anchorForTile(args.anchorY, worldY),
        pingType = pingType,
        senderName = WorldPing.sanitizeDisplayText(args.senderName, "Player", 64),
        detail = WorldPing.sanitizeDisplayText(
            args.detail,
            "",
            WorldPing.MAX_DETAIL_LENGTH
        ),
    }

    WorldPing.UI.addPing(packet)
    WorldPing.Chat.addPing(packet)
    playPingSound(packet)
end

local function cooldownAllowsContext(context, now)
    local settings = WorldPing.Settings.read()
    local cooldownMs = settings.pingCooldown * 1000
    local lastSentAt = WorldPing.Client.lastSentByPlayer[context.cooldownKey]
        or -1000000000

    if cooldownMs > 0 and now - lastSentAt < cooldownMs then
        return false
    end

    return true
end

local function manualBurstStateForKey(cooldownKey)
    local state = WorldPing.Client.manualBurstByPlayer[cooldownKey]

    if state == nil then
        state = {
            count = 0,
            lastAt = 0,
            blockedUntil = 0,
        }
        WorldPing.Client.manualBurstByPlayer[cooldownKey] = state
    end

    return state
end

local function manualBurstAllowsContext(context, now)
    local state = manualBurstStateForKey(context.cooldownKey)

    if state.blockedUntil ~= nil and state.blockedUntil > now then
        return false
    end

    if state.blockedUntil ~= nil and state.blockedUntil ~= 0
        and now >= state.blockedUntil then
        state.count = 0
        state.lastAt = 0
        state.blockedUntil = 0
    end

    return true
end

local function noteManualBurstSent(context, now)
    local state = manualBurstStateForKey(context.cooldownKey)

    if state.blockedUntil ~= nil and state.blockedUntil ~= 0
        and now >= state.blockedUntil then
        state.count = 0
        state.lastAt = 0
        state.blockedUntil = 0
    end

    if state.lastAt == nil or now - state.lastAt >= MANUAL_PING_STREAK_RESET_MS then
        state.count = 1
    else
        state.count = (state.count or 0) + 1
    end

    state.lastAt = now

    if state.count >= MANUAL_PING_STREAK_LIMIT then
        state.count = 0
        state.lastAt = 0
        state.blockedUntil = now + MANUAL_PING_LOCKOUT_MS
    end
end

local function capturePingContext(worldOnly)
    local player, playerIndex, mouse = chooseMousePlayer()

    if not inputIsAllowed(player) then
        return nil
    end

    local cooldownKey = clientPlayerKey(player, playerIndex)
    local context = {
        player = player,
        playerIndex = playerIndex,
        mouse = mouse,
        cooldownKey = cooldownKey,
    }

    local hovered = nil

    if not worldOnly then
        hovered = hoveredInventoryItem(playerIndex)
    end

    local target = nil
    local requestData = nil

    if worldOnly and mouseIsOverInventory(playerIndex) then
        -- F9 never identifies inventory items or targets the world hidden behind
        -- an inventory panel. Move the cursor back over the world to place it.
        return nil
    elseif worldOnly then
        target = squareUnderCursor(player, playerIndex, mouse)
        requestData = {
            requestKind = WorldPing.REQUEST_WORLD,
        }
    elseif hovered ~= nil then
        target, requestData = inventoryItemRequest(player, hovered)
    elseif mouseIsOverInventory(playerIndex) then
        -- Do not accidentally ping the world behind an empty inventory pane.
        return nil
    else
        target = squareUnderCursor(player, playerIndex, mouse)
        requestData = {
            requestKind = WorldPing.REQUEST_WORLD,
        }
    end

    if target == nil or requestData == nil then
        return nil
    end

    local playerX = 0
    local playerY = 0

    pcall(function()
        playerX = player:getX()
        playerY = player:getY()
    end)

    playerX = WorldPing.toFiniteNumber(playerX, 0)
    playerY = WorldPing.toFiniteNumber(playerY, 0)

    if WorldPing.distanceSquared(playerX, playerY, target.anchorX, target.anchorY)
        > WorldPing.MAX_TARGET_DISTANCE * WorldPing.MAX_TARGET_DISTANCE then
        return nil
    end

    context.target = target
    context.requestData = requestData
    return context
end

local function dispatchPing(context, manualPingType, baitPing)
    if context == nil or context.player == nil
        or context.target == nil or context.requestData == nil then
        return false
    end

    if manualPingType ~= nil and not WorldPing.isManualPingType(manualPingType) then
        return false
    end

    baitPing = baitPing == true

    if baitPing and (
        manualPingType ~= nil
        or context.requestData.requestKind ~= WorldPing.REQUEST_WORLD
    ) then
        return false
    end

    if not inputIsAllowed(context.player) then
        return false
    end

    local now = WorldPing.nowMs()

    if manualPingType ~= nil then
        if not manualBurstAllowsContext(context, now) then
            return false
        end
    elseif not cooldownAllowsContext(context, now) then
        return false
    end

    local target = context.target
    local requestData = context.requestData
    local nonce = nextNonce()
    local request = {
        v = WorldPing.PROTOCOL_VERSION,
        requestKind = requestData.requestKind,
        sourceKind = requestData.sourceKind,
        x = target.x,
        y = target.y,
        z = target.z,
        anchorX = target.anchorX,
        anchorY = target.anchorY,
        itemId = requestData.itemId,
        itemFullType = requestData.itemFullType,
        itemNameHint = requestData.itemNameHint,
        requestedCount = requestData.requestedCount,
        manualPingType = manualPingType,
        baitPing = baitPing,
        nonce = nonce,
    }

    if isClient and isClient() then
        local sent = pcall(function()
            sendClientCommand(
                context.player,
                WorldPing.NET_MODULE,
                WorldPing.COMMAND_REQUEST,
                request
            )
        end)

        if not sent then
            print("[WorldPingSystem] Failed to send ping request.")
            return false
        end
    else
        local pingType = nil
        local detail = ""

        if baitPing then
            -- The secret path deliberately skips all local context/item scans.
            pingType = WorldPing.TYPE_BAIT
        elseif requestData.requestKind == WorldPing.REQUEST_ITEM then
            pingType = WorldPing.TYPE_LOOT
            detail = WorldPing.formatItemDetail(
                requestData.localItem,
                requestData.requestedCount
            )
        else
            pingType, detail = WorldPing.classifySquareDetailed(target.square)
        end

        if manualPingType ~= nil then
            pingType = manualPingType
            detail = ""
        end

        WorldPing.Client.receivePing({
            v = WorldPing.PROTOCOL_VERSION,
            id = "sp:" .. tostring(now) .. ":" .. tostring(nonce),
            x = target.x,
            y = target.y,
            z = target.z,
            anchorX = target.anchorX,
            anchorY = target.anchorY,
            pingType = pingType,
            detail = detail,
            senderName = WorldPing.getPlayerDisplayName(context.player),
        })
    end

    if manualPingType ~= nil then
        noteManualBurstSent(context, now)
    else
        WorldPing.Client.lastSentByPlayer[context.cooldownKey] = now
    end

    return true
end

local function finiteInteger(value)
    value = tonumber(value)

    if value == nil or value ~= value or value == math.huge or value == -math.huge then
        return nil
    end

    return math.floor(value)
end

local function mouseButtonOffset()
    if Mouse == nil then
        return nil
    end

    local ok, value = pcall(function()
        return tonumber(Mouse.BTN_OFFSET)
    end)

    if not ok then
        return nil
    end

    return finiteInteger(value)
end

local function mouseButtonFromKeyCode(keyCode)
    keyCode = finiteInteger(keyCode)
    local offset = mouseButtonOffset()

    if keyCode == nil or offset == nil then
        return nil
    end

    local button = keyCode - offset

    if button < 0 or button > MAX_MOUSE_BUTTON then
        return nil
    end

    return button
end

local function sanitizePingBinding(binding)
    binding = binding or {}

    local keyboardCode = finiteInteger(binding.keyboardCode)
    local mouseButton = finiteInteger(binding.mouseButton)

    if keyboardCode == nil or keyboardCode <= 0 then
        keyboardCode = nil
    end

    if mouseButton == nil or mouseButton < 0 or mouseButton > MAX_MOUSE_BUTTON then
        mouseButton = nil
    end

    return {
        keyboardCode = keyboardCode,
        mouseButton = mouseButton,
    }
end

local function configuredPingBinding()
    if WorldPing.ClientOptions and WorldPing.ClientOptions.getPingBinding then
        local ok, binding = pcall(function()
            return WorldPing.ClientOptions.getPingBinding()
        end)

        if ok and type(binding) == "table" then
            return sanitizePingBinding(binding)
        end
    end

    -- Compatibility fallback for older ClientOptions implementations.
    local keyCode = nil

    if WorldPing.ClientOptions and WorldPing.ClientOptions.getPingKey then
        local ok, value = pcall(function()
            return WorldPing.ClientOptions.getPingKey()
        end)

        if ok then
            keyCode = finiteInteger(value)
        end
    end

    local mouseButton = mouseButtonFromKeyCode(keyCode)

    if mouseButton ~= nil then
        return {
            keyboardCode = nil,
            mouseButton = mouseButton,
        }
    end

    return sanitizePingBinding({
        keyboardCode = keyCode,
        mouseButton = nil,
    })
end

local function pingBindingSignature(binding)
    binding = sanitizePingBinding(binding)

    return "k:" .. tostring(binding.keyboardCode or -1)
        .. "|m:" .. tostring(binding.mouseButton or -1)
end

local function pingBindingHasInput(binding)
    return binding.keyboardCode ~= nil or binding.mouseButton ~= nil
end

local function keyboardCodeIsDown(keyCode)
    keyCode = finiteInteger(keyCode)

    if keyCode == nil or not isKeyDown then
        return false
    end

    local ok, down = pcall(function()
        return isKeyDown(keyCode)
    end)

    return ok and down == true
end

local function mouseButtonIsDown(button)
    button = finiteInteger(button)

    if button == nil or button < 0 or button > MAX_MOUSE_BUTTON then
        return false
    end

    if isMouseButtonDown then
        local ok, down = pcall(function()
            return isMouseButtonDown(button)
        end)

        if ok then
            return down == true
        end
    end

    if Mouse and Mouse.isButtonDown then
        local ok, down = pcall(function()
            return Mouse.isButtonDown(button)
        end)

        if ok then
            return down == true
        end
    end

    return false
end

local function pingBindingIsSatisfied(binding, assumedKeyboardCode)
    binding = sanitizePingBinding(binding)

    if not pingBindingHasInput(binding) then
        return false
    end

    -- F9 is reserved for the hidden Ctrl+F9 bait ping even if a saved regular-ping
    -- binding from an older version happens to use that key.
    if tonumber(binding.keyboardCode) == BAIT_PING_KEY then
        return false
    end

    if binding.keyboardCode ~= nil then
        local keyboardDown = tonumber(assumedKeyboardCode) == tonumber(binding.keyboardCode)
            or keyboardCodeIsDown(binding.keyboardCode)

        if not keyboardDown then
            return false
        end
    end

    if binding.mouseButton ~= nil and not mouseButtonIsDown(binding.mouseButton) then
        return false
    end

    return true
end

local function cancelPingHold()
    WorldPing.UI.cancelWheel()
    WorldPing.Client.holdState = nil
end

local function beginPingHold(binding, assumedKeyboardCode)
    if WorldPing.Client.holdState ~= nil then
        return false
    end

    binding = sanitizePingBinding(binding)

    if not pingBindingIsSatisfied(binding, assumedKeyboardCode) then
        return false
    end

    local context = capturePingContext()

    if context == nil then
        return false
    end

    WorldPing.Client.holdState = {
        binding = binding,
        bindingSignature = pingBindingSignature(binding),
        startedAt = WorldPing.nowMs(),
        originX = context.mouse.rawX,
        originY = context.mouse.rawY,
        wheelEligible = WorldPing.isPingWheelAvailable(),
        wheelAttempted = false,
        wheelOpened = false,
        context = context,
    }

    return true
end

local function updatePingHold()
    local hold = WorldPing.Client.holdState

    if hold == nil then
        return
    end

    if not inputIsAllowed(hold.context.player) then
        cancelPingHold()
        return
    end

    local now = WorldPing.nowMs()

    if hold.wheelEligible
        and not hold.wheelAttempted
        and now - hold.startedAt >= PING_WHEEL_HOLD_MS then
        hold.wheelAttempted = true
        hold.wheelOpened = WorldPing.UI.showWheel(
            hold.context.playerIndex,
            hold.originX,
            hold.originY
        ) == true
    end

    if hold.wheelOpened then
        local mouse = getMousePosition()
        WorldPing.UI.updateWheel(mouse.rawX, mouse.rawY)
    end
end

local function finishPingHold()
    local hold = WorldPing.Client.holdState

    if hold == nil then
        return false
    end

    local selection = nil
    local now = WorldPing.nowMs()

    -- At very low frame rates the press and release events can straddle the
    -- hold threshold without an intervening OnTick. Preserve hold semantics by
    -- opening and resolving the wheel here as a final fallback.
    if hold.wheelEligible
        and not hold.wheelOpened
        and now - hold.startedAt >= PING_WHEEL_HOLD_MS then
        hold.wheelAttempted = true
        hold.wheelOpened = WorldPing.UI.showWheel(
            hold.context.playerIndex,
            hold.originX,
            hold.originY
        ) == true
    end

    if hold.wheelOpened then
        local mouse = getMousePosition()
        WorldPing.UI.updateWheel(mouse.rawX, mouse.rawY)
        selection = WorldPing.UI.hideWheel()
    end

    local context = hold.context
    local wasWheel = hold.wheelOpened
    WorldPing.Client.holdState = nil

    if wasWheel then
        -- Releasing inside the center dead zone intentionally cancels the wheel.
        if selection ~= nil then
            dispatchPing(context, selection)
        end
    else
        dispatchPing(context, nil)
    end

    return true
end

local function onKeyStartPressed(key)
    if tonumber(key) == BAIT_PING_KEY and isCtrlKeyDown() then
        local context = capturePingContext(true)

        if context ~= nil then
            dispatchPing(context, nil, true)
        end

        return
    end

    local binding = configuredPingBinding()

    if binding.keyboardCode == nil
        or tonumber(key) ~= tonumber(binding.keyboardCode) then
        return
    end

    if pingBindingIsSatisfied(binding, key) then
        if beginPingHold(binding, key) then
            WorldPing.Client.bindingWasSatisfied = true
        end
    end
end

local function onKeyPressed(key)
    local hold = WorldPing.Client.holdState

    if hold == nil or hold.binding == nil
        or hold.binding.keyboardCode == nil
        or tonumber(key) ~= tonumber(hold.binding.keyboardCode) then
        return
    end

    finishPingHold()
    WorldPing.Client.bindingWasSatisfied = false
end

local function onTick()
    local binding = configuredPingBinding()
    local signature = pingBindingSignature(binding)
    local satisfied = pingBindingIsSatisfied(binding)

    if WorldPing.Client.bindingSignature ~= signature then
        cancelPingHold()
        WorldPing.Client.bindingSignature = signature
        WorldPing.Client.bindingWasSatisfied = satisfied
        updatePingHold()
        return
    end

    local hold = WorldPing.Client.holdState

    if hold ~= nil and hold.bindingSignature ~= signature then
        cancelPingHold()
        hold = nil
    end

    if satisfied and not WorldPing.Client.bindingWasSatisfied then
        beginPingHold(binding)
    elseif not satisfied and WorldPing.Client.bindingWasSatisfied then
        finishPingHold()
    end

    WorldPing.Client.bindingWasSatisfied = satisfied
    updatePingHold()
end

local function onServerCommand(module, command, args)
    if module ~= WorldPing.NET_MODULE or command ~= WorldPing.COMMAND_RECEIVE then
        return
    end

    WorldPing.Client.receivePing(args)
end

Events.OnKeyStartPressed.Add(onKeyStartPressed)
Events.OnKeyPressed.Add(onKeyPressed)
Events.OnTick.Add(onTick)
Events.OnServerCommand.Add(onServerCommand)

if Events.OnMainMenuEnter then
    Events.OnMainMenuEnter.Add(cancelPingHold)
end
