-- Reads the local player's quests, and turns quest IDs into map positions with Questie's database.
local _, ns = ...
local Quests = {}
ns.Quests = Quests

local MAX_POINTS = 60 -- per quest starter, turn-in or objective; evenly thinned beyond this

---------------------------------------------------------------------------
-- The local player's quests
---------------------------------------------------------------------------

local function plain(value)
    if ns.IsSecret(value) then return nil end
    return value
end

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
            quests[id] = { ready = ready or #rows == 0, objectives = objectives }
        end
    end
    return quests
end

-- Questie works this out from the player's own level, class, reputation and completed quests.
-- It is therefore confirmed data when a party member sends it. PartyMap never guesses for others.
function Quests.GetAvailable()
    if not ns.questieReady then return nil end
    local module = ns.Module("AvailableQuests")
    local source = module and module.__availableQuests
    local quests = {}
    if type(source) == "table" then
        for id, isAvailable in pairs(source) do
            if isAvailable then quests[id] = true end
        end
        return quests
    end
    -- Fall back to the icons Questie has drawn.
    local map = ns.Module("QuestieMap")
    if not map or type(map.questIdFrames) ~= "table" then return nil end
    for id, frames in pairs(map.questIdFrames) do
        for _, name in pairs(frames) do
            local frame = _G[name]
            if frame and frame.data and frame.data.Type == "available" then
                quests[id] = true
                break
            end
        end
    end
    return quests
end

---------------------------------------------------------------------------
-- Positions
---------------------------------------------------------------------------

local function addPoint(points, area, x, y, name, icon)
    local zones, hbd = ns.Module("ZoneDB"), ns.Module("HBD")
    local map = zones:GetUiMapIdByAreaId(area)
    if not map then
        local parent = zones:GetParentZoneId(area)
        map = parent and zones:GetUiMapIdByAreaId(parent)
    end
    if not map then return end
    local worldX, worldY, instance = hbd:GetWorldCoordinatesFromZone(x / 100, y / 100, map)
    if worldX then
        points[#points + 1] = { x = worldX, y = worldY, instance = instance, name = name, icon = icon }
    end
end

local function addSpawns(points, spawns, waypoints, name, icon)
    local zones = ns.Module("ZoneDB")
    local before = #points
    for area, list in pairs(spawns or {}) do
        for _, spawn in pairs(list) do
            if spawn[1] == -1 or spawn[2] == -1 then
                -- Inside a dungeon. Point at its entrance.
                for _, entrance in ipairs(zones:GetDungeonLocation(area) or {}) do
                    addPoint(points, entrance[1], entrance[2], entrance[3], name, icon)
                end
                break
            end
            addPoint(points, area, spawn[1], spawn[2], name, icon)
        end
    end
    if #points == before then
        -- Patrols without a fixed spawn.
        for area, paths in pairs(waypoints or {}) do
            local first = paths[1] and paths[1][1]
            if first and type(first[1]) == "number" and first[1] >= 0 then
                addPoint(points, area, first[1], first[2], name, icon)
            end
        end
    end
end

local function addNPCs(points, ids)
    local db = ns.Module("QuestieDB")
    local all, friendly = {}, {}
    for _, id in ipairs(ids or {}) do
        local npc = db:GetNPC(id)
        if npc then
            all[#all + 1] = npc
            if db.IsFriendlyToPlayer(npc.friendlyToFaction) then friendly[#friendly + 1] = npc end
        end
    end
    -- As Questie does, prefer friendly NPCs but never hide the only one.
    for _, npc in ipairs(#friendly > 0 and friendly or all) do
        addSpawns(points, npc.spawns, npc.waypoints, npc.name)
    end
end

local function addObjects(points, ids)
    local db = ns.Module("QuestieDB")
    for _, id in ipairs(ids or {}) do
        local object = db:GetObject(id)
        if object then addSpawns(points, object.spawns, nil, object.name) end
    end
end

local function thin(points)
    if #points <= MAX_POINTS then return points end
    local result, step = {}, #points / MAX_POINTS
    for i = 0, MAX_POINTS - 1 do result[#result + 1] = points[math.floor(i * step) + 1] end
    return result
end

local resolvers = {}

function resolvers.available(quest)
    local db, points = ns.Module("QuestieDB"), {}
    addNPCs(points, quest.Starts.NPC)
    addObjects(points, quest.Starts.GameObject)
    for _, itemId in ipairs(quest.Starts.Item or {}) do
        local item = db:GetItem(itemId)
        if item then
            addNPCs(points, item.npcDrops)
            addNPCs(points, item.vendors)
            addObjects(points, item.objectDrops)
        end
    end
    return points
end

function resolvers.complete(quest)
    local points = {}
    addNPCs(points, quest.Finisher.NPC)
    addObjects(points, quest.Finisher.GameObject)
    return points
end

local function addObjective(points, definition)
    local spawnList = definition.spawnList
    if not spawnList or not next(spawnList) then
        local lookup = ns.Module("QuestieQuest").private.objectiveSpawnListCallTable[definition.Type]
        if not lookup then return end -- reputation and similar have no location
        spawnList = lookup(definition.Id, {
            Description = definition.Text or "", Icon = definition.Icon, Coordinates = definition.Coordinates,
        }, definition)
    end
    for _, target in pairs(spawnList or {}) do
        addSpawns(points, target.Spawns, target.Waypoints, target.Name, target.Icon)
    end
end

-- Index 0 stands for the extra targets that belong to the quest but to no objective in its log.
function resolvers.objective(quest, index)
    local points = {}
    if quest.ObjectiveData[index] then addObjective(points, quest.ObjectiveData[index]) end
    for _, special in pairs(quest.SpecialObjectives or {}) do
        if (special.RealObjectiveIndex or 0) == index then addObjective(points, special) end
    end
    return points
end

-- Positions never change during a session, so each lookup runs once.
local cache = {}

-- Returns the points, or nil when they still have to be looked up with Quests.Resolve.
function Quests.GetPoints(kind, questId, index)
    return cache[kind .. questId .. ":" .. (index or 0)]
end

function Quests.Resolve(kind, questId, index)
    local points = ns.Try(function()
        local quest = ns.Module("QuestieDB").GetQuest(questId)
        return quest and thin(resolvers[kind](quest, index))
    end) or {}
    cache[kind .. questId .. ":" .. (index or 0)] = points
    return points
end

---------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------

function Quests.GetName(questId)
    local db = ns.Module("QuestieDB")
    local name = db and ns.Try(db.QueryQuestSingle, questId, "name")
    return name or ("Quest " .. questId)
end

function Quests.GetObjectiveName(questId, index)
    return ns.Try(function()
        local db = ns.Module("QuestieDB")
        local quest = db.GetQuest(questId)
        local definition = quest and quest.ObjectiveData[index]
        if not definition then return nil end
        if definition.Text and definition.Text ~= "" then return definition.Text end
        if definition.Type == "monster" then return db.QueryNPCSingle(definition.Id, "name") end
        if definition.Type == "killcredit" then return db.QueryNPCSingle(definition.RootId, "name") end
        if definition.Type == "object" then return db.QueryObjectSingle(definition.Id, "name") end
        if definition.Type == "item" then return db.QueryItemSingle(definition.Id, "name") end
    end) or ("Objective " .. index)
end
