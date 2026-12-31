-- Tracks the party and exchanges quest snapshots with other PartyMap users in it.
local _, ns = ...
local Sync = { members = {} } -- members[1] is always the local player
ns.Sync = Sync

local Protocol, Quests = ns.Protocol, ns.Quests

-- The client allows about ten messages in a burst and one per second after that. Stay below both.
local BURST, PER_SECOND = 7, 0.8
local TICK = 0.25
local CHANGE_DELAY = 0.7       -- one kill or hand-in fires several events
local POLL = 3                 -- catches changes that fire no event
local HEARTBEAT = 45
local NO_REPLY = 20            -- seconds until a silent member counts as not using PartyMap
local STALE = 150              -- seconds without a heartbeat until quests are dropped
local HELLO_INTERVAL = 10

local byKey = {}               -- roster key -> member
local slots = {}               -- roster key -> color slot, kept for the whole party session
local queue = {}               -- outgoing { section = "A"|"V"|nil, text = string }
local own = {
    A = { seq = 0, encode = Protocol.EncodeActive, read = Quests.GetActive },
    V = { seq = 0, encode = Protocol.EncodeAvailable, read = Quests.GetAvailable },
}
local tokens, sent, received, failed = BURST, 0, 0, 0
local pausedUntil, helloAt, resendAt, checkAt, heartbeatAt, lastHello = 0, nil, nil, nil, 0, -HELLO_INTERVAL
local rosterRetry
local firstSeq = 0             -- based on the clock, so numbers keep rising after a reload

---------------------------------------------------------------------------
-- Names. Forever characters have a first and a last name. The roster may give only the first,
-- while addon messages arrive from "First Last", with or without a realm.
---------------------------------------------------------------------------

local function withoutRealm(name)
    return (name:gsub("%-.*$", ""))
end

local function firstName(name)
    return name:match("^%S+") or name
end

function Sync.FindSender(sender)
    if ns.IsSecret(sender) or type(sender) ~= "string" then return nil end
    for _, member in ipairs(Sync.members) do
        if member.fullName == sender then return member end
    end
    local name, match = withoutRealm(sender), nil
    for _, member in ipairs(Sync.members) do
        if withoutRealm(member.fullName) == name then
            if match then return nil end -- two members share this name, so the sender is unknown
            match = member
        end
    end
    if match then return match end
    for _, member in ipairs(Sync.members) do
        local known = withoutRealm(member.fullName)
        -- Compare first names only if one side has no last name. Different last names are different people.
        if firstName(known) == firstName(name) and (known == firstName(known) or name == firstName(name)) then
            if match then return nil end
            match = member
        end
    end
    return match
end

---------------------------------------------------------------------------
-- Roster
---------------------------------------------------------------------------

local function inParty()
    return IsInGroup() and not IsInRaid()
end

local function channel()
    if LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then return "INSTANCE_CHAT" end
    return "PARTY"
end

local function forget(member)
    member.active, member.available, member.seqA, member.seqV = nil, nil, nil, nil
    member.partsA, member.partsV, member.heardAt, member.protocol = nil, nil, nil, nil
end

local function chooseSlot(member, members)
    local used = {}
    for _, other in ipairs(members) do used[other.slot or 0] = true end
    local previous = slots[member.key]
    if previous and not used[previous] then return previous end
    -- Leave the colors of members who just left alone while others are free.
    local taken = {}
    for _, slot in pairs(slots) do taken[slot] = true end
    for slot = 2, #ns.COLORS do
        if not used[slot] and not taken[slot] then return slot end
    end
    for slot = 2, #ns.COLORS do
        if not used[slot] then return slot end
    end
    return #ns.COLORS
end

