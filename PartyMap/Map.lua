-- Draws the ticked party members' accepted quests on the world map. The local player's own quests already have
-- markers, from the game or Questie. A quest both players share only adds a colored diamond or ? to that marker,
-- and every other marker moves aside rather than cover one.
--
-- The markers live on PartyMap's own frame. They are not map pins and not Questie icons, so neither
-- Blizzard's map code nor Questie ever handles them.
local _, ns = ...
local Map = { dirty = true }
ns.Map = Map

local Quests, Sync, Needs = ns.Quests, ns.Sync, ns.Needs

local MAX_PINS = 500
local MERGE_DISTANCE = 12       -- screen pixels within which markers become one
local SAME_PLACE = 0.02         -- part of a map within which two players' positions are the same place
local NEAR_MARKER = 26          -- screen pixels within which an existing marker stands for the same place
local ANCHOR_CHECK = 0.5        -- seconds between checks for moved or new existing markers
local MAX_RADIUS = 14           -- the game's pin frames are larger than what they show
local SLOW_DRAW = 5             -- milliseconds after which drawing takes breaks, as during a zoom
-- Diamonds, because the game marks players with round dots. Widths include the outline.
-- Shared quests are the ones to do together, so they stand out.
local SHARED = 21               -- next to the player's own marker, one per party member on that quest
local SMALL = 13                  -- an objective of a quest the player does not share, and each member of a group
local BADGE_LEVEL = 2100        -- shared diamonds must stay visible between Questie's icons
local FRAME_LEVEL = 2012        -- above the map, below Questie's icons (2016 and up)
local MAX_TOOLTIP_QUESTS = 8
local OUTLINE = 3               -- how much wider the outline is than the color
local DIAMOND = "Interface\\AddOns\\PartyMap\\Diamond.tga"

local KINDS = {
    complete =  { order = 1, size = 18, radius = 12, icon = "Interface\\GossipFrame\\ActiveQuestIcon",    text = "Ready to turn in" },
    objective = { order = 2, size = 13, radius = 7, text = "In progress" },
    -- Where the player picks up the next quest on the way to one of a party member's.
    next =      { order = 3, size = 18, radius = 12, icon = "Interface\\GossipFrame\\AvailableQuestIcon", color = { 1, 0.82, 0 } },
}

local layer
local pins, usedPins = {}, 0
local lastMap, lastScale, lastWidth, lastHeight

---------------------------------------------------------------------------
-- Tooltip
---------------------------------------------------------------------------

local function stateText(quest)
    if quest.unknown then return "On this quest" end
    return KINDS[quest.ready and "complete" or "objective"].text
end

local function progressText(objective)
    if objective.done then return "done" end
    if objective.need then return objective.have .. "/" .. objective.need end
    return "not done"
end

local function addClickHint(pin, several)
    if pin.clickable then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(several and "Click for details, again for the next quest" or "Click for details", 0.6, 0.6, 0.6)
    end
end

