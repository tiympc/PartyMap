-- Writes PartyMap/QuestData.lua: which quests each zone and dungeon has, who can do them, and what comes before them.
-- Usage: texlua tools/quest_data.lua <AllTheThings checkout> <its commit>
-- AllTheThings (MIT license) keeps its data for WoW Forever in db/Camelot. Its files are code that builds tables,
-- so they run here with nothing but functions that build tables.
local root, commit = assert(arg[1], "path of an AllTheThings checkout"), assert(arg[2], "its commit")
local here = arg[0]:match("^(.*)/[^/]*$") or "."

local nothing = setmetatable({}, { __index = function(t) return t end, __call = function(t) return t end })
local KINDS = { CreateQuest = "quest", CreateMap = "map", CreateInstance = "dungeon" }
local function read(name)
    local file = assert(io.open(root .. "/db/Camelot/Categories/" .. name .. ".lua"))
    local text = file:read("a")
    file:close()
    local categories = {}
    local api = setmetatable({}, { __index = function(_, key)
        if key == "AddEventHandler" then return function(_, build) build(categories) end end
        if not key:match("^Create") then return nothing end
        return function(id, fields)
            fields = type(fields) == "table" and fields ~= nothing and fields or {}
            return { kind = KINDS[key] or "other", id = id, fields = fields, children = fields.g or fields[1] and fields or {} }
        end
    end })
    assert(load(text, name, "t", setmetatable({}, { __index = function() return nothing end })))("AllTheThings", api)
    return categories[name]
end

