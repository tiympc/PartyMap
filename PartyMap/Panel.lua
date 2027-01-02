-- The PartyMap panel on the world map: one checkbox and color per party member.
local _, ns = ...
local Panel = {}
ns.Panel = Panel

local Sync, Quests = ns.Sync, ns.Quests

local WIDTH, ROW, HEADER, BOTTOM = 150, 18, 24, 10 -- WIDTH is the least; BOTTOM is the space under everything
local AROUND_NAME = 52 -- what a row needs besides its text: the checkbox, the diamond and the space at both ends
local PERCENT = 34 -- what "100%" needs beside the name
local AROUND_LABEL = 36 -- what a button's text needs beside it, to both edges of the box
local FOOTER = 24 -- the row of the zone or dungeon button, with a gap above it
local frame, rows = nil, {}

local function onClick(row)
    local member = row.member
    ns.SetShown(member, not ns.IsShown(member))
    local sound = SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON
    if sound then PlaySound(sound) end
end

local function onEnter(row)
    local member = row.member
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetText(member.name, member.color[1], member.color[2], member.color[3])
    GameTooltip:AddLine(Sync.StatusText(member), 1, 1, 1)
    local place = ns.Progress.GetPlaces(WorldMapFrame:GetMapID())[1]
    if place then
        local done, total = Sync.GetProgress(member, place.kind, place.id)
        if done then GameTooltip:AddLine(("%s: %s quests done"):format(place.name, total and ("%d of %d"):format(done, total) or "no"), 1, 1, 1) end
    end
    if Sync.GetStatus(member) == "missing" then
        GameTooltip:AddLine("You see the quests you both have while they are near you. With PartyMap, you would see all of their quests.", 0.7, 0.7, 0.7, true)
    elseif Sync.GetStatus(member) == "far" then
        GameTooltip:AddLine("Without PartyMap on their side, the game shows the quests you both have only while they are near you. They come back when you are closer.", 0.7, 0.7, 0.7, true)
    end
    GameTooltip:Show()
end

local function createRow(index)
    local row = CreateFrame("Button", nil, frame)
    row:SetHeight(ROW)
    row:SetPoint("TOPLEFT", 6, -HEADER - (index - 1) * ROW)
    row:SetPoint("RIGHT", -6, 0)
    row.box = row:CreateTexture(nil, "ARTWORK")
    row.box:SetTexture("Interface\\Buttons\\UI-CheckBox-Up")
    row.box:SetSize(20, 20)
    row.box:SetPoint("LEFT", -2, 0)
    row.check = row:CreateTexture(nil, "OVERLAY")
    row.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    row.check:SetAllPoints(row.box)
    row.color = row:CreateTexture(nil, "ARTWORK")
    row.color:SetTexture("Interface\\AddOns\\PartyMap\\Diamond.tga") -- as on the map
    row.color:SetSize(12, 12)
    row.color:SetPoint("LEFT", row.box, "RIGHT", 2, 0)
    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", row.color, "RIGHT", 5, 0) -- no right end, so the text is never cut off
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row.percent = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    row.percent:SetPoint("RIGHT", -4, 0)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    row:SetScript("OnClick", ns.Guard(onClick))
    row:SetScript("OnEnter", ns.Guard(onEnter))
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return row
end

local INVITE = "Hey btw, I'm using PartyMap. If you install it too, we can see each other's quests right on the map :D It's on CurseForge."

local SHARE_PAUSE = 10 -- seconds the button stays locked, so that nobody can spam the invitation
local sharePaused = false

-- Posts in party chat: the invitation, or the note after sharing quests. Both only follow a click on a share
-- button; PartyMap never posts by itself.
-- Returns false during some fights, when the game refuses chat that an addon started.
local function post(text)
    if C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() then return false end
    C_ChatInfo.SendChatMessage(text, Sync.Channel())
    return true
end

