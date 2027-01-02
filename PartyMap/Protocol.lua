-- Wire format. Only numbers and separators are sent: never names or text, and never where a player is.
--
--   H:<protocol>:<version>                     hello, please send me your quests
--   B:<seq>:0                                  heartbeat, lets others notice a lost message
--   S:A:<seq>:<part>:<total>:<data>            one part of a full snapshot of the accepted quests
--   D:<left>:<place>/<done>/<quests>,...       finished quests per place, and how many such messages follow. A place is
--                                              z and a map, or d and a dungeon. Places with none finished are left out.
--                                              Versions before 0.1.13 ignore it.
--
-- 0.2.0 and 0.3.0 also send S:V with available quests, and a second number in B for them. Both are ignored.
-- Numbers in S and D are base 36. Quest positions are a map ID and two digits each for x and y. A snapshot always replaces the previous one of its kind.
local _, ns = ...
local Protocol = {}
ns.Protocol = Protocol

Protocol.PREFIX = "PartyMap1"
Protocol.VERSION = 2 -- 1 sent no positions

local CHUNK = 220 -- the client limit is 255 bytes for the whole message
local MAX_PARTS, MAX_ACTIVE, MAX_OBJECTIVES, MAX_POINTS = 40, 100, 32, 6
local GRID = 36 * 36 - 1 -- positions across a map
local MAX_NUMBER = 99999999
local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"

local function encodeNumber(n)
    local text = ""
    repeat
        local digit = n % 36
        text = DIGITS:sub(digit + 1, digit + 1) .. text
        n = math.floor(n / 36)
    until n == 0
    return text
end

local function decodeNumber(text)
    if not text or #text > 6 or not text:match("^[0-9a-z]+$") then return nil end
    local n = tonumber(text, 36)
    return n <= MAX_NUMBER and n or nil
end

local function valid(n)
    return type(n) == "number" and n >= 0 and n <= MAX_NUMBER and n % 1 == 0
end

