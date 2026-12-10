--[[
    Server-authoritative multiplayer synchronization.

    World requests contain coordinates only. Inventory-item requests additionally
    contain an item ID/full-type hint and source kind. The server independently
    verifies the item in the sender's inventory or at the supplied world square,
    chooses the final item name/count, applies cooldown/group/range rules, and
    sends only eligible clients the accepted packet.
]]

require "WorldPing/WorldPing_Shared"
require "WorldPing/SandboxOptions"

WorldPing.Server = WorldPing.Server or {}

if WorldPing.Server._loaded then
    return
end

WorldPing.Server._loaded = true
WorldPing.Server.lastPingByPlayer = {}
WorldPing.Server.manualBurstByPlayer = {}
WorldPing.Server.sequence = 0
WorldPing.Server.lastCleanup = 0

local MANUAL_PING_STREAK_LIMIT = 5
local MANUAL_PING_STREAK_RESET_MS = 3000
local MANUAL_PING_LOCKOUT_MS = 5000

local function nextSequence()
    WorldPing.Server.sequence = WorldPing.Server.sequence + 1

    if WorldPing.Server.sequence > 2147483000 then
        WorldPing.Server.sequence = 1
    end

    return WorldPing.Server.sequence
end

local function playerKey(player)
    local onlineId = nil

    pcall(function()
        onlineId = player:getOnlineID()
    end)

    if tonumber(onlineId) and tonumber(onlineId) >= 0 then
        return "id:" .. tostring(math.floor(tonumber(onlineId)))
    end

    return "user:" .. WorldPing.getPlayerUsername(player)
end

local function cleanupCooldowns(now)
    if now - WorldPing.Server.lastCleanup < 60000 then
        return
    end

    WorldPing.Server.lastCleanup = now

    for key, lastPingAt in pairs(WorldPing.Server.lastPingByPlayer) do
        if now - lastPingAt > 600000 then
            WorldPing.Server.lastPingByPlayer[key] = nil
        end
    end

    for key, state in pairs(WorldPing.Server.manualBurstByPlayer) do
        local blockedUntil = state ~= nil and tonumber(state.blockedUntil) or 0
        local lastAt = state ~= nil and tonumber(state.lastAt) or 0

        if blockedUntil > 0 then
            if now - blockedUntil > 600000 then
                WorldPing.Server.manualBurstByPlayer[key] = nil
            end
        elseif lastAt == 0 or now - lastAt > 600000 then
            WorldPing.Server.manualBurstByPlayer[key] = nil
        end
    end
end

local function validatedCoordinate(value, minimum, maximum)
    local number = WorldPing.toFiniteNumber(value, nil)

    if number == nil then
        return nil
    end

    number = math.floor(number)

    if number < minimum or number > maximum then
        return nil
    end

    return number
end

local function samePlayer(first, second)
    if first == second then
        return true
    end

    return WorldPing.getPlayerUsername(first) == WorldPing.getPlayerUsername(second)
end

local function factionName(player)
    if not Faction or not Faction.getPlayerFaction then
        return nil
    end

    local faction = nil
    local ok = pcall(function()
        faction = Faction.getPlayerFaction(player)
    end)

    if not ok or faction == nil then
        return nil
    end

    local name = nil
    pcall(function()
        name = faction:getName()
    end)

    if name == nil or tostring(name) == "" then
        return nil
    end

    return tostring(name)
end

local function playersShareFaction(first, second)
    local firstFaction = factionName(first)

    if firstFaction == nil then
        return false
    end

    return firstFaction == factionName(second)
end

local function safehouseAllowsPlayer(safehouse, player)
    local allowed = false

    pcall(function()
        allowed = safehouse:isOwner(player)
    end)

    if allowed then
        return true
    end

    pcall(function()
        allowed = safehouse:playerAllowed(player)
    end)

    return allowed == true
end

local function playersShareSafehouse(first, second)
    if not SafeHouse or not SafeHouse.getSafehouseList then
        return false
    end

    local safehouses = nil
    local ok = pcall(function()
        safehouses = SafeHouse.getSafehouseList()
    end)

    if not ok or safehouses == nil then
        return false
    end

    local shared = false

    WorldPing.forEachList(safehouses, function(safehouse)
        if safehouseAllowsPlayer(safehouse, first)
            and safehouseAllowsPlayer(safehouse, second) then
            shared = true
            return false
        end

        return true
    end)

    return shared