function Panel.Share()
    if sharePaused or not IsInGroup() then return end
    if not post(INVITE) then
        ns.Print("The game is limiting chat right now. Try again after the fight.")
        return
    end
    sharePaused = true
    frame.share:SetEnabled(false)
    C_Timer.After(SHARE_PAUSE, function()
        sharePaused = false
        frame.share:SetEnabled(true)
    end)
end

-- True from the moment someone joins until their PartyMap answers, so there is no wait to invite them.
local function someoneNeedsInvite()
    for _, member in ipairs(Sync.members) do
        if not member.isSelf and member.online and not member.heardAt then return true end
    end
    return false
end

---------------------------------------------------------------------------
-- Sharing the zone's quests: the game's own "Share Quest", for each quest on the map being viewed.
-- Dungeon quests have their own button, because a party that is there for the dungeon may not want the
-- zone's quests. Inside a dungeon, which has no map, it has the quests for that dungeon. The zone button
-- goes by the viewed map there too.
---------------------------------------------------------------------------

-- Every shared quest opens a window for the others, and the game turns away a quest that arrives while
-- they still have one open. So the next one goes out when everybody has answered, or after a short wait.
local LONGEST_WAIT, SHORTEST_WAIT = 3, 1 -- seconds between two quests
local ZONE_LOCK = 5 -- seconds the buttons stay locked after the last quest
local LAST_ANSWERS = 15 -- seconds after the last quest in which others can still accept one
local ANSWER_SEEN = 4 -- seconds until an accepted quest is known for sure, once everybody has answered
-- While sharing: kind = the button that was clicked, left = quest IDs still to go, id = the one just sent, sentAt, answers = who has answered it,
-- again = quests already put back for someone who was busy, count = how many different quests went out, step = counts up so that old timers do nothing,
-- lacking = for each quest, who did not have it, accepted = quests that one of them has now, settledAt = when everybody had answered the last one,
-- doneAt = when the last quest was through, counted = whether the accepted quests are final, free = the buttons work again while others still answer
local sharing

local function isBusy()
    return sharing ~= nil and not sharing.free
end

-- Someone may still need this quest. That a player without PartyMap has it is known only if the game says so.
local function someoneLacks(questId)
    for _, member in ipairs(Sync.members) do
        if not member.isSelf and member.online and not Sync.GetQuests(member)[questId] then return true end
    end
    return false
end

-- Returns whether a quest can be shared, and if not, why. The report shows the reason.
local function canShare(questId)
    local pushable = ns.Try(C_QuestLog.IsPushableQuest, questId)
    if ns.IsSecret(pushable) or pushable ~= true then return false, "not shareable in the game" end
    if not someoneLacks(questId) then return false, "everyone has it" end
    return true
end

local function isOnMap(quest, map)
    for _, point in ipairs(quest.points) do
        if point.map == map then return true end
    end
    return false
end

-- A quest belongs to the viewed zone if it has a place there or is listed under the zone in the quest log.
-- The log also covers quests without a position and quests that are handed in somewhere else.
-- Dungeon quests are for the dungeon the player is in, or outside, for the dungeons on the viewed map. Being in
-- a dungeon changes nothing about the zone's quests.
-- Returns the button it belongs to, "zone" or "dungeon", or nil if it belongs elsewhere.
local function kindOf(id, quest, place)
    if place.dungeon and Quests.IsForDungeon(id, quest, place.dungeon) then return "dungeon" end
    local elsewhere = not place.dungeon and "dungeon" or nil -- inside a dungeon, other dungeons' quests are for neither button
    for _, entrance in ipairs(place.entrances) do
        if Quests.IsForDungeon(id, quest, entrance) then return elsewhere end
    end
    if place.zone and Quests.IsIn(quest, place.zone) or isOnMap(quest, place.map) then
        if Quests.IsDungeonQuest(id) then return elsewhere end
        return "zone"
    end
end

local function getPlace(map)
    map = Quests.GetZoneMap(map)
    return { map = map, zone = Quests.GetZone(map), dungeon = Quests.GetDungeon(), entrances = Quests.GetEntrances(map) }