local function encodePosition(point)
    local text = ""
    for _, value in ipairs({ point.x, point.y }) do
        local digits = encodeNumber(math.floor(math.max(0, math.min(1, value)) * GRID + 0.5))
        text = text .. (#digits < 2 and "0" or "") .. digits
    end
    return text
end

local function decodePosition(map, text)
    local x, y = text:match("^([0-9a-z][0-9a-z])([0-9a-z][0-9a-z])$")
    if not map or map == 0 or not x then return nil end
    return { map = map, x = tonumber(x, 36) / GRID, y = tonumber(y, 36) / GRID }
end

local function sortedIds(quests, limit)
    local ids = {}
    for id in pairs(quests) do
        if valid(id) and id > 0 then ids[#ids + 1] = id end
    end
    table.sort(ids)
    for i = #ids, limit + 1, -1 do ids[i] = nil end
    return ids
end

-- quests[id] = { ready = boolean, objectives = { { have, need, done }, ... }, points = { point, ... } }
-- Each objective is have/need, or "-" for one without a counter. A leading "+" marks it finished.
-- Each point follows as "@", the map and the position.
function Protocol.EncodeActive(quests)
    local records = {}
    for _, id in ipairs(sortedIds(quests, MAX_ACTIVE)) do
        local quest, objectives = quests[id], {}
        for i = 1, math.min(#quest.objectives, MAX_OBJECTIVES) do
            local objective = quest.objectives[i]
            local count = "-"
            if valid(objective.have) and valid(objective.need) and objective.need > 0 then
                count = encodeNumber(objective.have) .. "/" .. encodeNumber(objective.need)
            end
            objectives[i] = (objective.done and "+" or "") .. count
        end
        local points = ""
        for i = 1, math.min(#quest.points, MAX_POINTS) do
            points = points .. "@" .. encodeNumber(quest.points[i].map) .. encodePosition(quest.points[i])
        end
        records[#records + 1] = encodeNumber(id) .. (quest.ready and "!" or ".") .. table.concat(objectives, ",") .. points
    end
    return table.concat(records, ";")
end

function Protocol.DecodeActive(data)
    local quests, size = {}, 0
    if data == "" then return quests end
    for record in (data .. ";"):gmatch("([^;]*);") do
        local id, ready, rest = record:match("^([0-9a-z]+)([!.])([^@]*)")
        local places, points = record:match("@.*$") or "", {}
        id, size = decodeNumber(id), size + 1
        if not id or id == 0 or size > MAX_ACTIVE then return nil end
        local objectives = {}
        if rest ~= "" then
            for field in (rest .. ","):gmatch("([^,]*),") do
                local done, count = field:match("^(%+?)(.+)$")
                if not count or #objectives >= MAX_OBJECTIVES then return nil end
                local objective = { done = done == "+" }
                if count ~= "-" then
                    local have, need = count:match("^(%w+)/(%w+)$")
                    objective.have, objective.need = decodeNumber(have), decodeNumber(need)
                    if not objective.have or not objective.need then return nil end
                end
                objectives[#objectives + 1] = objective
            end
        end
        for place in places:gmatch("@([^@]*)") do
            local map, position = place:match("^(%w+)(%w%w%w%w)$")
            local point = map and decodePosition(decodeNumber(map), position)
            if not point or #points >= MAX_POINTS then return nil end
            points[#points + 1] = point
        end
        quests[id] = { ready = ready == "!", objectives = objectives, points = points }
    end
    return quests
end

function Protocol.Split(seq, data)
    local total = math.max(1, math.ceil(#data / CHUNK))
    local messages = {}
    for part = 1, total do
        messages[part] = ("S:A:%s:%s:%s:%s"):format(encodeNumber(seq), encodeNumber(part),
            encodeNumber(total), data:sub((part - 1) * CHUNK + 1, part * CHUNK))
    end
    return messages
end

-- places = { { kind = "zones" or "dungeons", id, done, total }, ... }
function Protocol.EncodeProgress(places)
    local chunks, records = { "" }, {}
    for _, place in ipairs(places) do
        records[#records + 1] = ("%s%s/%s/%s"):format(place.kind:sub(1, 1), encodeNumber(place.id), encodeNumber(place.done), encodeNumber(place.total))
    end
    table.sort(records) -- the same progress is always the same text
    for _, record in ipairs(records) do
        local chunk = chunks[#chunks]
        if #chunk + #record >= CHUNK then
            chunks[#chunks + 1] = record
        else
            chunks[#chunks] = chunk == "" and record or chunk .. "," .. record
        end
    end
    local messages = {}
    for i, chunk in ipairs(chunks) do messages[i] = ("D:%s:%s"):format(encodeNumber(#chunks - i), chunk) end
    return messages
end

local KINDS = { z = "zones", d = "dungeons" }
-- Returns { zones = { [map] = { done, total } }, dungeons = ... }, or nil for anything malformed.
local function decodeProgress(data)
    local places = { zones = {}, dungeons = {} }
    for record in data:gmatch("[^,]+") do
        local kind, id, done, total = record:match("^([zd])(%w+)/(%w+)/(%w+)$")
        id, done, total = decodeNumber(id), decodeNumber(done), decodeNumber(total)
        if not id or not done or not total or total == 0 or done > total then return nil end
        places[KINDS[kind]][id] = { done = done, total = total }
    end
    return places
end

function Protocol.Hello()
    return ("H:%d:%s"):format(Protocol.VERSION, ns.version)
end

function Protocol.Heartbeat(seq)
    return ("B:%s:0"):format(encodeNumber(seq))
end

-- Returns a table describing the message, or nil for anything malformed.
function Protocol.Parse(message)
    local kind, rest = message:match("^(%u):(.*)$")
    if kind == "H" then
        local protocol, version = rest:match("^(%d+):([%w%.%-]+)$")
        if protocol and #version <= 20 then
            return { type = "hello", protocol = tonumber(protocol), version = version }
        end
    elseif kind == "B" then
        local seq = decodeNumber(rest:match("^(%w+):%w+$"))
        if seq then return { type = "heartbeat", seq = seq } end
    elseif kind == "S" then
        local seq, part, total, data = rest:match("^A:(%w+):(%w+):(%w+):(.*)$")
        seq, part, total = decodeNumber(seq), decodeNumber(part), decodeNumber(total)
        if seq and part and total and part >= 1 and part <= total and total <= MAX_PARTS then
            return { type = "part", seq = seq, part = part, total = total, data = data }
        end
    elseif kind == "D" then
        local left, data = rest:match("^(%w+):(.*)$")
        left = decodeNumber(left)
        local places = left and left < MAX_PARTS and decodeProgress(data)
        if places then return { type = "progress", left = left, places = places } end
    end
    return nil
end
