-- Reads the local player's quests and where they are, from the game itself.
-- A point is { map = uiMapID, x = 0..1, y = 0..1 }. Points travel with the quests, so a player only
-- needs PartyMap to see everyone else's.
local _, ns = ...
local Quests = {}
ns.Quests = Quests

local SCAN_AGE = 15        -- seconds before positions are read again without any event
local SCAN_GAP = 1         -- seconds between two reads, however many events arrive
local LOOKUP_BUDGET = 5    -- milliseconds per call for reading Questie's database

local function plain(value)
    if ns.IsSecret(value) then return nil end
    return value
end

---------------------------------------------------------------------------
-- Positions from the game
---------------------------------------------------------------------------

local zones
local scan, outdated = { active = {}, available = {}, at = -math.huge }, true
Quests.stats = { scans = 0, slowest = 0, zones = 0 }

-- Every zone below the world map. The list never changes, so it is read once.
local function getZones()
    if zones then return zones end
    local root = plain(ns.Try(C_Map.GetBestMapForUnit, "player")) or plain(ns.Try(C_Map.GetFallbackWorldMapID))
    for _ = 1, 10 do
        local info = root and ns.Try(C_Map.GetMapInfo, root)
        if not info or not info.parentMapID or info.parentMapID == 0 then break end
        root = info.parentMapID
    end
    local children = root and ns.Try(C_Map.GetMapChildrenInfo, root, Enum.UIMapType.Zone, true)
    if type(children) ~= "table" or not children[1] then return {} end
    zones = {}
    for _, info in ipairs(children) do zones[#zones + 1] = info.mapID end
    Quests.stats.zones = #zones
    return zones
end

local function toPoint(map, entry)
    local x, y = plain(entry.x), plain(entry.y)
    if type(x) ~= "number" or type(y) ~= "number" or x < 0 or x > 1 or y < 0 or y > 1 then return nil end
    if x == 0 and y == 0 then return nil end -- the game's way of saying it has no position
    return { map = map, x = x, y = y }
end

local function offered(id)
    return id and not plain(ns.Try(C_QuestLog.IsOnQuest, id)) and not plain(ns.Try(C_QuestLog.IsQuestFlaggedCompleted, id))
end

-- Reads all zones at once. Anything the game marks as a quest start is available to this player.
function Quests.Scan()
    if GetTime() - scan.at < (outdated and SCAN_GAP or SCAN_AGE) then return scan end
    outdated = false
    local started = debugprofilestop()
    local active, available = {}, {}
    for _, map in ipairs(getZones()) do
        for _, entry in ipairs(ns.Try(C_QuestLog.GetQuestsOnMap, map) or {}) do
            local id, point = plain(entry.questID), toPoint(map, entry)
            -- A zone can also list quests of its neighbors. Each is read from its own zone.
            if id and point and (not entry.mapID or entry.mapID == map) then
                if entry.isQuestStart then
                    if offered(id) then available[id] = available[id] or point end
                elseif not entry.isMapIndicatorQuest then
                    active[id] = active[id] or {}
                    table.insert(active[id], point)
                end
            end
        end
        for _, entry in ipairs(C_QuestLine and ns.Try(C_QuestLine.GetAvailableQuestLines, map) or {}) do
            local id, point = plain(entry.questID), toPoint(map, entry)
            if point and not entry.isHidden and not entry.inProgress and offered(id) then
                available[id] = available[id] or point
            end
        end
    end
    scan = { active = active, available = available, at = GetTime() }
    local stats = Quests.stats
    stats.scans, stats.slowest = stats.scans + 1, math.max(stats.slowest, debugprofilestop() - started)
    return scan
end

function Quests.Invalidate()
    outdated = true
end

-- The game loads a zone's available quests only on request, and answers with QUESTLINE_UPDATE.
local requested = {}
function Quests.RequestMap(map)
    if not map or requested[map] or not C_QuestLine then return end
    requested[map] = true
    ns.Try(C_QuestLine.RequestQuestLinesForMap, map)
end

---------------------------------------------------------------------------
-- The local player's quests
---------------------------------------------------------------------------

-- During a loading screen the client reports every quest without objectives, which looks like ready.
local loading = false
ns.On("PLAYER_LEAVING_WORLD", function() loading = true end)
ns.On("PLAYER_ENTERING_WORLD", function() loading = false end)

-- Returns nil while the client cannot answer, so a loading screen is never shared as a changed log.
function Quests.GetActive()
    if loading then return nil end
    local log = C_QuestLog
    local count = plain(ns.Try(log.GetNumQuestLogEntries))
    if type(count) ~= "number" then return nil end
    local quests = {}
    for index = 1, count do
        local info = ns.Try(log.GetInfo, index)
        local id = info and not info.isHeader and not info.isHidden and plain(info.questID)
        if id and id > 0 and not plain(ns.Try(log.IsFailed, id)) then
            local rows = ns.Try(log.GetQuestObjectives, id)
            if type(rows) ~= "table" then return nil end
            local ready = plain(ns.Try(log.IsComplete, id)) == true or plain(ns.Try(log.ReadyForTurnIn, id)) == true
            local objectives = {}
            for i, row in ipairs(rows) do
                local have, need = plain(row.numFulfilled), plain(row.numRequired)
                objectives[i] = {
                    have = have, need = need,
                    -- Forever can report 1/1 on an object before it is used. Only its finished flag counts.
                    done = plain(row.finished) == true,
                }
                if row.type == "object" and have == 1 and need == 1 and not objectives[i].done then
                    objectives[i].have = 0
                end
            end
            -- Talk-to quests have no objectives and are ready as soon as they are accepted.
            quests[id] = { ready = ready or #rows == 0, objectives = objectives, points = Quests.Scan().active[id] or {} }
        end
    end
    return quests
end

-- Questie's own list of quests this player can pick up. Nil without Questie.
local function questieAvailable()
    if not ns.questieReady then return nil end
    local module = ns.Module("AvailableQuests")
    local source = module and module.__availableQuests
    return type(source) == "table" and source or nil
end

local function pointInArea(area, spawn)
    local zoneDB = ns.Module("ZoneDB")
    if spawn[1] == -1 or spawn[2] == -1 then -- inside a dungeon: use its entrance
        local entrance = (zoneDB:GetDungeonLocation(area) or {})[1]
        if not entrance then return nil end
        area, spawn = entrance[1], { entrance[2], entrance[3] }
    end
    local map = zoneDB:GetUiMapIdByAreaId(area)
    if not map then
        local parent = zoneDB:GetParentZoneId(area)
        map = parent and zoneDB:GetUiMapIdByAreaId(parent)
    end
    return map and toPoint(map, { x = spawn[1] / 100, y = spawn[2] / 100 })
end

local function firstPoint(getter, ids)
    local db, fallback = ns.Module("QuestieDB"), nil
    for _, id in ipairs(ids or {}) do
        local source = db[getter](db, id)
        local point
        for area, spawns in pairs(source and source.spawns or {}) do
            point = spawns[1] and pointInArea(area, spawns[1])
            if point then break end
        end
        for area, paths in pairs(not point and source and source.waypoints or {}) do -- patrols without a fixed spawn
            local first = paths[1] and paths[1][1]
            point = first and type(first[1]) == "number" and first[1] >= 0 and pointInArea(area, first)
            if point then break end
        end
        if point then
            -- As Questie does, prefer friendly NPCs but never hide the only one.
            if getter ~= "GetNPC" or db.IsFriendlyToPlayer(source.friendlyToFaction) then return point end
            fallback = fallback or point
        end
    end
    return fallback
end

local starts = {} -- quest ID -> point, or false when Questie has no location

function Quests.FindStart(id)
    if starts[id] == nil then
        starts[id] = ns.Try(function()
            local db = ns.Module("QuestieDB")
            local quest = db.GetQuest(id)
            if not quest then return nil end
            local point = firstPoint("GetNPC", quest.Starts.NPC) or firstPoint("GetObject", quest.Starts.GameObject)
            for _, itemId in ipairs(not point and quest.Starts.Item or {}) do
                local item = db:GetItem(itemId)
                point = item and (firstPoint("GetNPC", item.npcDrops) or firstPoint("GetNPC", item.vendors)
                    or firstPoint("GetObject", item.objectDrops))
                if point then break end
            end
            return point
        end) or false
    end
    return starts[id]
end

-- quests[id] = point. Only quests that the game, or this player's own Questie, reports as available
-- to this player. PartyMap never works out what someone else could pick up.
-- Returns nil, true while there is more of Questie's database to read.
function Quests.GetAvailable()
    if loading then return nil end
    local quests, started = {}, debugprofilestop()
    for id, isAvailable in pairs(questieAvailable() or {}) do
        if isAvailable then
            if starts[id] == nil and debugprofilestop() - started > LOOKUP_BUDGET then return nil, true end
            quests[id] = Quests.FindStart(id) or nil
        end
    end
    for id, point in pairs(Quests.Scan().available) do quests[id] = point end
    return quests
end

---------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------

-- The game knows every quest's text but may first have to load it. QUEST_DATA_LOAD_RESULT follows.
local asked = {}
local function load(id)
    if asked[id] then return end
    asked[id] = true
    ns.Try(C_QuestLog.RequestLoadQuestByID, id)
end

function Quests.GetName(id)
    local name = plain(ns.Try(C_QuestLog.GetTitleForQuestID, id))
    if name and name ~= "" then return name end
    load(id)
    local db = ns.Module("QuestieDB")
    return ns.questieReady and db and ns.Try(db.QueryQuestSingle, id, "name") or ("Quest " .. id)
end

-- The text comes with the reader's own count, as in "0/8 Wolf slain" or "Wolf slain: 0/8".
function Quests.GetObjectiveName(id, index)
    local rows = ns.Try(C_QuestLog.GetQuestObjectives, id)
    local text = type(rows) == "table" and rows[index] and plain(rows[index].text)
    text = text and text:gsub("^%s*%d+%s*/%s*%d+%s*", ""):gsub("%s*:?%s*%d+%s*/%s*%d+%s*$", "")
    if text and text ~= "" then return text end
    load(id)
    return "Objective " .. index
end