end

local function playersShareGroup(first, second)
    if samePlayer(first, second) then
        return true
    end

    return playersShareFaction(first, second) or playersShareSafehouse(first, second)
end

local function recipientIsInRange(recipient, anchorX, anchorY, settings)
    if settings.unlimitedVisibility then
        return true
    end

    local recipientX = nil
    local recipientY = nil

    pcall(function()
        recipientX = recipient:getX()
        recipientY = recipient:getY()
    end)

    recipientX = WorldPing.toFiniteNumber(recipientX, nil)
    recipientY = WorldPing.toFiniteNumber(recipientY, nil)

    if recipientX == nil or recipientY == nil then
        return false
    end

    local range = settings.visibilityRange
    return WorldPing.distanceSquared(
        recipientX,
        recipientY,
        anchorX,
        anchorY
    ) <= range * range
end

local function recipientIsEligible(sender, recipient, anchorX, anchorY, settings)
    if samePlayer(sender, recipient) then
        return true
    end

    if not recipientIsInRange(recipient, anchorX, anchorY, settings) then
        return false
    end

    if settings.restrictToFaction and not playersShareGroup(sender, recipient) then
        return false
    end

    return true
end

local function broadcastAcceptedPing(sender, packet, settings)
    local onlinePlayers = nil
    local ok = pcall(function()
        onlinePlayers = getOnlinePlayers()
    end)

    if not ok or onlinePlayers == nil then
        return
    end

    WorldPing.forEachList(onlinePlayers, function(recipient)
        if recipient ~= nil and recipientIsEligible(
            sender,
            recipient,
            packet.anchorX,
            packet.anchorY,
            settings
        ) then
            local sent = pcall(function()
                sendServerCommand(
                    recipient,
                    WorldPing.NET_MODULE,
                    WorldPing.COMMAND_RECEIVE,
                    packet
                )
            end)

            if not sent then
                print(
                    "[WorldPingSystem] Failed to send ping to "
                    .. WorldPing.getPlayerUsername(recipient)
                )
            end
        end

        return true
    end)
end

local function playerPosition(player)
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

    return {
        x = tileX,
        y = tileY,
        z = z,
        anchorX = WorldPing.anchorForTile(x, tileX),
        anchorY = WorldPing.anchorForTile(y, tileY),
    }
end

local function squareCoordinates(square)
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
    }
end

local function validatedWorldTarget(args)
    local targetX = validatedCoordinate(
        args.x,
        WorldPing.MIN_WORLD_COORDINATE,
        WorldPing.MAX_WORLD_COORDINATE
    )
    local targetY = validatedCoordinate(
        args.y,
        WorldPing.MIN_WORLD_COORDINATE,
        WorldPing.MAX_WORLD_COORDINATE
    )
    local targetZ = validatedCoordinate(args.z, WorldPing.MIN_Z, WorldPing.MAX_Z)

    if targetX == nil or targetY == nil or targetZ == nil then
        return nil
    end

    local anchorX = WorldPing.anchorForTile(args.anchorX, targetX)
    local anchorY = WorldPing.anchorForTile(args.anchorY, targetY)

    if anchorX == nil or anchorY == nil then
        return nil
    end

    local square = nil
    pcall(function()
        square = getCell():getGridSquare(targetX, targetY, targetZ)
    end)

    return {
        x = targetX,
        y = targetY,
        z = targetZ,
        anchorX = anchorX,
        anchorY = anchorY,
        square = square,
    }
end

local function targetIsWithinRequestDistance(player, target)
    local position = playerPosition(player)
    if position == nil or target == nil then
        return false
    end

    return WorldPing.distanceSquared(
        position.anchorX,
        position.anchorY,
        target.anchorX,
        target.anchorY
    ) <= WorldPing.MAX_TARGET_DISTANCE * WorldPing.MAX_TARGET_DISTANCE
end