end

-- Why the buttons do or do not share a quest, for the report.
function Panel.Explain(questId, quest, map)
    local kind = kindOf(questId, quest, getPlace(map))
    if not kind then return "not in this zone" end
    local ok, reason = canShare(questId)
    return (ok and "can be shared" or reason) .. (kind == "dungeon" and " (dungeon)" or "")
end

local function someoneIsOnline()
    for _, member in ipairs(Sync.members) do
        if not member.isSelf and member.online then return true end
    end
    return false
end

-- Returns the quests that each button would share, and what the zone button says when it has none. That is nil
-- without a party, where the button is not needed.
local function questsToShare()
    local lists, me = { zone = {}, dungeon = {} }, Sync.members[1]
    local found, lacking = false, false
    if not me or not me.active or not IsInGroup() or IsInRaid() then return lists end
    local place = getPlace(WorldMapFrame:GetMapID())
    for id, quest in pairs(me.active) do
        local kind = kindOf(id, quest, place)
        if kind and canShare(id) then table.insert(lists[kind], id) end
        if kind == "zone" then found, lacking = true, lacking or someoneLacks(id) end
    end
    table.sort(lists.zone)
    table.sort(lists.dungeon)
    if not someoneIsOnline() then return lists end
    return lists, found and not lacking and "Everyone has your zone quests" or "No zone quests to share"
end

-- The game's texts for an answer, such as "%s has accepted your quest.", as search patterns. The player's
-- own language is used because the texts come from the game.
local ANSWERS = { "ACCEPTED", "DECLINED", "ONQUEST", "ALREADY_DONE", "INVALID", "PREREQUISITE", "LOG_FULL", "TOO_FAR",
    "DEAD", "LOW_LEVEL", "HIGH_LEVEL", "CLASS", "RACE", "WRONG_FACTION", "LOW_FACTION", "HIGH_FACTION" }
local answerPatterns, busyPattern

local function toPattern(name)
    local text = _G["ERR_QUEST_PUSH_" .. name .. "_S"]
    if type(text) ~= "string" then return nil end
    text = text:gsub("%%%d?%$?s", "\1"):gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"):gsub("\1", "(.+)")
    return "^" .. text .. "$"
end

-- Tells players without PartyMap where the quests came from. It follows the last quest, so that the game's
-- own lines about each quest do not bury it.
local NOTE_PAUSE = 60 -- seconds until the note can appear again, however often quests are shared
local notedAt = -NOTE_PAUSE

local function noteIsDue()
    return IsInGroup() and not IsInRaid() and GetTime() - notedAt >= NOTE_PAUSE and someoneNeedsInvite()
end

local function postNote(quests)
    if quests == 0 or not noteIsDue() then return end
    if post(("Shared %d %s via PartyMap"):format(quests, quests == 1 and "quest" or "quests")) then notedAt = GetTime() end
end