local function showNextTooltip(pin)
    for i, entry in ipairs(pin.entries) do
        if i > 1 then GameTooltip:AddLine(" ") end
        GameTooltip:AddLine(Quests.GetName(entry.questId), Quests.GetColor(entry.questId))
        GameTooltip:AddLine("Do this first, for:", 0.6, 0.6, 0.6)
        for j, target in ipairs(entry.targets) do
            if j > MAX_TOOLTIP_QUESTS then
                GameTooltip:AddLine(("and %d more"):format(#entry.targets - MAX_TOOLTIP_QUESTS), 0.6, 0.6, 0.6)
                break
            end
            local color = target.member.color
            GameTooltip:AddDoubleLine(Quests.GetName(target.questId), target.member.name, 1, 1, 1, color[1], color[2], color[3])
        end
    end
    addClickHint(pin, #pin.entries > 1)
    GameTooltip:Show()
end

local function showTooltip(pin)
    GameTooltip:SetOwner(pin, "ANCHOR_RIGHT")
    if pin.entries[1].kind == "next" then return showNextTooltip(pin) end
    local quests, byId = {}, {}
    for _, entry in ipairs(pin.entries) do
        local quest = byId[entry.questId]
        if not quest then
            quest = { id = entry.questId, lines = {}, members = {} }
            byId[entry.questId] = quest
            quests[#quests + 1] = quest
        end
        if not quest.members[entry.member] then
            quest.members[entry.member] = true
            quest.lines[#quest.lines + 1] = entry
        end
    end
    for i, quest in ipairs(quests) do
        if i > MAX_TOOLTIP_QUESTS then
            GameTooltip:AddLine(("and %d more"):format(#quests - MAX_TOOLTIP_QUESTS), 0.6, 0.6, 0.6)
            break
        end
        if i > 1 then GameTooltip:AddLine(" ") end
        -- On a shared quest, the player's own progress comes first for comparison.
        local me = Sync.members[1]
        local mine = me.active and me.active[quest.id]
        if mine then
            table.insert(quest.lines, 1, { member = me, name = "You", quest = mine })
        end
        GameTooltip:AddLine(Quests.GetName(quest.id), Quests.GetColor(quest.id))
        for _, entry in ipairs(quest.lines) do
            local color = entry.member.color
            GameTooltip:AddDoubleLine(entry.name or entry.member.name, stateText(entry.quest),
                color[1], color[2], color[3], 1, 1, 1)
            for index, objective in ipairs(entry.quest.ready and {} or entry.quest.objectives) do
                local shade = objective.done and 0.5 or 0.9
                GameTooltip:AddDoubleLine("  " .. (objective.name or Quests.GetObjectiveName(quest.id, index)),
                    progressText(objective), shade, shade, shade, shade, shade, shade)
            end
        end
        for index, text in ipairs(not mine and me.color and Needs.Describe(quest.id) or {}) do
            GameTooltip:AddDoubleLine(index == 1 and "You" or " ", text, me.color[1], me.color[2], me.color[3], 1, 0.5, 0.4)
        end
    end
    addClickHint(pin, #quests > 1)
    GameTooltip:Show()
end

---------------------------------------------------------------------------
-- Clicks. They only show information and never touch the player's quests or the map. In particular they do
-- not open the quest log: on Forever that taints the map, and the game then blocks its own pins in combat.
---------------------------------------------------------------------------

local function insertLink(link)
    local insert = ChatFrameUtil and ChatFrameUtil.InsertLink or ChatEdit_InsertLink
    return insert and insert(link)
end

local function onClick(pin, button)
    if button ~= "LeftButton" or not pin.entries then return end
    local ids, seen = {}, {}
    for _, entry in ipairs(pin.entries) do
        if not seen[entry.questId] then
            seen[entry.questId] = true
            ids[#ids + 1] = entry.questId
        end
    end
    -- Several quests in one place take turns.
    local index = 1
    for i, id in ipairs(ids) do
        if id == pin.lastQuest then index = i % #ids + 1 end
    end
    local id = ids[index]
    -- Forever's quest links have level 0 and work for quests the player does not have.
    local target = ("quest:%d:0"):format(id)
    local link = ("|cffffff00|H%s|h[%s]|h|r"):format(target, Quests.GetName(id))
    if IsModifiedClick("CHATLINK") then
        insertLink(link) -- does nothing unless the player is typing a message
        return
    end
    pin.lastQuest = id
    SetItemRef(target, link, "LeftButton", DEFAULT_CHAT_FRAME)
end

-- Right clicks must keep zooming the map out. The game allows this setting only outside combat, so a marker
-- first made during combat can be hovered at once and clicked after the fight.
local function enableClicks(pin)
    if pin.clickable or InCombatLockdown() then return end
    -- Without it a marker would swallow the right click, so then it stays hover only.
    if not pcall(pin.SetPassThroughButtons, pin, "RightButton") then return end
    pin:SetMouseClickEnabled(true)
    pin.clickable = true
end

ns.On("PLAYER_REGEN_ENABLED", function()
    for _, pin in ipairs(pins) do enableClicks(pin) end
end)

---------------------------------------------------------------------------
-- Pins
---------------------------------------------------------------------------

local function createPin()
    local pin = CreateFrame("Frame", nil, layer)
    pin.border = pin:CreateTexture(nil, "BACKGROUND")
    pin.border:SetTexture(DIAMOND)
    pin.border:SetVertexColor(0, 0, 0, 0.9)
    pin.border:SetPoint("CENTER")
    pin.border:SetSize(SMALL, SMALL)
    pin.diamond = pin:CreateTexture(nil, "BORDER")
    pin.diamond:SetTexture(DIAMOND)
    pin.diamond:SetPoint("CENTER")
    pin.diamond:SetSize(SMALL - OUTLINE, SMALL - OUTLINE)
    pin.icon = pin:CreateTexture(nil, "ARTWORK")
    pin.icon:SetAllPoints()
    pin.icon:SetDesaturated(true) -- so it takes the player's color
    pin.dots = {}
    pin:SetScript("OnEnter", ns.Guard(showTooltip))
    pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
    pin:SetScript("OnMouseUp", ns.Guard(onClick))
    pin:EnableMouse(true)
    pin:SetMouseClickEnabled(false)
    pin:SetMouseMotionEnabled(true)
    enableClicks(pin)
    return pin
end

-- A diamond while the quest is in progress, a ? once it is ready to turn in, like the larger markers.
local function setDot(pin, index, color, ready)
    local dot = pin.dots[index]
    if not dot then
        dot = pin:CreateTexture(nil, "OVERLAY", nil, 1)
        dot.border = pin:CreateTexture(nil, "OVERLAY", nil, 0)
        dot.border:SetTexture(DIAMOND)
        dot.border:SetVertexColor(0, 0, 0, 1)
        dot.border:SetPoint("CENTER", dot)
        pin.dots[index] = dot
    end
    local size = pin.isBadge and SHARED or SMALL
    dot:SetTexture(ready and KINDS.complete.icon or DIAMOND)
    dot:SetDesaturated(ready)
    dot:SetSize(ready and size or size - OUTLINE, ready and size or size - OUTLINE)
    dot.border:SetSize(size, size)
    dot:ClearAllPoints()
    local x = (index - (pin.dotCount + 1) / 2) * size
    if pin.isBadge then dot:SetPoint("CENTER", x, 0) else dot:SetPoint("TOP", pin, "BOTTOM", x, 0) end
    dot.border:SetShown(not ready) -- the ? has its own outline
    dot:SetVertexColor(color[1], color[2], color[3], 1)
    dot:Show()
end

-- One symbol per player. A player with both finished and unfinished quests there gets one of each.
local function getSymbols(cluster)
    local symbols, seen = {}, { [true] = {}, [false] = {} }
    for _, entry in ipairs(cluster.entries) do
        local ready = entry.quest.ready == true
        if not seen[ready][entry.member] then
            seen[ready][entry.member] = true
            symbols[#symbols + 1] = { color = entry.member.color, ready = ready }
        end
    end
    return symbols
end

-- A badge is only the row of symbols, next to an existing marker for the same quest.
local function showPin(cluster, scale, isBadge)
    usedPins = usedPins + 1
    local pin = pins[usedPins]
    if not pin then
        pin = createPin()
        pins[usedPins] = pin
    end
    local first = cluster.entries[1]
    local kind, color = KINDS[first.kind], KINDS[first.kind].color or first.member.color
    local isObjective = first.kind == "objective"
    if pin.entries ~= cluster.entries then pin.lastQuest = pin.key == cluster.key and pin.lastQuest or nil end
    pin.entries, pin.key, pin.isBadge = cluster.entries, cluster.key, isBadge
    pin:SetFixedFrameLevel(false)
    pin:SetFrameLevel(isBadge and BADGE_LEVEL or FRAME_LEVEL)
    pin:SetFixedFrameLevel(true)
    pin:SetScale(1 / scale) -- the same size on screen at every zoom level
    pin:ClearAllPoints()
    pin:SetPoint("CENTER", layer, "TOPLEFT", cluster.x, -cluster.y)

    -- ! and ? take the player's color. An objective is a diamond of that color.
    if isObjective then
        pin.diamond:SetVertexColor(color[1], color[2], color[3], 1)
    else
        pin.icon:SetTexture(kind.icon)
        pin.icon:SetVertexColor(color[1], color[2], color[3], 1)
    end
    pin.icon:SetShown(not isObjective and not isBadge)
    pin.diamond:SetShown(isObjective and not isBadge)
    pin.border:SetShown(isObjective and not isBadge)

    -- With several players in one place, a row of symbols shows whose quests they are.
    local symbols = getSymbols(cluster)
    pin.dotCount = (isBadge or #symbols > 1) and #symbols or 0
    if isBadge then pin:SetSize(#symbols * SHARED, SHARED) else pin:SetSize(kind.size, kind.size) end
    for i = 1, pin.dotCount do setDot(pin, i, symbols[i].color, symbols[i].ready) end
    for i = pin.dotCount + 1, #pin.dots do
        pin.dots[i]:Hide()
        pin.dots[i].border:Hide()
    end
    pin:Show()
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

-- Calls visit(member, kind, questId, point, quest, isCommon) for everything that should be on the map.
-- Without PartyMap on their side only the place of the player's own step is known, so a quest in common is
-- drawn there, whatever step they are at. The tooltip says how far they are.
local function eachMarker(visit)
    local mine = Sync.members[1] and Sync.members[1].active or {}
    for _, member in ipairs(Sync.members) do
        if not member.isSelf and member.online and ns.IsShown(member) then
            local quests, isCommon = Sync.GetQuests(member)
            for id, quest in pairs(quests) do
                local step = isCommon and mine[id] or quest
                for _, point in ipairs(quest.points) do
                    visit(member, step.ready and "complete" or "objective", id, point, quest, isCommon)
                end
            end
        end
    end
end

-- Where one map lies on another, such as a zone on its continent. Never changes, so it is kept.
local rects = {}
local function getRect(map, viewed)
    local key = map .. ":" .. viewed
    if rects[key] == nil then
        local ok, left, right, top, bottom = pcall(C_Map.GetMapRectOnMap, map, viewed)
        local valid = ok and left and right and top and bottom and right > left and bottom > top
        rects[key] = valid and { left, right, top, bottom } or false
    end
    return rects[key]
end

local function project(point, viewed)
    if point.map == viewed then return point.x, point.y end
    local rect = getRect(point.map, viewed)
    if not rect then return nil end
    local x, y = rect[1] + (rect[2] - rect[1]) * point.x, rect[3] + (rect[4] - rect[3]) * point.y
    if x >= 0 and x <= 1 and y >= 0 and y <= 1 then return x, y end
end

local function collect(mapId, width, height)
    local entries = {}
    eachMarker(function(member, kind, questId, point, quest, isCommon)
        local x, y = project(point, mapId)
        if x then
            entries[#entries + 1] = { x = x * width, y = y * height, member = member, kind = kind,
                questId = questId, point = point, quest = quest, isCommon = isCommon, order = KINDS[kind].order }
        end
    end)
    table.sort(entries, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        if a.member.slot ~= b.member.slot then return a.member.slot < b.member.slot end
        if a.questId ~= b.questId then return a.questId < b.questId end
        if a.x ~= b.x then return a.x < b.x end
        return a.y < b.y
    end)
    return entries
end

-- Where to pick up the next quest on the way to those of the party members' quests that the player cannot take yet.
-- One marker per quest, however many it leads to.
local function collectNext(mapId, width, height)
    local me, entries, byQuest = Sync.members[1], {}, {}
    for _, member in ipairs(me and me.active and Sync.members or {}) do
        local quests, isCommon = Sync.GetQuests(member)
        if not member.isSelf and member.online and ns.IsShown(member) and not isCommon then
            for id in pairs(quests) do
                local need = not me.active[id] and Needs.Get(id)
                if need and need.start then
                    local entry = byQuest[need.next]
                    local x, y
                    if not entry then x, y = project(need.start, mapId) end
                    if x then
                        entry = { x = x * width, y = y * height, member = me, kind = "next", questId = need.next, quest = {}, targets = {} }
                        byQuest[need.next] = entry
                        entries[#entries + 1] = entry
                    end
                    if entry then table.insert(entry.targets, { member = member, questId = id }) end
                end
            end
        end
    end
    table.sort(entries, function(a, b) return a.questId < b.questId end)
    for _, entry in ipairs(entries) do
        table.sort(entry.targets, function(a, b)
            if a.member.slot ~= b.member.slot then return a.member.slot < b.member.slot end
            return a.questId < b.questId
        end)
    end
    return entries
end

-- Joins entries that would overlap. The most important one decides the marker's icon.
local function cluster(entries)
    local clusters, grid = {}, {}
    local size = MERGE_DISTANCE
    for _, entry in ipairs(entries) do
        local column, row, target = math.floor(entry.x / size), math.floor(entry.y / size), nil
        for c = column - 1, column + 1 do
            for r = row - 1, row + 1 do
                for _, candidate in ipairs(grid[c * 100000 + r] or {}) do
                    local dx, dy = candidate.x - entry.x, candidate.y - entry.y
                    if not target and dx * dx + dy * dy < size * size then target = candidate end
                end
            end
        end
        if target then
            target.entries[#target.entries + 1] = entry
        elseif #clusters < MAX_PINS then
            target = { x = entry.x, y = entry.y, entries = { entry }, key = entry.kind .. entry.questId .. ":" .. #clusters }
            clusters[#clusters + 1] = target
            local cell = column * 100000 + row
            grid[cell] = grid[cell] or {}
            table.insert(grid[cell], target)
        end
    end
    return clusters
end

---------------------------------------------------------------------------
-- Existing markers: Questie's icons and the game's own quest pins. PartyMap only looks at them.
---------------------------------------------------------------------------

-- Returns the center and radius in screen pixels from the map's top left corner.
local function measure(frame, canvas, scale)
    local x, y = frame:GetCenter()
    local size, own = frame:GetWidth(), frame:GetEffectiveScale()
    local left, top, base = canvas:GetLeft(), canvas:GetTop(), canvas:GetEffectiveScale()
    if ns.IsSecret(x) or ns.IsSecret(size) or ns.IsSecret(own) or ns.IsSecret(left) or not x or not left then return nil end
    local pixel = base / scale
    return (x * own - left * base) / pixel, (top * base - y * own) / pixel, math.min(size * own / pixel / 2, MAX_RADIUS)
end

local function findAnchors()
    local anchors, checksum = {}, 0
    local canvas = WorldMapFrame:GetCanvas()
    local width, height = lastWidth * lastScale, lastHeight * lastScale
    local function add(frame, questId, kind)
        local x, y, radius = measure(frame, canvas, lastScale)
        if not x or x < 0 or y < 0 or x > width or y > height then return end
        anchors[#anchors + 1] = { x = x, y = y, radius = radius, questId = questId, kind = kind }
        checksum = checksum + math.floor(x) * 7 + math.floor(y) * 13 + (questId or 0) * (kind and KINDS[kind].order or 5)
    end

    local questie = ns.questieReady and ns.Module("QuestieMap")
    local function addIcon(name)
        local frame = type(name) == "string" and _G[name] or name
        local data = type(frame) == "table" and frame.data
        if not data or frame.miniMapIcon or not frame:IsVisible() then return end
        local kind = data.Type == "complete" and "complete" or "objective"
        local forParty = data.ObjectiveData and data.ObjectiveData.IsPartyObjective
        local isQuest = data.Type ~= "manual" and data.Type ~= "available" and not forParty -- the others only take up space
        add(frame, isQuest and data.Id or nil, isQuest and kind or nil)
    end
    for _, names in pairs(questie and questie.questIdFrames or {}) do
        for _, name in pairs(names) do addIcon(name) end
    end
    for _, group in pairs(questie and questie.manualFrames or {}) do
        for _, names in pairs(group) do
            for _, name in pairs(names) do addIcon(name) end
        end
    end

    if WorldMapFrame.EnumeratePinsByTemplate then
        local active = Sync.members[1] and Sync.members[1].active or {}
        for pin in WorldMapFrame:EnumeratePinsByTemplate("QuestPinTemplate") do
            local id = pin.GetQuestID and pin:GetQuestID() or pin.questID
            if pin:IsVisible() and not ns.IsSecret(id) then
                local quest = id and active[id]
                add(pin, quest and id, quest and (quest.ready and "complete" or "objective") or nil)
            end
        end
        for pin in WorldMapFrame:EnumeratePinsByTemplate("QuestOfferPinTemplate") do -- the game's own !
            if pin:IsVisible() then add(pin) end
        end
    end
    return anchors, #anchors .. ":" .. checksum
end

-- An addon update may change how these markers work. Then PartyMap's markers still appear, unadjusted.
local function getAnchors()
    local anchors, checksum = ns.Try(findAnchors)
    return anchors or {}, checksum or ""
end

---------------------------------------------------------------------------
-- Shared quests
---------------------------------------------------------------------------

-- True if the local player is at the same step: everything the member still needs, they need too.
local function sameStep(entry, me)
    local mine, theirs = me.active and me.active[entry.questId], entry.quest
    if not mine or mine.ready ~= theirs.ready then return false end
    if theirs.ready then return true end
    for i, objective in ipairs(theirs.objectives) do
        if not objective.done and (not mine.objectives[i] or mine.objectives[i].done) then return false end
    end
    return true
end

local function samePlace(entry, me)
    for _, point in ipairs(me.active[entry.questId].points) do
        if point.map == entry.point.map and math.abs(point.x - entry.point.x) < SAME_PLACE
            and math.abs(point.y - entry.point.y) < SAME_PLACE then return true end
    end
    return false
end

-- Splits off the entries that an existing marker already represents, and moves them onto that marker.
local function splitShared(entries, anchors)
    local me, byQuest = Sync.members[1], {}
    for _, anchor in ipairs(anchors) do
        if anchor.questId then
            local key = anchor.kind .. anchor.questId
            byQuest[key] = byQuest[key] or {}
            table.insert(byQuest[key], anchor)
        end
    end
    local separate, shared = {}, {}
    for _, entry in ipairs(entries) do
        local nearest, distance
        for _, anchor in ipairs(byQuest[entry.kind .. entry.questId] or {}) do
            local d = (anchor.x - entry.x) ^ 2 + (anchor.y - entry.y) ^ 2
            if not distance or d < distance then nearest, distance = anchor, d end
        end
        if nearest and (entry.isCommon or sameStep(entry, me) and (distance <= NEAR_MARKER ^ 2 or samePlace(entry, me))) then
            entry.x, entry.y, entry.radius = nearest.x, nearest.y, nearest.radius
            shared[#shared + 1] = entry
        elseif not entry.isCommon or entry.quest.ready == (entry.kind == "complete") then
            -- On its own, a marker would say that they have to be here. For a quest in common at another step that is not known.
            separate[#separate + 1] = entry
        end
    end
    return separate, shared
end

---------------------------------------------------------------------------
-- Free space
---------------------------------------------------------------------------

local CELL = 40
local RINGS, DIRECTIONS = { 14, 20, 27, 35, 44, 54 }, 12

local function newSpace(anchors, width, height)
    local grid, space = {}, {}
    function space.Add(x, y, radius)
        local cell = math.floor(x / CELL) * 100000 + math.floor(y / CELL)
        grid[cell] = grid[cell] or {}
        table.insert(grid[cell], { x = x, y = y, radius = radius })
    end
    -- The gap to the nearest marker. Negative means they overlap. Stops early once it is no better than floor.
    local function gap(x, y, radius, floor)
        local column, row, smallest = math.floor(x / CELL), math.floor(y / CELL), CELL
        for c = column - 1, column + 1 do
            for r = row - 1, row + 1 do
                for _, other in ipairs(grid[c * 100000 + r] or {}) do
                    local distance = math.sqrt((x - other.x) ^ 2 + (y - other.y) ^ 2) - radius - other.radius
                    if distance < smallest then
                        smallest = distance
                        if floor and smallest <= floor then return smallest end
                    end
                end
            end
        end
        return smallest
    end
    -- The nearest free place, or the least crowded one if everything nearby is taken.
    function space.Find(x, y, radius)
        local best = gap(x, y, radius)
        if best >= 0 then return x, y end
        local bestX, bestY = x, y
        for _, ring in ipairs(RINGS) do
            for direction = 0, DIRECTIONS - 1 do
                local angle = (direction - 1) * 2 * math.pi / DIRECTIONS
                local tryX, tryY = x + ring * math.cos(angle), y + ring * math.sin(angle)
                if tryX >= radius and tryY >= radius and tryX <= width - radius and tryY <= height - radius then
                    local free = gap(tryX, tryY, radius, best)
                    if free > best then best, bestX, bestY = free, tryX, tryY end
                    if best >= 0 then return bestX, bestY end
                end
            end
        end
        return bestX, bestY
    end
    -- Puts a row of shared diamonds directly next to a marker, on the first free side: below, right, left or above.
    function space.Attach(x, y, markerRadius, count)
        local radius, half = SHARED / 2, count * SHARED / 2
        local down, across = markerRadius + radius, markerRadius + half
        local best, bestX, bestY
        for _, side in ipairs({ { 0, down }, { across, 0 }, { -across, 0 }, { 0, -down } }) do
            local tryX, tryY = x + side[1], y + side[2]
            if tryX >= half and tryY >= radius and tryX <= width - half and tryY <= height - radius then
                local free = CELL
                for i = 1, count do free = math.min(free, gap(tryX - half + (i - 0.5) * SHARED, tryY, radius)) end
                if not best or free > best + 0.1 then best, bestX, bestY = free, tryX, tryY end
                if best > -0.1 then break end -- it touches its own marker, so the gap is never more than zero
            end
        end
        bestX, bestY = bestX or x, bestY or y + down
        for i = 1, count do space.Add(bestX - half + (i - 0.5) * SHARED, bestY, radius) end
        return bestX, bestY
    end
    for _, anchor in ipairs(anchors) do space.Add(anchor.x, anchor.y, anchor.radius) end
    return space
end

Map.stats = { draws = 0, slowest = 0, pins = 0, shared = 0, moved = 0, existing = 0 }
local lastChecksum, nextCheck, nextDraw = "", 0, 0
local hasEntries = false -- also true if they all wait for a marker of the game

function Map.Draw()
    local started = debugprofilestop()
    Map.dirty = false
    local previous = usedPins
    usedPins = 0
    local stats = Map.stats
    stats.shared, stats.moved, stats.existing = 0, 0, 0
    local width, height = (lastWidth or 0) * (lastScale or 1), (lastHeight or 0) * (lastScale or 1)
    local entries = lastMap and collect(lastMap, width, height) or {}
    local following = lastMap and collectNext(lastMap, width, height) or {}
    hasEntries = entries[1] ~= nil or following[1] ~= nil
    if hasEntries then
        local anchors, separate, shared
        anchors, lastChecksum = getAnchors()
        separate, shared = splitShared(entries, anchors)
        stats.existing = #anchors
        local space = newSpace(anchors, width, height)
        for _, item in ipairs(cluster(shared)) do
            item.x, item.y = space.Attach(item.x, item.y, item.entries[1].radius, #getSymbols(item))
            showPin(item, lastScale, true)
            stats.shared = stats.shared + 1
        end
        local markers = cluster(separate)
        for _, item in ipairs(cluster(following)) do markers[#markers + 1] = item end -- last, so they give way
        for _, item in ipairs(markers) do
            local radius = KINDS[item.entries[1].kind].radius
            local x, y = space.Find(item.x, item.y, radius)
            if x ~= item.x or y ~= item.y then stats.moved = stats.moved + 1 end
            item.x, item.y = x, y
            space.Add(x, y, radius)
            showPin(item, lastScale)
        end
    end
    for i = usedPins + 1, previous do
        if GameTooltip:IsOwned(pins[i]) then GameTooltip:Hide() end
        pins[i]:Hide()
        pins[i].entries = nil
    end
    -- An open tooltip follows the new data.
    for i = 1, usedPins do
        if GameTooltip:IsOwned(pins[i]) then showTooltip(pins[i]) end
    end
    stats.draws, stats.pins = stats.draws + 1, usedPins
    local cost = debugprofilestop() - started
    stats.slowest = math.max(stats.slowest, cost)
    nextDraw = GetTime() + (cost > SLOW_DRAW and cost * 10 / 1000 or 0) -- at most a tenth of the time
end

-- Runs only while the world map is open.
local function onUpdate()
    local canvas = WorldMapFrame:GetCanvas()
    local map, scale = WorldMapFrame:GetMapID(), WorldMapFrame:GetCanvasScale()
    local width, height = canvas:GetSize()
    if not map or not scale or scale <= 0 or width <= 0 then return end
    if map ~= lastMap then ns.Panel.Update() end -- its zone button counts the quests on this map
    if map ~= lastMap or scale ~= lastScale or width ~= lastWidth or height ~= lastHeight then
        lastMap, lastScale, lastWidth, lastHeight = map, scale, width, height
        Map.dirty = true
    end
    -- Questie adds its icons over several frames, and the game can move its pins at any time.
    if not Map.dirty and hasEntries and GetTime() >= nextCheck then
        nextCheck = GetTime() + ANCHOR_CHECK
        local _, checksum = getAnchors()
        Map.dirty = checksum ~= lastChecksum
    end
    if Map.dirty and GetTime() >= nextDraw then Map.Draw() end
end

function Map.Create()
    layer = CreateFrame("Frame", nil, WorldMapFrame:GetCanvas())
    layer:SetAllPoints()
    layer:SetScript("OnUpdate", ns.Guard(onUpdate))
end
