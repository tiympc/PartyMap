-- Runs PartyMap against a real Questie release and its complete Forever database.
-- Usage: texlua tests/integration.lua <folder containing Questie and QuestieDB>
-- Needs texlua, which bundles zlib and base64. Zone geometry comes from the game client, so each zone is
-- a plain square here. Everything else (quests, spawns, zone IDs, lookups) is Questie's own code and data.
local addons = assert(arg[1], "pass the folder that contains Questie and QuestieDB")
local dir = arg[0]:match("^(.*)/[^/]*$") or "."
local wow = dofile(dir .. "/wow.lua")
local zlib, mime = require("zlib"), require("mime")

-- An object that absorbs any use, for the parts of the client that do not matter here.
local dummy
dummy = setmetatable({}, { __index = function() return dummy end, __call = function() return dummy end, __newindex = function() end })

-- CBOR, as C_EncodingUtil implements it.
local function cbor(s)
    local at = 1
    local function item()
        local head = s:byte(at); at = at + 1
        local major, info = head >> 5, head & 31
        if major == 7 then
            if info == 20 then return false elseif info == 21 then return true elseif info == 22 or info == 23 then return nil end
            local size = ({ [25] = 2, [26] = 4, [27] = 8 })[info]
            if size == 2 then
                local h = string.unpack(">I2", s, at); at = at + 2
                local sign, exponent, fraction = h >> 15 == 1 and -1 or 1, (h >> 10) & 31, h & 1023
                if exponent == 0 then return sign * fraction * 2.0 ^ -24 end
                return sign * (1 + fraction / 1024) * 2.0 ^ (exponent - 15)
            end
            local value = string.unpack(size == 4 and ">f" or ">d", s, at); at = at + size
            return value
        end
        local n = info
        if info >= 24 then
            local size = 1 << (info - 24)
            n = string.unpack(">I" .. size, s, at); at = at + size
        end
        if major == 0 then return n elseif major == 1 then return -1 - n
        elseif major == 2 or major == 3 then local v = s:sub(at, at + n - 1); at = at + n; return v
        elseif major == 4 then local t = {} for i = 1, n do t[i] = item() end return t
        elseif major == 5 then local t = {} for _ = 1, n do local k = item(); t[k] = item() end return t end
        error("CBOR major type " .. major)
    end
    return item()
end

local metadata = {}
for line in io.lines(addons .. "/QuestieDB/QuestieDB_Forever.toc") do
    local key, value = line:match("^## ([%w%-_]+): (.-)\r?$")
    if key then metadata[key] = value end
end

-- WoW's Lua 5.1 accepts any escaped character in a replacement string. Newer versions do not.
local gsub = string.gsub
string.gsub = function(s, pattern, replacement, n)
    if type(replacement) == "string" then
        replacement = gsub(replacement, "%%([^%d%%])", "%1")
    end
    return gsub(s, pattern, replacement, n)
