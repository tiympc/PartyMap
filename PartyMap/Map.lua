-- Draws the ticked players' quests on the world map.
--
-- The markers live on PartyMap's own frame. They are not map pins and not Questie icons, so neither
-- Blizzard's map code nor Questie ever handles them.
local _, ns = ...
local Map = { dirty = true }
ns.Map = Map

local Quests, Sync = ns.Quests, ns.Sync

local MAX_PINS = 500
local MERGE_DISTANCE = 12       -- screen pixels within which markers become one
local OFFSET = 5                -- keeps the game's own quest marker visible underneath
local FRAME_LEVEL = 2012        -- above the map, below Questie's icons (2016 and up)
local MAX_TOOLTIP_QUESTS = 8
local CIRCLE = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"

local KINDS = {
    complete =  { order = 1, size = 18, icon = "Interface\\GossipFrame\\ActiveQuestIcon",    text = "Ready to turn in" },
    available = { order = 2, size = 18, icon = "Interface\\GossipFrame\\AvailableQuestIcon", text = "Available" },
    objective = { order = 3, size = 11, text = "In progress" },
}

local layer
local pins, usedPins = {}, 0
local lastMap, lastScale, lastWidth, lastHeight

---------------------------------------------------------------------------
-- Tooltip
---------------------------------------------------------------------------

local function progressText(objective)
    if objective.done then return "done" end
    if objective.need then return objective.have .. "/" .. objective.need end
    return "not done"
end

local function showTooltip(pin)
    GameTooltip:SetOwner(pin, "ANCHOR_RIGHT")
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
        GameTooltip:AddLine(Quests.GetName(quest.id), 1, 0.82, 0)
        for _, entry in ipairs(quest.lines) do
            local color = entry.member.color
            GameTooltip:AddDoubleLine(entry.member.name, KINDS[entry.kind].text,
                color[1], color[2], color[3], 1, 1, 1)
            local active = entry.kind == "objective" and entry.member.active and entry.member.active[quest.id]
            for index, objective in ipairs(active and active.objectives or {}) do
                local shade = objective.done and 0.5 or 0.9
                GameTooltip:AddDoubleLine("  " .. Quests.GetObjectiveName(quest.id, index),
                    progressText(objective), shade, shade, shade, shade, shade, shade)
            end
        end
    end
    GameTooltip:Show()
end

---------------------------------------------------------------------------
-- Pins
---------------------------------------------------------------------------

local function createPin()
    local pin = CreateFrame("Frame", nil, layer)
    pin:SetFrameLevel(FRAME_LEVEL)
    pin:SetFixedFrameLevel(true)
    pin.border = pin:CreateTexture(nil, "BACKGROUND")
    pin.border:SetTexture(CIRCLE)
    pin.border:SetVertexColor(0, 0, 0, 0.9)
    pin.border:SetPoint("TOPLEFT", -3, 3)
    pin.border:SetPoint("BOTTOMRIGHT", 3, -3)
    pin.disc = pin:CreateTexture(nil, "BORDER")
    pin.disc:SetTexture(CIRCLE)
    pin.disc:SetPoint("TOPLEFT", -2, 2)
    pin.disc:SetPoint("BOTTOMRIGHT", 2, -2)
    pin.icon = pin:CreateTexture(nil, "ARTWORK")
    pin.icon:SetAllPoints()
    pin.icon:SetDesaturated(true) -- so it takes the player's color
    pin.dots = {}
    pin:SetScript("OnEnter", ns.Guard(showTooltip))
    pin:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- Hover only. Clicks and drags must keep reaching the map.
    pin:EnableMouse(true)
    pin:SetMouseClickEnabled(false)
    pin:SetMouseMotionEnabled(true)
    return pin
end

local function setDot(pin, index, color)
    local dot = pin.dots[index]
    if not dot then
        dot = pin:CreateTexture(nil, "OVERLAY")
        dot:SetTexture(CIRCLE)
        dot:SetSize(6, 6)
        pin.dots[index] = dot
    end
    dot:ClearAllPoints()
    dot:SetPoint("TOP", pin, "BOTTOM", (index - (pin.dotCount + 1) / 2) * 6, 0)
    dot:SetVertexColor(color[1], color[2], color[3], 1)
    dot:Show()
