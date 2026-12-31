-- The parts of Questie that PartyMap reads, with a handful of quests on one 1000 x 1000 yard zone.
return function(available)
    local npcs = {
        [1] = { name = "Giver", spawns = { [10] = { { 20, 20 } } } },
        [2] = { name = "Ender", spawns = { [10] = { { 80, 80 } } } },
        [3] = { name = "Wolf", spawns = { [10] = {} } },
        [4] = { name = "Boss", spawns = { [99] = { { -1, -1 } } } },
    }
    for i = 1, 200 do npcs[3].spawns[10][i] = { 40 + i % 20, 40 + i / 20 } end
    local function quest(id, name, target)
        return { Id = id, name = name, Starts = { NPC = { 1 } }, Finisher = { NPC = { 2 } }, SpecialObjectives = {},
            ObjectiveData = { { Type = "monster", Id = target or 3 } } }
    end
    local quests = { [100] = quest(100, "Wolves"), [101] = quest(101, "Delivery"), [102] = quest(102, "Rats"), [103] = quest(103, "Boss", 4) }
    local profile = { enableMapIcons = true, enabled = true }
    local hbd = {}
    function hbd:GetWorldCoordinatesFromZone(x, y, map) if map == 1 then return x * 1000, y * 1000, 0 end end
    function hbd:GetZoneCoordinatesFromWorldInstance(x, y, _, map) if map == 1 then return x / 1000, y / 1000 end end
    local modules = {
        HBD = hbd,
        AvailableQuests = { __availableQuests = available or {} },
        MapIconVisibility = {
            IsWorldMapShown = function() return profile.enableMapIcons end,
            ToggleWorldMap = function() profile.enableMapIcons = not profile.enableMapIcons end,
        },
        ZoneDB = {
            GetUiMapIdByAreaId = function(_, area) return area == 10 and 1 or nil end,
            GetParentZoneId = function() end,
            GetDungeonLocation = function(_, area) return area == 99 and { { 10, 60, 10 } } or nil end,
        },
        QuestieDB = {
            GetQuest = function(id) return quests[id] end,
            GetNPC = function(_, id) return npcs[id] end, GetObject = function() end, GetItem = function() end,
            IsFriendlyToPlayer = function() return true end,
            QueryQuestSingle = function(id) return quests[id] and quests[id].name end,
            QueryNPCSingle = function(id) return npcs[id].name end,
        },
        QuestieQuest = { private = { objectiveSpawnListCallTable = {
            monster = function(id) return { [id] = { Name = npcs[id].name, Spawns = npcs[id].spawns, Icon = 1 } } end,
        } } },
    }
    return {
        QuestieLoader = { _modules = modules },
        Questie = {
            db = { profile = profile }, ICON_TYPE_SLAY = 1, ICON_TYPE_AVAILABLE = 6, ICON_TYPE_COMPLETE = 8,
            usedIcons = { [1] = "slay", [6] = "available", [8] = "complete" },
            API = { isReady = true, RegisterOnReady = function(fn) fn() end },
        },
    }, modules, profile
end
