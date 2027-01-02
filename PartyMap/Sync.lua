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
local FAR_AFTER = 5            -- seconds without a word from the game about a member; a loading screen is shorter
local GONE_AFTER = 5           -- seconds out of the party until the choice to hide someone is forgotten
local LOGIN_TIME = 30          -- seconds after logging in in which the party may not be complete yet

local byKey = {}               -- roster key -> member
local slots = {}               -- roster key -> color slot, kept for the whole party session
local queue = {}               -- outgoing { text = string, isSnapshot = boolean }
local own = { seq = 0 }        -- the last snapshot sent: seq and data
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

function Sync.Channel()
    if LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then return "INSTANCE_CHAT" end
    return "PARTY"
end

local function forget(member)
    member.active, member.seq, member.parts = nil, nil, nil
    member.heardAt, member.protocol = nil, nil
    member.progress, member.progressParts = nil, nil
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
    for key, member in pairs(byKey) do
        if not joined[key] and member.color then ns.Log(member.color.name .. " member: left") end
    end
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

-- "self", "offline", "synced", "waiting" (no answer or no quests yet), "missing" (no PartyMap) or "far" (no PartyMap,
-- and too far away for the game to tell about their quests)
function Sync.GetStatus(member)
    if member.isSelf then return "self" end
    if not member.online then return "offline" end
    if member.protocol and member.protocol ~= Protocol.VERSION then return "incompatible" end
    if member.active then return "synced" end
    if member.heardAt or GetTime() - member.joinedAt < NO_REPLY then return "waiting" end
    return member.near == false and "far" or "missing"
end

local STATUS_TEXT = {
    self = "You",
    offline = "Offline",
    synced = "Synced",
    waiting = "Waiting for quests",
    missing = "PartyMap not detected",
    far = "Too far away",
    incompatible = "Different PartyMap version",
}

function Sync.StatusText(member)
    return STATUS_TEXT[Sync.GetStatus(member)]
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------

