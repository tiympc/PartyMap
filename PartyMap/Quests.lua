-- Reads the local player's accepted quests and where they are, from the game itself.
-- A point is { map = uiMapID, x = 0..1, y = 0..1 }. Points travel with the quests, so a player only
-- needs PartyMap to see everyone else's.
local _, ns = ...
local Quests = {}
ns.Quests = Quests

local SCAN_AGE = 15        -- seconds before positions are read again without any event
local SCAN_GAP = 1         -- seconds between two reads, however many events arrive

local function plain(value)
    if ns.IsSecret(value) then return nil end
    return value
end
Quests.Plain = plain

---------------------------------------------------------------------------
-- Positions from the game
---------------------------------------------------------------------------

local zones
local scan, outdated = { points = {}, at = -math.huge }, true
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

-- Reads all zones at once. Positions of quests the player has not accepted are left out.
function Quests.Scan()
    if GetTime() - scan.at < (outdated and SCAN_GAP or SCAN_AGE) then return scan end
    outdated = false
    local started = debugprofilestop()
    local points = {}
    for _, map in ipairs(getZones()) do
        for _, entry in ipairs(ns.Try(C_QuestLog.GetQuestsOnMap, map) or {}) do
            local id, point = plain(entry.questID), toPoint(map, entry)
            -- A zone can also list quests of its neighbors. Each is read from its own zone.
            if id and point and (not entry.mapID or entry.mapID == map) then
                if not entry.isQuestStart and not entry.isMapIndicatorQuest then
                    points[id] = points[id] or {}
                    table.insert(points[id], point)
                end
            end
        end
    end
    scan = { points = points, at = GetTime() }
    local stats = Quests.stats
    stats.scans, stats.slowest = stats.scans + 1, math.max(stats.slowest, debugprofilestop() - started)
    return scan
end