function Sync.UpdateRoster()
    local units = { "player" }
    if inParty() then
        for i = 1, 4 do
            if UnitExists("party" .. i) then units[#units + 1] = "party" .. i end
        end
    end

    local members, joined, newcomers = {}, {}, {}
    for i, unit in ipairs(units) do
        local name, fullName, guid = UnitName(unit), GetUnitName(unit, true), UnitGUID(unit)
        if ns.IsSecret(name) or ns.IsSecret(fullName) or not name or name == UNKNOWNOBJECT then
            rosterRetry = GetTime() + 1 -- names can arrive after the roster event
            return
        end
        fullName = fullName or name
        local key = (not ns.IsSecret(guid) and guid) or fullName
        local member = byKey[key]
        if not member then
            member = { key = key, joinedAt = GetTime() }
            newcomers[#newcomers + 1] = member
        end
        member.unit, member.isSelf = unit, i == 1
        member.name, member.fullName = withoutRealm(fullName), fullName
        member.shortName = firstName(member.name)
        local online = i == 1 or UnitIsConnected(unit) and true or false
        if online and member.online == false then
            forget(member) -- they may have changed anything while away, and will say hello again
            member.joinedAt = GetTime()
        end
        member.online = online
        members[i], joined[key] = member, member
    end

    -- Anyone missing from the new list left, and their quests and markers go with them.
    byKey, Sync.members = joined, members
    members[1].slot = 1
    for _, member in ipairs(members) do
        if not member.slot then member.slot = chooseSlot(member, members) end
        if not member.isSelf then slots[member.key] = member.slot end
        member.color = ns.COLORS[member.slot]
    end
    rosterRetry = nil
    if #newcomers > 0 then ns.Log(("roster: %d players"):format(#members)) end

    if not inParty() then
        wipe(queue)
        wipe(slots)
        helloAt, resendAt = nil, nil
    elseif #newcomers > 0 then
        helloAt = helloAt or GetTime() + 1
        resendAt = resendAt or GetTime() + 1.5
    end
    ns.Refresh()
end

-- "self", "offline", "synced", "waiting" (no answer or no quests yet) or "missing" (no PartyMap)
function Sync.GetStatus(member)
    if member.isSelf then return "self" end
    if not member.online then return "offline" end
    if member.protocol and member.protocol ~= Protocol.VERSION then return "incompatible" end
    if member.active then return "synced" end
    if member.heardAt or GetTime() - member.joinedAt < NO_REPLY then return "waiting" end
    return "missing"
end

local STATUS_TEXT = {
    self = "You",
    offline = "Offline",
    synced = "Synced",
    waiting = "Waiting for quests",
    missing = "PartyMap not detected",
    incompatible = "Different PartyMap version",
}

function Sync.StatusText(member)
    return STATUS_TEXT[Sync.GetStatus(member)]
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------

local function dropQueued(section)
    for i = #queue, 1, -1 do
        if queue[i].section == section then table.remove(queue, i) end
    end
end

local function enqueueSection(section)
    local state = own[section]
    if not state.data then return end
    dropQueued(section) -- never finish sending an outdated snapshot
    state.seq = (state.seq == 0 and firstSeq or state.seq) + 1
    for _, text in ipairs(Protocol.Split(section, state.seq, state.data)) do
        queue[#queue + 1] = { section = section, text = text }
    end
end

-- Active quests go first. They change most often and matter most.
local function shareChanges(force)
    local me = Sync.members[1]
    if not me then return end -- the game has not told us who we are yet
    for _, section in ipairs({ "A", "V" }) do
        local state = own[section]
        local quests, unfinished = state.read()
        if unfinished then checkAt = 0 end -- continue at the next tick
        local data = quests and state.encode(quests)
        if data then me[section == "A" and "active" or "available"] = quests end
        if data and data ~= state.data then
            state.data = data
            if inParty() then enqueueSection(section) end
            ns.Refresh()
        elseif force then
            enqueueSection(section) -- the last known quests, if the game cannot answer right now
        end
    end
end

local function send(text)
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, Protocol.PREFIX, text, channel())
    if ok and (result == nil or result == true or result == 0) then
        sent = sent + 1
        return true
    end
    failed = failed + 1
    ns.Log("send failed: " .. tostring(result))
    return false
end

local function pump(now)
    while queue[1] and tokens >= 1 and now >= pausedUntil do
        tokens = tokens - 1
        if send(queue[1].text) then
            table.remove(queue, 1)
        else
            pausedUntil = now + 3 -- throttled or in a chat lockdown: keep the message and retry
        end
    end
end

local function tick()
    local now = GetTime()
    if rosterRetry and now >= rosterRetry then Sync.UpdateRoster() end
    tokens = math.min(BURST, tokens + PER_SECOND * TICK)

    if helloAt and now >= helloAt and now - lastHello >= HELLO_INTERVAL then
        helloAt, lastHello = nil, now
        table.insert(queue, 1, { text = Protocol.Hello() })
    end
    if resendAt and now >= resendAt then
        resendAt, checkAt = nil, now + POLL
        shareChanges(true)
        heartbeatAt = now + HEARTBEAT
    elseif not checkAt or now >= checkAt then
        checkAt = now + POLL
        shareChanges(false)
    end
    if not inParty() then return end
    if now >= heartbeatAt and #queue == 0 then
        heartbeatAt = now + HEARTBEAT
        queue[1] = { text = Protocol.Heartbeat(own.A.seq, own.V.seq) }
    end
    pump(now)

    for _, member in ipairs(Sync.members) do
        if member.heardAt and now - member.heardAt > STALE then forget(member) end
        local status = Sync.GetStatus(member)
        if status ~= member.lastStatus then
            member.lastStatus = status
            ns.Log(("%s member: %s"):format(member.color.name, status))
            ns.Refresh()
        end
    end
end

function Sync.QuestsChanged()
    Quests.Invalidate()
    checkAt = math.min(checkAt or math.huge, GetTime() + CHANGE_DELAY)
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------

local function requestQuests()
    helloAt = helloAt or GetTime() + 0.5
end

local function receivePart(member, message)
    local seqField, partsField = "seq" .. message.section, "parts" .. message.section
    if member[seqField] == message.seq then return end -- already complete
    local parts = member[partsField]
    if not parts or parts.seq ~= message.seq or parts.total ~= message.total then
        parts = { seq = message.seq, total = message.total, count = 0 }
        member[partsField] = parts
    end
    if not parts[message.part] then
        parts[message.part] = message.data
        parts.count = parts.count + 1
    end
    if parts.count < parts.total then return end

    member[partsField] = nil
    local decode = message.section == "A" and Protocol.DecodeActive or Protocol.DecodeAvailable
    local quests = decode(table.concat(parts, "", 1, parts.total))
    if not quests then
        ns.Log("unreadable snapshot " .. message.section)
        return
    end
    member[seqField] = message.seq
    member[message.section == "A" and "active" or "available"] = quests
    ns.Refresh()
end

local function onMessage(prefix, text, _, sender)
    if ns.IsSecret(prefix) or prefix ~= Protocol.PREFIX or ns.IsSecret(text) or not inParty() then return end
    local member = Sync.FindSender(sender)
    if not member or member.isSelf then return end -- the client echoes our own messages
    local message = Protocol.Parse(text)
    if not message then return end
    received = received + 1
    member.heardAt = GetTime()

    if message.type == "hello" then
        member.protocol = message.protocol
        if message.protocol ~= Protocol.VERSION then
            forget(member)
            member.heardAt, member.protocol = GetTime(), message.protocol
            return
        end
        resendAt = resendAt or GetTime() + 0.5 + math.random()
    elseif member.protocol and member.protocol ~= Protocol.VERSION then
        return
    elseif message.type == "part" then
        receivePart(member, message)
    elseif message.type == "heartbeat" then
        -- 0 means they have nothing to share yet, for example during a loading screen.
        if (message.A > 0 and message.A ~= member.seqA) or (message.V > 0 and message.V ~= member.seqV) then
            requestQuests()
        end
    end
end

function Sync.GetStats()
    return sent, received, failed, #queue
end

function Sync.Start()
    firstSeq = GetServerTime() % 90000000
    C_ChatInfo.RegisterAddonMessagePrefix(Protocol.PREFIX)
    ns.On("CHAT_MSG_ADDON", onMessage)
    for _, event in ipairs({ "GROUP_ROSTER_UPDATE", "UNIT_CONNECTION", "UNIT_NAME_UPDATE", "PLAYER_ENTERING_WORLD" }) do
        ns.On(event, Sync.UpdateRoster)
    end
    for _, event in ipairs({ "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE",
        "QUEST_POI_UPDATE", "QUESTLINE_UPDATE", "PLAYER_LEVEL_UP", "PLAYER_LEVEL_CHANGED", "PLAYER_ENTERING_WORLD" }) do
        ns.On(event, Sync.QuestsChanged)
    end
    for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }) do
        ns.On(event, function() Quests.RequestMap(ns.Try(C_Map.GetBestMapForUnit, "player")) end)
    end
    ns.On("QUEST_DATA_LOAD_RESULT", function() ns.Map.dirty = true end) -- a tooltip may be waiting for text
    Sync.UpdateRoster()
    C_Timer.NewTicker(TICK, ns.Guard(tick))
end