local function enqueueSnapshot()
    if not own.data then return end
    for i = #queue, 1, -1 do -- never finish sending an outdated snapshot
        if queue[i].isSnapshot then table.remove(queue, i) end
    end
    own.seq = (own.seq == 0 and firstSeq or own.seq) + 1
    for _, text in ipairs(Protocol.Split(own.seq, own.data)) do
        queue[#queue + 1] = { text = text, isSnapshot = true }
    end
end

local function shareChanges(force)
    local me = Sync.members[1]
    if not me then return end -- the game has not told us who we are yet
    local quests = Quests.GetActive()
    local data = quests and Protocol.EncodeActive(quests)
    if data then me.active = quests end
    if data and data ~= own.data then
        own.data = data
        if inParty() then enqueueSnapshot() end
        ns.Refresh()
    elseif force then
        enqueueSnapshot() -- the last known quests, if the game cannot answer right now
    end
end

-- Finished quests per zone and dungeon. Counting them all takes a moment, so only after a hand-in or for a newcomer.
-- The game can be late to call a quest finished, so a hand-in is looked at twice.
local progressChecks = 0
local function shareProgress(force)
    if not inParty() or not force and progressChecks == 0 then return end
    progressChecks = math.max(0, progressChecks - 1)
    local places = ns.Progress.GetAll()
    if not places then
        progressChecks = 1 -- try again at the next check
        return
    end
    local messages = Protocol.EncodeProgress(places)
    local all = table.concat(messages, " ")
    if all == own.progress and not force then return end
    own.progress = all
    for i = #queue, 1, -1 do
        if queue[i].isProgress then table.remove(queue, i) end
    end
    for _, text in ipairs(messages) do queue[#queue + 1] = { text = text, isProgress = true } end
    ns.Refresh()
end

-- How much of a place a member has finished: done and total, where total is nil if they have not started there.
-- Nil if they have not told, as without PartyMap.
function Sync.GetProgress(member, kind, id)
    if member.isSelf or not member.online or not member.progress then return nil end
    local place = member.progress[kind][id]
    return place and place.done or 0, place and place.total
end

-- The quests to show for a member, and whether they are only those in common with the local player.
function Sync.GetQuests(member)
    if member.active then return member.active, false end
    return member.common or {}, true
end

-- For members whose PartyMap has not answered, the game still tells which of our own quests they have, as long as
-- they are near.
local function readCommon()
    local mine, read = Sync.members[1] and Sync.members[1].active, {}
    local function progress(id)
        read[id] = read[id] or Quests.GetPartyProgress(id) -- one answer holds the whole party
        return read[id]
    end
    local nearby
    for _, member in ipairs(Sync.members) do
        local common, signature
        if mine and not member.isSelf and member.online and not member.active then
            common = Quests.GetCommon(member.unit, mine, function(id)
                for _, player in ipairs(progress(id)) do
                    if Sync.FindSender(player.name) == member then return player.objectives end
                end
            end)
            signature = Protocol.EncodeActive(common)
        end
        if mine and not member.isSelf and member.online then
            nearby = nearby or Quests.GetNearby(mine, progress)
            local near = common ~= nil and next(common) ~= nil
            for _, player in ipairs(nearby or {}) do
                near = near or player.guid == member.key or Sync.FindSender(player.name) == member
            end
            if near or not nearby then
                member.near, member.silentAt = near or nil, nil
            else
                member.silentAt = member.silentAt or GetTime()
                if GetTime() - member.silentAt >= FAR_AFTER then member.near = false end
            end
        else
            member.near, member.silentAt = nil, nil
        end
        member.common = common
        if member.commonSignature ~= signature then
            member.commonSignature = signature
            ns.Refresh()
        end
    end
end

local BLOCKED = 11 -- Enum.SendAddonMessageResult.AddOnMessageLockdown
local failedInARow = 0

local function send(text)
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, Protocol.PREFIX, text, Sync.Channel())
    if ok and (result == nil or result == true or result == 0) then
        sent = sent + 1
        if failedInARow > 0 then ns.Log(("sending works again after %d tries"):format(failedInARow)) end
        failedInARow = 0
        return true
    end
    failed, failedInARow = failed + 1, failedInARow + 1
    if failedInARow == 1 then
        ns.Log("send failed: " .. tostring(result) .. (result == BLOCKED and " (the game blocks addon messages, as in a boss fight)" or ""))
    end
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

-- For the report: when the player went where.
local here
local function notePlace()
    local map = ns.Try(C_Map.GetBestMapForUnit, "player")
    local place = ("you: map %s%s"):format(ns.IsSecret(map) and "hidden" or tostring(map), Quests.GetDungeon() and ", in a dungeon" or "")
    if place ~= here then
        here = place
        ns.Log(place)
    end
end

-- Hiding someone lasts as long as they are in the party. In the next party, everyone is ticked again.
local startedAt, goneSince, seen = 0, {}, {} -- seen = who has been in the party since logging in
local function forgetHidden(now)
    if IsInRaid() then return end
    local here, loggingIn = {}, now - startedAt < LOGIN_TIME
    for _, member in ipairs(Sync.members) do here[member.name], seen[member.name] = true, true end
    for name in pairs(PartyMapDB.hidden) do
        goneSince[name] = not here[name] and (seen[name] or not loggingIn) and (goneSince[name] or now) or nil
        if goneSince[name] and now - goneSince[name] >= GONE_AFTER then
            PartyMapDB.hidden[name], goneSince[name] = nil, nil
        end
    end
end

local function tick()
    local now = GetTime()
    forgetHidden(now)
    if rosterRetry and now >= rosterRetry then Sync.UpdateRoster() end
    tokens = math.min(BURST, tokens + PER_SECOND * TICK)

    if helloAt and now >= helloAt and now - lastHello >= HELLO_INTERVAL then
        helloAt, lastHello = nil, now
        table.insert(queue, 1, { text = Protocol.Hello() })
    end
    if resendAt and now >= resendAt then
        resendAt, checkAt = nil, now + POLL
        shareChanges(true)
        shareProgress(true)
        readCommon()
        heartbeatAt = now + HEARTBEAT
    elseif not checkAt or now >= checkAt then
        checkAt = now + POLL
        shareChanges(false)
        shareProgress(false)
        readCommon()
        notePlace()
    end
    if not inParty() then return end
    if now >= heartbeatAt and #queue == 0 then
        heartbeatAt = now + HEARTBEAT
        queue[1] = { text = Protocol.Heartbeat(own.seq) }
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

local function checkSoon()
    checkAt = math.min(checkAt or math.huge, GetTime() + CHANGE_DELAY)
end

function Sync.QuestsChanged()
    Quests.Invalidate()
    checkSoon()
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------

local function requestQuests()
    helloAt = helloAt or GetTime() + 0.5
end

local function receivePart(member, message)
    if member.seq == message.seq then return end -- already complete
    local parts = member.parts
    if not parts or parts.seq ~= message.seq or parts.total ~= message.total then
        parts = { seq = message.seq, total = message.total, count = 0 }
        member.parts = parts
    end
    if not parts[message.part] then
        parts[message.part] = message.data
        parts.count = parts.count + 1
    end
    if parts.count < parts.total then return end

    member.parts = nil
    local quests = Protocol.DecodeActive(table.concat(parts, "", 1, parts.total))
    if not quests then
        ns.Log("unreadable snapshot")
        return
    end
    member.seq, member.active = message.seq, quests
    ns.Refresh()
end

local function receiveProgress(member, message)
    local all = member.progressParts or { zones = {}, dungeons = {} }
    for kind, places in pairs(message.places) do
        for id, place in pairs(places) do all[kind][id] = place end
    end
    if message.left > 0 then
        member.progressParts = all
        return
    end
    if not member.progress then ns.Log(member.color.name .. " member: told what they have finished") end
    member.progress, member.progressParts = all, nil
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
    elseif message.type == "progress" then
        receiveProgress(member, message)
    elseif message.type == "heartbeat" then
        -- 0 means they have nothing to share yet, for example during a loading screen.
        if message.seq > 0 and message.seq ~= member.seq then requestQuests() end
    end
end

function Sync.GetStats()
    return sent, received, failed, #queue
end

function Sync.Start()
    firstSeq, startedAt = GetServerTime() % 90000000, GetTime()
    C_ChatInfo.RegisterAddonMessagePrefix(Protocol.PREFIX)
    ns.On("CHAT_MSG_ADDON", onMessage)
    for _, event in ipairs({ "GROUP_ROSTER_UPDATE", "UNIT_CONNECTION", "UNIT_NAME_UPDATE", "PLAYER_ENTERING_WORLD" }) do
        ns.On(event, Sync.UpdateRoster)
    end
    for _, event in ipairs({ "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE",
        "QUEST_POI_UPDATE", "PLAYER_ENTERING_WORLD" }) do
        ns.On(event, Sync.QuestsChanged)
    end
    ns.On("QUEST_TURNED_IN", function() progressChecks = 2 end)
    ns.On("UNIT_QUEST_LOG_CHANGED", checkSoon) -- also for party members
    ns.On("QUEST_DATA_LOAD_RESULT", function() ns.Map.dirty = true end) -- a tooltip may be waiting for text
    Sync.UpdateRoster()
    C_Timer.NewTicker(TICK, ns.Guard(tick))
end