local function countMatchingOnSquare(square, referenceItem)
    if square == nil or referenceItem == nil then
        return 1
    end

    local referenceType = WorldPing.getItemFullType(referenceItem)
    local referenceName = WorldPing.getItemDisplayName(referenceItem)
    local count = 0

    for _, entry in ipairs(WorldPing.collectSquareItems(
        square,
        WorldPing.MAX_CONTAINER_DEPTH,
        WorldPing.MAX_ITEMS_SCANNED
    )) do
        if WorldPing.getItemFullType(entry.item) == referenceType
            and WorldPing.getItemDisplayName(entry.item) == referenceName then
            count = count + 1
        end

        if count >= WorldPing.MAX_STACK_COUNT then
            break
        end
    end

    return math.max(1, count)
end

local function buildWorldResult(player, args)
    local target = validatedWorldTarget(args)

    if target == nil or not targetIsWithinRequestDistance(player, target) then
        return nil
    end

    local pingType, detail = WorldPing.classifySquareDetailed(target.square)

    return {
        target = target,
        pingType = pingType,
        detail = detail,
    }
end

local function buildBaitResult(player, args)
    local target = validatedWorldTarget(args)

    if target == nil or not targetIsWithinRequestDistance(player, target) then
        return nil
    end

    -- Unlike automatic context pings, F9 never scans the square for items,
    -- containers, characters, vehicles, or zombies.
    return {
        target = target,
        pingType = WorldPing.TYPE_BAIT,
        detail = "",
    }
end

local function buildItemResult(player, args)
    local sourceKind = tostring(args.sourceKind or "")
    local itemId = WorldPing.floorInteger(args.itemId, nil)
    if itemId ~= nil and itemId <= 0 then
        itemId = nil
    end

    local fullType = WorldPing.sanitizeDisplayText(
        args.itemFullType,
        "",
        WorldPing.MAX_ITEM_TYPE_LENGTH
    )

    if itemId == nil and fullType == "" then
        return nil
    end

    local requestedCount = WorldPing.clamp(
        WorldPing.floorInteger(args.requestedCount, 1),
        1,
        WorldPing.MAX_STACK_COUNT
    )
    local item = nil
    local matchedContainer = nil
    local sourceSquare = nil
    local target = nil

    if sourceKind == WorldPing.ITEM_SOURCE_PLAYER then
        local inventory = nil
        pcall(function()
            inventory = player:getInventory()
        end)

        item, matchedContainer = WorldPing.findItemInContainer(
            inventory,
            itemId,
            fullType,
            WorldPing.MAX_CONTAINER_DEPTH
        )
        target = playerPosition(player)
    elseif sourceKind == WorldPing.ITEM_SOURCE_WORLD then
        local requestedTarget = validatedWorldTarget(args)

        if requestedTarget == nil or not targetIsWithinRequestDistance(player, requestedTarget) then
            return nil
        end

        sourceSquare = requestedTarget.square
        item, matchedContainer = WorldPing.findItemOnSquare(
            sourceSquare,
            itemId,
            fullType
        )

        -- Once verified, anchor to the authoritative item's/container's square
        -- rather than trusting the client-provided center.
        local actualSquare = WorldPing.getItemWorldSquare(item, matchedContainer)
        target = squareCoordinates(actualSquare) or requestedTarget
    else
        return nil
    end

    if item == nil or target == nil then
        return nil
    end

    if sourceKind == WorldPing.ITEM_SOURCE_WORLD
        and not targetIsWithinRequestDistance(player, target) then
        return nil
    end

    local actualCount = matchedContainer ~= nil
        and WorldPing.countMatchingItems(matchedContainer, item)
        or countMatchingOnSquare(sourceSquare, item)
    local displayCount = math.min(requestedCount, math.max(1, actualCount))

    return {
        target = target,
        pingType = WorldPing.TYPE_LOOT,
        detail = WorldPing.formatItemDetail(item, displayCount),
    }
end

local function cooldownAllows(player, settings, now)
    local key = playerKey(player)
    local lastPingAt = WorldPing.Server.lastPingByPlayer[key]
    local cooldownMs = settings.pingCooldown * 1000

    if cooldownMs > 0 and lastPingAt ~= nil and now - lastPingAt < cooldownMs then
        return false, key
    end

    return true, key
end

local function manualBurstStateForKey(key)
    local state = WorldPing.Server.manualBurstByPlayer[key]

    if state == nil then
        state = {
            count = 0,
            lastAt = 0,
            blockedUntil = 0,
        }
        WorldPing.Server.manualBurstByPlayer[key] = state
    end

    return state
