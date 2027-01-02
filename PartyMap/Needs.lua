local _, ns = ...

-- Why the player cannot take a quest yet, and which quest to do next to get there. The game tells neither; it comes
-- from QuestData.lua. Where that gives no reason, nothing is said, because something else may still be missing.
local Needs = {}
ns.Needs = Needs

local Quests, Progress = ns.Quests, ns.Progress
local plain = Quests.Plain
local KEEP = 10 -- seconds until an answer is looked up again, in case no event told of a change
local records, answers = {}, {}

-- What the data says about a quest: level, who, groups (one quest of each is needed) and start. False if nothing.
local function getRecord(id)
    local record = records[id]
    if record ~= nil then return record end
    local text = ns.QuestData.needs
    local key = id .. ":"
    local from = text:sub(1, #key) == key and 1 or (text:find("\n" .. key, 1, true) or -1) + 1
    record = false
    if from > 0 then
        local level, who, needs, start = text:match("^%d+:(%d*):([^:\n]*):([^:\n]*):([^:\n]*)", from)
        record = { level = tonumber(level) or 0, who = who ~= "" and who or "//", groups = {} }
        for group in needs:gmatch("[^,]+") do
            local ids = {}
            for other in group:gmatch("%d+") do ids[#ids + 1] = tonumber(other) end
            record.groups[#record.groups + 1] = ids
        end
        local map, x, y = start:match("^(%d+) (%d+) (%d+)$")
        if map then record.start = { map = tonumber(map), x = x / 10000, y = y / 10000 } end
    end
    records[id] = record
    return record
end

local function isActive(id)
    return plain(ns.Try(C_QuestLog.IsOnQuest, id)) == true
end

-- Goes back through the quests that are still missing. Calls visit(id, isFirst) once for each, where isFirst means
-- that nothing is missing before it.
local function eachMissing(id, visit, seen)
    local record, isFirst = getRecord(id), true
    for _, group in ipairs(record and record.groups or {}) do
        local choice, met = nil, false
        for _, other in ipairs(group) do
            local known = getRecord(other)
            if Progress.IsDone(other) then met = true end
            if not known or Progress.Fits(known.who) == true then
                if not choice or isActive(other) then choice = other end
            end
        end
        if choice and not met then
            isFirst = false
            if not seen[choice] then
                seen[choice] = true
                visit(choice, eachMissing(choice, visit, seen))
            end
        end
    end
    return isFirst
end

local function find(id)
    local record, level = getRecord(id), plain(ns.Try(UnitLevel, "player"))
    if not record or type(level) ~= "number" or Progress.IsDone(id) or isActive(id) or Progress.IsGone(id) then return nil end
    local fits, limit = Progress.Fits(record.who)
    if fits == nil then return nil end
    if not fits then return { never = limit } end
    local answer = { level = record.level > level and record.level or nil, count = 0 }
    local best
    eachMissing(id, function(other, isFirst)
        answer.count = answer.count + 1
        if not isFirst then return end
        -- Best is one to pick up now, then one in the quest log, then one that needs a higher level first.
        local known = getRecord(other)
        local needs = known and known.level > level and known.level or nil
        local rank = isActive(other) and 2 or needs and 3 or 1
        if not best or rank < best then
            best = rank
            answer.next, answer.nextLevel, answer.isActive = other, rank == 3 and needs or nil, rank == 2
            answer.start = rank == 1 and known and not Progress.IsGone(other) and known.start or nil
        end
    end, { [id] = true })
    return (answer.level or answer.next) and answer or nil
end

-- Returns nil if nothing is known to be missing, or a table with any of these: never = "faction", "race" or "class";
-- level = the level it takes; next = the quest to do now, with nextLevel, isActive and start; count = how many quests are missing.
function Needs.Get(id)
    local known, now = answers[id], GetTime()
    if not known or now - known.at > KEEP then
        known = { at = now, answer = find(id) }
        answers[id] = known
    end
    return known.answer
end

-- The same as lines of text.
function Needs.Describe(id)
    local answer, lines = Needs.Get(id), {}
    if not answer then return lines end
    if answer.never then return { "Not for your " .. answer.never } end
    if answer.level then lines[1] = "Needs level " .. answer.level end
    if answer.next then
        local text = (answer.isActive and "First finish: " or "First do: ") .. Quests.GetName(answer.next)
        if answer.nextLevel then text = text .. " (level " .. answer.nextLevel .. ")" end
        if answer.count > 1 then text = text .. (", then %d more"):format(answer.count - 1) end
        lines[#lines + 1] = text
    end
    return lines
end

local function forget()
    answers = {}
end
for _, event in ipairs({ "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_LOG_UPDATE" }) do ns.On(event, forget) end
-- The game can take a moment to count a hand-in or a new level.
for _, event in ipairs({ "QUEST_TURNED_IN", "PLAYER_LEVEL_UP" }) do
    ns.On(event, function()
        forget()
        C_Timer.After(2, ns.Guard(function()
            forget()
            ns.Refresh()
        end))
    end)
end