-- Who the game or their PartyMap says does not have this quest. Someone it says nothing about may have it already.
local function whoLacks(questId)
    local list = {}
    for _, member in ipairs(Sync.members) do
        local known = member.active or member.common and member.near ~= false and not member.silentAt
        if not member.isSelf and member.online and known and not Sync.GetQuests(member)[questId] then list[#list + 1] = member end
    end
    return list
end

-- The game says who accepted a quest, but not which one. So a quest counts as accepted once someone who did not
-- have it has it. Declining it, or not being able to take it, counts for nothing.
-- Returns how many quests were accepted, and whether everybody has everything.
local function countAccepted()
    local count, complete = 0, true
    for id, members in pairs(sharing.lacking) do
        for _, member in ipairs(members) do
            if Sync.GetQuests(member)[id] then sharing.accepted[id] = true else complete = false end
        end
        if sharing.accepted[id] then count = count + 1 end
    end
    return count, complete
end

local shareNext
local function shareNextIn(seconds)
    sharing.step = sharing.step + 1
    local step = sharing.step
    C_Timer.After(seconds, ns.Guard(function()
        if sharing and sharing.step == step then shareNext() end
    end))
end

-- After the last quest: unlocks the buttons, gives the others time to accept, and posts the note.
local function finish()
    local now = GetTime()
    if not sharing.doneAt then
        sharing.left, sharing.id, sharing.doneAt = {}, nil, now
        ns.Log(("share %s quests: done, %d sent"):format(sharing.kind, sharing.count))
    end
    local accepted, complete = countAccepted()
    if not sharing.counted and (complete or not noteIsDue() or now - sharing.doneAt >= LAST_ANSWERS
        or sharing.settledAt and now - sharing.settledAt >= ANSWER_SEEN) then
        sharing.counted = true
        ns.Log(("share %s quests: %d accepted"):format(sharing.kind, accepted))
        postNote(accepted)
    end
    local locked = ZONE_LOCK - (now - sharing.doneAt)
    sharing.free = locked < 0.01
    if sharing.free and sharing.counted then
        sharing = nil
    else
        shareNextIn(sharing.free and 1 or math.min(1, locked))
    end
end

function shareNext()
    local id, index
    if not sharing.doneAt and IsInGroup() and not IsInRaid() then
        repeat
            id = table.remove(sharing.left, 1)
            index = id and canShare(id) and ns.Try(C_QuestLog.GetLogIndexForQuestID, id)
        until not id or index
    end
    if id then
        sharing.id, sharing.sentAt, sharing.answers = id, GetTime(), {}
        sharing.settledAt = nil
        if not sharing.again[id] then
            sharing.count = sharing.count + 1
            sharing.lacking[id] = whoLacks(id)
        end
        shareNextIn(LONGEST_WAIT)
        QuestLogPushQuest(index)
    else
        finish()
    end
    Panel.Update()
end

local function onAnswer(text)
    if not sharing or sharing.counted or ns.IsSecret(text) or type(text) ~= "string" then return end
    if not answerPatterns then
        answerPatterns, busyPattern = {}, toPattern("BUSY")
        for _, name in ipairs(ANSWERS) do answerPatterns[#answerPatterns + 1] = toPattern(name) end
    end
    if busyPattern and text:match(busyPattern) then
        local id = sharing.id
        if id and not sharing.again[id] then -- once more at the end, for whoever was busy
            sharing.again[id] = true
            table.insert(sharing.left, id)
        end
        return
    end
    for _, pattern in ipairs(answerPatterns) do
        local name = text:match(pattern)
        if name then
            sharing.answers[name] = true
            break
        end
    end
    local waiting = 0
    for _, member in ipairs(Sync.members) do
        if not member.isSelf and member.online then waiting = waiting + 1 end
    end
    for _ in pairs(sharing.answers) do waiting = waiting - 1 end
    if waiting <= 0 then
        sharing.answers, sharing.settledAt = {}, GetTime()
        if sharing.id then shareNextIn(math.max(0.3, SHORTEST_WAIT - (GetTime() - sharing.sentAt))) end
    end
end
ns.On("CHAT_MSG_SYSTEM", onAnswer)
ns.On("UI_INFO_MESSAGE", function(_, text) onAnswer(text) end)

-- kind is "zone" or "dungeon"
function Panel.ShareQuests(kind)
    if isBusy() then return end
    local list = questsToShare()[kind]
    if not list[1] then return end
    ns.Log(("share %s quests: %s"):format(kind, table.concat(list, " ")))
    local before = sharing or { step = 0, lacking = {}, accepted = {} } -- still counting: one note tells about both lists
    sharing = { kind = kind, left = list, again = {}, count = 0, step = before.step, lacking = before.lacking, accepted = before.accepted }
    shareNext()
end

-- Returns whether the button is there. The other button waits while one of them is sharing.
-- With nothing to share, it is there only to say why, if there is a text for that.
local function updateShareButton(button, kind, label, quests, collapsed, nothing)
    local running = isBusy() and sharing.kind == kind
    local shown = not collapsed and (running and IsInGroup() or #quests > 0 or nothing ~= nil)
    button:SetShown(shown)
    button:SetEnabled(not isBusy() and #quests > 0)
    if running then
        button:SetText(sharing.doneAt and "Quests shared" or ("Sharing (%d left)"):format(#sharing.left + 1))
    else
        button:SetText(#quests == 0 and nothing or label:format(#quests))
    end
    return shown
end

-- One line: how much of the zone on the map, or of the dungeon the player is in, is finished.
local function updateProgress(place, collapsed)
    place = not collapsed and place
    if place then
        local percent = ns.Progress.Percent(place.done, place.total)
        frame.progress.text:SetText(("%s quests: %d%% done"):format(place.kind == "zones" and "Zone" or "Dungeon", percent))
    end
    frame.progress:SetShown(place and true or false)
    return place and true or false
end

local function onProgressEnter(line)
    local places = ns.Progress.GetPlaces(WorldMapFrame:GetMapID())
    if not places[1] then return end
    GameTooltip:SetOwner(line, "ANCHOR_RIGHT")
    GameTooltip:SetText("Quests done")
    for _, place in ipairs(places) do
        GameTooltip:AddLine(("%s: %d of %d"):format(place.name, place.done, place.total), 1, 1, 1)
    end
    GameTooltip:AddLine("Only one-time quests your character can do.", 0.6, 0.6, 0.6)
    GameTooltip:Show()
end

local SUFFIX = { offline = "offline", missing = "no PartyMap", far = "too far away", waiting = "waiting", incompatible = "version" }

function Panel.Update()
    if not frame then return end
    local collapsed = PartyMapDB.collapsed
    local others = math.max(0, #Sync.members - 1) -- the first member is the local player
    local count, width = collapsed and 0 or others, WIDTH
    local place = ns.Progress.GetPlaces(WorldMapFrame:GetMapID())[1]
    -- Folded away, the rows still set the width, so that no button moves under the mouse.
    for i = 1, others do
        local row, member = rows[i], Sync.members[i + 1]
        if not row then
            row = createRow(i)
            rows[i] = row
        end
        row.member = member
        row.check:SetShown(ns.IsShown(member))
        row.color:SetVertexColor(member.color[1], member.color[2], member.color[3], 1)
        local suffix = SUFFIX[Sync.GetStatus(member)]
        row.name:SetText(member.shortName .. (suffix and " |cff808080(" .. suffix .. ")|r" or ""))
        local quests = Sync.GetQuests(member)
        row:SetAlpha(suffix and not (member.online and next(quests)) and 0.65 or 1) -- faint when there is nothing to show
        row:SetShown(not collapsed)
        local text = row.name:GetStringWidth()
        if not ns.IsSecret(text) then width = math.max(width, math.ceil(text) + AROUND_NAME + (member.progress and PERCENT or 0)) end
        local done, total
        if place then done, total = Sync.GetProgress(member, place.kind, place.id) end
        row.percent:SetText(done and ns.Progress.Percent(done, total or 1) .. "%" or "") -- for the same place as the line below
    end
    for i = others + 1, #rows do rows[i]:Hide() end
    frame.arrow:SetText(collapsed and "+" or "-")
    local alone = not collapsed and others == 0
    frame.alone:SetShown(alone)
    frame.share:SetShown(not collapsed and someoneNeedsInvite())
    local progress = updateProgress(place, collapsed)
    local rowsShown = alone and 1 or count
    frame.progress:SetPoint("TOPLEFT", 0, -HEADER - rowsShown * ROW)
    frame.progress:SetPoint("TOPRIGHT", 0, -HEADER - rowsShown * ROW)
    local quests, nothing = questsToShare()
    local zone = updateShareButton(frame.zone, "zone", "Share zone quests (%d)", quests.zone, collapsed, nothing)
    local dungeon = updateShareButton(frame.dungeon, "dungeon", "Share dungeon quests (%d)", quests.dungeon, collapsed)
    -- The zone button never moves, so it cannot slide under the mouse when the dungeon button goes away.
    frame.dungeon:ClearAllPoints()
    frame.dungeon:SetPoint("BOTTOM", 0, BOTTOM + (zone and FOOTER or 0))
    -- Folded away, its text still counts, as the names do.
    local text = (zone or nothing or quests.zone[1]) and frame.zone:GetTextWidth()
    if text and not ns.IsSecret(text) then width = math.max(width, math.ceil(text) + AROUND_LABEL) end
    frame:SetWidth(width)
    frame.zone:SetWidth(width - 16)
    frame.dungeon:SetWidth(width - 16)
    local buttons = (zone and 1 or 0) + (dungeon and 1 or 0)
    frame:SetHeight(HEADER + (rowsShown + (progress and 1 or 0)) * ROW + buttons * FOOTER + (collapsed and 0 or BOTTOM))
end

function Panel.Create()
    frame = CreateFrame("Frame", "PartyMapPanel", WorldMapFrame, BackdropTemplateMixin and "BackdropTemplate" or nil)
    frame:SetWidth(WIDTH)
    frame:SetPoint("BOTTOMLEFT", WorldMapFrame:GetCanvasContainer(), "BOTTOMLEFT", 6, 24)
    frame:SetFrameStrata("HIGH") -- where Blizzard keeps its own map buttons
    frame:EnableMouse(true)
    if frame.SetBackdrop then
        frame:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        frame:SetBackdropColor(0, 0, 0, 0.75)
        frame:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
    end

    local header = CreateFrame("Button", nil, frame)
    header:SetPoint("TOPLEFT")
    header:SetPoint("TOPRIGHT")
    header:SetHeight(HEADER)
    local title = header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    title:SetPoint("LEFT", 8, 0)
    title:SetText("PartyMap")
    frame.arrow = header:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    frame.arrow:SetPoint("RIGHT", -8, 0)
    header:SetScript("OnClick", function()
        PartyMapDB.collapsed = not PartyMapDB.collapsed or nil
        Panel.Update()
    end)

    frame.share = CreateFrame("Button", nil, header, "UIPanelButtonTemplate")
    frame.share:SetSize(70, 16)
    frame.share:SetPoint("RIGHT", -18, 0) -- left of the arrow
    frame.share:SetNormalFontObject("GameFontNormalSmall")
    frame.share:SetHighlightFontObject("GameFontHighlightSmall")
    frame.share:SetDisabledFontObject("GameFontDisableSmall")
    frame.share:SetText("Share addon")
    frame.share:SetScript("OnClick", ns.Guard(Panel.Share))

    for _, kind in ipairs({ "zone", "dungeon" }) do
        local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        button:SetSize(WIDTH - 16, 18)
        button:SetPoint("BOTTOM", 0, BOTTOM)
        button:SetNormalFontObject("GameFontNormalSmall")
        button:SetHighlightFontObject("GameFontHighlightSmall")
        button:SetDisabledFontObject("GameFontDisableSmall")
        button:SetScript("OnClick", ns.Guard(function() Panel.ShareQuests(kind) end))
        frame[kind] = button
    end

    frame.progress = CreateFrame("Frame", nil, frame)
    frame.progress:SetHeight(ROW)
    frame.progress:EnableMouse(true)
    frame.progress.text = frame.progress:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.progress.text:SetPoint("LEFT", 8, 0)
    frame.progress:SetScript("OnEnter", ns.Guard(onProgressEnter))
    frame.progress:SetScript("OnLeave", function() GameTooltip:Hide() end)

    frame.alone = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    frame.alone:SetPoint("TOPLEFT", 8, -HEADER - 3)
    frame.alone:SetText("Join a party to begin")
    frame:SetScript("OnShow", Panel.Update)
    Panel.Update()
end