local CONTINENTS = { [947] = true, [1414] = true, [1415] = true }
local INHERITED = { "u", "e", "rwp", "r", "races", "c" } -- unobtainable, event, removed, side, races, classes
local quests, order = {}, {}
local function walk(node, place, above)
    if type(node) ~= "table" or node == nothing then return end
    if not node.kind then
        for _, child in ipairs(node) do walk(child, place, above) end
        return
    end
    -- A starting area such as Northshire belongs to the zone around it.
    if node.kind == "map" and not place and not CONTINENTS[node.id] then place = { "zones", node.id } end
    if node.kind == "dungeon" then place = { "dungeons", node.id } end
    local own = setmetatable({}, { __index = above })
    for _, key in ipairs(INHERITED) do own[key] = node.fields[key] end
    if node.kind == "quest" and place then
        assert(not quests[node.id], "listed twice")
        quests[node.id] = { id = node.id, place = place, fields = node.fields, own = own }
        order[#order + 1] = quests[node.id]
    end
    for _, child in ipairs(node.children) do walk(child, place, own) end
end
walk(read("Zones"), nil, {})
walk(read("Instances"), nil, {})

-- Quests that are not part of finishing a place. The first group also rules out every quest that follows from one.
local function isOut(quest)
    local own, fields = quest.own, quest.fields
    return own.u or own.e or own.rwp or fields.requireSkill
end
local function isExtra(quest)
    local fields = quest.fields
    return fields.repeatable or fields.isDaily or fields.isWeekly or fields.isMonthly or fields.isYearly
        or fields.isBreadcrumb -- only sends the player to the next quest, and is gone once that one is taken
        or quest.place[1] == "dungeons" and not fields.lvl -- machines and the like
end

local function set(list)
    local result
    for _, value in ipairs(list or {}) do result = result or {}; result[value] = true end
    return result
end
local function both(a, b)
    if not a or not b then return a or b end
    local result = {}
    for value in pairs(a) do if b[value] then result[value] = true end end
    return result
end
local function either(a, b) -- nil is no limit
    if not a or not b then return nil end
    local result = {}
    for _, list in ipairs({ a, b }) do for value in pairs(list) do result[value] = true end end
    return result
end
local function sources(quest)
    return quest.fields.sourceQuests or { quest.fields.sourceQuest }
end
-- Who can do a quest: also limited by the quests before it. Of several, some can be for other characters only, such as
-- one for each side.
local function limits(quest)
    if quest.limits then return quest.limits end
    local own = quest.own
    local result = { out = isOut(quest) and true or false, side = set({ own.r }), races = set(own.races), classes = set(own.c) }
    quest.limits = result
    local all
    for _, id in ipairs(sources(quest)) do
        local source = quests[id]
        if source and not source.fields.isBreadcrumb then
            local other = limits(source)
            if not quest.fields.sqreq then result.out = result.out or other.out end
            all = all and { side = either(all.side, other.side), races = either(all.races, other.races), classes = either(all.classes, other.classes) }
                or { side = other.side, races = other.races, classes = other.classes }
        end
    end
    for key, values in pairs(all or {}) do result[key] = both(result[key], values) end
    if result.side and result.side[1] and result.side[2] then result.side = nil end -- both sides is no limit
    for _, key in ipairs({ "side", "races", "classes" }) do
        if result[key] and not next(result[key]) then result.out = true end -- nobody can do it
    end
    return result
end

local function text(values)
    local list = {}
    for value in pairs(values or {}) do list[#list + 1] = value end
    table.sort(list)
    return table.concat(list, " ")
end

local places, counted = { zones = {}, dungeons = {} }, {}
for _, quest in ipairs(order) do
    local who = limits(quest)
    if not who.out and not isExtra(quest) then
        counted[quest.id] = true
        local kind, id = quest.place[1], quest.place[2]
        local groups = places[kind][id] or {}
        places[kind][id] = groups
        local key = ("%s/%s/%s"):format(text(who.side), text(who.races), text(who.classes))
        groups[key] = groups[key] or {}
        groups[key][quest.id] = true
    end
end

-- Quests of which a player can do only one.
local leader = {}
local function find(id) while leader[id] do id = leader[id] end return id end
local locked = {}
for _, quest in ipairs(order) do
    if counted[quest.id] then
        for _, id in ipairs(quest.fields.altQuests or {}) do
            local a, b = find(quest.id), find(id)
            if counted[id] and a ~= b then leader[math.max(a, b)] = math.min(a, b) end
        end
        local lock = quest.fields.lc
        if type(lock) == "table" and lock[1] == 1 and lock[2] == "questID" then locked[#locked + 1] = { quest.id, lock[3] } end
    end
end
local single = {}
for _, pair in ipairs(locked) do
    local mutual = false
    for _, other in ipairs(locked) do mutual = mutual or other[1] == pair[2] and other[2] == pair[1] end
    local a, b = find(pair[1]), find(pair[2])
    if not mutual then single[#single + 1] = pair[1] .. " " .. pair[2] elseif a ~= b then leader[math.max(a, b)] = math.min(a, b) end
end
locked = single
local onlyOne = {}
for id in pairs(leader) do
    local first = find(id)
    onlyOne[first] = onlyOne[first] or { [first] = true }
    onlyOne[first][id] = true
end

local function sorted(t)
    local keys = {}
    for key in pairs(t) do keys[#keys + 1] = key end
    table.sort(keys)
    return ipairs(keys)
end
local out = { [[
-- Made by tools/quest_data.lua. Do not edit.
-- From AllTheThings, https://github.com/ATTWoWAddon/AllTheThings, commit ]] .. commit .. [[.
-- Copyright (c) 2026 AllTheThings WoW Addon. MIT License; see the LICENSE file.
local _, ns = ...

-- The quests of each zone (by map) and dungeon (by its number in the game's dungeon journal).
-- The key says who can do them: side/races/classes, where 1 is the Horde, 2 the Alliance and nothing means everyone.
ns.QuestData = {]] }
local function add(line) out[#out + 1] = line end
for _, kind in ipairs({ "zones", "dungeons" }) do
    add("    " .. kind .. " = {")
    for _, id in sorted(places[kind]) do
        add(("        [%d] = {"):format(id))
        for _, key in sorted(places[kind][id]) do add(('            ["%s"] = "%s",'):format(key, text(places[kind][id][key]))) end
        add("        },")
    end
    add("    },")
end
add("    -- Of these, a player can do only one.")
add("    either = {")
for _, id in sorted(onlyOne) do add(('        "%s",'):format(text(onlyOne[id]))) end
add("    },")
add("    -- The first is gone once the second is done.")
add("    locked = {")
table.sort(locked)
for _, pair in ipairs(locked) do add(('        "%s",'):format(pair)) end
add("    },")
-- What a player needs before a quest. Quests that only send a player to the next one are never needed.
local function comesAfter(id, first, seen)
    if id == first then return true end
    if seen[id] or not quests[id] then return false end
    seen[id] = true
    for _, source in ipairs(sources(quests[id])) do if comesAfter(source, first, seen) then return true end end
    return false
end
local function needs(quest)
    local groups, seen = {}, {}
    for _, id in ipairs(sources(quest)) do
        if not (quests[id] and quests[id].fields.isBreadcrumb) and not seen[id] then
            local group = quest.fields.sqreq and groups[1] or {}
            if #group == 0 then groups[#groups + 1] = group end
            local function put(other) if not seen[other] then seen[other] = true; group[#group + 1] = other end end
            put(id)
            for _, other in ipairs(quests[id] and quests[id].fields.altQuests or {}) do
                if not comesAfter(other, quest.id, {}) then put(other) end -- it would need itself
            end
        end
    end
    for i, group in ipairs(groups) do groups[i] = table.concat(group, "|") end
    return table.concat(groups, ",")
end
local function start(quest)
    local at = quest.fields.coords
    if type(at) == "table" then at = at[1] end
    if type(at) ~= "number" then return "" end
    return ("%d %d %d"):format(at // 10 ^ 10, at // 10 ^ 5 % 10 ^ 5, at % 10 ^ 5) -- map, x and y in hundredths of a percent
end
add("    -- quest:level:who:quests needed before it:where it starts. \",\" is and, \"|\" is or. Who is as above.")
add("    needs = [[")
table.sort(order, function(a, b) return a.id < b.id end)
for _, quest in ipairs(order) do
    local who = limits(quest)
    if not who.out then
        local key = ("%s/%s/%s"):format(text(who.side), text(who.races), text(who.classes))
        add(("%d:%s:%s:%s:%s"):format(quest.id, type(quest.fields.lvl) == "number" and quest.fields.lvl or "", key == "//" and "" or key, needs(quest), start(quest)))
    end
end
add("]],")
add("}")
local file = assert(io.open(here .. "/../PartyMap/QuestData.lua", "w"))
file:write(table.concat(out, "\n"), "\n")
file:close()
local n = 0 for _ in pairs(counted) do n = n + 1 end
print(("%d of %d quests"):format(n, #order))