end
table.getn = function(t) return #t end
math.atan2 = math.atan
math.pow = function(a, b) return a ^ b end
string.trim = function(s) return (s:gsub("^%s*(.-)%s*$", "%1")) end
local bit = { band = function(a, b) return a & b end, bor = function(a, b) return a | b end, lshift = function(a, b) return a << b end, rshift = function(a, b) return a >> b end, bxor = function(a, b) return a ~ b end }
local real = {
    bit = bit, wipe = function(t) for k in pairs(t) do t[k] = nil end return t end, unpack = table.unpack, tinsert = table.insert,
    tremove = table.remove, strlen = string.len, strmatch = string.match, strsub = string.sub, strfind = string.find, format = string.format,
    gsub = string.gsub, strlower = string.lower, strupper = string.upper, strtrim = string.trim, floor = math.floor, max = math.max, min = math.min,
    abs = math.abs, sort = table.sort, date = os.date, time = os.time, tContains = function(t, v) for _, x in ipairs(t) do if x == v then return true end end return false end,
    strsplit = function(sep, s) local r = {} for m in (s .. sep):gmatch("(.-)%" .. sep) do r[#r + 1] = m end return table.unpack(r) end,
    CopyTable = function(t) local function c(x) if type(x) ~= "table" then return x end local r = {} for k, v in pairs(x) do r[k] = c(v) end return r end return c(t) end,
    GetTime = os.clock, GetServerTime = os.time, GetLocale = function() return "enUS" end, GetBuildInfo = function() return "1.60.1", "71346", "", 16001 end,
    WOW_PROJECT_ID = 18, WOW_PROJECT_CAMELOT = 18, WOW_PROJECT_CLASSIC = 2, debugstack = function() return "" end, issecretvalue = function() return false end,
    UnitFactionGroup = function() return "Alliance", "Alliance" end, UnitLevel = function() return 20 end, geterrorhandler = function() return print end,
    CallErrorHandler = print, hooksecurefunc = function() end, securecallfunction = function(f, ...) return f(...) end,
    C_AddOns = { GetAddOnMetadata = function(_, key) return metadata[key] end, IsAddOnLoaded = function() return true end, GetAddOnInfo = function(n) return n end },
    C_EncodingUtil = { DecodeBase64 = function(s) return (mime.unb64(s)) end, DeserializeCBOR = cbor,
        DecompressString = function(s, method) return zlib.decompress(s, method == 1 and 15 or -15) end },
    Mixin = function(t, ...) for _, m in ipairs({ ... }) do for k, v in pairs(m) do t[k] = v end end return t end,
    GetCurrentRegion = function() return 1 end, QUEST_MONSTERS_KILLED = "%s slain: %d/%d",
    QUEST_ITEMS_NEEDED = "%s: %d/%d", QUEST_OBJECTS_FOUND = "%s: %d/%d", QuestieProfilerEnabled = false,
}
local shared = setmetatable({}, { __index = function(_, key)
    if real[key] ~= nil then return real[key] end
    if _G[key] ~= nil then return _G[key] end
    if type(key) == "string" and (key:match("^C_") or key:match("^Get") or key:match("^Unit") or key:match("^Create")
        or key:match("^Is") or key == "Enum" or key == "LibStub" or key:match("Frame$") or key:match("Tooltip$")) then return dummy end
end })
shared._G = shared

local loaded, broken = 0, {}
local function loadToc(folder, toc, only, private)
    for line in io.lines(addons .. "/" .. folder .. "/" .. toc) do
        local file = line:gsub("\\", "/"):match("^%s*([^#%s].-%.lua)%s*$")
        if file and (not only or only(file)) then
            local chunk = assert(loadfile(addons .. "/" .. folder .. "/" .. file, "t", shared))
            local ok, err = pcall(chunk, folder, private)
            if ok then loaded = loaded + 1 else broken[#broken + 1] = file .. ": " .. tostring(err) end
        end
    end
end

local db = {}
loadToc("QuestieDB", "QuestieDB_Forever.toc", nil, db)
if not shared.LibQuestieDB then shared.LibQuestieDB = db end
shared.Questie = { db = { profile = { enableObjectives = true, enableMapIcons = true, enabled = true }, char = { complete = {}, hidden = {} }, global = {} },
    IsForever = true, IsClassic = true, API = {}, Debug = function() end, Warning = function() end, Error = function(...) print("Questie error:", ...) end,
    Colorize = function(_, t) return t end, icons = {}, usedIcons = {} }
for line in io.lines(addons .. "/Questie/Questie.lua") do
    local name, value = line:match("^Questie%.(ICON_TYPE_[%w_]+) = (%d+)")
    if name then shared.Questie[name] = tonumber(value); shared.Questie.usedIcons[tonumber(value)] = name end
end
loadToc("Questie", "Questie_Forever.toc", function(file)
    return file:match("^Modules/Libs/QuestieLoader") or file:match("QuestieCompat") or file:match("Modules/Expansions") or file:match("VersionCheckDB")
        or file:match("^Database/") or file:match("^Modules/Libs/") or file:match("^Localization/l10n") or file:match("QuestiePlayer")
        or file:match("QuestieQuestPrivates") or file:match("Modules/Phasing") or file:match("ThreadLib")
end, {})
local modules = shared.QuestieLoader._modules
print(("loaded %d files, %d failed"):format(loaded, #broken))
for _, text in ipairs(broken) do print("  " .. text) end

local QuestieDB, ZoneDB = modules.QuestieDB, modules.ZoneDB
modules.QuestiePlayer.faction = "Alliance"
print("zones:", ZoneDB.Initialize())
QuestieDB.QuestPointers = QuestieDB.QuestPointers or shared.QuestDB.GetAllIds(true)
modules.QuestieCorrections.questNPCBlacklist = modules.QuestieCorrections.questNPCBlacklist or {}
modules.QuestieCorrections.hiddenQuests = modules.QuestieCorrections.hiddenQuests or {}
modules.HBD = {
    GetWorldCoordinatesFromZone = function(_, x, y, map) return x * 1000, y * 1000, map end,
    GetZoneCoordinatesFromWorldInstance = function(_, x, y, instance, map)
        if instance == map and x >= 0 and x <= 1000 and y >= 0 and y <= 1000 then return x / 1000, y / 1000 end
    end,
}
modules.MapIconVisibility = { IsWorldMapShown = function() return true end }

---------------------------------------------------------------------------
-- Every quest in the database resolves without an error, and most have a location.
---------------------------------------------------------------------------
local function client(name, log, available)
    local own = setmetatable({}, { __index = modules })
    own.AvailableQuests = { __availableQuests = available or {} }
    local questie = setmetatable({ API = { RegisterOnReady = function(fn) fn() end } }, { __index = shared.Questie })
    -- ns.Module insists on real tables, which a metatable lookup satisfies.
    local c = wow.NewClient({ name = name, log = log, questie = { Questie = questie, QuestieLoader = { _modules = own }, bit = bit } })
    c:Load()
    return c
end

local probe = client("Probe")
local Quests, ns = probe.ns.Quests, probe.ns
local total, errors, slowest = 0, 0, 0
local stats = { available = 0, complete = 0, objective = 0 }
local unused, questsWithObjectives, startedAt = 0, 0, os.clock()
for id in pairs(QuestieDB.QuestPointers) do
    total = total + 1
    local before = os.clock()
    ns.lastError = nil
    if #Quests.Resolve("available", id) > 0 then stats.available = stats.available + 1 end
    if #Quests.Resolve("complete", id) > 0 then stats.complete = stats.complete + 1 end
    local quest = QuestieDB.GetQuest(id)
    local found = false
    for index = 0, #quest.ObjectiveData do
        if #Quests.Resolve("objective", id, index) > 0 then found = true end
        if index > 0 then assert(type(Quests.GetObjectiveName(id, index)) == "string") end
    end
    if #quest.ObjectiveData > 0 then
        questsWithObjectives = questsWithObjectives + 1
        if found then
            stats.objective = stats.objective + 1
        else
            -- Tell missing data in Questie apart from data PartyMap failed to use.
            local usable = false
            for _, definition in ipairs(quest.ObjectiveData) do
                local lookup = modules.QuestieQuest.private.objectiveSpawnListCallTable[definition.Type]
                local list = definition.spawnList or lookup and lookup(definition.Id, { Coordinates = definition.Coordinates, Description = "" }, definition)
                for _, target in pairs(list or {}) do
                    for area, spawns in pairs(target.Spawns or {}) do
                        if next(spawns) and (ZoneDB:GetUiMapIdByAreaId(area) or #(ZoneDB:GetDungeonLocation(area) or {}) > 0) then usable = true end
                    end
                end
            end
            unused = unused + (usable and 1 or 0)
            if usable and unused <= 5 then print("  quest " .. id .. " has spawns PartyMap did not use") end
        end
    end
    if ns.lastError then
        errors = errors + 1
        if errors <= 10 then print("  quest " .. id .. ": " .. ns.lastError) end
    end
    slowest = math.max(slowest, os.clock() - before)
end
print(("%d quests, %d with errors, %.1f s in all, slowest %.0f ms"):format(total, errors, os.clock() - startedAt, slowest * 1000))
print(("start located %d, turn-in located %d, objectives located %d of %d"):format(stats.available, stats.complete, stats.objective, questsWithObjectives))
print(("quests without an objective location although Questie has one: %d"):format(unused))

---------------------------------------------------------------------------
-- Two clients with real Elwynn Forest quests.
---------------------------------------------------------------------------
wow.Reset()
local KOBOLDS, GARRICK, WOLVES = 7, 6, 33 -- Kobold Camp Cleanup, Bounty on Garrick Padfoot, Wolves Across the Border
local a = client("Alex")
local b = client("TheNos", { wow.Quest(KOBOLDS, false, { 4, 10 }), wow.Quest(GARRICK, true, { 1, 1, "item" }) }, { [WOLVES] = true })
wow.SetParty(a, b)
wow.Run(6)
a.map = ZoneDB:GetUiMapIdByAreaId(12)
a.ns.SetShown(a:Member("TheNos"), true)
local pins = a:OpenMap(400)
print(("Elwynn Forest (map %s): %d markers"):format(tostring(a.map), #pins))
local seen = {}
for _, pin in ipairs(pins) do
    for _, entry in ipairs(pin.entries) do
        if not seen[entry.kind] then
            seen[entry.kind] = true
            print("--- " .. entry.kind .. " at " .. tostring(entry.place) .. ", icon " .. tostring(pin.icon.texture)); print(a:Tooltip(pin))
        end
    end
end
assert(errors == 0 and unused == 0 and #broken == 0 and seen.available and seen.complete and seen.objective, "integration failed")
assert(not a.ns.lastError, a.ns.lastError)
print("integration passed")
