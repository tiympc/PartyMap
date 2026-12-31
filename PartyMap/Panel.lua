-- The PartyMap panel on the world map: one checkbox and color per party member.
local _, ns = ...
local Panel = {}
ns.Panel = Panel

local Sync, Quests = ns.Sync, ns.Quests

local WIDTH, ROW, HEADER, BOTTOM = 150, 18, 24, 10 -- BOTTOM is the space under everything
local FOOTER = 24 -- the row of the zone button, with a gap above it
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
    if Sync.GetStatus(member) == "missing" then
        GameTooltip:AddLine("They need PartyMap for their quests to appear.", 0.7, 0.7, 0.7, true)
    end
    GameTooltip:Show()
end

local function createRow(index)
    local row = CreateFrame("Button", nil, frame)
    row:SetSize(WIDTH - 12, ROW)
    row:SetPoint("TOPLEFT", 6, -HEADER - (index - 1) * ROW)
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
    row.name:SetPoint("LEFT", row.color, "RIGHT", 5, 0)
    row.name:SetPoint("RIGHT")
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    row:SetScript("OnClick", ns.Guard(onClick))
    row:SetScript("OnEnter", ns.Guard(onEnter))
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return row
end

local INVITE = "Hey btw, I'm using PartyMap. If you install it too, we can see each other's quests right on the map :D It's an addon on CurseForge."

local SHARE_PAUSE = 10 -- seconds the button stays locked, so that nobody can spam the invitation
local sharePaused = false

-- Posts the invitation in party chat. Only a click on Share addon may call this; PartyMap never posts by itself.
function Panel.Share()
    if sharePaused or not IsInGroup() then return end
    -- During some fights the game refuses chat that an addon started, so the message could not be sent.
    if C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() then
        ns.Print("The game is limiting chat right now. Try again after the fight.")
        return
    end
    C_ChatInfo.SendChatMessage(INVITE, Sync.Channel())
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
-- Inside a dungeon, which has no map, it is each quest for that dungeon.
---------------------------------------------------------------------------

-- Every shared quest opens a window for the others, and the game turns away a quest that arrives while
-- they still have one open. So they go out one at a time.
local QUEST_GAP = 5 -- seconds
local pending, total -- quest IDs still to share and how many there were, while sharing

-- Someone may still need this quest. Players without PartyMap could have it, but nobody can know.
local function someoneLacks(questId)
    for _, member in ipairs(Sync.members) do
        if not member.isSelf and member.online and not (member.active and member.active[questId]) then return true end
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
local function isHere(quest, map, zone, dungeon)
    if dungeon then return Quests.IsIn(quest, dungeon) end
    return isOnMap(quest, map) or zone ~= nil and Quests.IsIn(quest, zone)
end

-- Why the zone button does or does not share a quest, for the report.
function Panel.Explain(questId, quest, map)
    if not isHere(quest, map, Quests.GetZone(map), Quests.GetDungeon()) then return "not in this zone" end
    local ok, reason = canShare(questId)
    return ok and "can be shared" or reason
end

-- Returns the quests to share and whether they are a dungeon's.
local function zoneQuests()
    local list, me = {}, Sync.members[1]
    if not me or not me.active or not IsInGroup() or IsInRaid() then return list, false end
    local dungeon, map = Quests.GetDungeon(), WorldMapFrame:GetMapID()
    local zone = Quests.GetZone(map)
    for id, quest in pairs(me.active) do
        if isHere(quest, map, zone, dungeon) and canShare(id) then list[#list + 1] = id end
    end
    table.sort(list)
    return list, dungeon ~= nil
end

local function shareNext()
    local id
    if IsInGroup() and not IsInRaid() then
        repeat id = table.remove(pending, 1) until not id or canShare(id)
    end
    local index = id and ns.Try(C_QuestLog.GetLogIndexForQuestID, id)
    if index then
        C_Timer.After(QUEST_GAP, ns.Guard(shareNext))
        QuestLogPushQuest(index)
    elseif id then
        return shareNext() -- it has just left the quest log
    else
        pending, total = nil, nil
    end
    Panel.Update()
end

function Panel.ShareZone()
    if pending then return end
    local list = zoneQuests()
    if not list[1] then return end
    pending, total = list, #list
    shareNext()
end

local SUFFIX = { offline = "offline", missing = "no PartyMap", waiting = "waiting", incompatible = "version" }

function Panel.Update()
    if not frame then return end
    local collapsed = PartyMapDB.collapsed
    local others = math.max(0, #Sync.members - 1) -- the first member is the local player
    local count = collapsed and 0 or others
    for i = 1, count do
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
        row:SetAlpha(suffix and 0.65 or 1)
        row:Show()
    end
    for i = count + 1, #rows do rows[i]:Hide() end
    frame.arrow:SetText(collapsed and "+" or "-")
    local alone = not collapsed and others == 0
    frame.alone:SetShown(alone)
    frame.share:SetShown(someoneNeedsInvite())
    local quests, inDungeon = zoneQuests()
    local zone = not collapsed and (pending ~= nil or #quests > 0)
    frame.zone:SetShown(zone)
    frame.zone:SetEnabled(not pending)
    frame.zone:SetText(pending and ("Sharing %d of %d"):format(total - #pending, total) 
        or (inDungeon and "Share dungeon quests (%d)" or "Share zone quests (%d)"):format(#quests))
    frame:SetHeight(HEADER + (alone and 1 or count) * ROW + (zone and FOOTER or 0) + (collapsed and 0 or BOTTOM))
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

    frame.zone = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    frame.zone:SetSize(WIDTH - 16, 18)
    frame.zone:SetPoint("BOTTOM", 0, BOTTOM)
    frame.zone:SetNormalFontObject("GameFontNormalSmall")
    frame.zone:SetHighlightFontObject("GameFontHighlightSmall")
    frame.zone:SetDisabledFontObject("GameFontDisableSmall")
    frame.zone:SetScript("OnClick", ns.Guard(Panel.ShareZone))

    frame.alone = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    frame.alone:SetPoint("TOPLEFT", 8, -HEADER - 3)
    frame.alone:SetText("Join a party to begin")
    frame:SetScript("OnShow", Panel.Update)
    Panel.Update()
end