end

local function showPin(cluster, scale)
    usedPins = usedPins + 1
    local pin = pins[usedPins]
    if not pin then
        pin = createPin()
        pins[usedPins] = pin
    end
    local first = cluster.entries[1]
    local kind, color = KINDS[first.kind], first.member.color
    local isObjective = first.kind == "objective"
    pin.entries = cluster.entries
    pin:SetSize(kind.size, kind.size)
    pin:SetScale(1 / scale) -- the same size on screen at every zoom level
    pin:ClearAllPoints()
    pin:SetPoint("CENTER", layer, "TOPLEFT", cluster.x + OFFSET, -cluster.y + OFFSET)

    -- ! and ? take the player's color. An objective is a disc of that color.
    if isObjective then
        pin.disc:SetVertexColor(color[1], color[2], color[3], 1)
    else
        pin.icon:SetTexture(kind.icon)
        pin.icon:SetVertexColor(color[1], color[2], color[3], 1)
    end
    pin.icon:SetShown(not isObjective)
    pin.disc:SetShown(isObjective)
    pin.border:SetShown(isObjective)

    -- With several players in one place, a row of dots shows whose quests they are.
    local members, seen = {}, {}
    for _, entry in ipairs(cluster.entries) do
        if not seen[entry.member] then
            seen[entry.member] = true
            members[#members + 1] = entry.member
        end
    end
    pin.dotCount = #members > 1 and #members or 0
    for i = 1, pin.dotCount do setDot(pin, i, members[i].color) end
    for i = pin.dotCount + 1, #pin.dots do pin.dots[i]:Hide() end
    pin:Show()
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

-- Calls visit(member, kind, questId, point) for everything that should be on the map.
local function eachMarker(visit)
    for _, member in ipairs(Sync.members) do
        if member.online and ns.IsShown(member) then
            for id, quest in pairs(member.active or {}) do
                for _, point in ipairs(quest.points) do
                    visit(member, quest.ready and "complete" or "objective", id, point)
                end
            end
            for id, point in pairs(member.available or {}) do
                if not (member.active and member.active[id]) then visit(member, "available", id, point) end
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
    eachMarker(function(member, kind, questId, point)
        local x, y = project(point, mapId)
        if x then
            entries[#entries + 1] = { x = x * width, y = y * height, member = member, kind = kind,
                questId = questId, order = KINDS[kind].order }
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
            target = { x = entry.x, y = entry.y, entries = { entry } }
            clusters[#clusters + 1] = target
            local cell = column * 100000 + row
            grid[cell] = grid[cell] or {}
            table.insert(grid[cell], target)
        end
    end
    return clusters
end

Map.stats = { draws = 0, slowest = 0, pins = 0 }

function Map.Draw()
    local started = debugprofilestop()
    Map.dirty = false
    local previous = usedPins
    usedPins = 0
    if lastMap then
        for _, item in ipairs(cluster(collect(lastMap, lastWidth * lastScale, lastHeight * lastScale))) do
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
    local stats = Map.stats
    stats.draws, stats.pins = stats.draws + 1, usedPins
    stats.slowest = math.max(stats.slowest, debugprofilestop() - started)
end

-- Runs only while the world map is open.
local function onUpdate()
    local canvas = WorldMapFrame:GetCanvas()
    local map, scale = WorldMapFrame:GetMapID(), WorldMapFrame:GetCanvasScale()
    local width, height = canvas:GetSize()
    if not map or not scale or scale <= 0 or width <= 0 then return end
    if map ~= lastMap then Quests.RequestMap(map) end
    if map ~= lastMap or scale ~= lastScale or width ~= lastWidth or height ~= lastHeight then
        lastMap, lastScale, lastWidth, lastHeight = map, scale, width, height
        Map.dirty = true
    end
    if Map.dirty then Map.Draw() end
end

function Map.Create()
    layer = CreateFrame("Frame", nil, WorldMapFrame:GetCanvas())
    layer:SetAllPoints()
    layer:SetScript("OnUpdate", ns.Guard(onUpdate))
end
