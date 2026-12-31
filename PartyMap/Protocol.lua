-- Wire format. Only numbers and separators are sent: never names, text or coordinates.
--
--   H:<protocol>:<version>                     hello, please send me your quests
--   B:<active seq>:<available seq>             heartbeat, lets others notice a lost message
--   S:<A|V>:<seq>:<part>:<total>:<data>        one part of a full Active or aVailable snapshot
--
-- Numbers in S are base 36. A snapshot always replaces the previous one of its kind.
local _, ns = ...
local Protocol = {}
ns.Protocol = Protocol

Protocol.PREFIX = "PartyMap1"
Protocol.VERSION = 1

local CHUNK = 220 -- the client limit is 255 bytes for the whole message
local MAX_PARTS, MAX_ACTIVE, MAX_AVAILABLE, MAX_OBJECTIVES = 40, 100, 2500, 32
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

local function sortedIds(quests, limit)
    local ids = {}
    for id in pairs(quests) do
        if valid(id) and id > 0 then ids[#ids + 1] = id end
    end
    table.sort(ids)
    for i = #ids, limit + 1, -1 do ids[i] = nil end
    return ids
end

-- quests[id] = { ready = boolean, objectives = { { have, need, done }, ... } }
-- Each objective is have/need, or "-" for one without a counter. A leading "+" marks it finished.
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
        records[#records + 1] = encodeNumber(id) .. (quest.ready and "!" or ".") .. table.concat(objectives, ",")
    end
    return table.concat(records, ";")
end

function Protocol.DecodeActive(data)
    local quests, size = {}, 0
    if data == "" then return quests end
    for record in (data .. ";"):gmatch("([^;]*);") do
        local id, ready, rest = record:match("^([0-9a-z]+)([!.])(.*)$")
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
        quests[id] = { ready = ready == "!", objectives = objectives }
    end
    return quests
end

-- quests[id] = true. Sorted IDs are sent as differences, which are mostly one or two digits.
function Protocol.EncodeAvailable(quests)
    local fields, previous = {}, 0
    for i, id in ipairs(sortedIds(quests, MAX_AVAILABLE)) do
        fields[i] = encodeNumber(id - previous)
        previous = id
    end
    return table.concat(fields, ",")
end

function Protocol.DecodeAvailable(data)
    local quests, size, id = {}, 0, 0
    if data == "" then return quests end
    for field in (data .. ","):gmatch("([^,]*),") do
        local step = decodeNumber(field)
        size = size + 1
        if not step or step == 0 or size > MAX_AVAILABLE then return nil end
        id = id + step
        if id > MAX_NUMBER then return nil end
        quests[id] = true
    end
    return quests
end

function Protocol.Split(kind, seq, data)
    local total = math.max(1, math.ceil(#data / CHUNK))
    local messages = {}
    for part = 1, total do
        messages[part] = ("S:%s:%s:%s:%s:%s"):format(kind, encodeNumber(seq), encodeNumber(part),
            encodeNumber(total), data:sub((part - 1) * CHUNK + 1, part * CHUNK))
    end
    return messages
end

function Protocol.Hello()
    return ("H:%d:%s"):format(Protocol.VERSION, ns.version)
end

function Protocol.Heartbeat(activeSeq, availableSeq)
    return ("B:%s:%s"):format(encodeNumber(activeSeq), encodeNumber(availableSeq))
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
        local a, v = rest:match("^(%w+):(%w+)$")
        a, v = decodeNumber(a), decodeNumber(v)
        if a and v then return { type = "heartbeat", A = a, V = v } end
    elseif kind == "S" then
        local section, seq, part, total, data = rest:match("^([AV]):(%w+):(%w+):(%w+):(.*)$")
        seq, part, total = decodeNumber(seq), decodeNumber(part), decodeNumber(total)
        if seq and part and total and part >= 1 and part <= total and total <= MAX_PARTS then
            return { type = "part", section = section, seq = seq, part = part, total = total, data = data }
        end
    end
    return nil
end
