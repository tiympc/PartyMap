local _, ns = ...

-- How many of a zone's or dungeon's quests the player has finished. The game knows which quests are finished, but
-- not how many a place has; that comes from QuestData.lua. Only quests that this character can do count.
local Progress = {}
ns.Progress = Progress

local plain = ns.Quests.Plain
local data = ns.QuestData
local lists = { zones = {}, dungeons = {} } -- place -> quest ids for this character, made when first needed
local either, lockedBy -- quest -> the quests of which only one can be done; quest -> the quest that ends it

local function numbers(text)
    local list = {}
    for id in text:gmatch("%d+") do list[#list + 1] = tonumber(id) end
    return list
end

local function has(text, value)
    return text == "" or value ~= nil and (" " .. text .. " "):find(" " .. value .. " ", 1, true) ~= nil
end

-- Whether this character can do quests for "side/races/classes". If not, also why: "faction", "race" or "class".
-- Nil while the game does not say who the player is.
function Progress.Fits(who)
    local faction = plain(ns.Try(UnitFactionGroup, "player"))
    local race, class = plain(select(3, ns.Try(UnitRace, "player"))), plain(select(3, ns.Try(UnitClass, "player")))
    if not faction or not race or not class then return nil end
    local sides, races, classes = who:match("^(.-)/(.-)/(.-)$")
    if not has(sides, faction == "Horde" and 1 or faction == "Alliance" and 2 or nil) then return false, "faction" end
    if not has(races, race) then return false, "race" end
    if not has(classes, class) then return false, "class" end
    return true
end

local function getList(kind, place)
    local list = lists[kind][place]
    if list then return list end
    if Progress.Fits("//") == nil then return {} end
    list = {}
    for who, ids in pairs(data[kind][place] or {}) do
        if Progress.Fits(who) then
            for _, id in ipairs(numbers(ids)) do list[#list + 1] = id end
        end
    end
    lists[kind][place] = list
    return list
end

local function prepare()
    either, lockedBy = {}, {}
    for _, text in ipairs(data.either) do
        local group = numbers(text)
        for _, id in ipairs(group) do either[id] = group end
    end
    for _, text in ipairs(data.locked) do
        local pair = numbers(text)
        lockedBy[pair[1]] = pair[2]
    end
end

local function isDone(id)
    return plain(ns.Try(C_QuestLog.IsQuestFlaggedCompleted, id)) == true
end

Progress.IsDone = isDone

-- True if the player finished another quest that rules this one out.
function Progress.IsGone(id)
    if not either then prepare() end
    for _, other in ipairs(either[id] or {}) do
        if other ~= id and isDone(other) then return true end
    end
    return lockedBy[id] ~= nil and isDone(lockedBy[id])
end

-- kind is "zones" or "dungeons". Returns how many quests are finished and how many there are.
-- With a third argument, it also collects the unfinished ones in that list.
function Progress.Get(kind, place, open)
    if not either then prepare() end
    local list, done, total, chosen = getList(kind, place), 0, 0, {}
    for _, id in ipairs(list) do
        local group = either[id]
        if isDone(id) then
            -- Two of a group can be finished if the game allows it after all.
            if not (group and chosen[group]) then total = total + 1 end
            if not (group and chosen[group] == "done") then done = done + 1 end
            if group then chosen[group] = "done" end
        elseif group then
            if not chosen[group] then total, chosen[group] = total + 1, "open" end
            if open then open[#open + 1] = id end
        elseif not (lockedBy[id] and isDone(lockedBy[id])) then
            total = total + 1
            if open then open[#open + 1] = id end
        end
    end
    return done, total
end

-- Every place where the player has finished something, for the party. Nil while the game does not say who the player is.
function Progress.GetAll()
    local places, known = {}, false
    for _, kind in ipairs({ "zones", "dungeons" }) do
        for id in pairs(data[kind]) do
            local done, total = Progress.Get(kind, id)
            known = known or total > 0
            if done > 0 then places[#places + 1] = { kind = kind, id = id, done = done, total = total } end
        end
    end
    return known and places or nil
end

-- All done is 100, and nothing else is. One finished quest is never 0.
function Progress.Percent(done, total)
    local percent = math.floor(done / total * 100)
    return percent == 0 and done > 0 and 1 or percent
end

-- The dungeon the player is in, or nil.
function Progress.GetDungeon()
    if not ns.Quests.GetDungeon() or not (C_EncounterJournal and C_EncounterJournal.GetInstanceForGameMap) then return nil end
    local map = plain(ns.Try(function() return (select(8, GetInstanceInfo())) end))
    local dungeon = map and plain(ns.Try(C_EncounterJournal.GetInstanceForGameMap, map))
    return dungeon and data.dungeons[dungeon] and dungeon or nil
end

-- The places to tell about: first the dungeon the player is in, or else the zone on the map and then its dungeons.
-- Each has kind, name, done and total. Places without quests for this character are left out.
function Progress.GetPlaces(map)
    local places = {}
    local function add(kind, place, name)
        if type(name) ~= "string" or name == "" then return end
        local done, total = Progress.Get(kind, place)
        if total > 0 then places[#places + 1] = { kind = kind, id = place, name = name, done = done, total = total } end
    end
    local dungeon = Progress.GetDungeon()
    if dungeon then
        add("dungeons", dungeon, plain((ns.Try(GetInstanceInfo))))
        return places
    end
    map = ns.Quests.GetZoneMap(map)
    local info = map and ns.Try(C_Map.GetMapInfo, map)
    if not info then return places end
    add("zones", map, plain(info.name))
    if not places[1] then return places end
    local list = C_EncounterJournal and ns.Try(C_EncounterJournal.GetDungeonEntrancesForMap, map)
    local seen = {}
    for _, entrance in ipairs(type(list) == "table" and list or {}) do
        local id = plain(entrance.journalInstanceID)
        if id and not seen[id] then -- a dungeon can have two entrances
            seen[id] = true
            add("dungeons", id, plain(entrance.name))
        end
    end
    return places
end