end

local function manualBurstAllows(player, now)
    local key = playerKey(player)
    local state = manualBurstStateForKey(key)

    if state.blockedUntil ~= nil and state.blockedUntil > now then
        return false, key
    end

    if state.blockedUntil ~= nil and state.blockedUntil ~= 0
        and now >= state.blockedUntil then
        state.count = 0
        state.lastAt = 0
        state.blockedUntil = 0
    end

    return true, key
end

local function noteManualBurstSent(key, now)
    local state = manualBurstStateForKey(key)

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

local function handlePingRequest(player, args)
    if player == nil or args == nil then
        return
    end

    local protocolVersion = WorldPing.floorInteger(args.v, nil)
    if protocolVersion ~= WorldPing.PROTOCOL_VERSION then
        return
    end

    local requestKind = tostring(args.requestKind or "")
    if requestKind ~= WorldPing.REQUEST_WORLD and requestKind ~= WorldPing.REQUEST_ITEM then
        return
    end

    local manualPingType = nil
    local baitPing = args.baitPing == true

    if args.manualPingType ~= nil then
        manualPingType = tostring(args.manualPingType)

        -- The server accepts only the four explicit wheel intents. Clients may
        -- not use this field to forge or bypass automatic context categories.
        if not WorldPing.isManualPingType(manualPingType) then
            return
        end

        -- Optional wheel modules register in shared Lua on both server and
        -- client. No wheel or a two-wheel conflict means manual requests are
        -- unavailable, while ordinary context pings remain unaffected.
        if not WorldPing.isPingWheelAvailable() then
            return
        end
    end

    -- The fixed Ctrl+F9 path is world-only and mutually exclusive with wheel pings.
    -- This guarantees that it never trusts or discloses an inventory item identity.
    if baitPing and (
        manualPingType ~= nil
        or requestKind ~= WorldPing.REQUEST_WORLD
    ) then
        return
    end

    local settings = WorldPing.Settings.read()
    local now = WorldPing.nowMs()

    cleanupCooldowns(now)

    local allowed = false
    local key = nil

    if manualPingType ~= nil then
        allowed, key = manualBurstAllows(player, now)
    else
        allowed, key = cooldownAllows(player, settings, now)
    end

    if not allowed then
        return
    end

    local result = nil

    if baitPing then
        result = buildBaitResult(player, args)
    elseif requestKind == WorldPing.REQUEST_ITEM then
        result = buildItemResult(player, args)
    else
        result = buildWorldResult(player, args)
    end

    if result == nil or result.target == nil then
        return
    end

    -- Target coordinates and inventory references remain server-authoritative.
    -- Wheel pings and the fixed Ctrl+F9 bait ping override only the final intent
    -- after the ordinary world target has passed validation.
    if manualPingType ~= nil then
        result.pingType = manualPingType
        result.detail = ""
    elseif baitPing then
        result.pingType = WorldPing.TYPE_BAIT
        result.detail = ""
    end

    local senderUsername = WorldPing.getPlayerUsername(player)
    local sequence = nextSequence()
    local packet = {
        v = WorldPing.PROTOCOL_VERSION,
        id = senderUsername .. ":" .. tostring(now) .. ":" .. tostring(sequence),
        x = result.target.x,
        y = result.target.y,
        z = result.target.z,
        anchorX = result.target.anchorX,
        anchorY = result.target.anchorY,
        pingType = result.pingType,
        detail = WorldPing.sanitizeDisplayText(
            result.detail,
            "",
            WorldPing.MAX_DETAIL_LENGTH
        ),
        senderName = WorldPing.getPlayerDisplayName(player),
        senderUsername = senderUsername,
    }

    if manualPingType ~= nil then
        noteManualBurstSent(key, now)
    else
        WorldPing.Server.lastPingByPlayer[key] = now
    end

    broadcastAcceptedPing(player, packet, settings)
end

local function onClientCommand(module, command, player, args)
    if module ~= WorldPing.NET_MODULE or command ~= WorldPing.COMMAND_REQUEST then
        return
    end

    handlePingRequest(player, args)
end

Events.OnClientCommand.Add(onClientCommand)
