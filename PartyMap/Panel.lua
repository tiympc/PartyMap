-- The PartyMap panel on the world map: one checkbox and color per party member.
local _, ns = ...
local Panel = {}
ns.Panel = Panel

local Sync = ns.Sync

local WIDTH, ROW, HEADER, BOTTOM = 150, 18, 24, 10 -- BOTTOM is the space under the last row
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

local INVITE = "/p Hey btw, I'm using PartyMap. If you install it too, we can see each other's quests right on the map :) It's an addon on CurseForge."

-- Opens the chat input with an invitation in it. The player edits, sends or dismisses it; nothing is sent from here.
function Panel.Share()
    -- During some fights the game refuses chat that an addon started, so the message could not be sent.
    if C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() then
        ns.Print("The game is limiting chat right now. Try again after the fight.")
        return
    end
    ChatFrameUtil.OpenChat(INVITE)
end

-- True from the moment someone joins until their PartyMap answers, so there is no wait to invite them.
local function someoneNeedsInvite()
    for _, member in ipairs(Sync.members) do
        if not member.isSelf and member.online and not member.heardAt then return true end
    end
    return false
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
    frame:SetHeight(HEADER + (alone and 1 or count) * ROW + (collapsed and 0 or BOTTOM))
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
    frame.share:SetSize(44, 16)
    frame.share:SetPoint("RIGHT", -20, 0) -- left of the arrow
    frame.share:SetNormalFontObject("GameFontNormalSmall")
    frame.share:SetHighlightFontObject("GameFontHighlightSmall")
    frame.share:SetText("Share")
    frame.share:SetScript("OnClick", ns.Guard(Panel.Share))

    frame.alone = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    frame.alone:SetPoint("TOPLEFT", 8, -HEADER - 3)
    frame.alone:SetText("Join a party to begin")
    frame:SetScript("OnShow", Panel.Update)
    Panel.Update()
end