function Quests.Invalidate()
    outdated = true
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
    local quests, header = {}, nil
    for index = 1, count do
        local info = ns.Try(log.GetInfo, index)
        if info and info.isHeader then header = plain(info.title) end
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
            quests[id] = { ready = ready or #rows == 0, objectives = objectives, points = Quests.Scan().points[id] or {}, header = header }
        end
    end
    return quests
end

-- The game has no map for a dungeon. Its quests are found by their heading in the quest log instead.
-- Returns the dungeon's name in a form that Quests.IsIn can compare, or nil outside of dungeons.
local function simple(name)
    return name and name:lower():gsub("^the ", "")
end

function Quests.GetDungeon()
    local name, kind = ns.Try(GetInstanceInfo)
    name, kind = plain(name), plain(kind)
    return kind == "party" and type(name) == "string" and name ~= "" and simple(name) or nil
end

-- The names of the dungeons with an entrance on a map, in the same form.
function Quests.GetEntrances(map)
    local names = {}
    local list = map and C_EncounterJournal and ns.Try(C_EncounterJournal.GetDungeonEntrancesForMap, map)
    for _, entrance in ipairs(type(list) == "table" and list or {}) do
        local name = plain(entrance.name)
        if type(name) == "string" and name ~= "" then names[#names + 1] = simple(name) end
    end
    return names
end

-- True for the quests that the game's own quest log marks with "(Dungeon)".
function Quests.IsDungeonQuest(id)
    local info = ns.Try(C_QuestLog.GetQuestTagInfo, id)
    return type(info) == "table" and plain(info.tagID) == Enum.QuestTag.Dungeon
end

-- The name of the zone on a map, in the same form. Nil for a continent or the whole world.
function Quests.GetZone(map)
    local info = map and ns.Try(C_Map.GetMapInfo, map)
    local name = info and info.mapType == Enum.UIMapType.Zone and plain(info.name)
    return type(name) == "string" and name ~= "" and simple(name) or nil
end

-- The map whose quests to share. The map may open on a continent or the whole world; then it is the zone the player is in.
function Quests.GetZoneMap(map)
    local info = map and ns.Try(C_Map.GetMapInfo, map)
    local kind, zone = info and plain(info.mapType), Enum.UIMapType.Zone
    if type(kind) ~= "number" or kind >= zone then return map end
    local here = plain(ns.Try(C_Map.GetBestMapForUnit, "player"))
    for _ = 1, 5 do -- out of a cave or building, up to its zone
        info = here and here ~= 0 and ns.Try(C_Map.GetMapInfo, here)
        if not info then break end
        if plain(info.mapType) == zone then return here end
        here = plain(info.parentMapID)
    end
    return map
end

-- One name can hold the other, as in "Scarlet Monastery" and "Scarlet Monastery - Library".
function Quests.IsIn(quest, place)
    local header = simple(quest.header)
    return header ~= nil and header ~= "" and (header:find(place, 1, true) or place:find(header, 1, true)) ~= nil
end

-- "Stormwind" is part of "Stormwind Stockade", but the quests listed under it are the city's.
local function isZoneHeader(header)
    for _, map in ipairs(getZones()) do
        local zone = Quests.GetZone(map)
        if zone and zone:find(header, 1, true) then return true end
    end
    return false
end

-- Whether a quest is for a dungeon. Under the heading of a zone, only the quests that the game marks are.
function Quests.IsForDungeon(id, quest, dungeon)
    return Quests.IsIn(quest, dungeon) and (Quests.IsDungeonQuest(id) or not isZoneHeader(simple(quest.header)))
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

-- The game's own color for how hard a quest is for this character. White until its data has loaded, because
-- the game calls every quest it has not loaded yet "fair", which is yellow.
function Quests.GetColor(id)
    if plain(ns.Try(HaveQuestData, id)) then
        local difficulty = plain(ns.Try(C_PlayerInfo.GetContentDifficultyQuestForPlayer, id))
        local color = difficulty and ns.Try(GetDifficultyColor, difficulty)
        if type(color) == "table" and color.r then return color.r, color.g, color.b end
    else
        load(id)
    end
    return 1, 1, 1
end

-- The text comes with the reader's own count, as in "0/8 Wolf slain" or "Wolf slain: 0/8".
local function withoutCount(text)
    return (text:gsub("^%s*%d+%s*/%s*%d+%s*", ""):gsub("%s*:?%s*%d+%s*/%s*%d+%s*$", ""))
end

function Quests.GetObjectiveName(id, index)
    local rows = ns.Try(C_QuestLog.GetQuestObjectives, id)
    local text = type(rows) == "table" and rows[index] and plain(rows[index].text)
    text = text and withoutCount(text)
    if text and text ~= "" then return text end
    load(id)
    return "Objective " .. index
end

---------------------------------------------------------------------------
-- Quests in common. About the quests in the player's own log, the game tells who else in the party has them and
-- how far they are, as its quest log does. That needs no PartyMap on their side. It does not tell which other
-- quests they have.
---------------------------------------------------------------------------

-- What the game shows about the party for one quest: a list of { name, guid, objectives }. It lists everyone who
-- is near the player, also those who do not have the quest, and nobody who is far away.
function Quests.GetPartyProgress(id)
    local players, types = {}, Enum.TooltipDataLineType
    local data = plain(ns.Try(C_TooltipInfo and C_TooltipInfo.GetQuestPartyProgress, id, true, true))
    local lines = type(data) == "table" and plain(data.lines)
    for _, line in ipairs(type(lines) == "table" and types and lines or {}) do
        local kind, text, player = plain(line.type), plain(line.leftText), players[#players]
        text = type(text) == "string" and text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("^[%s%-]+", "") or nil
        if kind == types.QuestPlayer then
            players[#players + 1] = { name = text, guid = plain(line.guid), objectives = {} }
        elseif kind == types.QuestObjective and player then
            local objective = { done = plain(line.completed) == true, name = text and withoutCount(text) }
            local have, need = (text or ""):match("(%d+)%s*/%s*(%d+)")
            have, need = tonumber(have), tonumber(need)
            -- As in the player's own log, only the finished flag says that something is done.
            if have and (objective.done or have < need) then objective.have, objective.need = have, need end
            table.insert(player.objectives, objective)
        end
    end
    return players
end

-- Everyone the game lists, or nil if it cannot be asked. One quest is enough; the others are for a gap in its data.
local ASKED = 3
function Quests.GetNearby(mine, progress)
    if not (C_TooltipInfo and C_TooltipInfo.GetQuestPartyProgress) or not next(mine) then return nil end
    local tries = 0
    for id in pairs(mine) do
        local players = progress(id)
        tries = tries + 1
        if players[1] or tries == ASKED then return players end
    end
    return {}
end

-- Returns the quests that a unit has in common with the player, like GetActive does. Their places are those of
-- the player's own quest. "unknown" means that the game says they have it, but not how far they are.
-- progressOf(id) returns their objectives, or nil.
function Quests.GetCommon(unit, mine, progressOf)
    local quests = {}
    for id, own in pairs(mine) do
        if plain(ns.Try(C_QuestLog.IsUnitOnQuest, unit, id)) == true then
            local objectives = progressOf(id) or {}
            local done = #objectives >= #own.objectives
            for _, objective in ipairs(objectives) do done = done and objective.done end
            quests[id] = { ready = done, unknown = not done and not objectives[1], objectives = objectives, points = own.points }
        end
    end
    return quests
end
